import Foundation

/// M 系列（Apple Silicon）SMC 温度传感器代号 → 中文含义/分组。
/// 数据来源：社区逆向映射（github.com/dkorunic/iSMC 的 smc/sensors.go 等）。
/// Apple 不公开官方语义，以下为经验值。
enum SensorCatalog {

    /// 分组（用于传感器列表的分类标题），按显示顺序排列。
    static let categoryOrder = [
        "CPU", "GPU", "内存", "SSD/存储", "电池",
        "射频/无线", "板载/电源", "散热", "环境/气流", "其他",
    ]

    /// 已知 key 的精确映射（key → (含义, 分组)）。
    private static let exact: [String: (String, String)] = [
        // CPU
        "TCMz": ("CPU 芯片最高温", "CPU"),
        "TCMb": ("CPU 芯片平均温", "CPU"),
        "TCDX": ("CPU 芯片汇总", "CPU"),
        "TCAD": ("CPU 封装", "CPU"),
        "TCHP": ("CPU 热管", "CPU"),
        "Te01": ("CPU Die 2", "CPU"),
        "Te02": ("CPU Die 3", "CPU"),
        "Te00": ("CPU Die 1", "CPU"),
        // GPU
        "Tg05": ("GPU 1", "GPU"),
        "Tg0D": ("GPU 2", "GPU"),
        "Tg0C": ("GPU 2", "GPU"),
        "Tg0L": ("GPU 3", "GPU"),
        "Tg0K": ("GPU 3", "GPU"),
        "Tg0T": ("GPU 4", "GPU"),
        "Tg0S": ("GPU 4", "GPU"),
        "Tg04": ("GPU 1", "GPU"),
        // 内存
        "Tm00": ("内存 1", "内存"), "Tm01": ("内存 1", "内存"), "Tm02": ("内存 1", "内存"),
        "Tm04": ("内存 2", "内存"), "Tm05": ("内存 2", "内存"), "Tm06": ("内存 2", "内存"),
        "Tm08": ("内存 3", "内存"), "Tm09": ("内存 3", "内存"), "Tm0A": ("内存 3", "内存"),
        "Tm0C": ("内存 4", "内存"), "Tm0D": ("内存 4", "内存"), "Tm0E": ("内存 4", "内存"),
        "TMVR": ("内存稳压器", "内存"),
        // SSD / 存储
        "Ts00": ("SSD 1", "SSD/存储"), "Ts01": ("SSD 1", "SSD/存储"), "Ts02": ("SSD 1", "SSD/存储"),
        "Ts04": ("SSD 2", "SSD/存储"), "Ts05": ("SSD 2", "SSD/存储"), "Ts06": ("SSD 2", "SSD/存储"),
        "Ts0P": ("SSD 控制器", "SSD/存储"),
        "TS0P": ("SSD 邻近 1", "SSD/存储"),
        "TH0x": ("NAND 闪存", "SSD/存储"), "TH0a": ("NAND 闪存", "SSD/存储"), "TH0b": ("NAND 闪存", "SSD/存储"),
        // 电池
        "TB0T": ("电池", "电池"), "TB1T": ("电池", "电池"), "TB2T": ("电池", "电池"),
        // 射频 / 无线
        "TR0Z": ("射频参考", "射频/无线"),
        "TRDX": ("射频供电最高温", "射频/无线"),
        "TW0P": ("无线模块", "射频/无线"),
        // 板载 / 电源
        "TDEL": ("板载边缘二极管(左)", "板载/电源"), "TDER": ("板载边缘二极管(右)", "板载/电源"),
        "TDeL": ("板载边缘(左)", "板载/电源"), "TDeR": ("板载边缘(右)", "板载/电源"),
        "TDTP": ("板载顶部邻近", "板载/电源"), "TDCR": ("板载右中", "板载/电源"),
        "TDEC": ("板载边缘中心", "板载/电源"), "TDVx": ("板载虚拟", "板载/电源"),
        "TDBP": ("板载电池邻近", "板载/电源"),
        "TPMP": ("电源管理邻近", "板载/电源"),
        "TPSP": ("电源供应邻近", "板载/电源"),
        "TPDX": ("供电 IC 最高温", "板载/电源"),
        "TPD0": ("供电 IC", "板载/电源"), "TPD1": ("供电 IC", "板载/电源"),
        "TPD2": ("供电 IC", "板载/电源"), "TPD3": ("供电 IC", "板载/电源"),
        "TPD4": ("供电 IC", "板载/电源"), "TPD5": ("供电 IC", "板载/电源"),
        "TPD6": ("供电 IC", "板载/电源"), "TPD7": ("供电 IC", "板载/电源"),
        "TPD8": ("供电 IC", "板载/电源"), "TPD9": ("供电 IC", "板载/电源"),
        "TPDa": ("供电 IC 17", "板载/电源"), "TPDb": ("供电 IC 18", "板载/电源"),
        "TPDc": ("供电 IC 19", "板载/电源"), "TPDd": ("供电 IC 20", "板载/电源"),
        "TPDe": ("供电 IC 21", "板载/电源"), "TPDf": ("供电 IC 22", "板载/电源"),
        "TPDg": ("供电 IC 23", "板载/电源"), "TPDh": ("供电 IC 24", "板载/电源"),
        "TPDi": ("供电 IC 25", "板载/电源"), "TPDj": ("供电 IC 26", "板载/电源"),
        // 散热
        "Th00": ("SoC 散热器 1", "散热"), "Th01": ("SoC 散热器 1", "散热"), "Th02": ("SoC 散热器 1", "散热"),
        "Th04": ("SoC 散热器 2", "散热"), "Th05": ("SoC 散热器 2", "散热"), "Th06": ("SoC 散热器 2", "散热"),
        "Th08": ("SoC 散热器 3", "散热"), "Th09": ("SoC 散热器 3", "散热"), "Th0A": ("SoC 散热器 3", "散热"),
        "Th0C": ("SoC 散热器 4", "散热"), "Th0D": ("SoC 散热器 4", "散热"), "Th0E": ("SoC 散热器 4", "散热"),
        "Th0G": ("SoC 散热器 5", "散热"), "Th0H": ("SoC 散热器 5", "散热"), "Th0I": ("SoC 散热器 5", "散热"),
        // 环境 / 气流
        "TaLP": ("气流(左)", "环境/气流"), "TaRF": ("气流(右)", "环境/气流"),
        "TaLW": ("气流左壁", "环境/气流"), "TaRW": ("气流右壁", "环境/气流"),
        "TaLT": ("雷电接口邻近(左)", "环境/气流"), "TaRT": ("雷电接口邻近(右)", "环境/气流"),
        "TaTP": ("顶部环境邻近", "环境/气流"),
        "TAOL": ("环境(顶盖外侧)", "环境/气流"),
        "TVA0": ("虚拟环境", "环境/气流"),
        "TVV0": ("虚拟电压", "环境/气流"),
        "TVD0": ("虚拟 Die", "环境/气流"),
        // CPU 集群（TC + 数字，社区认为是 CPU/SoC 区域）
        "TSXR": ("SoC 稳压器 X", "板载/电源"),
        "TSWR": ("SoC 稳压器 W", "板载/电源"),
        "TSVR": ("SoC 稳压器 V", "板载/电源"),
    ]

