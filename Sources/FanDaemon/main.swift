import Foundation

// 用法:
//   FanDaemon                  # 生产模式（root，写 SMC）
//   FanDaemon --readonly       # 只读调试模式（无需 root，不写 SMC）
//   FanDaemon --install-update # 一次性更新作业：由 launchd 以 root 拉起，
//                              # 把 staging 里的新二进制装好并重启服务（不需要任何授权）
//   FanDaemon --uninstall      # 一次性卸载作业：由 launchd 以 root 拉起，
//                              # 删除后台服务、配置与 /Applications/FanCtrl.app
let arguments = CommandLine.arguments

if arguments.contains("--install-update") {
    exit(UpdateInstaller.run())
}

// 一次性卸载作业：同样由 launchd 以 root 拉起（见 Uninstaller.swift）。
if arguments.contains("--uninstall") {
    exit(Uninstaller.run())
}

let readOnly = arguments.contains("--readonly")
let controller = DaemonController(readOnly: readOnly)
controller.start()
dispatchMain()
