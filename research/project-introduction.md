# MAKERY 项目介绍

> 整理日期：2026-12-01
> 当前版本：App `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `dsh-0.2.2-rc.1-android-96` / DSH `0.2.2-rc.1`
> 前身：DSHM / DSH Mobile（2026-12-01 更名；包名与数据目录不变）
> 主要依据：本工作区 29 个会话、仓库 `CHANGELOG.md` / `PROJECT-STATE.md` / `VERSION-HISTORY.md`、五份专题研究、2026-11-30 安全审计与后台冻结调研（索引见 [MAKERY-专题索引](topic-index.md)）。
> 说明：本文是「介绍素材 + 事实底稿」，不是发布文案；所有版本、哈希、验证状态以仓库文档为准。

---

## 0. 三句话版本

**MAKERY 是把真实 DSH Host 装进 Android 单 APK 的手机 Agent 创作间。**

它不是远程控制壳，不是 Termux/proot，也不是 WebView 套壳：手机里跑的是 DSH `0.2.2-rc.1` 原内核、Node 24、bash/git/rg/Python/pnpm、PTY、sharp/LibreOffice WASM，以及完整的 Cordis 插件体系；Flutter 只负责原生 UI，通过本机 `127.0.0.1` 的 `dsm/1` WebSocket 与 Host 通信。

一句话卖点：

> **装技能、写插件、换模型——把 Agent 做成你的样子。**

产品副标：

> **MAKERY · 你的手机 Agent 创作间**

---

## 1. 定位

### 1.1 它是什么

| 维度 | 内容 |
|---|---|
| 形态 | Android 单 APK（`com.dshmobile.dsh_mobile`），Flutter 原生 UI + Kotlin 宿主 + 内置 Node/DSH 运行时 |
| 内核 | DSH `0.2.2-rc.1`，Cordis 插件树，Node 24.22.2；在此基础上做了移动端运行时、工具层与安全改造 |
| 运行位置 | 手机本机 `127.0.0.1:9450`（网关）、`127.0.0.1:3080`（DSH Web）；默认不依赖电脑 |
| 工具链 | bash、git、ripgrep、Python、pnpm、node-pty、sharp WASM、LibreOffice WASM |
| 扩展 | DSH 原生插件、技能（`SKILL.md`）、MCP（代码图谱）、Agent 预设、模型供应商 |
| 当前产物 | 标准版 arm64/x64 APK 约 397 MB；源码包；特别版 arm64 约 294 MB（1.5.1，内置 Key，不公开） |
| 本地模型 | **2026-11-28 暂时移除**：App 不再依赖 `dsh_model_runtime`，不启动 `LocalModelServer`、不注册 `dsh-local`、不暴露 18321 端点或本地纯聊天 preset；包保留，待体验完善后重新接入 |

### 1.2 它不是什么

- **不是 DeepSeek 官方移动端**。MAKERY 是个人/小范围项目，使用 DSH 内核并做了移动端改造；对外应写「基于 DSH 内核深度改造」，不要写「官方版」。
- **不是远程控制壳**。早期 1.0.0 确实从「手机远程控制电脑上的 DSH」起步，但 1.0.0 之后主线已转向手机本机真实 Host；远程模式当前关闭。
- **不是 Termux/proot 方案**。没有 proot、没有用户态 Linux 发行版；是 Bionic-only 的真实 DSH 运行时，靠平台 shim 解决 Android 差异。
- **不是 WebView 套壳**。聊天、会话、插件中心、技能、模型、用量、学习模式都是 Flutter 原生页面；只有插件作者提供的 Web UI 才进 `DshWebActivity`。
- **不是「另一个 DSH 客户端」**。它自己就是 Host：会话日志、Agent、工具执行、插件都在手机里。

### 1.3 差异化

| 对比对象 | 常见做法 | MAKERY 的做法 |
|---|---|---|
| 远程 DSH 客户端 | 手机当瘦客户端，电脑跑 Host | 手机内置真实 Host，断网/无电脑也能跑 |
| Termux + DSH | 用户自己装 Node、配环境、跑 CLI | 单 APK 自带运行时与工具链，首次启动自动解压、配对、拉起 |
| WebView 套壳 | 把 DSH Web UI 包一层 | Flutter 原生 UI + 本机 `dsm/1` 协议；WebView 只用于插件自带页面 |
| 其他 DSH 手机版 | 外部已有 dsh-Go、DSHBox、dsh-phone 等多种路线（远程/壳/轻量客户端各异） | 完整工具链 + 插件 + 技能 + CodeGraph + 原生会话管理 + 移动端安全改造 |

### 1.4 适合谁

- 想让初/中度 AI 用户也能「装技能、写插件、换模型」的人；
- 需要 DSH 插件/技能/工作区/终端能力，但不想随身带电脑的人；
- 接受侧载约 397 MB APK、愿意配置模型 Key 的人；
- 需要把工作区放在 SD 卡/U 盘、或需要本机插件/技能/代码图谱的人。

---

## 2. 功能地图（截至 1.8.0）

### 2.1 本机运行时与保活

- 首次启动解压运行时、准备插件依赖、启动 Host、自动配对；运行时目录 `files/dsh/runtime`。
- 前台服务 + partial wake lock + 电池优化白名单入口；提供 vivo/iQOO 后台耗电、自启动、开发者选项快捷入口。
- 宿主所有权：`local-connect.json` v2（`pid/bootId/hostToken/startedAt/ready`）+ `host.lock` 单写者锁；App 可接管孤儿宿主，也可清理残留。
- 退出码 75 自愈：启动前扫描 `/proc` 中属于本运行时的 `dsh/lib/bin.js` Host，清理非 Host 的 stale lock；旧 Host 就绪则接管，否则重试一次（1.7.0 build 2026112803）。
- 假连接判定：WebSocket 45 秒无任何入站帧主动重连；回前台先 `sys.ping` 探活；本机模式 15 秒全局监管，首页/设置页也能自动拉起 Host。
- 冻结/卡死：Kotlin `restartIfUnresponsive()` 用 loopback TLS 握手判断 Node 事件循环是否活着；冻结走 `SIGKILL`，卡死走正常 stop/start。
- 会话恢复：任何进入 `connected` 的转换都强制 `session.follow(force:true)`；每次 prompt ack 后再补一次，避免冷会话「假活句柄」；`SESSION_BUSY` / `SESSION_CORRUPT` / 连续订阅失败提供「重启本机」。
- 尝试缓存：流式期间每 500 ms 落盘当前 attempt 的 reasoning/正文（per-session `chat_attempt_cache_v2`）；新 attempt 或错误结束时把旧 attempt 显示为「上次尝试未完成」卡片，可查看/关闭，24 小时失效。
- 后台/进程生命周期：`DshRuntimeService.onDestroy` 的 stop 移到后台线程；本机模式只保留一个前台服务，避免双通知/双 WakeLock；审批队列化，并发审批显示「还有 N 个」。

### 2.2 会话与聊天

- 会话列表按 Host workspace 分组；支持置顶、归档/取消归档、「已归档」过滤、重命名、分叉、复制 Session ID。
- DSH `0.2.2-rc.1` 没有删除会话 API，产品上用**归档**替代；删除工作区只移除记录，不删目录和会话。
- 聊天支持流式文本、思考单行折叠、工具调用紧凑行、过程面板自动收起、底部跟随、断线重订阅。
- 数学公式：1.7.0 起接入 `smart_latex 2.1.0`（内置修复版 KaTeX 引擎 + 字体），支持行内 `$...$` / `\(...\)` 与块级 `$$...$$` / `\[...\]`；货币/转义不误判，代码围栏保持源码，非法 TeX 回退文本；聊天/技能/插件/插件市场四处 Markdown 统一接入。
- 长消息：超过 6,000 字符的助手消息按安全边界切分（围栏代码块、列表、引用、表格、缩进块、HTML 前不切），`ListView` 只布局可见段；复制仍复制全文。
- 完成通知：离开仍在运行的会话时不再立即 `session.unfollow`，`turn/end` 仍能发出「任务已完成」；连接关闭或再进会话时释放/替换。
- WebSocket 背压：终端高频帧在 `bufferedAmount > 2 MB` 时丢弃；总缓冲超过 8 MB 直接关闭连接，客户端重连并 resync。
- 文件链接可点开：`dsh-resource://`、`sandbox:`、`file://`、工作区相对路径；文本按代码样式展示，图片可缩放。
- HTML/HTM/XHTML 用原生 `HtmlPreviewActivity` 渲染：相对 CSS/JS/图片可用，禁用 file/content 访问与 JS 桥，注入 CSP，外链交系统浏览器，失败回退纯文本；`onDestroy` 释放 WebView。
- 图片输入：模型服务页声明 `input: [text, image]`，默认开启；最多 6 个附件；用户气泡显示 84×84 缩略图，点开可缩放。
- 中途引导：执行中可「插话」（steer，在最近 step 生效）或「排队」（queue，当前 turn 结束后执行）；未确认引导显示在输入框上方待处理区，按 `requestId` 对账。
- 工具参数非法 JSON 的四层恢复：L4 内核 `ToolArgumentRepair`（同 step 重发，每 turn 最多 2 次）、L3 网关错误分类、L2 App 带工具名/错因的修复提示、L1 自动续跑兜底。
- 无障碍：模型/权限/预设/学习/插话/用量 chip 与「复制」按钮增加 `Semantics(button,label)`，点击区提升到 32–36dp（视觉边框不变）。

