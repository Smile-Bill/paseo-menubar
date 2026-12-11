# Paseo Icon

在 macOS 菜单栏查看 [Paseo](https://paseo.sh) 工作区的状态。扫一眼就知道哪些会话在运行、哪些需要你处理，点开面板即可跳到对应会话。

本仓库源自 Gustavo Ambrozio 和贡献者创建的 [gpambrozio/paseo-menubar](https://github.com/gpambrozio/paseo-menubar)，现由 Smile-Bill 独立维护。感谢原作者和上游贡献者为菜单栏应用及其原生实现所做的工作。项目沿用 [AGPL-3.0-or-later 许可证](LICENSE)。

## 界面预览

截图来自 0.5.14 本地构建，展示的功能以实际安装版本为准。

### 在菜单栏看实时进度

铃铛和跑鞋分别显示需要处理的事项数和运行中的会话数。菜单栏还能显示会话当前的工具操作或最新输出。

<a href="docs/screenshots/menubar-live-zh-cn.png"><img src="docs/screenshots/menubar-live-zh-cn.png" width="570" alt="macOS 菜单栏显示需要处理的事项数、运行中的会话数和当前工具操作"></a>

### 在面板里切换会话

可以选择「仅计数」「全部」或「指定会话」。面板会集中显示等待输入、失败或待审查的事项，也会列出运行中的会话。点击对应条目即可在 Paseo 中打开。

<a href="docs/screenshots/panel-running-zh-cn.png"><img src="docs/screenshots/panel-running-zh-cn.png" width="480" alt="Paseo Icon 面板显示三个菜单栏模式和一条正在运行的会话"></a>

### 按完成时间回看工作区

「已完成」默认收起，展开后按进入完成状态的时间从新到旧排列。长列表可独立滚动，展开后仍能直接使用下方的主机状态、打开 Paseo、登录时启动和退出等操作。

<a href="docs/screenshots/panel-done-zh-cn.png"><img src="docs/screenshots/panel-done-zh-cn.png" width="480" alt="已完成列表展开并独立滚动，主机状态和退出入口仍在下方可见"></a>

## 安装

- 需要 Apple Silicon 芯片的 Mac，运行 macOS 14 或更高版本。
- 先安装 [Paseo 桌面应用](https://paseo.sh)，并在其中配对至少一台主机。
- 从[本仓库的发布页](https://github.com/Smile-Bill/paseo-menubar/releases/latest)下载 `arm64.dmg`，打开后把 `PaseoIcon.app` 拖入「应用程序」。也可以下载 ZIP，解压后将应用移入同一目录。
- 本仓库发布的构建未经 Apple 公证。首次打开时如果 macOS 拦截应用，请先确认下载来源，再按「系统设置 → 隐私与安全性」中的提示操作。

Paseo Icon 会自动读取 Paseo 桌面应用中已配对的主机。可以在面板里展开主机列表查看连接状态。直连主机需要单独设置守护进程密码时，可以在对应主机下保存密码，密码由 macOS 钥匙串管理。

上游维护的 Homebrew 安装命令为 `brew install --cask gpambrozio/tap/paseo-menubar`，会安装上游发布的版本。

## 从源码构建

需要 Xcode 16.3 或更高版本，以及 Node.js 和 npm。应用位于 [PaseoIconPackage](PaseoIconPackage)，使用 Swift、SwiftUI 和 AppKit。

```bash
npm install
npm run icons
swift build --package-path PaseoIconPackage
npm run typecheck
npm test
```

如果本机安装了 Homebrew 的 `libvips`，可以用 `SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install` 安装依赖。开发约定见 [AGENTS.md](AGENTS.md)，原项目的设计文档见 [docs/superpowers](docs/superpowers)。
