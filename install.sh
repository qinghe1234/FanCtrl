#!/bin/bash
# FanCtrl 安装脚本
# 用法:
#   ./install.sh          # 编译并安装 daemon + 菜单栏 App（需要 sudo，会提示密码）
#   ./install.sh --app    # 只打包菜单栏 App 到 build/（不需要 sudo）
#   ./install.sh uninstall # 卸载 daemon、配置、socket 与 App（需要 sudo）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

# 构建环境：绕过 /usr/bin 的许可证检查壳（详见 scripts/build-env.sh）
# shellcheck disable=SC1091
source "$ROOT/scripts/build-env.sh"

BUILD_DIR="$ROOT/build"
APP_NAME="FanCtrl"
DAEMON_NAME="FanDaemon"
DAEMON_BIN="/usr/local/libexec/fanctrl/$DAEMON_NAME"
PLIST="/Library/LaunchDaemons/com.fanctrl.daemon.plist"
CONFIG_DIR="/etc/fanctrl"
SOCKET_DIR="/var/run/fanctrl"
LAUNCHD_LABEL="com.fanctrl.daemon"

echo "==> 编译（release）..."
swift build -c release

if [ "${1:-}" = "uninstall" ]; then
    echo "==> 卸载..."
    # 三个作业都要停：主 daemon、自更新作业、卸载作业（后两个可能残留）
    for label in com.fanctrl.daemon com.fanctrl.updater com.fanctrl.uninstaller; do
        sudo launchctl bootout "system/$label" 2>/dev/null || true
    done
    sudo rm -f /Library/LaunchDaemons/com.fanctrl.daemon.plist \
               /Library/LaunchDaemons/com.fanctrl.updater.plist \
               /Library/LaunchDaemons/com.fanctrl.uninstaller.plist \
               /etc/sudoers.d/fanctrl
    sudo rm -rf /usr/local/libexec/fanctrl /usr/local/var/fanctrl \
                "$CONFIG_DIR" "$SOCKET_DIR"
    # App 本体：装了就去掉（存在 /Applications 里那份，以及本地产物）
    sudo rm -rf /Applications/$APP_NAME.app
    rm -rf "$BUILD_DIR/$APP_NAME.app"
    # 用户级开机自启项
    rm -f "$HOME/Library/LaunchAgents/com.fanctrl.app.plist"
    echo "已卸载：后台服务、配置、开机自启项、$APP_NAME.app。风扇控制已交还系统。"
    exit 0
fi

# ---------- 菜单栏 App 打包 ----------
echo "==> 打包 $APP_NAME.app ..."
mkdir -p "$BUILD_DIR/$APP_NAME.app/Contents/MacOS" "$BUILD_DIR/$APP_NAME.app/Contents/Resources"
cp ".build/release/$APP_NAME" "$BUILD_DIR/$APP_NAME.app/Contents/MacOS/$APP_NAME"
# 内嵌 daemon：App 首次运行可自动安装（双击即用，可分发）
cp ".build/release/$DAEMON_NAME" "$BUILD_DIR/$APP_NAME.app/Contents/Resources/$DAEMON_NAME"
# App 图标
if [ -f "$ROOT/dev/AppIcon.icns" ]; then
    cp "$ROOT/dev/AppIcon.icns" "$BUILD_DIR/$APP_NAME.app/Contents/Resources/AppIcon.icns"
    echo "   -> 已添加图标 AppIcon.icns"
fi
cat > "$BUILD_DIR/$APP_NAME.app/Contents/Info.plist" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>com.fanctrl.app</string>
    <key>CFBundleName</key><string>FanCtrl</string>
    <key>CFBundleDisplayName</key><string>风扇控制器</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.8.3</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST_EOF
printf 'APPL????' > "$BUILD_DIR/$APP_NAME.app/Contents/PkgInfo"
codesign --force --sign - "$BUILD_DIR/$APP_NAME.app" >/dev/null 2>&1 || true
echo "   -> $BUILD_DIR/$APP_NAME.app"

if [ "${1:-}" = "--app" ]; then
    echo "仅打包 App 完成。daemon 未安装。"
    exit 0
fi

# ---------- daemon 安装 ----------
echo "==> 安装 root daemon（需要管理员密码）..."
sudo mkdir -p "$(dirname "$DAEMON_BIN")" "$CONFIG_DIR" "$SOCKET_DIR"
sudo cp ".build/release/$DAEMON_NAME" "$DAEMON_BIN"
sudo chmod 755 "$DAEMON_BIN"
# 统一 ad-hoc 签名，避免 launchd 因签名校验拒绝启动（系统级 daemon 强制校验）
sudo codesign --force --sign - "$DAEMON_BIN" >/dev/null 2>&1 || true