### 2.3 工作区与文件

- 多卷工作区：新建时可选设备存储、SD 卡、U 盘上的应用专属目录；目录自动分配、重名自动后缀。
- 拔卡后工作区显示「存储未挂载」，阻止新建会话，不静默回退；不新增存储权限，不用 SAF/`content://`。
- 工作区文件页、终端、代码图谱入口；本机模式把 `cwd` 传给 Host，会话因此能归属到工作区。
- `host.log` 改为按字节读尾部 256 KB；CodeGraph 组件大小计算加缓存；`logs`/`codeGraphInfo`/`setCodeGraphEnabled`/`deleteCodeGraphComponent` 移出主线程。

### 2.4 模型服务

- 50+ 预设供应商/中转站（国内、国际、本地、中转），支持自定义 OpenAI/Anthropic 兼容端点；1.7.4 新增天翼AI / 星辰（`teleai`，`https://api-maas.teleai.com.cn/v1`，OpenAI Chat Completions，示例 `Xing4.1-Preview`、`TeleChat3-438B-A24B`、`Xing4.0-29B-A4B`、`Xing4.0-29B-Intent`，默认关闭 Vision）。
- Base URL 统一规范化；模型自动探测（OpenAI `/models`、Anthropic `/v1/models`、Gemini `/v1beta/models`、Ollama `/api/tags`）；预设模型只显示为「常见模型（未验证）」。
- Key 按 `preset + api + 规范化 Base URL` 分槽存储；切换供应商不串 Key；显示已保存 Key 的尾号与更新时间；显式「清除已保存 Key」。
- Key 生命周期（1.7.4）：`.credentials.yaml` 托管值优先于启动环境；重启分支先清托管 ref、不重启分支自愈「托管值 ≠ 启动环境」、撤销 Key 强制重启、原生启动对账清理同名托管副本；Key 状态缓存键改为 `preset|api|baseURL`。
- Key 存储（1.7.1 P0）：模型/搜索 Key 用 Android Keystore AES-256-GCM 加密，旧明文自动迁移；Keystore 失败 fail-closed，不回退明文。
- 401 体验：聊天错误栏识别 `401 / Authentication Fails / authentication_error / invalid api key`，显示中文提示「API Key 无效或与当前供应商不匹配」并露出「模型服务」入口。
- 天翼AI compat：对 `api-maas.teleai.com.cn` 注入 `supportsDeveloperRole=false`、`supportsStore=false`、`supportsReasoningEffort=false`、`thinkingFormat=qwen`，避免 `developer` role 400。
- 保存优先动态应用；无法安全动态应用时写 Native 配置并重启 Host；网关拒绝「provider 模式但模型不在探测列表」的配置。

