import Foundation
import Darwin
import SMCCore
import FanProtocol

public let kFanCtrlVersion = "0.8.3"

/// daemon 控制器：1s 控制循环 + 热护栏 + SMC 写入 + socket 服务 + 配置持久化。
public final class DaemonController {
    /// 只读模式：不写 SMC，用于无 root 的开发调试（App 会显示只读徽标）。
    public let readOnly: Bool

    /// 生产路径（root）：/etc/fanctrl、/var/run/fanctrl
    /// 只读路径（用户）：~/.fanctrl
    public let configDir: String
    public let socketPath: String

    private let queue = DispatchQueue(label: "fanctrl.daemon", qos: .utility)
    private var smc: SMCConnection?
    private var reader: SensorReader?
    private var powerReader: PowerReader?
    private var socketServer: SocketServer?
    private var timer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []

    private let policyLock = NSLock()
    private var policy: FanPolicy
    private var guardTripped = false
    private var canWrite = false
    private var lastError: String?
    private let startedAt = Date()
    private var writeFailureReported = false
    private var latestStatus: DaemonStatus?

    public init(readOnly: Bool) {
        self.readOnly = readOnly
        if readOnly {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            configDir = (home as NSString).appendingPathComponent(".fanctrl")
            socketPath = (configDir as NSString).appendingPathComponent("fanctrl.sock")
        } else {
            configDir = "/etc/fanctrl"
            socketPath = "/var/run/fanctrl/fanctrl.sock"
        }
        policy = Self.loadPolicy(configDir: configDir) ?? FanPolicy()
    }

    // MARK: - 启动

    public func start() {
        // SMC 初始化（读不需要特权）
        do {
            let c = try SMCConnection()
            let r = SensorReader(smc: c)
            try r.discover()
            smc = c
            reader = r
            powerReader = PowerReader(smc: c)
            powerReader?.discover()
            lastError = "发现 \(r.tempKeys.count) 个温度传感器、\(r.fanCount) 个风扇"
        } catch {
            lastError = "SMC 初始化失败：\(error)"
        }

        // 配置自动修复：文件存在但无法解码（旧版本/损坏格式）→ 用默认策略重写
        let configPath = Self.configPath(configDir: configDir)
        if FileManager.default.fileExists(atPath: configPath) && Self.loadPolicy(configDir: configDir) == nil {
            persistPolicy()
            lastError = "配置文件无法解码，已用默认策略重写 \(configPath)"
        }

        // 风扇范围信息用于策略校验
        let (fanMin, fanMax) = fanRange()
        if let msg = policy.validate(fanMin: fanMin, fanMax: fanMax) {
            lastError = "策略配置无效（\(msg)），已回退到系统自动"
            policy.mode = .auto
            persistPolicy()
        }

        // socket 服务
        do {
            try FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
            let allowed = Self.allowedUIDs(configDir: configDir, readOnly: readOnly)
            let server = SocketServer(path: socketPath, allowedUIDs: allowed) { [weak self] line in
                self?.handle(line: line)
            }
            try server.start()
            socketServer = server
        } catch {
            lastError = "socket 服务启动失败：\(error)"
        }

        // 1s 控制循环
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t

        installSignalHandlers()

        // 首次状态广播
        queue.async { [weak self] in self?.tick() }
    }

    // MARK: - 控制循环

