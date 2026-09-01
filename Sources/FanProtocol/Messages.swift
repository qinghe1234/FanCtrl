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

    public init(version: String, readOnly: Bool, canWrite: Bool, mode: FanMode, guardTripped: Bool,
                hottest: Double?, fans: [FanSnapshot], hotTemps: [TempSnapshot],
                temps: [TempSnapshot]? = nil,
                policy: FanPolicy, lastError: String?, daemonUptime: TimeInterval) {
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
    }
}

/// 客户端 → daemon 请求。
public struct ClientMessage: Codable, Equatable, Sendable {
    public enum Cmd: String, Codable, Sendable {
        case ping = "ping"
        case getStatus = "get_status"
        case setPolicy = "set_policy"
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
