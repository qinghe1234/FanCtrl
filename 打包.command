#!/bin/bash
# 双击打包 FanCtrl：.pkg（安装器）+ .dmg（分发外壳），打包完自动打开 build/。
# 双击运行或在终端执行 ./打包.command
set -euo pipefail
cd "$(dirname "$0")"

# 构建环境（绕过 /usr/bin 许可证检查壳）
# shellcheck disable=SC1091
source scripts/build-env.sh

echo "==> 编译 + 打 pkg/dmg ..."
./packaging/make-pkg.sh

VERSION="$(sed -n 's/.*kFanCtrlVersion = "\(.*\)".*/\1/p' Sources/FanDaemon/DaemonController.swift | head -1)"
echo ""
echo "✅ 打包完成"
echo "   dmg: build/FanCtrl-$VERSION.dmg   ← 发给别人 / 双击安装"
echo "   pkg: build/FanCtrl-$VERSION.pkg   ← 只有安装器本身"
echo "   安装器会把 App 放进「应用程序」并注册开机自启的 root 后台服务，之后更新不再弹密码框。"

open "build"

echo "按回车关闭窗口…"
read -r