    private func tick() {
        defer { broadcastStatus() }

        guard let smc = smc, let reader = reader else {
            if lastError == nil { lastError = "SMC 不可用" }
            return
        }

        let temps = reader.readTemps()
        let fans = reader.readFans()
        let power = powerReader?.read()
        let hottest = temps.values.max()

        // ---- 热护栏：超温强制交还系统控制，直到冷却到 ceiling - coolDelta ----
        if let hottest {
            if guardTripped {
                if hottest <= policy.tempCeiling - policy.guardCoolDelta {
                    guardTripped = false
                    lastError = "护栏解除：温度已回落到安全区"
                }
            } else if hottest >= policy.tempCeiling {
                guardTripped = true
                policyLock.lock(); policy.mode = .auto; policyLock.unlock()
                lastError = "⚠️ 护栏触发：最高 \(Int(hottest))°C ≥ \(Int(policy.tempCeiling))°C，强制交还系统控制"
                persistPolicy()
            }
        }

        // ---- 应用（写 SMC）：护栏触发时强制系统自动 ----
        if guardTripped {
            policyLock.lock(); policy.mode = .auto; policyLock.unlock()
        }
        apply(smc: smc, reader: reader, fans: fans)

        // ---- 缓存状态 ----
        let sortedHot = temps.filter { $0.key.hasPrefix("Tp") }
            .sorted { $0.value > $1.value }
            .map { TempSnapshot(key: $0.key, celsius: $0.value) }
        let allTemps = temps.sorted { $0.value > $1.value }
            .map { TempSnapshot(key: $0.key, celsius: $0.value) }
        latestStatus = DaemonStatus(
            version: kFanCtrlVersion,
            readOnly: readOnly,
            canWrite: canWrite,
            mode: snapshotPolicy().mode,
            guardTripped: guardTripped,
            hottest: hottest,
            fans: fans.map { FanSnapshot(index: $0.index, actual: $0.actual, target: $0.target,
                                         min: $0.min, max: $0.max, modeKey: $0.modeKey) },
            hotTemps: sortedHot,
            temps: allTemps,
            policy: snapshotPolicy(),
            lastError: lastError,
            daemonUptime: Date().timeIntervalSince(startedAt),
            systemWatts: power?.totalWatts,
            chargingWatts: power?.chargeWatts,
            adapterWatts: power?.adapterWatts,
            batteryWatts: power?.batteryWatts,
            isCharging: power?.isCharging
        )
    }

    // MARK: - 写 SMC

    private func apply(smc: SMCConnection, reader: SensorReader, fans: [FanStatus]) {
        guard !readOnly else { return }

        let p = snapshotPolicy()
        var allOK = true
        for i in 0..<reader.fanCount {
            guard let names = reader.fanKeyNames[i],
                  let fan = fans.first(where: { $0.index == i }) else { continue }

            if let target = p.targetRPM(fanMin: fan.min, fanMax: fan.max) {
                // 手动/满速/60%：保持 manual 模式并写入目标（每 tick 重写对抗 thermalmonitord 抢回）
                let ok = writeManual(smc: smc, names: names, target: target)
                if !ok { allOK = false }
            } else {
                // 系统自动：确保 mode=0
                let ok = ((try? smc.writeUInt8(names.md, 0)) ?? false)
                if !ok { allOK = false }
            }
        }

        canWrite = allOK
        if !allOK {
            if !writeFailureReported {
                writeFailureReported = true
                lastError = "⚠️ SMC 写入失败：风扇保持系统控制（需要 root 且机型支持）"
            }
        } else {
            writeFailureReported = false
            // 清除过期的写入失败消息（写入已恢复正常）
            if lastError?.hasPrefix("⚠️ SMC 写入失败") == true {
                lastError = nil
            }
        }
    }

    /// 写入手动模式 + 目标转速，带回读校验；失败走 Ftst 解锁路径（部分机型）。
    private func writeManual(smc: SMCConnection, names: FanKeyNames, target: Double) -> Bool {
        switch writeManualOnce(smc: smc, names: names, target: target) {
        case .ok:
            return true
        case .permissionDenied:
            // 无 root 权限时 Ftst 重试是徒劳的，直接失败，避免每 tick 空转 2.5s
            return false
        case .failed:
            // 两阶段自发现：写 Ftst=1 解锁后重试（M4 等机型）
            guard (try? smc.keyInfo("Ftst")) != nil else { return false }
            _ = try? smc.writeUInt8("Ftst", 1)
            Thread.sleep(forTimeInterval: 0.5)
            for _ in 0..<20 {
                if writeManualOnce(smc: smc, names: names, target: target) == .ok { return true }
                Thread.sleep(forTimeInterval: 0.1)
            }
            return false
        }
    }

