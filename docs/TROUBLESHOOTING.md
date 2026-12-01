# 排障手册

按「现象 → 先查什么 → 处理」组织。命令默认在 `G:\dsh-harness-mobile-work` 下执行。

## 0. 30 秒定位

| 检查项 | 命令 | 正常表现 |
|---|---|---|
| 网关端口 | `netstat -ano \| findstr ":9450"` | 有 `LISTENING`，PID 属于 `DeepSeek Harness.exe` |
| Web/面板端口 | `netstat -ano \| findstr ":3082"` | 有 `LISTENING` |
| 插件是否加载 | 看 DSH 启动输出 | 出现 `[dsh-mobile-gateway] ready wss://...` |
| 插件是否在 profile | `dsh plugin list --profile mobiletest` | 含 `@local/dsh-mobile-gateway` |
| 网关数据 | `C:\Users\29316\.dsh\mobile-gateway\` | 有 `devices.json`、`audit.jsonl`、`tls\` |
| 配对面板 | `http://127.0.0.1:3082/dsh-mobile/` | 显示指纹、配对码、在线设备 |
| 组网地址 | `tailscale ip -4` / `tailscale status` | 有 `100.x` 且两端在线 |

## 1. 插件没有加载 / 手机连不上 9450

**现象**：DSH 能启动，但 `9450` 没有监听；或手机提示连接超时。

1. 确认安装进了正确 profile：

   ```powershell
   cd plugin
   .\scripts\dev-install.ps1 -Profile mobiletest
   ```

   脚本必须输出 `Installed. Restart the DSH profile 'mobiletest' to load the plugin.`；只 build 不重装、或装到别的 profile 都不会生效。

2. 确认 profile 的 `dsh.profile.bundles` 含 `@local/dsh-mobile-gateway`（`dev-install.ps1` 会自动补）。手工检查：

   ```powershell
   Get-Content "$env:USERPROFILE\.dsh\profiles\mobiletest\dsh.yml"
   ```

3. **装完必须重启 profile**。插件在 Host 启动时加载，热更新 `lib/` 不会重载。
4. 同一 profile 不要开两个实例；先杀掉旧进程再启动。启动日志应打印 Web URL 和 `ready wss://<LAN IP>:9450/mobile`。
5. 手机侧先用 `10.0.2.2`（模拟器）或 `ipconfig` 里的 LAN IPv4，端口 `9450`，路径 `/mobile`。
6. 仍超时：检查 Windows 防火墙是否放行 `DeepSeek Harness.exe` 的入站 TCP 9450；校园网/公司 Wi-Fi 可能开启 AP 隔离，换手机热点复测，或按 [`REMOTE_ACCESS.md`](REMOTE_ACCESS.md) 切到 Tailscale/WireGuard。

## 2. mDNS 发现不到电脑

- 模拟器通常收不到 mDNS；直接用 IP + 二维码/手填。
- 部分路由器/AP 隔离会丢组播。网关仍会广播 `_dsh-mobile._tcp`，但不要把它当作唯一入口。
- 仓库没有独立的 mDNS 探测脚本；用手机 App 的扫描页验证，或直接手填 IP + 面板二维码。

## 3. 配对失败

| 错误码 | 原因 | 处理 |
|---|---|---|
| `PAIR_CODE_INVALID` | 配对码输错 | 看面板重新输入；最多 3 次错误 |
| `PAIR_CODE_EXPIRED` | 超过 10 分钟 | 面板刷新配对码 |
| `PAIR_CODE_EXHAUSTED` | 3 次错误已用尽 | 面板刷新；必要时重启 profile |
| `ALREADY_PAIRED` | 设备已配对仍走 `pair.request` | 正常现象，改用 `sys.auth`；App 清数据后重新配对 |
| `AUTH_FAILED` | 令牌失效/被吊销/换了证书 | 重新配对（见下一条） |

**证书变化**：`tls\server-cert.pem` 被删除或重建后指纹会变，旧 App 必须重新配对。不要在保留 `devices.json` 的情况下删证书，否则会出现「设备在、指纹不匹配」的混合状态；要么都留，要么清 `devices.json` 后全部重配。

