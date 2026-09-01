import Testing
import Foundation
@testable import FanProtocol

struct FanPolicyTests {
    @Test func targetRPMForAutoIsNil() {
        let p = FanPolicy(mode: .auto)
        #expect(p.targetRPM(fanMin: 1499, fanMax: 5348) == nil)
    }

    @Test func targetRPMForManualClamps() {
        let p = FanPolicy(mode: .manual, manualTarget: 2500)
        #expect(p.targetRPM(fanMin: 1499, fanMax: 5348) == 2500)
        // 低于最低 → 夹到最低
        let low = FanPolicy(mode: .manual, manualTarget: 100)
        #expect(low.targetRPM(fanMin: 1499, fanMax: 5348) == 1499)
        // 高于最高 → 夹到最高
        let high = FanPolicy(mode: .manual, manualTarget: 9000)
        #expect(high.targetRPM(fanMin: 1499, fanMax: 5348) == 5348)
    }

    @Test func targetRPMForMaxIsPerFanMax() {
        let p = FanPolicy(mode: .max)
        // 两个风扇最大转速不同，应各自取自己的最大
        #expect(p.targetRPM(fanMin: 1499, fanMax: 5348) == 5348)
        #expect(p.targetRPM(fanMin: 1499, fanMax: 5776) == 5776)
    }

    @Test func targetRPMForPercent60() {
        let p = FanPolicy(mode: .percent60)
        #expect(abs((p.targetRPM(fanMin: 1499, fanMax: 5348) ?? 0) - 5348 * 0.6) < 0.01)
        #expect(abs((p.targetRPM(fanMin: 1499, fanMax: 5776) ?? 0) - 5776 * 0.6) < 0.01)
        // 60% 低于最低转速时夹到最低
        let lowMax = FanPolicy(mode: .percent60)
        #expect(lowMax.targetRPM(fanMin: 3000, fanMax: 4000) == 3000)
    }

    @Test func validate() {
        let ok = FanPolicy(mode: .manual, manualTarget: 2200, tempCeiling: 100)
        #expect(ok.validate(fanMin: 1499, fanMax: 5348) == nil)

        // 护栏超上限
        let badCeiling = FanPolicy(mode: .auto, tempCeiling: 120)
        #expect(badCeiling.validate(fanMin: nil, fanMax: nil) != nil)

        // 手动目标超出风扇范围
        let badTarget = FanPolicy(mode: .manual, manualTarget: 9000)
        #expect(badTarget.validate(fanMin: 1499, fanMax: 5348) != nil)
    }
}
