import Foundation
import SMCCore

// 开发诊断工具：无特权枚举并打印本机 SMC 温度/风扇传感器。
// 用法:
//   swift run SmcProbe [--all]          # 打印传感器
//   swift run SmcProbe --write-test     # 验证 SMC 写权限（把模式键写回当前值，无操作安全测试）
//   sudo swift run SmcProbe --reset-fans  # 把全部风扇交还系统自动（清理遗留的手动状态）
let showAll = CommandLine.arguments.contains("--all")
let writeTest = CommandLine.arguments.contains("--write-test")
let resetFans = CommandLine.arguments.contains("--reset-fans")

if resetFans {
    do {
        let smc = try SMCConnection()
        let reader = SensorReader(smc: smc)
        try reader.discover()
        guard reader.fanCount > 0 else {
            print("未发现风扇"); exit(1)
        }
        for (i, names) in reader.fanKeyNames.sorted(by: { $0.key < $1.key }) {
            let ok = try smc.writeUInt8(names.md, 0)
            print("风扇 \(i): \(names.md) → 0（系统自动）\(ok ? "✅" : "❌")")
        }
        if (try? smc.keyInfo("Ftst")) != nil {
            _ = try? smc.writeUInt8("Ftst", 0)
        }
        print("全部风扇已交还系统控制")
        exit(0)
    } catch {
        print("❌ 复位失败：\(error)（需要 root：sudo swift run SmcProbe --reset-fans）")
        exit(1)
    }
}

if writeTest {
    do {
        let smc = try SMCConnection()
        let reader = SensorReader(smc: smc)
        try reader.discover()
        guard let names = reader.fanKeyNames[0] else {
            print("未发现风扇，无法测试"); exit(1)
        }
        let current = (try? smc.read(names.md)?.uint) ?? 0
        print("把 \(names.md)（当前值 \(current)）写回相同值以测试写权限……")
        let ok = try smc.writeUInt8(names.md, UInt8(current))
        if ok {
            print("✅ SMC 写入成功：root 权限生效，风扇可控")
        } else {
            print("❌ SMC 写入被拒绝（无 root？）")
            exit(1)
        }
        exit(0)
    } catch {
        print("❌ SMC 写入失败：\(error)")
        exit(1)
    }
}

do {
    let smc = try SMCConnection()
    let reader = SensorReader(smc: smc)
    try reader.discover()

    print("== 机型传感器发现 ==")
    print("风扇数量: \(reader.fanCount)")
    for (i, names) in reader.fanKeyNames.sorted(by: { $0.key < $1.key }) {
        print("风扇 \(i): Ac=\(names.ac) Tg=\(names.tg) Mn=\(names.mn) Mx=\(names.mx) Md=\(names.md)")
    }
    print("温度传感器: \(reader.tempKeys.count) 个（热点 \(reader.hotKeys.count) 个）")

    print("\n== 实时读数 ==")
    let fans = reader.readFans()
    for f in fans {
        print(String(format: "风扇 %d: 实际 %.0f RPM  目标 %.0f  范围 %.0f–%.0f  模式键 %d",
                     f.index, f.actual, f.target, f.min, f.max, f.modeKey))
    }

    let temps = reader.readTemps()
    let sorted = temps.sorted { $0.value > $1.value }
    // 避免 TOP15 与全量列表重复：--all 时直接打印全量
    if showAll {
        print("\n== 全部温度传感器（\(sorted.count) 个）==")
        for (k, v) in sorted {
            let key = k.padding(toLength: 6, withPad: " ", startingAt: 0)
            print("\(key) \(String(format: "%.1f", v))°C")
        }
    } else {
        for (k, v) in sorted.prefix(15) {
            let key = k.padding(toLength: 6, withPad: " ", startingAt: 0)
            print("\(key) \(String(format: "%.1f", v))°C")
        }
        if let h = temps.values.max() {
            print(String(format: "\n最高温度: %.1f°C", h))
        }
    }
} catch {
    print("错误: \(error)")
    exit(1)
}
