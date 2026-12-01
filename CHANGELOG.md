# MAKERY 更新日志

> 记录每个 app 版本、构建号、网关与运行时的主要改动。
> 版本号以根目录 `version.json` 为准；构建号规则 `YYYYMMDDnn`，同一 edition+ABI 重复构建时自动递增。
> 历史早期版本没有逐一保留构建号，无法确认的条目标注为“未记录”，不补造细节。

## [1.8.0] - 2026-12-01

### build 2026120108（MAKERY 名称变更：你的手机 Agent 创作间）

- 应用名从 DSHM / DSH Mobile 更名为 **MAKERY**，定位为「让初/中度 AI 用户也能装技能、写插件、换本地模型，把 Agent 做成自己的样子」的手机 Agent 平台。
- 启动器标签 `MAKERY` / `MAKERY 特别版`；首页粒子字标、About、抽屉页脚、通知渠道、运行时状态与错误文案统一改为 MAKERY / 本机 Agent；About 保留「基于 DSH 内核深度改造」和内核版本署名。
- 包名 `com.dshmobile.dsh_mobile`（特别版 `.special`）与数据/会话目录不变，覆盖安装保留现有数据。
- 网关与运行时未改，仍为 `0.1.54` / `dsh-0.2.2-rc.1-android-96`。
- 查重：App Store 无同名 Agent（仅 `Makery: Pattern Companion` 手工图样工具）；GitHub 104 个 makery 仓库里只有 ComfyUI 前端与 macOS 会话小应用，均非手机 Agent；npm 为测试工厂/CMS 包。Google Play 页面在本机网络下超时，未直接检索。
- 构建产物前缀从 `dsh-mobile-*` 改为 `makery-*`；包名与安装 ID 不变。
- 验证：`flutter analyze` 仅 4 条既有 info、`flutter test` 136/136、Kotlin 编译通过；x64 `zcode_test` 安装后 `application-label=MAKERY`、versionCode 2026120108、首页 MAKERY 粒子字正常，运行时未重新解压；arm64 已构建，真机待验。
- 产物：x64 `dist/makery-standard-v1.8.0-build2026120108-x64.apk`（SHA-256 `485d65adb15055d9a13966ca10aa9163e07a62ada9315e5aa4721b2d410012e4`）；arm64 `dist/makery-standard-v1.8.0-build2026120108-arm64.apk`（SHA-256 `953f10692c3c9c249dd29d6418323f34bea978e44ff1a038e46656ea15a37e5d`，真机待验）；source `dist/makery-source-v1.8.0-build2026120108.zip`。

## [1.7.4] - 2026-12-01

### build 2026120106（Key 状态按 preset+协议+端点隔离；401 中文提示）

- **P2 加固**：`ModelSettingsPage` 的 Key 状态缓存键从 Base URL 改为 `preset|api|baseURL`。同一 URL 下切换协议或预设属于不同的凭据槽位，之前 350ms 异步刷新未完成时可能沿用上一个槽位的 `hasKey/active`；现在保存前会按完整槽位强制复核，避免误判「已保存」。
- **P1 体验**：聊天错误栏识别 `401 / Authentication Fails / authentication_error / invalid api key`，在原始错误下显示中文提示「API Key 无效或与当前供应商不匹配，请到「模型服务」重新选择/填写 Key，再点“继续”重试」，并露出「模型服务」入口（此前 `_isModelConfigError` 只覆盖特定 error code）。
- 网关与运行时不涉及本构建，仍为 `0.1.54` / `dsh-0.2.2-rc.1-android-96`。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 136/136；x64 `zcode_test` 安装后 versionCode=`2026120106`，运行时保持 `android-96`、网关 `0.1.54`（未重新解压），首页正常；401 提示与 P2 状态键为 UI 逻辑，未做专项点击回归。

### build 2026120105（切换已保存 Key 的供应商仍 401；gateway 0.1.54 / runtime android-96）

- **问题**：在「模型服务」里切到以前保存过 Key 的供应商时，页面显示「已保存（尾号 …）」，但实际请求返回 `401 Authentication Fails ... is invalid`，必须把 Key 再填一遍才能用。
- **根因**：DSH 的 `credentials-local` 优先级是「托管文件 `.credentials.yaml` > 启动环境变量」。网关热应用 Key 时会调用 `credentials.set` 把 Key 写进托管文件；之后切到另一个「已保存 Key」的供应商会走重启分支，而该分支跳过了所有凭据操作。重启后原生注入的 `DSH_MODEL_API_KEY` 被托管文件里的上一家供应商 Key 覆盖，于是请求带的是旧 Key。原生又按启动环境指纹把新 Key 记为「生效」，导致 UI 显示已保存、再次留空保存也不会修正。
- **修复**：
  - 网关 `models.configure` 的「需要重启」分支在返回前清除 `DSH_MODEL_API_KEY` / `DEEPSEEK_API_KEY` 的托管值，重启后完全由原生启动环境决定（有 Key 用新 Key，没有则明确报缺少凭据）。
  - 不重启分支对「标记为生效但托管值不同」的旧状态做自愈：比较托管值与本 Host 启动环境，托管值不同且启动环境有值时清除托管值，让启动环境生效。
  - 撤销 Key 时若启动环境仍持有旧 Key，强制返回 `requiresRestart`；App 的保存路径同步把「非本地端点 + 无 Key」纳入重启条件，避免 `credentials.unset` 后回落到旧启动环境 Key。
  - 原生启动 Host 时注入 `DSH_MOBILE_MODEL_KEY_STATE=env|none` 与 `DSH_MOBILE_SEARCH_KEY_STATE=env`；网关启动后（凭据服务挂载时）据此清理同名的托管副本，覆盖断连时保存、特别版切换和 Host 被接管等情况。
  - 「模型服务」页 Key 提示在未生效时显示「保存后重启生效」。
- 网关 `0.1.54`、运行时 `dsh-0.2.2-rc.1-android-96`（重新打包网关）；安装后首次启动会重新解压运行时。
- 验证（x64 `zcode_test`，mock 回显实际 Authorization 尾号，覆盖网关 + 原生启动环境）：热应用 Key A 后请求尾号 A；切到「已保存 Key」供应商触发重启后托管值已清空、重启请求尾号 B；伪造「托管 A + 启动环境 B + 标记 active」自愈后请求尾号 B；模拟断连保存后重启，启动对账清空托管 A、请求尾号 B；撤销 Key 后强制重启，请求不再发送、返回明确的 `MISSING_CREDENTIAL`。`.credentials.yaml` 的 `refs` 在各场景均不再残留 `DSH_MODEL_API_KEY`。

### build 2026120104（天翼AI developer role 兼容修复；gateway 0.1.53 / runtime android-95）

- 天翼AI / 星辰的 OpenAI 兼容网关只接受 `system` / `assistant` / `user` / `tool` / `function`，不接受 pi-ai 在 reasoning 模型上默认使用的 `developer` role；首个请求因此返回 `400 invalid_parameter_error`，随后 App 的自动续跑又把同一错误显示成「上一步执行被中断了」。
- 为该端点注入 provider compat：`supportsDeveloperRole=false`、`supportsStore=false`、`supportsReasoningEffort=false`、`thinkingFormat=qwen`。原生 `writeModelConfig` 写入 `compat`，网关 `models.configure` 的 `llm-pi-ai` 模型条目同样写入；现有 TeleAI 配置无需重新填写 Key，重启 Host 后生效。
- 网关 `0.1.53`（新增 TeleAI compat 条目），运行时 `dsh-0.2.2-rc.1-android-95`（重新打包网关）；`version.json`/`RUNTIME_VERSION` 已同步，安装后首次启动会重新解压运行时。
- 验证：网关 `npm test` 112/112；Kotlin `compileDebugKotlin` 通过；Flutter tests 136/136；x64 `zcode_test` 安装后运行时重新解压为 `android-95`、网关 `0.1.53`，保存 TeleAI 配置后 `model-config.yml` 含 `compat` 四项，Vision 关闭。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.4-build2026120104-x64.apk`（SHA-256 `c4b1b54e60f4cd79ecaba90f34af2871389b93bc45eaada2f17cd1a91cc9201f`，`zcode_test` 已验证）；arm64 `dist/dsh-mobile-standard-v1.7.4-build2026120104-arm64.apk`（SHA-256 `41c6886f6bc23fc406b2d9fb362bb5f420777c56d8d84fcf9e32fa62105ba687`，真机待验）。

### build 2026120103（天翼AI / 星辰预设）

- 新增国内直连预设 `teleai`：Base URL `https://api-maas.teleai.com.cn/v1`，OpenAI Chat Completions；示例模型 `Xing4.1-Preview`、`TeleChat3-438B-A24B`、`Xing4.0-29B-A4B`、`Xing4.0-29B-Intent`。
- 天翼AI 统一网关同时提供 `/v1/chat/completions`、`/v1/messages`、`/v1/responses` 与 `/v1/models`；使用 Bearer API Key，需先在控制台订阅模型。
- `ModelProviderPreset` 新增可选 `vision` 字段；TeleAI 目前是纯文本输入，预设默认关闭 Vision，选择预设时同步开关。
- 验证：`flutter analyze` 仅既有 info；`flutter test` 136/136；x64 `zcode_test` 验证预设出现在「国内直连」、Base URL 正确、Vision 默认关闭，四个示例模型可见。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.4-build2026120103-x64.apk`（SHA-256 `0925d7bcdf54b8155b4e436c99b9f8137d77ce729108d9e7deae6ecba36ff748`）；arm64 `dist/dsh-mobile-standard-v1.7.4-build2026120103-arm64.apk`（SHA-256 `8bb778f9f06c4956bba84950e0fc95a63b1ac70b7138e0cd0746442c99a42a66`，真机待验）。

### build 2026120102（长消息分段渲染；gateway 0.1.52 / runtime android-94）

- 新增 `app/lib/features/chat/markdown_chunks.dart`：把超过 6,000 字符的助手消息在**安全边界**切分成多段（围栏代码块内、列表/引用/表格/缩进块/HTML 前不切），单块过大的内容保持完整，避免破坏 Markdown。
- `ChatPage` 的 `ListView.builder` 现在为长消息生成多个行（`_ChatRow.messageChunk`），离屏段落不会被解析和布局；首段/末段只在一端留白，复制动作只在末段显示且复制完整原文。
- 切分器新增 4 个单测（短文本、标题边界、围栏代码块、松散列表）。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 135/135。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.4-build2026120102-x64.apk`（SHA-256 `5cc172aa632bd85457e4aa0fd1269b3eda49dcfa01c036103612139ffe229fcb`）；arm64 `dist/dsh-mobile-standard-v1.7.4-build2026120102-arm64.apk`（SHA-256 `9c26932095a7f53df7a0c04633df472036358d2dcb6fbaee1683264746acea79`，真机待验）。

## [1.7.3] - 2026-12-01

### build 2026120101（流式渲染 / 完成通知 / WebSocket 背压 / 无障碍；gateway 0.1.52 / runtime android-94）

- **流式渲染**：`_liveBlock` 在文本不含数学定界符时直接走 `Text`，超过 12,000 字符的流式文本也不再每帧跑 LaTeX 解析；已提交消息经 `_MemoMarkdownBody` 缓存，父页面因工具/状态行重建时不再重复解析长 Markdown。
- **完成通知**：离开仍在运行的会话时不再立即 `session.unfollow`；网关仍可在 `turn/end` 时发出 `notify`，`AppController` 继续显示「任务已完成」。连接关闭或再次进入会话时照常释放/替换。
- **WebSocket 背压**：终端高频帧在 socket `bufferedAmount > 2 MB` 时丢弃；总缓冲超过 8 MB 直接关闭连接，客户端重连并 resync，避免 Host 发送缓冲无界增长。
- **无障碍 / 点击区域**：模型、权限、预设、学习、插话/排队、上下文用量 chip 与「复制」按钮增加 `Semantics(button,label)`，点击区高度提升到 32–36dp（视觉边框不变）。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 131/131；gateway `npm test` 111/111 + build；x64 模拟器验证见下。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.3-build2026120101-x64.apk`；arm64 未构建（真机待验）。

## [1.7.2] - 2026-11-30

### build 2026113010（后台恢复缓存加固 + 首批低风险修复；gateway 0.1.51 / runtime android-93）

- **§15.2 尝试缓存加固**：`AttemptCacheStore` 从单一 `chat_attempt_cache_v1` 大 JSON 改为 per-session `chat_attempt_cache_v2:<sessionId>`，旧格式首次读取自动迁移；每次写入清理超过 24 小时的槽位；流式落盘节流 1s→500ms，缩短进程被杀前最多可丢失的实时思考/正文。
- **启动/停止 ANR**：`DshRuntimeService.onDestroy` 不再在主线程同步调用 `DshRuntime.stop()`（它与 `start()` 同锁，首启解压期间可阻塞数十秒），改到 `dsh-runtime-stop` 线程执行。
- **本地模式前台服务**：不再启动 `DshForeground`，去掉第二条「DSH 手机远控」通知与 WiFi/WakeLock 常驻；本机连接由 `DshRuntimeService` 自己的前台服务保活。
- **审批并发**：`ApprovalHost` 改为队列，并行审批不再互相覆盖，标题显示「还有 N 个待审批」；提交失败会把该审批放回队首。
- **用量统计**：deadline 截断的会话不再写 `updatedAt`/`refreshed`，保持 `complete:false` 并保留 cursor，App 会继续续扫，避免大会话永久少算；新增 gateway 用例覆盖截断续扫。
- **Android 资源**：`HtmlPreviewActivity.onDestroy` 释放 WebView；`RuntimeChannel` 的 `logs`/`codeGraphInfo`/`setCodeGraphEnabled`/`deleteCodeGraphComponent` 移出主线程，`host.log` 改为按字节读尾部 256 KB，CodeGraph 组件大小计算加缓存。
- **网关内存**：`toolCalls` 在 `tool/result` 后删除并限制 2048 条，`api-session/removed` 同时清理 titles/modelCheckedEpoch；上传/下载暂存状态加 5 分钟 TTL，下载 eof 后立即释放，图片上传不再 base64 往返（峰值内存约减半）。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 131/131；gateway `npm test` 111/111 + build。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.2-build2026113011-x64.apk` 已构建并验证；arm64 未构建（真机待验）。

### build 2026113011（升级路径 pnpm-lock 修复；gateway 0.1.51 / runtime android-93）

- 验证 3010 时发现旧 profile 的 `pnpm-lock.yaml` 存在历史损坏：`@leichtgewicht/ip-codec@2.0.5` 条目里写的是 `tarball: file:gateway.tgz` + `version: 0.1.46`。pnpm 报 `ERR_PNPM_RESOLUTION_SHAPE_MISMATCH`，覆盖安装时插件 provisioning 会失败并回退预置 node_modules（Host 仍能启动，但每次升级都跳过 `pnpm install`，锁文件也不会自愈）。
- `DshRuntime.provisionPlugins()` 现在在运行 pnpm 前就地修复该精确块：恢复 ip-codec 的正确 integrity，并按当前 `gateway.tgz` 的 SHA-512 与实际网关版本重写 gateway 条目；用户自装插件的其他条目保持不变。
- x64 验证：删除 `.installed` 触发重新 provision 后 `pnpm install exit=0`，gateway 0.1.51 / runtime android-93 正常启动。

