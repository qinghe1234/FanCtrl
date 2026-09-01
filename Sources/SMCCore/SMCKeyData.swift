import Foundation

/// 与 C 的 `SMCKeyData_t` 精确对应的 80 字节结构（clang 实测 `sizeof == 80`）。
/// 字段用固定偏移手动布局（clang offsetof 验证过，见 dev/offsets.c）：
///   keyInfo_t 实际占用 12 字节（9 字节 + 对齐补齐），因此 result@40、data8@42。
public struct SMCKeyData {
    public static let size = 80
    public static let bytesLength = 32

    // 字段偏移（clang offsetof 实测：key=0 pLimit=12 keyInfo=28 result=40 status=41 data8=42 data32=44 bytes=48）
    public static let offKey = 0
    public static let offKeyInfoDataSize = 28
    public static let offKeyInfoDataType = 32
    public static let offKeyInfoDataAttributes = 36
    public static let offResult = 40
    public static let offStatus = 41
    public static let offData8 = 42
    public static let offData32 = 44
    public static let offBytes = 48

    private var buf = [UInt8](repeating: 0, count: SMCKeyData.size)

    public init() {}

    /// 以原始字节形式访问，供 IOKit 调用。
    public mutating func withUnsafeMutableRawBytes<T>(_ body: (UnsafeMutableRawBufferPointer) throws -> T) rethrows -> T {
        try buf.withUnsafeMutableBytes(body)
    }

    public var key: UInt32 {
        get { Self.loadU32(buf, SMCKeyData.offKey) }
        set { Self.storeU32(&buf, SMCKeyData.offKey, newValue) }
    }

    public var keyInfoDataSize: UInt32 {
        get { Self.loadU32(buf, SMCKeyData.offKeyInfoDataSize) }
        set { Self.storeU32(&buf, SMCKeyData.offKeyInfoDataSize, newValue) }
    }

    public var keyInfoDataType: UInt32 {
        get { Self.loadU32(buf, SMCKeyData.offKeyInfoDataType) }
        set { Self.storeU32(&buf, SMCKeyData.offKeyInfoDataType, newValue) }
    }

    public var keyInfoDataAttributes: UInt8 {
        get { buf[SMCKeyData.offKeyInfoDataAttributes] }
        set { buf[SMCKeyData.offKeyInfoDataAttributes] = newValue }
    }

    /// SMC 层应答码：0 = 成功；0x84(132) = key 不存在
    public var result: UInt8 {
        get { buf[SMCKeyData.offResult] }
        set { buf[SMCKeyData.offResult] = newValue }
    }

    public var status: UInt8 {
        get { buf[SMCKeyData.offStatus] }
        set { buf[SMCKeyData.offStatus] = newValue }
    }

    /// 命令字节：9=读 key 信息, 5=读值, 6=写值, 8=按索引枚举
    public var data8: UInt8 {
        get { buf[SMCKeyData.offData8] }
        set { buf[SMCKeyData.offData8] = newValue }
    }

    public var data32: UInt32 {
        get { Self.loadU32(buf, SMCKeyData.offData32) }
        set { Self.storeU32(&buf, SMCKeyData.offData32, newValue) }
    }

    public var bytes: [UInt8] {
        Array(buf[SMCKeyData.offBytes..<(SMCKeyData.offBytes + SMCKeyData.bytesLength)])
    }

    public mutating func setBytes(_ b: [UInt8]) {
        let n = min(b.count, SMCKeyData.bytesLength)
        for i in 0..<n { buf[SMCKeyData.offBytes + i] = b[i] }
    }

    private static func loadU32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    private static func storeU32(_ b: inout [UInt8], _ o: Int, _ v: UInt32) {
        b[o] = UInt8(v & 0xFF)
        b[o + 1] = UInt8((v >> 8) & 0xFF)
        b[o + 2] = UInt8((v >> 16) & 0xFF)
        b[o + 3] = UInt8((v >> 24) & 0xFF)
    }
}
