# MAKERY — 项目交接状态

> 新会话先读这份。最后更新：2026-12-01。
>
> **本地模型模块暂时移除（2026-11-28）**：`packages/dsh_model_runtime` 目录保留，但 App 不再依赖它，也不参与 APK 编译；App 中不再启动 `LocalModelServer`、不再注册 `dsh-local` 预设、不再暴露本地模型设置页/特别版本地 GGUF 分组/18321 端点。待温度控制等体验完善后再重新接入。此前构建的 1.6.1/2612 APK 仍含旧集成，下一次构建才会生效。

## 1. 一句话

Android 单 APK 内置真实 DSH Host `0.2.2-rc.1`：Flutter UI、Node 24、bash/git/rg/Python/pnpm、PTY、sharp/LibreOffice WASM、Cordis 插件、本机模型服务配置。默认本机运行，远程模式关闭；内置 llama.cpp 本地 GGUF 推理已暂时移除。

## 2. 当前产物

| 项目 | 值 |
|---|---|
| 工程 | `G:\dsh-harness-mobile-work`（必须保持 ASCII 路径） |
| 当前构建（x64 已验证） | app `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `dsh-0.2.2-rc.1-android-96` |
| x64 APK | `dist/makery-standard-v1.8.0-build2026120108-x64.apk` |
| x64 SHA-256 | `485d65adb15055d9a13966ca10aa9163e07a62ada9315e5aa4721b2d410012e4` |
| arm64 APK | `dist/makery-standard-v1.8.0-build2026120108-arm64.apk` |
| arm64 SHA-256 | `953f10692c3c9c249dd29d6418323f34bea978e44ff1a038e46656ea15a37e5d`（真机待验） |
| 特别版 APK | `dist/dsh-mobile-special-v1.5.1-build2026112405-arm64.apk`（未随 1.8.x 重建；内置密钥可提取，不要公开发布） |
| 特别版 SHA-256 | `0d08efd9202d9f497f99193ea5da943c5854a79ccd2afac3042e559f6b49705c` |
| 源码包 | `dist/makery-source-v1.8.0-build2026120108.zip` |
| 源码包 SHA-256 | 见同名 `.sha256`（源码包包含本文件，避免自引用哈希） |
| 网关 | `@local/dsh-mobile-gateway 0.1.54` |
| 运行时标记 | `dsh-0.2.2-rc.1-android-96` |
| 包名 | `com.dshmobile.dsh_mobile` |
| ABI | arm64-v8a；x86_64 仅用于本机模拟器测试 |

打包产物都不要覆盖旧的 `ai.deepseek.dsh.mobile` 包。

> **当前构建状态（2026-12-01）**：app `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `android-96`。品牌从 DSHM / DSH Mobile 更名为 **MAKERY**（你的手机 Agent 创作间）：启动器、首页粒子字、About、抽屉页脚、通知渠道、运行时状态与错误文案统一为 MAKERY / 本机 Agent；About 保留「基于 DSH 内核深度改造」与内核版本署名。包名 `com.dshmobile.dsh_mobile`（特别版 `.special`）与数据/会话目录不变，覆盖安装保留数据；构建产物前缀改为 `makery-*`。0105 的「切换已保存 Key 仍 401」修复与 0106 的 P2/P1 仍在：重启分支清托管凭据、启动环境自愈与启动对账、撤销 Key 强制重启、Key 状态按 `preset|api|baseURL` 隔离、401 中文提示。x64 `zcode_test` 安装 0108 后首页 MAKERY 粒子字正常，运行时未重新解压；arm64 已构建，真机待验。1.7.4 的长消息分段渲染、天翼AI 预设与 developer-role compat 仍在。

## 3. 最近验证

- Flutter analyze：仅 4 条既有 info（`chat_page.dart` / `terminal_page.dart` 的 `curly_braces_in_flow_control_structures`），0 errors
- Flutter tests：136/136
- 网关 tests：114/114（新增「已保存 Key 生效时清理托管值」与「撤销启动环境 Key 强制重启」用例）
- `dsh_model_runtime` 模块 tests：21/21（模块保留，但已不再参与 App 构建）
- 2026-12-01 build 2026120108（MAKERY 品牌更名；x64 已验证 / arm64 已构建）：
  - 启动器 `application-label` 为 `MAKERY`，versionCode=`2026120108` / versionName=`1.8.0`；包名不变，覆盖安装保留数据与工作区。
  - Dart/Kotlin 品牌串统一：首页粒子字 `MAKERY`、顶部「本机 Agent」、副标题「把任务交给 Agent」、About/抽屉页脚/通知渠道/运行时状态；About 新增「你的手机 Agent 创作间 · 基于 DSH 内核深度改造」，内核引擎行显示 `DSH 0.2.2-rc.1`。
  - 查重：App Store 仅 `Makery: Pattern Companion`（手工图样）；GitHub 104 个 makery 仓库中仅 ComfyUI 前端与 macOS 会话小应用，均非手机 Agent；npm 为测试工厂/CMS 包。Google Play 页面在本机网络下超时，未直接检索。
  - x64 `zcode_test` 安装后首页截图确认 MAKERY 粒子字，运行时保持 `android-96`、网关 `0.1.54`（未重新解压）。
  - 产物：x64 `485d65ad…12e4`、arm64 `953f1069…7e5d`（真机待验）、source 见上表；artifacts 前缀改为 `makery-*`。
- 2026-12-01 build 2026120106（x64 已验证 / arm64 已构建）：
  - P2 加固：`ModelSettingsPage` 的 Key 状态缓存键从 Base URL 改为 `preset|api|baseURL`；同一 URL 下切换协议/预设不再沿用上一个槽位的 `hasKey/active`，保存前按完整槽位强制复核。
  - P1 体验：聊天错误栏识别 `401 / Authentication Fails / authentication_error / invalid api key`，显示「API Key 无效或与当前供应商不匹配，请到「模型服务」重新选择/填写 Key」并露出「模型服务」入口。
  - x64 `zcode_test`：安装后 versionCode=`2026120106`，运行时保持 `android-96`、网关 `0.1.54`（未重新解压），首页正常。P2/401 提示为 UI 逻辑，未做专项点击回归；网关/运行时未改动。
  - 产物：x64 `4211d683…228f`、arm64 `45ee2497…ec52`（真机待验）、source 见上表。
- 2026-12-01 build 2026120105（x64 已验证 / arm64 已构建）：
  - 现象：切到以前保存过 Key 的模型供应商，页面显示「已保存（尾号 …）」，实际请求返回 `401 Authentication Fails ... is invalid`，必须重新填一次 Key。
  - 根因：`credentials-local` 的托管文件优先于启动环境；网关热应用 Key 写入 `.credentials.yaml` 后，切到另一家「已保存 Key」供应商走重启分支时未清理托管值，重启后原生注入的新 Key 被旧 Key 覆盖；原生又按启动环境指纹标记「生效」，导致 UI 显示已保存、再次留空保存也不会修正。
  - 修复：重启分支先清空两个托管 ref；不重启分支比较托管值与启动环境并自愈；撤销 Key 在启动环境仍有值时返回 `requiresRestart`（App 保存路径同步重启）；原生注入 `DSH_MOBILE_MODEL_KEY_STATE=env|none`、`DSH_MOBILE_SEARCH_KEY_STATE=env`，网关启动时按标记清理托管副本；模型页 Key 提示在未生效时显示「保存后重启生效」。
  - x64 `zcode_test`（mock 回显实际 Authorization 尾号）：热应用 A 后请求 `AUTH-TAIL=AAA111`；切到已保存 B 触发重启后 `.credentials.yaml` 的 `refs={}`、重启请求 `BBB222`；伪造「托管 A + 启动环境 B + active」自愈后请求 `BBB222`；断连保存后重启的启动对账清空托管 A，请求 `BBB222`；撤销 Key 后强制重启，请求未发出并返回明确的 `MISSING_CREDENTIAL`。
  - 产物：x64 `1239c71e…f71f`、arm64 `d06b0f68…8a79`（真机待验）、source `999ec84c…4ade`。
