import Foundation

// 用法:
//   FanDaemon                 # 生产模式（root，写 SMC）
//   FanDaemon --readonly      # 只读调试模式（无需 root，不写 SMC）
let readOnly = CommandLine.arguments.contains("--readonly")
let controller = DaemonController(readOnly: readOnly)
controller.start()
dispatchMain()