### 2.5 本地模型模块（暂停）

- **2026-11-28 暂时移除**：`packages/dsh_model_runtime` 目录保留，但 App 不再依赖它，也不参与 APK 编译；App 中不再启动 `LocalModelServer`、不再注册 `dsh-local` 预设、不再暴露本地模型设置页/特别版本地 GGUF 分组/18321 端点。
- 此前构建的 1.6.1/2612 APK 仍含旧集成；当前 1.8.0 不含。重新接入的前提是温度控制、上下文/工具预算和真实 GGUF 生成体验完善。
- 历史能力（仅记录）：llama.cpp Android 推理核心、`libdsh_llama.so`、`:inference` 进程、LFM2.5-1.2B-Instruct-Q4_K_M（约 731 MB）、本地纯聊天 preset；这些在 1.5.x/1.6.x 存在，1.8.0 不可用。

### 2.6 插件

- 原生插件中心：内核组件 / 手机连接组件 / 已安装插件 / 官方可选组件分组；内核条目折叠只读；搜索、详情、启停、索引、Discover、原生安装/更新/卸载、操作恢复、高级安装来源开关。
- 安装/更新/卸载走 DSH `pluginManager` 路线；失败由 Host 恢复 profile；同一时间只允许一个插件操作，15 分钟超时，`lastOperation` 持久化。
- 安全边界：gateway 在运行时 `PROTECTED_PLUGINS` 中受保护；默认只允许从已配置索引安装 registry 包；本地路径/file:/git/tarball 需显式开启高级来源并二次确认。
- 默认索引：首次打开且未配置索引时自动加入社区索引 `dsh-plugin-catalog`（仅一次，删除后不再自动加回）。
- 插件 UI 表面：`dsh.mobile` 清单声明 `main`（Drawer）、`sessionView`（Chat 更多菜单）、`rightTab`（平板/横屏）；插件页面在 `DshWebActivity` 里通过 fragment 激活，不是第二套客户端。
- 官方实验性 bundle：安卓 profile 默认挂载 8 个；服务端/Agent 工具/权限行为 6 个可用；官方客户端模块全部 `platform: "web"`，原生端不渲染；forge 的 GitHub PR/评审因缺 `gh` 不可用。
- 插件/扩展默认视为受信任代码，与 Host 同进程同 UID，没有隔离；这是审计里的 Improvement，尚未修。

### 2.7 技能

- 设置 → 技能：浏览、新建、编辑 `SKILL.md`、导入/导出 zip、启停、删除；写入 `$DSH_HOME/skills`，下一步或新会话生效，无需重启 Host。
- 随包播种 `docx-report`、`git-workflow`、`android-log-triage` 三个内置技能；学习模式另有 `study-grading`。
- 校验：kebab-case 名称、路径与 zip-slip、100 文件 / 2 MB / 单文件 512 KB / `SKILL.md` 200 KB / 6 层；导入临时目录 + 原子 rename；启停 `skills/` ↔ `skills-off/` 原子迁移；删除内置技能写 tombstone。

### 2.8 学习模式

- 照 DSH `plan-mode` 实现的 per-session mode，不是第五个 Agent 预设；可在任意 preset 上叠加，会话中途进入/退出。
- `study` projection 持久化 `active / phase / pendingQuestion / attempts / lastVerdict`；`study:policy` section 只在激活时注入。
- 三个工具：`study_report`（评分卡）、`study_ask`（问题卡并置待答）、`study_judge`（判定）；`/study` 命令；`study.capabilities/state/setMode` RPC。
- App：设置「模式」分组、学习模式页、新会话「标准 / 学习」、会话内学习 chip、待答横幅、三张原生卡片；总分由逐题分求和，不信任模型算术。
- 1.4.3 课程工作区 + 按课程 rubric：进入课程前把 rubric 写到 `<workspace>/.dsh-study/rubric.md`；Agent 先读该文件再评分。
- 1.4.4 起移除「每轮强制追问」硬门控，改为 AI 判断何时检验；保留 pending 问题、同轮不可自判、先 judge 再换小问题等工具级门控。

### 2.9 代码图谱（实验）

- 设置 → 核心 → 代码图谱，默认关闭；启用后本地 MCP server 提供 `codegraph_explore`，Agent 按 `projectPath` 查询符号、调用关系、影响范围。
- 复用 App 自带 Node 24 与 Termux SQLite FTS5，不上传代码；资产约 15 MB，首次启用解压约 135 MB。
- 支持建立/同步/重建/删除索引；关闭会移除 MCP overlay 与工具，但保留已有 `.codegraph/` 索引。
- 已测 2 文件项目 init 895 ms、84 文件项目 22.6 s / DB 11.9 MB、单文件增量 sync 2.1 s；大项目（1k+ 文件）与真机长时间索引未验。

### 2.10 会话编排与延迟工具（1.6.1）

- **延迟工具**：20 个低频工具默认 `deferLoading`（goal 三件套、schedule 四件套、session 查询五件套、agent team 五件套、`workflow`、`ralph`、`create_worktree`），请求里只发常驻 schema。
- 两个常驻工具：`tool_search`（`select:<name>` 精确选择或关键词匹配，返回定义文本）与 `tool_call`（按名执行 deferred 工具）；嵌套调用仍走完整工具管线（审批、guard、超时、沙箱升级）。
- 实测 `request/header` 44 个工具中 20 个带 `deferLoading`，占 schema 字符 48.1%（约 4,666 token/请求）不再进入模型请求；P1 在 OpenAI-compatible 路由曾「假生效」，1.6.1 build 2026112609 修复为真正过滤。
- **会话即工具**：7 个 `session_*` 工具（list/read/create/fork/send/wait/interrupt），全部 deferred；cwd 必须与调用方严格相等，`create/fork` 固定调用方 cwd；`send` 只投递不等待，`wait` 支持 any/all 与总超时，`interrupt` 保留历史与队列。
- 实测：父会话 `tool_search` 加载 4 个 session 工具 → `session_create` 子会话 → `session_wait` 得到 `latestAssistant:"CHILD-OK"` → `session_read` 读到消息 → `SESSION-E2E-OK`。

