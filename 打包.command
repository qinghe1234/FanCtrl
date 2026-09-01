#!/bin/bash
# 双击打包 FanCtrl.app（内嵌 daemon，可分发），打包完自动打开。
# 双击运行或在终端执行 ./打包.command
set -euo pipefail
cd "$(dirname "$0")"

# 构建环境（绕过 /usr/bin 许可证检查壳）
# shellcheck disable=SC1091
source scripts/build-env.sh

echo "==> 编译 release..."
swift build -c release

echo "==> 打包 App（含 daemon）..."
./install.sh --app

APP="build/FanCtrl.app"
echo ""
echo "✅ 打包完成：$APP"
echo "   - 双击即可运行；首次使用会弹出安装守护进程的密码框"
echo "   - 发给别人：直接拷贝 build/FanCtrl.app"

open "$APP"

echo "按回车关闭窗口…"
read -r