## [1.7.1] - 2026-11-30

### build 2026113001（P0 信任边界修复：Android shell fail-closed + Key 加密 + 读路径/外发管控；gateway 0.1.49 / runtime android-90）

- 依据《DSH 移动端 Agent 架构审计》（2026-11-30）修复三个 P0 项，不改变模型、提示词或正常工具语义。
- **P0-1 Android shell fail-closed**：`dsh-bash-sandbox` 在 `process.platform === "android"` 且模式不是 `danger-full-access` 时直接以 `SANDBOX_UNAVAILABLE` 拒绝执行，不再把原始 argv 交给 App UID。只读、工作区可写、自主模式下 bash（含后台 job）均被拒绝；完全访问保持原行为。错误消息明确提示改用完全访问或 path-fenced 文件工具。
- **P0-2 Key 移出明文路径**：
  - 新增 `SecretStore.kt`：`model_key_*` / `search_key_*` / `model_api_key` / `deepseek_search_api_key` 用 Android Keystore 的 AES-256-GCM 加密后写入 SharedPreferences；旧明文在读取/启动时迁移。Keystore 失败时 fail-closed，不回退明文。
  - `dsh-fs-sandbox` 增加读路径 denylist：`shared_prefs/`、`/proc/*/environ`、`local-connect.json`、`.device*.json`、`dsh_runtime.xml`；`read`、`read_image`、`list` 均拒绝。
  - `dsh-tool-fs-search` 在启动 ripgrep 前检查同一 denylist，覆盖 `glob` / `grep` 绕过 `ctx.fs` 的路径。
  - `web_fetch` 在 Android 非完全访问模式下必须经过 App 审批栏（URL 查询串在审批理由中脱敏）；`dsh-web-fetch-http` 拒绝字面 loopback/private/link-local 目标，避免 SSRF。
- **P0-3 权限文案对齐**：`变更前确认` 更名为 `工作区可写`，描述改为「工作区内直接改，越界或提权才询问」；只读/自主模式标注命令不执行；完全访问标注无沙箱限制。权限底部弹层新增 Android 无 shell 沙箱警示，切换非完全模式时 SnackBar 明确提示 bash 已禁用。计划模式仍是独立开关。
- 新增构建门禁：`tools/zip_runtime.py --require-security-boundary` 校验 5 个运行时补丁标记；`tools/p0/patch_security_boundary.py` 可幂等重放（`.dsh-p0sec.bak` 不打包）。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 131/131；`compileDebugKotlin` 通过；runtime zip 重打并确认 5 个安全补丁。x64 模拟器 canary 验证见下。

### build 2026113009（审批栏架构修复 + 参数脱敏；gateway 0.1.50 / runtime android-92）

- 新增 `app/lib/features/approval/approval_host.dart`：直接监听 gateway 事件流并托管全局审批栏，放在 `MaterialApp.builder` 内、Navigator 之上；不再依赖 `AppController` 的 `AnimatedBuilder` 通知。修复 web_fetch 审批事件已到达 App 但审批栏不显示的问题。
- `ApprovalHost` 对 `web_fetch` 的 `argsPreview` 做查询串脱敏（只保留 host/path，查询值显示为 `?<redacted>`），审批栏和错误文案都不再回显可能含 Key 的 URL 参数；点关闭按「拒绝」提交，不再让工具悬空到超时。
- gateway 0.1.50 将 `security.approvalTimeoutMs` 默认值设为 25 秒（低于 web_fetch 30 秒工具预算），审批超时会先变成明确的拒绝/不可用，而不是工具超时；不再依赖可能被保留的旧 profile。
- 验证补充：x64 `zcode_test`（runtime android-92 / gateway 0.1.50）：`dsh_runtime.xml` 中所有 Key 均为 `enc:v1:`；`工作区可写` 下 bash 返回 `SANDBOX_UNAVAILABLE` 且 `/storage/emulated/0/dsh-p0-bash-canary.txt` 不存在；`read` 读 `shared_prefs/dsh_runtime.xml`、`grep` 搜 `shared_prefs` 均被拒绝；workspace 内 `write` 成功；`web_fetch` 审批栏显示 24s 倒计时、host/path + `?<redacted>`，点拒绝后工具返回 `not approved (rejected)`；`完全访问` 下 bash 在 workspace 创建 `p0-full-canary.txt` 成功（负向对照）。`flutter analyze` 仅 4 条既有 info，`flutter test` 131/131，gateway `npm test` 110/110。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.1-build2026113009-x64.apk`（SHA-256 `e47189d52fd3716aedcb4d49916ab271575ad2127df9c0d80135593361c6c649`，397,427,897 bytes）；arm64 `dist/dsh-mobile-standard-v1.7.1-build2026113009-arm64.apk`（SHA-256 `85b932b89b277bdf7c25ab0ed40d77e39581b0db766d18536283a4981a9ffaab`，397,216,023 bytes；真机待验）；源码 `dist/dsh-mobile-source-v1.7.1-build2026113009.zip`（449 files，SHA-256 见同名 `.sha256`）。

## [1.7.0] - 2026-11-28

### build 2026112908（上一尝试缓存：与已完成的助手消息去重；gateway 0.1.49 / runtime android-89）

- 2907 验证发现一个误显示：进程死亡前保存的 current 可能正是后来已完成的同一 attempt；重进时该轮 assistant/message 已在 snapshot 中，却又弹出「上次尝试未完成」。
- 2908 改为：ChatPage 初始化不立即展示 current，先等首个 snapshot；若最新 assistant 文本以缓存的 partial body（≥24 字符）开头，则认定是同一 attempt，清除 current、不显示；否则才提升为 previous 并显示。previous 槽仍优先展示。
- 卡片副标题仅在 reasoning 非空时显示「思考 N 秒」，避免只有正文时误标思考时长。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 131/131；x64 `zcode_test`：
  - 人工 current 缓存的 body 与新 assistant 文本前缀一致（46 字符）→ 打开会话不显示卡片，current 被清除；
  - 人工 current 缓存的 body 为不同内容（35 字符）→ 显示「上次尝试未完成 · 正文 35 字」，点「查看」弹层显示缓存的正文，不再误标「思考 N 秒」；
  - 真实慢流 mock 杀 App 后：SharedPreferences 中已保存 partial body（288 字）；重进时 snapshot 显示同一 attempt 已完成，2908 的前缀判定把它识别为同一轮并清除，不再重复弹卡。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.0-build2026112908-x64.apk`（SHA-256 `f236a5d18754eada8b909f96b23dee437a692bee7d51e9b5d071fc5052207626`，397,417,309 bytes）；arm64 `dist/dsh-mobile-standard-v1.7.0-build2026112908-arm64.apk`（SHA-256 `dab241308430047506d66b11e9f103309bec74bbe943dcb0858b646b98833384`，397,207,427 bytes；真机待验）；源码 `dist/dsh-mobile-source-v1.7.0-build2026112908.zip`（SHA-256 `e5bee379d42f4a50b7441a65115138c7f1f6dfd8a3c9605d58a68abf624aeac5`，443 files）。

### build 2026112907（后台/重启保留上一尝试的思考与正文；gateway 0.1.49 / runtime android-89）

- 新增 `app/lib/features/chat/attempt_cache.dart`（`AttemptCacheStore` + `CachedAttempt`）：按 sessionId 在 SharedPreferences 保存 `current`/`previous` 两个尝试槽，reasoning/body 各截断到 24,000 字符。
- 流式期间每 1 秒节流落盘当前尝试（`_scheduleAttemptCacheSave`），并在 App 进入后台/页面 dispose 时立即 flush；进程被冻结/杀死后，已产生的思考和正文不再只存在于 isolate 内存。
- 当同一轮出现**新的 attempt**（attemptId 变化）或 turn 以错误结束时，把旧 attempt 提升为 `previous` 并显示「上次尝试未完成 · 思考 N 秒 · 正文 N 字」卡片；完成并收到 `assistant/message` 时清除 current，previous 保留。
- 卡片可点「查看」打开只读底部弹层（思考 / 正文 SelectableText），可关闭（清除 previous）；超过 24 小时自动失效。ChatPage 初始化时恢复缓存；若 previous 与 current 同时存在，优先展示 previous（被替换的旧尝试），清除 current。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 131/131（新增 4 项缓存单测）；x64 `zcode_test` mock 慢流杀 App 后重进应显示「上次尝试未完成」并可在弹层看到部分正文（见下）。
- 产物：x64/arm64/源码见下。

### build 2026112906（断线后会话失联最终修复；gateway 0.1.49 / runtime android-89）

- 最终修复组合：
  - 任何进入 `connected` 的转换都强制 `session.follow(force: true)`（不再依赖页面是否见过首次连接）；
  - `client.resync` 也强制 follow；
  - `_deliver` 收到 prompt ack 后执行 `_ensureLiveFollowAfterPrompt()`，**force follow**。原因：Host 重启后的冷会话 follow 句柄可能停在已释放的 observation 上，看似 active 却收不到新 turn 事件，非 force follow 会复用它（实测 `durationMs=1`）；prompt 已启动 turn 后强制新建订阅即可绑定 live session 并恢复事件。
- 验证（x64 `zcode_test`，诊断构建 2905）：
  - 新会话正常发送：`session.message` user/assistant 均到达，`[chat] msg` 两条；
  - 杀掉 Host → 自动重启 → 重连后发送「afterkill」：`session.follow(force)` 后收到 `session.snapshot items=5 running=true`、`session.message` user/assistant、`session.turn`；UI 可见 `afterkill` 用户气泡与新的助手回复（内容与旧 mock 回复相同）。
  - 2902/2903 的中间验证：重连 follow 存在但冷句柄不产生 turn 事件；非 force 后置 follow 复用死句柄，均被本构建修正。
- 诊断专用无条件日志已在 2906 移除；`flutter analyze` 仅 4 条既有 info，`flutter test` 127/127。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.0-build2026112906-x64.apk`（SHA-256 `f24a63aeadf59a7c220d8fc15837b2e0e20b19eccf47760184620c8e8c2ca89a`，397,407,861 bytes）；arm64 `dist/dsh-mobile-standard-v1.7.0-build2026112906-arm64.apk`（SHA-256 `9d2c43f62dbd48cbf109747ac5bc1c65179370758b9f7a4ec4880ef5d4aef3f4`，397,198,587 bytes；真机待验）；源码 `dist/dsh-mobile-source-v1.7.0-build2026112906.zip`（SHA-256 `2cfe5268632c502264131dd1ba62e39935daacfe575773cb1c2bbf7b84038167`，442 files）。

### build 2026112905（诊断构建：sessionId/快照/消息日志；不发布）

- 2904 已确认 WebSocket 事件到达 Flutter（`[dsh] evt session.snapshot/session.message/session.assistant`），但 UI 未显示新消息。
- 本构建增加 `_onEvent` 的 sid/本页 sessionId、`_applySnapshot` 的 items/running、`_applyMessage` 的 role/len/key 日志，用于判断是事件被 sessionId 过滤、快照未合并，还是列表/滚动问题；定位后移除。

### build 2026112904（诊断构建：事件/快照日志；不发布）

- 2903 x64 验证仍出现「服务端 turn 完成但 App 不显示」：prompt ack 后 `session.follow` 返回 `durationMs=1`（复用句柄），说明句柄在冷会话场景下仍可能收不到新 turn 事件。
- 本构建仅在 `MobileClient._onRaw` 与 `ChatPage._onEvent` 加无条件 `debugPrint`，用于确认 WebSocket 事件是否到达 Flutter、以及 snapshot 是否被处理；验证完成后移除并出最终构建。

### build 2026112903（发送成功后重新校验 follow，补上冷会话/已结束句柄；gateway 0.1.49 / runtime android-89）

- 2902 验证发现：重连后确实重新调用了 `session.follow`（audit 有记录），但该 follow 是在 Host 重启后的冷会话上建立的；发送 prompt 后服务端 turn 正常完成（会话日志有 `user/message`/`assistant/message`/`turn/end completed`），App 却没有收到事件，UI 仍停在旧消息。说明重连后的 follow 句柄可能在冷会话快照后结束，或未继续绑定新 turn。
- 2903 在 `_deliver` 收到 prompt ack 后调用 `_ensureLiveFollowAfterPrompt()`：非 force `session.follow`。网关对仍活跃的句柄直接复用（正常 mid-turn 发送无额外快照），对已结束/不存在的句柄则新建并补 snapshot，从而让新 turn 的事件进入 App。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 127/127；x64 `zcode_test` 重连后发送 mock 消息应显示用户/助手消息（见下）。
- 产物：x64/arm64/源码见下。

### build 2026112902（断线重连重新订阅修正：任意 connected 转换都 force follow；gateway 0.1.49 / runtime android-89）

- 2901 的首版修复用 `_everConnected` 判断重连，但会话页通常在 App **已经 connected** 后才打开，页面从未收到第一次 `connected` 通知，导致首次断线时 `_everConnected` 仍为 false，`_scheduleFollowAfterConnect` 继续因 `_snapshotReceived` 跳过 follow。x64 模拟器实测：杀掉 Host 后重连，audit 只有 `sys.resume/session.list`，没有 `session.follow`；随后发送消息只显示「已发送，等待开始」。
- 2902 改为：任何进入 `connected` 的转换都调用 `_scheduleFollowAfterConnect(force: true)`（不再依赖 `_everConnected`），并在 `initState` 记录页面打开时的 `_client.isConnected`；新 socket 一定重新 `session.follow`，snapshot 重新写入 `_running`/turn 状态。`client.resync` 同样 force follow。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 127/127；x64 `zcode_test` 杀 Host → 自动重启 Host → 重连后发送 mock 消息应恢复（见下）。
- 产物：x64/arm64/源码见下。

### build 2026112901（首版断线重连重新订阅尝试；gateway 0.1.49 / runtime android-89）

- 首版尝试：重连时用 `_everConnected` 判定并 force follow；x64 模拟器验证发现页面在已连接状态打开时该标记不成立，首次断线仍跳过 follow，未作为最终产物。

### build 2026112901（断线重连重新订阅 session.follow；gateway 0.1.49 / runtime android-89）

- 修复「问完一句后断线，再发消息显示已发送/等待开始但不生效」：`ChatPage` 现在在**每次新 WebSocket**（真实重连）上强制 `session.follow(force: true)`，不再因为 `_snapshotReceived == true` 跳过订阅；新增 `_everConnected` 区分首次连接与重连，首次连接仍走原防重复逻辑。
- `client.resync` 事件也改为 force follow，覆盖 Host 重启/事件游标落后场景。
- 新订阅返回的 snapshot 会重新写入 `_running`/turn 状态，避免旧 `_running` 导致后续消息被误判为 mid-turn steer。
- 验证：`flutter analyze` 仅 4 条既有 info；`flutter test` 127/127；x64 `zcode_test` 断线重连 + mock 对话验证（见下）。
- 产物：x64/arm64/源码见下。

### build 2026112803（本机 DSH 启动：退出码 75 自动接管/清理；gateway 0.1.49 / runtime android-89）

- 现象：本机运行时日志出现「本机 DSH 进程已退出（退出码 75）」。75 是网关的单实例保护（`HOST_ALREADY_RUNNING`）：`host.lock` 被另一个存活 Host 持有，新 Host 为避免双实例写会话主动退出；旧实现只把它当普通退出码显示为错误。
- `DshRuntime.start()` 现在遇到 75 会：先最多等待 5s 接管已就绪的旧 Host（状态「已接管本机 DSH（pid …）」）；否则清理旧 Host 后重试一次启动。
- `cleanupStaleHosts()` 改为先扫描 `/proc` 中属于本运行时根目录的 `dsh/lib/bin.js` Host 进程（覆盖 `local-connect.json`/`host.lock` 缺失或过期的情况），再合并锁文件/连接文件中的 pid；`host.lock` 仅在持有者存活且**可证明不是 DSH Host**时才删除，避免误删正在启动的 Host。
- 重试仍返回 75 时给出明确文案「已有本机 DSH 在运行（退出码 75），请稍后重试或重启 App」，不再显示模糊的进程退出。
- 验证：`compileReleaseKotlin` 通过；x64 `zcode_test` 复现与修复对照：
  - 旧 2802 + `host.lock` 指向存活的非 Host 进程（root `sleep`，pid 6446）+ 删除 `local-connect.json`：UI 复现「本机 DSH 进程已退出（退出码 75）」。
  - 新 2803 同一场景：日志 `DshRuntime: removing stale host.lock held by non-host pid=6446`，随后 `local-connect pid=6964 token-ok`，进入首页「今天想做什么」，75 不再出现。
  - 说明：显式的「收到 75 后接管/重试」分支未在模拟器强制触发（本次由启动前清理直接解决），由 Kotlin 编译与代码路径覆盖。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.0-build2026112803-x64.apk`（SHA-256 `ac3fcaca3210ceb918926d16387641be27874809254dcef23614d3d90b2e5d43`，397,407,613 bytes）；arm64 `dist/dsh-mobile-standard-v1.7.0-build2026112803-arm64.apk`（SHA-256 `41cc571fa451810fc3ffbb2842bbb922dd3c341b5a6bcd684560c62fc2383451`，397,198,251 bytes；真机待验）；源码 `dist/dsh-mobile-source-v1.7.0-build2026112803.zip`（SHA-256 `102a02c81e8c4b858416a64e7623d889d78a01c22b2e36ab607335d01b3915e4`，442 files，不含 `.secrets`/运行时状态）。
