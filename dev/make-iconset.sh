#!/bin/bash
# 重新生成 App 图标：渲染 1024px 主图 → iconset → .icns
# 用法: ./dev/make-iconset.sh （或在 dev/ 目录下 ./make-iconset.sh）
set -euo pipefail
cd "$(dirname "$0")"

# 自动探测工具链与 SDK（不写死版本号；/usr/bin/swiftc 是许可证壳，必须用工具链内的真实二进制）
TC="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain"
if [ ! -d "$TC/usr/bin" ]; then
    TC="$(xcode-select -p 2>/dev/null)/Toolchains/XcodeDefault.xctoolchain"
fi
if [ ! -d "$TC/usr/bin" ]; then
    TC="/Library/Developer/CommandLineTools"
fi
export PATH="$TC/usr/bin:$PATH"

SDKS_DIR="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs"
[ -d "$SDKS_DIR" ] || SDKS_DIR="$(xcode-select -p 2>/dev/null)/Platforms/MacOSX.platform/Developer/SDKs"
[ -d "$SDKS_DIR" ] || SDKS_DIR="/Library/Developer/CommandLineTools/SDKs"
SDKROOT="$(ls -d "$SDKS_DIR"/MacOSX*.sdk 2>/dev/null | sort -V | tail -1)"
if [ -z "${SDKROOT:-}" ]; then
    echo "找不到 macOS SDK（$SDKS_DIR）" >&2
    exit 1
fi
echo "==> 工具链: $TC"
echo "==> SDK: $SDKROOT"

echo "==> 渲染主图..."
swiftc -sdk "$SDKROOT" make_icon.swift -o make_icon -framework AppKit -framework CoreGraphics
./make_icon icon_1024.png

echo "==> 生成 iconset..."
rm -rf AppIcon.iconset && mkdir AppIcon.iconset
S=icon_1024.png
sips -z 16 16 $S --out AppIcon.iconset/icon_16x16.png >/dev/null
sips -z 32 32 $S --out AppIcon.iconset/icon_16x16@2x.png >/dev/null
sips -z 32 32 $S --out AppIcon.iconset/icon_32x32.png >/dev/null
sips -z 64 64 $S --out AppIcon.iconset/icon_32x32@2x.png >/dev/null
sips -z 128 128 $S --out AppIcon.iconset/icon_128x128.png >/dev/null
sips -z 256 256 $S --out AppIcon.iconset/icon_256x256.png >/dev/null
sips -z 256 256 $S --out AppIcon.iconset/icon_128x128@2x.png >/dev/null
sips -z 512 512 $S --out AppIcon.iconset/icon_256x256@2x.png >/dev/null
sips -z 512 512 $S --out AppIcon.iconset/icon_512x512.png >/dev/null
cp $S AppIcon.iconset/icon_512x512@2x.png

echo "==> 生成 AppIcon.icns..."
iconutil -c icns AppIcon.iconset -o AppIcon.icns
echo "✅ 完成: $(pwd)/AppIcon.icns（重新运行 ./install.sh --app 即可打包进 App）"