- 2026-12-01 build 2026120104（x64 已验证 / arm64 已构建）：
  - 现象：天翼AI 首个请求返回 `400 invalid_parameter_error`，`developer is not one of ['system','assistant','user','tool','function']`；App 自动续跑随后显示「上一步执行被中断了」。
  - 根因：pi-ai 在 reasoning 模型且 `compat.supportsDeveloperRole` 为真时，把系统指令写成 `developer` role；TeleAI 统一网关不接受该 role。
  - 修复：对 `api-maas.teleai.com.cn` 注入 `supportsDeveloperRole=false`、`supportsStore=false`、`supportsReasoningEffort=false`、`thinkingFormat=qwen`；原生 `writeModelConfig` 与网关 `models.configure` 同时写入，现有配置无需重填 Key。
  - x64 `zcode_test`：安装 0104 后运行时重新解压为 `android-95`、网关 `0.1.53`；保存 TeleAI 配置后 `model-config.yml` 可见四个 compat 字段，Vision 关闭。
  - 真实 TeleAI Key 未提供，未做完整回复；网关 112/112、Kotlin 编译、Flutter 136/136 通过。
- 2026-12-01 build 2026120103（x64 已验证 / arm64 已构建）：
  - 新增 `teleai` 预设（国内直连）：Base URL `https://api-maas.teleai.com.cn/v1`，OpenAI Chat Completions；示例模型 `Xing4.1-Preview`、`TeleChat3-438B-A24B`、`Xing4.0-29B-A4B`、`Xing4.0-29B-Intent`。
  - `ModelProviderPreset` 新增可选 `vision` 字段；天翼AI 纯文本模型默认关闭 Vision，选择预设时同步。
  - x64 `zcode_test`：设置 → 模型服务 → 搜索 `teleai`，出现「天翼AI / 星辰」；Base URL 正确、协议为 OpenAI Chat Completions、Vision 开关关闭、四个示例模型可见。
  - 端点探测：`/v1/chat/completions`、`/v1/models`、`/v1/messages` 均存在；无效 Key 返回 `401 协议入口 API Key 无效`，说明 Bearer 鉴权路径正确。未提供真实 Key，未做完整模型回复。
- 2026-11-26 用量统计价格目录（源码状态；工作区已被并发会话推进到 build 2026112605 / gateway 0.1.49 / runtime android-80，价格目录修正尚未打包）：
  - `pricing-catalog.ts` 收录 222 个模型 / 28 家官方供应商（CNY/1M；USD 行按 6.678179 折算），覆盖 OpenAI GPT、Anthropic Claude、Google Gemini、xAI、Mistral、DeepSeek、阿里/月之暗面/智谱/字节/腾讯/MiniMax/百度/小米/阶跃/商汤/讯飞/零一/百川/蚂蚁/NVIDIA/Meta 等；模型 ID 去标点归一化匹配。
  - DeepSeek 官方 `deepseek-flash`（V4.1-Flash-1017）用谷价（cache 0.0200 / miss 1.0017 / output 4.0069，高峰约翻倍）；`deepseek-v4-pro` 0.1469 / 4.4076 / 13.2228；旧 `deepseek-v4-flash` 按当前 Flash 价；本地 GGUF 0。
  - 中转站（Open Design/OpenRouter/SiliconFlow/302.AI 等）、订阅制 coding plan 与免费网关 Agnes 不标价；用量显示「未定价」，不计入成本总额。
  - 面板 footer：「按官方刊例价估算、不含套餐折扣；DeepSeek 按谷价，高峰约翻倍；中转站/免费网关不计价」。
  - 已知限制：DeepSeek 峰谷价未按调用时刻细分（统一按谷价，高峰会低估约一半）；CSV 中部分 USD/CNY/备注可能不一致（如 ERNIE、DeepSeek V4 Flash 缓存价），已按官方页面校正关键项；中转站/免费网关账单与估算无关。
  - 2605 APK 内仍是旧的 DeepSeek 峰值价表且无 `deepseek-v4-pro`，需在并发会话收尾后重建。
- 2026-11-25 设置 → 用量统计（build 2026112503 / gateway 0.1.48 / runtime android-77）：
  - 网关 `usage.headline` 直接汇总会话摘要的 `tokenUsage`，设置页副标题显示「累计 212 tokens」；`usage.summary` 读取会话日志折叠出日/小时/模型桶，缓存写入 `$DSH_HOME/.dsh/mobile-gateway/usage-index.json`。
  - 折叠覆盖 `assistant/message`、`compaction/summary` 的 usage，`request/header` 的 provider/model；fork 会话跳过 `session/end-seed { inherited: true }` 之前的继承前缀；子代理计入并标记；首次冷扫描按 6s 预算分片，App 自动续扫。
  - x64 `zcode_test` 实测：设置行副标题正确；页面显示 212 tokens（输入 178 / 输出 34 / 缓存 0%）、7 天与 30 天柱状趋势、按模型 100% 本地、最近会话 212 tokens；今天切换为按小时图；下拉刷新后数值不重复、更新时间前移；footer 显示「仅统计提供商上报的 token」「价格表尚未配置」和已统计会话数。
  - 成本：价格表已在 2026-11-26 填入，见下一条；未定价模型仍不会显示虚构金额。
  - 已知限制：旧会话/无 usage 会话显示 0；本地 GGUF 只有输出与估算输入，缓存为 0；会话明细为纯展示，不跳转。
- 2026-11-24 特别版本地模型（build 2026112404 / gateway 0.1.46 / runtime android-74）：
  - 问题：特别版固定 Open Design + Agnes，模型页无法选择已下载的本地 GGUF；且 App 每次启动 `applySpecialEdition` 会重置回内置默认，用户选择无法保留。
  - 模型页新增「本地模型（内置推理）」分组（状态/仅就绪可选/下载管理入口）；Native `applySpecialEditionLocalModel` 写 `http://127.0.0.1:18321/v1` 覆盖层；`applySpecialEdition` 检测到本地 config 时保留，不再重置。
  - 凭据：loopback 空 Key 写入哑键 `dsh-local`（网关 0.1.46 + 原生），避免 `MISSING_CREDENTIAL`；外部端点仍撤销旧凭据。
  - x64 特别版 `zcode_test`：模型页显示本地列表与状态；选中就绪模型保存后 `model-config.yml` 为 local/18321；DSH 目录显示「内置本地 GGUF」；force-stop 重启后选择仍保留；旧会话自动迁移到本地模型；请求到达本地端点并返回 GGUF 加载错误（占位文件，非凭据错误）；切回 Open Design 正常。
  - 仍未做：真实 GGUF 下载后的本地生成、arm64 真机验收；本地服务在端口被旧进程占用时不会自动重试（需重启 App）。
- 2026-11-24 内置本地 GGUF 推理（build 2026112402 / gateway 0.1.45 / runtime android-73）：
  - `packages/dsh_model_runtime` 移植 llama.cpp 官方 Android 推理核心，预编译 `libdsh_llama.so`（arm64 9.6MB / x86_64 10.2MB，16KB 对齐）；新增 `nativeResetConversation` / `nativeProcessAssistantMessage` 支持多轮前缀回放，推理跑在独立 `:inference` 进程。
  - `LocalModelServer` 在 App 内提供 `http://127.0.0.1:18321/v1`（`/v1/models`、`/v1/chat/completions`，SSE/非流式、串行）；模型预设新增 `dsh-local`「内置本地 GGUF」，模型 `lfm25-1.2b-instruct`（ModelScope，约 731MB）。
  - 发布构建问题：release APK 中 R8 混淆导致 Gson 解析目录失败（`Abstract classes can't be instantiated! Class name: jm`）。已加 `consumer-rules.pro` 保留 `com.dshmobile.modelruntime.**` 与注解；x64 release 复测 `/v1/models` 返回 `{"object":"list","data":[]}`（未下载模型）。
  - 验证：`dsh_model_runtime` analyze 0、`flutter test` 18/18；`compileDebugKotlin` 通过；三份 APK 均含 `libdsh_llama.so`/`assets/model_catalog.json`，dex 中 `CatalogParser` 未被混淆；1.5.0 下旧会话、配对与本机 DSH 连接正常。
  - 仍未做：真机下载 731MB 模型后的实际生成（本地引擎只验证了服务与目录）、arm64 真机验收、`topK/topP/systemPrompt` 是否被本地端点透传。
