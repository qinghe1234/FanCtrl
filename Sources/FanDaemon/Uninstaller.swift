import Foundation

/// 彻底卸载。
///
/// 和自更新同一套思路：要删的是系统级文件（`/Library/LaunchDaemons`、
/// `/usr/local/libexec`、`/Applications/FanCtrl.app`），只有 root 能删，
/// 而 daemon 本来就是 root —— 所以让它删自己，App 侧不需要任何授权。
///
///   App（普通用户）
///     └─ socket 发 {"cmd":"uninstall"}
///        └─ daemon（root）写一次性作业 /Library/LaunchDaemons/com.fanctrl.uninstaller.plist
///           └─ launchd 拉起 `FanDaemon --uninstall`
///              ├─ bootout 主 daemon + 删两个 plist
///              ├─ 等 1.5 秒，让 App 自己体面退出（它收到回复就会 quit）
///              ├─ 删 App 本体、二进制、staging、配置、socket 目录
///              └─ 删掉自己的作业，收工
enum Uninstaller {
    static let binaryPath = "/usr/local/libexec/fanctrl/FanDaemon"
    static let plistPath = "/Library/LaunchDaemons/com.fanctrl.daemon.plist"
    static let label = "com.fanctrl.daemon"

    static let updaterLabel = "com.fanctrl.updater"
    static let updaterPlistPath = "/Library/LaunchDaemons/com.fanctrl.updater.plist"

    static let uninstallerLabel = "com.fanctrl.uninstaller"
    static let uninstallerPlistPath = "/Library/LaunchDaemons/com.fanctrl.uninstaller.plist"

    static let appPath = "/Applications/FanCtrl.app"
    static let installDir = "/usr/local/libexec/fanctrl"
    static let stagingDir = "/usr/local/var/fanctrl"
    static let configDir = "/etc/fanctrl"
    static let runtimeDir = "/var/run/fanctrl"
    static let legacySudoers = "/etc/sudoers.d/fanctrl"

    // MARK: - daemon 侧

    /// 写好一次性卸载作业（不启动）。daemon 先回复客户端，再调用 `triggerJob()`。
    static func prepareJob() -> String? {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(uninstallerLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(binaryPath)</string>
                <string>--uninstall</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><false/>
            <key>ProcessType</key><string>Background</string>
        </dict>
        </plist>
        """
        do {
            try plist.write(toFile: uninstallerPlistPath, atomically: true, encoding: .utf8)
        } catch {
            return "写卸载作业失败：\(error.localizedDescription)"
        }
        chmod(uninstallerPlistPath, 0o644)
        chown(uninstallerPlistPath, 0, 0)
        return nil
    }

    /// 让 launchd 以 root 拉起卸载作业。它会先杀掉本 daemon。
    static func triggerJob() {
        _ = shell("/bin/launchctl", ["bootout", "system/" + uninstallerLabel])
        if shell("/bin/launchctl", ["bootstrap", "system", uninstallerPlistPath]) != 0 {
            _ = shell("/bin/launchctl", ["load", "-w", uninstallerPlistPath])
        }
    }

    // MARK: - 卸载作业侧：`FanDaemon --uninstall`

    static func run() -> Int32 {
        guard geteuid() == 0 else {
            log("需要 root 权限（该子命令只能由 launchd 以 root 拉起）")
            return 1
        }
        let fm = FileManager.default   // 卸载作业要删 App，自己不能被 App 的沙箱限制

        // 1) 先停 daemon，避免它继续 tick() 写 SMC，也释放 socket 文件
        _ = shell("/bin/launchctl", ["bootout", "system/" + label])
        _ = shell("/bin/launchctl", ["bootout", "system/" + updaterLabel])
        // 2) 先删两个 plist：这样即使后面出错，daemon 也不会被 launchd 重新拉起
        remove(fm, plistPath)
        remove(fm, updaterPlistPath)
        remove(fm, legacySudoers)

        // 3) 等 App 退出。App 收到 {"event":"pong"} 后会自己 terminate，
        //    这里留足时间再删它的 bundle —— 删一个正在运行的 bundle 会留下
        //    "图标还在但点不开"的残局。
        Thread.sleep(forTimeInterval: 1.5)
        remove(fm, appPath)

        // 4) 后台服务的文件
        remove(fm, installDir)
        remove(fm, stagingDir)
        remove(fm, configDir)
        remove(fm, runtimeDir)

        log("FanCtrl 已卸载（后台服务、配置、App 本体）")
        // 5) 最后删掉自己的作业（bootout 会连自己一起结束）
        remove(fm, uninstallerPlistPath)
        _ = shell("/bin/launchctl", ["bootout", "system/" + uninstallerLabel])
        return 0
    }

    private static func remove(_ fm: FileManager, _ path: String) {
        guard fm.fileExists(atPath: path) else { return }
        do {
            try fm.removeItem(atPath: path)
            log("已删除 \(path)")
        } catch {
            // 目录里可能有系统锁定的文件，尽力而为
            _ = shell("/bin/rm", ["-rf", path])
            log("已强制删除 \(path)")
        }
    }

    @discardableResult
    private static func shell(_ path: String, _ arguments: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// 卸载作业的标准输出由 launchd 收走，这里只用于本地手动调试。
    private static func log(_ message: String) {
        print(message)
        fflush(stdout)
    }
}