### build 2026112802（KaTeX 许可补充后重建；gateway 0.1.49 / runtime android-89）

- 2801 首次构建后补齐第三方许可：新增 `app/assets/fonts/licenses/Apache-2.0-flutter_math_fork.txt` 与 `MIT-KaTeX-fonts.txt`，启动时通过 `LicenseRegistry` 注册「smart_latex 内置 KaTeX 引擎（flutter_math_fork）」与「KaTeX 字体」，App「开源许可」页可见；Flutter 自动生成的 NOTICES 只包含 smart_latex 自身 MIT 许可，不包含这两份随包许可。
- 功能与验证同 2801（模拟器验证使用 2801）；2802 为最终 x64/arm64 产物。
- 产物：x64 `dist/dsh-mobile-standard-v1.7.0-build2026112802-x64.apk`（SHA-256 `8b7f34106d260331547b4fb6fb5529736037a06f8efb751e411f39c662ba30da`，397,407,161 bytes）；arm64 `dist/dsh-mobile-standard-v1.7.0-build2026112802-arm64.apk`（SHA-256 `e184129485c5c3830e03917c102bc6c7b7049ab57dc895bcff193a37f85d3ff7`，397,197,795 bytes；真机待验）；源码 `dist/dsh-mobile-source-v1.7.0-build2026112802.zip`（SHA-256 `748a96103b472eaad2228af1eefb3db93efadc6e8ba941f1f9b1e84ffb1adc87`，442 files，不含 `.secrets`/运行时状态）。

### build 2026112801（KaTeX 数学公式渲染；gateway 0.1.49 / runtime android-89）

- 新增 `smart_latex 2.1.0`（内置已修复 Flutter 兼容问题的 `flutter_math_fork` KaTeX 引擎与全套 KaTeX 字体，字体随包许可为 MIT/Khan Academy），公式不再以原始 TeX 源码直接显示。
- 新增 `app/lib/ui/markdown_math.dart`：`DshMarkdownBody` 统一包装 `MarkdownBody`，自定义语法支持行内 `$...$`、`\(...\)` 与 display `$$...$$`、`\[...\]`；货币规则对齐 remark-math/pandoc（`$20 和 $30` 不误判为公式），`\$` 保持字面；块级公式先向前探测闭合再消费，未闭合时不会吞掉后文；代码围栏内的 `$$` 不参与解析。
- 行内公式通过 `WidgetSpan` 合并进段落 `RichText`，保留正文断行与选择；块级公式居中、超宽可横向滚动；非法 TeX 先经 `sanitizeLatex` 修复，失败时回退原始文本而不是抛出。
- 接入聊天助手消息、技能详情、插件详情、插件市场详情四处 Markdown；聊天流式输出 `_liveBlock` 改用 `SmartLatexText`，生成过程中已闭合的公式即时渲染。
- 测试：新增 `app/test/markdown_math_test.dart` 10 项（行内/块级/TeX 定界符/货币/转义/代码围栏/非法 TeX/未闭合/1.3× 字体缩放/链接透传）；`flutter test` 127 项全过，`flutter analyze` 仅原有 4 条 info。
- 验证：新增 `tools/mock-math-server.cjs`（OpenAI 兼容确定性 SSE mock，`--delay` 可调）用于端到端渲染检查。
- x64 `zcode_test` 实测（build 2026112801，仅模拟器，未触碰真机）：
  - 安装后本机 runtime android-89 重新解压、Host 启动；临时模型配置指向 `http://127.0.0.1:18080/v1`（`adb reverse`）与 `math-mock`，`model-config.yml` 正确生成。
  - 最终消息：行内 `$E=mc^2$` 与 `\(a+b=c\)` 按 KaTeX 字体排出行内公式；`$$E=mc^2$$` 与多行 `\frac{a+b}{c-d}=\frac{\sin\alpha}{\cos\beta}` 居中显示；`\[...\]` 内的积分与 `\begin{pmatrix}` 正常；`$20 和 $30`、转义 `\$99` 保持字面；代码围栏内的 `$$\frac{1}{2}$$` 保持源码；非法 `$\frac{$` 回退为文本且不崩溃；超宽求和/连乘公式在卡片宽度内显示（可横向滚动）。
  - 流式阶段（slow mock）：已完成的行内公式即时渲染，未闭合的 `\(` 保持原始字符、无异常；正文中的 `**` 仍按原流式行为显示为源码。
  - 测试后恢复模拟器原 `dsh-local` prefs、移除 `adb reverse`、停止 mock，未连接/安装到真机。

## [1.6.1] - 2026-11-25

### build 2026112612（P2 收尾：workflow typed result + run journal + replay；gateway 0.1.49 / runtime android-88）

- `workflow` 新增 `result_schema`：起跑前校验 schema 合法，结束后按 dsh value-schema 子集逐路径校验最终返回值，违规抛 `ToolOutputError`；前台记录 run，后台 job 失败详情同理。
- 每次 workflow 运行自动写 run record 到 `$DSH_HOME/workflows/runs/<runId>.json`（meta/script/args/resultSchema/status/result/journal），渲染文本追加 `Run id:` 让模型可继续引用。
- 新增 deferred 工具 `workflow_resume`：按 run id 重放；journal 在 `dsh-workflow-ptc` 父侧按 `(scriptHash, prompt, schema, provider, model, occurrence)` 缓存 `agent()` 结果，命中则短路（不启动子模型），`replay_only`（默认 true）下 miss 明确报 replay diverged。
- 实现：`tools/p3/patch_workflow.py`（精确锚点、`.dsh-p3.bak`、幂等、`--check`/`--revert`）、`tools/p3/mock-workflow-server.cjs`；`zip_runtime.py --require-workflow-journal` 门禁。runtime zip 重打（23676 files / 136,739,905 bytes）。
- 边界：journal 只重放子 agent 的最终结果，不重放子 agent 内部的工具副作用；并发 `pipeline()` 下同 prompt 的 occurrence 顺序可能变，内容键不匹配会显式 miss；vm 非安全边界等限制沿用引擎原有约定。
- 验证：静态 syntax/import OK、patch check OK；x64 `zcode_test` E2E 待验。
- x64 `zcode_test` 实测（build 2026112612）：
  - typed 成功：父会话 `tool_search` 加载 `workflow`/`workflow_resume` → `workflow` 脚本 `await agent("WF-ASK")` 子会话返回 `WF-CHILD-OK`，最终 `{"text":"WF-CHILD-OK"}`，渲染文本含 `Run id: c1d39a69…`，run record 落盘 643 bytes。
  - replay：`workflow_resume(run_id=c1d39a69…, replay_only:true)` 新 run `e51d0d5e…` 返回同一 value；mock 日志中 `WF-ASK` 子请求只出现 **1 次**，重放没有发起第二次子模型请求；resume record 696 bytes。
  - typed 失败：脚本 `return {text:123}` + string schema → tool 错误 `tool "workflow" returned invalid output: "result.text" must be a string`。
  - 测试后恢复原 `dsh-local` 配置，mock/forward/临时会话文件已清理。
- 产物：x64 `dist/dsh-mobile-standard-v1.6.1-build2026112612-x64.apk`（SHA-256 `48d676ab8bddeb4118918d26eca7b2da240ce7ff2c48d27c23fbaadd85df7113`，404,254,574 bytes）；arm64 `dist/dsh-mobile-standard-v1.6.1-build2026112612-arm64.apk`（SHA-256 `26aa43a9a70dca33b81018ebe05fea4cc07e30921d5558d881a03078839cd8cb`），真机待验。

### build 2026112611（P2 修正：pendingInput 归一化；gateway 0.1.49 / runtime android-86）

- `session_wait` 的 `pendingInput` 之前把 `false` 也当成"有等待输入"（`!== undefined && !== null`）；现在统一归一化：`true`/非空对象才算 pending，`false`/`null`/空对象为 false。
- 用确定性 mock 重跑 P2 链（`tools/p2/mock-session-server.cjs`）：父会话 `tool_search` 加载 4 个 session 工具 → `tool_call` 依次 `session_list` / `session_create` / `session_wait` / `session_read`，子会话真实回复 `CHILD-OK`，父会话最终 `SESSION-E2E-OK`；会话日志确认 create 返回 `session-330c5bd6…`、wait 拿到 `latestAssistant:"CHILD-OK"`、read 读到子会话消息。
- runtime zip 重打（23674 files / 136,713,495 bytes）；最终 P2 构建。
- x64 `zcode_test` 设备验证（build 2026112611）：确定性 mock 下父会话 `tool_search` 加载 4 个 session 工具 → `session_list` → `session_create`（子 `session-68ac8a41…`）→ `session_wait`（`reason:"idle"`、`pendingInput:false`、`latestAssistant:"CHILD-OK"`）→ `session_read`（读到子会话消息）→ `SESSION-E2E-OK`；子会话独立回合返回 `CHILD-OK`。测试后恢复原 `dsh-local` 配置。
- 扩展覆盖（同 build，`tools/p2/mock-session-modes.cjs`）：fork 场景 `session_create` 得 child1（`80d534c1…`，CHILD-OK）→ `session_fork` 得 child2（`6fe1c6b3…`，`sourceSessionId` 正确）→ wait `latestAssistant:"FORK-OK"` → `FORK-E2E-OK`，child2 日志保留 seed 的 CHILD 轮次并新增 FORK 轮次；send 场景 child（`ee972b73…`）先 CHILD-OK，`session_send(queue)` 后 wait `latestAssistant:"SEND-OK"`，`session_read` 读到新轮次 → `SEND-E2E-OK`。至此 create/fork/send/wait/read/list 六条路径有端到端证据，interrupt 由单测覆盖。
- 产物：x64 `dist/dsh-mobile-standard-v1.6.1-build2026112611-x64.apk`（SHA-256 `86ba4d69b89e0fb8778a29acde39d384c32207f94f96977fc6e1e75a8e970662`）；arm64 `dist/dsh-mobile-standard-v1.6.1-build2026112611-arm64.apk`（SHA-256 `cb23bbc636aa0fbaa1750db07843326e6b4928b5fdd5f52bb4575d96cde2f18c`），真机待验。

### build 2026112610（P2 会话即工具；gateway 0.1.49 / runtime android-85）

- 新增七个模型侧会话编排工具（全部 `deferLoading: true`，经 `tool_search` 加载、`tool_call` 执行）：`session_list`、`session_read`、`session_create`、`session_fork`、`session_send`、`session_wait`、`session_interrupt`。
- 实现：`dsh-tools/lib/session-tools.js`（Cordis 插件，inject `tools/agents/sessionController/sessionQuery`），挂载在 `dsh-web-app` 的 `session-controller` 之后，package 增加 `./session-tools` export。
- 权限：复刻 `dsh-tool-session-query` 的保守规则——目标会话 `header.cwd` 必须与调用方严格相等；`create` 固定使用调用方 cwd，禁止跨工作区创建；`fork` 先授权源会话。
- 语义：`session_create/fork/send` 只投递不等待（`prompt` mode `queue`/`steer`，`requestId` 幂等）；`session_wait` 支持 any/all 与总超时，返回 `reason/running/pendingInput/queued/latestAssistant`；`session_interrupt` 走 `sessionController.cancel`（保留历史与 pending inbox）；`session_read` 只读 `sessionController.events`，不激活会话。
- 可复现：`tools/p2/patch_session_tools.py`（备份/幂等/`--check`/`--revert`）、`tools/p2/session-tools.js`、`tools/p2/test_session_tools.mjs` 单测、`tools/p2/mock-session-server.cjs` 确定性 E2E；`zip_runtime.py --require-p2-session-tools` 门禁。runtime zip 重打（23674 files / 136,713,430 bytes）。
- 验证：`test_session_tools.mjs` OK（list/read 过滤与越界拒绝、create→prompt、fork→prompt、steer、wait latestAssistant、interrupt）；x64 `zcode_test` 待验。

### build 2026112609（P1 修正：无 toolUpdate 路由真正丢弃 deferred schema；gateway 0.1.49 / runtime android-84）