- 2026-11-23 会话坏死修复（build 2026112302 / gateway 0.1.45 / runtime android-73）：
  - 根因不是单点：①旧会话持久化 `modelSelection`，换模型/换 provider 后模型被移除，每轮 `UNKNOWN_MODEL`；②冻结宿主仍持有端口与锁，`start()` 误判 `RUNNING`；③WebSocket 没有应用层心跳，假连接永远“已在线”；④非聊天页没有运行时监管；⑤运行时升级可能静默保留旧网关或接管孤儿宿主，导致修复“装了不生效”。
  - 网关：`models.configure` 后迁移存活会话，`session.prompt` 前按 model epoch 校验并兜底迁移冷会话；`session.selectModel` 记录校验状态。
  - App：WebSocket 45 秒无 pong 判定假连接；每次新连接强制重订阅；回前台 `sys.ping` 探活；本机模式 15 秒全局监管；`SESSION_BUSY/CORRUPT` 提供「重启本机」；模型错误显示「模型服务」。
  - Android：接管/启动拒绝 T/Z 进程；`restartIfUnresponsive` 用 loopback TLS 握手探活；运行时升级先结束孤儿宿主，并用 APK 内置网关覆盖旧 package。
  - x64 `zcode_test` 实测：android-71→android-73 升级后设备内网关确认为 0.1.45，会话/配对保留；旧会话换模型自动迁移并回复 `ONLINE-TWO`；首页 `kill -9` 宿主约 15s 自动重启；`SIGSTOP` 冻结在首页约 105s 自动重建、聊天页回前台路径约 7s；`am force-stop` 后重启并继续会话；App 内发送 `hello` 正常回复。
  - 仍未做：arm64 真机（vivo）验收；`SESSION_BUSY` 按钮未构造真实忙锁场景；模型迁移只覆盖同一个 `local` provider 被替换的情况（跨 provider 可用同一逻辑，未单独造数）。
- 2026-11-20 DSHM 字标改用 Allo（build 2026112009 / gateway 0.1.37 / runtime android-64）：
  - `particle_wordmark.dart` 的 `fontFamily: 'serif'` 改为 Allo ROND 100、w600、tracking -2%；TextPainter 与降级 Text 同步，首页 DSHM 粒子直接采样 Allo。
  - x64 `zcode_skills` 安装 build 2009，确认字标为 Allo，首页/设置/关于/许可/技能 Markdown 正常；1.3× 字体缩放首页无溢出；x64/arm64 APK 均含四字重与寒蝉。
  - 构建：`app/android/gradle.properties` 关闭 `kotlin.incremental`，规避 pub cache（C:）与工程（G:）跨盘导致的 Kotlin 2.3 增量缓存错误。
- 2026-11-20 App 字体替换（build 2026112008 / gateway 0.1.37 / runtime android-64）：
  - `pubspec.yaml` 新增 `Allo`（400/500/600/700，ROND 100、opsz 14 静态实例）与 `ChillRound`（寒蝉全圆体 v3.0）两个 family；字体与 OFL 许可随 APK 打包。
  - `ThemeData` 使用 `fontFamily: Allo` + `fontFamilyFallback: ['ChillRound']`；AppBar、输入框 hint/label、SnackBar、聊天/技能/插件 Markdown 显式接入；代码/终端保留 `monospace` 并补中文 fallback。
  - 关于页新增「开源许可」，通过 `LicenseRegistry` 注册 Allo/寒蝉；x64 `zcode_skills` 实测首页、抽屉、设置、关于/许可、会话/聊天、技能详情 Markdown 与代码块；1.3× 字体缩放首页无溢出；APK `FontManifest.json` 确认四字重与寒蝉。arm64 已构建，未上真机。
  - 已知例外：`DSHM` 粒子字标仍用 serif；WebView/`DshWebActivity` 原生标题栏和 dsoffice 不在本次 Flutter 主题范围。
- 2026-11-20 会话工作区/置顶归档 + HTML 网页预览（build 2026112007 / gateway 0.1.37 / runtime android-64）：
  - 网关新增 `workspace.list`、`workspace.pinSession/unpinSession/archiveSession/unarchiveSession/rename/delete`；列表读 Host `workspaceRegistry`，写入走 `workspaceController`；`workspace/session-active` 映射为 `SESSION_ACTIVE`；`file.stat` 返回会话 `workspaceRoot`。
  - App 会话列表按 Workspace 分组，Host 无记录时用 `cwd` 匹配 App 工作区，仍无归属显示「未分组」；行内 `...` / 长按提供置顶、重命名、归档、分叉、复制 Session ID；默认排除已归档，新增「已归档」过滤；归档运行中会话前提示并透传 `stopActivity`；抽屉历史显示工作区且排除归档。
  - 新增 `HtmlPreviewActivity`：`.html/.htm/.xhtml` 由原生 WebView 渲染；主文档按 UTF-8 读取后以 `loadDataWithBaseURL` 载入，相对 CSS/JS/图片经自定义 `https://dsh-preview.local` 拦截为工作区 canonical 文件；禁用 file/content 访问与 JS 桥，注入 CSP，外链交系统浏览器；失败回退纯文本。
  - x64 `zcode_test` 实测：默认工作区/ProjectAi/dsh 三组正确分组；置顶图标与排序生效，归档后从默认列表消失并可恢复；归档菜单不再显示置顶；`test.html` 渲染出 CSS 背景、SVG 图片和 `script.js` 改写后的 `HTML PREVIEW JS OK`；点击 HTML 内 `https://example.com` 打开 Chrome；抽屉版本显示 1.3.4 (2026112007)。
  - 说明：DSH `0.2.2-rc.1` 无删除会话 API，本版本以归档替代；删除工作区入口仍未在手机 UI 暴露。
- 2026-11-20 模型配置保存/Key 生命周期修复 + 51 预设（build 2026112004 / gateway 0.1.36 / runtime android-63）：
  - Base URL 统一 `URI` 规范化（scheme/host 小写、去默认端口、去尾斜杠与 `/chat/completions` 等后缀），Dart/网关/Kotlin 使用同一规则；旧槽位读取时自动迁移到新槽位。
  - 只有显式「清除已保存 Key」才删除槽位；没填且槽位无 Key 时只 hot unset 旧凭据，不再隐式删除。显式清除重启一次。
  - 原生启动时记录 `env_model_key_fp` / `env_search_key_fp`，热应用成功后 `markModelKeyActive` 记录；留空 Key 或只改模型不再重启（x64 实测 Host PID 不变）。
  - prefs 作为事实源，覆盖层写入失败不再让整次保存失败；`refreshModelConfigOverlay` 在每次启动时从 prefs 重建。
  - 探测失败保留旧列表；URL 真正变化才清模型；host 变化清空 Key 输入；显示名仅 custom 使用；保存只写对话模型；断连重置记为 pending；删除「保留 Key」。
  - 聊天页错误判定收窄到明确模型错误码并保留「继续」；选择器在会话模型缺失时不再跳到无关模型。
  - 私网/回环免 Key；Vision 仅为当前默认模型声明图片输入；原生补长度校验；探测重定向仅同源；Key 输入 1200ms 防抖；新增「清理其他端点的 Key」；删除 `model_discovery.dart` / `keyFingerprint`。
  - 预设 15→51（国内 19 / 国际 18 / 本地 5 / 中转 9），搜索 + 分组筛选，默认项按 id 固定 `open-design`。
  - x64 `zcode_test` 实测：51 条预设/分组搜索正常；首次保存不重启；留空 Key 保存不重启；显式清 Key 只重启一次，槽位与全局 Key 均删除；恢复默认对话框只有「取消 / 恢复默认（清除全部）」；重新解压运行时后网关为 0.1.36。