### 2.11 用量统计

- 设置 → 核心 → 用量统计：跨会话 token 汇总，今天 / 7 天 / 30 天 / 全部；今天按小时、其余按天；按模型分组 + 最近会话明细（纯展示、不跳转）。
- 网关 `usage.headline`（viewer，直接汇总会话摘要的 `tokenUsage`）与 `usage.summary`（读取会话日志折叠；fork 跳过继承前缀，子代理计入并标记）。
- 增量索引 `$DSH_HOME/.dsh/mobile-gateway/usage-index.json`；首次冷扫描 6 秒预算分片返回 `complete:false`，App 自动续扫；deadline 截断的会话不再写 `updatedAt`，保持续扫。
- 价格目录 222 个模型 / 28 家官方供应商（CNY/1M；USD 行按 6.678179 折算）；DeepSeek 用谷价（高峰约翻倍），本地 GGUF 记 0；中转站/订阅制/免费网关不标价，显示「未定价」且不计入总额。
- 已知限制：只统计提供商上报的 token；旧会话/无 usage 会话显示 0。

### 2.12 安全与权限（1.7.1 P0 之后）

- **Android shell fail-closed**：非 `danger-full-access` 模式在 Android 上直接抛 `SANDBOX_UNAVAILABLE`，bash 和后台 job 都不执行；完全访问保持原行为。权限文案改为「工作区可写」「自主模式」「完全访问」，并明确提示「命令不执行」/「不做沙箱限制」。
- **Key 与读取**：Keystore AES-256-GCM 加密；`dsh-fs-sandbox` 增加凭据读路径 denylist（`shared_prefs/`、`/proc/*/environ`、`local-connect.json`、`.device*.json`、`dsh_runtime.xml`）；`read`/`read_image`/`list` 拒绝；`glob`/`grep` 启动 ripgrep 前也检查同一 denylist。
- **外发**：Android 非完全访问模式下 `web_fetch` 必须经 App 审批；reason 和 `argsPreview` 查询串脱敏为 `?<redacted>`；`dsh-web-fetch-http` 拒绝 loopback/private/link-local 字面地址；gateway 审批超时降到 25 秒，低于 web_fetch 的 30 秒工具预算。
- **审批栏**：新增 `ApprovalHost` 直接监听 gateway 事件流，挂在 `MaterialApp.builder` 内、Navigator 之上；修复「审批事件到了、App 不显示」。
- **仍未做（审计 P1/P2）**：Agent loop 运行期总预算（步数/时间/Token/工具调用）、子会话权限继承、独立 runtime 进程与 turn 续跑、插件/扩展隔离。详见 [安全审计](security/agent-audit-20261130/report.md)。

---

## 3. 技术架构

### 3.1 分层

```text
Flutter App
  ├─ dsm/1 WebSocket 客户端 —— wss://127.0.0.1:9450/mobile
  ├─ RuntimeChannel (MethodChannel)
  └─ 本机设备令牌
        │
        ▼
DshRuntimeService（前台服务 + partial wake lock）
  └─ nativeLibraryDir/libnode.so
       └─ DSH Host 0.2.2-rc.1（profile=local）
            ├─ @local/dsh-mobile-gateway 0.1.54
            ├─ dsh-web-app (127.0.0.1:3080)
            ├─ @deepseek-ai/dsh-mcp-client（代码图谱启用时）
            │    └─ libnode.so → codegraph serve --mcp
            └─ 平台 shim：require-builtin / flock / sandbox / Android 附件兼容
```

> 本地模型模块 2026-11-28 起不参与构建；上述架构中没有 `LocalModelServer` / 18321 端点。

### 3.2 关键机制

| 机制 | 解决什么问题 |
|---|---|
| `local-connect.json` v2 + `host.lock` | Host 与 App 生命周期解耦；孤儿宿主可被接管，重复宿主被拒绝 |
| `bootId` + `token` | 区分「同一个宿主的重连」与「宿主换代」，避免回放旧事件 |
| 45 秒无入站帧 + loopback TLS 探活 | 冻结/卡死宿主仍监听端口时，App 不再显示假「已连接」 |
| 退出码 75 自愈 | 覆盖安装/孤儿 Host 占锁时，扫描 `/proc` 清理/接管后重试 |
| 强制 `session.follow(force)` | 冷会话/重连后不再复用「假活」订阅，避免「已发送但永不生效」 |
| per-session attempt cache | 后台冻结/进程死亡时保留上一 attempt 的思考/正文，500 ms 落盘 |
| 会话模型迁移 | 换 provider/模型后，旧会话不再永久 `UNKNOWN_MODEL` |
| Key 托管值对账 | `.credentials.yaml` 与启动 env 不再互相覆盖，切供应商不再 401 |
| Android shell fail-closed | 非完全访问模式下 bash 不执行，避免「只读」被 shell 绕过 |
| Key Keystore + 读 denylist | Agent 不再能直接读 SharedPreferences 中的明文 Key |
| web_fetch 审批 + 查询串脱敏 | 防 Prompt Injection 把 Key/内容带进 URL 外发 |
| L4 `ToolArgumentRepair` | 模型输出坏 JSON 时不执行工具，合成 error tool_result 并在同 step 重发 |
| deferred tools + `tool_search`/`tool_call` | 44 个工具的 schema 不再全量进入每次请求，省约 4,666 token/请求 |
| `session_*` 会话编排 | 模型可创建/等待/读取子会话，把长任务拆到独立上下文 |
| usage-index 增量索引 | 跨会话 token 统计不必每次全量扫日志 |
| HTML 预览 CSP + 路径拦截 | Agent 生成的 HTML 可渲染，但不能读工作区外文件或外发 |
| 长消息分段 + memo | 长 Markdown 不再每帧全量解析，离屏段不布局 |

### 3.3 版本与产物纪律