**设备解绑**：面板 `device.revoke` 会立即断开该设备并使其令牌失效；手机端需重新配对。

## 4. 手机发消息后 Agent 不回复

1. 先看会话是否真的在跑：`node tools/inspect-session.mjs --session <id>`，确认 `turn/end` 与 assistant 消息。
2. `mobiletest` 的模型配置继承自 desktop 的 `opendesign` provider；key 失效时 `session.prompt` 返回 `accepted: true`，但不会有回复。这是 provider 问题，不是网关丢事件。
3. 换一个已知可用的会话/模型再试；或在 desktop 里用同一 provider 发一句话验证。
4. 看 `audit.jsonl` 是否有 `session.prompt` 且 `ok:true`；有则请求已进入 Host。

## 5. 有回复但手机不显示 / e2e 超时

**历史根因（已修复）**：`session.message/assistant/tool/turn` 的 `data` 曾不带 `sessionId`，而客户端/e2e 按 `sessionId` 过滤，导致事件被全部丢弃。现在 `plugin/src/index.ts` 的 `withSessionId()` 在广播前统一补 `sessionId`，`protocol/README.md` 也已标注。

排查顺序：

1. `node tools/inspect-session.mjs --session <id>` 证明 Host 侧有完整记录。
2. 用 `node tools/e2e-session.mjs --session <id>` 观察原始事件；正常会打印 `assistant: ...`。
3. 仍收不到：确认 `session.follow` 返回 `subscribed:true`，且连接在 `session.follow` 之后没有重连（重连需重新 follow）。
4. 断线重连后若收到 `resyncRequired:true`，客户端应重新 `session.list` + `session.follow`；只续传 `seq` 不够。

## 6. 审批不弹 / 弹了但结果没回传

- 手机必须在**在线 operator** 状态；没有在线 operator 时网关按设计直接 `next()` 交给桌面 UI，手机不会收到 `approval.request`。
- 审批默认 60 秒超时；超时后广播 `approval.resolved {outcome:'timeout'}` 并回退桌面。
- 多端同步靠 `approval.resolved`；如果某台设备没收到，检查它是否在审批期间掉线（重连后不会补发已解决的审批）。
- 拒绝路径已自动化验证；`allowed-once` 会真实写文件，手工验收时再点。
- 调试：`node tools/e2e-approval-notify.mjs`（会创建一个写文件审批并默认拒绝）。

## 7. 文件页报错

| 现象 | 说明 |
|---|---|
| `FORBIDDEN` / 越界 | 路径含 `..`、绝对路径、或符号链接指向工作区外。工作区里的 `deepseek-harness-mobile` junction 会被拒绝，属预期 |
| 目录当文件读 | `file.read` 只接受文件；先 `file.list` |
| 上传超过上限 | 默认 32 MiB（`limits.maxUploadBytes`）；分块默认 192 KiB |
| 下载中断 | `file.download.chunk` 按 `offset` 续传；会话/连接断开后重新 `file.download.start` |

## 8. 远程终端

- 默认关闭：profile 插件配置里设 `features.terminal: true` 才启用；未启用时 `terminal.*` 返回 `FORBIDDEN`/能力为 `false`。
- 命令只允许白名单（默认只读/常用命令）；`rm`、`del`、`curl`、含 `; & | < >` 的命令会被拒绝。需要新命令时改配置里的 `terminal.allowedCommands` 并重启 profile。
- 终端进程属于 DSH Host；Host 重启后旧终端消失，重新创建即可。
- 终端输出极快（`yes`、超大构建日志）时，网关会在 socket 缓冲超过 2 MB 时丢弃部分终端帧，超过 8 MB 直接断开连接让客户端重连并 resync；这是背压保护，不是崩溃。
- 偶发 `terminal cleanup failed; surviving pid: 0`：关闭陈旧终端的清理竞态，重新创建终端不影响使用。

## 9. Flutter 构建失败

