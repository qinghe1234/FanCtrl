import Foundation

/// 菜单栏图标旁显示什么。
///
/// rawValue 是 `@AppStorage` 的持久化键，改名字会让老用户的设置失效——只增不改。
enum MenuBarDisplay: String, CaseIterable, Identifiable, Codable {
    case icon
    case temp
    case fans
    case power
    case adapter
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: return "仅图标"
        case .temp: return "温度"
        case .fans: return "转速"
        case .power: return "整机功率"
        case .adapter: return "输入总功率"
        case .auto: return "插电看输入总功率"
        }
    }

    /// 下拉菜单里的短标题（菜单栏宽度紧张，标题长了挤不下）。
    var menuTitle: String {
        switch self {
        case .icon: return "仅图标"
        case .temp: return "最高温度"
        case .fans: return "风扇转速"
        case .power: return "整机功率"
        case .adapter: return "输入总功率"
        case .auto: return "自动（插电看输入功率）"
        }
    }

    /// 该选项对应的菜单栏符号（连接异常时会被 `fan.slash` 等覆盖）。
    var symbol: String {
        switch self {
        case .icon, .fans: return "fan.fill"
        case .temp: return "thermometer.medium"
        case .power: return "bolt.fill"
        case .adapter: return "powerplug.fill"
        case .auto: return "bolt.fill"
        }
    }
}