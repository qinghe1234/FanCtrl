import Foundation

/// daemon 自我更新。
///
/// 流程（全程不需要任何授权，因为发起方本身就是 root）：
///
///   App（普通用户）
///     └─ 把新版二进制写进 /usr/local/var/fanctrl/staging/FanDaemon（root:admin 0775）
///        └─ 通过 socket 发 `{"cmd":"install_update"}`
///           └─ daemon（root）校验 staging → 写一个一次性的 updater 作业
///              └─ launchd 以 root 拉起 `FanDaemon --install-update`
///                 ├─ 原子替换 /usr/local/libexec/fanctrl/FanDaemon（chown root:wheel + 重签）
///                 ├─ bootout + bootstrap 主 daemon（换二进制必须重新注册，否则启动约束杀进程）
///                 └─ 清掉自己的临时作业
///
/// 为什么要单独起一个 launchd 作业：`bootout` 主 daemon 会连带杀掉该作业的整个
/// 进程树（resource coalition），更新者若在树内就会把自己一起杀掉，剩下一半更新。
enum UpdateInstaller {
    static let stagingPath = "/usr/local/var/fanctrl/staging/FanDaemon"
    static let binaryPath = "/usr/local/libexec/fanctrl/FanDaemon"
    static let plistPath = "/Library/LaunchDaemons/com.fanctrl.daemon.plist"
    static let label = "com.fanctrl.daemon"

    /// 一次性的更新作业：跑完即退，不常驻。
    static let updaterLabel = "com.fanctrl.updater"
    static let updaterPlistPath = "/Library/LaunchDaemons/com.fanctrl.updater.plist"

    // MARK: - daemon 侧：准备并触发更新

    /// 校验 staging 里的候选二进制；有问题返回原因，没问题返回 nil。
    static func validateStaging() -> String? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: stagingPath) else {
            return "staging 里没有 FanDaemon（\(stagingPath)）"
        }
        guard let type = attrs[.type] as? FileAttributeType, type == .typeRegular else {
            return "staging 里的 FanDaemon 不是普通文件"
        }
        guard let size = attrs[.size] as? NSNumber, size.intValue > 200_000 else {
            return "staging 里的 FanDaemon 尺寸异常（\(attrs[.size] ?? "?"))"
        }
        // 只接受 root 或 admin 目录写进来的文件：目录本身是 root:admin 0775，
        // 其他人没有写权限，这里再挡一道符号链接。
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: stagingPath), options: .mappedIfSafe),
              data.count > 4 else {
            return "读不到 staging 里的 FanDaemon"
        }
        return nil
    }

    /// 写好一次性更新作业（不启动）。daemon 先回复客户端，再调用 `triggerUpdater()`。
    static func prepareUpdaterJob() -> String? {
        if let err = validateStaging() { return err }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(updaterLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(binaryPath)</string>
                <string>--install-update</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><false/>
            <key>ProcessType</key><string>Background</string>
        </dict>
        </plist>
        """
        do {
            try plist.write(toFile: updaterPlistPath, atomically: true, encoding: .utf8)
        } catch {
            return "写更新作业失败：\(error.localizedDescription)"
        }
        chmod(updaterPlistPath, 0o644)
        chown(updaterPlistPath, 0, 0)
        return nil
    }

    /// 让 launchd 以 root 拉起更新作业。它会先杀掉本 daemon，再把自己替换掉。
    static func triggerUpdater() {
        _ = shell("/bin/launchctl", ["bootout", "system/" + updaterLabel])
        if shell("/bin/launchctl", ["bootstrap", "system", updaterPlistPath]) != 0 {
            _ = shell("/bin/launchctl", ["load", "-w", updaterPlistPath])
        }
    }

    // MARK: - 更新作业侧：`FanDaemon --install-update`

    static func run() -> Int32 {
        guard geteuid() == 0 else {
            log("需要 root 权限（该子命令只能由 launchd 以 root 拉起）")
            return 1
        }
        let fm = FileManager.default

        if let err = validateStaging() {
            log(err)
            finishUpdaterJob()
            return 2
        }

        // 1) 先拷成同目录的临时文件，再原子替换：正在运行的旧进程不会读到半个文件
        let tmpPath = binaryPath + ".new"
        try? fm.removeItem(atPath: tmpPath)
        do {
            try fm.copyItem(atPath: stagingPath, toPath: tmpPath)
        } catch {
            log("复制到 \(tmpPath) 失败：\(error.localizedDescription)")
            finishUpdaterJob()
            return 3
        }
        // 属主必须是 root:wheel —— staging 里的文件是普通用户写的（apple:wheel），
        // 系统级 LaunchDaemon 的可执行文件属于非 root 时 launchd 会直接 spawn failed。
        _ = shell("/usr/sbin/chown", ["root:wheel", tmpPath])
        chmod(tmpPath, 0o755)
        // 换了二进制就得重签（ad-hoc），否则 launchd 的启动约束会拒绝它
        _ = shell("/usr/bin/codesign", ["--force", "--sign", "-", tmpPath])

        // 2) 原子替换
        do {
            _ = try fm.replaceItemAt(URL(fileURLWithPath: binaryPath),
                                     withItemAt: URL(fileURLWithPath: tmpPath))
        } catch {
            if shell("/bin/mv", ["-f", tmpPath, binaryPath]) != 0 {
                log("替换 \(binaryPath) 失败：\(error.localizedDescription)")
                finishUpdaterJob()
                return 4
            }
        }
        _ = shell("/usr/sbin/chown", ["root:wheel", binaryPath])
        chmod(binaryPath, 0o755)

        // 3) plist 缺失时补一份
        if !fm.fileExists(atPath: plistPath) { writePlist() }

        // 4) bootout + bootstrap 而不是 kickstart：
        //    二进制 cdhash 变了，launchd 会按上次注册的启动约束把新进程
        //    以 "SIGKILL (Code Signature Invalid) / Launch Constraint Violation" 杀掉。
        _ = shell("/bin/launchctl", ["bootout", "system/" + label])
        Thread.sleep(forTimeInterval: 0.8)
        if shell("/bin/launchctl", ["bootstrap", "system", plistPath]) != 0 {
            _ = shell("/bin/launchctl", ["load", "-w", plistPath])
        }
        _ = shell("/bin/launchctl", ["kickstart", "-k", "system/" + label])

        log("daemon 已更新为 staging 中的版本")
        try? fm.removeItem(atPath: stagingPath)
        finishUpdaterJob()
        return 0
    }

    /// 清掉一次性作业自身（删 plist + bootout，最后一步会连自己一起结束）。
    private static func finishUpdaterJob() {
        try? FileManager.default.removeItem(atPath: updaterPlistPath)
        _ = shell("/bin/launchctl", ["bootout", "system/" + updaterLabel])
    }

    private static func writePlist() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key>
            <array><string>\(binaryPath)</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key>
            <dict><key>SuccessfulExit</key><false/></dict>
            <key>ProcessType</key><string>Background</string>
        </dict>
        </plist>
        """
        try? plist.write(toFile: plistPath, atomically: true, encoding: .utf8)
        chmod(plistPath, 0o644)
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

    private static func log(_ message: String) {
        // 注意：stdout 可能被调用方接成管道，对管道调 synchronizeFile() 会抛
        // NSFileHandleOperationException 直接 abort，所以只用 print + fflush。
        print(message)
        fflush(stdout)
    }
}