- 2026-11-20 旧会话抢救（build 2026112003 / gateway 0.1.35 / runtime android-62）：
  - 网关新增 `session.fork`（operator），调用 DSH `sessionController.fork`：只读 `sessionQuery`，从最后一个完整回合派生新会话，保留 cwd/Agent preset，原日志不动。
  - App 降级横幅显示真实 `错误码：消息`，新增「修复副本」按钮与会话菜单「修复会话（派生副本）」；会话菜单改为可滚动；派生成功直接打开新会话。
  - x64 `zcode_test`：对真实会话执行 `session.fork` 成功（新 id `session-f592…`），新会话 `session.follow` 收到 36 项快照、`session.history` 114 事件；菜单滚动后修复入口可见。
  - 网关 87/87、typecheck、Flutter analyze 0、tests 90/90。
- 2026-11-20 划掉后台后会话恢复（build 2026112002 / gateway 0.1.34 / runtime android-61）：
  - 网关：`local-connect.json` v2（`pid/bootId/hostToken/startedAt/ready`，只在 WSS bind 成功后发布）；bind 失败写 `local-connect.error.json` 并以 70 退出；`host.lock` 单写者锁（第二个宿主退出 75）；配对码持久化 `pairing.json`，消费/过期/耗尽不复活；宿主 stdout 加 EPIPE 防护并忽略 SIGHUP。
  - Kotlin：`start()` 先接管可用宿主（v2 文件 + `/proc/<pid>/cmdline` + 端口可达），否则按 pid 清理（SIGTERM 10s → SIGKILL）再拉起；用 `setsid` 让宿主脱离 App 进程组；等待本次 `hostToken` + ready 才报 RUNNING；`stop()` 覆盖孤儿并异步排空。
  - App：删除 3 次熔断与客户端伪造 `SESSION_CORRUPT`；自动重试 300ms→8s、2 分钟冷却；连接即重订阅；历史降级不清空；只读可输入，发送前先恢复实时流；断连 20s 后自动重启宿主并重连。
  - x64 `zcode_test`（API 35）实测：v2 文件与 `token-ok` 落盘；会话页打开后 `kill -9` 宿主，约 20s 自动拉起新宿主并重连，历史保留、无红条、输入可用；强停后遗留的 v2 文件被判定为“非 DSH 宿主”，下次启动清理后正常拉起。
  - 未在模拟器复现真正的“孤儿存活”分支（AOSP 随 App 回收宿主 cgroup，setsid 无效）；接管逻辑需 vivo 真机复测。
- 2026-11-20 上下文用量会话性能（build 2026112001 / gateway 0.1.33 / runtime android-59）：
  - 「上下文用量」底部新增「会话性能」，数据来自 DSH `sessionStats`，没有新增网关 RPC。
  - 显示首 token 平均（`ttftMs / ttftSteps`）、输出速度（`decodeTokens / decodeSec`）、模型耗时、工具耗时、解码耗时、轮次/步骤。
  - x64 `zcode_skills` 实测：已有会话显示首 token 平均 745 ms、模型耗时 1.6 s、工具耗时 566 ms、解码耗时 86 ms、轮次/步骤 1/2；mock 会话未上报输出 token，输出速度显示「—」。
  - Flutter analyze 0、`flutter test` 90/90。
- 2026-11-19 代码图谱实验功能（build 2026111910 / gateway 0.1.33 / runtime android-59）：
  - P0 在 x64 `zcode_skills` 上用 App 的 `libnode.so` 直接运行裁剪版 CodeGraph 1.6.3：`--version`、`node:sqlite` FTS5、`init/status/explore`、MCP JSON-RPC 全部通过。
  - 2 文件样本 init 895ms/4.6s（含 UI 调度），84 文件项目 22.6s、DB 11.9 MB；单文件增量 `sync` 2.1s；共享存储 FUSE 上可建索引，递归 `fs.watch` 能收到事件。
  - 设备端：首次启用解压 134.9 MB；MCP 进程以空 `cwd` 启动，模型工具列表出现 `mcp__codegraph__codegraph_explore`；mock 模型调用该工具后返回源码，最终输出 `MCP_TOOL_OK`。
  - 关闭总开关后重启：`codegraph-mcp.yml` 被删除，只有 Host 的 `libnode.so` 进程，模型工具列表不再包含 `mcp__codegraph__codegraph_explore`；已有 `.codegraph/` 保留。
  - 设置页 UI：总开关、工作区索引（7 符号/2 文件/192 KB）、组件缓存 134.9 MB、诊断信息与 Host 日志均正常。
- 2026-11-19 特别版 1.3.0/build2026111910 构建：`com.dshmobile.dsh_mobile.special`，versionCode 2026111910；asset v2 含 Open Design `deepseek-v4.1-flash` + Agnes `agnes-3.0-flash`，含 `assets/codegraph.zip`，网关 0.1.33 / runtime android-59；临时 special asset 与 `specialEdition=true` 已清理，标准版 APK 不含 special asset。特别版内置密钥可提取，不要公开发布；未装机、未做真实请求。
- 2026-11-19 计划模式与权限级别拆分（build 2026111908 / gateway 0.1.32 / runtime android-58）：
  - 权限面板改为 3 个权限项（变更前确认/自主模式/完全访问）+ 独立「计划模式」开关；切换权限不再发送 `planMode:false`，计划模式只走 `setPlanMode`。
  - 网关 `permissionState.planAvailable` 同时认可 `agentPresets` 注册表（计划模式在 Agent preset 隔离组内，根上下文没有 `ctx.planMode`）。
  - x64 `zcode_test` 实测：面板显示 3+1；开启计划后 chip 为「自主模式 · 计划」；切换权限后计划仍开启，重开面板状态一致。
  - 特别版 arm64 同版本构建（`--skip-discovery`，模型 ID 已固定）：`com.dshmobile.dsh_mobile.special`、versionCode 2026111908、asset v2 含 Open Design `deepseek-v4.1-flash` + Agnes `agnes-3.0-flash`，网关 0.1.32 / runtime android-58；临时 special asset 和 `specialEdition=true` 已清理，标准版 APK 不含 special asset。特别版内置密钥可提取，不要公开发布。
- 2026-11-19 会话加载状态机与冷恢复加固（build 2026111906 / gateway 0.1.31 / runtime android-57）：
  - `session.follow` 等首帧快照后才返回，`FollowHandle.ready/isActive`；死订阅不复用，可重试错误 3 次指数退避；错误分类 `SESSION_CORRUPT/SESSION_BUSY/SESSION_NOT_FOUND/SESSION_INCOMPATIBLE/UPSTREAM`。
  - `agentPresets` 不再 resume 冷会话；per-session 锁串行化冷读与预设选择；新增 `session.history`（直读持久化尾部）和 `host.flush`；Kotlin SIGTERM 等待 4s→10s。
  - App：`_snapshotReceived` + 20s 看门狗，follow 失败/`session.error` 立即结束全屏 loading；错误条可展开/复制，重试按钮按错误码显示「重新订阅」并用 `force:true` 重建订阅。
  - x64 `zcode_test` 实测：正常冷重进直接显示历史；手工破坏 FILTER_OK 会话日志后进入，3 秒内显示完整 `SESSION_CORRUPT`（含路径）、不再转圈、可展开/复制、按钮为「重新订阅」；恢复日志后会话正常加载。
- 2026-11-19 插件移动端表面（build 2026111905 / gateway 0.1.30 / runtime android-56）：
  - 网关补 `exports["./client"] -> mobile-bridge.js`（手机远控 `panel.js` 未接线），boot graph 已确认加载 bridge。
  - 新增 `plugins.mobileContributions` 与 `dsh.mobile` schemaVersion 2；测试插件返回 main + sessionView 两条，`invalid: []`。
  - bridge 支持 `main`/`sessionView`/`rightTab` 激活；Windows 实测 `selectPanel`、`openSession` + tab 点击、opener 隐藏和 fragment 跨 303。
  - x64 模拟器 `zcode_skills` 实测：Drawer「插件」→「插件演示」→ `DshWebActivity` 标题/徽标 → WebView 渲染 `main` 页面 → 返回原生首页；截图在 `docs/screenshots/plugin-drawer.png`、`docs/screenshots/plugin-surface.png`。
  - 验证记录：`docs/PLUGIN_MOBILE_PROBE.md`；测试插件不随发布 runtime 打包。
