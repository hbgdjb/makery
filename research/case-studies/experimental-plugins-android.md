# DSH 官方实验性插件 · 安卓端生效情况与适配路线

> 调研日期：2026-11-20
> 基线：DSH Mobile `1.3.3` / build `2026112003`、网关 `0.1.35`、运行时 `dsh-0.2.2-rc.1-android-62`、DSH 内核 `0.2.2-rc.1`、Node 24.22.2、x64 AVD `zcode_test`（API 35）
> 性质：**只读调研**。未修改任何项目文件、profile 或设备配置；调研中产生的临时截图已删除。本文件是唯一新增内容。

---

## 0. 一句话结论

安卓本地 profile 默认挂载了 8 个官方实验性 bundle，它们都能在安卓 Host 上**加载并启用**。但“生效”分三层：

1. **纯服务端 / Agent 工具 / 权限行为**：6 个可用（会话搜索、智能体团队、自动授权审查、徽章技能、会话标题，以及 forge 的 worktree 部分）。
2. **带界面的功能**：官方客户端模块全部声明 `platform: "web"`，Flutter 原生界面不会渲染；只能在 App 内的 DSH 网页（`DshWebActivity`）里看到。
3. **明确的安卓短板**：forge 的 GitHub PR / 评审依赖 `gh`，安卓运行时没有 `gh`；这部分会报 `gh could not start`。

因此“专门适配”是值得做的，但不应整体照搬 Web UI，而应按 **能力探测 → 原生入口 → 深度面板** 三阶段推进，优先做会话搜索、自动审查权限项、思考过程翻译和团队/工作树面板。

---

## 1. 调查范围与方法

- **只读对象**：
  - `plugin/` 与 `app/` 源码（不修改）
  - 运行时 `G:\dsh-runtime-build\runtime\dsh\node_modules\@deepseek-ai\`（官方包源码与 manifest）
  - 安卓 profile：`files/dsh/runtime/home/.dsh/profiles/local/package.json`
  - 模拟器上的 App 插件中心 UI（只浏览，不点开关）
- **运行时验证**（不写项目文件）：
  - 设备端 `node:sqlite` FTS5 测试
  - 设备端 `gh` / `git` / `curl` / `jq` 可用性
  - 官方 bundle 的 `cordis.patch.yml`、`package.json`、服务名与实现方式
- **未做**：未逐个点击翻译/Forge/团队面板；未在 vivo 真机复验；未开启/关闭任何实验 bundle。

---

## 2. 安卓端当前加载状态

安卓 profile 的 `dsh.profile.bundles`（设备上与构建目录一致）：

```json
[
  "@deepseek-ai/dsh-base",
  "@deepseek-ai/dsh-web-app",
  "@deepseek-ai/dsh-experimental-session-search",
  "@deepseek-ai/dsh-experimental-agent-team-profile",
  "@deepseek-ai/dsh-experimental-auto-review",
  "@deepseek-ai/dsh-experimental-cot-translation-bundle",
  "@deepseek-ai/dsh-experimental-badge-skill-bundle",
  "@deepseek-ai/dsh-experimental-forge-bundle",
  "@deepseek-ai/dsh-experimental-plugin-market-bundle",
  "@deepseek-ai/dsh-experimental-session-titles-bundle",
  "@local/dsh-mobile-gateway"
]
```

插件中心实测：

- 「已安装」页显示 **25 个 bundle · 219 个插件条目**。
- 这些实验项都出现在「内核组件」分组，并且开关为 **ON**：
  - DSH 徽章技能
  - 会话搜索
  - 变更请求与工作树
  - 思考过程机器翻译
  - 智能体团队
  - 自动授权审查

> 注意：桌面版这些可选 bundle 默认是关闭的；安卓 profile 在打包时就把它们挂上了。也就是说，**实验行为默认已经对所有会话生效**（例如 agent-team 会禁用原生 subagent 工具、auto-review 会注册 “auto” 权限预设）。

所有相关包均为纯 JS，`package.json` 没有 `os`/`cpu` 限制，运行时内依赖齐全（331 个 `@deepseek-ai` 包）。

---

## 3. 逐插件剖析

### 3.1 会话搜索 `dsh-experimental-session-search`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-session-query-sqlite`、`dsh-tool-session-query` |
| 服务端 | `ctx.sessionQuery`，后端 `node:sqlite`，配置 `path: ":memory:"`、`openAt: "first-search"` |
| 客户端 UI | 无（该 bundle 没有 client UI 包） |
| 安卓实测 | 设备自带 libnode 上 `node:sqlite` + FTS5 建表/插入/查询成功（`NODE_SQLITE_FTS5_OK 1`） |
| 结论 | Host 侧可用；**原生 App 没有搜索页**，能力只以 Agent 工具形式存在 |
| 关键风险 | patch 里 `isolate: { sessionQuery: true }`，`sessionQuery` 在隔离组内。网关（root 上下文）能否直接 `ctx.get('sessionQuery')` 需要运行期探测；若取不到，原生搜索不能直接复用该服务 |