- 发现并修复：`dsh-llm.projectToolUpdates` 在 `toolUpdate === undefined` 的路由（pi-ai openai-completions，含 mock/中转站/本地端点）会把 `deferLoading` 标志剥掉、把全部 44 个工具 schema 发给 provider，等于 P1 没生效。现在该分支直接过滤 deferred 工具，只发驻留 schema。
- mock OpenAI 确定性 E2E 验证：第一次模型请求 `tools=24`（修复前 44），模型按脚本依次触发 `tool_search(select:get_goal)` → `tool_call(get_goal,{})`，嵌套工具执行成功，最终返回 `P1-E2E-OK`；会话日志与 mock 日志双向确认。
- 端到端会话证据（`session-94e1ba70`）：`tool/call tool_search {query:"select:get_goal"}` → `tool/result` 返回 get_goal 定义文本 → `tool/call tool_call {name:"get_goal", input:{}}` → `tool/result {"goal":null}` → assistant `P1-E2E-OK`；mock 日志显示同一会话三次模型请求 `tools=24`。测试后已恢复设备原模型配置（`dsh-local` / `http://127.0.0.1:18321/v1`），模拟器上的临时 mock prefs 已还原。
- 产物：x64 `dist/dsh-mobile-standard-v1.6.1-build2026112609-x64.apk`（SHA-256 `24fd2549e7542f1b052a95708782c40929c9e30c44ba2211c595b2af6e39d823`，404,215,646 bytes）；arm64 `dist/dsh-mobile-standard-v1.6.1-build2026112609-arm64.apk`（SHA-256 `042a37faf9b51ea9d86261384bd727ccfe90f6b4d4e3fa79c168a434f99c2262`，404,010,024 bytes），真机待验。
- runtime zip 重打（23671 files / 136,700,977 bytes）；`--require-p1-deferred` 增加 `dsh-llm` 校验。

### build 2026112608（P1 修正：延迟 schema 不计入 token meter；gateway 0.1.49 / runtime android-83）

- `dsh-token-meter` 的 `estimateToolsTokens` 现在过滤 `deferLoading` 工具，避免把不进入请求的 schema 计入上下文预算而提前触发压缩；`zip_runtime.py --require-p1-deferred` 同时校验这一处。
- runtime zip 重打（23670 files / 136,671,713 bytes）。build 2026112607 只用于过渡构建、未安装；2608 是 P1 验证构建。
- 验证（x64 `zcode_test`）：`.installed`=`dsh-0.2.2-rc.1-android-83`，runtime 重新解包，Host 启动（`local-connect` token OK）；设备端 `dsh-tools/lib/deferred.js` 存在、`dsh-tools` 与 `dsh-base`/`dsh-token-meter` 均含 P1 标记；新建 `standard` preset 会话后解码 `session.v4.jsonl.zstd`，`request/header` 共 44 个工具：20 个 `deferLoading:true`（goal 3、schedule 4、session 查询 5、team 5、workflow、create_worktree），24 个驻留（含 `tool_search`/`tool_call` 与 fs/bash/search/subagent 等）；system prompt 含 `tool:deferred` 段并列出这 20 个名字。pi-ai 的 `toolsOf` 只在请求里发送非 deferred schema，因此这些定义不再进入每次模型请求；token meter 同步排除它们。按 header schema JSON 实测：44 个工具共 38,799 字符，其中 20 个 deferred 占 18,662 字符（48.1%；按 4 chars/token 约 4,666 token/请求），这部分 schema 不再进入模型请求。
- 说明：本轮本地模型未返回 assistant 事件，未做「模型主动调用 tool_search→tool_call」的端到端模型验证；插件行为由 `tools/p1/test_deferred.mjs` 单测覆盖（select/keyword/默认列表、嵌套执行、拒绝驻留工具、prompt 段）。
- 产物：x64 `dist/dsh-mobile-standard-v1.6.1-build2026112608-x64.apk`（SHA-256 `ff2ca6d5dc75fc88f5902da807bc4dd9d4bd819dda10de4188274c5f5220eff7`，404,186,382 bytes）；arm64 `dist/dsh-mobile-standard-v1.6.1-build2026112608-arm64.apk`（SHA-256 `0ba852ffccee120c3edb166d12cd244906ab3d5c163d8b90d1b0d7c977de8cfe`，403,980,756 bytes），真机待验。

### build 2026112607（P1 延迟工具加载；gateway 0.1.49 / runtime android-82）

- 新增模型驱动的延迟工具层（本地版 ZCode `LocalToolSearch` + `DeferredToolCall`）：`dsh-tools` 在注册时把 21 个低频工具标为 `deferLoading`（goal 三件套、schedule 四件套、session 查询五件套、agent team 五件套、`workflow`、`ralph`、`create_worktree`），pi-ai（openai-completions）本来就会过滤 `deferLoading` schema，因此这些工具的完整 schema 不再进入每次请求。
- 新增两个常驻工具：`tool_search`（`select:<name>` 精确选择或关键词匹配，返回定义文本）与 `tool_call`（按名执行 deferred 工具）。嵌套调用仍走完整工具管线（审批、guard、超时、沙箱升级都生效），并把嵌套的 `additionalContexts` 与 `concludeTurn` 转发给外层回合。
- 新增 system prompt 段 `tool:deferred`（order 3050）：列出当前会话可加载的 deferred 工具名与用法；没有 deferred 工具（如 local-chat 零工具 preset）时不输出。
- 可复现：新增 `tools/p1/patch_deferred_tools.py`（复制 `lib/deferred.js`、patch `dsh-tools` 注册点与 `./deferred` export、在 `dsh-base` 插入 `tool-deferred` row；`.dsh-p1.bak` + 幂等 marker + `--check`/`--revert`）与 `tools/p1/test_deferred.mjs` 单测；`zip_runtime.py` 新增 `--require-p1-deferred` 门禁。runtime zip 重打（23669 files / 136,669,991 bytes）。
- 驻留工具不变：fs/bash/search/web/skill/todo/jobs/subagent-control/ask/present/plan 仍直接可见；被延迟的是低频编排/查询/调度类能力。
- 验证：`patch_deferred_tools.py --check` OK；`test_deferred.mjs` 单测 OK（select/keyword/默认列表、嵌套执行、拒绝驻留工具、prompt 段不漏驻留工具）；x64 `zcode_test` 待验。

### build 2026112606（P0 模型指导层；gateway 0.1.49 / runtime android-81）

- 给 runtime 的模型可见指导做 P0 层升级（只改文案与压缩指引，不改 UI、不改循环语义）：`read` 强调绝对路径、按需 offset/limit、行号输出，以及「刚编辑过的文件不要复读验证」；`write` 明确覆盖前必须先读、局部修改用 `edit`；`edit` 明确读后改、`old_string` 精确唯一、需剥掉读出行号前缀、`replace_all` 语义；`bash` 增加「优先专用 read/grep/glob 工具」「每次 fresh shell，用 workdir 而不是 cd」；`glob/grep` 说明忽略规则与权限/文件链接集成。
- 压缩 checkpoint 改进：摘要改为「使用对话语言」而不是强制英文；新增「安全相关指令、权限约束、用户纠正逐字保留」规则；checkpoint 前言补充「摘要器没有看到保留的尾部消息，它报告尚未完成的事可能已经发生」，降低压缩后幻觉。
- 新增 `tools/p0/patch_model_guidance.py`（精确锚点、`.dsh-p0.bak` 备份、幂等 marker、`--check`/`--revert`）；`tools/zip_runtime.py` 新增 `--require-p0-guidance` 门禁并在打包时排除 `.dsh-p0.bak`；runtime zip 已重打（23665 files / 136,650,371 bytes）。
- 核实说明：移动端 runtime 树没有被桌面版的 `dsh-purge` 补丁污染——`repeat-tool-reminder`、`compaction-tool-result-pruner`、system prompt `in-history` 均为上游实现，审批/沙箱也未被旁路；因此本构建不需要「恢复」这些机制，只做内容层。
- 测试工具：`e2e-pair.mjs` 新增 `--ws-host`/`--ws-port`（配合 `adb forward` 连设备网关；设备 QR 广告 10.0.2.15，Windows 不可直连）；`e2e-session.mjs` 新增 `--preset`（建会话后 `session.selectAgentPreset`）；新增 `tools/p0/decode_session_zstd.mjs`（Node 24 公共 zstd API 解码多帧 `session.v4.jsonl.zstd`）。
- 验证：版本检查通过；x64 `zcode_test` 安装后 `.installed` = `dsh-0.2.2-rc.1-android-81`，runtime 重新解包，Host 启动（`local-connect` pid/token OK，`host.log` 记录 host start）；设备端 `dsh-tool-fs` 与 `dsh-compaction-basic` 均含 `dsh-mobile-p0-guidance`；新建 `standard` preset 会话后解码会话日志，system prompt 已按 TOOL_BASH → TOOL_READ → TOOL_WRITE → TOOL_EDIT → TOOL_GLOB → TOOL_GREP 顺序包含全部新文案（含「Do NOT re-read a file you just edited」）。测试 prompt 被接受，但本地模型首轮 90s 未返回，不影响 prompt 装配验证；压缩文案需实际压缩触发时才进入会话。
- 产物：x64 `dist/dsh-mobile-standard-v1.6.1-build2026112606-x64.apk`（SHA-256 `133170ab3e81b7e23c0e9c16ac6ce7c1369a0b609afc999936d24180f9803f63`，404,165,042 bytes）；arm64 `dist/dsh-mobile-standard-v1.6.1-build2026112606-arm64.apk`（SHA-256 `acd7b610d8f43ff8f37cfeb0ea385386c31fa8dde4944cdbfbde5ab7f8a55c1d`，403,959,416 bytes），真机待验。

### build 2026112502 / 2026112503 / 2026112601 / 2026112602 / 2026112603 / 2026112604 / 2026112605（设置 → 用量统计 + 本地纯聊天修复；gateway 0.1.49 / runtime android-80）

- 新增跨会话 token 用量面板：设置 → 核心 →「用量统计」，显示今天 / 7 天 / 30 天 / 全部的 token 总量、输入/输出/缓存命中、按小时（今天）或按天（其余）的趋势、按模型分组和最近会话明细。
- 网关新增 `usage.headline`（viewer，直接汇总会话摘要的 `tokenUsage`，供设置页副标题秒开）与 `usage.summary`（viewer，读取会话日志并按日/模型折叠）。
- 折叠规则：`assistant/message` 与 `compaction/summary` 的提供商上报 usage 计入；`request/header` 的 provider/model 用于中途换模型后的归属；fork 会话通过 `session/end-seed { inherited: true }` 跳过继承前缀，避免与源会话重复计数；子代理会话计入总量并标记。
- 性能：网关在 `$DSH_HOME/.dsh/mobile-gateway/usage-index.json` 维护增量索引（会话 cursor + 日/小时/模型桶），首次冷扫描按 6s 预算分片返回 `complete:false`，App 自动续扫；后续打开只读新增事件。日桶保留 400 天、小时桶 3 天，明细与响应各限 50/12 条。
- App：`usage_models.dart` 解析与格式化（万/亿、缓存命中、成本、时间），`usage_page.dart` 纯展示、黑白样式、无跳转；会话行不做点击导航。设置页副标题显示累计 token。
- 成本：新增官方供应商价格目录（`pricing-catalog.ts`，222 个模型 / 28 家，CNY/1M；USD 行按 6.678179 折算）：覆盖 OpenAI GPT、Anthropic Claude、Google Gemini、xAI、Mistral、DeepSeek、阿里/月之暗面/智谱/字节/腾讯/MiniMax/百度/小米/阶跃/商汤/讯飞/零一/百川/蚂蚁/NVIDIA/Meta 等；模型 ID 去标点归一化匹配，`gpt-6.2-astra`、`claude-opus-5-5`、`minimax-m3.1-flash` 等均可命中。DeepSeek 用谷价（高峰约翻倍）并补 `deepseek-v4-pro`；本地 GGUF 记 0。中转站（Open Design/OpenRouter/SiliconFlow/302.AI 等）、订阅制 coding plan 与免费网关 Agnes 不标价，用量显示「未定价」且不计入总额；footer 注明官方刊例价、DeepSeek 谷价/高峰口径。
- 数据说明：只统计提供商上报的 token；本地 GGUF 只上报输出与估算输入，缓存为 0。旧会话或无 usage 的会话显示为零。
- 本地纯聊天修复（2026-11-26 build 2026112603）：Agent Teams 默认把每个顶层会话当 Team Lead，`team:identity` 是 required context，即使 persona `complete:true` 也压不住；现在 `tool-agent-team` 支持 `skipPresets` 并跳过 `local-chat`。`working-directory` 的 required context 也会作为尾部 user 消息发给本地端点；新增 `skipContextPresets` 对 `local-chat` 返回空上下文，prompt 只剩 persona + 用户消息。
- 新会话在保存的模型为内置本地 GGUF 时由 App 自动以 `agentPreset: local-chat` 创建，避免“首轮后 preset 锁定、来不及选本地纯聊天”的 UI 空档。
- 消息页输入框上方的权限/插话/Agent 预设/学习 chips 保持单行，窄屏或大字体时横向滚动；上下文用量 chip 移到顶部模型名一行的右侧，不再挤占 composer 上方；composer 不再因 chips 换行而增高。x64 `zcode_test` 实测：2.3% 用量显示在模型名右侧，composer 上方只剩单行 chips，点击用量仍打开原用量卡片。
- x64 `zcode_test` 实测：模型服务保存内置本地 GGUF 后，首页发 hello 新建会话，preset chip 自动显示「本地纯聊天」；首轮回复 `Hello! How can I help you today?`，无 Team Lead / send_message / working-directory 文本；第二轮继续生成正常。会话日志确认 system 仅为本地 persona（283 字符），没有 runtime-context user 消息。arm64 已构建（`d70b0e95…16d2`），真机待验。
- 验证：网关 `npm test` 110/110（新增 13 条 usage 折叠/聚合/增量缓存/定价用例）；Flutter `analyze` 仅 4 条既有 info，`flutter test` 117/117（新增 4 条用量解析与格式化用例）。

## [1.6.0] - 2026-11-25

### build 2026112501（本地纯聊天模式；gateway 0.1.47 / runtime android-75）

- 修复本地端点 P0：`LocalModelServer` 在 `generation.done` 后结束响应；每次生成使用独立 job 流并由 runtime 关闭，不再让整个 HTTP 队列永久挂起。新增 180s 空闲超时、4MB 请求体上限；`/v1/models` 不再排在生成请求后面。
- 修复 DSH 本地消息链：`DshModelRuntime.generate` 完整透传 `messages`、`systemPrompt`、`topK/topP`；原生走 managed 前缀回放，DSH system prompt 和多轮历史不再被丢弃。
- 新增「本地纯聊天」agent preset：不挂工具、AGENTS.md、plan/delegation/web/compaction；`@local/dsh-local-tool-gate` 拒绝全局遗留工具（session_query/worktree/agent_team 等），保证纯聊天真的零工具。
- 内置本地模型强制 `contextWindow=4096`、`maxTokens=512`、`vision=false`，覆盖网关、标准版保存路径、特别版覆盖和旧配置迁移；本地端点返回 completion tokens 和估算 prompt tokens，供 DSH token meter 使用。
- 本地聊天服务端按 token 预算保留 system + 最近轮次；超长最新用户消息直接返回 400，而不是让原生静默截断。
- 验证：`dsh_model_runtime` analyze 0、`flutter test` 21/21；网关 build + `npm test` 97/97；app `flutter analyze` 仅 4 条既有 info、`flutter test` 113/113；app `:app:compileDebugKotlin` 通过。x64 本地聊天端到端验证见下一条。

## [1.5.1] - 2026-11-24

### build 2026112405（特别版可选用本地 GGUF；gateway 0.1.46 / runtime android-74）