- 2026-11-19 技能管理（网关 0.1.29 / runtime android-55 / build2026111903）：
  - P0 结论：`skill-filesystem` 默认 `includeDefaultRoots: true` 已扫描 `$DSH_HOME/skills`，无需新增实例；`tool-skill` 工具名 `skill`，目录与正文分别用 `skill-catalog` / `skill-invocation` 注入，均被严格 user 来源过滤；详见 `docs/SKILL_API_PROBE.md`。
  - 网关新增 `skills.list/read/save/delete/setEnabled/install/export/validate`；导入校验 zip-slip、100 文件 / 2 MB / 单文件 512 KB / SKILL.md 200 KB / 6 层、frontmatter、base64；临时目录 + rename 原子落盘。
  - App 设置 → 技能：列表、详情、编辑 `SKILL.md`、导入/导出 zip、启停、删除；新增 `archive` 依赖。
  - 内置技能播种：`docx-report`、`git-workflow`、`android-log-triage`；`skills-seeded.json` 记录，删除为 tombstone，用户编辑不覆盖。
  - 网关 `maxFrameBytes` 默认 4 MB。
  - x64 模拟器（android-35，AVD `zcode_skills`，build 1902/1903）实测：首次启动自动解压 runtime、pnpm `exit=0`、本机连接 9450 正常；设置 → 技能显示 3 个内置技能；新建、编辑保存（243 B → 257 B）、停用/启用、删除、导入根目录 zip、导入外层文件夹 zip、同名覆盖、导出 zip、文件预览均通过；`skills-off`、`skills-seeded.json` 与 `.dsh-builtin.json` 落盘符合预期。
  - mock 模型实测：会话中模型调用 `skill` 工具加载 `ui-test-skill`，工具返回内容后模型输出 `SKILL_TOOL_OK`；手机对话只显示用户气泡与最终回答，没有 `<available_skills>` 目录块，证明 `skill-catalog` / `skill-invocation` 被严格 user 来源过滤。
  - 实测发现并修复：系统返回键不携带页面 `changed` 结果导致列表开关陈旧；导入外层包一层目录的 zip 时本地预检误判缺少根 `SKILL.md`。
  - vivo 真机仍未安装；模拟器为 android-35 x86_64，不是手机 ROM。
- 2026-11-19 build2026111904 默认插件索引：插件中心首次打开「发现」且索引为空时，自动写入 `https://cdn.jsdelivr.net/npm/dsh-plugin-catalog/index.json`，profile `cordis.patch.yml` 的 `plugin-market.config.indexes` 已实测出现该 URL；测试 AVD 无外网，索引下载在模拟器内失败，宿主机 `curl` 已验证该地址是 format 1（约 4.7 MB）。用户删除后因本地 `plugin_default_index_seeded_v1` 标记不会自动加回。
- L4 运行时验证：11/11 PASS
- 运行时插件保护验证：5/5 PASS（gateway management-required、不可卸载、setPluginEnabled/setBundleEnabled 均被拒绝）
- arm64/x64 release APK 构建通过（2026-11-19，build2026111904，网关 0.1.29 / runtime android-55；APK 内已确认网关 0.1.29、技能库与内置技能）
- x64 模拟器 `zcode_test` 验证：安装启动、运行时 android-50 重新解压、网关 0.1.25、新 turn 聊天记录只显示用户气泡和模型回复，不再出现 `Time sampled while preparing…` 时间上下文
- 2026-11-18 版本号落地：`version.json` 单一版本源、`YYYYMMDDnn` 构建号、`tools/version.py check/stamp/bump`、标准/特别版构建脚本自动命名并写 `dist/manifest.json`；x64 模拟器验证抽屉显示 `DSH Mobile 1.1.0 (2026111801)`，设置 → 关于显示标准版/x86_64、网关 0.1.25、运行时 android-50、DSH 0.2.2-rc.1
- 2026-11-18 特别版修复：Agnes `maxTokens=65536` 写入模型元数据；`agnes-3.0-flash` 直连 `max_tokens=65536` 返回 200/OK；Flutter tests 62/62、网关 tests 34/34、Kotlin 编译通过
- 2026-11-18 网关 0.1.25：`user/message` 恢复严格过滤（仅 `source.kind === 'user'` 进入手机记录），`time-context`、`model-selection` 及未来未知来源均过滤并记日志；网关测试覆盖
- 已确认 APK 内网关 `0.1.25`、`package.json` 无 BOM、L4 marker 存在
- 2026-11-18 审计修复合并并重打包（标准版 build2026111805 / android-52）：Git 远程（`GIT_EXEC_PATH`、真实 `git-remote-http(s)` helper、默认 `.gitconfig`）、`dsh` CLI（`bin/dsh` + `bin/dsoffice` PATH shim；Termux bash 在 `bash -c` 下忽略 `BASH_ENV`）、LibreOffice WASM Android 回退补丁、Vision 图片输入（Dart/Native/网关三侧）；逐项说明见 `docs/AUDIT-2026-11-18-处置方案.md`
- 2026-11-18 重打包验证：Flutter analyze 0、tests 65/65、网关 tests 34/34、`compileDebugKotlin` 通过、`version.py check` OK；APK 内 `assets/dsh-runtime.zip` 含网关 0.1.26、LibreOffice 两处 `platform !== "android"` 补丁、无 `.android-wasm.bak`；APK versionName 1.1.0 / versionCode 2026111805、无 special 资源
- 2026-11-18 x64 模拟器实测：运行时 android-52 重解压、网关 0.1.26；`git ls-remote https://github.com/...` 返回 HEAD（此前 helper 被误链到 `libgit.so`，`cannot handle remote-https as a builtin`）；`dsh --version` 输出 0.2.2-rc.1；`dsoffice capabilities` 报 `backend=wasm`，docx→PDF 成功（244 KB，缺中文字体）；`bin/dsh`/`bin/dsoffice` shim 以应用 UID 执行成功
- 2026-11-18 Vision 默认开启（网关 0.1.27 / 运行时 android-53，标准版 build2026111806）：`model_vision.dart` 对缺失 `vision` 的旧配置返回 true，Native `writeModelConfig`、`RuntimeChannel.setModelConfig`、网关 `models.configure` 同样默认 true；只有显式 `vision: false` 才保持文本路由。x64 模拟器模型页实测开关默认勾选；网关单测覆盖省略 `vision` 时仍返回 `input: [text, image]`
- 2026-11-18 聊天文件链接预览：`MarkdownBody.onTapLink` → `file_links.dart` 解析 `dsh-resource://file/session/<sid>/<path>`、`sandbox:`、`file://` 与工作区相对路径，底部弹层预览；文本按代码样式显示，图片按字节分块读取并支持缩放。x64 模拟器实测 `[hello.md](hello.md)` 打开 `FILE_PREVIEW_OK`，`mmexport.png` 打开图片；`file_links_test.dart` 4 项通过
- 2026-11-18～19 插件系统整体优化（网关 0.1.28 / runtime android-54 / build2026111807、1808）：
  - 运行时把 `@local/dsh-mobile-gateway` 加入 `PROTECTED_PLUGINS`；`tools/patch_official_bundles.py` 提供 check/apply/revert，`tools/verify_plugin_protection.mjs` 启动隔离 Host 验证 5 项保护；`zip_runtime.py --require-protected-plugins` 作为打包门禁。
  - 网关安装策略：默认只允许已配置索引的 registry 包，拒绝本地路径/file:/git/tarball/任意 registry；高级来源需显式开启并二次确认；安装前用 `inspect` 校验 expectedName/expectedVersion；拒绝 gateway/受保护包。
  - 启停结果不再把 `application=failed/overridden` 当成功；DSH 错误码映射为 `PLUGIN_PROTECTED`/`PLUGIN_NOT_REMOVABLE`/`MARKET_*` 等并保留 details；`plugins.setIndexes` 非数组返回 BAD_REQUEST。
  - 操作同一时间只允许一个；事件带发起设备并只发给 owner/发起者；spec 凭据脱敏；15 分钟超时；`lastOperation` 持久化，Host 重启后显示 `OPERATION_INTERRUPTED`。
  - `plugins.list` 默认剥离 base64 图标，支持 `includeEntries/includeRows/includeIcons`；detail Markdown 截断 512KB。
  - 插件中心按“内核组件 / 手机连接组件 / 已安装插件 / 官方可选组件 / 其他”分组；内核条目折叠只读；停用确认、卸载需输入包名；统一友好错误并可复制；支持上次操作恢复、索引/目录竞态修复、高级安装入口。
  - 根目录新增 `CHANGELOG.md`（回填到项目开始）；`tools/version.py check` 校验 CHANGELOG 首版本与当前 build；三个构建脚本执行前置 check。