服务接口（供适配参考）：

```js
ctx.sessionQuery.searchSessions(
  { query, sessionFilters, eventFilters, cursor },
  { signal }
)
ctx.sessionQuery.searchEvents(request, { signal })
```

返回分页命中（含 session header、rank/摘要、cursor）。工具侧还会追加 `cwd` 过滤与工作区授权，原生入口需要决定是“全机搜索”还是“当前工作区搜索”。

### 3.2 智能体团队 `dsh-experimental-agent-team-profile`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-experimental-agent-team`、`dsh-experimental-tool-agent-team`、`dsh-experimental-client-ui-agent-team` |
| 服务端 | `ctx.agentTeams`；方法含 `listMembers(agent)`、`tasks.list(membership)`、`tasks.get/update/create`、`sendMessage`、`spawn` |
| 调用链 | 通过 `agentPresets.serviceFor(agent, …)` 或根服务访问；团队工具替换原生 `tool-subagent*` |
| 客户端 UI | `platform: "web"`，团队面板只在 Web UI |
| 安卓实测 | 纯 JS、无子进程/原生依赖；插件中心已启用 |
| 结论 | Agent 工具在原生 App 里可用（工具行会出现）；团队看板不可见 |
| 适配价值 | 高：成员/任务/消息是用户能直接感知的能力 |

### 3.3 自动授权审查 `dsh-experimental-auto-review`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-experimental-auto-review`（无 client UI） |
| 机制 | 向 `permissionPresets` 注册固定预设 **`auto`**（`AUTO_PRESET`）；每次工具调用由 reviewer 模型审查，拒绝时把理由返回 |
| 安卓实测 | 纯 JS；插件中心已启用 |
| 结论 | **已经生效**，但原生权限面板目前只有「变更前确认 / 自主模式 / 完全访问」+ 计划开关，用户看不到/选不到 `auto` |
| 适配价值 | 高、成本低：权限面板增加 `auto` 项 + 显示 reviewer 拒绝理由 |

### 3.4 思考过程机器翻译 `dsh-experimental-cot-translation-bundle`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-experimental-translator`（`ctx.translator.translate`）、`dsh-experimental-client-ui-cot-translation` |
| 服务端 | `fetch` 调 Bing Edge / Google 翻译端点；无原生依赖 |
| 客户端 UI | `platform: "web"`；原生聊天页没有翻译入口 |
| 安卓实测 | 未实际请求外部端点；网络与 CA 能力已有（运行时带 `cacert.pem`，git HTTPS 已验证） |
| 结论 | 服务端可用；原生 UI 无感知；翻译文本会发送到第三方端点，需要隐私提示与开关 |
| 适配价值 | 中：原生推理行加「翻译」动作即可 |

### 3.5 徽章技能 `dsh-experimental-badge-skill-bundle`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-skill-badge`（无依赖、纯 JS） |
| 作用 | 让 Agent 在文档、PR 等产出中加入「powered by dsh」徽章 |
| 客户端 UI | 无 |
| 结论 | 已生效，无需原生 UI |
| 适配 | 只需在技能目录/文档里说明，或提供“默认开启/关闭”开关（可选） |

