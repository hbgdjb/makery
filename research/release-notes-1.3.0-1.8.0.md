# MAKERY 1.3.0 → 1.8.0 更新摘要

> 覆盖范围：2026-11-19（1.3.0）至 2026-12-01（1.8.0）
> 依据：仓库 `CHANGELOG.md`、`PROJECT-STATE.md`、`docs/VERSION-HISTORY.md`
> 口径：仅汇总正式构建；1.7.0 期间的 2904/2905 诊断构建、重复的 2901 构建不单列。版本引用统一使用 `app / build / gateway / runtime` 四元组。
> 术语：本文统一使用「名称」；历史资料中的「品牌」均指产品名称。

---

## 1. 版本矩阵

| App | Build(s) | Gateway | Runtime | 主题 |
|---|---|---|---|---|
| 1.3.0 | 2026111910 | 0.1.33 | android-59 | 代码图谱实验功能 |
| 1.3.1 | 2026112001 | 0.1.33 | android-59 | 会话性能卡片 |
| 1.3.2 | 2026112002 | 0.1.34 | android-61 | 宿主接管与订阅自愈 |
| 1.3.3 | 2026112003 / 2026112004 | 0.1.35 / 0.1.36 | android-62 / android-63 | 会话派生副本；模型配置与 Key 生命周期 |
| 1.3.4 | 2026112007 / 2026112008 / 2026112009 | 0.1.37 | android-64 | 会话工作区/归档；HTML 预览；Allo/寒蝉字体 |
| 1.4.0 | 2026112101 | 0.1.40 | android-67 | 学习模式；多图答卷 |
| 1.4.1 | 2026112102 | 0.1.41 | android-68 | 聊天图片缩略图 |
| 1.4.2 | 2026112103 | 0.1.42 | android-69 | 学习模式轮次级硬门控 |
| 1.4.3 | 2026112201 | 0.1.43 | android-70 | 课程工作区与课程 rubric |
| 1.4.4 | 2026112301 | 0.1.44 | android-71 | 移除硬门控，改为模型判断 |
| 1.4.5 | 2026112302 | 0.1.45 | android-73 | 会话生命周期五项修复 |
| 1.5.0 | 2026112402 | 0.1.45 | android-73 | llama.cpp 本地 GGUF 推理 |
| 1.5.1 | 2026112405 | 0.1.46 | android-74 | 特别版可选本地 GGUF |
| 1.6.0 | 2026112501 | 0.1.47 | android-75 | 本地纯聊天模式 |
| 1.6.1 | 2026112502–2026112612 | 0.1.49 | android-80–88 | 用量统计；延迟工具；会话工具；workflow journal |
| 1.7.0 | 2026112801–2026112908 | 0.1.49 | android-89 | KaTeX；退出码 75；重连订阅；尝试缓存 |
| 1.7.1 | 2026113001 / 2026113009 | 0.1.49 / 0.1.50 | android-90 / android-92 | 安全 P0；审批栏 |
| 1.7.2 | 2026113010 / 2026113011 | 0.1.51 | android-93 | 后台恢复缓存；稳定性修复 |
| 1.7.3 | 2026120101 | 0.1.52 | android-94 | 流式渲染；完成通知；WS 背压；无障碍 |
| 1.7.4 | 2026120102–2026120106 | 0.1.52–0.1.54 | android-94–96 | 长消息分段；天翼AI；Key 切换 401 |
| 1.8.0 | 2026120108 | 0.1.54 | android-96 | MAKERY 更名 |

---

## 2. 版本明细

### 1.3.0 — 代码图谱

- 引入 CodeGraph `1.6.3` 的 JS/WASM 能力：复用 App 自带 Node 24 与 SQLite FTS5，不打包官方 Linux 包中的 glibc Node / 原生 kernel。
- 运行时增加 `codegraph.zip`、`codegraph` 命令 shim、`codegraph-mcp.yml` overlay 与 `$DSH_HOME/AGENTS.md` 使用说明；MCP server 以空 `cwd` 启动，Agent 通过 `projectPath` 查询多个工作区。
- 设置 → 核心新增「代码图谱」入口，默认关闭；支持建立、同步、重建、删除索引，关闭时移除 MCP 工具但保留已有索引。
- 网关新增 `codegraph.info/status/operation/init/sync/rebuild/cancel/delete`；索引任务单飞、可取消、输出阶段日志。
- 资产约 15 MB，首次启用解压约 135 MB；x64 验证 2 文件项目 init 4.6 s、84 文件项目 22.6 s、单文件增量 sync 2.1 s。