- 问题：特别版把模型固定为 Open Design + Agnes 两个内置供应商，「模型服务」页只能在这两个模型之间切换；下载好的本地 GGUF 无法选中，聊天目录里也不会出现。
- 特别版模型页新增「本地模型（内置推理）」分组：列出模型目录中的 llama.cpp 模型，显示 `已下载 / 下载中 / 未下载 / 下载失败` 状态，仅已下载（含可更新）的模型可选；提供「下载 / 管理」入口直达本地模型页。当前选择是本地模型时，页面会从 native `model_config` 恢复选中状态。
- Native 新增 `applySpecialEditionLocalModel`：把本地端点 `http://127.0.0.1:18321/v1` 写成 `local` provider 覆盖层，模型列表取所有已下载的本地模型，默认模型为当前选择，`vision=false`；切换后重启本机 DSH 并重连。
- 凭据：`llm-pi-ai` 要求每个 provider 的 `apiKeyEnv` 有值，否则请求前报 `MISSING_CREDENTIAL`。本地 provider 写入固定哑键 `dsh-local`（loopback 服务忽略 Authorization），切回内置供应商时再写入真实内置 Key。
- 网关 `0.1.46`：`models.configure` 对 `127.0.0.1` / `localhost` / `::1` 端点且未填 Key 的情况，改为写入哑键而不是 unset；标准版的 `dsh-local` 预设也能在空 Key 下工作；外部端点仍按原逻辑撤销旧凭据。
- 模型页文案更新：特别版不再是“只能在两个模型之间切换”，而是“内置模型 + 已下载本地模型”。
- 持久化：App 每次启动的 `applySpecialEdition` 如果发现本地 `model_config` 指向 `127.0.0.1:18321`，会保留用户选择，不再重置回 Open Design；切回内置供应商仍按原逻辑写入真实 Key。标准版的 `setModelConfig` 对 loopback 空 Key 也会写入哑键到 prefs，避免重启后 `MISSING_CREDENTIAL`。
- 验证：网关 `npm test` 97/97（新增 loopback 哑键与外部端点撤销凭据用例）；`flutter analyze` 0 errors；App `flutter test` 113/113；`dsh_model_runtime` analyze 0、`flutter test` 18/18；x64 特别版在 `zcode_test` 实测：模型页显示本地模型分组与「未下载」状态，选中一个就绪模型保存后 `model-config.yml` 写入 `127.0.0.1:18321/v1`、DSH 目录变为「内置本地 GGUF」；强制停止再启动后选择仍保留；旧会话自动从 `deepseek-v4.1-flash-eco` 迁移到本地模型；请求实际到达本地端点，返回模型加载错误而不是 `MISSING_CREDENTIAL`（测试用占位 GGUF，真实生成仍未验）；切回 Open Design 正常。
- 说明：本地模型仍受 731MB 下载与 CPU 推理限制；特别版切换本地模型会重启本机 DSH，正在执行的回合会中断，但会话历史保留。

## [1.5.0] - 2026-11-24

### build 2026112402（内置本地 GGUF 推理引擎 + 聊天接入；gateway 0.1.45 / runtime android-73）

- 本地推理：把 llama.cpp 官方 Android 示例（`examples/llama.android/lib`）的推理核心移植进 `packages/dsh_model_runtime`，替换原自研 JNI；新增 `nativeResetConversation` / `nativeProcessAssistantMessage`，按 OpenAI `messages` 前缀判断是否复用上下文，不一致时重置并按历史回放。预编译 `libdsh_llama.so`（arm64-v8a 9.6MB / x86_64 10.2MB，stripped，16KB 对齐）。
- 本地端点：新增 `LocalModelServer`（`packages/dsh_model_runtime/lib/src/local_server.dart`），在 App 内提供 `http://127.0.0.1:18321/v1` 的 OpenAI 兼容接口（`GET /v1/models`、`POST /v1/chat/completions`，支持 SSE/非流式，串行生成，惰性加载引擎）。
- App 接入：`modelRuntimeProvider` 启动/释放本地服务器；模型预设新增 `dsh-local`「内置本地 GGUF」（`http://127.0.0.1:18321/v1`，模型 `lfm25-1.2b-instruct`，可留空 Key）。DSH Host 可像普通 provider 一样选择它，聊天链路为：DSHM → DSH Host(Node) → 127.0.0.1:18321 → `:inference` 进程 → llama.cpp CPU。
- 模型管理：模型目录新增 `lfm25-1.2b-instruct`（LFM2.5-1.2B-Instruct-Q4_K_M，约 731MB，ModelScope 下载）；新增 GGUF 元数据解析 MethodChannel `parseGgufMetadata` 与 Kotlin/官方解析器移植。
- 引擎隔离：推理服务运行在独立 `:inference` 进程，OOM 不拖垮 App；下载仍走 `ModelDownloadService`。
- 发布构建修复：为 `dsh_model_runtime` 增加 `android/consumer-rules.pro`，保留 Gson 反射所需的 DTO、字段与注解；修复 release APK 中 R8 混淆导致 `GET /v1/models` 返回 `Abstract classes can't be instantiated! Class name: jm` 的问题（debug 正常、release 失效）。
- 继承 1.4.5 的会话修复：模型替换后旧会话自动迁移、冻结宿主 TLS 探活/自动重建、WebSocket 心跳、非聊天页全局恢复、运行时升级替换旧网关/结束孤儿宿主。
- 已知限制：本地端点仅 CPU 推理、一次一个请求；模型未下载时 `/v1/models` 返回空列表；`topK/topP/systemPrompt` 已透传但本地服务只设置 `temperature/max_tokens`；llama.cpp 为 MIT，随包分发时保留其许可证说明。
- 验证：`flutter analyze` 0 errors（4 条既有 info）；App `flutter test` 113/113；`dsh_model_runtime` analyze 0、`flutter test` 18/18；`dsh_model_runtime:compileDebugKotlin` 通过；x64 release 安装后 `GET http://127.0.0.1:18321/v1/models` 若模型未下载返回 `{"object":"list","data":[]}`，服务正常响应；APK dex 确认 `com.dshmobile.modelruntime.catalog.CatalogParser` 与 DTO 未被混淆，三份 APK 均含 `libdsh_llama.so` 与 `assets/model_catalog.json`；1.5.0 下旧会话与配对正常保留、本机 DSH 连接正常。
- 说明：本版 APK 体积因新增双 ABI 原生库和 GGUF 目录略有增加；`_handover_20261124/`、`_port_backup_20261123/` 为交接/移植快照，不进入源码包。

## [1.4.5] - 2026-11-23

### build 2026112302（会话坏死修复：模型切换迁移 / 冻结探活 / 全局自动恢复；gateway 0.1.45 / runtime android-73）

背景：后台冻结、划掉后台、退出后换模型三种现象表现不同，但都落在同一个状态：「Host 在纸面上还活着，会话已经不可用」。逐项定位到五个独立缺口：旧会话记录的模型被新配置移除后每轮 `UNKNOWN_MODEL`；Host 被冻结后端口仍监听、`start()` 误判 `RUNNING`；WebSocket 假连接没有心跳；非聊天页没有运行时监管；换模型重启 Host 后 App 不主动重连。

- 网关 `0.1.45`：
  - `models.configure` 替换 provider 配置后，自动把仍存活会话的 `modelSelection` 迁移到新的默认模型；`session.prompt` 前按 model epoch 校验一次（冷会话在发送前兜底迁移），避免旧会话永久 `UNKNOWN_MODEL`。
  - 迁移失败只记录日志，不阻断发送；真正不可用时仍由 App 的「模型服务」入口处理。
- App：
  - WebSocket 增加应用层心跳与 45 秒无响应判定；假连接（Host 冻结/事件循环卡死）会主动断开并重连，不再维持一个永远不回复的「已连接」。
  - 每次新建 WebSocket 都强制重新订阅；修复心跳重连后没有服务端订阅、聊天看起来「在线但不再更新」的问题。
  - 回到前台先做 `sys.ping` 探活；后台超过 5 秒再回来时，若会话仍在运行或订阅已丢失，直接用 `force` 重新订阅拿快照。
  - 本机模式增加 15 秒全局监管：即使停留在首页、设置或会话列表，Host 死掉也会在约 45 秒内自动拉起并重连。
  - 所有「重启本机 DSH」入口统一通过 `startLocalMode()` 重新连接并校验结果；特别版模型页重启失败时不再显示成功。
  - 会话页在 `SESSION_BUSY` / `SESSION_CORRUPT` 或多次订阅失败时新增「重启本机」并重试，不再只能派生副本；模型缺失错误直接显示「模型服务」入口。
- Android 运行时：
  - 接管宿主时拒绝 `T`（已暂停）/`Z`（僵尸）状态进程；`start()` 不再把已暂停宿主当作 `RUNNING`。
  - 新增 `restartIfUnresponsive`：用 loopback TLS 握手判断宿主是否真的能服务，冻结/卡死时强制结束并重建；`startLocalMode` 每次先探活。
  - 运行时升级时，如果本地 profile 仍是旧网关，直接用 APK 内置的 `@local/dsh-mobile-gateway` 覆盖并核对版本；离线 pnpm 安装失败也不会再静默沿用旧网关（此前这正是“网关修复装了但没生效”的隐藏路径）。替换运行时前会先结束上一进程遗留的孤儿宿主，避免新 App 继续接管旧运行时。
- 验证：网关 `npm test` 95/95；Flutter analyze 0 errors、`flutter test` 113/113；Windows mobiletest 真实 Host 上验证 provider 模型替换后，旧会话自动迁移到新默认模型并完成回合（`ONLINE-TWO`）；x64 `zcode_test`（API 35）实测：运行时 `android-71 → android-73` 升级后设备内网关确认为 `0.1.45`、会话与配对保留；换模型后旧会话自动迁移并回复 `ONLINE-TWO`；首页 `kill -9` 宿主约 15 秒自动重启；`SIGSTOP` 冻结宿主在首页约 105 秒自动重建，聊天页后台再回前台路径约 7 秒恢复；`am force-stop` 后重启并继续会话；App 内输入 `hello` 正常收到回复，历史与模型 chip 均正确。
- 说明：Host 重启会中断正在执行的轮次，日志会在下次恢复时闭合为「中断」，对话内容不丢失。

## [1.4.4] - 2026-11-23

### build 2026112301（学习模式追问改为 AI 判断；gateway 0.1.44 / runtime android-71）

- 反馈：实际体验后认为「每轮强制反问」太严格，希望把是否追问的决定权更多交给 AI。
- Gateway 0.1.44：移除 `agent/turn-stopping` 的强制 `study_ask` 注入；保留 pending 问题、同轮不可自判、先 judge 再换小问题等工具级门控。study policy 改为：由模型判断何时检验；纯元问题/解释请求直接回答，不把每轮做成测验；只有学习者刚作答/证明且能指出最小缺口时才追问。
- App：学习模式说明文案改为「需要检验时才会追问」；`study-grading` 技能的收尾改为条件式追问。
- 验证：mobiletest 真实模型，用户要求「只回复 OK，不要提问、不要调用工具」，模型回 OK 后立即结束，未被强制 `study_ask`；`study.state.phase=active`。
- 特别版同步重建，Open Design 仍为 `deepseek-v4.1-flash-eco`。

## [1.4.3] - 2026-11-22

### build 2026112201（课程工作区 + 按课程评分规则；gateway 0.1.43 / runtime android-70）

- App 新增课程管理：设置 → 模式 → 学习模式 → 课程；每门课程有名称、工作区、评分规则；支持新建、编辑、删除（删除只删 app 记录，不删工作区目录或会话）。
- 进入课程时，App 先把评分规则写入 `<workspace>/.dsh-study/rubric.md`，再创建学习模式会话；ChatPage 标题为课程名，工作区标签为课程工作区。
- Gateway 0.1.43：study policy 增加“工作区存在 `.dsh-study/rubric.md` 时先读取，并按课程分值表和范围评分，覆盖通用规则”；允许只读 `.dsh-study/` 文件，仍禁止 shell、web 和写文件。
- 验证：mobiletest 真实模型在 rubric 工作区调用 `read` 读取 `.dsh-study/rubric.md`，按其中“总分 77 分”回答 77；Flutter 113 tests 通过（含 3 个课程序列化测试）。
- 说明：课程记录存 SharedPreferences；rubric 同时写工作区供 Agent 读取；工作区不可写时会提示并退回通用规则。

## [1.4.2] - 2026-11-21

### build 2026112103（学习模式硬门控；gateway 0.1.42 / runtime android-69）

- Gateway 0.1.42：`study` 模式新增 `agent/turn-stopping` 硬门控。轮次即将结束时，如果没有 pending 问题、也没有本轮的 `study_judge(correct=true)`，控制器通过 `agent.steer` 注入一条 system-reminder，强制模型调用 `study_ask` 后再结束；同一 turn 只强制一次，避免与模型的正常收尾冲突。
- 触发条件：学习模式激活；phase 不是 awaiting_answer（或没有 pending）；本轮没有通过判定；同一 turn 未强制过。
- 验证：mobiletest 真实模型，用户明确要求「只回复 OK，不要提问，不要调用任何工具」。模型先回 OK，约 6.7 秒后 turn-stopping 注入提醒，模型调用 `study_ask` 并进入等待作答；`study.state.phase=awaiting_answer`。
- 说明：提醒的 source.kind='study-mode'，网关严格过滤，不会出现在手机聊天记录；这是模式行为，不是用户消息。

## [1.4.1] - 2026-11-21

### build 2026112102（聊天图片回显；gateway 0.1.41 / runtime android-68）

- Gateway 0.1.41：`session.message` 的用户消息新增 `images[]`（attachmentId / mediaType / bytes / width / height / name，来自 prompt image block）；新增 `session.attachment`（viewer）按引用读取持久图片并返回 base64。只有图片、没有文字的 prompt 不再被网关丢弃。
- App：用户气泡按图片引用异步拉取并显示 84×84 缩略图，空文本的图片消息也能显示；点击缩略图打开可缩放预览。缩略图走 `session.attachment`，重连和回放后仍在。
- 验证：mobiletest 两图 prompt 的 user message 含两个 image ref，`session.attachment` 分别返回 102084 / 294160 字节 base64；x64 debug 在 `zcode_test` 上发送两张图后，用户气泡显示两张缩略图（模型因无 Key 报错不影响消息与缩略图）。
- 说明：缩略图按需读取并缓存，不把 base64 放进 session 事件或 wire。

## [1.4.0] - 2026-11-21

### build 2026112101（学习模式 + 多图答卷；gateway 0.1.40 / runtime android-67）

