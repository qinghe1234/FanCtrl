import Foundation
import AppKit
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
    /// 正在卸载（界面据此显示进度并禁用其它操作）
    @Published var isUninstalling = false
    /// 最近一段时间的整机功耗（W），用于菜单里的迷你曲线；每 2 秒一个采样点。
    @Published var powerHistory: [Double] = []
    static let powerHistoryLimit = 90

    private var pollTimer: Timer?
    private var lastRequestAt: Date = .distantPast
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
            if let w = s.systemWatts {
                powerHistory.append(w)
                if powerHistory.count > Self.powerHistoryLimit {
                    powerHistory.removeFirst(powerHistory.count - Self.powerHistoryLimit)
                }
            }
            installMessage = nil
            isInstalling = false
        } else {
            status = nil
            connState = result.path == nil ? .offline : .error(result.error ?? "未知错误")
            // daemon 不在线时兜底检测手动残留，防止无护栏满速运行
            if result.path == nil && Self.detectStuckManualFans() {
                errorMessage = "⚠️ 检测到风扇处于手动模式且无 daemon 托管！请安装并启动 daemon"
            }
            // daemon 不在了：不再尝试提权安装，提示用安装包（.pkg）装一次
            if result.path == nil && !isInstalling {
                installMessage = "后台服务未运行：请运行 FanCtrl 安装包（.pkg）安装。"
            }
        }
    }

    // MARK: - 安装 / 更新 daemon

    /// 请求 daemon 自我更新（daemon 已是 root，App 侧不需要任何授权）。
    ///
    /// 路径唯一：
    ///   1. 把 App 内嵌的二进制写进 `/usr/local/var/fanctrl/staging/`（安装包建的 root:admin 0775）
    ///   2. 通过 socket 发 `install_update`，由 daemon 自己校验、替换二进制并 bootout+bootstrap
    ///
    /// 所以后台服务必须先由安装包（.pkg）装好；App 不再尝试提权安装。
    func installDaemon(completion: ((String?) -> Void)? = nil) {
        guard !isInstalling else { return }
        guard let daemonPath = Bundle.main.url(forResource: "FanDaemon", withExtension: nil)?.path else {
            let msg = "App 内未找到 FanDaemon（请用安装包重新安装）"
            installMessage = msg
            completion?(msg)
            return
        }
        isInstalling = true
        installMessage = "正在请求 daemon 自更新…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let err = Self.requestDaemonSelfUpdate(embedded: daemonPath)
            DispatchQueue.main.async { self?.finishInstall(err, completion: completion) }
        }
    }

    /// 写 staging + 发 `install_update`。成功返回 nil，失败返回可读原因。
    private static func requestDaemonSelfUpdate(embedded: String) -> String? {
        let stagingDir = "/usr/local/var/fanctrl/staging"
        let staging = stagingDir + "/FanDaemon"

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: stagingDir, isDirectory: &isDir), isDir.boolValue else {
            return "没有 \(stagingDir)：请先安装 FanCtrl 安装包（.pkg）"
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: embedded)) else {
            return "读不到 App 内嵌的 FanDaemon"
        }
        do {
            try data.write(to: URL(fileURLWithPath: staging), options: .atomic)
        } catch {
            return "写入 staging 失败：\(error.localizedDescription)"
        }

        guard let sock = DaemonClient.findSocketPath() else {
            return "daemon 未运行：请先安装 FanCtrl 安装包（.pkg）"
        }
        // 只要 pong 或 error：中间的 status 广播会被跳过，否则会把广播误当成成功回复。
        let onlyAck: (ServerMessage) -> Bool = { $0.event == .pong || $0.event == .error }
        guard let reply = try? DaemonClient.request(ClientMessage(cmd: .installUpdate),
                                                   socketPath: sock, timeout: 3.0,
                                                   accept: onlyAck) else {
            return "daemon 没有响应"
        }
        if let err = reply.error { return err }
        return nil
    }

    /// 更新结果收尾：daemon 会在几秒内被 launchd 重启，这里稍等后校验落盘版本。
    private func finishInstall(_ err: String?, completion: ((String?) -> Void)?) {
        if let err {
            installMessage = "更新失败：\(err)"
            isInstalling = false
            completion?(err)
            return
        }
        installMessage = "✅ 已请求 daemon 自更新，等待重启…"
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.5) { [weak self] in
            let daemonBin = "/usr/local/libexec/fanctrl/FanDaemon"
            let installedHash = Self.sha256(of: URL(fileURLWithPath: daemonBin))
            let embeddedHash = Bundle.main.url(forResource: "FanDaemon", withExtension: nil)
                .flatMap { Self.sha256(of: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                if let embeddedHash, let installedHash, embeddedHash != installedHash {
                    self.installMessage = "⚠️ 更新已完成但版本校验不一致（可能被旧版覆盖），请重启 App 后重试"
                } else {
                    self.installMessage = "✅ daemon 已更新"
                }
                self.isInstalling = false
                self.poll()
                completion?(nil)
            }
        }
    }

    // MARK: - 卸载

    /// 卸载整个 FanCtrl：后台服务、配置、开机自启项、App 本体。
    ///
    /// 要删的系统级文件（`/Library/LaunchDaemons`、`/usr/local/libexec`、
    /// `/Applications/FanCtrl.app`）仍然交给 root 的 daemon 用一次性作业完成，
    /// 所以和更新一样不需要密码；用户级的开机自启项在这里顺手删掉。
    ///
    /// daemon 已经不在的话（被手动删了），退回一次性的管理员授权脚本 ——
    /// 那种状态下没有别的东西能以 root 身份删文件。
    func uninstallApp() {
        guard !isUninstalling else { return }
        isUninstalling = true
        installMessage = "正在卸载…"

        // 1) 先删自己的开机自启项（用户级，App 自己就有权限）
        if launchAtLogin {
            launchAtLogin = false
            toggleLaunchAtLogin()
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let err = Self.requestUninstall()
            DispatchQueue.main.async {
                guard let self else { return }
                if let err {
                    self.isUninstalling = false
                    self.installMessage = "卸载失败：\(err)"
                    return
                }
                self.installMessage = "已提交卸载，App 即将退出…"
                // 2) 等回复落地，然后自己退出；卸载作业会在 1.5 秒后删除 App 本体，
                //    那时本进程已经不在，不会留下"删了却还在跑"的残局。
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }

    /// 通过 daemon 提交卸载；daemon 不在则退回管理员授权脚本。
    private static func requestUninstall() -> String? {
        guard let sock = DaemonClient.findSocketPath() else {
            return runAdminUninstall()
        }
        let onlyAck: (ServerMessage) -> Bool = { $0.event == .pong || $0.event == .error }
        guard let reply = try? DaemonClient.request(ClientMessage(cmd: .uninstall),
                                                   socketPath: sock, timeout: 3.0,
                                                   accept: onlyAck) else {
            return runAdminUninstall()
        }
        return reply.error
    }

    /// 退路：daemon 不在时用一次管理员授权把该删的都删掉。
    private static func runAdminUninstall() -> String? {
        let script = """
        #!/bin/bash
        # FanCtrl 卸载（daemon 不可用时的退路，需一次管理员授权）
        for l in com.fanctrl.daemon com.fanctrl.updater com.fanctrl.uninstaller; do
            /bin/launchctl bootout "system/$l" 2>/dev/null
        done
        /bin/rm -f /Library/LaunchDaemons/com.fanctrl.daemon.plist \
                  /Library/LaunchDaemons/com.fanctrl.updater.plist \
                  /Library/LaunchDaemons/com.fanctrl.uninstaller.plist \
                  /etc/sudoers.d/fanctrl
        /bin/rm -rf /usr/local/libexec/fanctrl /usr/local/var/fanctrl \
                    /etc/fanctrl /var/run/fanctrl /Applications/FanCtrl.app
        """
        let path = "/tmp/fanctrl-uninstall-\(getpid()).sh"
        guard (try? script.write(toFile: path, atomically: true, encoding: .utf8)) != nil else {
            return "写卸载脚本失败"
        }
        chmod(path, 0o755)

        let apple = "do shell script \"/bin/bash '\(path)'\" with administrator privileges"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", apple]
        let pipe = Pipe()
        p.standardError = pipe
        do { try p.run() } catch { return "无法启动卸载脚本" }
        p.waitUntilExit()
        try? FileManager.default.removeItem(atPath: path)

        if p.terminationStatus != 0 {
            let detail = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return detail.isEmpty ? "卸载脚本执行失败" : detail
        }
        // 管理员脚本已经把 App 本体删了，自己也要退出
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApplication.shared.terminate(nil)
        }
        return nil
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