- **路径含中文**：Flutter analyzer 会崩。工程必须在 `G:\dsh-harness-mobile-work`；中文工作区里只放 junction。
- **NDK/CMake 缺失**：Gradle 会尝试访问 `dl.google.com` 并超时。确认 `ndk\28.2.13676358` 与 `cmake\3.22.1` 已安装。
- **依赖版本**：`path_provider_android` 钉在 2.2.17、`shared_preferences_android` 钉在 2.4.0；升级后若要求 JNI/CMake，先回退。
- **file_picker + AGP 9**：`app/android/build.gradle.kts` 里对 `file_picker` 显式 `apply org.jetbrains.kotlin.android`，不要删。
- **Maven 超时**：确认 `C:\Users\29316\.gradle\init.d\aliyun-mirrors.gradle` 存在；Flutter SDK 的 `packages/flutter_tools/gradle/settings.gradle.kts` 有镜像补丁（备份 `.bak-dsh-mobile`）。
- **Kotlin 2.3.0 警告**：当前仅警告，可忽略；未来需升到 ≥2.3.20。

## 10. 插件单测在 Windows 下跑不起来

`node --test tests/*.test.mjs` 经由 pnpm/npm 转发时，glob 会变成字面路径并报 `Could not find '...\tests\*.test.mjs'`。`package.json` 已改为 `node --test`（无参数，让 Node 自己递归发现 `*.test.mjs`）。不要改回目录形式 `node --test tests`，在 Windows 上同样失败。

## 11. 校园网 / Tailscale / WireGuard

完整配置见 [`REMOTE_ACCESS.md`](REMOTE_ACCESS.md)。先按这张表分层定位：

| 现象 | 先查 | 处理 |
|---|---|---|
| 面板只有 LAN 地址，没有 `100.x` | `tailscale ip -4`；网卡是否启用 | 登录/启动 Tailscale；刷新面板 |
| 手机移动数据下一直重连 | 手机 Tailscale 是否 Connected；`tailscale status` 两端是否在线 | 打开手机 Tailscale；必要时重登 |
| `tailscale ping` 通但 WSS 连不上 | 防火墙 9450；审计日志是否出现 `拒绝非白名单来源` | 放行入站 TCP；确认来源在 `security.allowedCidrs` |
| 旧数据里 `100.64.x` 被拒 | 插件是否是本次构建（`allowedCidrs` 默认含 `100.64.0.0/10`） | 重装插件并重启 profile |
| 切网络后数秒才连上 | 正常：先试了失效的 `lastHost` | 成功后自动记住新地址，无需处理 |
| 走 DERP、延迟高 | `tailscale ping 100.x` 显示 `via DERP` | 换网络或等打洞；DERP 可用但慢 |
| 浏览器报证书主机名不匹配 | 证书 SAN 不含新地址 | App 用指纹固定不受影响；标准客户端需重建证书并全量重配 |
| 旧 App 升级后还能连 | `SavedDevice.fromJson` 兼容旧 `host` | 预期行为；首次成功后写入 `hosts`/`lastHost` |
| 模拟器 `10.0.2.2:9450` 连上但指纹不对 | `adb forward --list` 是否有 `tcp:9450` | `adb forward --remove tcp:9450`；它会把宿主 9450 转到模拟器里的本地运行时 |
| 校园网 Wi-Fi 下 LAN 地址秒失败 | AP 隔离，正常 | 自动切到 `100.x`；只配对 LAN 地址时需重新配对 |

快速判定命令：

```powershell
tailscale ip -4
tailscale status
tailscale ping 100.x.y.z
netstat -ano | findstr ":9450"
Get-Content "$env:USERPROFILE\.dsh\mobile-gateway\audit.jsonl" -Tail 20
Invoke-RestMethod http://127.0.0.1:3082/dsh-mobile/status | ConvertTo-Json -Depth 5
```

`/status` 的 `server.hosts` 应同时有 LAN 和 `100.x`，`qr.uri` 应带 `alt=`。

## 13. 本机运行时

