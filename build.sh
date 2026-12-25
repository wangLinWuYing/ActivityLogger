#!/usr/bin/env bash
# 构建 ActivityLogger.app（ad-hoc 自签名，本地自用）
# 用法：在项目根目录执行  ./build.sh
set -euo pipefail

APP_NAME="ActivityLogger"
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

echo "==> [1/4] swift build (release)"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "构建产物不存在：$BIN_PATH" >&2
    exit 1
fi

DIST="$ROOT/dist"
APP_BUNDLE="$DIST/${APP_NAME}.app"

echo "==> [2/4] 组装 .app bundle"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
cp "$ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> [3/4] ad-hoc 代码签名"
codesign --force --sign - "$APP_BUNDLE"
codesign --verify --strict --deep "$APP_BUNDLE"

echo "==> [4/4] 完成"
echo ""
echo "产物：$APP_BUNDLE"
echo "首次运行：在 Finder 中右键 app →「打开」确认一次。"
echo "在菜单栏打开活动中心。双击与按键计数需授予辅助功能和输入监控权限。"
echo ""
echo "想直接在前台看日志输出调试，可执行：swift run $APP_NAME"