### 1.3.1 — 会话性能

- 「上下文用量」底部新增「会话性能」卡片，数据来自 DSH `sessionStats` 投影，不新增网关 RPC。
- 显示首 token 平均用时、输出速度（tok/s）、模型耗时、工具耗时、解码耗时、轮次/步骤。
- 数值为全会话累计；字段缺失或为 0 时显示「—」，不填充估算值。

### 1.3.2 — 宿主接管与订阅自愈

- `local-connect.json` 升级到 v2，写入 `pid/bootId/hostToken/startedAt/ready`；仅在 WSS 真正 bind 后发布。bind 失败写 `local-connect.error.json` 并以退出码 70 退出。
- 新增 `host.lock` 单写者锁：同一数据目录的第二个宿主立即退出（退出码 75）；配对码持久化到 `pairing.json`，宿主重启或被接管后仍有效。
- Kotlin `DshRuntime.start()` 改为先接管可用宿主，再清理残留，最后以 `setsid` 启动；`stop()` 覆盖孤儿进程，等待异步排空。
- 客户端删除 3 次失败后的硬熔断与伪造 `SESSION_CORRUPT`；自动重试改为 300 ms → 8 s 指数退避，2 分钟冷却后重置。
- 连接建立后自动重新订阅；历史降级不清空已有消息；只读状态仍可输入，发送前先尝试恢复实时流。

### 1.3.3 — 会话派生副本与模型配置

- 网关新增 `session.fork`：只读历史，从最后一个完整回合派生可写的新会话，保留 `cwd` 与 Agent preset；原日志不改动。
- App 降级横幅显示真实错误码与消息，新增「修复副本」按钮与会话菜单入口；派生失败显示具体原因，不静默重试。
- 模型配置保存链路统一 Base URL 规范化（scheme/host 小写、去默认端口、去尾斜杠与 `/chat/completions` 后缀）；旧 Key 槽位读取时自动迁移。
- Key 语义收紧：只有显式「清除已保存 Key」才删除；仅换端点、换协议、旧版网关或清 Key 才重启 Host；只改模型时 Host PID 不变。
- 模型预设从 15 条扩展到 51 条（国内/国际/本地/中转分组，搜索与分组筛选）；网关新增 `savedKeyActive`、`revokeModelKey` 等接口。

### 1.3.4 — 会话工作区、HTML 预览与字体

- 会话列表按 DSH Workspace 分组；无 Host 记录时用 `cwd` 匹配 App 工作区，仍无归属显示「未分组」。
- 会话行提供置顶、取消置顶、重命名、归档/取消归档、分叉副本、复制 Session ID；默认排除已归档，新增「已归档」过滤。
- 网关新增 `workspace.list / pinSession / unpinSession / archiveSession / unarchiveSession / rename / delete`；`file.stat` 返回 `workspaceRoot`。
- 新增原生 `HtmlPreviewActivity`：`.html/.htm/.xhtml` 以 UTF-8 `loadDataWithBaseURL` 载入，相对 CSS/JS/图片通过自定义 https origin 拦截为工作区文件；禁用 file/content 访问与 JS 桥，注入 CSP，外链交系统浏览器，失败回退纯文本。
- Flutter UI 统一为 Allo ROND 100（400/500/600/700 静态字重）+ 寒蝉全圆体中文回退；代码/终端保留 monospace 并补中文 fallback；关于页新增开源许可。
- 首页粒子字标改用 Allo ROND 100、w600、tracking -2%。

### 1.4.0 — 学习模式