- 学习模式：照 DSH plan mode 实现的 per-session 模式，不是第五个 Agent 预设。可在任意预设上叠加、会话中途进入/退出；`study` projection 持久化 `active / phase / pendingQuestion / attempts / lastVerdict`，重连与重启后恢复。
- 模式提示与工具：`study:policy` section 只在激活时注入；新增 `study_report`（评分卡）、`study_ask`（问题卡并置待答）、`study_judge`（判定）三个工具；`/study` 命令；`study.capabilities / state / setMode` RPC。
- 判定门控：同一轮不能 judge 自己刚提的问题；用户新一轮必须先 judge 才能换更小问题；待答轮次注入一次提醒。真实模型首测曾自问自判 7 次，这两条门控是修复。
- App 入口：设置页新增「模式」分组与学习模式页；新会话 workspace picker 增加「标准 / 学习」；会话内增加学习 chip 与待答横幅；评分 / 问题 / 判定三类 native 卡片从 `session.tool` 的 JSON result 渲染，总分由逐题分求和。
- 多图答卷：`file.upload.start` 支持 `mediaType`，图片走 Host `uploadImageStream`；`session.prompt` 支持最多 6 个 `attachments`；App 文件选择改为多选，按扩展名识别 JPEG/PNG/WebP/GIF，输入区显示可移除的附件 chips。
- 评分规则：新增内置技能 `study-grading`，固定逐题分值表、核心逻辑错误 0 分、缺一步扣分、机制级诊断、四维评分与 `study_report` payload 规则。
- 验证：gateway 93/93；Flutter 110/110（含 2 个卡片 widget tests）；x64 debug 在 `zcode_test` 上验证设置入口、学习页、新会话选择、会话 chip、问题卡/待答横幅/判定卡；`mock-study.cjs` 跑通 ask→judge 与两张图上传。arm64 真机未连接，未做真机验收。
- 说明：聊天记录暂不 thumbnail 回显已发送的图片，只在上传前显示 chips；post-step 硬门控仍以 pre-step 提醒 + 工具级顺序门控实现。

## [1.3.4] - 2026-11-20

### build 2026112007（会话工作区/置顶归档 + HTML 网页预览；gateway 0.1.37 / runtime android-64）

- 会话列表：按 DSH Workspace 分组；Host 没有工作区记录时用 `cwd` 匹配 App 工作区；仍无归属的会话显示「未分组」。行内增加置顶标识，抽屉历史显示所属工作区。
- 会话操作：行内 `...` 或长按提供置顶/取消置顶、重命名、归档/取消归档、分叉副本、复制 Session ID；「全部/运行中/今天」默认排除已归档，新增「已归档」过滤。归档运行中的会话前提示停止任务，并透传 `stopActivity`。
- Gateway 0.1.37：新增 `workspace.list / pinSession / unpinSession / archiveSession / unarchiveSession / rename / delete`，读取 Host `workspaceRegistry` 并通过 `workspaceController` 写入；`file.stat` 返回 `workspaceRoot`，供本机 HTML 预览定位会话目录。
- HTML 预览：文件链接和「工作区文件」中的 `.html/.htm/.xhtml` 改由原生 `HtmlPreviewActivity` 渲染。主文档按 UTF-8 读取后以 `loadDataWithBaseURL` 载入，相对 CSS/JS/图片通过自定义 https origin 拦截为工作区内的 canonical 文件；禁用 file/content 访问和 JS 桥，主文档注入 CSP，外链交给系统浏览器；预览失败时回退纯文本。
- 外链：聊天 Markdown 中的 `http(s)` 链接改由系统浏览器打开。
- 验证：x64 `zcode_test` 上确认三个工作区分组、置顶图标/排序、归档/取消归档与「已归档」过滤、归档菜单不再显示置顶；HTML 样例的 CSS 背景、SVG 和 `script.js` 均生效，外链打开 Chrome；抽屉版本显示 1.3.4 (2026112007)。网关 93/93、Flutter tests 108/108、analyze 0 errors。
- 说明：DSH 0.2.2-rc.1 没有删除会话 API，本版本以归档替代；删除工作区仅移除登记，不删目录/会话。

### build 2026112008（App 字体：Allo ROND 100 + 寒蝉全圆体）

- Flutter UI 统一为 Allo（ROND 100，400/500/600/700 静态实例）排第一、寒蝉全圆体作为中文 fallback；中文全角标点由寒蝉出字，代码/终端保留 monospace 并补中文 fallback。
- 主题、AppBar、输入框、SnackBar、聊天/技能/插件 Markdown 全部接入；关于页新增「开源许可」，注册 Allo 与寒蝉的 OFL 许可。
- 字体来源、生成参数与许可见 `app/assets/fonts/README.md`；Allo 1.0.3、ChillRoundF v3.0，均为 SIL OFL 1.1。
- 验证：x64 `zcode_skills`（G: 空间不足，改用 D: AVD）安装 build 2008，检查首页、抽屉、设置、关于/开源许可、会话/聊天、技能详情 Markdown 与代码块；中文走寒蝉、Latin/数字走 Allo，1.3× 字体缩放首页无溢出。`flutter analyze` 0 errors（4 条既有 info），`flutter test` 108/108；x64/arm64 APK 均确认包含 Allo 四字重、寒蝉与许可文件。
- 产物：`dist/dsh-mobile-standard-v1.3.4-build2026112008-x64.apk`、`dist/dsh-mobile-standard-v1.3.4-build2026112008-arm64.apk`。

### build 2026112009（DSHM 字标改用 Allo）

- 首页粒子字标 `DSHM` 从 serif 改为 Allo ROND 100、wght 600、tracking -2%，与名称方向一致；其余 App 字体迁移同 build 2008。
- 验证：x64 `zcode_skills` 安装 build 2009，确认首页 DSHM 粒子字标已是 Allo ROND 100、w600、tracking -2%，首页/设置/关于/许可/技能 Markdown 正常，1.3× 字体缩放首页无溢出；`flutter analyze` 0 errors（4 条既有 info），`flutter test` 108/108；x64/arm64 APK 均确认包含 Allo 四字重与寒蝉。
- 构建：`app/android/gradle.properties` 关闭 `kotlin.incremental`，规避 pub cache（C:）与工程（G:）跨盘增量缓存错误。
- 产物：`dist/dsh-mobile-standard-v1.3.4-build2026112009-x64.apk`、`dist/dsh-mobile-standard-v1.3.4-build2026112009-arm64.apk`。

## [1.3.3] - 2026-11-20

### build 2026112004（模型配置保存 / Key 生命周期修复 + 51 条预设）

背景：模型设置页在普通保存时会重启 Host；槽位按原始 URL 计算，大小写或默认端口不同就会让已保存的 Key 失联；「没填 Key」还会被推导成清除，存在静默删 Key 的路径。

- 保存链路：Base URL 统一用 `URI` 规范化（scheme/host 小写、去默认端口、去尾斜杠与 `/chat/completions` 等后缀）；旧槽位在读取时自动迁移到新槽位，升级后 Key 尾号仍可见。
- Key 语义：只有用户显式点「清除已保存 Key」才删除槽位；没填且槽位无 Key 时只 hot unset 旧凭据，不再隐式删除。显式清除会重启一次。
- 按需重启：原生在 Host 启动时记录 `env_model_key_fp` / `env_search_key_fp`，热应用成功后由 `markModelKeyActive` 记录；只有换端点、换协议、旧版网关或清 Key 才重启。实测只改模型时 Host PID 不变。
- 写入顺序：prefs 作为事实源，覆盖层写入失败不再让整次保存失败；启动时 `refreshModelConfigOverlay` 从 prefs 重建，避免磁盘与运行中配置悄悄分叉。
- 页面：探测失败保留上一次列表；URL 真正变化才清模型；host 变化清空 Key 输入；自定义名不再串台；显示名仅 custom 使用；保存只写对话模型；断连重置记为 pending，下次连接补清理；删除「保留 Key」。
- 聊天页：模型错误判定收窄到明确错误码，保留「继续」；模型选择器在会话模型缺失时不再跳到无关模型。
- 其他：私网/回环免 Key；Vision 只为当前默认模型声明图片输入；原生补长度校验；模型探测重定向仅同源；Key 输入 1200ms 防抖且同一 Key 只探测一次；新增「清理其他端点的 Key」；删除死代码 `model_discovery.dart` 与 `keyFingerprint`。
- 预设：15 → 51 条，按国内/国际/本地/中转四组展示，新增搜索与分组筛选，默认项按 id 固定 `open-design`。
- 网关 `0.1.36`：新增 `savedKeyActive` / `savedSearchKeyActive` / `revokeModelKey` / `revokeSearchKey`，避免 saved-key 保存无条件重启。
- 运行时 `dsh-0.2.2-rc.1-android-63`（重新打包网关 `0.1.36`）。
- 验证：`flutter analyze` 仅 3 条既有 info；`flutter test` 101/101；网关 `npm test` 88/88；x64 `zcode_test` 实测 51 条预设/分组搜索、首次保存不重启、留空 Key 保存不重启、显式清 Key 只重启一次且槽位/全局 Key 均删除、恢复默认对话框无「保留 Key」。

### build 2026112003（历史会话可修复：派生副本 + 真实错误可见）

背景：1.3.2 的订阅自愈只能处理“暂时连不上”的会话。真机上仍有旧会话一直停在「实时连接中断，正在自动恢复…」，历史可读但实时订阅始终失败。这类会话的日志通常还在（可读），失败发生在 DSH 恢复 Agent 的阶段（模型/预设/cwd/中断回合等），自动重试无法自愈。

- 网关 `0.1.35` 新增 `session.fork`：调用 DSH 自带的 `sessionController.fork`，只读历史并通过 `sessionQuery` 读取到“最后一个完整回合”，派生出一个可写的新会话（保留 cwd、Agent preset 与最近的完整对话）。原日志完全不动。
- App：
  - 降级横幅现在显示真实失败原因（`错误码：消息`），点按可展开/复制，不再只有“正在自动恢复”。
  - 降级状态下新增「修复副本」按钮；会话菜单新增「修复会话（派生副本）」。确认后创建副本并直接打开，原会话保留可回看。
  - 派生失败时显示 `session/fork-unavailable` 等具体原因（例如“没有完整回合可派生”），不会静默重试。
- 运行时 `dsh-0.2.2-rc.1-android-62`（重新打包网关 `0.1.35`）。
- 验证：网关 `npm test` 87/87（新增 fork 转发与拒绝映射用例），typecheck 通过；Flutter analyze 0，`flutter test` 90/90；x64 `zcode_test` 实测：会话菜单可滚动并显示「修复会话（派生副本）」，协议直连对真实会话执行 `session.fork`，源会话派生成功（新 id `session-f592…`），新会话 `session.follow` 收到 36 项快照、`session.history` 114 事件，证明派生会话可正常订阅；确认对话框在模拟器上受既有注入点击失灵影响，最终以协议路径验证为准。
- 产物：标准版 arm64 `dist/dsh-mobile-standard-v1.3.3-build2026112003-arm64.apk`；x64 `dist/dsh-mobile-standard-v1.3.3-build2026112003-x64.apk`；源码包 `dist/dsh-mobile-source-v1.3.3-build2026112003.zip`（SHA-256 见同名 `.sha256`）。

## [1.3.2] - 2026-11-20

### build 2026112002（划掉后台后会话不可恢复：宿主接管 + 订阅自愈）

根因（用户提交的分析报告，已按当前代码复核）：

- 划掉后台只杀死 App/Flutter 进程；Kotlin `ProcessBuilder` 拉起的 Node 宿主可能被 init 收养为孤儿，继续占用 3080/9450 和会话写锁。新宿主因 `EADDRINUSE` 退出，但退出前已把 `local-connect.json` 覆盖成只有它自己认识的新配对码；`DshRuntime.start()` 仅凭“端口有监听 + 文件存在”误判为 RUNNING。
- 客户端 `_retryFollow()` 连续 3 次失败后伪造 `SESSION_CORRUPT` 并永久禁止再次订阅，`_readOnly` 又封死发送入口；解除只读只能靠快照，而快照又依赖已被禁止的订阅，形成单向死胡同。

本版修复：

- 网关 `0.1.34`：
  - `local-connect.json` 升级到 v2，写入 `pid/bootId/hostToken/startedAt/ready`；只在 WSS 真正 bind 成功后发布，bind 失败改写 `local-connect.error.json`，不再覆盖健康文件。
  - 新增 `host.lock` 单写者锁：同一数据目录的第二个宿主立即退出（退出码 75）；Android 宿主在 bind 失败时以退出码 70 退出，不再“活着但没在服务”。
  - 配对码持久化到 `pairing.json`（0600），宿主重启或被接管后旧码仍有效；已消费、过期、尝试次数耗尽的码不会复活。
- Android `DshRuntime`：
  - `start()` 先尝试接管上一个 App 进程留下的可用宿主（v2 文件 ready、pid 仍是 DSH 进程、9450 可连）。
  - 无法接管时按 pid 清理残留宿主（SIGTERM → 最多 10s → SIGKILL），再启动新宿主；不再只操作自己的 `Process` 句柄。
  - 等待“本次启动”的证明：v2 文件 + 一次性 `hostToken` + `ready`；120s 内拿不到则杀掉子进程并报错，不会再误报 `RUNNING`。
  - `stop()` 按 pid 覆盖孤儿，SIGTERM 后异步排空，`start()` 会等待排空完成；状态新增 `pid / adopted / bootId`。
  - 宿主通过 `/system/bin/setsid` 启动，脱离 App 进程组：任务执行中 App 被系统杀死后宿主仍可存活，供下次启动接管。
- App 会话页：
  - 删除 3 次硬熔断与客户端伪造的 `SESSION_CORRUPT`；「重新订阅」永远可用，自动重试按 300ms→8s 指数退避，2 分钟冷却后重置。
  - WebSocket 建立即自动重新订阅，不依赖 `lastSeq`/`resync`。
  - 历史降级不再清空已有消息；只读状态仍可输入，发送前先尝试恢复实时流，恢复失败时保留输入内容。
  - 「刷新会话」重置退避与只读状态；只有服务端明确返回 `SESSION_CORRUPT` 才停止自动重试。
- 运行时 `dsh-0.2.2-rc.1-android-61`（重新打包网关 `0.1.34`；宿主 stdout 增加 EPIPE 防护并忽略 SIGHUP，App 被杀后宿主可存活供下次接管）。
- 验证：网关 `npm test` 85/85（新增 host lock、配对码持久化、v2 文件、消费码不复活、进程内重入用例）；Flutter analyze 0，`flutter test` 90/90；Kotlin `compileDebugKotlin` 通过；x64 `zcode_test` 模拟器（API 35）实测：
  - 首次启动按 `android-61` 重新解压，日志出现 `local-connect pid=… bootId=… token-ok`，设备上的 `local-connect.json` 为 v2（`pid/bootId/hostToken/ready:true`）。
  - 会话页打开后手动 `kill -9` 宿主：约 20s 后 App 自动重启宿主（新 pid）并自动重连，会话历史保留、无红色横幅、输入框可用，无需点「重新订阅」。
  - 强制停止 App 后留下的 v2 文件（pid 已死）被正确判定为“非 DSH 宿主”，下次启动清理后重新拉起，不再误报 RUNNING。
  - 孤儿接管分支未能在 AOSP 模拟器上端到端复现：系统会随 App 进程一起回收宿主的 cgroup/进程组，`setsid` 也无法阻止；代码按 v2 文件 + `/proc/<pid>/cmdline` + 端口可达三重校验实现，仍需真机（vivo）复测。vivo 上若宿主被冻结而非杀死，App 恢复前台时走的是重连路径。
