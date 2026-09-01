import SwiftUI
import FanProtocol

struct MenuView: View {
    @ObservedObject var model: AppModel
    @State private var showAllSensors = false
    @State private var expandedCategories: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            statusSection
            Divider()
            sensorsSection
            modeSection
            if model.status?.policy.mode == .manual {
                manualSlider
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 330)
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

    // MARK: - 状态区

    @ViewBuilder
    private var statusSection: some View {
        if let s = model.status {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("最高温度")
                    Spacer()
                    Text(hottestText(s))
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(hottestColor(s))
                }
                ForEach(s.fans, id: \.index) { fan in
                    HStack {
                        Text("风扇 \(fan.index + 1)")
                        Spacer()
                        Text("\(Int(fan.actual)) RPM")
                            .font(.body.monospacedDigit())
                        Text("目标 \(Int(fan.target))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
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
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("无法获取状态").font(.body)
                if case .offline = model.connState {
                    if let msg = model.installMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("守护进程未运行，点击下方按钮一键安装并启动（需要管理员密码）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        model.installDaemon()
                    } label: {
                        Label(model.isInstalling ? "正在安装…" : "安装并启动守护进程",
                              systemImage: "bolt.shield")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isInstalling || model.status != nil)
                }
            }
        }
    }

    private func hottestText(_ s: DaemonStatus) -> String {
        guard let h = s.hottest else { return "--" }
        return String(format: "%.1f°C", h)
    }

    private func hottestColor(_ s: DaemonStatus) -> Color {
        guard let h = s.hottest else { return .secondary }
        if h >= 95 { return .red }
        if h >= 85 { return .orange }
        return .primary
    }

    // MARK: - 全部温度传感器

    private struct SensorGroup: Identifiable {
        let title: String
        let items: [TempSnapshot]
        var id: String { title }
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
            DisclosureGroup(isExpanded: $showAllSensors) {
                if let temps = s.temps {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            // 每个分类一个可折叠组，默认收起，只显示概览（最高温度 + 数量）
                            ForEach(Self.sensorGroups(temps)) { group in
                                DisclosureGroup(isExpanded: Binding(
                                    get: { expandedCategories.contains(group.title) },
                                    set: { expanded in
                                        if expanded {
                                            expandedCategories.insert(group.title)
                                        } else {
                                            expandedCategories.remove(group.title)
                                        }
                                    }
                                )) {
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
                                        .padding(.leading, 4)
                                    }
                                } label: {
                                    HStack {
                                        Text(group.title)
                                            .font(.caption).bold()
                                        Spacer()
                                        if let hottest = group.items.first {
                                            Text("最高 \(String(format: "%.1f", hottest.celsius))°C")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(Self.tempColor(hottest.celsius))
                                        }
                                        Text("\(group.items.count)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(height: 260)
                } else {
                    Text("暂无数据（daemon 版本过旧，请点下方「更新 daemon」）")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } label: {
                HStack {
                    Text("全部温度传感器")
                    Spacer()
                    Text("\(s.temps?.count ?? 0) 个")
                        .font(.caption2).foregroundStyle(.secondary)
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
            if let mode = model.status?.policy.mode, mode == .max || mode == .percent60 {
                Text("满速 = 每个风扇按其自身最大转速；60% = 各自最大转速的 60%")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
            Toggle("开机自启", isOn: Binding(
                get: { model.launchAtLogin },
                set: { _ in model.toggleLaunchAtLogin() }
            ))
            .toggleStyle(.switch)
            .font(.caption)
            HStack {
                if let s = model.status {
                    Text("v\(s.version) · daemon 运行 \(Int(s.daemonUptime / 60)) 分钟")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if model.status != nil {
                    Button("更新 daemon") { model.installDaemon() }
                        .font(.caption2)
                        .disabled(model.isInstalling)
                }
                Button("退出") {
                    model.stopPolling()
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }
}
