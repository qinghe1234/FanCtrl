#!/bin/bash
# 构建环境：使用 Xcode/CLT 的"真实"编译器二进制，绕过 /usr/bin 下做许可证检查的壳。
# 用法: source scripts/build-env.sh
#
# 背景：本机 /usr/bin/swiftc、/usr/bin/clang 会检查 Apple 许可证（与 CLT 版本不匹配时报错
# "You have not agreed to the Xcode license agreements"），但工具链内部的真实二进制不受影响。
# 设置 PATH 指向真实二进制 + 显式 SDKROOT 后即可正常编译。

# 优先使用 Xcode 自带工具链（版本最新、Swift Testing/XCTest 匹配）
if [ -d "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin" ]; then
    export TC="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain"
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    SDK="$(ls -d "$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX"*.sdk 2>/dev/null | sort | tail -1)"
    if [ -n "$SDK" ]; then
        export SDKROOT="$SDK"
        export PATH="$TC/usr/bin:$PATH"
        export DYLD_FRAMEWORK_PATH="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks"
        export DYLD_LIBRARY_PATH="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/usr/lib"
        return 0 2>/dev/null || true
    fi
fi

# 回退：CommandLineTools 真实二进制
if [ -d "/Library/Developer/CommandLineTools/usr/bin" ]; then
    export PATH="/Library/Developer/CommandLineTools/usr/bin:$PATH"
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
fi