    private enum WriteOutcome {
        case ok
        case permissionDenied
        case failed
    }

    private func writeManualOnce(smc: SMCConnection, names: FanKeyNames, target: Double) -> WriteOutcome {
        do {
            guard try smc.writeUInt8(names.md, 1),
                  try smc.writeFloat(names.tg, Float(target)) else { return .failed }
        } catch SMCError.notPermitted {
            return .permissionDenied
        } catch {
            return .failed
        }
        // 回读校验模式键
        guard let md = try? smc.read(names.md)?.uint else { return .failed }
        return md == 1 ? .ok : .failed
    }

    // MARK: - socket 消息处理
    // 所有状态变更统一投递到 daemon 队列串行执行，避免与 1s 控制循环竞态。

    private func handle(line: String) {
        queue.async { [weak self] in self?.handleSync(line: line) }
    }

    private func handleSync(line: String) {
        guard let data = line.data(using: .utf8),
              let msg = try? ProtoCodec.decodeLine(ClientMessage.self, from: data) else {
            reply(error: "无法解析请求")
            return
        }
        switch msg.cmd {
        case .ping:
            reply(event: .pong)
        case .getStatus:
            replyStatus()
        case .setPolicy:
            guard let newPolicy = msg.policy else {
                reply(error: "缺少 policy")
                return
            }
            applyNewPolicySync(newPolicy)
        case .installUpdate:
            // App 把新二进制放进 staging 后发这条命令；真正的替换交给 root 的
            // 一次性 launchd 作业去做（bootout 主 daemon 会杀掉同一作业的进程树）。
            if let err = UpdateInstaller.prepareUpdaterJob() {
                reply(error: err)
                return
            }
            // 先把回复送出去，再触发更新作业——作业一起来就会把我们杀掉。
            reply(event: .pong)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
                UpdateInstaller.triggerUpdater()
            }
        case .uninstall:
            // 与自更新同一套机制：要删的都是 root 的系统级文件，交给一次性作业。
            if let err = Uninstaller.prepareJob() {
                reply(error: err)
                return
            }
            // 先回复，App 收到后会自己退出；作业等 1.5 秒再删 App 本体。
            reply(event: .pong)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                Uninstaller.triggerJob()
            }
        }
    }

    private func applyNewPolicySync(_ newPolicy: FanPolicy) {
        // 护栏触发期间只允许交还自动
        if guardTripped && newPolicy.mode != .auto {
            reply(error: "护栏触发中，仅可切换回系统自动")
            return
        }
        let (fanMin, fanMax) = fanRange()
        if let msg = newPolicy.validate(fanMin: fanMin, fanMax: fanMax) {
            reply(error: "策略无效：\(msg)")
            return
        }
        policyLock.lock()
        policy = newPolicy
        policyLock.unlock()
        persistPolicy()
        tick()          // 立即刷新状态并广播，让 set_policy 的回复反映新策略
        replyStatus()
    }

    private func reply(event: ServerMessage.Event = .status, error: String? = nil) {
        var serverMsg: ServerMessage
        if event == .status {
            serverMsg = ServerMessage(event: .status, status: latestStatus, error: nil)
        } else if event == .error {
            serverMsg = ServerMessage(event: .error, error: error)
        } else {
            serverMsg = ServerMessage(event: .pong)
        }
        // 单客户端场景：直接通过 broadcast 送达
        if let data = try? ProtoCodec.encodeLine(serverMsg) {
            socketServer?.broadcast(data)
        }
    }

    private func replyStatus() {
        if let data = try? ProtoCodec.encodeLine(ServerMessage(event: .status, status: latestStatus)) {
            socketServer?.broadcast(data)
        }
    }

    private func broadcastStatus() {
        guard let status = latestStatus,
              let data = try? ProtoCodec.encodeLine(ServerMessage(event: .status, status: status)) else { return }
        socketServer?.broadcast(data)
    }

    // MARK: - 工具

    private func snapshotPolicy() -> FanPolicy {
        policyLock.lock()
        defer { policyLock.unlock() }
        return policy
    }

    private func fanRange() -> (Double?, Double?) {
        guard let reader = reader, let fan0 = reader.fanKeyNames[0],
              let mn = try? reader.smc.read(fan0.mn)?.float,
              let mx = try? reader.smc.read(fan0.mx)?.float else { return (nil, nil) }
        return (mn, mx)
    }

    // MARK: - 配置持久化

    private static func configPath(configDir: String) -> String {
        (configDir as NSString).appendingPathComponent("config.json")
    }

    private static func loadPolicy(configDir: String) -> FanPolicy? {
        let path = configPath(configDir: configDir)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        struct ConfigFile: Codable { var allowedUIDs: [Int]?; var policy: FanPolicy? }
        guard let cfg = try? ProtoCodec.decoder.decode(ConfigFile.self, from: data) else { return nil }
        return cfg.policy
    }

    private func persistPolicy() {
        let path = Self.configPath(configDir: configDir)
        struct ConfigFile: Codable { var allowedUIDs: [Int]; var policy: FanPolicy }
        let uids = Self.allowedUIDs(configDir: configDir, readOnly: readOnly)
        let cfg = ConfigFile(allowedUIDs: uids.map { Int($0) }, policy: snapshotPolicy())
        guard let data = try? ProtoCodec.encoder.encode(cfg) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// 允许连接的 UID 集合：从配置读取（过滤掉 0=root，root 不是合法客户端）；
    /// 缺失/无效时使用当前进程用户（root daemon 场景由安装脚本写入安装用户）。
    private static func allowedUIDs(configDir: String, readOnly: Bool) -> Set<uid_t> {
        let path = configPath(configDir: configDir)
        struct ConfigFile: Codable { var allowedUIDs: [Int]?; var policy: FanPolicy? }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let cfg = try? ProtoCodec.decoder.decode(ConfigFile.self, from: data),
           let uids = cfg.allowedUIDs, !uids.isEmpty {
            let filtered = uids.map { uid_t($0) }.filter { $0 != 0 }
            if !filtered.isEmpty { return Set(filtered) }
            // 配置里只有 0（误用 sudo ./install.sh 写入）→ 落到下面的回退扫描
        }
        // 回退：只读模式用当前用户；root 模式用第一个非 root 登录用户（uid>=500 的第一个）
        if readOnly {
            return Set([getuid()])
        }
        let users = (try? FileManager.default.contentsOfDirectory(atPath: "/Users")) ?? []
        for name in users where name != "Shared" && !name.hasPrefix(".") {
            if let uid = try? Self.uidForUser(name), uid >= 500 {
                return Set([uid_t(uid)])
            }
        }
        return Set()
    }

    private static func uidForUser(_ name: String) throws -> Int {
        var uid: Int = -1
        try name.withCString { cstr in
            guard let p = getpwnam(cstr) else { throw NSError(domain: "FanCtrl", code: 1) }
            uid = Int(p.pointee.pw_uid)
        }
        return uid
    }

    // MARK: - 优雅退出

    private func installSignalHandlers() {
        // 忽略 SIGPIPE：向已断开的客户端 socket 写数据时不能让进程被杀死
        signal(SIGPIPE, SIG_IGN)
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            src.setEventHandler { [weak self] in
                self?.shutdown()
            }
            src.resume()
            signalSources.append(src)
        }
    }

    /// 退出前把所有风扇交还系统控制（避免"留砖"）。
    public func shutdown() {
        if !readOnly, let smc = smc, let reader = reader {
            for names in reader.fanKeyNames.values {
                _ = try? smc.writeUInt8(names.md, 0)
            }
            _ = try? smc.writeUInt8("Ftst", 0)
        }
        timer?.cancel()
        socketServer?.stop()
        exit(0)
    }
}