- 以 DSH `plan-mode` 为参照实现 per-session 模式，可在任意 Agent preset 上叠加、会话中途进入/退出。
- `study` projection 持久化 `active / phase / pendingQuestion / attempts / lastVerdict`；`study:policy` section 仅在激活时注入。
- 新增 `study_report`（评分卡）、`study_ask`（问题卡并置待答）、`study_judge`（判定）三个工具；新增 `/study` 命令与 `study.capabilities / state / setMode` RPC。
- 判定顺序由工具强制：同一轮不能 judge 自己刚提的问题；用户新一轮必须先 judge 才能换更小问题。
- App 增加设置「模式」分组、学习模式页、新会话「标准/学习」选择、会话内学习 chip、待答横幅与三类原生卡片；总分由逐题分求和。
- 多图答卷：`file.upload.start` 支持 `mediaType`，图片走 Host `uploadImageStream`；`session.prompt` 支持最多 6 个附件。

### 1.4.1 — 图片回显

- `session.message` 的用户消息新增 `images[]`（attachmentId、mediaType、bytes、width、height、name）。
- 新增 `session.attachment`（viewer）按引用读取持久图片并返回 base64。
- App 用户气泡异步拉取 84×84 缩略图；空文本的图片消息也可显示；点击缩略图打开可缩放预览；重连与回放后仍保留。

### 1.4.2 — 学习模式硬门控

- 新增 `agent/turn-stopping` 硬门控：轮次即将结束时，若没有 pending 问题且本轮未通过判定，通过 `agent.steer` 注入一次提醒，要求模型调用 `study_ask`。
- 同一 turn 只强制一次；提醒的 `source.kind='study-mode'` 被网关严格过滤，不出现在聊天记录。
- 该版本用于验证「未弄懂不结束」的强制路径，后续 1.4.4 根据实际体验调整。

### 1.4.3 — 课程工作区

- App 新增课程管理：每门课程有名称、工作区、评分规则；支持新建、编辑、删除（删除只删 App 记录，不删工作区目录或会话）。
- 进入课程前将评分规则写入 `<workspace>/.dsh-study/rubric.md`，再创建学习模式会话；ChatPage 标题与工作区标签同步。
- study policy 增加「存在 rubric 时先读取，并按课程分值表与范围评分」；允许只读 `.dsh-study/`，仍禁止 shell、web 与写文件。
- 课程记录存 SharedPreferences；工作区不可写时提示并退回通用规则。

### 1.4.4 — 学习模式改为模型判断

- 移除 `agent/turn-stopping` 的强制 `study_ask` 注入；保留 pending 问题、同轮不可自判、先 judge 再换小问题等工具级门控。
- study policy 改为：由模型判断何时检验；纯元问题/解释请求直接回答；只有学习者刚作答/证明且能指出最小缺口时才追问。
- App 文案改为「需要检验时才会追问」；`study-grading` 技能改为条件式追问。
- 特别版同步重建，Open Design 仍为 `deepseek-v4.1-flash-eco`。

### 1.4.5 — 会话生命周期修复

- 定位五项独立缺口：会话级 `modelSelection` 持久化、冻结宿主假 `RUNNING`、WebSocket 无应用层心跳、非聊天页无运行时监管、升级静默保留旧网关/接管孤儿宿主。
- 网关 `models.configure` 后迁移存活会话的模型；`session.prompt` 前按 model epoch 校验并兜底迁移冷会话。
- 客户端增加 45 秒入站帧判定、回前台 `sys.ping`、新连接强制 `session.follow(force:true)`。
- Kotlin 接管/启动拒绝 `T/Z` 状态进程；`restartIfUnresponsive()` 以 loopback TLS 握手判断宿主是否可服务；运行时升级前清理孤儿宿主并覆盖旧网关。
- 本机模式增加 15 秒全局监管；所有「重启本机 DSH」入口统一走 `startLocalMode()` 并校验真实状态。

### 1.5.0 — 本地 GGUF 推理

- 将 llama.cpp 官方 Android 推理核心移植进 `packages/dsh_model_runtime`，替换自研 JNI；新增多轮前缀回放接口。
- 预编译 `libdsh_llama.so`（arm64 9.6 MB / x86_64 10.2 MB，16KB 对齐）；推理运行在独立 `:inference` 进程。
- 新增 `LocalModelServer`，在 App 内提供 `http://127.0.0.1:18321/v1` 的 OpenAI 兼容端点（`/v1/models`、`/v1/chat/completions`，SSE/非流式、串行、惰性加载）。
- 新增 `dsh-local` 预设与 `lfm25-1.2b-instruct`（LFM2.5-1.2B-Instruct-Q4_K_M，约 731 MB）。
- 修复 release 构建 R8 混淆 Gson DTO 导致的 `/v1/models` 500 问题，加入 `consumer-rules.pro`。