- 产物：标准版 arm64 `dist/dsh-mobile-standard-v1.3.2-build2026112002-arm64.apk`，SHA-256 `c169eb1d6ea9193b063507382eb1b8859dd64b7ce4c656ee1178a51d5427ea61`；x64 `dist/dsh-mobile-standard-v1.3.2-build2026112002-x64.apk`，SHA-256 `3095c75731059d9e40fd2a34462e527934cc6e583a23a8339e2037929e07c7bd`；源码包 `dist/dsh-mobile-source-v1.3.2-build2026112002.zip`（SHA-256 见同名 `.sha256`，避免自引用）。

## [1.3.1] - 2026-11-20

### build 2026112001（上下文用量增加会话性能）

- 「上下文用量」底部新增「会话性能」卡片，数据来自 DSH 自带 `sessionStats` 投影，不需要新增网关 RPC。
- 显示项：
  - 首 token 平均用时（`ttftMs / ttftSteps`，即首字延迟）。
  - 输出速度（`decodeTokens / decodeSec`，tok/s）。
  - 模型耗时（`llmMs`）。
  - 工具耗时（`toolMs`）。
  - 解码耗时（`decodeMs`）。
  - 轮次 / 步骤（`turns / steps`）。
- 数值为全会话累计；没有 `sessionStats` 或对应字段为 0 时显示「—」，不伪造数据。
- 网关仍为 `0.1.33`，运行时 `dsh-0.2.2-rc.1-android-59`。
- 验证：Flutter analyze 0；x64 模拟器打开「上下文用量」确认新卡片显示。
- 产物：标准版 arm64 `dist/dsh-mobile-standard-v1.3.1-build2026112001-arm64.apk`，SHA-256 `0aeefe0696f68faaaf35ac997e3de348b91f13f5974b87a1c1cf299b872900b1`；x64 `dist/dsh-mobile-standard-v1.3.1-build2026112001-x64.apk`，SHA-256 `c39c4bdf53bc0d92d94cc054d7c2b12c9ad344754e0c9ede3c78d7c4a99785c7`；源码包 `dist/dsh-mobile-source-v1.3.1-build2026112001.zip`（SHA-256 见同名 `.sha256`）。

## [1.3.0] - 2026-11-19

### build 2026111910（代码图谱实验功能）

- 新增实验功能「代码图谱」：把 CodeGraph `1.6.3` 的 JS/WASM 负载裁剪后随 APK 分发，复用 DSH 自带 Node 24.22.2 与 Termux SQLite FTS5，不打包官方 Linux 包里的 glibc Node 和原生 kernel。
- 运行时新增 `codegraph.zip` 解压、`codegraph` 命令 shim、`codegraph-mcp.yml` overlay 与 `$DSH_HOME/AGENTS.md` 使用说明；MCP server 以空 `cwd` 启动，Agent 通过 `projectPath` 查询多个工作区。
- 默认关闭。设置 → 核心新增「代码图谱」入口；子页提供总开关、工作区索引状态、建立/同步/重建/删除索引、组件缓存与诊断。关闭会移除 MCP overlay 并重启本机 DSH，已有索引保留，可单独删除。
- 网关 `0.1.33` 新增 `codegraph.info/status/operation/init/sync/rebuild/cancel/delete`；索引任务单飞、可取消、输出阶段日志，工作区路径限制在 App 文件目录或共享存储子目录。
- 运行时 `dsh-0.2.2-rc.1-android-59`；APK 增加约 15 MB 压缩资产，首次启用解压约 135 MB。
- 验证：x64 `zcode_skills` 模拟器上 CodeGraph 1.6.3 可执行，FTS5 建表成功；2 文件项目 init 4.6s、84 文件项目 22.6s、单文件增量 sync 2.1s；MCP 握手后模型工具列表出现 `mcp__codegraph__codegraph_explore`，调用返回源码；关闭后 MCP 进程与工具消失，已有索引保留。
- 产物：标准版 arm64 `dist/dsh-mobile-standard-v1.3.0-build2026111910-arm64.apk`，SHA-256 `09793eaece5135fa0b277c07f32fc0e285474368ecdecdbd2ebfe2fb208fc190`；x64 `dist/dsh-mobile-standard-v1.3.0-build2026111910-x64.apk`，SHA-256 `cb87ee0469f28d043ff5e500b59efd179c274b13415972f7d0ca4a5b0906b9c5`；特别版 arm64 `dist/dsh-mobile-special-v1.3.0-build2026111910-arm64.apk`，SHA-256 `0d3074f54e6879196ee3c11f8f2738078b1677ab48423da2ef0ec53ccae98bfd`（含 CodeGraph；内置密钥可提取，不要公开发布）；源码包 `dist/dsh-mobile-source-v1.3.0-build2026111910.zip`（SHA-256 见同名 `.sha256`）。

## [1.2.0] - 2026-11-19

### build 2026111908（计划模式与权限级别拆分）

- 权限面板不再把「计划模式」当作第四个权限级别：面板上方只保留「变更前确认 / 自主模式 / 完全访问」三个权限选项，下方新增独立的「计划模式」开关与说明。
- 切换权限级别只发送 `preset`，不再顺带把 `planMode` 设为 `false`；计划模式只通过 `setPlanMode` 单独开关，两者互不影响。
- 只读会话（旧计划模式遗留的 `read-only` preset）在面板中显示为独立的「只读」项，而不是伪装成「计划模式」。
- 输入框上方的权限 chip 在计划模式开启时显示「变更前确认 · 计划」等组合文案。
- 网关 `permissionState.planAvailable` 改为同时认可 `agentPresets` 注册表：计划模式实际挂在 Agent preset 的隔离组里，根上下文没有 `ctx.planMode`，旧判断会让开关显示「当前运行时未提供计划模式」。
- 验证：Flutter analyze 0、`flutter test` 90/90；x64 模拟器打开权限面板确认 3 个权限项 + 独立计划开关，开启计划后 chip 显示「自主模式 · 计划」，切换权限级别后计划仍保持开启，重开面板状态一致。
- 网关 `0.1.32`、运行时 `dsh-0.2.2-rc.1-android-58`。
- 产物：标准版 arm64 `dist/dsh-mobile-standard-v1.2.0-build2026111908-arm64.apk`，SHA-256 `F9C5F7E46245C40A7B57E699B7E83E1CF158D56007CD7D637B9F1B95897B4617`；标准版 x64 `dist/dsh-mobile-standard-v1.2.0-build2026111908-x64.apk`，SHA-256 `7A05F819F9BFDD91257D1F13D85EB5FDD5DD519C28A8E6FEA40E785063AD51C1`；特别版 arm64 `dist/dsh-mobile-special-v1.2.0-build2026111908-arm64.apk`，SHA-256 `DB6CC2129FF8FE50FBB6F8B242FD7B79D6D795637EE55F06E4FDC64C436FB54B`；源码包 `dist/dsh-mobile-source-v1.2.0-build2026111908.zip`（SHA-256 见同名 `.sha256`）。

### build 2026111906（会话加载状态机与冷恢复加固）

- 网关 `0.1.31`、运行时 `dsh-0.2.2-rc.1-android-57`。
- `session.follow` 只在收到首帧快照后才返回成功：`FollowHandle` 新增 `ready`/`isActive`，死订阅不再被复用；冷读失败按可重试性最多重试 3 次（指数退避）。
- follow 错误分类为 `SESSION_CORRUPT` / `SESSION_BUSY` / `SESSION_NOT_FOUND` / `SESSION_INCOMPATIBLE` / `UPSTREAM`，并把 `retryable`、`followLost` 透传给 App。
- `agentPresets` 不再为计算 `locked` 调用 `resolveAgent`，避免只读刷新 resume 冷会话；新增 per-session 锁，串行化冷读与预设选择。
- 新增 `session.history`：直接读 `sessionPersistence` 的存储尾部（复用 torn-tail 恢复），App 在 follow 失败或超时后降级为只读历史。
- 新增 `host.flush` RPC；退出本机运行时时先 flush；Kotlin `stop()` 的 SIGTERM 等待从 4s 提到 10s。
- App：新增 `_snapshotReceived` 与 20s follow 看门狗，`session.error`/follow 失败立即结束全屏 loading；错误条可点击展开、复制全文；重试按钮按错误码显示「重新订阅」，并以 `force:true` 重建订阅；加载失败/只读时禁用发送。
- 验证：网关 `npm test` 75/75、typecheck 0；Flutter analyze 0、`flutter test` 90/90；x64 模拟器 `zcode_test` 上正常冷重进会话直接显示历史；手工破坏会话日志后进入，3 秒内结束 loading、红字显示完整 `SESSION_CORRUPT`（含文件路径）、可展开/复制、按钮为「重新订阅」，不再无限转圈；恢复日志后会话正常加载。
- 产物：arm64 `dist/dsh-mobile-standard-v1.2.0-build2026111906-arm64.apk`，SHA-256 `97ACE10CA08AE0E807175496425D7B15199F6DCAD954BFE1114C77E9F12B1E05`；x64 `dist/dsh-mobile-standard-v1.2.0-build2026111906-x64.apk`，SHA-256 `8073F6DB1EB289CDC0B3F095E35D8C6A2E70474350A90FA0A2B85D4C7472E01C`；源码包 `dist/dsh-mobile-source-v1.2.0-build2026111906.zip`（SHA-256 见同名 `.sha256`，避免自引用）。

### build 2026111905（插件移动端表面 P1）

- 网关 `0.1.30`、运行时 `dsh-0.2.2-rc.1-android-56`。
- 网关新增 `exports["./client"] -> ./client/mobile-bridge.js`（手机远控 `panel.js` 保持原样、未接线），客户端半现在会进入 DSH Web 的 boot graph。
- 新增 `plugins.mobileContributions`（viewer）与 `dsh.mobile` schemaVersion 2 清单校验：`main`、`sessionView`、`rightTab` 三类 placement；禁止 URL/path，限制标题、ID、target、数量和保留字。
- bridge 支持 `#dshMobile=…` 片段激活：`main` 走 `ctx.layout.selectPanel`，`sessionView` 走 `uiWorkspace.openSession` + `conversation.view` tab 点击，`rightTab` 走 `ctx.sidebarRight.openTab`；隐藏 `[data-sidebar-opener]`，发布 `window.__dshMobile` 状态。
- App 新增 Drawer「插件」分组（≤3 条 + 管理/全部页面）、Chat「更多」插件区、`PluginPageHub`、插件详情「移动端入口」，以及 `DshWebActivity` 标题/徽标/状态/外链拦截和 `RuntimeChannel.openPluginSurface`。
- 认证意图使用 URL fragment 而非查询参数：launch-token 认证的 `303 Location: ./` 会丢掉查询参数，fragment 在 Windows Chrome 和 x64 Android WebView 上均已验证。
- 验证：网关 `npm test` 70/70；Flutter analyze 0、`flutter test` 90/90；`compileDebugKotlin` 通过；x64 模拟器 `zcode_skills` 上 Drawer 出现「插件演示」，`DshWebActivity` 标题/徽标正确，WebView 渲染测试插件 `main` 页面并返回原生首页。
- 发布 runtime 不包含测试插件 `@dsh-mobile-test/mobile-demo`；手机远控设置面板仍不在本版本范围。

### build 2026111904（默认插件索引）

- 插件中心首次打开且本机没有任何索引时，自动写入社区索引 `https://cdn.jsdelivr.net/npm/dsh-plugin-catalog/index.json`（Awesome DSH Plugin，format 1）；写入成功后记录本地标记，用户删除索引后不会自动加回。
- 新增 `docs/PLUGIN_UI.md`：说明插件 UI 的专门展示位置（Web Plugins 页配置槽位、创造模式 `sidebar-left`/`sidebar-right`/`page` 三个落点）以及 DSH Mobile 只能通过 App 内 WebView 展示插件 UI 的现状。
- 验证：Flutter analyze 0、`flutter test` 89/89；x64 模拟器打开「发现」后，profile 的 `plugin-market.config.indexes` 写入该 URL；测试 AVD 无外网，索引下载在模拟器内失败，索引 URL 已在宿主机验证为 format 1（约 4.7 MB）。
- 产物：arm64 `dist/dsh-mobile-standard-v1.2.0-build2026111904-arm64.apk`，SHA-256 `9C1E25782494355315842CE137CE1471CA4FE6D2AB31D16BB7F8AED1F020FAB9`；x64 `dist/dsh-mobile-standard-v1.2.0-build2026111904-x64.apk`，SHA-256 `5D647778C4EF5E86A7FD5560B9FC3A52E55E99AF2D4D4623042085037891CE10`；源码包 `dist/dsh-mobile-source-v1.2.0-build2026111904.zip`。

### build 2026111903（技能管理）

- 新增原生技能管理：网关 `skills.list/read/save/delete/setEnabled/install/export/validate`，App 设置 → 技能页支持列表、详情、编辑 `SKILL.md`、导入/导出 zip、启停、删除。
- P0 探测结论（`docs/SKILL_API_PROBE.md`）：DSH 自带的 `skill-filesystem` 已扫描 `$DSH_HOME/skills`，无需新增实例或修改 `cordis.patch.yml`；`tool-skill` 以 `skill-catalog` / `skill-invocation` 注入，会被网关的严格 user 来源过滤挡在手机对话之外。
- 新建/导入统一 kebab-case 技能名，服务端校验路径、数量（100）、体积（2 MB / 单文件 512 KB / SKILL.md 200 KB）、frontmatter、base64 与 zip-slip；导入写入临时目录后原子 rename，失败回滚。
- 启停使用 `skills/` ↔ `skills-off/` 原子迁移；删除内置技能写 tombstone，不会在下次启动时复活。
- 内置 3 个技能随网关播种：`docx-report`（含纯 Python 标准库 docx 生成脚本）、`git-workflow`、`android-log-triage`；已存在或用户改过时不覆盖。
- 网关 `security.maxFrameBytes` 默认从 1 MB 提到 4 MB，容纳 2 MB 技能包的 base64 信封。
- 网关 `0.1.29`，运行时 `dsh-0.2.2-rc.1-android-55`。
- 修复两处模拟器实测问题：系统返回键不回传页面结果导致技能列表开关状态陈旧（返回后始终重载）；导入外层包一层目录的 zip 时本地预检误判缺少根目录 `SKILL.md`（本地与服务端一致地剥离顶层目录）。
- 验证：网关 `npm test` 65/65、typecheck 通过；Flutter analyze 0、`flutter test` 89/89；arm64/x64 APK 构建通过，APK 内已核对 gateway 0.1.29、`lib/skills` 与 3 个内置技能。
- x64 模拟器（android-35，AVD `zcode_skills`）实测：3 个内置技能可见；新建、编辑保存、停用/启用、删除、导入根目录 zip、外层文件夹 zip、同名覆盖、导出 zip、文件预览全部通过；mock 模型调用 `skill` 工具加载 `ui-test-skill` 得到 `SKILL_TOOL_OK`，手机对话只显示用户气泡和最终回答，未出现技能目录。
- 产物：arm64 `dist/dsh-mobile-standard-v1.2.0-build2026111903-arm64.apk`，SHA-256 `99C563E58A03DD13EBE027F5DD90F058CDB85E13A2B69B2B9E1BF26786AF87F3`；x64 `dist/dsh-mobile-standard-v1.2.0-build2026111903-x64.apk`，SHA-256 `408560494BAF83A5AD8A81D0279AEEAA30FB080575400590EC2B740993C0D84B`；源码包 `dist/dsh-mobile-source-v1.2.0-build2026111903.zip`，哈希见同名 `.sha256`。

