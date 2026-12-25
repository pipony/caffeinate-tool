#!/bin/bash
# caffeinate-tool 构建脚本。只需要 Command Line Tools（swiftc / iconutil / codesign），不依赖 Xcode 工程。
#
#   ./build.sh            编译到 build/caffeinate-tool.app
#   ./build.sh install    编译，安装到 /Applications（不可写时装到 ~/Applications），然后启动
#   ./build.sh docs       重新生成 README 里的配图（改了图标之后用）
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="caffeinate-tool"
BUNDLE_ID="com.huangxindi.caffeinate-tool"
MIN_MACOS="13.0"          # 开机自启动用到的 SMAppService 从这个版本开始提供
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
COMMAND="${1:-build}"

make_dir() { mkdir -p "$@"; }

# ---------- 图标 ----------
# App 图标由代码生成；生成器或几何代码有变动时才重新生成
generate_app_icon() {
    local iconset="$BUILD_DIR/AppIcon.iconset" icns="$BUILD_DIR/AppIcon.icns"
    if [ ! -f "$icns" ] || [ tools/generate-app-icon.swift -nt "$icns" ] || [ Shared/Geometry.swift -nt "$icns" ]; then
        echo "==> 生成 App 图标"
        rm -rf "$iconset"
        make_dir "$BUILD_DIR/.tools"
        xcrun swiftc -O -parse-as-library tools/generate-app-icon.swift Shared/Geometry.swift -o "$BUILD_DIR/.tools/generate-app-icon"
        "$BUILD_DIR/.tools/generate-app-icon" "$iconset"
        iconutil -c icns "$iconset" -o "$icns"
    fi
}

# ---------- 编译 ----------
build_app() {
    make_dir "$BUILD_DIR"
    generate_app_icon

    echo "==> 编译 $APP ($ARCH, macOS $MIN_MACOS+)"
    rm -rf "$APP"
    make_dir "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp Info.plist "$APP/Contents/Info.plist"
    cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

    xcrun swiftc \
        -O -swift-version 6 \
        -target "$ARCH-apple-macos$MIN_MACOS" -sdk "$SDK" \
        Sources/*.swift Shared/*.swift \
        -o "$APP/Contents/MacOS/$APP_NAME"

    # 临时签名（ad-hoc）。注册为登录项要求 app 带签名；本地编译的产物不过 Gatekeeper。
    codesign --force --sign - "$APP"
    codesign --verify --strict "$APP"
}

install_app() {
    local destination="/Applications"
    if [ ! -w "$destination" ]; then destination="$HOME/Applications"; fi
    make_dir "$destination"

    local target="$destination/$APP_NAME.app"
    if [ -e "$target" ]; then
        # 只覆盖"确实是本应用"的旧版本，别的东西不动
        local existing
        existing="$(defaults read "$target/Contents/Info" CFBundleIdentifier 2>/dev/null || true)"
        if [ "$existing" != "$BUNDLE_ID" ]; then
            echo "!! $target 已存在，且不是 $BUNDLE_ID（而是 '${existing:-未知}'），未覆盖。" >&2
            exit 1
        fi
        # 先让正在运行的旧版本退出（它的 caffeinate 子进程会随之释放）
        pkill -x "$APP_NAME" 2>/dev/null || true
        while pgrep -x "$APP_NAME" >/dev/null; do sleep 0.2; done
        rm -rf "$target"
    fi

    echo "==> 安装到 $target"
    # 登录项记录的是 app 的路径，所以请从安装后的位置启动它
    cp -R "$APP" "$target"
    open "$target"
    echo "已启动。菜单栏右上角的咖啡杯图标就是它。"
}

# ---------- README 配图 ----------
# 两张图都由代码生成，改了图标之后重新生成即可
render_docs_images() {
    make_dir "$BUILD_DIR/.tools" docs
    xcrun swiftc -O Sources/StatusIcon.swift Shared/Geometry.swift tools/preview-status-icon/main.swift -o "$BUILD_DIR/.tools/preview-status-icon"
    "$BUILD_DIR/.tools/preview-status-icon" docs/status-icons.png
    generate_app_icon
    cp "$BUILD_DIR/AppIcon.iconset/icon_256x256@2x.png" docs/app-icon.png
    echo "==> 已更新 docs/status-icons.png 和 docs/app-icon.png"
}

case "$COMMAND" in
    build) build_app ;;
    install) build_app; install_app ;;
    docs) render_docs_images ;;
    *) echo "用法：$0 [build|install|docs]" >&2; exit 2 ;;
esac