### 1.5.1 — 特别版本地模型

- 特别版模型页新增「本地模型（内置推理）」分组，显示已下载/下载中/未下载/下载失败，仅就绪模型可选。
- Native `applySpecialEditionLocalModel` 将 `127.0.0.1:18321/v1` 写成 `local` provider 覆盖层；启动时检测到本地配置则保留选择，不再重置回 Open Design。
- loopback 空 Key 写入固定哑键 `dsh-local`，避免 `MISSING_CREDENTIAL`；外部端点仍按原逻辑撤销旧凭据。
- 已知限制：本地模型受 731 MB 下载与 CPU 推理限制；切换本地模型会重启 Host，执行中的回合会中断，但会话历史保留。

### 1.6.0 — 本地纯聊天模式

- 修复 `LocalModelServer` 在 `generation.done` 后未结束响应的问题；每次生成使用独立 job 流，增加 180 s 空闲超时、4 MB 请求体上限，`/v1/models` 不再排在生成请求后。
- `DshModelRuntime.generate` 完整透传 `messages`、`systemPrompt`、`topK/topP`；原生按 `messages` 前缀回放。
- 新增「本地纯聊天」Agent preset：不挂工具、AGENTS.md、plan/delegation/web/compaction；`dsh-local-tool-gate` 拒绝全局遗留工具。
- 本地模型强制 `contextWindow=4096`、`maxTokens=512`、`vision=false`；本地端点返回 completion tokens 与估算 prompt tokens。
- 本地聊天服务端按 token 预算保留 system + 最近轮次；超长最新用户消息返回 400，避免静默截断。

### 1.6.1 — 用量、延迟工具与会话编排

- 设置 → 核心新增「用量统计」：今天/7 天/30 天/全部 token、输入/输出/缓存命中、按小时/按天趋势、按模型分组、最近会话；网关新增 `usage.headline` / `usage.summary`，增量索引按 6 秒预算分片。
- 价格目录覆盖 222 个模型 / 28 家官方供应商（CNY/1M）；DeepSeek 按谷价，中转站/订阅制/免费网关不标价。
- 本地纯聊天修复：Agent Teams 对 `local-chat` 跳过 Team Lead；`working-directory` 对 `local-chat` 返回空上下文；新会话自动使用 `local-chat`。
- P0 模型指导层：read/write/edit/bash/glob/grep 文案升级，压缩检查点补充安全指令逐字保留、对话语言、尾部互不可见。
- P1 延迟工具：20 个低频工具 `deferLoading`，新增 `tool_search` / `tool_call`；请求工具 schema 从 44 个降至 24 个，约减少 4,666 token/请求。
- P2 会话工具：7 个 `session_*` 工具（list/read/create/fork/send/wait/interrupt），全部 deferred；cwd 严格同 workspace。
- workflow 增加 `result_schema`、run record、`workflow_resume` 与 journal replay；最终构建 2026112612 / runtime android-88。

### 1.7.0 — KaTeX、重连与尝试缓存

- KaTeX：接入 `smart_latex 2.1.0`，支持行内/块级公式、货币/转义、代码围栏、非法 TeX 回退；聊天/技能/插件/插件市场四处 Markdown 统一接入；流式阶段即时渲染已闭合公式；补齐 KaTeX 与字体许可。
- 退出码 75：启动时最多等待 5 秒接管已就绪 Host；否则扫描 `/proc` 清理 stale `host.lock` 并重试一次。
- 重连订阅：任何进入 `connected` 的转换都强制 `session.follow(force:true)`；prompt ack 后再补一次，修复冷会话「已发送但不生效」。
- 尝试缓存：流式期间保存当前 attempt 的 reasoning/正文，新 attempt 或错误结束时显示「上次尝试未完成」卡片；与已完成消息做前缀去重。
- 2026-11-28 模块调整：本地模型模块暂时移出 App 构建，`packages/dsh_model_runtime` 保留；1.8.0 不包含 18321 端点、`dsh-local` 或本地纯聊天 preset；旧 1.6.1/2612 APK 仍含。

