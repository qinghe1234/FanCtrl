import Foundation

/// SMC 数据解码。
///
/// Apple Silicon 上温度/风扇转速都是 `flt`（4 字节小端 IEEE754 float）；
/// 兼容 Intel 的 fpe2/sp78 等大端定点格式与 ui8/ui16/ui32 整数格式。
extension SMCValue {
    /// 解码为 Double（温度、转速等连续值）；无法解码返回 nil。
    public var float: Double? {
        switch dataType {
        case "flt":
            guard dataSize >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24)
            return Double(Float(bitPattern: bits))

        case "ioft":
            guard dataSize >= 8 else { return nil }
            var v: UInt64 = 0
            for i in 0..<8 { v |= UInt64(bytes[i]) << (8 * i) }
            return Double(Int64(bitPattern: v)) / 65536.0

        case let t where t.hasPrefix("f"):
            // fp*/fpe2：2 字节大端无符号定点
            guard dataSize >= 2, let div = Self.fixedDivisor(t) else { return nil }
            let u = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            return Double(u) / div

        case let t where t.hasPrefix("s"):
            // sp*：2 字节大端有符号定点
            guard dataSize >= 2, let div = Self.fixedDivisor(t) else { return nil }
            let u = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(u) / div

        case "ui8", "ui16", "ui32", "ui64":
            var v: UInt64 = 0
            for i in 0..<min(dataSize, 8) { v = v << 8 | UInt64(bytes[i]) }
            return Double(v)

        default:
            return nil
        }
    }

    /// 解码为整数（ui8/ui16/ui32/ui64；flt 取整）。
    public var uint: UInt32? {
        if let f = float, dataType == "flt" {
            return UInt32(max(0, Int(f.rounded())))
        }
        var v: UInt64 = 0
        for i in 0..<min(dataSize, 8) { v = v << 8 | UInt64(bytes[i]) }
        return v <= UInt32.max ? UInt32(v) : nil
    }

    private static func fixedDivisor(_ t: String) -> Double? {
        switch t {
        case "fp1f": return 32768
        case "fp2e", "sp1e": return 16384
        case "fp3d", "sp2d": return 8192
        case "fp4c", "sp3c": return 4096
        case "fp5b", "sp4b": return 2048
        case "fp6a", "sp5a": return 1024
        case "fp79", "sp69": return 512
        case "fp88", "sp78": return 256
        case "sp87": return 128
        case "fpa6", "sp96": return 64
        case "spa5": return 32
        case "fpc4", "spb4": return 16
        case "fpe2": return 4
        case "spf0": return 1
        default: return nil
        }
    }
}
