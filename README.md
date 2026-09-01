# FanCtrl — macOS 菜单栏风扇调速（Apple Silicon）

自研的 macOS 风扇调速软件：**温度曲线自动调速 + 手动覆盖**，专为 Apple Silicon Mac 设计
（本仓库开发与验证基于 M1 Max MacBook Pro，macOS 14+）。

```
┌──────────────────┐        unix socket        ┌──────────────────────────────┐
│  FanCtrl.app     │  JSON 行协议 / getpeereid  │  FanDaemon（root LaunchDaemon） │
│  菜单栏界面        │ ────────────────────────► │  · 1s 控制循环                  │
│  · 温度/转速显示   │                           │  · 温度曲线引擎（迟滞/限速）       │
│  · 三模式切换      │                           │  · 热安全护栏（超温强制自动）       │
│  · 手动滑块        │                           │  · SMC 写入（保持手动模式对抗     │
│  · 曲线编辑        │                           │    thermalmonitord 抢回）        │
└──────────────────┘                           └──────────────────────────────┘
```

## 特性

- **四种控制模式**：系统自动 / 手动（滑块设定固定转速）/ 满速（每风扇各自最大转速）/ 60%（各自最大转速的 60%）。
- **开机自启**：daemon 由 LaunchDaemon 托管随系统启动；App 菜单里可一键开启登录自启（LaunchAgent）。
- **热安全护栏**：daemon 每秒监控全部温度传感器，任一超过上限（默认 100°C，硬上限 105°C）
  立即强制交还系统控制并锁存，直到温度回落到安全区。护栏不可关闭。
- **自动发现传感器**：枚举 SMC key，自动识别本机温度传感器（`Tp*` 热点为曲线主输入）
  与风扇 key（兼容 `F0Md`/`F0md` 大小写变体）。
- **优雅退出**：daemon 退出/被杀/崩溃重启都会把风扇交还系统控制，绝不"留砖"。

## 架构

| 组件 | 说明 |
|---|---|
| `SMCCore` | IOKit 读写 AppleSMC：80 字节 `SMCKeyData_t` 直传（selector=2），读无需特权，写需要 root |
| `FanPolicy` | 模式与目标转速计算（auto/manual/max/percent60，可单测） |
| `FanProtocol` | daemon 与 App 共享的 DTO 与 JSON 行协议 |
| `FanDaemon` | root LaunchDaemon：控制循环 + 护栏 + 写入 + unix socket 服务（`getpeereid` 校验对端 UID） |
| `FanCtrl` | 菜单栏 App（SwiftUI MenuBarExtra） |
| `SmcProbe` | 开发诊断工具：枚举并打印本机传感器 |

### SMC 写入要点（Apple Silicon）

- 手动控制 = 写模式键（`F0Md`）为 1 + 写目标转速（`F0Tg`，4 字节小端 float）。
- 部分机型需要先写 `Ftst=1` 解锁（两阶段自发现，自动回退重试）。
- 解锁后 macOS 的 `thermalmonitord` 会周期性抢回控制权（空闲约 4s / 热负载约 250ms），
  因此必须由**常驻 daemon 每秒重写**保持手动状态——一次性脚本不可行。

## 构建与安装

> ℹ️ 构建环境：本机 `/usr/bin/swiftc`、`/usr/bin/clang` 是带 Apple 许可证检查的壳（CLT 版本与许可证版本不匹配时会报错），
> 但工具链内部的真实二进制不受影响。`scripts/build-env.sh` 会自动定位 Xcode/CommandLineTools 的真实工具链并设置
> `PATH`/`SDKROOT`。**所有构建命令先 `source scripts/build-env.sh`**（install.sh 已内置）。

## 使用（双击即用，无需命令）

**方式一：双击 App（推荐，可分发）**
```console
./打包.command        # 打包（双击此文件即可）：编译 + 生成 build/FanCtrl.app（内嵌 daemon）
```
之后**双击 `build/FanCtrl.app`**：
1. 首次运行会自动弹出「安装守护进程」管理员密码框 → 输入密码
2. 几秒后菜单栏出现图标，自动连接
3. 发给别人：直接拷贝 `build/FanCtrl.app`（对方首次打开同样只需输一次密码）

> 注意：从网络/聊天软件收到的 app 会被 Gatekeeper 拦一次，右键 → 打开（或 `xattr -dr com.apple.quarantine`）。

**方式二：命令行安装（可选）**
```console
./install.sh           # 编译 + 安装 daemon + 打包 App
python3 scripts/verify-fan-control.py   # 写路径验证（手动 → 满速 → 60% → 自动）
open build/FanCtrl.app
```

卸载：

```console
./install.sh uninstall
```

### 开发调试（无需 root）