### 1.7.1 — 安全 P0

- 依据 2026-11-30 静态审计修复三个 P0 项，不改变模型、提示词或正常工具语义。
- Android 非完全访问模式 `bash` fail-closed：`SANDBOX_UNAVAILABLE`，只读/工作区可写/自主模式下 bash 与后台 job 均拒绝；完全访问保持原行为。
- Key 移出明文路径：`SecretStore.kt` 使用 Android Keystore AES-256-GCM，旧明文自动迁移；Keystore 失败 fail-closed。
- 读路径 denylist：`shared_prefs/`、`/proc/*/environ`、`local-connect.json`、`.device*.json`、`dsh_runtime.xml`；`read` / `read_image` / `list` 拒绝，`glob`/`grep` 在启动 ripgrep 前检查同一列表。
- `web_fetch` 在非完全访问模式下必须经 App 审批；查询串脱敏；拒绝 loopback/private/link-local 字面地址。
- 权限文案改为真实语义：「工作区可写」「自主模式」「完全访问」；新增 Android 无 shell 沙箱警示。
- 新增 `ApprovalHost` 修复审批栏不显示；审批默认超时 25 秒，低于 web_fetch 30 秒工具预算。

### 1.7.2 — 后台恢复与稳定性

- 尝试缓存改为 per-session `chat_attempt_cache_v2`，旧 v1 自动迁移，写入时清理 24 小时外槽位；落盘节流 1 s → 500 ms。
- `DshRuntimeService.onDestroy` 的 stop 移到后台线程，避免首启解压期间主线程 ANR。
- 本机模式只保留一个前台服务，移除第二条通知与 WiFi/WakeLock 常驻。
- `ApprovalHost` 改为队列，并发审批显示「还有 N 个」，提交失败回队首。
- 用量统计：deadline 截断的会话不写 `updatedAt`，保持 `complete:false` 并继续续扫。
- 释放 `HtmlPreviewActivity` WebView；logs/CodeGraph 信息移出主线程；`host.log` 按字节读尾部 256 KB。
- 网关 `toolCalls` 用后删除并限制 2048 条；上传/下载 5 分钟 TTL；图片上传去掉 base64 往返。
- 修复旧 profile `pnpm-lock.yaml` 损坏：恢复 ip-codec integrity，按当前 `gateway.tgz` 重写 gateway 条目。

### 1.7.3 — 流式渲染与交互

- 流式文本不含数学分隔符时直接走 `Text`；超过 12,000 字符降级为纯文本；已提交消息使用 `_MemoMarkdownBody` 缓存解析结果。
- 离开仍在运行的会话时不再立即 `session.unfollow`，`turn/end` 仍可发出「任务已完成」通知。
- WebSocket 背压：终端帧在 `bufferedAmount > 2 MB` 时丢弃；总缓冲超过 8 MB 关闭连接，客户端重连并 resync。
- 模型、权限、预设、学习、插话/排队、上下文用量 chip 与复制按钮增加 `Semantics`，点击区提升到 32–36 dp。

### 1.7.4 — 长消息、天翼AI 与 Key 切换

- 长消息分段：超过 6,000 字符的助手消息按安全边界切分（围栏代码块、列表、引用、表格、缩进块、HTML 前不切）；`ListView` 只布局可见段，复制仍复制全文。
- 天翼AI / 星辰预设 `teleai`：`https://api-maas.teleai.com.cn/v1`，OpenAI Chat Completions，示例 `Xing4.1-Preview`、`TeleChat3-438B-A24B`、`Xing4.0-29B-A4B`、`Xing4.0-29B-Intent`，默认关闭 Vision。
- 天翼AI compat：注入 `supportsDeveloperRole=false`、`supportsStore=false`、`supportsReasoningEffort=false`、`thinkingFormat=qwen`，修复 `developer` role 400。
- Key 切换 401 修复：重启分支清理 `DSH_MODEL_API_KEY` / `DEEPSEEK_API_KEY` 托管值；不重启分支自愈「托管值 ≠ 启动环境」；撤销 Key 强制重启；原生启动对账清理托管副本。
- Key 状态缓存键改为 `preset|api|baseURL`；聊天错误栏识别 401 / authentication_error / invalid api key，显示中文提示与「模型服务」入口。

