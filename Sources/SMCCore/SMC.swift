import Foundation
import IOKit

public enum SMCError: Error, CustomStringConvertible {
    case openFailed(kern_return_t)
    case ioCallFailed(String, kern_return_t)
    case notPermitted(String)

    public var description: String {
        switch self {
        case .openFailed(let kr):
            return "无法打开 AppleSMC（kern_return=\(kr)）"
        case .ioCallFailed(let op, let kr):
            return "SMC 调用失败（\(op)，kern_return=\(kr)）"
        case .notPermitted(let op):
            return "无权限执行 \(op)（写 SMC 需要 root）"
        }
    }
}

/// 一次 SMC 键读取的结果。
public struct SMCValue {
    public let key: String
    public let dataType: String
    public let dataSize: Int
    public let bytes: [UInt8]

    public init(key: String, dataType: String, dataSize: Int, bytes: [UInt8]) {
        self.key = key
        self.dataType = dataType
        self.dataSize = dataSize
        self.bytes = bytes
    }
}

/// AppleSMC 连接：80 字节 SMCKeyData 直传（selector=2，data8 携带命令字节）。
///
/// 调用约定与 iSMC/gosmc、smcFanControl 一致：
/// - 9  = 读 key 信息（返回 dataSize/dataType）
/// - 5  = 读值（result==0 表示成功；0x84 表示 key 不存在）
/// - 6  = 写值
/// - 8  = 按索引枚举 key（data32=索引，输出 key）
/// 读操作无需特权；写操作需要 root。
public final class SMCConnection {
    private var conn: io_connect_t = 0
    private var keyInfoCache: [UInt32: (size: Int, type: String)] = [:]
    private let cacheLock = NSLock()

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.openFailed(kIOReturnNoDevice) }
        defer { IOObjectRelease(service) }
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == kIOReturnSuccess else {
            throw SMCError.openFailed(kr)
        }
    }

    deinit {
        if conn != 0 { IOServiceClose(conn) }
    }

    // MARK: - 底层调用

    private func ioCall(data8: UInt8, key: UInt32, mutate: (inout SMCKeyData) -> Void = { _ in }) throws -> SMCKeyData {
        var input = SMCKeyData()
        input.key = key
        input.data8 = data8
        mutate(&input)
        var output = SMCKeyData()
        var outSize = SMCKeyData.size

        let kr: kern_return_t = input.withUnsafeMutableRawBytes { inPtr in
            output.withUnsafeMutableRawBytes { outPtr in
                IOConnectCallStructMethod(conn, 2, inPtr.baseAddress, SMCKeyData.size, outPtr.baseAddress, &outSize)
            }
        }
        guard kr == kIOReturnSuccess else {
            // 无 root 写 SMC 时内核返回 kIOReturnNotPrivileged(0x2c1) 或 kIOReturnNotPermitted(0x2e2)
            if kr == kIOReturnNotPermitted || kr == kIOReturnNotPrivileged {
                throw SMCError.notPermitted(SMCConnection.unpackKey(key))
            }
            throw SMCError.ioCallFailed("data8=\(data8) key=\(SMCConnection.unpackKey(key))", kr)
        }
        return output
    }

    // MARK: - Key 信息（带缓存）

    /// 返回 key 的信息；key 不存在时返回 nil。
    public func keyInfo(_ key: String) throws -> (size: Int, type: String)? {
        let code = SMCConnection.packKey(key)
        cacheLock.lock()
        let cached = keyInfoCache[code]
        cacheLock.unlock()
        if let cached { return cached }

        let out = try ioCall(data8: 9, key: code)
        guard out.result == 0 else { return nil } // 0x84 = SmcNotFound
        let info = (size: Int(out.keyInfoDataSize), type: SMCConnection.unpackType(out.keyInfoDataType))
        cacheLock.lock()
        keyInfoCache[code] = info
        cacheLock.unlock()
        return info
    }

    // MARK: - 读 / 写

    /// 读取 key 的值；key 不存在返回 nil。
    public func read(_ key: String) throws -> SMCValue? {
        guard let info = try keyInfo(key), info.size > 0 else { return nil }
        let size = min(info.size, SMCKeyData.bytesLength)
        let out = try ioCall(data8: 5, key: SMCConnection.packKey(key)) { $0.keyInfoDataSize = UInt32(size) }
        guard out.result == 0 else { return nil }
        return SMCValue(key: key, dataType: info.type, dataSize: size, bytes: out.bytes)
    }

    /// 写入原始字节；key 不存在返回 false，写入被 SMC 拒绝返回 false。
    @discardableResult
    public func write(_ key: String, bytes: [UInt8]) throws -> Bool {
        guard let info = try keyInfo(key), info.size > 0 else { return false }
        let size = min(info.size, SMCKeyData.bytesLength, bytes.count)
        let out = try ioCall(data8: 6, key: SMCConnection.packKey(key)) { input in
            input.keyInfoDataSize = UInt32(size)
            input.setBytes(Array(bytes.prefix(size)))
        }
        return out.result == 0
    }

    /// 写入一个 Float（Apple Silicon 上风扇转速/温度均为 4 字节小端 float）。
    @discardableResult
    public func writeFloat(_ key: String, _ value: Float) throws -> Bool {
        var bits = value.bitPattern.littleEndian
        let data = withUnsafeBytes(of: &bits) { Array($0) }
        return try write(key, bytes: data)
    }

    /// 写入一个 UInt8（模式键等）。
    @discardableResult
    public func writeUInt8(_ key: String, _ value: UInt8) throws -> Bool {
        try write(key, bytes: [value])
    }

    // MARK: - Key 枚举

    /// 通过 "#KEY" 键读取 SMC key 总数（ui32 整数；部分固件为十进制 ASCII 字符串）。
    public func keyCount() -> Int? {
        guard let v = try? read("#KEY") else { return nil }
        if let u = v.uint { return Int(u) }
        let s = String(bytes: v.bytes.prefix(v.dataSize), encoding: .ascii) ?? ""
        return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 按索引取 key 名；越界返回 nil。
    public func key(at index: Int) -> String? {
        guard let out = try? ioCall(data8: 8, key: 0, mutate: { $0.data32 = UInt32(index) }) else { return nil }
        guard out.result == 0, out.key != 0 else { return nil }
        return SMCConnection.unpackKey(out.key)
    }

    /// 枚举全部 key。
    public func allKeys() -> [String] {
        guard let n = keyCount(), n > 0, n < 4096 else { return [] }
        var keys: [String] = []
        for i in 0..<n {
            if let k = key(at: i) { keys.append(k) }
        }
        return keys
    }

    // MARK: - key 编解码

    /// "Tp09" → 0x54703039（大端）。
    public static func packKey(_ s: String) -> UInt32 {
        let chars = Array(s.utf8)
        var total: UInt32 = 0
        for (i, c) in chars.prefix(4).enumerated() {
            total |= UInt32(c) << UInt32((3 - i) * 8)
        }
        return total
    }

    /// 0x54703039 → "Tp09"。
    public static func unpackKey(_ v: UInt32) -> String {
        var s = ""
        for shift in stride(from: 24, through: 0, by: -8) {
            let byte = UInt8((v >> UInt32(shift)) & 0xFF)
            if byte != 0 { s.append(Character(UnicodeScalar(byte))) }
        }
        return s
    }

    /// dataType 是 4CC 大端整数（"flt " = 0x666C7420），清理尾部空字节/空格。
    public static func unpackType(_ v: UInt32) -> String {
        unpackKey(v).trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
    }
}
