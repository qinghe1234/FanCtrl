import Foundation
import Combine
import CryptoKit
import SMCCore
import FanProtocol

/// App 版本（与 Info.plist 保持一致）。
let kFanCtrlAppVersion: String =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"

/// 菜单栏 App 的状态模型：后台轮询 daemon，界面绑定。
@MainActor
final class AppModel: ObservableObject {
    enum ConnState: Equatable {
        case offline          // daemon 未运行
        case connected        // 正常连接
        case readOnly         // daemon 以只读模式运行（开发调试）
        case error(String)    // 连接/请求出错
    }

    @Published var status: DaemonStatus?
    @Published var connState: ConnState = .offline
    @Published var socketPath: String?
    @Published var errorMessage: String?
    @Published var manualTargetInput: Double = 2500
    @Published var launchAtLogin = false
    /// 安装/启动 daemon 的进度或错误信息
    @Published var installMessage: String?
    @Published var isInstalling = false

    private var pollTimer: Timer?
    private var lastRequestAt: Date = .distantPast
    private var didAttemptAutoInstall = false
    private static let requestThrottle: TimeInterval = 0.3

    init() {
        manualTargetInput = FanPolicy().manualTarget
        launchAtLogin = Self.launchAgentInstalled()
        startPolling()
    }

    func startPolling() {
        poll()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.poll() }
        }
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 后台执行请求，主线程更新状态。
    func poll() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let result = Self.fetchStatus()
            DispatchQueue.main.async {
                self.applyStatusResult(result)
            }
        }
    }

    private static func fetchStatus() -> (path: String?, status: DaemonStatus?, error: String?) {
        guard let path = DaemonClient.findSocketPath() else {
            return (nil, nil, "daemon 未运行")
        }
        do {
            let reply = try DaemonClient.request(ClientMessage(cmd: .getStatus), socketPath: path)
            if let err = reply.error { return (path, nil, err) }
            return (path, reply.status, nil)
        } catch {
            return (path, nil, "\(error)")
        }
    }

    /// 安全兜底：daemon 未连接时直接读 SMC，检测"手动模式残留"（如 F0Md=1 而无人托管）。
    /// 此时系统没有热护栏，必须提示用户复位。读 SMC 无需特权。
    private static func detectStuckManualFans() -> Bool {
        guard let smc = try? SMCConnection() else { return false }
        let reader = SensorReader(smc: smc)
        guard (try? reader.discover()) != nil, !reader.fanKeyNames.isEmpty else { return false }
        for names in reader.fanKeyNames.values {
            if let md = try? smc.read(names.md)?.uint, md != 0 {
                return true
            }
        }
        return false
    }

    private func applyStatusResult(_ result: (path: String?, status: DaemonStatus?, error: String?)) {
        socketPath = result.path
        if let s = result.status {
            status = s
            connState = s.readOnly ? .readOnly : .connected
            manualTargetInput = s.policy.manualTarget
            errorMessage = s.lastError
            installMessage = nil
            isInstalling = false
        } else {
            status = nil
            connState = result.path == nil ? .offline : .error(result.error ?? "未知错误")
            // daemon 不在线时兜底检测手动残留，防止无护栏满速运行
            if result.path == nil && Self.detectStuckManualFans() {
                errorMessage = "⚠️ 检测到风扇处于手动模式且无 daemon 托管！请安装并启动 daemon"
            }
            // 双击即用：首次发现 daemon 未运行且 App 内自带 daemon 二进制 → 自动弹窗安装
            if result.path == nil && !didAttemptAutoInstall && !isInstalling,
               Bundle.main.url(forResource: "FanDaemon", withExtension: nil) != nil {
                didAttemptAutoInstall = true
                installDaemon()
            }
        }
    }

    // MARK: - 一键安装 daemon（管理员密码弹窗，App 自带二进制，可分发）

    /// 安装并启动 root daemon；completion 返回错误消息（nil = 已提交）。
    func installDaemon(completion: ((String?) -> Void)? = nil) {
        guard !isInstalling else { return }
        guard let daemonPath = Bundle.main.url(forResource: "FanDaemon", withExtension: nil)?.path else {
            let msg = "App 内未找到 FanDaemon（请用 ./install.sh 重新打包）"
            installMessage = msg
            completion?(msg)
            return
        }
        isInstalling = true
        installMessage = "正在安装并启动守护进程…"
        let uid = getuid()
        let binDir = "/usr/local/libexec/fanctrl"
        let daemonBin = "\(binDir)/FanDaemon"
        let plistPath = "/Library/LaunchDaemons/com.fanctrl.daemon.plist"
        let configPath = "/etc/fanctrl/config.json"

        let script = """
        set -e
        mkdir -p '\(binDir)' /etc/fanctrl /var/run/fanctrl
        cp '\(daemonPath)' '\(daemonBin)'
        chmod 755 '\(daemonBin)'
        codesign --force --sign - '\(daemonBin)' >/dev/null 2>&1 || true
        printf '%s' '{"allowedUIDs":[\(uid)],"policy":{"mode":"auto","manualTarget":2500,"tempCeiling":100,"guardCoolDelta":5}}' > '\(configPath)'
        cat > '\(plistPath)' <<PLISTEOF
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>com.fanctrl.daemon</string>
            <key>ProgramArguments</key>
            <array><string>\(daemonBin)</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key>
            <dict><key>SuccessfulExit</key><false/></dict>
            <key>ProcessType</key><string>Background</string>
        </dict>
        </plist>
        PLISTEOF
        launchctl bootstrap system '\(plistPath)' 2>/dev/null || launchctl load '\(plistPath)' 2>/dev/null || true
        launchctl kickstart -k system/com.fanctrl.daemon 2>/dev/null || true
        """

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let err = Self.runAdminShell(script)
            DispatchQueue.main.async {
                if let err {
                    self.installMessage = "安装失败：\(err)"
                    self.isInstalling = false
                    completion?(err)
                } else {
                    // 校验安装结果：已安装的 daemon 与 App 内嵌副本必须一致（防止装成旧版）
                    let installedHash = Self.sha256(of: URL(fileURLWithPath: daemonBin))
                    let embeddedHash = Self.sha256(of: URL(fileURLWithPath: daemonPath))
                    if let embeddedHash, let installedHash, embeddedHash != installedHash {
                        self.installMessage = "⚠️ 更新完成但校验不一致（可能被旧版覆盖），请重启 App 后重试"
                    } else {
                        self.installMessage = "✅ daemon 已更新（v\(kFanCtrlAppVersion)）"
                    }
                    self.isInstalling = false
                    // 等 daemon 起来后由轮询接管状态
                    self.poll()
                    completion?(nil)
                }
            }
        }
    }

    /// 通过 osascript 以管理员权限执行脚本（弹出系统密码框）。
    private static func runAdminShell(_ script: String) -> String? {
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let osa = "do shell script \"\(escaped)\" with administrator privileges"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", osa]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "无法启动授权弹窗：\(error)" }
        p.waitUntilExit()
        if p.terminationStatus == 0 { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "安装未完成（密码取消？）"
    }

    /// 计算文件 SHA-256（用于更新后校验 daemon 版本一致性）。
    private static func sha256(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 用户操作

    func setMode(_ mode: FanMode) {
        guard var p = status?.policy else { return }
        p.mode = mode
        sendPolicy(p)
    }

    func setManualTarget(_ rpm: Double) {
        guard var p = status?.policy else { return }
        p.mode = .manual
        p.manualTarget = rpm.rounded()
        sendPolicy(p)
    }

    // MARK: - 开机自启（LaunchAgent）

    private static let launchAgentLabel = "com.fanctrl.app"
    private static var launchAgentPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (home as NSString).appendingPathComponent("Library/LaunchAgents/com.fanctrl.app.plist")
    }

    static func launchAgentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentPath)
    }

    /// 切换开机自启：写/删用户 LaunchAgent 并 bootstrap/bootout。
    func toggleLaunchAtLogin() {
        let plistPath = Self.launchAgentPath
        let label = Self.launchAgentLabel
        let exe = Bundle.main.executablePath ?? "/Applications/FanCtrl.app/Contents/MacOS/FanCtrl"
        let uid = getuid()

        let script: String
        if launchAtLogin {
            script = """
            launchctl bootout gui/\(uid)/\(label) 2>/dev/null
            rm -f '\(plistPath)'
            """
        } else {
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key><string>\(label)</string>
                <key>ProgramArguments</key>
                <array><string>\(exe)</string></array>
                <key>RunAtLoad</key><true/>
                <key>KeepAlive</key>
                <dict><key>SuccessfulExit</key><false/></dict>
            </dict>
            </plist>
            """
            try? FileManager.default.createDirectory(
                atPath: (plistPath as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true)
            try? plist.write(toFile: plistPath, atomically: true, encoding: .utf8)
            script = """
            launchctl bootstrap gui/\(uid) '\(plistPath)' 2>/dev/null || launchctl load '\(plistPath)' 2>/dev/null
            """
        }
        runShell(script)
        launchAtLogin = Self.launchAgentInstalled()
    }

    private func runShell(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", command]
        try? process.run()
        process.waitUntilExit()
    }

    private func sendPolicy(_ p: FanPolicy) {
        let now = Date()
        guard now.timeIntervalSince(lastRequestAt) > Self.requestThrottle else { return }
        lastRequestAt = now
        guard let path = socketPath else { return }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            do {
                let reply = try DaemonClient.request(ClientMessage(cmd: .setPolicy, policy: p), socketPath: path)
                DispatchQueue.main.async {
                    if let s = reply.status {
                        self.status = s
                        self.connState = s.readOnly ? .readOnly : .connected
                    }
                    self.errorMessage = reply.error ?? s_lastError(reply.status)
                }
            } catch {
                DispatchQueue.main.async { self.errorMessage = "发送失败：\(error)" }
            }
        }
    }
}

private func s_lastError(_ status: DaemonStatus?) -> String? {
    status?.lastError
}
