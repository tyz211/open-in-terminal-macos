#!/bin/zsh

# 先构建应用，再生成可双击安装到“应用程序”目录的 macOS 安装包。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="路径终端"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
INFO_PLIST="$APP_DIR/Contents/Info.plist"

"$ROOT_DIR/scripts/build_app.sh"

# 清除本机 Finder 产生的扩展属性，防止安装包中混入 AppleDouble 隐藏文件。
xattr -cr "$APP_DIR"

# 从应用自身的版本信息读取安装包版本，避免两处版本号出现偏差。
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST" 2>/dev/null || true)"
if [[ -z "$VERSION" ]]; then
  VERSION="1.0.0"
fi
PKG_PATH="$ROOT_DIR/dist/$APP_NAME-$VERSION.pkg"

rm -f "$PKG_PATH"

# 使用系统 pkgbuild 生成标准安装包；未配置开发者证书时适合本机或受信任环境分发。
pkgbuild \
  --component "$APP_DIR" \
  --install-location /Applications \
  --version "$VERSION" \
  "$PKG_PATH"

echo "已生成安装包：$PKG_PATH"
