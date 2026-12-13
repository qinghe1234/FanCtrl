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
- **功耗显示**：整机功耗（`PSTR`）+ 充电功率（`BatteryPower`）+ 适配器输入（`SystemPowerIn`），面板带近 3 分钟曲线。
- **菜单栏可切换显示**：六档 —— 仅图标 / 最高温度 / 风扇转速 / 整机功率 / 输入总功率 / **自动**（充电看充电功率，充满或拔电看整机功率），在「设置…」里切换立即生效。
- **免授权更新 daemon**：App 只管把新二进制放进 staging，由 root 的 daemon 自己替换重启，不弹密码框、不需要 sudoers。
- **免授权卸载**：设置页一键卸载，连 `/Applications/FanCtrl.app` 一起删干净，同样不弹密码框。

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

## 使用（装一次 pkg，之后零授权）

**方式一：Homebrew（一行安装）**
```console
brew install --cask qinghe1234/tap/fanctrl
```
安装过程会请求一次管理员密码（pkg 要写 `/Library/LaunchDaemons` 与 `/usr/local`）。
升级：`brew upgrade --cask fanctrl`；卸载见下文。

**方式二：安装包（推荐）**
```console
./打包.command        # 双击此文件：编译 + 生成 build/FanCtrl-<版本>.pkg 与 .dmg
```
双击 `.pkg` 安装一次（这一步需要管理员授权，是**整台机器上唯一一次**）：
1. 安装器把 App 放进 `/Applications`、daemon 放进 `/usr/local/libexec/fanctrl` 并以 root 启动
2. 打开 App，菜单栏出现图标，自动连接
3. 之后更新 daemon、卸载，都不再需要密码（见下文「后台服务的更新」「卸载」）

> 注意：pkg 未签名。从网络收到的会带 quarantine，需右键 → 打开，或 `xattr -dr com.apple.quarantine`。

**方式三：命令行安装（可选）**
```console
./install.sh           # 编译 + 安装 daemon + 打包 App
python3 scripts/verify-fan-control.py   # 写路径验证（手动 → 满速 → 60% → 自动）
open build/FanCtrl.app
```

卸载：App 里「设置… → 卸载 FanCtrl」（同样不需要密码），或者命令行：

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

## 功耗显示（整机 / 充电）

三个数字，三个来源：

| 显示项 | 来源 | 说明 |
|---|---|---|
| 整机功耗 | SMC `PSTR` | 机器自身消耗，插电/用电池都有值，25–40 W 随负载变化 |
| 充电功率 | IOKit `PowerTelemetryData.BatteryPower` | 充进电池的功率，未充电时 ≈0，只在插电充电时显示 |
| 适配器输入 | IOKit `PowerTelemetryData.SystemPowerIn`（=SMC `PDTR`） | 电源适配器送进来的总功率 |

为什么充电功率非读 IOKit 不可：**SMC 里没有电池充电功率这个 key**。`Pb0f`（≈`PPBR`）是电池**放电**功率
——用电池时它 25–32 W 看着像"电池功率"，但一插电充电它就掉到 0.75 W，而实际充进电池的是 50+ W。
只有 `PowerTelemetryData` 给得对，而且三项自洽：

```
SystemPowerIn 86.8 W  =  SystemLoad 36.2 W  +  BatteryPower 50.6 W
```

（本机 M1 Max + 140W 适配器，电量 31% 时实测。）

展示方式：

- 面板顶部一行三个大数字：**最高温度 / 最高转速 / 整机功率**，扫一眼就够。
- 下面一条近 3 分钟的迷你曲线（90 点，2 秒一个），底部小字是这段时间的**峰值 / 均值**
  （鼠标悬停显示完整说明）；充电时右侧再补两个小标签：绿色电池 = 充进电池的功率，灰色插头 = 适配器输入。
- 菜单栏六档在「设置…」里选；**自动**档只按"插没插电"切换，看的是**输入总功率**而不是充进电池的那部分：