### 3.6 变更请求与工作树 `dsh-experimental-forge-bundle`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-experimental-worktree`（服务 `worktrees`）、`dsh-experimental-tool-worktree`、`dsh-experimental-forge`（`forge`）、`dsh-experimental-forge-github`、`dsh-experimental-forge-session`（`forgeSession`）、`dsh-experimental-client-ui-forge` |
| worktree | 通过 `ctx.subprocess` 调 `git`（默认命令名 `git`）；安卓运行时已带 Termux git，DSH 环境内可用 |
| GitHub | `execa` 调 `gh`；**设备 PATH 中 `gh: missing`**（`curl/jq` 也缺失） |
| 客户端 UI | `platform: "web"` |
| 结论 | worktree 部分大概率可用；PR/检查/评审会因缺 `gh` 失败 |
| 适配价值 | 中高；需要先决定 GitHub 接入方式（打包 gh 或走 REST token） |

### 3.7 插件市场 `dsh-experimental-plugin-market-bundle`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-plugin-market`（Host 服务）、`dsh-client-ui-plugin-market`（Web Discover） |
| 原生现状 | App 的「发现」是网关 `plugins.*` RPC 自己实现的索引/目录，不依赖这个 bundle 的 UI |
| 结论 | 服务端可用；官方市场 UI 只在 Web；原生已有替代实现 |
| 适配 | 低优先；可考虑统一索引来源，避免两套 Discover 语义 |

### 3.8 会话标题 `dsh-experimental-session-titles-bundle`

| 项 | 内容 |
|---|---|
| 组件 | `dsh-session-title-all-prompts-llm`（替换默认 `session-title-llm`） |
| 作用 | 用 LLM 从全部 prompt 生成标题（中文 10 字/英文 5 词） |
| 安卓实测 | 真机会话列表里的自动标题（如 “Bash sleep commands steering test”）即为证据 |
| 结论 | 已生效；需要模型可用 |
| 适配 | 可选“重新生成标题”“标题来源”提示，非必须 |

### 3.9 未挂载但相关的官方实验项

以下包在运行时中存在，但安卓 profile 默认未挂载：

- `dsh-experimental-voice-input-bundle`：官方客户端 UI 为 Web；安卓原生端已有系统语音输入（RecognizerIntent），官方包没有原生麦克风/STT。
- `dsh-experimental-inspector-profile` / `dsh-experimental-liveshare` / `dsh-experimental-ralph-bundle` / `dsh-experimental-terminal-bundle` / `dsh-experimental-tool-worktree`（独立）/ `dsh-personalized-recommendations`。
- 其中 `terminal-bundle` 与独立 `tool-worktree` 在官方清单里是“隐藏 bundle”（无插件页），安卓端已有自己的终端与工作区能力，暂不建议重复引入。

---

## 4. 横向结论

### 4.1 客户端模块一律是 Web

所有 `dsh-experimental-client-ui-*` 与 `dsh-client-ui-plugin-market` 的 manifest：

```json
{ "client": { "platform": "web" } }
```

Flutter 端没有 DSH 客户端模块运行时，因此这些 UI **永远不会**出现在原生页面里。可用范围只有：

- 原生 App 自己实现的对应界面（插件中心、技能、代码图谱、会话菜单等）
- App 内的 DSH Web UI（`DshWebActivity`，设置里的 DSH 网页入口）

### 4.2 安卓运行时能力矩阵（本次实测）

| 能力 | 状态 | 说明 |
|---|---|---|
| `node:sqlite` + FTS5 | ✅ | 设备 libnode 上建表/查询成功；会话搜索后端可用 |
| `git` | ✅ | 在 DSH 环境（`LD_LIBRARY_PATH`/PATH）内可用；裸 shell 直接调会缺 `libpcre2-8.so` |
| `gh` | ❌ | PATH 中不存在；forge 的 GitHub 功能不可用 |
| `curl` / `jq` | ❌ | 不影响现有 bundle，但影响外部脚本类扩展 |
| `fetch` + CA | ✅ | 运行时带 `cacert.pem`，HTTPS 已验证 |
| node-pty | ✅ | 网关终端已使用 |

### 4.3 服务隔离与访问方式