    /// 前缀兜底规则。
    private static func fallback(for key: String) -> (String, String)? {
        if key.hasPrefix("TC") { return ("CPU/SoC 区域", "CPU") }
        if key.hasPrefix("Tp") { return ("CPU 核心热点", "CPU") }
        if key.hasPrefix("Te") { return ("CPU Die", "CPU") }
        if key.hasPrefix("Tg") || key.hasPrefix("TG") { return ("GPU 传感器", "GPU") }
        if key.hasPrefix("Tm") || key.hasPrefix("TM") { return ("内存", "内存") }
        if key.hasPrefix("Ts") || key.hasPrefix("TS") { return ("SSD", "SSD/存储") }
        if key.hasPrefix("TH") { return ("NAND 闪存", "SSD/存储") }
        if key.hasPrefix("TB") { return ("电池", "电池") }
        if key.hasPrefix("TR") { return ("射频/无线", "射频/无线") }
        if key.hasPrefix("TW") { return ("无线模块", "射频/无线") }
        if key.hasPrefix("TD") { return ("板载二极管", "板载/电源") }
        if key.hasPrefix("Td") { return ("电源/板载", "板载/电源") }
        if key.hasPrefix("TP") { return ("电源管理", "板载/电源") }
        if key.hasPrefix("Th") { return ("SoC 散热器", "散热") }
        if key.hasPrefix("Ta") || key.hasPrefix("TA") { return ("气流/环境", "环境/气流") }
        if key.hasPrefix("TV") { return ("虚拟传感器", "环境/气流") }
        return nil
    }

    /// 返回 (含义, 分组)；未知 key 用原始代号兜底。
    static func info(for key: String) -> (name: String, category: String) {
        if let e = exact[key] { return e }
        if let f = fallback(for: key) { return f }
        return (key, "其他")
    }
}