未完成：
- 未在 vivo 真机安装这一版
- 未在真机确认输入框上方“插话/排队”切换；x64 模拟器上该胶囊与既有模式/预设胶囊点击均无响应（同一行整体无响应，疑为模拟器触控/布局问题，默认 steer 路径已实测生效）
- 未用真实 DeepSeek/OpenAI/Anthropic/Gemini Key 做模型发现和聊天验收
- 未在有 SD 卡的真机验证多卷工作区创建、拔插卡、重启恢复与 Host 外部 cwd
- 未在 Android 真机验证插件中心 UI、Android pnpm wrapper、安装后重启重连、真实 HTTPS 索引、更新/取消/失败回滚
- 特别版多供应商 ARM64 已同步构建为 1.3.0/build2026111910（Open Design `deepseek-v4.1-flash` + Agnes `agnes-3.0-flash`，含代码图谱）；未在真机安装，未做 Agnes 真实请求。
- 未在 Android 真机复验 L4（仅真实 rc.1 包 + Node 22 集成测试）
- 未做 Anthropic 端点 `{}` 占位 + tool_result 的真实请求验证
- 代码图谱未在 vivo 真机验证；模拟器只测了 2–84 文件项目，未测大项目（1k+ 文件）和长时间前台索引
- 代码图谱的文件监听只做了 `fs.watch` 探针和 MCP 启动，未验证改动后自动增量同步/陈旧横幅；如真机监听不可靠，使用「立即同步」
- 代码图谱的「重建索引」「删除索引」「清理全部索引」UI 尚未在设备上逐项点击验收（网关与 CLI 路径已实现）
- 特别版已包含代码图谱；内置密钥可提取，不要公开发布

## 4. 架构

```text
Flutter App
  ├─ dsm/1 WSS 客户端 → wss://127.0.0.1:9450/mobile
  ├─ RuntimeChannel (MethodChannel)
  └─ 本机设备令牌
        │
DshRuntimeService（前台服务 + partial wake lock）
  └─ nativeLibraryDir/libnode.so
       └─ DSH Host 0.2.2-rc.1（profile=local）
            ├─ @local/dsh-mobile-gateway 0.1.34
            ├─ dsh-web-app 127.0.0.1:3080
            ├─ @deepseek-ai/dsh-mcp-client（启用代码图谱时）
            │    └─ libnode.so → files/dsh/codegraph/lib/dist/bin/codegraph.js serve --mcp
            └─ 平台 shim：require-builtin / flock / sandbox / Android 附件兼容
```

关键目录：

```text
app/                 Flutter + Android Kotlin
plugin/              网关 TypeScript
packages/dsh_model_runtime/  本地模型模块（暂时保留，不参与 App 构建）
protocol/            dsm/1 协议
tools/               构建、E2E、L4 补丁与验证
docs/                运行时、安装、验收、排障
dist/                APK / 源码包 / SHA-256
```

宿主所有权（1.3.2 起）：

- 网关在 `HOME/.dsh/mobile-gateway/` 写 `local-connect.json` v2：`pid`、`bootId`（`sys.hello` 同一值）、`hostToken`（App 每次 spawn 生成）、`startedAt`、`ready`。只在 WSS 真正 bind 成功后写；失败写 `local-connect.error.json` 并以退出码 70 结束。
- 同目录 `host.lock` 是单写者锁（独占创建 + pid 存活检测）；已有存活宿主时第二个宿主退出 75，不碰连接文件。`pairing.json` 保存未过期配对码，宿主重启后仍有效。
- Kotlin `DshRuntime.start()` 顺序：接管（文件 ready + pid 仍是 DSH 进程 + 9450 可连）→ 清理残留（按 pid SIGTERM/SIGKILL）→ spawn（`setsid` 脱离 App 进程组，等待本次 `hostToken` + ready）。`stop()` 同时按 pid 处理接管/孤儿宿主。
- App 侧订阅自愈：任何 follow 失败都只是暂时状态，自动退避重试；连接建立即重订阅；降级历史不清空、发送前先恢复实时流；断连 20s 后自动 `startLocalMode()` 重启宿主。

## 5. 构建链路

```powershell
python tools\version.py check

cd G:\dsh-harness-mobile-work\app
flutter analyze
flutter test
cd ..

# 标准版（先按目标 ABI 暂存 assets/abi 与 jniLibs）
python tools\build_standard.py --target-platform android-arm64
# 特别版（读取 .secrets，自动使用当前版本和构建号）
python tools\build_special_edition.py
# 源码包
python tools\package_source.py
```

构建前必须确认：

1. `app/android/app/src/main/assets/abi/<abi>/` 与 `jniLibs/<abi>/` 是目标 ABI；
2. `app/android/app/src/main/assets/dsh-runtime.zip` 是最新运行时；
3. `DshRuntime.kt` 的 `RUNTIME_VERSION` 已递增（由 `version.py check` 校验）；
4. 运行时带 L4 补丁，并用 `--require-l4` 打包。

### 版本号与产物

- 唯一版本源：根目录 `version.json`（`app` / `build` / `gateway` / `runtime` / `dsh`）。
- `build` 为 `YYYYMMDDnn`，直接作为 Android `versionCode`；同一 edition+ABI 重复构建会自动递增。
- `python tools/version.py check` 校验 `pubspec.yaml`、网关 `package.json`、`RUNTIME_VERSION` 与 `app/assets/version.json` 一致。
- `python tools/version.py bump patch|minor|major` 升级应用版本并生成新构建号。
- 构建脚本写入 `app/assets/version.json`（含 edition/ABI/构建时间），设置 → 关于 可查看完整版本。
- 产物：`dist/dsh-mobile-standard-v{app}-build{build}-{abi}.apk`、`dist/dsh-mobile-special-v{app}-build{build}-{abi}.apk`、`dist/dsh-mobile-source-v{app}-build{build}.zip`；`dist/manifest.json` 记录全部产物，`dist/SHA256SUMS` 为总校验和，旧文件在 `dist/archive/`。

### 网关打包

```powershell
cd G:\dsh-harness-mobile-work\plugin
npm test
npm run pack:tgz
# 把 local-dsh-mobile-gateway-0.1.29.tgz 复制为
# G:\dsh-runtime-build\runtime\home\.dsh\profiles\local\gateway.tgz
# 同时更新该 profile 的 node_modules/@local/dsh-mobile-gateway 与 pnpm-lock.yaml
```

### L4 运行时补丁

补丁目标：

```text
G:\dsh-runtime-build\runtime\dsh\node_modules\@deepseek-ai\dsh-agent-loop\lib\index.js
```

操作：

```powershell
cd G:\dsh-harness-mobile-work

python tools\l4\patch_dsh_agent_loop.py `
  G:\dsh-runtime-build\runtime\dsh\node_modules\@deepseek-ai\dsh-agent-loop --check

python tools\l4\patch_dsh_agent_loop.py `
  G:\dsh-runtime-build\runtime\dsh\node_modules\@deepseek-ai\dsh-agent-loop

& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  tools\l4\verify_l4.mjs G:\dsh-runtime-build\runtime\dsh
```

