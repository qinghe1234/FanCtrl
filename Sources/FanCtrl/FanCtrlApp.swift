import SwiftUI

@main
struct FanCtrlApp: App {
    @StateObject private var model = AppModel()

    init() {
        // 纯菜单栏工具，不占 Dock
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Label("FanCtrl", systemImage: iconName())
        }
        .menuBarExtraStyle(.window)
    }

    private func iconName() -> String {
        switch model.connState {
        case .connected, .readOnly:
            return model.status?.guardTripped == true ? "exclamationmark.triangle.fill" : "fan.fill"
        case .offline:
            return "fan.slash"
        case .error:
            return "exclamationmark.triangle"
        }
    }
}
