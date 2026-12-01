# DSH 技能（Skill）API 能力探测（P0）

> 日期：2026-11-19  
> 运行时：DSH `0.2.2-rc.1`（`dsh-0.2.2-rc.1-android-54`）  
> 对照方案：`skills-plugin-plan.md`（用户提供的技能能力插件化方案）

## 1. 结论

**方案 A 成立，而且比预期更简单：不需要新增 `skill-filesystem` 实例，也不需要改 `cordis.patch.yml`。**

依据：

1. `@deepseek-ai/dsh-skill-filesystem` 默认 `includeDefaultRoots: true`，自带用户技能根 `<DSH_HOME>/skills`（来源标记 `user-dsh`，优先级 400）。
2. `<DSH_HOME>/skills` 已经被 `@deepseek-ai/dsh-base` 与 standard preset 里的 `skill-filesystem` 实例扫描，目录里出现合法技能后，模型在下一步就能通过 `skill` 工具看到。
3. `@deepseek-ai/dsh-tool-skill` 注册的工具名是 `skill`，入参 `{ name }`，按需返回全文；技能目录以 `source.kind = "skill-catalog"` 的用户消息注入，技能正文以 `source.kind = "skill-invocation"` 注入。两者都不是 `user`，会被网关 0.1.25 起的严格 `source.kind === 'user'` 过滤挡在手机对话之外。
4. 因此网关只需要做三件事：读写 `<DSH_HOME>/skills`、管理启停目录、把内置技能播种进去。加载、提示词注入、同名优先级继续走 DSH 官方实现。

**P1/P2 实施范围**：网关 `skills.*` RPC + App 技能管理页；不 fork `skill-filesystem` / `tool-skill`，不新增 runtime 包依赖。

## 2. 八个问题的答案

| # | 问题 | 结论 | 证据 |
|---|---|---|---|
| 1 | `skill-filesystem` 的插件 id 与配置 schema？ | id `skill-filesystem`；配置项：`providerName`、`includeDefaultRoots`（默认 true）、`dshHome`、`agentsHome`、`customSkillDirs[]`、`watch*`、`bundledSkillDir` | `runtime/dsh/node_modules/@deepseek-ai/dsh-skill-filesystem/lib/index.js:28-43` |
| 2 | 能否再挂第二个实例？ | 可以，但不是必需。每个实例注册一个 provider 名；默认实例已经覆盖 `<DSH_HOME>/skills` | 同上 `apply()` / `FileSystemSkillProvider.roots()`；`skill-filesystem/lib/index.js:45-60,160-198` |
| 3 | `tool-skill` 的输入 schema？ | 工具名 `skill`，参数 `{ name: string }`；返回 `{name, provider, resourceBase, content}`，正文全文返回并渲染为 text | `dsh-tool-skill/lib/index.js:787-895` |
| 4 | 技能目录注入的 `source.kind`？ | 目录 `skill-catalog`，正文 `skill-invocation`；均不在网关的 `user` 白名单内 | `dsh-tool-skill/lib/index.js:912-923,984-988,1010-1016`；网关 `session-bridge.ts` 的严格 user 过滤 |
| 5 | frontmatter 必填字段与校验？ | `name`、`description` 必填；`name` 必须匹配 `^[a-z0-9]+(?:-[a-z0-9]+)*$`；可选 `whenToUse`、`metadata`、`disable-model-invocation`、`user-invocable`；旧字段 `disableModelInvocation`/`modelInvocable`/`userInvocable` 会报错；YAML 解析失败或字段缺失时该技能被跳过并记 warn，不会让 Host 失败 | `dsh-skill/lib/index.js:17,29-31,454-481`；`dsh-skill-filesystem/lib/index.js:678-719,863-891` |
| 6 | 同名技能优先级？ | 项目 `.dsh/skills` 100 < 项目 `.agents/skills` 200 < runtime 250 < custom 300 < 用户 `<DSH_HOME>/skills` 400 < `~/.agents/skills` 500 < bundled 600；数值小者胜 | `dsh-skill/lib/index.js:21-23`；`dsh-skill-filesystem/lib/index.js:20-24` |
| 7 | 文件变更何时生效？ | 每次 `agent/pre-step` 调 `ctx.skills.snapshot()`；registry 有 revision 缓存，`skill-filesystem` 的 chokidar 监听或 `fs/observed`（write/edit）会 invalidate。正常下一步/下一轮生效，**不需要重启 Host**；监听失败时 `complete=false` 不缓存，下次仍会重扫 | `dsh-tool-skill/lib/index.js:896-964`；`dsh-skill/lib/index.js:236-300,376-386`；`dsh-skill-filesystem/lib/index.js:92-118,200-493` |
| 8 | Android 扫描 app 私有目录的限制？ | 根目录在 app 私有目录，无需存储权限；Node 24 的 inotify 可用；首次目录不存在时 watcher 会退化为监听最近祖先，目录创建后自动接管。无需 `usePolling` | `skill-filesystem/lib/index.js:342-380,516-577`；`DshRuntime.kt:332`（`DSH_HOME=<files>/dsh/runtime/home/.dsh`） |