```console
source scripts/build-env.sh
swift build
swift run FanDaemon --readonly    # 只读模式：不写 SMC，App 会显示"只读"徽标
swift run FanCtrl                 # 连接只读 daemon 查看界面与读数
swift run SmcProbe                # 诊断：枚举传感器、打印实时温度/转速
swift test                        # 曲线引擎单元测试（11 个用例）
```

只读模式下 daemon 使用 `~/.fanctrl/` 作为配置目录，与生产路径互不影响。

## 配置

`/etc/fanctrl/config.json`（root 属主），App 内修改会实时同步写入：

```jsonc
{
  "allowedUIDs": [501],              // 允许连接 daemon 的用户（安装时写入）
  "policy": {
    "mode": "auto",                  // auto | manual | max | percent60
    "manualTarget": 2500,            // 手动目标 RPM
    "tempCeiling": 100,              // 护栏温度上限（85–105）
    "guardCoolDelta": 5              // 护栏解除滞后
  }
}
```

## 控制模式说明

1. 先观察本机真实数据：`swift run SmcProbe`（或 daemon 运行后看 App 显示的热点温度）。
2. 曲线以**热点类 `Tp*`** 为主输入（反应快）；`Ts*`（外壳）反应慢，等它热了芯片早已过热。
   默认 `sensors: []` 会自动取全部温度传感器中的最高值。
3. 在 App 的"编辑温度曲线"里按实测调整。
4. 建议 `fallSlewRate < slewRate`：降速更慢，让风扇继续带走热量，避免"刚转起来又掉下去"。

### 本机（M1 Max MacBook Pro 18,2）实测参考

开发验证时实测数据（`swift run SmcProbe`）：

- **2 个风扇**：范围 0 号 1499–5348 RPM、1 号 1499–5776 RPM（最低转速约 1500 RPM，曲线起点不宜低于此）。
- **223 个温度传感器、30 个热点**；空闲/轻载时最热的常为 `Tp0c`、`Tp0Y`、`Tp0M`、`Tp06`、`Tp02` 等
  （约 70–80°C 而风扇仅 ~1650 RPM——系统自动策略偏保守，这正是自定义曲线的用武之地）。
- 默认曲线 `[[75,1500],[85,2200],[95,3200],[105,4600]]` 可作起点，再按实测微调。

## 安全与风险

- 手动/曲线模式下热保护完全由 daemon 护栏兜底，**不要调高 tempCeiling 掩盖曲线问题**。
- macOS 大版本升级可能改变 SMC 行为（有先例），升级后用 `swift run SmcProbe` 复验一次。
- daemon 以 root 运行；`/etc/fanctrl/config.json` 的写权限等同于系统权限边界。
- 本软件按"自用工具"标准开发，未做签名/公证；首次打开 App 若被 Gatekeeper 拦截，
  右键 → 打开，或 `xattr -dr com.apple.quarantine build/FanCtrl.app`。

## App 图标

- 应用图标：`dev/icon_1024.png`（1024px 主图，蓝色渐变圆角底 + 白色六叶涡轮风扇）
- 标准图标：`dev/AppIcon.icns`（含全部 10 种尺寸，由 `dev/make_icon.swift` 生成）
- 重新生成：`swiftc dev/make_icon.swift -o /tmp/mkicon && /tmp/mkicon && cd dev && ./make-iconset.sh`（或直接改 `dev/make_icon.swift` 后重跑）
- 菜单栏图标：使用系统 SF Symbol `fan.fill`（自适应深浅色）

## 目录

```
fanctrl/
├── Package.swift
├── Sources/
│   ├── SMCCore/        # SMC 读写、数据解码、传感器发现
│   ├── CurveEngine/    # 曲线插值 / 迟滞 / 限速
│   ├── FanProtocol/    # 共享 DTO 与协议
│   ├── FanDaemon/      # root daemon
│   ├── FanCtrl/        # 菜单栏 App
│   └── SmcProbe/       # 诊断工具
├── Tests/CurveEngineTests/
├── install.sh
└── dev/smctest.c       # C 版 SMC 读路径验证（开发用）
```

## 验证状态（2026-09-01，本机实测）

- ✅ `swift build` / `swift build -c release` 全绿（Xcode 工具链）
- ✅ `swift test` 11/11 通过（插值/迟滞/升降速限制/传感器选择）
- ✅ `SmcProbe` 无特权读取：2 风扇、223 温度传感器、实时温度/转速
- ✅ daemon 端到端协议（unix socket）：ping / get_status / set_policy（曲线↔手动↔自动切换）、配置持久化、SIGPIPE 防护
- ✅ FanCtrl.app 打包启动验证
- ⏳ **SMC 写入（真实调速）**：daemon 以 root 运行后生效，需执行 `sudo ./install.sh`（代码路径已实现：
  直写 F0Md/F0Tg + 回读校验，失败自动走 Ftst 解锁路径；退出/重启自动交还系统控制）