- 唯一版本源：仓库根 `version.json`（`app / build / gateway / runtime / dsh`）。
- `build` 为 `YYYYMMDDnn`，直接作为 Android `versionCode`；同一 edition+ABI 重复构建自动递增，不覆盖旧 APK。
- `python tools/version.py check` 校验 `pubspec.yaml`、网关 `package.json`、`RUNTIME_VERSION`、`app/assets/version.json` 一致。
- 产物：`dist/makery-standard-v{app}-build{build}-{abi}.apk`、特别版同名规则、源码包；`dist/manifest.json` 记录全部产物与 SHA-256，`dist/SHA256SUMS` 为总校验和。
- 当前运行时 zip 27,505 文件（1.7.4 记录；1.8.0 未重新解压，运行时仍是 android-96）。
- 发布仓库只包含源码与文档；APK、`dsh-runtime.zip`、`libnode.so`/工具链二进制、CodeGraph 资产不提交，构建前需从 Release 或本地 `dist/` 补齐。

### 3.4 工程目录

```text
repository root
  app/                 Flutter App + Android Kotlin 宿主
  plugin/              @local/dsh-mobile-gateway（TypeScript）
  packages/
    dsh_model_runtime/ 本地模型模块（已暂停，保留源码）
  protocol/            dsm/1 协议
  tools/               构建、E2E、P0/P1/P2 补丁与验证
  docs/                安装、运行时、验收、故障排查
  research/            MAKERY 研究档案（本工作区整理后放入）
  dist/                APK / 源码包 / SHA-256（不入库）
```

---

## 4. 设计语言

### 4.1 黑白极简

- 严格黑白灰，**无蓝色**；参考 Kimi / GLM 的极简方向，但保留 DSH 的信息密度。
- 首页不放会话列表，只做入口/状态；会话列表从抽屉或「全部会话」进入。
- 思考与工具调用都压成单行：运行中只显示当前一行，完成后显示「已完成思考」；执行过程面板在输出正文时自动收起。
- 输入框上方 chips 保持单行，窄屏/大字体横向滚动；上下文用量 chip 放在顶部模型名一行右侧，避免 composer 增高。
- 用量页纯展示、黑白样式、不跳转；会话明细不做点击导航。
- 数学公式走原生 KaTeX 排版，不用 WebView；非法/未闭合公式回退文本，不打断流式。

### 4.2 名称与字标

- 当前名称：**MAKERY**（全大写），副标「你的手机 Agent 创作间」；启动器 `MAKERY` / `MAKERY 特别版`。
- 首页 hero 粒子字 `MAKERY`；顶部 Host 标签「本机 Agent」；副标题「把任务交给 Agent」；About「你的手机 Agent 创作间 · 基于 DSH 内核深度改造」+ 内核引擎 `DSH 0.2.2-rc.1`。
- 英文字标：Allo ROND 100，wght 500–600，tracking -2%；中文回退寒蝉全圆体 v3.0。
- 包名 `com.dshmobile.dsh_mobile`（特别版 `.special`）、仓库名、数据/会话目录不变；覆盖安装保留数据；构建产物前缀改为 `makery-*`。
- 历史：2026-11-20 曾定 DSHM（掌灯/本体/核舟被否决）；2026-12-01 更名 MAKERY，理由是产品已不是「DSH 的手机版」，而是让初/中度用户 DIY 自己 Agent 的平台。BASALT/MODU/TINKER 等为备选，未采用。
- 查重：App Store 无同名手机 Agent（仅 `Makery: Pattern Companion` 手工图样工具）；GitHub 104 个 makery 仓库中 AI 相关仅 ComfyUI 前端与 macOS 会话小应用；npm 为测试工厂/CMS 包；Google Play 本机网络超时未直接检索。未做商标/域名注册。

### 4.3 图标

- 环 + 核：环 = harness 的工具循环/灯罩，核 = 本机模型/Agent/灯芯，缺口 = 对插件和工具开放/光出口。
- 几何：108dp 自适应图标；底盘 `#0B0B0B`；环外径 62dp、线宽 4.4dp；核 22dp；单个 32° 缺口在右上 45°；纯黑白，无灰阶/渐变。
- 三档精度：实心标（16–64px，断环 + 实心核，不要 10 个随机缺口）、粒子标（≥96px，约 140 环点 + 90 核点）、动效（缺口约 30s 一圈，核呼吸，点击爆发，`disableAnimations` 时静止）。
- 交付：`mipmap-anydpi-v26` adaptive、monochrome、roundIcon、传统 PNG 48–192、24px 通知图标加粗无缺口版、splash 只放 mark。

---

## 5. 发展历程

### 5.1 时间线

