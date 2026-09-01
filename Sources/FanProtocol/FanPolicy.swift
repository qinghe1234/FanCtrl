import Foundation

/// 控制模式。
public enum FanMode: String, Codable, Sendable {
    /// 交还系统自动控制（写 F0Md=0）
    case auto = "auto"
    /// 手动固定转速（manualTarget）
    case manual = "manual"
    /// 满速：每个风扇按其自身最大转速运行
    case max = "max"
    /// 60%：每个风扇按其自身最大转速的 60% 运行
    case percent60 = "percent60"

    /// 界面显示名
    public var displayName: String {
        switch self {
        case .auto: return "系统自动"
        case .manual: return "手动"
        case .max: return "满速"
        case .percent60: return "60%"
        }
    }
}

/// 完整控制策略（daemon 持久化、App 可编辑）。
public struct FanPolicy: Codable, Equatable, Sendable {
    public var mode: FanMode
    public var manualTarget: Double
    /// 热护栏上限（°C），硬上限 105。
    public var tempCeiling: Double
    /// 护栏解除需要回落到 ceiling 以下多少度。
    public var guardCoolDelta: Double

    public init(mode: FanMode = .auto,
                manualTarget: Double = 2500,
                tempCeiling: Double = 100,
                guardCoolDelta: Double = 5) {
        self.mode = mode
        self.manualTarget = manualTarget
        self.tempCeiling = tempCeiling
        self.guardCoolDelta = guardCoolDelta
    }

    /// 策略合法性检查，返回错误消息；nil 表示合法。
    public func validate(fanMin: Double?, fanMax: Double?) -> String? {
        if tempCeiling < 85 || tempCeiling > 105 { return "护栏温度必须在 85–105°C 之间" }
        if manualTarget < 0 || manualTarget > 20000 { return "手动转速必须在 0–20000 RPM 之间" }
        if mode == .manual, let lo = fanMin, let hi = fanMax, manualTarget < lo || manualTarget > hi {
            return "手动转速必须在风扇范围 \(Int(lo))–\(Int(hi)) RPM 内"
        }
        return nil
    }

    /// 按模式与单风扇范围计算该风扇的目标转速；auto 返回 nil（系统控制）。
    public func targetRPM(fanMin: Double, fanMax: Double) -> Double? {
        switch mode {
        case .auto: return nil
        case .manual: return min(max(manualTarget, fanMin), fanMax)
        case .max: return fanMax
        case .percent60: return min(max(fanMax * 0.6, fanMin), fanMax)
        }
    }
}
