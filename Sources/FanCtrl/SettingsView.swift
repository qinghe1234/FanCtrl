import SwiftUI

/// 设置页：开机自启、更新 daemon 等。
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("设置")
                .font(.headline)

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
                        Label(model.isInstalling ? "正在更新…" : "更新 daemon", systemImage: "arrow.triangle.2.circlepath")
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
                        .lineLimit(2)
                }
                Text("更新守护进程（需要管理员密码）：把 App 内嵌的最新版 daemon 安装并重启，修复或升级风扇控制。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            HStack {
                if let s = model.status {
                    Text("v\(s.version) · daemon 运行 \(Int(s.daemonUptime / 60)) 分钟")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 320, height: 230)
    }
}
