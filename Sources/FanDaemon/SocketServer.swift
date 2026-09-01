import Foundation
import Darwin

/// 极简 unix domain socket 服务器（JSON 行协议）。
///
/// - 只接受 `allowedUIDs` 中的对端（getpeereid 校验，无需信任 socket 文件权限）。
/// - 每个连接独立读循环；广播时逐连接投递。
final class SocketServer {
    private let path: String
    private let allowedUIDs: Set<uid_t>
    private let onMessage: (String) -> Void

    private var listenFD: Int32 = -1
    private var running = false
    private var clients: [Int32: ClientHandle] = [:]
    private let clientsLock = NSLock()

    init(path: String, allowedUIDs: Set<uid_t>, onMessage: @escaping (String) -> Void) {
        self.path = path
        self.allowedUIDs = allowedUIDs
        self.onMessage = onMessage
    }

    func start() throws {
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw SocketError.socketFailed(errno) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
                path.withCString { src in _ = strlcpy(dest, src, 104) }
            }
        }

        // 清理陈旧 socket 文件（daemon 上次异常退出可能遗留）
        unlink(path)

        let bindResult = withUnsafeMutablePointer(to: &addr) { ptr in
            bind(listenFD, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: sockaddr.self),
                 socklen_t(MemoryLayout<sockaddr_un>.size))
        }
        guard bindResult == 0 else { throw SocketError.bindFailed(errno) }

        // socket 文件放开写权限（客户端连接需要），目录保持 root 属主。
        // 注意：macOS 对 unix socket 不支持 fchmod（EINVAL），必须 chmod 路径本身。
        _ = chmod(path, 0o666)

        guard listen(listenFD, 8) == 0 else { throw SocketError.listenFailed(errno) }

        running = true
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.acceptLoop() }
    }

    private func acceptLoop() {
        while running {
            var addr = sockaddr_un()
            var size = socklen_t(MemoryLayout<sockaddr_un>.size)
            let fd = accept(listenFD,
                            withUnsafeMutablePointer(to: &addr) { UnsafeMutableRawPointer($0).assumingMemoryBound(to: sockaddr.self) },
                            &size)
            if fd < 0 {
                if errno == EINTR { continue }
                Thread.sleep(forTimeInterval: 0.2)
                continue
            }

            var uid: uid_t = 0
            var gid: gid_t = 0
            let allowed = getpeereid(fd, &uid, &gid) == 0 && allowedUIDs.contains(uid)
            guard allowed else {
                close(fd)
                continue
            }

            let handle = ClientHandle(fd: fd, onMessage: onMessage)
            clientsLock.lock()
            clients[fd] = handle
            clientsLock.unlock()
            handle.onClose = { [weak self] fd in
                guard let self = self else { return }
                self.clientsLock.lock()
                self.clients.removeValue(forKey: fd)
                self.clientsLock.unlock()
            }
            handle.start()
        }
    }

    func broadcast(_ data: Data) {
        clientsLock.lock()
        let handles = Array(clients.values)
        clientsLock.unlock()
        for h in handles { h.send(data) }
    }

    func stop() {
        running = false
        if listenFD >= 0 { close(listenFD) }
        // 清理 socket 文件，避免优雅退出后残留陈旧文件（App 会误判为连接异常）
        unlink(path)
    }
}

enum SocketError: Error, CustomStringConvertible {
    case socketFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)

    var description: String {
        switch self {
        case .socketFailed(let e): return "创建 socket 失败 (errno=\(e))"
        case .bindFailed(let e): return "bind 失败 (errno=\(e))"
        case .listenFailed(let e): return "listen 失败 (errno=\(e))"
        }
    }
}

private final class ClientHandle {
    private let fd: Int32
    private let onMessage: (String) -> Void
    var onClose: ((Int32) -> Void)?
    private let sendQueue = DispatchQueue(label: "fanctrl.send")
    private var buffer = Data()
    private var readSource: DispatchSourceRead?

    init(fd: Int32, onMessage: @escaping (String) -> Void) {
        self.fd = fd
        self.onMessage = onMessage
    }

    func start() {
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue.global(qos: .utility))
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler { [weak self] in
            guard let self = self else { return }
            close(self.fd)
            self.onClose?(self.fd)
        }
        readSource = src
        src.resume()
    }

    private func readAvailable() {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        if n <= 0 {
            readSource?.cancel()
            readSource = nil
            return
        }
        buffer.append(contentsOf: buf.prefix(n))
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer.prefix(upTo: nl))
            buffer.removeSubrange(0...nl)
            if let s = String(data: line, encoding: .utf8) {
                onMessage(s)
            }
        }
    }

    func send(_ data: Data) {
        sendQueue.async { [weak self] in
            guard let self = self else { return }
            _ = data.withUnsafeBytes { write(self.fd, $0.baseAddress, data.count) }
        }
    }
}