### 1.8.0 — MAKERY 更名

- 应用名从 DSHM / DSH Mobile 更名为 **MAKERY**，定位「你的手机 Agent 创作间」。
- 文档术语同步：公开文档统一使用「名称」，历史资料中的「品牌」均指产品名称。
- 启动器 `MAKERY` / `MAKERY 特别版`；首页粒子字、About、抽屉页脚、通知渠道、运行时状态与错误文案统一；About 保留「基于 DSH 内核深度改造」与内核版本署名。
- 包名 `com.dshmobile.dsh_mobile`（特别版 `.special`）与数据/会话目录不变；覆盖安装保留数据；构建产物前缀改为 `makery-*`。
- 网关与运行时未改，仍为 `0.1.54` / `dsh-0.2.2-rc.1-android-96`。
- x64 `zcode_test` 验证 `application-label=MAKERY`、versionCode `2026120108`、首页粒子字正常；arm64 已构建，真机待验。

---

## 3. 跨版本主题

| 主题 | 主要变化 |
|---|---|
| 会话与工作区 | 1.3.2 宿主接管 → 1.3.3 派生副本 → 1.3.4 工作区/置顶/归档/HTML 预览 → 1.4.5 会话生命周期五缺口 → 1.7.0 强制 follow/尝试缓存 → 1.7.2 缓存加固 |
| 插件与扩展 | 1.3.0 CodeGraph；1.6.1 延迟工具/会话工具；1.7.1 插件仍视为受信任代码（隔离未完成） |
| 学习模式 | 1.4.0 模式/多图 → 1.4.2 硬门控 → 1.4.3 课程 rubric → 1.4.4 模型判断 |
| 模型服务 | 1.3.3 51 预设/Key 生命周期 → 1.5.x 本地 GGUF → 1.6.0 本地纯聊天 → 1.7.4 天翼AI/Key 切换修复 → 1.8.0 本地模型暂停 |
| 稳定性 | 1.3.2 宿主所有权 → 1.4.5 五项修复 → 1.7.0 重连/尝试缓存 → 1.7.2 前台服务/审批队列/锁文件修复 → 1.7.3 背压 |
| 安全 | 1.7.1 shell fail-closed、Key Keystore、读路径 denylist、web_fetch 审批；P1/P2 仍未完成 |
| Agent 体验 | 1.6.1 P0 工具文案/压缩指引、P1 延迟工具、P2 会话工具、workflow journal；请求工具 schema 44 → 24 |
| UI/名称 | 1.3.4 Allo/寒蝉字体；1.7.0 KaTeX；1.7.3 流式/无障碍；1.7.4 长消息分段；1.8.0 MAKERY |

---

## 4. 当前状态与升级注意

- 当前基线：App `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `dsh-0.2.2-rc.1-android-96`。
- 验证：Flutter `136/136`、网关 `114/114`、`dsh_model_runtime` `21/21`（模块保留但不参与 App 构建）；Flutter analyze 0 errors（4 条既有 info）。
- 真机：绝大多数功能在 x64 `zcode_test`（API 35）验证；arm64 已构建，vivo 真机未系统验收。
- 本地模型：2026-11-28 起暂时移出 App 构建；当前 1.8.0 不包含 18321 端点、`dsh-local` 与本地纯聊天 preset。
- 特别版：最新停在 `1.5.1 / build 2026112405 / gateway 0.1.46 / runtime android-74`；内置 Key 可提取，仅限自用/小范围分发。
- 安全：1.7.1 已修复审计 P0；P1/P2（运行期总预算、子会话权限继承、独立 runtime 进程/turn 续跑、插件隔离）未完成。
- 兼容性：包名与数据目录未变，1.3.x 之后的覆盖安装保留会话、工作区与模型配置；跨大版本升级建议保留 `dist` 中对应源码包与 SHA-256。

---

## 5. 相关文档

- 逐构建原始记录：`CHANGELOG.md`
- 当前交接状态：`PROJECT-STATE.md`
- 1.0.0–1.3.1 版本索引：`docs/VERSION-HISTORY.md`
- 工程专题索引：`topic-index.md`
- 安全审计与修复状态：`security/agent-audit-20261130/STATUS.md`