| 现象 | 先看 | 处理 |
|---|---|---|
| 第一次启动停在「解压 DSH 运行时」 | 属正常，首次约 1–3 分钟 | 不要杀进程；看 `adb logcat -s DshRuntime` |
| 停在「准备插件依赖」超过 3 分钟 | `files/dsh/pnpm-install.log` | 检查网络/证书；确认 `pnpm install exit=0 gateway=true` |
| 覆盖安装后仍连旧运行时 | 版本标记未变 | 递增 `DshRuntime.RUNTIME_VERSION` 后再打包 |
| 设置页「DSH 设置 / 插件」显示 401 | 是否被外部浏览器打开 | 必须走应用内 `DshWebActivity`；外部浏览器会丢 `SameSite=Strict` cookie |
| WebView 白屏 | `adb logcat -s chromium` | 确认本机 Host 已启动、3080 可访问；退出重进 |
| 模型 accepted 但不回复 | 设置页 Key、profile `baseURL` | 先确认 `DSH_MODEL_API_KEY` 已设置；可用 mock 排除 Key/网络问题 |
| vivo 后台一段时间后失联 | `dumpsys package <pkg> \| grep isFrozen` | 设置 → 电池 → 后台耗电管理/自启动 放行；再允许电池优化豁免 |
| 9450 被占用 | `adb shell cat /proc/net/tcp` | 杀掉旧 Host（`am force-stop` 或重启模拟器/手机）后重开 |
| 覆盖安装后 `pnpm install exit=1`、日志有 `ERR_PNPM_RESOLUTION_SHAPE_MISMATCH` | profile 的 `pnpm-lock.yaml` 仍是旧版本留下的损坏条目 | 1.7.2/3011+ 启动时会自动就地修复；旧构建可删除 `runtime/home/.dsh/profiles/local/pnpm-lock.yaml` 后重启，让 pnpm 重新生成 |
| 工具报 `flock is not supported` | 平台 shim 未生效 | 确认 `--expose-internals` 与 `require-builtin` stub 存在 |
| `git: 'remote-https' is not a git command` | `GIT_EXEC_PATH` 未指向 bundled libexec | android-53 已内置；旧包可手动 `export GIT_EXEC_PATH=/data/user/0/com.dshmobile.dsh_mobile/files/dsh/git/libexec/git-core` |
| `git-remote-https: Permission denied` | helper 未补执行位 | 确认 `git.zip` 内含真实 `git-remote-https`；android-53 的 `linkGitHelpers()` 会给真实 helper 补执行位，只把多调用副本链到 `libgit.so` |
| `dsh: Cannot find module 'internal/modules/esm/loader'` | 缺 `--expose-internals` | 用 `files/dsh/bin/dsh` shim（PATH 已含 `bin`）；不要直接执行 JS shebang |
| Office 报 `Unsupported LibreOfficeKit host: android-arm64` | 运行时未打 WASM 回退补丁 | 打包前执行 `python tools\patch_libreoffice_android_wasm.py <runtime>` |
| `read_image` 报 `does not declare image input` | 模型未声明 `input` | Vision 默认开启；若被手动关闭，模型服务页打开「图片输入（Vision）」并保存；手工改 `model-config.yml` 会被启动时覆盖 |
| `web_search` 不在工具列表 | 没有 `DEEPSEEK_API_KEY` | 模型服务页填写 DeepSeek 搜索 Key；`web_fetch` 不受影响 |

常用日志：

```powershell
adb logcat -s DshRuntime DshRuntimeService
# release APK 不可 run-as；root 模拟器/工程机可用：
adb shell su 0 cat /data/user/0/com.dshmobile.dsh_mobile/files/dsh/host.log
adb shell su 0 cat /data/user/0/com.dshmobile.dsh_mobile/files/dsh/pnpm-install.log
# 或安装 debug 包后使用 run-as
```

## 14. 日志与现场保留

| 文件 | 内容 |
|---|---|
| `C:\Users\29316\.dsh\mobile-gateway\audit.jsonl` | 方法、设备、会话、结果、耗时；终端命令原文 |
| `C:\Users\29316\.dsh\mobile-gateway\devices.json` | 已配对设备（令牌只存 SHA-256） |
| `C:\Users\29316\.dsh\mobile-gateway\panel-url.txt` | 独立面板路径 |
| DSH 启动终端 | `[dsh-mobile-gateway] ready/failed` 日志 |

