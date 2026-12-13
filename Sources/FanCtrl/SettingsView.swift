import SwiftUI

/// 设置页：菜单栏显示、开机自启、更新 daemon、卸载。
///
/// 不用 `.sheet`：`MenuBarExtra` 的弹窗里弹 sheet 会把整个窗口撑高、盖住面板内容，
/// 所以改成在同一个面板里就地切换页面。
struct SettingsView: View {
    @ObservedObject var model: AppModel
    /// 返回主面板
    let onClose: () -> Void

    /// 卸载前的二次确认
    @State private var confirmingUninstall = false
    /// 菜单栏图标旁显示什么（与菜单栏 label 共用同一个 key）
    @AppStorage("menuBarDisplay") private var menuBarDisplay: MenuBarDisplay = .icon

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Button {
                    onClose()
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("返回主面板")
                Text("设置")
                    .font(.headline)
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("菜单栏显示").font(.callout)
                    Spacer()
                    Picker("菜单栏显示", selection: $menuBarDisplay) {
                        ForEach(MenuBarDisplay.allCases) { option in
                            Text(option.menuTitle).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 168)
                }
                Text(menuBarDescription)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            Toggle("开机自启", isOn: Binding(
                get: { model.launchAtLogin },
                set: { _ in model.toggleLaunchAtLogin() }
            ))
            .toggleStyle(.switch)
            .font(.callout)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button {
                        model.installDaemon()
                    } label: {
                        Label(model.isInstalling ? "正在更新…" : "更新 daemon",
                              systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(model.isInstalling)
                    if model.isInstalling {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                if let msg = model.installMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("把 App 内嵌的最新版 daemon 交给后台服务自己替换并重启，不需要输入密码。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button(role: .destructive) {
                        confirmingUninstall = true
                    } label: {
                        Label(model.isUninstalling ? "正在卸载…" : "卸载 FanCtrl",
                              systemImage: "trash")
                    }
                    .disabled(model.isUninstalling || model.isInstalling)
                    if model.isUninstalling {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                Text("删除后台服务、/etc/fanctrl 配置、开机自启项和 /Applications/FanCtrl.app。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                if let s = model.status {
                    Text("v\(s.version) · 运行 \(Int(s.daemonUptime / 60)) 分钟")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("完成") { onClose() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .alert("卸载 FanCtrl？", isPresented: $confirmingUninstall) {
            Button("卸载并删除所有文件", role: .destructive) { model.uninstallApp() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除：后台服务 com.fanctrl.daemon、配置 /etc/fanctrl、开机自启项、以及 App 本体。此操作不可撤销。")
        }
    }

    /// 当前菜单栏档位的说明（自动档解释得细一点）。
    private var menuBarDescription: String {
        switch menuBarDisplay {
        case .icon: return "只在菜单栏放风扇图标，不占宽度。"
        case .temp: return "显示全部温度传感器里的最高温。"
        case .fans: return "显示两个风扇里转速高的那个。"
        case .power: return "显示整机功耗（SMC PSTR）。"
        case .adapter: return "显示适配器输入总功率，只有插电时才有值。"
        case .auto: return "插着电时显示适配器输入总功率（充电、充满都一样），拔电后显示整机功耗。充进电池的功率仍可在面板里看到。"
        }
    }
}