期望 11 个 `PASS`。运行时重装依赖会覆盖补丁，必须重打。

### 插件保护补丁

```powershell
cd G:\dsh-harness-mobile-work

python tools\patch_official_bundles.py `
  G:\dsh-runtime-build\runtime --check

python tools\patch_official_bundles.py `
  G:\dsh-runtime-build\runtime

& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  tools\verify_plugin_protection.mjs G:\dsh-runtime-build\runtime `
  --node 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe'
```

期望 5 个 `PASS`。该补丁与 L4 一样在 `node_modules` 内，重装依赖后需重打。

### 打包运行时

```powershell
python tools\zip_runtime.py `
  G:\dsh-runtime-build\runtime `
  G:\dsh-harness-mobile-work\app\android\app\src\main\assets\dsh-runtime.zip `
  --require-l4 --require-protected-plugins --require-security-boundary
```

## 6. 运行时补丁清单

除 DSH 原包外，以下 Android/稳定性补丁是必要的：

- `dsh-attachment-local`：Android 上跳过目录 fsync；`link()` 失败时 copyFile。
- `dsh-llm-pi-ai`：工具参数流式累积、delta/cumulative/duplicate 去重、首个完整 JSON 提取、尾随 prose/重复 JSON/尾逗号/单引号/智能引号/裸换行修复；不同 JSON/截断拒绝。
- `dsh-agent-loop`：L4 `ToolArgumentRepair` 降级 + 原有 MALFORMED_RESPONSE developer 重试兜底。
- `dsh-ptc-runtime-node`：worker 保留 `LD_LIBRARY_PATH`。
- `dsh-official-bundles`：把 `@local/dsh-mobile-gateway` 加入 `PROTECTED_PLUGINS`，防止 App/Web/CLI 停用或卸载手机网关。工具：`tools/patch_official_bundles.py`；验证：`tools/verify_plugin_protection.mjs`；打包门禁：`tools/zip_runtime.py --require-protected-plugins`。重装依赖后需重打。
- **安全边界（P0，2026-11-30）**：`dsh-bash-sandbox` 在 Android 非 `danger-full-access` 模式下 fail-closed 拒绝 bash（`SANDBOX_UNAVAILABLE`）；`dsh-fs-sandbox` 与 `dsh-tool-fs-search` 增加凭据读路径 denylist（`shared_prefs`、`/proc/*/environ`、`local-connect.json`、`.device*.json`、`dsh_runtime.xml`）；`dsh-tool-web` 的 `web_fetch` 在 Android 非完全访问模式下要求 App 审批，查询串在审批理由中脱敏；`dsh-web-fetch-http` 拒绝字面 loopback/private/link-local 目标。应用工具：`tools/p0/patch_security_boundary.py`；打包门禁：`tools/zip_runtime.py --require-security-boundary`。重装依赖后需重打。

## 7. 模型配置现状

- Key 按 `preset + api + 规范化 Base URL` 分槽；切换 provider 不会串 Key。
- 无 Key 不注入 `dummy`；清除 Key/恢复默认有显式入口。
- Native `discoverModels` 用输入 Key 或该槽已保存 Key 探测，Key 不返回 Dart。
- 发现适配：OpenAI `/models`、Anthropic `/v1/models`、Gemini `/v1beta/models`、Ollama `/api/tags`；默认过滤非对话模型。
- 预设模型只显示“常见模型（未验证）”；保存只接受探测列表或显式手动模型。
- 页面自动探测、显示 Key 尾号/更新时间、旧配置警告；保存按钮要求有效模型。
- 网关拒绝 `modelsSource=provider` 但模型不在探测列表中的配置。
- 未做：发现缓存、保存并测试、完整能力元数据（contextWindow/vision/tools）、自定义 header/Azure。
- Key 已改为 Android Keystore AES-256-GCM 加密存储（`SecretStore.kt`，`enc:v1:` 前缀）；旧明文在读取/启动时迁移，Keystore 失败时 fail-closed，不回退明文。Agent 的 `read`/`grep`/`glob` 不能读取 `shared_prefs` 等凭据路径；`web_fetch` 需手机审批。

### 7.1 工作区多卷存储（A 路线）

- 新建工作区弹窗可选「设备存储」或已挂载的可移除存储（SD 卡 / U 盘）；目录仍是应用专属目录 `<卷>/Android/data/com.dshmobile.dsh_mobile/files/workspace/<名称>`，命名与重名后缀由 App 自动处理。
- Native `StorageVolumes.kt` 枚举 `getExternalFilesDirs`，返回 `id/label/rootPath/kind/state/removable/emulated/freeBytes/totalBytes`，经 `workspaceInfo.volumes` 下发。
- 工作区记录持久化 `volumeId`；旧记录没有该字段时按路径前缀匹配卷，匹配不到显示完整路径。
- 拔卡后工作区显示「存储未挂载」，点击不切换；新建会话前检查目录存在，失败提示且不静默回退。
- 不新增存储权限，不使用 SAF / `content://`，不请求 All files。
- 已加 Dart 测试覆盖 JSON 兼容、卷解析、路径显示与新建弹窗；待真机验证 SD 创建、拔插卡、重启恢复和 Host 外部 cwd。

### 7.2 插件中心 P1 + P2（原生生命周期）

- 方案与 P0 结论：`docs/plans/advanced-settings-plugin-center-v2.md`、`docs/PLUGIN_API_PROBE.md`。
- P0 已确认路线 A：DSH 自带 `pluginManager`（install/remove/update/inspect/listVersions/readBundleDetail）和 `pluginMarket`（索引/搜索/详情）；不需要 Native 写 profile 或 pnpm，也不需要 WebView 自动化。
- 网关 0.1.22 新增 RPC：`plugins.indexes/setIndexes/catalog/detail/entryDetail/registries/inspect/install/uninstall/update/cancelInstall/operation/lastOperation/checkUpdates`。`PluginBridge` 负责操作快照、`plugin.operation` 事件和 `plugin-manager/install-state` 进度；安装/卸载/更新均走 DSH 原生服务，失败由 Host 恢复 profile。
- 回环连接现在自动获得 `owner`（本机 App 控制自己的 Host），旧 operator 本机令牌也生效；LAN 设备仍用默认 tier。
- Native `DshRuntime` 的 Host 入口改为 `node_modules/@deepseek-ai/dsh/lib/bin.js`，不再注入桌面 `packageManager` facts；pnpm 回退到 `PATH` 里的移动 wrapper。运行时标记 `android-47`，runtime zip 已重打到 `app/android/app/src/main/assets/dsh-runtime.zip`。
- Flutter 已实现：设置首页 2.0；插件中心已安装/系统/可选 Bundle、搜索、详情、启停；发现与索引页；市场详情 README；安装/更新/卸载全屏进度；检查更新；DSH Web 兜底。
- Windows + 本机 profile 验证：本地纯 JS 测试 bundle 安装成功（pnpm 退出码 0，`plugins.list` 出现新 bundle），返回 `restart-required`；卸载后消失；format-1 本地索引的 `setIndexes/catalog` 通过；安装阶段事件可见。
- 自动化：Flutter analyze 0，tests 62/62；网关 tests 30/30 + typecheck；无 Android 设备，插件中心 UI、Android pnpm wrapper、重启重连和真实 HTTPS 索引未做真机验收。

### 7.3 特别版（多供应商 + 内置 Key）