报障时附：DSH 启动输出、`audit.jsonl` 最后 20 行（不含提示词正文）、手机型号/Android 版本、`adb logcat -s flutter` 相关片段。**不要**贴 `tools/.device.json` 里的 token。

## 15. 2026-11-29 会话连接 / 后台恢复问题记录（已修复 / 已缓解）

### 15.1 回合结束后断线，后续消息「已发送，等待开始」但不生效（已修复，build 2026112906）

现象：问完一句后上传附件或再发消息，提示「连接已断开」；重发文本会显示「已发送，等待开始 / 插话：在下一步生效」的待发送卡片，但实际没有开始执行；退出会话重进即恢复。

根因（已确认）：

- 旧 follow 订阅随旧 WebSocket 消失；重连后的 `_scheduleFollowAfterConnect` 因 `_snapshotReceived == true && !_followLost` 直接 return。页面通常在 App 已连接后才打开，没收到首次 `connected` 事件，导致首次真实重连也跳过 follow。
- `sys.resume` 的 `resyncRequired` 只在 `lastSeq` 落后时才为 true；断线期间无新事件时不会补 follow。
- 即使补了 follow，Host 重启后的**冷会话**句柄可能停在已释放的 observation 上：`isActive` 仍为 true，但不再产出新 turn 帧；非 force follow 会复用它（模拟器 audit `durationMs=1`）。prompt 服务端 turn 正常完成，App 收不到事件；后续发送被当作 mid-turn steer，只显示「已发送，等待开始」。

修复（build 2026112906）：

1. 任何进入 `connected` 的转换都 `session.follow(force: true)`；`client.resync` 也 force follow。
2. prompt ack 后 `_ensureLiveFollowAfterPrompt()` 再 force follow 一次，把冷会话/已结束句柄替换为绑定当前 turn 的新订阅。
3. 验证：x64 `zcode_test` 杀 Host → 自动重启 Host → 重连 → 发「afterkill」，收到 `session.snapshot items=5 running=true`、`session.message` user/assistant、`session.turn`，UI 显示新气泡与新回复。
4. 代价：每次发送多一次 force follow + snapshot；后续可在 gateway 侧让 cold follow 激活/常驻来取消这个补偿。

### 15.2 后台返回后 37s 思考/正文消失，被新的 6s 思考/正文替换（已缓解，2908 + 3011）

现象：一个问题深度思考约 37s，正文输出时卡住；切到其他 App 再回来会断续输出再卡住；再次离开/返回后，旧的 37s 思考和正文消失，变成 6s 新思考 + 新正文。

修复（2908）：

- 新增 `AttemptCacheStore`：流式期间把当前 attempt 的 reasoning/body（各截断 24,000 字符）写入 SharedPreferences；App 进入后台/页面 dispose 时立即 flush。
- 同一轮出现新 attempt（attemptId 变化）或 turn 以错误结束时，把旧 attempt 提升为 `previous`，显示「上次尝试未完成 · 思考 N 秒 · 正文 N 字」卡片；点「查看」可读到旧思考和部分正文，可关闭；24 小时自动失效。
- 收到完成的 `assistant/message` 时清除 current；重进会话时若缓存 partial body 是新 assistant 文本的前缀（≥24 字符），判定为同一 attempt 已完成并清除，不重复弹卡。
- 验证：x64 `zcode_test` 人工缓存验证前缀不显示/非前缀显示；慢流杀 App 后缓存落盘；sheet 可读缓存正文。

加固（1.7.2 / build 2026113011）：

- 缓存从单一 `chat_attempt_cache_v1` 大 JSON 改为 per-session `chat_attempt_cache_v2:<sessionId>`；旧格式首次读取自动迁移。流式落盘不再反复重写所有会话，并在写入时清理超过 24 小时的槽位。
- 落盘节流 1s → 500ms，进程在 pause 回调前被立即杀死时最多丢失约半秒，而不是约 1 秒。