| 状态 | 图标 | 数值 |
|---|---|---|
| 插着电（充电中 / 已充满） | 🔌 `powerplug.fill` | 适配器输入总功率 |
| 电池供电 | ⚡ `bolt.fill` | 整机功耗 |

  充进电池的功率只在面板里以绿色标签出现，菜单栏不显示。
  （图标必须显式指定：`MenuBarExtra` 的 label 一旦回落到档位默认符号，拔电后就会一直停在电池图标上。）
  注意 macOS 会把 `MenuBarExtra` 的 label 当模板图渲染，**文字染色不生效**，所以"充电中"靠电池图标区分，不是靠绿色。
- 全部只做展示：不参与风扇曲线，也不影响护栏。曲线纵轴自适应（最小跨度 5 W），避免噪声被放大。

## 后台服务的更新（无需任何授权）

daemon 本身就是 root，所以"更新它"这件事交给它自己，不需要 sudo、不需要 sudoers 白名单、不需要 App 提权：

```
App（普通用户）
  └─ 把内嵌的新版二进制写进 /usr/local/var/fanctrl/staging/FanDaemon（root:admin 0775）
     └─ socket 发 {"cmd":"install_update"}
        └─ daemon（root）校验 staging → 写一次性作业 /Library/LaunchDaemons/com.fanctrl.updater.plist
           └─ launchd 以 root 拉起 `FanDaemon --install-update`
              ├─ 原子替换二进制 + chown root:wheel + ad-hoc 重签
              ├─ bootout + bootstrap 主 daemon（换二进制必须重新注册，否则启动约束杀进程）
              └─ 删掉一次性作业，自更新结束
```

两个关键约束：

- **更新者必须是独立作业**。`launchctl bootout` 会连带杀掉目标作业的整个进程树（resource coalition），如果 daemon 自己执行替换，它会在替换中途把自己杀掉，留下半个更新。所以走 `com.fanctrl.updater` 这个不常驻的一次性 LaunchDaemon。
- **二进制属主必须是 root:wheel**。staging 里的文件是普通用户写的（`apple:wheel`），系统级 LaunchDaemon 的可执行文件属于非 root 时 launchd 直接 `spawn failed` —— 所以替换前后都要 `chown`。

安装/更新后台服务本身仍然只通过安装包（`.pkg`）完成，App 内不再有任何提权代码。

## 卸载（同样无需授权）

入口：**菜单栏面板 → 设置… → 卸载 FanCtrl**（二次确认后执行；设置页是面板内就地切换，不是弹窗）。

机制和自更新完全对称——要删的 `/Library/LaunchDaemons`、`/usr/local/libexec`、`/Applications/FanCtrl.app`
都是 root 的文件，而 daemon 本身就是 root：

```
App（普通用户）
  └─ 删掉自己的开机自启项 ~/Library/LaunchAgents/com.fanctrl.app.plist
     └─ socket 发 {"cmd":"uninstall"}
        └─ daemon（root）写一次性作业 /Library/LaunchDaemons/com.fanctrl.uninstaller.plist
           └─ launchd 拉起 `FanDaemon --uninstall`
              ├─ bootout 主 daemon / 更新作业，删掉三个 plist
              ├─ 等 1.5 秒让 App 自己退出
              └─ 删 App 本体、二进制、staging、/etc/fanctrl、/var/run/fanctrl，收工
```

删的清单：后台服务（二进制 + 3 个 plist）、`/etc/fanctrl` 配置、`/usr/local/var/fanctrl`、
`/var/run/fanctrl`、`/Applications/FanCtrl.app`、`~/Library/LaunchAgents/com.fanctrl.app.plist`，
以及历史遗留的 `/etc/sudoers.d/fanctrl`。

比「先 bootout daemon 再删文件」多出来的两个细节：

- **先回复再动手**。App 收到 `{"event":"pong"}` 才会退出，作业等 1.5 秒再删 App 本体，
  否则会删掉一个正在运行的 bundle，留下"图标还在但点不开"的残局。
- **先删 plist，后删文件**。plist 一没，launchd 就不会再把 daemon 拉起来；
  顺序反了会出现"删到一半被重新拉起"的竞态。

daemon 已经不在了（被手动删过）时，App 退回一次管理员授权脚本 —— 那种状态下没有别的东西能以 root 身份删文件。

## 打包成 .pkg / .dmg

`.dmg` 只是分发外壳，`.pkg` 才是安装器 —— 需要 root 装后台服务的 App 都这么走（Firefox 企业版同理）。

