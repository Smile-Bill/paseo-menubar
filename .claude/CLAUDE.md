# Fork Vibe Coding Rules (`Smile-Bill/paseo-menubar`)

这些规则仅作用于本仓库，不改动全局或公司仓库配置。具体代码架构与不变量仍以根目录 [AGENTS.md](../AGENTS.md) 为准。

## 仓库与分支规范

- `origin` 为个人 Fork（`Smile-Bill/paseo-menubar`），`upstream` 为上游（`gpambrozio/paseo-menubar`，已设置 `no_push` 禁推）。
- 同步上游：`git fetch upstream && git checkout main && git merge --ff-only upstream/main && git push origin main`（或使用 `gh repo sync Smile-Bill/paseo-menubar`）。
- 严禁直接在 `main` 上修改或直接推送提交；所有功能开发、Bug 修复必须从最新 `main` 切出 `feat/<issue>-<slug>` 或 `fix/<issue>-<slug>` 分支（配合 Paseo Worktree 隔离）。
- 尽量避免修改上游既有文档与工作流文件（如 `AGENTS.md`、`.github/workflows/ci.yml`、`release.yml`），Fork 专属改动保持在独立文件中以减少上游同步冲突。

## 云端测试与打包

- 本地 Mac mini 当前未安装 Swift 6.1+ Xcode 工具链；提交后通过 GitHub Actions（`.github/workflows/fork-build.yml`）在 `macos-15` Runner 上运行 `npm run typecheck`、`npx vitest run`、`swift test --package-path PaseoIconPackage` 及无签名打包。
- 需要本地下载云端产物时，使用 `gh run download <run-id>` 获取 `Paseo-Icon-<version>-arm64-unsigned.zip`。

## 协作权限边界

- 可直接执行：查看/创建 Issue（`gh issue`）、同步上游（非冲突情况下）、切分支开发、推送功能分支、发起 PR（`gh pr create`，关联 `Closes #<id>`）、查看/下载 CI 构建结果。
- 必须先取得用户明确确认后才执行：合并 PR（`gh pr merge`）、直接推送或强推 `main`、打正式版本 Tag（`v*`）或删除远程分支以外的破坏性操作。