- `session-search` 的 patch 使用 `isolate: { sessionQuery: true }`，服务在隔离组内；网关直接从 root 取 `sessionQuery` 可能拿不到。
- `agent-team`、`translator`、`worktrees`、`forge`、`forgeSession` 均为根服务，理论上可直接 `ctx.get(...)`。
- Agent 预设相关服务（如 `planMode`、团队相关）优先走 `agentPresets.serviceFor(agent, name)`，与现有计划模式实现一致。
- 官方 bundle 属于受保护包，适配时**不要改它们的文件**；优先使用服务、事件和 profile overlay。

### 4.4 默认开启带来的隐性行为

- `agent-team-profile` 会 **禁用** 原生 `tool-subagent`/`tool-subagent-fork`，改用团队工具；这会改变所有会话的子智能体行为。
- `auto-review` 注册了 `auto` 预设，但原生权限面板不展示它，用户无法主动选择。
- `session-titles` 会用额外的 LLM 调用生成标题，移动网络下需要注意 token 消耗。

---

## 5. 适配路线（建议分阶段）

### Phase 0：能力探测与协议（1–2 天）

目标：让 App 知道“这台设备上哪些实验能力真的可用”，避免 UI 出现但点了报错。

1. 网关 `sys.hello.capabilities` 增加实验能力标志：
   ```json
   {
     "experimental": {
       "sessionSearch": true,
       "agentTeams": true,
       "autoReview": true,
       "cotTranslation": true,
       "forge": { "worktree": true, "github": false },
       "pluginMarket": true,
       "sessionTitles": true
     }
   }
   ```
   探测方式：检查 profile bundle 是否挂载 + 服务是否可取（`ctx.get` / `agentPresets.serviceFor`）+ 外部命令可用性（`gh`）。
2. 新增只读 RPC `experimental.state`（或 `plugins.experimentalState`）：
   - 已启用 bundle、服务可用性、缺失的外部依赖、建议的降级方案。
3. 协议层统一错误码：`FEATURE_UNAVAILABLE`、`UPSTREAM_UNAVAILABLE`，避免把“缺 gh”报成通用失败。

### Phase 1：低风险高收益（原生）

1. **自动授权审查进入权限面板**
   - 网关 `session.permissionState` 已返回 `permissionPresets.catalog()`；把 `auto` 映射为「自动审查」显示项。
   - 原生权限面板在 3 个权限项下增加 `auto`（与计划模式开关并列、不混为第四级）。
   - 工具被 reviewer 拒绝时，错误条显示 reviewer 理由（现有 `session.error` 已有 message）。

2. **会话搜索原生页**
   - 入口：抽屉「搜索」或首页「全部会话」页顶部搜索框（保持首页无列表的极简约束）。
   - 网关新增 `session.search`：`{ query, cwd?, limit?, cursor? }` → 命中列表（sessionId、标题、摘要、时间、匹配片段）。
   - 前置验证：root 能否取到 `sessionQuery`；若隔离：
     - 方案 A：在 profile overlay 里给网关注入一个同组 bridge（需确认 Cordis 能否跨 bundle 组插入）；
     - 方案 B：网关侧直接扫描会话日志建索引（重复 DSH 能力，不推荐）；
     - 方案 C：先用 Agent 工具间接实现（体验差，仅兜底）。
   - 结果点击进入会话并定位到命中 seq（需要 `session.context` 或扩展现有 `session.page`）。

3. **会话标题**
   - 会话菜单增加「重新生成标题」（可选）；无服务时置灰。

### Phase 2：原生体验补齐（中等）

4. **思考过程翻译**
   - 在原生「已完成思考」行增加「译」动作；展开后显示译文，原文可切换。
   - 网关新增 `translate.text`：`{ text, targetLanguage, provider? }`，内部走 `ctx.translator`。
   - 设置项：目标语言、提供方（Bing/Google）、是否自动翻译；首次使用提示“文本会发送到第三方翻译服务”。
   - 缓存按消息 key + 语言；失败保留原文。

