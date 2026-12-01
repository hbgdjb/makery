---
name: git-workflow
description: 在手机工作区里使用 git：初始化仓库、提交、分支、远程同步和冲突处理，包含本机 git 的 PATH 与 HTTPS 认证注意事项。
version: 1
---

# 何时使用

用户要在工作区里初始化版本库、查看改动、提交、建分支、合并、拉取/推送，或解决冲突时使用。只读代码、不涉及版本历史的任务不需要本技能。

# 先做环境检查

```bash
git --version
git rev-parse --is-inside-work-tree 2>/dev/null || echo "not a git repo"
git status --short
```

- 本机 git 由 DSH Mobile 运行时提供，`git` 已在 PATH 中，不要自己下载或编译 git。
- 如果 `git` 报 `cannot handle remote-https as a builtin`，说明运行时的 `git-remote-https` 缺失；告知用户需要更新 APK/运行时，不要在会话里改环境。

# 初始化与提交

```bash
git init
git config user.name "DSH Mobile"      # 仅在仓库没有配置时设置
git config user.email "mobile@local"
git add -A
git commit -m "feat: 说明这次改了什么"
```

提交前必须：

1. `git status --short` 确认没有误加 `.secrets/`、`*.key`、`device.json`、`local-connect.json` 等敏感文件；
2. `git diff --stat` 和关键文件 `git diff` 自查；
3. 提交信息用 `feat:` / `fix:` / `docs:` / `chore:` 前缀，一句话说清目的。

# 分支与同步

```bash
git switch -c feature/xxx        # 新建并切换
git switch main                  # 切回
git merge --no-ff feature/xxx    # 合并
git log --oneline --graph -10
```

远程同步：

```bash
git remote add origin https://<host>/<owner>/<repo>.git
git fetch origin
git pull --rebase origin main
git push -u origin main
```

- 手机上通常没有 ssh-agent；优先用 HTTPS。
- 需要令牌时让用户自己在终端输入或配置凭据，**不要要求用户在聊天里粘贴 token，也不要把 token 写进命令历史、日志或文件**。
- 推送失败先看错误分类：认证失败（401/403）不要重试；网络失败可重试一次；non-fast-forward 先 `git pull --rebase`，不要强推。
- 未经用户明确要求，不要 `git push --force`、不要改写已推送历史、不要删除远程分支。

# 冲突处理

1. `git status` 找到 `both modified` 的文件；
2. 读取冲突标记 `<<<<<<<` / `=======` / `>>>>>>>`，按用户意图合并；
3. `git add <file>`，全部解决后 `git commit`（rebase 中用 `git rebase --continue`）；
4. 想放弃时用 `git merge --abort` 或 `git rebase --abort`，不要手工删 `.git`。

# 手机上的注意事项

- 工作区可能在 `/storage/emulated/0/...`（FAT/FUSE），git 可用但不支持符号链接和完整权限；遇到 `operation not permitted` 时，建议把仓库放到 App 私有工作区。
- 大仓库首次 `clone` 可能很慢或占用大量空间；先确认剩余空间（`df -h .`）。
- 不要在工作区根目录之外执行破坏性命令；删除前先确认路径。