剩余问题（仍无法根治）：

- vivo 后台冻结/断线仍可能中断当前 turn 或触发 Host 重启，DSH 会开始新的 attempt；本修复只保证旧 attempt 的思考和部分正文不再静默丢失，无法阻止新 attempt。
- DSH 的 reasoning 不属于会话历史；若 App 进程在缓存 flush 前被立即杀死，仍可能丢失最后一小段（3011 起约 ≤0.5 秒）。
- 是否被冻结、Host 是否重启仍没有 App 侧留痕；需要时按下面命令在真机取证。

推断细节：见下文原分析。

原推断：

- vivo 后台冻结/断线：返回时 `_recoverAfterPause` 先 `checkLiveness`，失败会 `_forceReconnect` + `startLocalMode`；Host 被冻结或重启会中断当前 turn，DSH 重试/后续请求从新的 attempt 开始（即 6s 思考/正文），旧 attempt 被替换。
- 新 attempt 的 `session.assistant phase=start` 会 `_resetLiveText()`、`_setLiveReasoning('')`，旧实时思考/正文立即从 UI 消失。
- `session.snapshot` 只含持久化的 user/assistant message、tool、turn；**reasoning 不在 snapshot**。ChatPage 重建或 App 进程被杀后，只能看到最新 attempt 的 baseline，无法恢复旧思考。
- 因此这不是 KaTeX/渲染问题，而是「后台冻结 + 实时流状态不持久化」的组合。

待验证/修复方向：

1. 确认 vivo 是否冻结/杀死 Flutter 进程、Host 是否重启（`dumpsys package ... | grep isFrozen`、`host.log` 的 start 次数、App pid 变化）。
2. 新 attempt 开始时先把上一 attempt 的实时思考/正文落成本地 entry（或 SharedPreferences 缓存），snapshot 合并时保留；重进会话时可标注「上一尝试」而不是静默丢失。
3. 明确产品语义：DSH 的 reasoning 不属于会话历史；若要求可恢复，需要 App 侧缓存，不能依赖 gateway 历史。
4. 后台冻结是环境问题：vivo 需允许后台高耗电/自启动；App 已有冻结横幅与 20s/45s 处理，但无法阻止 Host 被系统冻结。

影响范围：仅会话实时流与 UI 状态；不影响模型调用与 KaTeX 渲染。`退出重进` 可恢复会话消息，但旧 reasoning 仍不会显示。


## 16. 安全边界（1.7.1+）

Android 上没有可用的内核级 shell 沙箱（`android-fs` 只报告 `partial` enforcement），因此 1.7.1 起采用 fail-closed 策略：

- **只读 / 工作区可写 / 自主模式**：Agent 的 `bash` 调用会直接返回 `SANDBOX_UNAVAILABLE`，命令不会执行。需要运行 shell 时，在聊天输入框上方切换权限到「完全访问」；文件读写请用 `read`/`write`/`edit`/`glob`/`grep`，这些工具仍受工作区围栏约束。
- **命令不再假装执行**：后台 job、`run_in_background` 也在执行前被拒绝，不会留下 canary 或部分副作用。
- **凭据读路径**：`read`/`read_image`/`glob`/`grep` 访问 `shared_prefs/`、`/proc/*/environ`、`local-connect.json`、`.device*.json` 时会返回 `FS_SANDBOX_DENIED` 或 `grep cannot search a protected credential path`。这是有意的，不是文件损坏。
- **web_fetch 审批**：非完全访问模式下，外部 URL 会先弹出「电脑端请求审批」；查询串在审批卡中显示为 `?<redacted>`。点「拒绝」会让工具返回 `not approved (rejected)` 并结束该次外发；点「允许一次」只放行这一次。
- **模型 Key 存储**：`model_key_*` / `search_key_*` 已用 Android Keystore AES-256-GCM 加密（`enc:v1:` 前缀）。如果 Keystore 不可用，App 会拒绝以明文启动 Host；清除 Key 或恢复默认配置时会一并删除加密值。