补充：

- 目录名不必等于技能名；技能名以 frontmatter 的 `name` 为准。管理端为降低歧义，要求目录 slug 与 `name` 一致（保存改名的场景由网关执行目录迁移）。
- 内置技能目录是 `.../dsh-agent-preset/skills/` 下的 4 个（`agent-experience`、`cordis-composition-reference`、`cordis-plugin-development`、`editing-cordis-compositions`），以 `bundled` 来源、优先级 600 参与合并，不会和用户技能抢名。
- `dsh-skill-office` 未挂载，本轮不碰。
- `<DSH_HOME>/skills` 根会跳过名为 `.system` 的子目录，因此管理端不要把停用技能放在根内的隐藏目录；仍使用同级的 `skills-off`。

## 3. 对实现的约束

1. **技能名/目录 slug 使用 kebab-case**：`^[a-z0-9]+(?:-[a-z0-9]+)*$`，长度 ≤ 64。方案里的 `._-` 宽松规则与 DSH 实际的 `isSkillName` 不一致，以 DSH 为准。
2. **`description` 单行、≤ 500 字符**：目录渲染默认截断 500，管理端提前拒绝，避免用户以为写进去了但模型只看到半句。
3. **启停 = 目录在 `skills/` 与 `skills-off/` 之间原子 rename**，不改文件内容、不写标记。
4. **导入在 App 侧解压、网关重校验**：网关不引入 zip 依赖；`skills.install` 只接收 `{path, contentBase64}` 条目，并再次做路径、数量、体积、frontmatter 校验。
5. **生效提示**：保存/导入成功后提示「下一步或新会话生效」，不重启 Host；若模型端仍看不到，再走「重启本机 DSH」。
6. **网关帧上限**：导入上限 2 MB，base64 后约 2.7 MB，需把 `security.maxFrameBytes` 默认值从 1 MB 提到 4 MB（仍只对已认证连接生效）。

## 4. 探测方法

在桌面 runtime（`G:\dsh-runtime-build\runtime`）上完成，未占用真机：

```bash
# 1. 读配置 schema 与发现逻辑
sed -n '28,200p' runtime/dsh/node_modules/@deepseek-ai/dsh-skill-filesystem/lib/index.js
# 2. 读 skill 工具与目录注入
sed -n '760,1130p' runtime/dsh/node_modules/@deepseek-ai/dsh-tool-skill/lib/index.js
# 3. 读 name 语法与 registry 缓存
sed -n '17-40p;236-300p;376-386p' runtime/dsh/node_modules/@deepseek-ai/dsh-skill/lib/index.js
# 4. 确认挂载点
grep -n -A2 skill-filesystem runtime/dsh/node_modules/@deepseek-ai/dsh-base/cordis.patch.yml
grep -n -A2 skill-filesystem runtime/dsh/node_modules/@deepseek-ai/dsh-web-app/presets/standard.patch.yml
```

后续真机验收：

1. 在 App 里导入一个技能，确认列表出现；
2. 新建会话，用自然语言触发该技能，确认模型调用 `skill` 工具并读取自定义目录里的技能；
3. 停用后确认模型目录里消失，启用后恢复；
4. 确认手机对话里没有出现 `<available_skills>` 目录块。
