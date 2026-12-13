#!/bin/bash
# 打包 FanCtrl 为 .pkg（安装器）与 .dmg（分发外壳）
#
#   ./packaging/make-pkg.sh            # 生成 build/FanCtrl-<ver>.pkg 与 build/FanCtrl-<ver>.dmg
#   ./packaging/make-pkg.sh --no-dmg   # 只出 pkg
#   ./packaging/make-pkg.sh --no-build # 复用已有 build/FanCtrl.app，不重新编译
#
# pkg 里装三样东西（全部以 root 落地，安装器那一次授权就是全部授权）：
#   /Applications/FanCtrl.app
#   /usr/local/libexec/fanctrl/FanDaemon
#   /Library/LaunchDaemons/com.fanctrl.daemon.plist
# 再由 packaging/scripts/postinstall 做权限、配置、bootstrap 与免密码白名单。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DO_DMG=1
DO_BUILD=1
for arg in "$@"; do
    case "$arg" in
        --no-dmg) DO_DMG=0 ;;
        --no-build) DO_BUILD=0 ;;
        *) echo "未知参数: $arg"; exit 1 ;;
    esac
done

VERSION="$(sed -n 's/.*kFanCtrlVersion = "\(.*\)".*/\1/p' Sources/FanDaemon/DaemonController.swift | head -1)"
[ -n "$VERSION" ] || { echo "无法确定版本号"; exit 1; }
echo "==> FanCtrl $VERSION"

BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/FanCtrl.app"
STAGE="$ROOT/.pkg-stage"
PKG="$BUILD_DIR/FanCtrl-$VERSION.pkg"
DMG="$BUILD_DIR/FanCtrl-$VERSION.dmg"

if [ "$DO_BUILD" = "1" ]; then
    echo "==> 编译并打包 App"
    "$ROOT/install.sh" --app
fi
[ -d "$APP" ] || { echo "缺少 $APP"; exit 1; }
[ -f "$ROOT/.build/release/FanDaemon" ] || { echo "缺少 .build/release/FanDaemon"; exit 1; }

echo "==> 组装 payload"
rm -rf "$STAGE"
mkdir -p "$STAGE/Applications" \
         "$STAGE/usr/local/libexec/fanctrl" \
         "$STAGE/Library/LaunchDaemons"

cp -R "$APP" "$STAGE/Applications/FanCtrl.app"
# 安装器装的是"App + 独立 daemon"，App 内嵌的那份留着给首运行自更新用
cp "$ROOT/.build/release/FanDaemon" "$STAGE/usr/local/libexec/fanctrl/FanDaemon"
chmod 755 "$STAGE/usr/local/libexec/fanctrl/FanDaemon"

cat > "$STAGE/Library/LaunchDaemons/com.fanctrl.daemon.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.fanctrl.daemon</string>
    <!-- 独立装到 /Library/LaunchDaemons 的 plist 必须自己指明可执行文件；
         只有 SMJobBless 装进 app bundle 的那份才能靠 bundle 布局自动定位。 -->
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/libexec/fanctrl/FanDaemon</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key><false/>
    </dict>
    <key>ProcessType</key><string>Background</string>
</dict>
</plist>
PLIST

chmod 755 "$ROOT/packaging/scripts/postinstall"

# 去掉 AppleDouble（`._xxx`）与扩展属性，否则 pkg 里会混进一堆垃圾文件
dot_clean -m "$STAGE" 2>/dev/null || true
find "$STAGE" -name '._*' -delete 2>/dev/null || true
xattr -cr "$STAGE" 2>/dev/null || true

echo "==> pkgbuild"
# --ownership recommended：payload 统一按 root:wheel 落盘，不需要 sudo
pkgbuild \
    --root "$STAGE" \
    --identifier "com.fanctrl.pkg" \
    --version "$VERSION" \
    --scripts "$ROOT/packaging/scripts" \
    --ownership recommended \
    --install-location / \
    "$PKG"

echo "   -> $PKG ($(du -h "$PKG" | cut -f1))"

if [ "$DO_DMG" = "1" ]; then
    echo "==> dmg"
    DMG_STAGE="$ROOT/.dmg-stage"
    rm -rf "$DMG_STAGE"
    mkdir -p "$DMG_STAGE"
    cp "$PKG" "$DMG_STAGE/"
    cat > "$DMG_STAGE/安装说明.txt" <<TXT
FanCtrl $VERSION

1. 双击 FanCtrl-$VERSION.pkg，按提示安装（需要一次管理员密码）。
2. 安装器会把菜单栏 App 放进「应用程序」，并注册开机自启的风扇控制后台服务。
3. 之后在 App 里更新后台服务不需要再输密码。

卸载：打开「终端」执行
    sudo launchctl bootout system/com.fanctrl.daemon
    sudo rm -f /Library/LaunchDaemons/com.fanctrl.daemon.plist \\
               /usr/local/libexec/fanctrl/FanDaemon /etc/sudoers.d/fanctrl
    sudo rm -rf /Applications/FanCtrl.app /etc/fanctrl /var/run/fanctrl
TXT
    dot_clean -m "$DMG_STAGE" 2>/dev/null || true
    # hdiutil create 在新系统上提示 deprecated，优先用 diskutil；不可用再回退
    if ! diskutil image create from --volumeName "FanCtrl $VERSION" --format UDZO \
            "$DMG_STAGE" "$DMG" >/dev/null 2>&1; then
        hdiutil create -volname "FanCtrl $VERSION" -srcfolder "$DMG_STAGE" \
            -ov -format UDZO "$DMG" >/dev/null
    fi
    echo "   -> $DMG ($(du -h "$DMG" | cut -f1))"
    rm -rf "$DMG_STAGE"
fi

rm -rf "$STAGE"
echo ""
echo "✅ 打包完成"
echo "   pkg: $PKG"
[ "$DO_DMG" = "1" ] && echo "   dmg: $DMG"
echo ""
echo "安装：双击 pkg；或命令行 sudo installer -pkg \"$PKG\" -target /"