```
./packaging/make-pkg.sh          # 编译 → 打 App → 组装 payload → pkgbuild → hdiutil
```

产物：

| 文件 | 里面是什么 |
|---|---|
| `build/FanCtrl-0.4.2.pkg` | 安装器：`/Applications/FanCtrl.app` + `/usr/local/libexec/fanctrl/FanDaemon` + `/Library/LaunchDaemons/com.fanctrl.daemon.plist` |
| `build/FanCtrl-0.4.2.dmg` | pkg + 安装说明，双击挂载后安装 |

关键点：

- **安装器本身以 root 跑**，所以 `packaging/scripts/postinstall` 里的 `install`、`launchctl bootstrap`、建 staging 目录都不需要额外授权 —— 用户只在双击 pkg 时输一次密码，之后 App 内更新 daemon 走白名单，无弹窗。
- **postinstall 恒 `exit 0`**，失败时回滚已装文件：只留下 helper 而没有 bootstrap 起来的 daemon，会让 App 以为"已安装"从而跳过授权路径，之后每次更新都坏到重启为止。
- **独立装到 `/Library/LaunchDaemons` 的 plist 必须自己写明可执行文件**（`ProgramArguments`）。只有 SMJobBless 装进 app bundle 的那份才能靠 bundle 布局自动定位。
- **payload 必须 `root:wheel` 且 755**（`pkgbuild --ownership recommended` 已保证）。staging 里的二进制是普通用户拷的（`apple:wheel`），`FanDaemon --install-update` 与 postinstall 都会 `chown root:wheel` —— 系统级 LaunchDaemon 的可执行文件属主不是 root 时 launchd 直接 `spawn failed`。
- pkg 未签名（无 Developer ID）。别人从网上下载会带 quarantine，需要右键→打开，或 `xattr -dr com.apple.quarantine`；本地自用不受影响。

安装 / 卸载：

```bash
sudo installer -pkg build/FanCtrl-0.7.0.pkg -target /     # 命令行安装（也可直接双击）

# 卸载（三选一）
#   1) App 内「设置… → 卸载 FanCtrl」（推荐，不需要密码）
#   2) ./install.sh uninstall
#   3) 手写命令：
sudo launchctl bootout system/com.fanctrl.daemon
sudo launchctl bootout system/com.fanctrl.updater
sudo launchctl bootout system/com.fanctrl.uninstaller
sudo rm -f /Library/LaunchDaemons/com.fanctrl.daemon.plist \
           /Library/LaunchDaemons/com.fanctrl.updater.plist \
           /Library/LaunchDaemons/com.fanctrl.uninstaller.plist \
           /etc/sudoers.d/fanctrl
sudo rm -rf /Applications/FanCtrl.app /etc/fanctrl /var/run/fanctrl \
            /usr/local/libexec/fanctrl /usr/local/var/fanctrl
rm -f ~/Library/LaunchAgents/com.fanctrl.app.plist
```

安装日志：`/var/log/fanctrl-install.log`。

## App 图标

- 应用图标与菜单栏是**同一个图形**：系统 SF Symbol `fan.fill`，白色字形 + 蓝色渐变圆角底。
- 主图 `dev/icon_1024.png` 由 `dev/make_icon.swift` 用 AppKit 渲染该符号（矢量取图 → 染白 → 叠渐变底），
  再由 `dev/make-iconset.sh` 生成全部尺寸的 `dev/AppIcon.icns`。
- 重新生成：`./dev/make-iconset.sh`（脚本会自动探测 Xcode 工具链与 macOS SDK，不写死版本号）；
  之后 `./install.sh --app` 重新打包即可。
- 菜单栏图标本身仍是 SF Symbol `fan.fill`（`connected`）/ `fan.slash`（离线）/ `exclamationmark.*`（护栏触发），自适应深浅色。

## 目录

```
fanctrl/
├── Package.swift
├── Sources/
│   ├── SMCCore/        # SMC 读写、数据解码、传感器发现
│   ├── CurveEngine/    # 曲线插值 / 迟滞 / 限速
│   ├── FanProtocol/    # 共享 DTO 与协议
│   ├── FanDaemon/      # root daemon（含自更新 / 自卸载的一次性作业）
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
