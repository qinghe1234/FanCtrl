import SwiftUI
import FanProtocol

struct MenuView: View {
    @ObservedObject var model: AppModel
    @State private var showAllSensors = false
    @State private var expandedCategories: Set<String> = []
    @State private var showSettings = false
    /// 分类概览统计方式（持久化）
    @AppStorage("sensorSummaryStat") private var summaryStat: SummaryStat = .max
    /// 菜单栏图标旁显示什么（图标 / 风扇转速 / 整机功耗）

    var body: some View {
        if showSettings {
            SettingsView(model: model, onClose: { showSettings = false })
                .padding(12)
                .frame(width: 340)
        } else {
            mainPanel
        }
    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let s = model.status {
                Divider()
                metricsRow(s)
                powerSection(s)
                Divider()
                fansSection(s)
                Divider()
                sensorsSection
                modeSection
                if s.policy.mode == .manual {
                    manualSlider
                }
                noticesSection(s)
                Divider()
                footer
            } else {
                Divider()
                offlineSection
                Divider()
                footer
            }
        }
        .padding(12)
        .frame(width: 340)
    }

    // MARK: - 头部

    private var header: some View {
        HStack {
            Text("风扇控制器").font(.headline)
            Spacer()
            connectionBadge
        }
    }

    private var connectionBadge: some View {
        HStack(spacing: 4) {
            Circle().fill(badgeColor).frame(width: 8, height: 8)
            Text(badgeText).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var badgeColor: Color {
        switch model.connState {
        case .connected: return .green
        case .readOnly: return .orange
        case .offline, .error: return .red
        }
    }

    private var badgeText: String {
        switch model.connState {
        case .connected: return "已连接"
        case .readOnly: return "只读模式"
        case .offline: return "未运行"
        case .error: return "连接异常"
        }
    }

    // MARK: - 三个大数字

    /// 一行三列：温度 / 转速 / 功率。扫一眼就够，不用逐行读。
    private func metricsRow(_ s: DaemonStatus) -> some View {
        HStack(alignment: .top, spacing: 0) {
            MetricTile(
                title: "最高温度",
                value: s.hottest.map { String(format: "%.1f", $0) } ?? "--",
                unit: "°C",
                color: hottestColor(s)
            )
            Divider().frame(height: 34)
            MetricTile(
                title: "最高转速",
                value: s.fans.isEmpty ? "--" : String(format: "%.0f", s.fans.map(\.actual).max() ?? 0),
                unit: "RPM",
                color: .primary
            )
            Divider().frame(height: 34)
            MetricTile(
                title: "整机功率",
                value: s.systemWatts.map { String(format: "%.1f", $0) } ?? "--",
                unit: "W",
                color: s.systemWatts.map(powerColor) ?? .secondary
            )
        }
    }

    private struct MetricTile: View {
        let title: String
        let value: String
        let unit: String
        let color: Color

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 21, weight: .semibold).monospacedDigit())
                        .foregroundStyle(color)
                    Text(unit)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 功耗曲线 + 充电

    @ViewBuilder
    private func powerSection(_ s: DaemonStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if s.systemWatts != nil {
                Sparkline(values: model.powerHistory)
                    .frame(height: 26)
                HStack(spacing: 6) {
                    if model.powerHistory.count >= 3 {
                        Text(String(format: "%.1f / %.1f W",
                                    model.powerHistory.max() ?? 0,
                                    model.powerHistory.reduce(0, +) / Double(model.powerHistory.count)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .help("近 \(model.powerHistory.count * 2) 秒的峰值 / 均值")
                    }
                    Spacer(minLength: 0)
                    if let charging = FanCtrlApp.chargingWatts(s) {
                        Label(String(format: "%.1f W", charging), systemImage: "battery.100.bolt")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    if let adapter = s.adapterWatts, adapter > 0.1 {
                        Label(String(format: "%.1f W", adapter), systemImage: "powerplug.fill")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 风扇

    private func fansSection(_ s: DaemonStatus) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(s.fans, id: \.index) { fan in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("风扇 \(fan.index + 1)")
                            .font(.callout)
                        Spacer()
                        Text("\(Int(fan.actual)) RPM")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(fanColor(fan))
                        Text("目标 \(Int(fan.target))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    ProgressView(value: Double(fan.actual), total: max(Double(fan.max), 1))
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                        .tint(fanColor(fan))
                }
            }
            if s.fans.isEmpty {
                Text("未检测到风扇")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 转速配色：按相对最大值的位置给个进度感（满速偏红）。
    private func fanColor(_ fan: FanSnapshot) -> Color {
        let span = max(fan.max - fan.min, 1)
        let ratio = (fan.actual - fan.min) / span
        if ratio >= 0.85 { return .red }
        if ratio >= 0.6 { return .orange }
        return .primary
    }

    // MARK: - 提示（护栏 / 只读）

    @ViewBuilder
    private func noticesSection(_ s: DaemonStatus) -> some View {
        if s.guardTripped {
            Label("热护栏触发：已强制系统自动", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
        if s.readOnly {
            Label("只读调试模式：不会真正调速", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    // MARK: - daemon 未运行

    @ViewBuilder
    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("无法获取状态").font(.body)
            if let message = model.installMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("后台服务未运行。运行安装包（.pkg）装一次即可，之后不用再授权。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                model.installDaemon()
            } label: {
                Label(model.isInstalling ? "正在请求…" : "尝试启动后台服务",
                      systemImage: "bolt.shield")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isInstalling || model.status != nil)
        }
    }

    private func hottestText(_ s: DaemonStatus) -> String {
        guard let h = s.hottest else { return "--" }
        return String(format: "%.1f°C", h)
    }

    /// 功耗配色：按绝对瓦数给一个温和的提示（不同机型差异大，仅作视觉参考）。
    private func powerColor(_ watts: Double) -> Color {
        if watts >= 90 { return .red }
        if watts >= 60 { return .orange }
        return .primary
    }

    private func hottestColor(_ s: DaemonStatus) -> Color {
        guard let h = s.hottest else { return .secondary }
        if h >= 95 { return .red }
        if h >= 85 { return .orange }
        return .primary
    }

    // MARK: - 全部温度传感器

    /// 分类概览统计方式。
    enum SummaryStat: String, CaseIterable {
        case max = "最高"
        case avg = "平均"
        case min = "最低"
    }

    private struct SensorGroup: Identifiable {
        let title: String
        let items: [TempSnapshot]
        var id: String { title }
    }

    /// 计算一组传感器的指定统计值。
    private func statValue(_ items: [TempSnapshot]) -> Double {
        let vals = items.map(\.celsius)
        switch summaryStat {
        case .max: return vals.max() ?? 0
        case .avg: return vals.isEmpty ? 0 : vals.reduce(0, +) / Double(vals.count)
        case .min: return vals.min() ?? 0
        }
    }

    private static func sensorGroups(_ temps: [TempSnapshot]) -> [SensorGroup] {
        // 防御性去重：同一 key 出现多次时取平均值合并
        var sum: [String: Double] = [:]
        var count: [String: Int] = [:]
        for t in temps {
            sum[t.key, default: 0] += t.celsius
            count[t.key, default: 0] += 1
        }
        let merged = sum.map { TempSnapshot(key: $0.key, celsius: $0.value / Double(count[$0.key] ?? 1)) }

        var map: [String: [TempSnapshot]] = [:]
        for t in merged {
            let cat = SensorCatalog.info(for: t.key).category
            map[cat, default: []].append(t)
        }
        // 按固定顺序排序分组，组内按温度降序
        let ordered = SensorCatalog.categoryOrder
        return map
            .map { (cat: $0.key, items: $0.value.sorted { $0.celsius > $1.celsius }) }
            .sorted { a, b in
                let ia = ordered.firstIndex(of: a.cat) ?? Int.max
                let ib = ordered.firstIndex(of: b.cat) ?? Int.max
                return ia < ib
            }
            .map { SensorGroup(title: $0.cat, items: $0.items) }
    }

    private static func tempColor(_ v: Double) -> Color {
        if v >= 85 { return .red }
        if v >= 70 { return .orange }
        if v >= 45 { return .primary }
        return .green
    }

    @ViewBuilder
    private var sensorsSection: some View {
        if let s = model.status {
            VStack(alignment: .leading, spacing: 6) {
                // 整行可点：文字、数字、箭头都算命中区（DisclosureGroup 只有箭头能点）
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { showAllSensors.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showAllSensors ? 90 : 0))
                        Text("全部温度传感器")
                        Spacer()
                        Text("\(s.temps?.count ?? 0) 个")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAllSensors {
                    if let temps = s.temps {
                        VStack(spacing: 4) {
                            HStack {
                                Text("分类概览").font(.caption2).foregroundStyle(.secondary)
                                Spacer()
                                Picker("统计方式", selection: $summaryStat) {
                                    ForEach(SummaryStat.allCases, id: \.self) { stat in
                                        Text(stat.rawValue).tag(stat)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .controlSize(.mini)
                                .font(.caption2)
                                .frame(width: 110)
                            }
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(Self.sensorGroups(temps)) { group in
                                        let expanded = expandedCategories.contains(group.title)
                                        VStack(alignment: .leading, spacing: 2) {
                                            // 分类头也整行可点（和上面「全部温度传感器」一致）
                                            Button {
                                                withAnimation(.easeInOut(duration: 0.12)) {
                                                    if expanded {
                                                        expandedCategories.remove(group.title)
                                                    } else {
                                                        expandedCategories.insert(group.title)
                                                    }
                                                }
                                            } label: {
                                                HStack(spacing: 5) {
                                                    Image(systemName: "chevron.right")
                                                        .font(.system(size: 8, weight: .semibold))
                                                        .foregroundStyle(.secondary)
                                                        .rotationEffect(.degrees(expanded ? 90 : 0))
                                                    Text(group.title)
                                                        .font(.caption).bold()
                                                    Spacer(minLength: 4)
                                                    let v = statValue(group.items)
                                                    Text("\(summaryStat.rawValue) \(String(format: "%.1f", v))°C")
                                                        .font(.caption.monospacedDigit())
                                                        .foregroundStyle(Self.tempColor(v))
                                                    Text("\(group.items.count)")
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(.tertiary)
                                                }
                                                .padding(.vertical, 2)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            if expanded {
                                                ForEach(group.items, id: \.key) { t in
                                                    HStack {
                                                        Text(SensorCatalog.info(for: t.key).name)
                                                            .font(.caption)
                                                            .lineLimit(1)
                                                        Text(t.key)
                                                            .font(.caption2.monospaced())
                                                            .foregroundStyle(.tertiary)
                                                        Spacer(minLength: 4)
                                                        Text(String(format: "%.1f°C", t.celsius))
                                                            .font(.caption.monospacedDigit())
                                                            .foregroundStyle(Self.tempColor(t.celsius))
                                                    }
                                                    .padding(.leading, 12)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .frame(height: 196)
                        }
                    } else {
                        Text("暂无数据（daemon 版本过旧，点设置里的「更新 daemon」）")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
        }
    }

    // MARK: - 模式区

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("控制模式").font(.caption).foregroundStyle(.secondary)
            Picker("模式", selection: Binding(
                get: { model.status?.policy.mode ?? .auto },
                set: { model.setMode($0) }
            )) {
                Text("系统自动").tag(FanMode.auto)
                Text("手动").tag(FanMode.manual)
                Text("满速").tag(FanMode.max)
                Text("60%").tag(FanMode.percent60)
            }
            .pickerStyle(.segmented)
            .disabled(model.status == nil || model.status?.guardTripped == true)
        }
    }

    // MARK: - 手动滑块

    private var manualSlider: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("目标转速")
                Spacer()
                Text("\(Int(model.manualTargetInput)) RPM")
                    .font(.body.monospacedDigit())
            }
            Slider(
                value: Binding(
                    get: { model.manualTargetInput },
                    set: { model.manualTargetInput = $0 }
                ),
                in: manualRange.min...manualRange.max,
                step: 50,
                onEditingChanged: { editing in
                    if !editing {
                        model.setManualTarget(model.manualTargetInput)
                    }
                }
            )
        }
    }

    private var manualRange: (min: Double, max: Double) {
        guard let f0 = model.status?.fans.first else { return (1500, 5400) }
        return (f0.min, f0.max)
    }

    // MARK: - 底部

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let msg = model.errorMessage, !msg.isEmpty {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
            if let s = model.status {
                HStack(spacing: 6) {
                    Text("v\(s.version) · 运行 \(Int(s.daemonUptime / 60)) 分钟")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                    Button("设置…") { showSettings = true }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    Button("退出") {
                        model.stopPolling()
                        NSApplication.shared.terminate(nil)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
            } else {
                HStack {
                    Spacer()
                    Button("设置…") { showSettings = true }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    Button("退出") {
                        model.stopPolling()
                        NSApplication.shared.terminate(nil)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
            }
        }
    }
}
