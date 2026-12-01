# DSH Mobile 技能（Skills）

> 运行时：DSH `0.2.2-rc.1`  
> 网关：`@local/dsh-mobile-gateway 0.1.29`  
> 相关：`docs/SKILL_API_PROBE.md`（P0 能力探测）、`docs/PLUGIN_API_PROBE.md`

## 1. 它是什么

技能是一段给模型的“任务说明书”。平时只以一行摘要出现在模型的技能目录里，
当用户点名或任务明显匹配时，模型才调用 `skill` 工具加载全文。技能不会常驻上下文，
也不会自动执行里面的脚本；脚本是否运行由模型在会话里决定，仍受权限/审批策略约束。

DSH 自带技能机制，本项目只做三件事：

1. 在 App 里管理 `$DSH_HOME/skills` 目录；
2. 提供导入/导出/编辑/启停/删除；
3. 随包播种 3 个面向手机场景的内置技能。

**不 fork `skill-filesystem` / `tool-skill`，不修改 `cordis.patch.yml`。**

## 2. 目录

```text
$DSH_HOME/skills/<slug>/SKILL.md      启用的技能（DSH 扫描根）
$DSH_HOME/skills-off/<slug>/          停用的技能（不在扫描根内）
$DSH_HOME/skills-tmp/                 安装暂存目录
$DSH_HOME/skills-seeded.json          内置技能播种记录
```

Android 上 `$DSH_HOME` = `files/dsh/runtime/home/.dsh`，全部在 App 私有目录，
不需要存储权限。启停只是把目录在 `skills/` 与 `skills-off/` 之间移动，文件内容不变。

## 3. 技能格式

```markdown
---
name: weekly-report
description: 把一周的提交和笔记整理成周报，适用于周五汇报。
version: 1
---

# 何时使用
...

# 步骤
1. ...
```

规则（与 DSH 的 `isSkillName` 一致）：

- `name`、`description` 必填；
- `name` 只能用小写字母、数字和连字符：`^[a-z0-9]+(?:-[a-z0-9]+)*$`，≤ 64 字符；
- `description` 单行、≤ 500 字符（模型目录默认按 500 截断）；
- 可选 `whenToUse`、`version`、`metadata`、`disable-model-invocation`、`user-invocable`；
- 旧字段 `disableModelInvocation` / `modelInvocable` / `userInvocable` 会被拒绝；
- `SKILL.md` 必须在技能根目录。

管理端要求目录名与 `name` 一致。通过 App 把 `name` 改掉时，网关会自动迁移目录。

## 4. 在 App 里使用

设置 → 技能：

- **列表**：分「内置 / 我的」，显示描述、文件数、大小、更新时间与开关；
- **详情**：Markdown 预览、`SKILL.md` 编辑、文件树、文本文件预览；
- **导入**：选择 `.zip` → 本地解压预览 → 服务端校验 → 安装；同名时二次确认覆盖；
- **新建**：填技能标识和描述，生成模板后直接进入编辑；
- **导出**：把技能打包成 `<name>.zip`，通过系统文件选择器保存；
- **启停**：开关即时生效，文件保留在 `skills-off/`；
- **删除**：二次确认后删除目录；内置技能删除后不会在下次启动时复活。

保存或导入后，模型会在**下一步或新会话**看到变化，不需要重启 Host。
如果模型仍然看不到，再用「设置 → 重启本机 DSH」。

## 5. 导入限制

网关在服务端重新校验，不信任客户端：

| 项目 | 上限 |
|---|---|
| 文件数 | 100 |
| 总大小 | 2 MB |
| 单文件 | 512 KB |
| `SKILL.md` | 200 KB |
| 目录深度 | 6 层 |

其他约束：

- 路径必须是相对路径，禁止 `..`、反斜杠、绝对路径、盘符和符号链接；
- `__MACOSX`、`.git`、`.DS_Store` 等系统文件会被跳过；
- 压缩包外层包一层目录时会自动去掉；
- base64 必须规范；frontmatter 必须是合法子集 YAML；
- 写入使用临时目录 + rename，失败回滚，不会留下半个技能；
- 所有写入限制在 `$DSH_HOME/skills` 与 `$DSH_HOME/skills-off` 下。

## 6. 内置技能

网关启动时会把以下技能播种到 `$DSH_HOME/skills`（已存在则跳过，用户改过不覆盖）：

| 技能 | 用途 | 依赖 |
|---|---|---|
| `docx-report` | Markdown → Word `.docx`，可选 `dsoffice` 转 PDF；带纯 Python 标准库生成脚本 | Python 3（zipfile） |
| `git-workflow` | 手机工作区的 git 初始化、提交、分支、远程与冲突处理 | 运行时自带 git |
| `android-log-triage` | 读 `host.log`、检查 3080/9450、定位启动与插件问题 | Node / bash |

内置技能带 `.dsh-builtin.json` 标记；通过 App 编辑后会变成普通用户技能，
删除时在 `skills-seeded.json` 记 tombstone。

## 7. 网关 RPC

| 方法 | 权限 | 说明 |
|---|---|---|
| `skills.list` | viewer | 返回 `{skills, root, disabledRoot, restartRequired}` |
| `skills.read` | viewer | `{slug}` → 技能详情 + 文件文本预览 |
| `skills.validate` | viewer | 导入前校验，返回 `{ok, errors, preview}` |
| `skills.export` | operator | 返回 `{entries: [{path, contentBase64}]}` |
| `skills.save` | operator | `{slug?, skillMd, files?}`，改名会迁移目录 |
| `skills.delete` | operator | `{slug}` |
| `skills.setEnabled` | operator | `{slug, enabled}` |
| `skills.install` | operator | `{entries, overwrite?}` |

所有方法要求已认证设备；返回内容不含绝对路径。网关帧上限默认 4 MB，
足以容纳 2 MB 技能包的 base64 信封。

## 8. 生效与排障

- **模型看不到新技能**：确认开关是启用；新开一个会话；检查 `SKILL.md` 是否有合法 frontmatter。
- **列表显示「格式错误」**：详情页会给出具体原因；修正或删除。
- **导入报路径错误**：压缩包里含绝对路径、`..` 或反斜杠；重新打包为 POSIX 相对路径。
- **脚本报 Permission denied**：Android 上不要依赖 shebang，统一用 `bash x.sh` / `python x.py` / `node x.js`。
- **模型没有调用技能**：在请求里点名技能名，或把 `description` 写得更具体。

## 9. 安全

技能本质上是提示词，能指示模型执行命令。只导入可信来源；导入页会明确提示。
执行仍受会话权限模式与审批策略约束。技能里的脚本不会在导入时运行。

第三方技能可能包含提示注入内容；发现异常时先停用（开关），再检查 `SKILL.md` 与脚本。
