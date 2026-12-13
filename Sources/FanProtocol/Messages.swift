import Foundation

/// 风扇快照（用于状态上报）。
public struct FanSnapshot: Codable, Equatable, Sendable {
    public var index: Int
    public var actual: Double
    public var target: Double
    public var min: Double
    public var max: Double
    public var modeKey: Int

    public init(index: Int, actual: Double, target: Double, min: Double, max: Double, modeKey: Int) {
        self.index = index
        self.actual = actual
        self.target = target
        self.min = min
        self.max = max
        self.modeKey = modeKey
    }
}

/// 温度快照。
public struct TempSnapshot: Codable, Equatable, Sendable {
    public var key: String
    public var celsius: Double

    public init(key: String, celsius: Double) {
        self.key = key
        self.celsius = celsius
    }
}

/// daemon 完整状态（每秒广播给客户端）。
public struct DaemonStatus: Codable, Equatable, Sendable {
    public var version: String
    /// 只读模式（开发调试用，不写 SMC）。
    public var readOnly: Bool
    /// 写 SMC 是否可用（root 且机型支持）。
    public var canWrite: Bool
    public var mode: FanMode
    /// 热护栏是否处于触发锁存状态。
    public var guardTripped: Bool
    /// 全部温度中的最高值。
    public var hottest: Double?
    public var fans: [FanSnapshot]
    /// 热点类温度（Tp*），已按温度降序。
    public var hotTemps: [TempSnapshot]
    /// 全部温度传感器（按温度降序）。可选：旧版 daemon 不发送此字段时解码不报错。
    public var temps: [TempSnapshot]?
    public var policy: FanPolicy
    public var lastError: String?
    public var daemonUptime: TimeInterval
    /// 整机功耗（W，SMC PSTR）。可选：旧版 daemon / 不支持的机型为 nil。
    public var systemWatts: Double?
    /// 充进电池的功率（W，IOKit BatteryPower）。未充电时≈0。
    public var chargingWatts: Double?
    /// 适配器输入总功率（W，IOKit SystemPowerIn / SMC PDTR）。用电池时为 nil 或 0。
    public var adapterWatts: Double?
    /// 电池放电功率（W，SMC Pb0f）。用电池时为正。
    public var batteryWatts: Double?
    /// 系统是否报告正在充电。
    public var isCharging: Bool?

    public init(version: String, readOnly: Bool, canWrite: Bool, mode: FanMode, guardTripped: Bool,
                hottest: Double?, fans: [FanSnapshot], hotTemps: [TempSnapshot],
                temps: [TempSnapshot]? = nil,
                policy: FanPolicy, lastError: String?, daemonUptime: TimeInterval,
                systemWatts: Double? = nil, chargingWatts: Double? = nil,
                adapterWatts: Double? = nil, batteryWatts: Double? = nil,
                isCharging: Bool? = nil) {
        self.version = version
        self.readOnly = readOnly
        self.canWrite = canWrite
        self.mode = mode
        self.guardTripped = guardTripped
        self.hottest = hottest
        self.fans = fans
        self.hotTemps = hotTemps
        self.temps = temps
        self.policy = policy
        self.lastError = lastError
        self.daemonUptime = daemonUptime
        self.systemWatts = systemWatts
        self.chargingWatts = chargingWatts
        self.adapterWatts = adapterWatts
        self.batteryWatts = batteryWatts
        self.isCharging = isCharging
    }
}

/// 客户端 → daemon 请求。
public struct ClientMessage: Codable, Equatable, Sendable {
    public enum Cmd: String, Codable, Sendable {
        case ping = "ping"
        case getStatus = "get_status"
        case setPolicy = "set_policy"
        /// 请求 daemon 用 staging 里的二进制替换自己并重启。
        /// 由已经以 root 身份运行的 daemon 执行，App 侧不需要任何授权。
        case installUpdate = "install_update"
        /// 请求彻底卸载：由 root 的一次性作业删除后台服务、配置与 App 本体。
        /// 与 install_update 同理——删除系统级文件需要 root，而 daemon 本来就是 root。
        case uninstall = "uninstall"
    }

    public var cmd: Cmd
    public var policy: FanPolicy?

    public init(cmd: Cmd, policy: FanPolicy? = nil) {
        self.cmd = cmd
        self.policy = policy
    }
}

/// daemon → 客户端消息。
public struct ServerMessage: Codable, Equatable, Sendable {
    public enum Event: String, Codable, Sendable {
        case pong = "pong"
        case status = "status"
        case error = "error"
    }

    public var event: Event
    public var status: DaemonStatus?
    public var error: String?

    public init(event: Event, status: DaemonStatus? = nil, error: String? = nil) {
        self.event = event
        self.status = status
        self.error = error
    }
}

/// 协议编解码：JSON 行（每条消息一行，\n 结尾）。
public enum ProtoCodec {
    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    public static let decoder = JSONDecoder()

    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    public static func decodeLine<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }
}
