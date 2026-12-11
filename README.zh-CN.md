# Paseo Icon

[English](README.md) | 简体中文

一款面向 [Paseo](https://paseo.sh) 工作区的 macOS 菜单栏指示器。它显示哪些
工作区在等待你输入、哪些已失败、哪些已就绪待审查、哪些仍在运行，并支持从
托盘直接跳转到对应工作区 —— 无窗口、无 Dock 图标。

基于 AGPL-3.0-or-later 许可发布，详见 [LICENSE](LICENSE)。

## 界面预览

托盘图标取自所有主机中最紧急的那一档状态，并标注需要你处理的事项数量。
面板把工作分为三层 —— **需要你**、运行中的会话、**已完成** —— 点击任意
一行即可在 Paseo 中打开。

<table>
<tr>
<td align="center" width="33%"><b>等待输入</b><br>有 agent 在等你</td>
<td align="center" width="33%"><b>待审查</b><br>agent 已完成，尚未审查</td>
<td align="center" width="33%"><b>运行中</b><br>没有需要你的事项，因此不计数</td>
</tr>
<tr>
<td valign="top"><a href="docs/screenshots/needs-input.png"><img width="100%" src="docs/screenshots/needs-input.png" alt="托盘菜单中「等待输入」分组下的工作区"></a></td>
<td valign="top"><a href="docs/screenshots/ready-to-review.png"><img width="100%" src="docs/screenshots/ready-to-review.png" alt="托盘菜单中「待审查」分组下的工作区"></a></td>
<td valign="top"><a href="docs/screenshots/working.png"><img width="100%" src="docs/screenshots/working.png" alt="托盘菜单中只有「运行中」和「已完成」分组的工作区"></a></td>
</tr>
</table>

**需要你**列表汇集了所有等待你输入、已失败、待审查的工作区，以及已完成
但 Paseo 仍标记为未读的对话，按紧急度排序 —— 等你输入优先，其次失败，
最后完成。一条已完成的对话和它所在工作区的「待审查」行是同一件事的两面，
因此列表只保留一次，并直接以对话本身命名 —— 点击它才能打开对话并清除
未读标记。每行带有说明诉求的标记 —— 手形表示等你输入、叉形表示失败、
绿色对勾表示已完成 —— 分组并不损失信息。点击任意截图可查看原始大图。

运行中的会话列在列表下方，每条展示其 agent 此刻正在做什么；**已完成**
分组可折叠且默认收起 —— 点击标题即可展开或收起。

在工作区下方，每台主机都会报告自身的连接状态，因此某个守护进程失联时是
可见的，而不是悄无声息地消失。

## 安装

从[最新发布页](https://github.com/Smile-Bill/paseo-menubar/releases/latest)
下载 dmg，打开后把 `PaseoIcon.app` 拖到旁边的 `Applications` 文件夹上即可。
发布页同时附带应用的裸 zip 包，供喜欢手动拷贝的使用。

构建仅支持 Apple Silicon，需要 macOS 14 或更高版本。本 fork 的构建为
ad-hoc 签名、未经公证：首次打开可能需要右键 → **打开**，或对安装后的
应用执行 `xattr -cr PaseoIcon.app`。

本仓库是
[gpambrozio/paseo-menubar](https://github.com/gpambrozio/paseo-menubar)
的独立维护分支；上游的 Homebrew cask
（`brew install --cask gpambrozio/tap/paseo-menubar`）安装的是上游版本，
不是本 fork 的构建。

如需卸载：若曾在钥匙串保存过密码，先使用托盘中的**移除已保存密码**，
再从托盘退出（**退出 Paseo Icon**），最后从 `/Applications` 删除应用。

## 系统要求

Paseo Icon 需要安装 [Paseo 桌面应用](https://paseo.sh)，并且其中至少配对过
一台主机。它自身不运行 agent —— 它只是桌面应用已知守护进程的状态指示器和
启动器。

## 主机

无需任何配置。Paseo Icon 直接从 Paseo 桌面应用自身的存储中读取主机列表，
因此它显示的正是应用侧边栏中的那些主机，并复用应用已持有的凭据。在 Paseo
应用中配对一台主机，它稍后即出现在菜单栏；在其中移除，它也随之消失。

如需直连，展开主机摘要并选择主机下方的**守护进程密码…**。**保存并重试**
会把密码存入 macOS 钥匙串并重连该主机；已保存的密码对该主机及对应端点
优先生效。**移除已保存密码**则恢复使用桌面应用的凭据。

如果托盘显示**暂无主机**，说明桌面应用尚未配对任何主机。如果显示的是提及
Paseo 应用的配置错误，说明应用未安装或其存储无法读取；点击该行会打开
Paseo 应用，这两种情况都在那里解决。

## 菜单栏显示

铃铛与跑鞋图标分别显示「需要你」列表的事项数和运行中的会话数。菜单栏显示
方式可选择仅显示计数、轮播所有运行中的会话，或轮播面板中选定的会话。点击
面板中的会话可在 Paseo 中打开它。

当运行中的会话被展示在菜单栏上时，标签显示的是该会话**此刻正在做什么**，
而不是会话名称：正在执行的工具调用（**运行 `npm test`**、**读取
`MenuBarLabel.swift`**、**编辑…**、**搜索…**），没有工具在执行时则是最新
流式输出的模型正文，再否则是当前进行中的计划步骤。agent 的思考过程永远不会
显示；如果新一轮刚刚开始还没有任何输出，标签会临时回退为会话名称，直到有
内容输出为止。面板中的工作区行保留会话名称，并在其下方以淡色副标题展示相同
的实时内容。

实时内容订阅只针对菜单栏当前正在展示的那个会话 —— 把显示方式切回仅计数
即自动取消订阅，闲置时零开销。

界面跟随 macOS 语言偏好，内置英文与简体中文。若要新增语言，把
`PaseoIconCore/Resources` 下英文的 `Localizable.strings` 目录复制到新语言的
`.lproj` 目录并翻译其中的值，再把语言标识加入 `scripts/native-bundle.mjs`
的 `CFBundleLocalizations`。

## 开发

应用是 `PaseoIconPackage/` 下的一个 Swift 包。仓库根目录剩下的都是
`scripts/` 下的构建工具。

```bash
npm install
npm run icons                               # 托盘图标与应用图标
swift run --package-path PaseoIconPackage PaseoIcon
npm run typecheck
npm test                                    # 先跑 scripts 套件，再跑 swift test
npm run dist -- --version 0.4.0             # 构建未签名 bundle
```

托盘图标由 `npm run icons` 生成，不纳入版本管理。它们落地的目录以空目录形式
提交，因为包把它声明为资源，缺失时无法构建 —— 跳过图标步骤的克隆仍可正常
构建和测试，应用在启动时会指名缺失的图标。

在装有 Homebrew `libvips` 的 macOS 上，`npm install` 需要设置
`SHARP_IGNORE_GLOBAL_LIBVIPS=1`，否则 `sharp` 会尝试链接 Homebrew 的副本并
构建失败：

```bash
SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install
```

## 平台支持

仅支持 macOS。Windows 与 Linux 暂无构建。

## 设计

`docs/superpowers/` 收录了本应用赖以构建的设计文档及其后续计划。设计文档
具有约束力；计划文档则作为「为何如此设计」的记录保留，不作为指导。
相关约定见 [AGENTS.md](AGENTS.md)。
