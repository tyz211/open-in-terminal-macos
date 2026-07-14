#!/bin/zsh

# 将 Objective-C 源码编译并组装成标准 macOS .app 包。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="路径终端"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"

cd "$ROOT_DIR"
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"

# 使用系统 Cocoa 框架构建通用的原生菜单栏可执行文件。
clang -fobjc-arc -O2 \
  -framework Cocoa \
  -framework Carbon \
  -mmacosx-version-min=13.0 \
  "Sources/Route/main.m" \
  -o "$CONTENTS_DIR/MacOS/Route"

cp "Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

# 本地临时签名可以避免应用包在复制后出现签名结构错误。
codesign --force --deep --sign - "$APP_DIR"

echo "已生成：$APP_DIR"