- 独立包名 `com.dshmobile.dsh_mobile.special`，应用名「DSH Mobile 特别版」；普通 APK 不受影响，构建后已确认标准 APK 不含特别版 asset。
- 当前固定内容：Open Design 的 DeepSeek V4.1 Flash (`deepseek-v4.1-flash`)，以及新供应商 Agnes 的 `agnes-3.0-flash`；两个供应商各自有独立 Base URL/协议/Key。
- 特别版 asset 已升级为 `providers[]` 结构；Native 按所选模型写入对应供应商端点、模型列表和 Key，再重启 Host。模型设置页按供应商分组，只能在内置模型之间切换。
- Key 从 `.secrets/special-key.txt` 和 `.secrets/agnes-key.txt` 读取，构建脚本写入临时 asset，APK 构建后删除 asset；`.secrets/` 与特别版 asset 已加入 `.gitignore`。
- 构建：`python tools/build_special_edition.py`；`--list-models` 按每个供应商的 Key 拉取模型并用显示名匹配真实 ID；`--target-platform android-x64` 用于模拟器。
- 风险：APK 内的 Key 可被提取，任何拿到 APK 的人都能使用；不要公开分发。详见 `docs/SPECIAL_EDITION.md`。
- 旧的“四模型”特别版 APK 已删除。Agnes 端点/Key 已提供：`https://api.agnes-ai.cn/v1`，`/models` 已确认 `agnes-3.0-flash`。
- 单供应商阶段已在 `zcode_test` x86_64 模拟器验证安装、运行时解压、pnpm provisioning、模型切换、实际回复和重启保留；多供应商代码已通过 analyze/test/Kotlin 编译，x64 包已安装并进入首页，未逐页验证。
- 与正式版共存：包名和数据隔离，但两个 Host 都绑定 3080/9450/9451，**不能同时运行**；切换前要强制停止另一个 App。两个版本各占一份 APK 和运行时空间，且不共享工作区/会话/插件。
- 最终 ARM64 特别版：`dist/dsh-mobile-special-v1.1.0-build2026111801-arm64.apk`，SHA-256 `98550287D9AC0F1A628AF3AE350A3076FBEF11689276425C3B6E60A548ED425D`，包含网关 0.1.25 / runtime android-50。
- Agnes 请求曾报 `max_tokens 不能超过 65536`：特别版 asset 给 Agnes 增加 `maxTokens: 65536`，Native 写入 `llm-pi-ai` 模型元数据；已用直连请求验证 `agnes-3.0-flash` + `max_tokens=65536` 返回 200/OK。
- 网关 0.1.25 用严格过滤替代黑名单：手机记录只保留 `source.kind === 'user'`，`time-context`、`model-selection` 等 Host 上下文不会出现在聊天里；被过滤的来源写日志。

### 7.4 中途引导（steer / queue，网关 0.1.23+）

- DSH 0.2.2-rc.1 的 `sessionController.prompt` 原生接受 `mode: 'queue' | 'steer'`；提示词会以 `source: {kind:'user', rpcId: requestId}` 持久化。网关不再写死 `queue`。
- `session.prompt` 增加 `delivery` 与 `requestId`，返回 `{accepted, requestId, delivery, fallback?}`；未指定 delivery 时按 `isRunning` 选择 steer/queue。只有上游明确拒绝 steer 才回退 queue；超时/断网不重试（DSH 用 requestId 做幂等）。
- `session.message` 的 user wire 新增 `requestId`、`sourceKind`；手机记录只保留 `source.kind === 'user'` 的人类消息，时间快照（`time-context`）、模型切换通知（`model-selection`）等 Host 上下文全部过滤并记日志，避免出现在聊天里。
- App 用 `PendingPrompt`（requestId/text/receipt/delivery/status）替代按文本去重；未确认引导显示在输入框上方待处理区（发送中/已插入/已排队/已发送/失败/状态未知），确认后才进入对话，因此不会切断过程面板，也不会被 snapshot 清除。
- 中途发送不再重置 `_bodyStarted`/`_turnHasActivity`/`_waitingForAssistant`；排队消息在当前 turn 结束后显示“排队消息等待执行”，新 turn 开始后恢复。
- 输入框上方在执行中显示“插话/排队”切换；空闲发送固定 queue（等价于新 turn），显示“已发送，等待开始”。
- x64 模拟器实测（2026-11-18）：长任务执行中发送“Change plan: do not run any sleep. Only run echo STEER_OK…”后，待处理区显示“已插入，等待下一步生效”，过程面板保持连续，状态栏“正在思考”；下一步模型明确按新要求执行 `echo STEER_OK`，随后消息按服务端顺序进入对话。
- 待真机确认：模拟器上整行胶囊（模式/预设/插话）点击无响应，未能在实机复验“排队”切换；默认 steer 与空闲发送已实测。
- 文档：`docs/ACCEPTANCE.md` 第 39/40/40A-40D 条、`docs/LOCAL_RUNTIME.md` §4.1、`protocol/README.md` 已同步。

## 8. 工具参数恢复现状

四层都在：

- L4 内核：解析失败 → 不执行 → 合成 `ToolArgumentRepair` isError tool_result → 同 step 重发；每 turn 最多 2 次。
- L3 网关：`session.error` 带 `recoverable`、`failure {stage,class,tool,retryable,retryHint}`。
- L2 App：带工具名/错因的修复提示。
- L1 App：自动续跑兜底；哨兵 `[[dsh:auto-repair]]` 被网关过滤。

L4 + L1 理论上最多 3 次尝试。`DSH_TOOL_ARG_REPAIR=0` 可关闭 L4；`DSH_TOOL_ARG_REPAIR_MAX` 调整预算。App 暂无设置项。

## 9. 必须记住的坑

1. **不要在中文路径下跑 Flutter analyzer**；工程路径保持 ASCII。
2. **不要用 PowerShell `Get-Content | Set-Content` 改 UTF-8 文件**：曾给 `plugin/package.json` 写入 BOM，DSH profile 加载失败，Host 只起 3080 不起 9450，App 卡在“正在启动 DSH”。使用 Write/Edit 工具或显式 UTF-8。
3. 网关 `package.json` 必须无 BOM；启动后应同时监听 `127.0.0.1:9450` 和 `:3080`。
4. `jniLibs` 和 `assets/abi` 是当前 ABI；切 x86_64 测试后必须切回 arm64。
5. `runtime/*.dsh-l4.bak` 不要打进 zip；`zip_runtime.py --require-l4` 会排除。
6. DSH 运行时补丁在 `node_modules` 内，重装依赖后重打。
7. `.device.json`、API Key、token 不得提交/打印/进源码包。
8. 远程模式当前关闭；不要覆盖旧包 `ai.deepseek.dsh.mobile`。

## 10. 待办优先级

1. vivo 真机安装 arm64 APK（build2026111901，待构建），确认运行时 android-55、网关 0.1.29、9450 监听、首页进入；模型页 Vision 默认开启，文件链接可点开预览；验证插件中心保护/分组/操作恢复。
1a. 技能验收：设置 → 技能能看到 3 个内置技能；导入一个 zip 后列表出现；新会话用自然语言触发技能，确认模型调用 `skill` 工具；停用后目录消失、启用后恢复；手机对话里不出现 `<available_skills>` 目录块。
2. 真机验证审计修复：`git ls-remote`/`clone`、`dsh --version`/`dsoffice capabilities`、`read_image`（需先在模型服务页打开 Vision）、docx→PDF、`web_search`（需填 DeepSeek 搜索 Key）。
2. 真实 DeepSeek/OpenAI Key：自动发现模型、选模型、发消息。
3. 真实 Anthropic/Gemini/Ollama 发现与请求验证。
4. L4 真机故障注入：`MULTIPLE_JSON` 不执行、同 turn 重发、预算 2。
5. 模型发现缓存/保存并测试；错误码到聊天页按钮的完整映射。
6. 本地模型模块：暂时不接入 App；待温度控制、工具/上下文预算等完善后再重新评估。
7. 流式 UI-2 长文分段渲染、PROTO-7 背压等剩余项。

## 11. 重要文件

- `README.md`：功能、构建、限制
- `docs/LOCAL_RUNTIME.md`：运行时、网关、模型配置、工具恢复
- `docs/SKILLS.md`：技能目录、格式、导入限制、内置技能与排障
- `docs/SKILL_API_PROBE.md`：skill-filesystem / tool-skill 能力探测结论
- `docs/PLUGIN_UI.md`：插件 UI 的展示槽位、创造模式三个落点与移动端限制
- `docs/ACCEPTANCE.md`：验收清单
- `tools/l4/README.md`：L4 补丁/验证/回滚
- `dist/*.sha256`：产物校验
- ZCode memory：`project-dsh-mobile-phase` 记录跨会话进展