## [1.1.0] - 2026-11-18

### build 2026111808（插件系统优化最终构建）

- 在 build 2026111807 的基础上补齐插件中心收尾：上次操作横幅只在运行中/失败/24 小时内显示，避免旧成功记录长期占用首页；官方可选组件继续隐藏平台不支持的条目（如 macOS-only CUA）。
- 标准版 arm64/x64 最终产物；网关 `0.1.28`、运行时 `android-54`。
- 验证：Flutter analyze 0、`flutter test` 83/83；网关 53/53；运行时保护 5/5 PASS。
- 产物：arm64 SHA-256 `F8F8BCC5ADFB2297BAD7D5738597082A63AB93F8DE188269D08C491922FA3897`；x64 SHA-256 `972B1CB154A41911406416C3F0E07DF0E68AA09A560587036DED28F555F5484E`。

### build 2026111807（插件系统整体优化）

- 网关升级到 `0.1.28`，运行时标记 `dsh-0.2.2-rc.1-android-54`。
- 运行时保护：`@local/dsh-mobile-gateway` 加入 `PROTECTED_PLUGINS`，新增 `tools/patch_official_bundles.py`、`tools/verify_plugin_protection.mjs` 与 `zip_runtime.py --require-protected-plugins` 门禁；gateway 条目和 Bundle 不能被 App/Web/CLI 停用或卸载。
- Gateway 安全：安装默认只允许已配置索引的 registry 包；本地路径/file:/git/tarball/自定义 registry 需要显式开启高级来源并二次确认；安装前校验 expectedName/expectedVersion；拒绝受保护包。
- Gateway 正确性：`setBundleEnabled`/`setPluginEnabled` 的 `failed`/`overridden` 结果改为错误；保留 DSH 错误码/details；`setIndexes` 非数组返回 `BAD_REQUEST`。
- 操作生命周期：同一时间只允许一个插件操作；操作事件带发起设备并只发给 owner/发起者；spec 凭据脱敏；15 分钟超时；`lastOperation` 持久化，Host 重启后显示中断状态。
- 载荷优化：`plugins.list` 默认剥离 base64 图标，支持 `includeEntries`/`includeRows`/`includeIcons`；detail Markdown 截断。
- 插件中心：内核/受保护/已安装/官方可选/其他分组；内核条目折叠只读；gateway 卡片明确“手机连接组件”；停用确认、卸载输入包名确认；错误统一为友好文案并可复制；离开进度页后可恢复上次操作；索引/目录请求竞态和 Discover 空白修复；高级安装入口。
- 版本维护：根目录新增 `CHANGELOG.md`（回填到项目开始）；`tools/version.py check` 校验当前 app/build 与 CHANGELOG；标准版/特别版/源码包构建前置 check。
- 验证：网关 `npm test` 53/53、typecheck 通过；Flutter analyze 0、`flutter test` 83/83；运行时保护检查全部通过；标准版 arm64/x64 APK 已构建（arm64 `F1BE75F3…`，x64 `D76978FB…`）。

### build 2026111806（标准版 x64 / arm64）

- 网关升级到 `0.1.27`，运行时标记 `dsh-0.2.2-rc.1-android-53`。
- Vision 默认开启：旧配置没有 `vision`/`input` 字段时按支持图片处理；只有显式 `vision: false` 才保持文本路由。Native `writeModelConfig`、`RuntimeChannel.setModelConfig`、网关 `models.configure` 三侧一致。
- 聊天文件链接可点击：`dsh-resource://file/session/<sid>/<path>`、`sandbox:`、`file://` 和工作区相对路径；文本/图片在底部弹层预览，图片支持缩放。
- 标准版 arm64/x64 APK 与源码包产出；源码包包含 `PROJECT-STATE.md`。
- 文档与验收补充 Vision、文件预览、插件中心已知问题。

### build 2026111805（标准版 x64 / arm64）

- 审计修复合并：Git 远程（`GIT_EXEC_PATH`、真实 `git-remote-http(s)` helper、默认 `.gitconfig`）、`dsh`/`dsoffice` PATH shim、LibreOffice WASM Android 回退、Vision 图片输入（Dart/Native/网关三侧）。
- 网关 `0.1.26`，运行时 `android-52`。
- x64 模拟器验证：`git ls-remote`、`dsh --version`、`dsoffice capabilities`、docx→PDF、APK 内运行时补丁与无 `.android-wasm.bak`。
- 逐项处置见 `docs/AUDIT-2026-11-18-处置方案.md`。

### build 2026111802 – 2026111804

- 构建存在，但与 build 1801/1805 之间的具体改动未单独留档；产物和哈希保留在 `dist/` 与 `dist/SHA256SUMS`。
- 该阶段主要围绕网关 `0.1.26` 准备、审计修复合并与重复 x64 构建号递增。

### build 2026111801（标准版 x64 / arm64，特别版 arm64）

- 版本体系落地：`version.json` 成为单一版本源；`YYYYMMDDnn` 构建号；`tools/version.py show/check/next/bump/stamp`；构建脚本自动命名并维护 `dist/manifest.json`、`dist/SHA256SUMS`；设置 → 关于 显示完整版本。
- 原生插件中心 P2：网关新增 `plugins.indexes/setIndexes/catalog/detail/entryDetail/registries/inspect/install/uninstall/update/cancelInstall/operation/lastOperation/checkUpdates`；安装/卸载/更新走 DSH `pluginManager`，失败由 Host 恢复 profile；新增 Discover、索引管理、README、安装进度、取消与重启。
- 中途引导（steer/queue）：`session.prompt` 支持 `delivery` 与 `requestId`；未确认引导显示在输入框上方待处理区；排队/插话不切断过程面板。
- 网关 `0.1.25` 严格来源过滤：手机记录只保留 `source.kind === 'user'`，`time-context`、`model-selection` 等 Host 上下文全部过滤并记日志。
- 特别版完成多供应商：Open Design `deepseek-v4.1-flash` + Agnes `agnes-3.0-flash`；`providers[]` asset、按供应商分组选择、内置 Key；ARM64 特别版构建。
- 网关版本区间 `0.1.22` – `0.1.25`，运行时 `android-47` – `android-50`。

## [1.0.0] - 2026-11-11

### 2026-11-17

- L4 工具参数自动修复：`dsh-agent-loop` 在参数 JSON 解析失败时不执行工具，合成 `ToolArgumentRepair` error tool_result 并在同一 step 重发；每 turn 预算 2 次；`tools/l4/*` 提供 check/apply/revert 与 11 项行为验证。
- 原生插件中心 P0/P1：确认 DSH 自带 `pluginManager`/`pluginMarket` 路线；设置首页 2.0 与只读插件中心（系统/已安装/可选 Bundle、搜索、详情、启停）。
- Host 入口改为 `node_modules/@deepseek-ai/dsh/lib/bin.js`，去掉桌面 `packageManager` facts；pnpm 回退到 PATH 中的移动 wrapper；运行时 `android-47`。
- 修复 PowerShell 文本管线写入 BOM 导致 `plugin/package.json` 加载失败、9450 不监听的问题。
- 工作区多卷 A 路线：`StorageVolumes.kt` 枚举可移除存储；新建工作区可选设备存储/SD 卡/U 盘；拔卡显示“存储未挂载”；旧记录按路径前缀兼容。
- 网关 `0.1.20` – `0.1.21`，运行时 `android-45` – `android-46`。

### 2026-11-16

- 本地模型目录 v2：11 条模型 + 2 个共享组件（24 文件，全部 SHA-256）；生图编码器/VAE 去重；Kokoro 中文包；RapidOCR 补齐；设备兼容性/内存预检。
- 流式稳定性：typewriter 改为连续时间比例 30fps；滚动 80ms 节流；snapshot 按 key 合并；`followLost` 与“重新订阅”；单飞 `connectSaved` 与 socket generation。
- 工具参数 JSON 容错：`dsh-llm-pi-ai` 累积/去重/提取首个完整 JSON，修复尾随 prose、重复 JSON、尾逗号、单引号、智能引号、裸换行；截断/不同 JSON 拒绝。
- 模型 Key 分槽：按 `preset + api + 规范化 Base URL` 隔离；切换 provider 不串 Key；清除/恢复默认显式入口。
- 网关 `0.1.14` – `0.1.19`，运行时 `android-40` – `android-42`。

### 2026-11-15

- 工作区：默认 app-external workspace、原生目录选择、`MANAGE_EXTERNAL_STORAGE`、工作区自动分配与选择器。
- 官方 bundle 挂载：session-search、agent-team、auto-review、cot-translation、badge-skill、forge、plugin-market、session-titles；`mergeProfileSupport` 合并 staged bundles。
- 模型选择器、会话状态/用量、Agent 预设（标准/PTC/极简/Cordis）、权限/计划模式四态、上下文百分比卡片。
- 语音输入（RecognizerIntent）、附件上传、`read_image` EACCES 修复、审批/问题卡片、后台/电池/自启动入口。
- 推理单行折叠、过程面板（执行过程卡片）、工具行紧凑化、自动滚动修复、`MALFORMED_RESPONSE` 同步重试。
- 原生插件页（bundles + 插件开关）、本地模式（远程关闭）、网关 `0.1.4` – `0.1.13`，运行时 `android-21` – `android-38`。

### 2026-11-14

- 本机 DSH 运行时 MVP 验收：首次解压、Host 启动、自动配对、PTY bash、git、ripgrep、Python、pnpm、sharp WASM、LibreOffice WASM、WebView 插件页、保活/电池白名单。
- vivo 真机流式卡顿修复：网关 40ms 合并器；App typewriter 平滑缓冲；`dumpsys gfxinfo` 0 janky，帧率从 ~8.5fps 提升到 ~34fps。
- 网关 `0.1.3`，运行时 `android-18`。

### 2026-11-11

- 首个 `1.0.0` release APK（归档于 `dist/archive/`）。
- 网络扩展：CIDR allowlist（含 Tailscale/CGNAT、IPv6 ULA）、多地址/二维码 alt、地址回退、证书指纹。
- 确定本机 Android DSH 运行时方向：Bionic-only + 真实 DSH kernel，不引入 proot。

### 2026-11-09 – 2026-11-10（项目初期）

- M1/M2：Flutter Android 客户端 + 远程 DSH Host；WSS 会话流、审批、文件、终端、通知、设备配对与令牌。
- 插件网关初版 `@local/dsh-mobile-gateway`（LAN TLS/WSS、配对、mDNS、面板）。
- 建立 `dsm/1` 协议、验收清单与故障排查文档。

## 版本对应表

| App | Build | Edition / ABI | Gateway | Runtime | DSH | 产物 |
|---|---:|---|---|---|---|---|
| 1.1.0 | 2026111808 | standard / arm64, x64 | 0.1.28 | android-54 | 0.2.2-rc.1 | `dist/dsh-mobile-standard-v1.1.0-build2026111808-*.apk` |
| 1.1.0 | 2026111807 | standard / arm64, x64 | 0.1.28 | android-54 | 0.2.2-rc.1 | `dist/dsh-mobile-standard-v1.1.0-build2026111807-*.apk` |
| 1.1.0 | 2026111806 | standard / arm64, x64 | 0.1.27 | android-53 | 0.2.2-rc.1 | `dist/dsh-mobile-standard-v1.1.0-build2026111806-*.apk` |
| 1.1.0 | 2026111805 | standard / arm64, x64 | 0.1.26 | android-52 | 0.2.2-rc.1 | `dist/dsh-mobile-standard-v1.1.0-build2026111805-*.apk` |
| 1.1.0 | 2026111802 – 1804 | standard / x64, arm64 | 0.1.26（阶段） | android-52（阶段） | 0.2.2-rc.1 | `dist/dsh-mobile-standard-v1.1.0-build2026111802/1803/1804-*.apk` |
| 1.1.0 | 2026111801 | standard / arm64, x64 | 0.1.25 | android-50 | 0.2.2-rc.1 | `dist/dsh-mobile-standard-v1.1.0-build2026111801-*.apk` |
| 1.1.0 | 2026111801 | special / arm64 | 0.1.25 | android-50 | 0.2.2-rc.1 | `dist/dsh-mobile-special-v1.1.0-build2026111801-arm64.apk` |
| 1.0.0 | 固定命名 | standard / arm64 | 0.1.x | android-18 – 46 | 0.2.2-rc.1 | `dist/archive/dsh-mobile-1.0.0-local-arm64.apk` 等 |
| 1.0.0 | 固定命名 | special / arm64 | 0.1.23 – 0.1.25 | android-48 – 50 | 0.2.2-rc.1 | `dist/archive/dsh-mobile-special-1.0.0-arm64.apk` |

## 网关与运行时里程碑

| Gateway | Runtime | 主要变化 |
|---|---|---|
| 0.1.0 | — | 首个网关随 1.0.0 发布：LAN TLS/WSS、配对、设备令牌、mDNS、会话/审批桥 |
| 0.1.3 | android-18 | 流式合并器、typewriter 平滑、vivo 帧率修复 |
| 0.1.4 – 0.1.7 | android-21 – 23 | 官方 bundle 挂载、原生插件列表、`session.error` |
| 0.1.8 – 0.1.13 | android-29 – 38 | 工作区、权限/计划模式、附件、用量、Agent 预设、`read_image` |
| 0.1.14 – 0.1.19 | android-40 – 42 | 模型目录、流式稳定性、工具参数容错、模型 Key 分槽 |
| 0.1.20 – 0.1.21 | android-45 – 46 | 工具错误自动恢复、L4 集成、插件中心 P0/P1、BOM 事故修复 |
| 0.1.22 – 0.1.25 | android-47 – 50 | 插件中心 P2、steer/queue、严格来源过滤、特别版多供应商 |
| 0.1.26 | android-52 | 审计修复合并：Git 远程、`dsh`/`dsoffice`、LibreOffice WASM、Vision |
| 0.1.27 | android-53 | Vision 默认开启、文件链接预览 |
| 0.1.28 | android-54 | 插件系统整体优化：gateway 保护、安装来源策略、错误/操作恢复、载荷裁剪、CHANGELOG 同步 |

## 维护约定

1. **按 app 版本建 section**：`## [x.y.z] - YYYY-MM-DD`。构建号不进入标题，放在该 section 的 `### build ...` 子标题里。
2. **当前 build 必须出现在当前 app section 内**：`python tools/version.py check` 会校验。
3. **新版本 bump 时先补 section**：`python tools/version.py bump` 会确保新版本 section 存在；内容可先写“待补充”，但发布前必须补全。
4. **不伪造历史**：没有留存记录的 build 只写“构建存在，具体变更未单独留档”，不根据猜测补细节。
5. **敏感信息**：不记录 API Key、设备令牌、配对码、`local-connect.json` 内容；特别版的 Key 只存在于 `.secrets` 与构建产物中。
6. **产物哈希**：完整 SHA-256 以 `dist/*.sha256`、`dist/SHA256SUMS`、`dist/manifest.json` 为准，本文件只保留版本映射。
