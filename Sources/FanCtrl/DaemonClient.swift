import Foundation
import Darwin
import FanProtocol

enum DaemonClientError: Error, CustomStringConvertible {
    case socketFailed
    case connectFailed(Int32)
    case readFailed(Int32)
    case timeout

    var description: String {
        switch self {
        case .socketFailed: return "创建 socket 失败"
        case .connectFailed(let e): return "连接失败 (errno=\(e))，daemon 未运行？"
        case .readFailed(let e): return "读取失败 (errno=\(e))"
        case .timeout: return "daemon 响应超时"
        }
    }
}

/// daemon 通信客户端：每次请求新建 unix socket 连接（JSON 行协议）。
enum DaemonClient {
    /// 查找 daemon 的 socket 路径：优先生产路径，其次开发只读路径。
    /// 带存活检查——陈旧 socket 文件（无监听进程）视为 daemon 未运行，
    /// 避免 App 显示"连接异常"而非"未运行"。
    static func findSocketPath() -> String? {
        let candidates = [
            "/var/run/fanctrl/fanctrl.sock",
            (FileManager.default.homeDirectoryForCurrentUser.path as NSString)
                .appendingPathComponent(".fanctrl/fanctrl.sock"),
        ]
        for p in candidates where FileManager.default.fileExists(atPath: p) {
            if connectSucceeds(path: p) { return p }
        }
        return nil
    }

    private static func connectSucceeds(path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
                path.withCString { src in _ = strlcpy(dest, src, 104) }
            }
        }
        let rc = withUnsafePointer(to: &addr) { raw in
            Darwin.connect(fd, UnsafeRawPointer(raw).assumingMemoryBound(to: sockaddr.self),
                           socklen_t(MemoryLayout<sockaddr_un>.size))
        }
        return rc == 0
    }

    /// 发一条请求并读回回复。
    ///
    /// daemon 会在状态变化时向所有连接广播 `{"event":"status"}`，所以单读一行
    /// 有可能拿到的是别人的广播而不是本次请求的答复。`accept` 用来跳过不关心的
    /// 消息（例如等 pong 时忽略 status），直到超时。
    static func request(_ msg: ClientMessage,
                        socketPath: String,
                        timeout: TimeInterval = 2.0,
                        accept: ((ServerMessage) -> Bool)? = nil) throws -> ServerMessage {
        let fd = try connect(path: socketPath)
        defer { close(fd) }

        let out = try ProtoCodec.encodeLine(msg)
        let written = out.withUnsafeBytes { write(fd, $0.baseAddress, out.count) }
        guard written == out.count else { throw DaemonClientError.readFailed(errno) }

        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var fds = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let prc = poll(&fds, 1, 200)
            if prc > 0 {
                let n = read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                buf.append(contentsOf: chunk.prefix(n))
                if let nl = buf.firstIndex(of: 0x0A) {
                    let line = buf.prefix(upTo: nl)
                    let decoded = try ProtoCodec.decodeLine(ServerMessage.self, from: Data(line))
                    buf.removeSubrange(buf.startIndex...nl)
                    if let accept, !accept(decoded) { continue }
                    return decoded
                }
            } else if prc < 0 {
                throw DaemonClientError.readFailed(errno)
            }
        }
        throw DaemonClientError.timeout
    }

    private static func connect(path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DaemonClientError.socketFailed }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 104) { dest in
                path.withCString { src in _ = strlcpy(dest, src, 104) }
            }
        }
        let rc = withUnsafePointer(to: &addr) { raw in
            Darwin.connect(fd, UnsafeRawPointer(raw).assumingMemoryBound(to: sockaddr.self),
                           socklen_t(MemoryLayout<sockaddr_un>.size))
        }
        guard rc == 0 else {
            close(fd)
            throw DaemonClientError.connectFailed(errno)
        }
        return fd
    }
}