5. **智能体团队面板**
   - 会话菜单 →「团队」：成员列表（名字/状态/当前任务）、共享任务板、最近消息。
   - 网关新增 `team.state` / `team.message`（只读优先），走 `ctx.agentTeams.listMembers` + `tasks.list` + `sendMessage`（发送需二次确认）。
   - 实时更新：订阅 `agentTeams` 的事件（需运行期确认事件名），或轮询 2–3 秒。
   - 点击成员跳到其会话；与现有 `subagentCatalog` 展示融合。

6. **工作树 / 变更请求**
   - 会话菜单 →「工作树」：列表（分支、目录、状态）、创建/删除、进入工作区。
   - worktree 走 `ctx.worktrees` + 自带 git；操作前确认，避免误删。
   - GitHub：两条路线
     - **A. 打包 `gh`**：arm64/x86_64 静态二进制，运行时体积 +~30MB；需要处理认证（`gh auth` 在手机上体验差）。
     - **B. REST + Token**：网关用 `fetch` 调 GitHub API，设置页存 token（Keystore/安全存储），只实现 status/checks/review 读取与评论；不依赖 `gh`。
     - 建议优先 B（体积小、可控、移动端体验更好），A 作为高级选项。

### Phase 3：深度对齐（长期）

7. 团队任务板完整交互、消息流、成员生命周期。
8. Forge PR 评审动作（提交 review、查看 diff）、与工作树联动。
9. 官方插件市场索引与原生 Discover 合并，减少两套语义。
10. 徽章技能的可配置项（徽章样式/默认开关）。

### UI 约束（沿用现有产品方向）

- 严格黑白灰、无蓝色；首页保持“无列表”，搜索/团队/工作树从抽屉或会话菜单进入。
- 原生页优先用现有组件（`SheetAction`、分组卡片、紧凑工具行），不照搬 Web 面板。
- 深层/实验性面板可保留在 DSH WebView，原生只做高频动作。

---

## 6. 工程改造清单

### 网关 `plugin/`

- 新增 RPC：`session.search`、`translate.text`、`team.state`、`team.message`、`worktree.list/create/remove`、`forge.prStatus`、`experimental.state`。
- `sys.hello` 能力标志；错误码与降级信息。
- 服务访问：`ctx.get('agentTeams'|'translator'|'worktrees'|'forge')`；`agentPresets.serviceFor` 处理预设隔离；`sessionQuery` 需先验证可见性。
- 所有写操作（团队消息、worktree 创建/删除、PR 评论）要求 operator/owner + 明确确认；审计日志沿用 `AuditLog`。
- 单测：能力探测、缺依赖降级、错误映射、分页。

### Flutter `app/`

- 搜索页、团队页、工作树页、翻译动作、权限面板 `auto` 项。
- 入口：抽屉「搜索」、会话菜单「团队 / 工作树」、设置「实验功能」子页（只读状态 + 开关）。
- 复用现有仓库模式（`PluginRepository`、`MobilePluginApi`）与状态管理；保持黑白色板。
- `flutter analyze` 0、单测覆盖搜索分页、降级 UI、翻译缓存。

### Android 运行时

- 若选 GitHub REST：无需改运行时；只加网络权限（已有）。
- 若选打包 `gh`：放入 `jniLibs`/`assets` 的 ABI 目录，`linkAll()` 建 shim，`buildEnvironment()` 加 PATH；包体增大，需更新 runtime 标记并重新打包 zip。
- 不需要新运行时权限；注意 vivo 后台冻结对长任务（PR 查询）的影响。

### 版本与发布

- 建议作为 `1.4.0`（新功能）而非补丁；网关 minor bump，运行时标记按 zip 变化递增。
- 先 x64 模拟器验收，再 ARM64 真机；搜索/团队/翻译各做一条真实用例。
- 更新 `CHANGELOG.md`、`PROJECT-STATE.md`、`docs/` 协议说明。

---

## 7. 风险与待决问题