| 时间 | 阶段 | 关键结果 |
|---|---|---|
| 2026-11-09 – 11-10 | M1 远程闭环 | Flutter Android 客户端 + 局域网 DSH Host；WSS 会话流、审批、文件、终端、通知、配对；`dsm/1` 协议 |
| 11-11 | 首个 1.0.0 | 首个 release APK；网络扩展（CIDR/Tailscale/二维码）；确定 Bionic-only + 真实 DSH kernel，不引入 proot |
| 11-14 | 本机运行时 MVP | 首次解压、Host 启动、自动配对；PTY bash/git/rg/Python/pnpm、sharp/LibreOffice WASM；vivo 流式卡顿修复（~8.5fps → ~34fps） |
| 11-15 – 11-16 | UI 与模型 | 工作区、官方 bundle 挂载、模型选择、Agent 预设、权限/计划模式、语音、附件、审批卡片、过程面板；远程模式关闭；L4 工具参数修复 |
| 11-17 – 11-18 | 1.1.0 工程化 | `version.json` 单一版本源；原生插件中心 P0/P1/P2；插件系统保护/来源/操作恢复；审计修复（Git/LibreOffice/Vision）；CHANGELOG |
| 11-19 | 1.2.0 – 1.3.0 | 技能管理；默认插件索引；插件移动端表面；会话加载状态机；计划模式/权限拆分；代码图谱 |
| 11-20 | 1.3.1 – 1.3.4 | 会话性能卡片；划掉后台后会话恢复（宿主所有权）；旧会话抢救（`session.fork`）；会话工作区/置顶归档 + HTML 预览；Allo/寒蝉字体 |
| 11-21 – 11-22 | 1.4.x 学习模式 | 学习模式 + 多图答卷；图片缩略图；1.4.2 硬门控；1.4.3 课程工作区 + rubric |
| 11-23 | 1.4.4 – 1.4.5 | 学习模式改为 AI 判断；会话坏死五缺口修复（模型迁移/冻结探活/全局恢复） |
| 11-24 | 1.5.x 本地模型 | llama.cpp 本地 GGUF + `LocalModelServer`；特别版可选本地模型 |
| 11-25 – 11-26 | 1.6.x 模型体验 | 本地纯聊天 preset；用量统计 + 价格目录；P0 工具文案/压缩指引；P1 延迟工具；P2 会话即工具 |
| 11-28 | 1.7.0 KaTeX / 本地模型移除 | `smart_latex 2.1.0` 四处 Markdown 接入；退出码 75 自愈（2803）；本地模型模块暂时移出构建；尝试缓存第一版 |
| 11-29 | 1.7.0 流式修复 | 进入 connected/每次 prompt 后强制 follow；冷会话假活句柄修复；attempt cache（2908） |
| 11-30 | 1.7.1 安全 P0 + 审计 | Android shell fail-closed、Key Keystore + 读 denylist、web_fetch 审批/脱敏、权限文案；审计报告 13 页 |
| 12-01 | 1.7.2 – 1.7.4 | 尝试缓存 per-session/500ms、ANR/前台服务/审批队列/用量截断/IO 下沉；流式 memo、完成通知、WS 背压、无障碍；天翼AI、长消息分段、401 提示、Key 槽位 |
| 12-01 | 1.8.0 MAKERY | 品牌更名；启动器/首页/About/通知/文案统一；包名与数据不变；x64 验证，arm64 构建待真机 |
| 12-01 | 档案与发布 | 本工作区整理为 MAKERY 档案；新建 `makery` 私有仓库，准备文档 + 源码发布 |

### 5.2 七个关键转折

**1）从「远程壳」到「本机真实 Host」**

最初的 M1 计划是「Flutter 安卓原生 UI + 纯局域网远程控制插件」，不做桌面 UI 套壳、不走公网中继。1.0.0 之后用户明确要求「完整的运行时一个都不能少」「基础还是以 deepseek harness 为准，使用它的内核」，项目转向 Bionic-only 的真实 DSH 运行时：不引入 proot，不自己重写 Agent，只做 Android 平台 shim。这是 MAKERY 与其它 DSH 手机版的分水岭。

**2）从「能跑」到「稳定」：会话坏死五缺口**

后台冻结、划掉后台、退出换模型三种现象看似不同，最后都指向「Host 在纸面上还活着，会话已经不可用」。1.4.5 把问题拆成五个独立缺口：会话级模型持久化、冻结宿主假 `RUNNING`、WebSocket 假连接、非聊天页无监管、升级静默保留旧网关/接管孤儿。修复不是加一个重试，而是把「模型迁移 + 心跳 + TLS 探活 + 全局监管 + 升级清理」五件事同时补齐。

**3）工具参数非法 JSON 的四层恢复**

模型输出坏 JSON 是移动端高频故障。MAKERY 没有只在前端加重试，而是四层：L4 内核不执行坏参数、合成 `ToolArgumentRepair` error tool_result 并在同 step 重发（每 turn 最多 2 次）；L3 网关做错误分类与可恢复性；L2 App 发带工具名/错因的修复提示；L1 自动续跑兜底。修复消息带 `[[dsh:auto-repair]]` 哨兵，不会污染聊天记录。

**4）插件系统：保护、来源、移动表面**

插件既不能「装了就坏」，也不能「什么都能装」。1.1.0 把 gateway 加入 `PROTECTED_PLUGINS`，默认只允许从已配置索引安装 registry 包，本地路径/file:/git/tarball 需显式开启高级来源并二次确认；同一时间只允许一个插件操作，15 分钟超时，`lastOperation` 持久化。1.2.0 又给插件作者一套受控的移动端表面（Drawer / Chat 更多 / 右侧 Tab），页面在 `DshWebActivity` 里以 fragment 激活，避免第二套客户端。

**5）学习模式：从「硬门控」到「AI 判断」**

1.4.0 照 plan mode 做 per-session mode，1.4.2 进一步用 `agent/turn-stopping` 强制每轮 `study_ask`——真实体验后发现「太严格」，1.4.4 移除硬门控，把「要不要追问」交回模型，只保留 pending 问题、同轮不可自判、先 judge 再换小问题等工具级门控。这是「机制正确」让位于「体验正确」的一次典型调整。

**6）模型体验层：把 ZCode 的工程密度借过来**

1.6.1 的 P0/P1/P2 不是加功能，而是改「模型看到的世界」：工具文案写成防呆手册、压缩检查点补「尾部互不可见」、20 个低频工具延迟加载、7 个会话工具让模型能跨会话编排。结果是请求工具 schema 从 44 个降到 24 个（20 个 deferred），每次省约 4,666 token；同时模型可以创建/等待/读取子会话，把长任务拆出主上下文。

**7）安全信任边界：从「文案承诺」到「fail-closed」**

2026-11-30 的静态审计发现两个 Critical：Android 非完全访问模式下 bash 没有真正的文件系统隔离；模型 API Key 放在 Agent 可读的 SharedPreferences 里，且 `web_fetch` 可无审批外发。1.7.1 把 P0 全部落地：非完全模式 bash 直接 `SANDBOX_UNAVAILABLE`、Key 改 Keystore AES-GCM、读路径 denylist、`web_fetch` 审批与查询串脱敏、权限文案改成真实语义。剩余 P1/P2（总预算、子会话权限继承、独立 runtime 进程/turn 续跑、插件隔离）仍待做。

---

## 6. 质量与验证

### 6.1 自动化

| 项 | 截至 1.8.0 |
|---|---|
| Flutter analyze | 0 errors，仅 4 条既有 info |
| Flutter tests | 136/136 |
| 网关 tests | 114/114 |
| `dsh_model_runtime` tests | 21/21（模块保留，但不参与 App 构建） |
| 运行时门禁 | P0/P1/P2 补丁 `--check` + zip 打包校验；1.7.1 增加安全补丁 |
| 版本门禁 | `python tools/version.py check` |

