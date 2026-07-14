# 路径终端

一个轻量的原生 macOS 菜单栏 App。选择或拖入文件夹后，它会在系统自带的 Terminal.app 中打开该目录。

## 功能

- 菜单栏常驻，不占用 Dock
- 使用系统文件夹选择器
- 支持把文件夹直接拖入弹窗
- 支持用户录制并持久化系统全局快捷键
- 保存最近使用的 6 个文件夹
- 全程使用 macOS 原生 AppKit，不依赖第三方库

## 环境要求

- macOS 13 或更高版本
- Xcode Command Line Tools；无需安装第三方依赖

## 生成 App

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open "dist/路径终端.app"
```

生成的应用位于 `dist/路径终端.app`。当前脚本使用本地临时签名，适合本机使用；若要公开分发，需要配置 Apple Developer 证书并进行公证。

运行后，点击菜单栏中的终端图标即可选择文件夹。

## 生成安装包

```bash
chmod +x scripts/build_installer.sh
./scripts/build_installer.sh
open "dist/路径终端-1.0.0.pkg"
```

安装包会将应用安装到“应用程序”目录。它未使用 Apple Developer 证书签名和公证，适合本机或受信任环境使用；若要面向公众分发，请使用开发者证书重新签名、签署安装包并进行公证。

## 设置快捷键

点击菜单栏中的终端图标，再点击“全局快捷键”右侧的按键按钮，然后按下新的组合键。快捷键至少需要包含 Command、Option、Control 或 Shift 中的一个；按 Escape 可以取消录制。

默认快捷键为 `⌥⌘O`。应用运行期间，即使其他 App 位于前台，也可以用该快捷键直接打开文件夹选择器。
