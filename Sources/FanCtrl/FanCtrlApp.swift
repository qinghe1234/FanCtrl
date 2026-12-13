import SwiftUI
import FanProtocol

@main
struct FanCtrlApp: App {
    @StateObject private var model = AppModel()
    /// 菜单栏显示内容（与 MenuView 共用同一个 key，面板里改完立刻生效）
    @AppStorage("menuBarDisplay") private var display: MenuBarDisplay = .icon

    init() {
        // 纯菜单栏工具，不占 Dock
        NSApplication.shared.setActivationPolicy(.accessory)
        // 0.7.0 的 "charge" 档在 0.8.0 并入 "auto"，迁移一次免得老设置失效
        if UserDefaults.standard.string(forKey: "menuBarDisplay") == "charge" {
            UserDefaults.standard.set(MenuBarDisplay.auto.rawValue, forKey: "menuBarDisplay")
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            let content = barContent()
            HStack(spacing: 4) {
                Image(systemName: content.symbol)
                if let text = content.text {
                    Text(text)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
            }
        }
        .menuBarExtraStyle(.window)
    }

    /// 菜单栏显示内容：符号 + 可选数值。
    ///
    /// 注意 `MenuBarExtra` 的 label 会被系统模板化渲染，文字染色不生效，
    /// 所以"充电中"只能靠符号区分（电池 vs 闪电），不能靠绿色。
    private func barContent() -> (symbol: String, text: String?) {
        guard let s = model.status else { return (statusSymbol(), nil) }

        switch display {
        case .icon:
            return (statusSymbol(), nil)

        case .temp:
            guard let hottest = s.hottest else { return (display.symbol, nil) }
            return (display.symbol, String(format: "%.1f°C", hottest))

        case .fans:
            guard let top = s.fans.map(\.actual).max(), top > 0 else { return (display.symbol, nil) }
            return (display.symbol, String(format: "%.0f RPM", top))

        case .power:
            guard let watts = s.systemWatts else { return (display.symbol, nil) }
            return (display.symbol, String(format: "%.1f W", watts))

        case .adapter:
            guard let watts = s.adapterWatts, watts > 0.1 else { return (display.symbol, nil) }
            return (display.symbol, String(format: "%.1f W", watts))

        case .auto:
            // 插着电就只看"进来多少瓦"（适配器输入总功率），不看充进电池多少；
            // 拔电看整机功耗。图标必须显式给出——回落到 display.symbol 会停在电池图标上。
            if let adapter = s.adapterWatts, adapter > 0.1 {
                return ("powerplug.fill", String(format: "%.1f W", adapter))
            }
            guard let watts = s.systemWatts else {
                return (Self.isPluggedIn(s) ? "powerplug.fill" : "bolt.fill", nil)
            }
            return ("bolt.fill", String(format: "%.1f W", watts))
        }
    }

    /// 真正在充电：系统说在充 + 功率过阈值（避免充满后的涓流让数值闪烁）。
    static func chargingWatts(_ s: DaemonStatus) -> Double? {
        guard s.isCharging == true, let watts = s.chargingWatts, watts > 0.5 else { return nil }
        return watts
    }

    /// 是否插着适配器（充满不充时 `isCharging` 是 false，只能靠适配器输入功率判断）。
    static func isPluggedIn(_ s: DaemonStatus) -> Bool {
        if let adapter = s.adapterWatts { return adapter > 0.1 }
        return s.isCharging == true
    }

    /// 连接状态优先的图标（异常时覆盖显示档的符号）。
    private func statusSymbol() -> String {
        switch model.connState {
        case .connected, .readOnly:
            if model.status?.guardTripped == true { return "exclamationmark.triangle.fill" }
            return display == .icon ? "fan.fill" : display.symbol
        case .offline:
            return "fan.slash"
        case .error:
            return "exclamationmark.triangle"
        }
    }
}