1. **`sessionQuery` 隔离**：决定原生搜索是“直接复用”还是“另建索引”的关键，需要一次运行期探测。
2. **官方实验 API 不稳定**：DSH 升级可能改服务名/方法；适配层必须有能力探测与降级，不能硬依赖。
3. **`gh` 路线**：打包体积 + 认证体验 vs REST 实现成本；建议先用 REST，保留 gh 作为高级选项。
4. **翻译第三方端点**：Bing/Google 可能限流/不可达；需要超时、缓存、失败回退，以及隐私提示。
5. **搜索索引成本**：`:memory:` 首次搜索会全量建索引；会话很多时首查可能慢，需要进度/超时与后端可配置。
6. **默认开启的实验行为**：agent-team 替换 subagent 工具、auto-review 增加 LLM 调用；适配时应在设置页明确展示“实验功能已开启”，允许一键关闭。
7. **原生 vs WebView 边界**：建议高频动作原生化，低频/复杂面板留在 WebView，避免 Flutter 重写整个 Web UI。
8. **vivo 真机**：后台冻结、网络切换会影响团队/PR/翻译的长请求，需要前台任务与超时策略。

---

## 8. 附录：证据与命令（只读）

### 8.1 profile 挂载

- 设备：`/data/user/0/com.dshmobile.dsh_mobile/files/dsh/runtime/home/.dsh/profiles/local/package.json`
- 构建目录：`G:\dsh-runtime-build\runtime\home\.dsh\profiles\local\package.json`

### 8.2 官方实验包清单

`G:\dsh-runtime-build\runtime\dsh\node_modules\@deepseek-ai\` 下 31 个 `*experimental*` 包；官方 `dsh-official-bundles` 的 `OPTIONAL_BUNDLES` / `EXPERIMENTAL_BUNDLES` 定义了可选与实验标记。

### 8.3 客户端平台

```bash
# 所有 client-ui-* 包的 dsh.client.platform
{ "client": { "platform": "web" } }
```

涉及：`client-ui-cot-translation`、`client-ui-forge`、`client-ui-agent-team`、`client-ui-plugin-market`、`client-ui-voice-input`、`client-ui-stats`。

### 8.4 设备能力测试

```bash
# node:sqlite + FTS5（设备 libnode）
NODE_SQLITE_FTS5_OK 1

# DSH PATH 内
git: /data/user/0/com.dshmobile.dsh_mobile/files/dsh/bin/git
node: .../bin/node
python: .../bin/python
gh: missing
curl: missing
jq: missing
```

### 8.5 关键服务与方法

| 服务 | 访问 | 关键方法 |
|---|---|---|
| `sessionQuery` | 隔离组（需探测 root 可见性） | `searchSessions`、`searchEvents`、`observeSession` |
| `agentTeams` | 根服务 / preset 隔离 | `listMembers`、`tasks.list/get/update/create`、`sendMessage`、`spawn` |
| `translator` | 根服务 | `translate(spec, signal)` |
| `worktrees` | 根服务 | `create`、`createCheckout`、`list/remove`（以源码为准） |
| `forge` / `forgeSession` | 根服务 | PR/会话关联（以源码为准） |
| `permissionPresets` | 根服务 | `catalog()` 含 `auto`（auto-review 挂载时） |

### 8.6 关键代码位置

- `dsh-experimental-session-search/cordis.patch.yml`（`isolate: sessionQuery`）
- `dsh-experimental-agent-team-profile/cordis.patch.yml`（禁用 subagent 工具）
- `dsh-experimental-forge-bundle/cordis.patch.yml`（worktree/forge 组合）
- `dsh-experimental-forge-github/lib/index.js`（`execa(config.ghCommand)`）
- `dsh-experimental-translator/lib/index.js`（Bing/Google fetch）
- `dsh-permission-presets/lib/index.js`（`AUTO_PRESET = "auto"`）
- `dsh-session-query-sqlite/lib/index.js`（`node:sqlite`、`searchSessions`）

---

## 9. 建议的下一步（按投入产出排序）

1. 一次运行期探测：网关 root 是否能访问 `sessionQuery`，以及 `agentTeams`/`translator`/`worktrees` 的可用性。
2. Phase 1 三件事：权限面板加 `auto`、会话搜索原生页、实验能力状态页。
3. 翻译原生动作（Phase 2 里成本最低、感知最强）。
4. 团队面板与工作树面板；GitHub 先走 REST token。
5. 最后再考虑 `gh` 打包与完整深层面板。

> 本文件仅为调研与路线记录，未改动任何代码、配置或设备状态。