### 6.2 设备验证

- 绝大多数功能在 x64 `zcode_test`（API 35）模拟器上逐版验证：运行时解包、Host 启动、配对、会话、换模型迁移、`kill -9`/`SIGSTOP`/`am force-stop` 恢复、HTML 预览、插件中心、学习模式、用量统计、KaTeX、长消息分段、Key 切换、安全 P0、P1/P2 端到端。
- 关键验证不是「看 UI」：例如 P1 用确定性 mock 证明第一次模型请求 `tools=24`（修复前 44）；P2 用 mock 跑通父会话 `tool_search → session_create → session_wait → session_read → SESSION-E2E-OK`；Key 修复用 mock 回显实际 `Authorization` 尾号；安全 P0 用 canary 文件、`shared_prefs` 读取拒绝、`web_fetch` 审批倒计时验证。
- 可复现：`tools/p0/patch_model_guidance.py`、`tools/p1/patch_deferred_tools.py`、`tools/p2/patch_session_tools.py`、`tools/p0/patch_security_boundary.py` 均支持锚点、备份、幂等、`--check`/`--revert`；`tools/p0/decode_session_zstd.mjs` 可解码设备会话日志验证文案真的进了模型上下文。

### 6.3 必须说明的验证边界

- **arm64 真机（vivo）仍未系统验收**：几乎所有版本都是「x64 模拟器已验，arm64 已构建，真机待验」。介绍时不要写「全机型验证」。
- 特别版最新停在 `1.5.1`，未随 1.6/1.7/1.8 重建；其内置 Key 可被提取，不能公开分发。
- 部分场景只有代码路径验证：`SESSION_BUSY` 的「重启本机」未构造真实写锁冲突；模型迁移主要实测同一 `local` provider 被替换，跨 provider 未单独造数；退出码 75 的「收到 75 后再接管/重试」分支未在模拟器强制触发。
- CodeGraph 未测 1k+ 文件项目与真机长时间前台索引；自动增量同步未逐项验收。
- 本地模型模块已暂停；此前 731 MB 真实模型下载后的生成、`topK/topP/systemPrompt` 完整透传未在真机验证。
- 安全审计是**静态审计**，不是渗透测试；Critical 是「静态可达路径」，未在真实设备执行攻击。P1/P2 仍未修，不能宣称「生产就绪」。

---

## 7. 已知限制与风险

| 限制 | 说明 |
|---|---|
| 体积 | 标准版 APK 约 397 MB（十进制），只能侧载；运行时 zip 约 136.7 MB、2.7 万文件 |
| 平台 | 仅 Android；arm64 为主，x86_64 仅用于模拟器测试 |
| 真机 | arm64 真机验收仍是最大缺口；vivo 后台冻结行为与 AOSP 不同 |
| 本地模型 | **2026-11-28 起暂时移除**；当前 1.8.0 无本地 GGUF/18321 端点/本地纯聊天 preset；旧 1.6.1/2612 APK 仍有 |
| 特别版 | 最新 1.5.1；内置 Key 可提取；与标准版可共存但不能同时运行（3080/9450/9451 冲突） |
| 会话删除 | DSH `0.2.2-rc.1` 无删除 API，只能归档 |
| 远程模式 | 当前关闭；文档保留 LAN/Tailscale/WireGuard + mDNS/二维码能力 |
| 插件 UI | 官方实验性插件的客户端模块全部 `platform: "web"`，原生端不渲染；`gh`/`curl`/`jq` 缺失 |
| 代码图谱 | 实验功能，默认关闭；大项目与真机长任务未验 |
| 安全 | 已做 shell fail-closed / Key Keystore / 读 denylist / web_fetch 审批，但仍是 fs-only + 审批，不做 OS 级隔离；审计 P1/P2 未完成 |
| 名称 | MAKERY 未注册商标/域名；App Store/GitHub/npm 仅做粗查，Google Play 未直接检索 |

---

## 8. 介绍素材

### 8.1 30 秒版

> MAKERY 是把真实 DSH Host 装进 Android 单 APK 的手机 Agent 创作间。手机里跑的不是一个聊天壳，而是完整的 DSH 内核：Node 24、bash/git/rg/Python/pnpm、PTY、sharp/LibreOffice WASM、Cordis 插件、技能、代码图谱。Flutter 只做原生 UI，通过本机回环和 Host 通信。默认不依赖电脑，远程模式关闭。当前版本 1.8.0，标准版 APK 约 397 MB，侧载使用；本地模型模块暂时移出，后续再接入。

### 8.2 三句话版

1. **真 Host，不是远程壳**：会话、Agent、工具、插件都在手机里跑。
2. **单 APK，开箱即用**：自带运行时与工具链，首次启动自动解压、配对、拉起。
3. **可创作，不止聊天**：装技能、写插件、换模型、调 UI，把 Agent 做成自己的样子。

### 8.3 关键数字

| 数字 | 含义 |
|---|---|
| `1.8.0` / `2026120108` | 当前 App / build |
| `0.1.54` | 当前网关 |
| `android-96` | 当前运行时标记 |
| `0.2.2-rc.1` | DSH 内核版本 |
| ~397 MB | 标准版 arm64/x64 APK（十进制） |
| 2.7 万 / 136.7 MB | 运行时 zip 文件数 / 大小 |
| 44 → 24 | 请求工具数（20 个 deferred 后） |
| ~4,666 token | 每次请求省下的 deferred schema 估算 |
| 136 / 114 / 21 | Flutter / 网关 / 本地模型模块测试数 |
| 222 / 28 | 价格目录模型数 / 供应商数 |
| 62 / 4.4 / 22 / 32° | 图标环外径 / 线宽 / 核直径 / 缺口角度 |

### 8.4 可讲的故事点

