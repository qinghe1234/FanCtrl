import Foundation
import IOKit

/// 一次功耗采样（单位：瓦特）。
///
/// 数据来自两个地方，互为补充：
/// - **SMC**（`PSTR` / `Pb0f` / `PDTR`）：采样快、连续，适合做曲线；
/// - **IOKit `AppleSmartBattery` 的 `PowerTelemetryData`**：电池侧功率唯一可靠的来源。
///
/// 电池充电功率在 SMC 里没有对应 key —— `Pb0f`（≈`PPBR`）只是电池**放电**功率，
/// 充电时它接近 0；插电时真正充进电池的功率只出现在
/// `PowerTelemetryData.BatteryPower`（毫瓦）。
public struct PowerSample: Equatable, Sendable {
    /// 整机功耗（SMC `PSTR`）：机器自身消耗，插电/用电池都有值。
    public let systemWatts: Double?
    /// 充进电池的功率（`PowerTelemetryData.BatteryPower`），未充电时≈0。
    public let chargeWatts: Double?
    /// 适配器输入总功率（`PowerTelemetryData.SystemPowerIn`，与 SMC `PDTR` 一致）。
    public let adapterWatts: Double?
    /// 电池对外放电功率（SMC `Pb0f`），用电池时为正。
    public let batteryWatts: Double?
    /// 系统是否报告正在充电。
    public let isCharging: Bool

    public init(
        systemWatts: Double?,
        chargeWatts: Double?,
        adapterWatts: Double?,
        batteryWatts: Double?,
        isCharging: Bool
    ) {
        self.systemWatts = systemWatts
        self.chargeWatts = chargeWatts
        self.adapterWatts = adapterWatts
        self.batteryWatts = batteryWatts
        self.isCharging = isCharging
    }

    /// 用于展示的"整机功耗"：优先 PSTR，缺失时退回适配器输入 / 电池放电功率。
    public var totalWatts: Double? {
        if let s = systemWatts, s > 0.1 { return s }
        if let a = adapterWatts, a > 0.1 { return a }
        return batteryWatts
    }

    /// 确实在充电：系统说在充，且充进电池的功率 > 1 W（含"充满后涓流"为 false）。
    public var isChargingMeaningfully: Bool {
        isCharging && (chargeWatts ?? 0) > 1.0
    }
}

/// 功耗读取（只读，无需 root）。
///
/// SMC 侧 key 均为 `flt`（4 字节小端 float，单位 W）：
/// - `PSTR`：整机总功耗，本机 M1 Max 实测 25–40 W 随负载变化
/// - `PDTR`：适配器输入功率（用电池时为 0）
/// - `Pb0f` / `PPBR`：电池**放电**功率（充电时≈0，不是充电功率）
///
/// 充电功率只能从 IOKit 拿：`AppleSmartBattery` → `PowerTelemetryData`（单位 mW），
/// 其中 `SystemPowerIn ≈ SystemLoad + BatteryPower`，三项自洽。
public final class PowerReader {
    public let smc: SMCConnection

    private var systemKey: String?
    private var batteryKey: String?
    private var dcKey: String?

    /// 功耗合理性窗口：过滤固件哨兵值。
    public static let minPlausibleWatts: Double = 0.05
    public static let maxPlausibleWatts: Double = 400

    public init(smc: SMCConnection) {
        self.smc = smc
    }

    /// 探测本机可用的功耗 key。开机后调用一次。
    public func discover() {
        systemKey = firstExisting(["PSTR"])
        batteryKey = firstExisting(["Pb0f", "PPBR", "PBAT"])
        dcKey = firstExisting(["PDTR"])
    }

    /// 当前是否至少有一条可用数据（SMC 或电池遥测）。
    public var isAvailable: Bool {
        systemKey != nil || batteryKey != nil || dcKey != nil || Self.batteryTelemetry() != nil
    }

    /// 读取一次功耗快照。
    public func read() -> PowerSample {
        let telemetry = Self.batteryTelemetry()
        return PowerSample(
            systemWatts: watts(systemKey),
            chargeWatts: telemetry?.chargeWatts,
            adapterWatts: telemetry?.adapterWatts ?? watts(dcKey),
            batteryWatts: watts(batteryKey),
            isCharging: telemetry?.isCharging ?? false
        )
    }

    // MARK: - 电池遥测（IOKit）

    struct BatteryTelemetry {
        let isCharging: Bool
        let adapterWatts: Double?
        let chargeWatts: Double?
    }

    /// 读 `AppleSmartBattery` 的 `PowerTelemetryData`。读不到返回 nil（台式机/无电池）。
    ///
    /// 每次调用都要重新查服务：电池状态在睡眠、热插拔后可能换了对象。
    static func batteryTelemetry() -> BatteryTelemetry? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var raw: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let properties = raw?.takeRetainedValue() as? [String: Any] else { return nil }

        let chargingFlag = (properties["IsCharging"] as? NSNumber)?.boolValue
            ?? (properties["IsCharging"] as? Bool)
            ?? false
        let telemetry = properties["PowerTelemetryData"] as? [String: Any]

        func milliwattsToWatts(_ key: String) -> Double? {
            guard let number = telemetry?[key] as? NSNumber else { return nil }
            let watts = number.doubleValue / 1000
            guard watts.isFinite, watts >= 0, watts <= maxPlausibleWatts else { return nil }
            return watts
        }

        return BatteryTelemetry(
            isCharging: chargingFlag,
            adapterWatts: milliwattsToWatts("SystemPowerIn"),
            chargeWatts: milliwattsToWatts("BatteryPower")
        )
    }

    // MARK: - SMC

    private func watts(_ key: String?) -> Double? {
        guard let key, let value = try? smc.read(key), let f = value.float else { return nil }
        guard f >= Self.minPlausibleWatts, f <= Self.maxPlausibleWatts else { return nil }
        return f
    }

    private func firstExisting(_ candidates: [String]) -> String? {
        for candidate in candidates where (try? smc.keyInfo(candidate)) != nil { return candidate }
        return nil
    }
}