# 配置：写入允许连接的用户（当前安装者）。
# 注意：若用 `sudo ./install.sh` 运行整个脚本，id -u 会是 0（root），
# 必须用 SUDO_UID（sudo 注入的真实用户 uid）或非 sudo 时的 id -u。
MY_UID="${SUDO_UID:-$(id -u)}"
CONFIG_OK="false"
if sudo test -f "$CONFIG_DIR/config.json"; then
    # 校验现有配置可被 FanPolicy 解码（mode 合法、含必要字段）
    if /usr/bin/python3 - "$CONFIG_DIR/config.json" <<'PY_EOF'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    p = d.get("policy", {})
    ok = (isinstance(d.get("allowedUIDs"), list) and d.get("allowedUIDs")
          and p.get("mode") in ("auto", "manual", "max", "percent60")
          and "tempCeiling" in p)
    sys.exit(0 if ok else 1)
except Exception:
    sys.exit(1)
PY_EOF
    then
        echo "   保留已有配置 $CONFIG_DIR/config.json"
        CONFIG_OK="true"
    else
        echo "   现有配置格式无效，将重写"
    fi
fi

if [ "$CONFIG_OK" != "true" ]; then
    cat > /tmp/fanctrl-config.json <<JSON_EOF
{
  "allowedUIDs": [$MY_UID],
  "policy": {
    "mode": "auto",
    "manualTarget": 2500,
    "tempCeiling": 100,
    "guardCoolDelta": 5
  }
}
JSON_EOF
    sudo cp /tmp/fanctrl-config.json "$CONFIG_DIR/config.json"
    rm -f /tmp/fanctrl-config.json
    echo "   已写入 ${CONFIG_DIR}/config.json（允许 UID ${MY_UID}）"
fi

cat > /tmp/com.fanctrl.daemon.plist <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LAUNCHD_LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DAEMON_BIN</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key><false/>
    </dict>
    <key>ProcessType</key><string>Background</string>
</dict>
</plist>
PLIST_EOF
sudo cp /tmp/com.fanctrl.daemon.plist "$PLIST"
rm -f /tmp/com.fanctrl.daemon.plist

echo "==> 启动 daemon ..."
# 先显式交还风扇控制，避免安装前遗留的手动满速状态
sudo "$BUILD_DIR/../.build/release/SmcProbe" --reset-fans >/dev/null 2>&1 || true
# 重装/升级时必须 bootout + bootstrap，而不是直接 kickstart：
# 替换二进制会改变它的 cdhash，launchd 依据上次注册记下的启动约束（Launch Constraint）
# 会把新进程以 "SIGKILL (Code Signature Invalid) / Launch Constraint Violation" 杀掉，
# 表现为 daemon 一直 "spawn scheduled" 但起不来。
if sudo launchctl print "system/$LAUNCHD_LABEL" >/dev/null 2>&1; then
    sudo launchctl bootout "system/$LAUNCHD_LABEL" 2>/dev/null || true
    sleep 1
fi
sudo launchctl bootstrap system "$PLIST" 2>/dev/null || sudo launchctl load -w "$PLIST" 2>/dev/null || true
sudo launchctl kickstart -k "system/$LAUNCHD_LABEL" 2>/dev/null || true

# ---------- 更新 staging 目录 ----------
# App 把新二进制写进这里，再由 root 的 daemon 自己替换 —— 不需要 sudoers，
# 也不需要 App 侧任何提权（整个更新链路只经过一条 unix socket 命令）。
STAGING_DIR="/usr/local/var/fanctrl/staging"
sudo mkdir -p "$STAGING_DIR"
sudo chown root:admin "$STAGING_DIR"
sudo chmod 775 "$STAGING_DIR"
# 旧版本用 sudoers 白名单实现免密更新，这里顺手清掉
if sudo test -f /etc/sudoers.d/fanctrl; then
    sudo rm -f /etc/sudoers.d/fanctrl
    echo "   已移除旧的 /etc/sudoers.d/fanctrl 白名单"
fi
sleep 1

echo ""
echo "✅ 安装完成。"
echo "   - daemon:  $DAEMON_BIN (root, 自启动)"
echo "   - 配置:    $CONFIG_DIR/config.json"
echo "   - 菜单栏 App: 打开 $BUILD_DIR/$APP_NAME.app"
echo ""
echo "验证:"
echo "   smctl 类工具不可用时，用诊断工具确认读取:"
echo "   swift run SmcProbe"
echo ""
echo "如果之前把 App 拖到 /Applications，重新拷贝:"
echo "   cp -R build/$APP_NAME.app /Applications/"
