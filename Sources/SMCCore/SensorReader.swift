import Foundation

/// 单个风扇的实时状态。
public struct FanStatus {
    public let index: Int
    public let actual: Double
    public let target: Double
    public let min: Double
    public let max: Double
    public let modeKey: Int

    public init(index: Int, actual: Double, target: Double, min: Double, max: Double, modeKey: Int) {
        self.index = index
        self.actual = actual
        self.target = target
        self.min = min
        self.max = max
        self.modeKey = modeKey
    }
}

/// 每个风扇实际用到的 SMC key 名（不同机型有大小写变体，如 F0Md / F0md）。
public struct FanKeyNames {
    public let ac: String
    public let tg: String
    public let mn: String
    public let mx: String
    public let md: String

    public init(ac: String, tg: String, mn: String, mx: String, md: String) {
        self.ac = ac
        self.tg = tg
        self.mn = mn
        self.mx = mx
        self.md = md
    }
}

/// 传感器发现与读取：自动识别温度 key 与风扇 key，兼容机型差异。
public final class SensorReader {
    public let smc: SMCConnection

    /// 所有可读、数值合理的温度 key（T 开头且能解码为 float）。
    public private(set) var tempKeys: [String] = []
    /// 热点类温度 key（Tp 前缀），曲线默认输入。
    public private(set) var hotKeys: [String] = []
    public private(set) var fanCount: Int = 0
    public private(set) var fanKeyNames: [Int: FanKeyNames] = [:]

    /// 温度合理性窗口，过滤固件哨兵值/无效槽位。
    public static let minPlausibleTemp: Double = 15
    public static let maxPlausibleTemp: Double = 150

    public init(smc: SMCConnection) {
        self.smc = smc
    }

    /// 枚举 SMC key 并分类。每台机器开机后调用一次。
    public func discover() throws {
        let keys = smc.allKeys()

        // 风扇数量：优先 FNum，退化到按 F0Ac 是否存在推断
        if let fn = try? smc.read("FNum")?.uint {
            fanCount = Int(fn)
        } else {
            var maxIndex = -1
            for k in keys where k.count == 4 && k.first == "F" {
                if let idx = Self.fanIndex(of: k) { maxIndex = max(maxIndex, idx) }
            }
            fanCount = maxIndex + 1
        }
        fanCount = min(max(0, fanCount), 8)

        // 每个风扇的 key 名探测（处理大小写变体）
        for i in 0..<fanCount {
            let ac = firstExisting(["F\(i)Ac"])
            let tg = firstExisting(["F\(i)Tg"])
            let mn = firstExisting(["F\(i)Mn", "F\(i)mn"])
            let mx = firstExisting(["F\(i)Mx", "F\(i)mx"])
            let md = firstExisting(["F\(i)Md", "F\(i)md"])
            if let ac, let tg, let mn, let mx, let md {
                fanKeyNames[i] = FanKeyNames(ac: ac, tg: tg, mn: mn, mx: mx, md: md)
            }
        }

        // 温度 key：T 开头且当前读值合理
        for k in keys where k.count == 4 && k.first == "T" {
            guard let v = try? smc.read(k)?.float else { continue }
            if v >= Self.minPlausibleTemp && v <= Self.maxPlausibleTemp {
                tempKeys.append(k)
                if k.hasPrefix("Tp") { hotKeys.append(k) }
            }
        }
        tempKeys.sort()
        hotKeys.sort()
    }

    /// 读取全部风扇状态。
    public func readFans() -> [FanStatus] {
        var result: [FanStatus] = []
        for i in 0..<fanCount {
            guard let names = fanKeyNames[i] else { continue }
            guard let ac = try? smc.read(names.ac)?.float,
                  let tg = try? smc.read(names.tg)?.float,
                  let mn = try? smc.read(names.mn)?.float,
                  let mx = try? smc.read(names.mx)?.float else { continue }
            let md = (try? smc.read(names.md)?.uint) ?? 0
            result.append(FanStatus(index: i, actual: ac, target: tg, min: mn, max: mx, modeKey: Int(md)))
        }
        return result
    }

    /// 读取全部温度。
    public func readTemps() -> [String: Double] {
        var temps: [String: Double] = [:]
        for k in tempKeys {
            guard let v = try? smc.read(k)?.float else { continue }
            if v >= Self.minPlausibleTemp && v <= Self.maxPlausibleTemp {
                temps[k] = v
            }
        }
        return temps
    }

    /// 从 "F0Ac" 这类 key 提取风扇索引。
    static func fanIndex(of key: String) -> Int? {
        guard key.count == 4, key.first == "F" else { return nil }
        let mid = key.dropFirst().prefix(1)
        guard let n = Int(mid) else { return nil }
        return n
    }

    private func firstExisting(_ candidates: [String]) -> String? {
        for c in candidates {
            if (try? smc.keyInfo(c)) != nil { return c }
        }
        return nil
    }
}