- **「一个 APK 里装下一个 Agent 运行时」**：不是把 Web UI 包一层，而是把 Node、工具链、DSH 内核、插件系统都塞进手机。
- **「Host 活着，不等于能服务」**：冻结宿主端口还在监听、进程还在，App 以为在线；MAKERY 用 TLS 握手和 45 秒心跳把「假在线」揪出来。
- **「五缺口叠加」**：会话坏死不是单点故障，换模型、冻结、重连、非聊天页、升级残留五件事同时坏；1.4.5 一次补齐。
- **「坏 JSON 不进工具执行器」**：模型输出坏参数时，内核合成 error tool_result 让模型在同一步重发，而不是执行一个坏调用。
- **「把 44 个工具说明书藏起来 20 个」**：模型先看 24 个常驻工具 + 一份目录，需要时再 `tool_search` 加载；移动端上下文更贵，收益更明显。
- **「信任边界审计」**：静态审计发现「只读约束不了 bash」「Key 在 Agent 可读路径且可外发」，1.7.1 用 fail-closed、Keystore、denylist、web_fetch 审批把 P0 全部关掉。
- **「Key 不是显示已保存就能用」**：`.credentials.yaml` 优先于启动 env，切供应商时会带上一家旧 Key；1.7.4 用重启清托管值 + 启动对账 + 槽位状态键把 401 修掉。
- **「从 DSHM 到 MAKERY」**：产品不再是「DSH 的手机版」，而是给初/中度用户的 Agent 创作平台；只改品牌层，包名和数据不动，覆盖安装保留一切。

### 8.5 FAQ

**Q：这是 DeepSeek 官方出的吗？**
A：不是。MAKERY 是个人/小范围项目，使用 DSH `0.2.2-rc.1` 内核并做了移动端改造；对外写「基于 DSH 内核深度改造」，不要写「官方版」。

**Q：为什么叫 MAKERY？**
A：maker + -y，「口袋里的 Agent 造物间」；对应「装技能、写插件、换模型——把 Agent 做成你的样子」。2026-12-01 从 DSHM 更名，包名/数据目录不变。

**Q：需要电脑吗？需要 root / Termux 吗？**
A：本机模式不需要电脑，也不需要 root/Termux；单 APK 自带运行时与工具链。远程模式保留但当前关闭。

**Q：能装 DSH 插件吗？**
A：能。原生插件中心支持索引、安装/更新/卸载、启停；官方实验性 bundle 默认挂载 8 个，服务端/工具/权限行为可用；带界面的官方插件 UI 是 Web 的，只在 App 内 WebView 显示。

**Q：能跑本地模型吗？**
A：**当前 1.8.0 不能**：2026-11-28 起本地模型模块暂时移出构建，没有 `LocalModelServer`、18321 端点或本地纯聊天 preset；旧 1.6.1/2612 APK 仍有。后续会在温度/上下文/工具预算完善后重新接入。

**Q：为什么 APK 这么大？**
A：自带 Node 24、DSH 内核、bash/git/rg/Python/pnpm、WASM、CodeGraph 资产；不是按需下载的壳。当前约 397 MB。

**Q：能删除会话吗？**
A：不能。DSH `0.2.2-rc.1` 没有删除会话 API；产品上用归档（从默认列表隐藏、可恢复、日志保留）。删除工作区只移除记录，不删目录和会话。

**Q：安全吗？**
A：1.7.1 之后，非完全访问模式在 Android 上 bash fail-closed；模型 Key 用 Keystore 加密且 Agent 读不到；`web_fetch` 需审批、查询串脱敏。但它仍是 fs-only + 审批，不做 OS 级隔离；审计里的 P1/P2（预算、子会话权限继承、独立 runtime 进程、插件隔离）仍未完成。

**Q：真机验证了吗？**
A：绝大多数功能在 x64 `zcode_test`（API 35）模拟器逐版验证；arm64 均已构建，但 vivo 真机仍待系统验收。介绍时不要写「全机型已验证」。

**Q：能上架/公开下载吗？**
A：当前是侧载项目。标准版约 397 MB；特别版内置 Key 可提取，只能自用/小范围，不要公开分发。

**Q：支持哪些模型？**
A：50+ 预设供应商/中转站 + 自定义 OpenAI/Anthropic 兼容端点（含天翼AI/星辰）；Key 分槽、自动探测、Vision 默认开启（纯文本预设可关）。

**Q：和其他 DSH 手机版有什么区别？**
A：核心区别是「真 Host + 单 APK + 完整工具链 + 原生 Flutter + 插件/技能/CodeGraph + 移动端安全改造」；不是远程客户端，不是 WebView 套壳，不是 Termux 方案。

### 8.6 不建议的说法

- 「DeepSeek 官方移动端」——不是。
- 「全机型/真机已验证」——arm64 真机仍待验。
- 「可以删除会话」——只能归档。
- 「完全离线」——模型请求通常需要网络；本地模型当前已移除。
- 「轻量/小体积」——约 397 MB。
- 「插件 UI 全部原生」——官方插件 UI 是 Web，原生端只提供受控入口。
- 「OS 级沙箱/生产就绪」——当前是 fs-only + 审批，审计 P1/P2 未完成。
- 「本地模型可直接用」——1.8.0 已暂时移除。
- 「永久免费」——App 本身无订阅，但模型 API 可能产生费用。

---

## 9. 文档与索引

- 逐会话纪要：[MAKERY 会话编年](session-chronicle.md)
- 专题文档索引：[MAKERY 专题索引](topic-index.md)
- 工作区导航：[README](README.md)
- 安全审计：[report.md](security/agent-audit-20261130/report.md)
- 后台冻结调研：[安卓本地 Agent 后台冻结问题解决方案整理](case-studies/android-local-agent-freeze.md)
- 仓库权威状态：`PROJECT-STATE.md`
- 逐版本改动：`CHANGELOG.md`
- 1.0–1.3.1 版本索引：`docs/VERSION-HISTORY.md`

> 维护约定：每次新增版本或会话，先补 [MAKERY 会话编年](session-chronicle.md) 的表格与对应小节，再更新本文 §2/§5 的版本号；专题文档只在结论变化时改。所有「已落地」都要带版本四元组，避免把计划写成现状。
