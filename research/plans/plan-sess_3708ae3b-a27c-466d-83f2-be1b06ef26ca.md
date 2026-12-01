# DeepSeek Harness Mobile — M1 核心闭环实施计划

## Context（为什么做、依据什么）

目标来自 `deepseek-harness-mobile-plan.md`：把 DSH 装进口袋，做 **Flutter 安卓原生 UI + 纯局域网远程控制插件**，不做桌面 UI 套壳、不走公网中继。本期按你确认的三项决策收敛为：

- **范围：M1 核心闭环**——配对连接、会话列表、下发任务、流式执行过程、手机审批。
- **桌面路线：新建独立插件** `@local/dsh-mobile-gateway`，TLS + WSS + JSON-RPC，复用现有 dsh-link 的服务桥/配对/面板经验，但不动 dsh-link。
- **手机端：Flutter 从零**，按 M1 页面原生实现。

已在本机核实的关键事实（不是假设）：

| 事实 | 依据 |
|---|---|
| DSH 是 Cordis 插件树，Node/TypeScript；插件通过 `package.json.dsh.bundle.patch` 插入 profile | `@deepseek-ai/dsh-package-manifest`、`dsh-plugin-manager` 类型；`~/.dsh/profiles/desktop/package.json` |
| Host 侧可直接调用 `sessionController`、`workspaceFiles`、`terminalController`、`approval` 事件 | `dsh-api-session-controller`、`dsh-api-workspace-files`、`dsh-api-terminal-controller`、`dsh-user-approval` 类型 |
| 会话 wire 能力已齐全：`session.list/page/follow/create/prompt/cancel/rename/fork/modelCatalog/selectModel/projections` | `dsh-api-session-controller/lib/typert.remote-client.d.ts` |
| 审批是 waterfall 事件 `approval/request`，可 `prepend` 抢先接管，返回 `allowed-once/rejected/cancelled/unavailable` | `dsh-user-approval/lib/types/types.d.ts`、`cordis/lib/types/events.d.ts` |
| DSH Web CLI **拒绝** `--host 0.0.0.0`；Electron 桌面端是 `file:// + IPC`，没有可依赖的 HTTP origin | `dsh-web-app/lib/types/startup.d.ts`、`dsh-host-webserver` 文档注释 |
| 因此不能把官方 `/api` 当稳定入口；插件必须**自己监听局域网端口** | 以上两条 + `dsh-api-gateway`/`dsh-client-connection` 的 web-only 载体 |
| 本机已有可复用先例：`@local/dsh-link 0.2.1`（配对、设备身份、网关、服务桥、设置面板、断线重连） | `G:\Downloads\DSH插件开发\plugin` |
| 环境：Android SDK/AVD 已就绪（`zcode_test`、`dsh_apk`）；JDK 17 在 `C:\DevTools\jdk\jdk-17.0.20.1+1`；Node 24.21.0 + pnpm 11.28.5 在 DSH 运行时内；**Flutter SDK 尚未安装** | `android_preflight`、`C:\DevTools`、`G:\DSH\resources\runtime` |

本期工程落在当前工作区：`G:\新建文件夹\zcode\研究\deepseek-harness-mobile\`。

---

## M1 验收标准

1. 手机与电脑同一局域网，能通过 mDNS 发现；发现失效时可用二维码/手动 IP 兜底。
2. 扫码或输入 6 位一次性配对码完成配对；TLS 证书指纹固定；重启后免配对重连。
3. 手机看到真实会话列表（标题、更新时间、运行状态、模型），能打开历史消息。
4. 手机向指定会话下发任务；能看到助手文本流式输出、工具调用卡片、执行状态。
5. 电脑端触发审批时，手机弹出审批卡片；手机批准/拒绝能真实影响 Agent 执行。
6. 断网/切后台后自动重连；重连后会话状态可恢复；前台服务通知常驻。
7. 插件只监听局域网；非私网来源拒绝；无公网端口、无中继、无云端依赖。

---

## 架构

```
┌──────────────────────────────┐
│ Flutter Android App           │
│ 连接/配对 · 会话列表 · 对话流  │
│ 审批卡片 · 前台服务/重连       │
└──────────────┬───────────────┘
               │ WSS + TLS1.3（证书指纹 pinning）
               │ JSON-RPC 2.0 风格信封 + seq/ack
┌──────────────▼───────────────┐
│ @local/dsh-mobile-gateway     │  ← 跑在 DSH Host 进程内（Electron/Web 都可）
│  TLS/WSS 服务 · mDNS 广播      │
│  配对/设备令牌/权限/审计       │
│  会话桥 · 事件归一化 · 审批桥   │
│  本机配对面板（QR/设备管理）    │
└──────────────┬───────────────┘
               │ Cordis 服务 / 事件（进程内）
┌──────────────▼───────────────┐
│ DSH 运行时：sessionController │
│ approval waterfall · Agent    │
│ 会话日志 / 工具 / 模型         │
└──────────────────────────────┘
```

关键取舍：**不代理官方 Web `/api`**，避免受 `--host` 限制和 Electron 无 HTTP origin 的影响；插件直接调 Host 服务，手机说我们自己的、可版本化的 `dsm/1` 协议。

---

## 仓库结构

```
deepseek-harness-mobile/
├─ plugin/                         # @local/dsh-mobile-gateway
│  ├─ package.json                 # dsh.bundle.patch + dsh.client
│  ├─ cordis.patch.yml             # insert 本插件行
│  ├─ src/
│  │  ├─ index.ts                  # apply(ctx, config)、Config、effect 生命周期
│  │  ├─ config.ts                 # host/port/tls/pairing/security/features
│  │  ├─ server.ts                 # https + ws 服务、LAN 过滤、限速、心跳
│  │  ├─ protocol.ts               # dsm/1 信封、错误码、seq/ack、能力协商
│  │  ├─ pairing.ts                # 6 位码、TTL、尝试次数、二维码 payload
│  │  ├─ devices.ts                # 设备存储、token 哈希、tier、吊销、审计
│  │  ├─ discovery.ts              # bonjour-service mDNS 广播
│  │  ├─ session-bridge.ts         # sessionController 适配 + 事件归一化
│  │  ├─ approvals.ts              # approval/request prepend 桥接
│  │  ├─ panel.ts                  # 回环配对面板 API（QR/码/设备）
│  │  ├─ audit.ts                  # audit.jsonl
│  │  └─ dsh-services.ts           # 安全解析 ctx 服务，隔离 DSH 版本差异
│  ├─ client/panel.js              # DSH 设置页「手机远控」模块（可选/降级）
│  ├─ tests/                       # node:test 单测 + 假 ctx
│  └─ scripts/dev-install.ps1      # 打包并 dsh plugin add
├─ app/                            # Flutter Android
│  ├─ pubspec.yaml
│  ├─ lib/
│  │  ├─ main.dart
│  │  ├─ core/net/{ws_client,tls_pin,protocol,reconnect}.dart
│  │  ├─ core/storage/{secure_store,db}.dart
│  │  ├─ features/connect/         # 发现、扫码、手动 IP、配对
│  │  ├─ features/sessions/        # 列表、搜索、新建
│  │  ├─ features/chat/            # 时间线 reducer、流式、工具卡片
│  │  ├─ features/approval/        # 审批 Sheet
│  │  └─ features/settings/
│  └─ android/                     # 权限、前台服务、通知渠道
├─ protocol/                       # dsm/1 方法表 + JSON Schema + 示例
├─ tools/                          # e2e 客户端、模拟审批、抓包脚本
└─ docs/                           # 安装、配对、排障、验收清单
```

---

## `dsm/1` 协议（M1 子集）

**传输**：WSS（TLS 1.3），路径 `/mobile`，文本帧 JSON；单帧上限 1 MiB；后续 M2 文件传输走二进制帧。

**信封**：

```json
{"v":1,"id":"c-1","method":"session.list","params":{}}
{"v":1,"id":"c-1","ok":true,"result":{"items":[]}}
{"v":1,"id":"c-1","ok":false,"error":{"code":"FORBIDDEN","message":"...","retryable":false}}
{"v":1,"event":"session.message","seq":42,"data":{}}
```

**握手/配对**：

1. 客户端校验 TLS 证书 SHA-256 指纹（与二维码/发现 TXT 中的 `fp` 比对）。
2. `sys.hello` → `{proto:"dsm/1", serverId, name, version, capabilities}`。
3. 未配对：`pair.request {code, device:{id,label}}` → `{deviceId, token, tier}`；令牌 32 字节随机、服务端只存哈希、客户端进 `flutter_secure_storage`。
4. 已配对：`sys.auth {deviceId, token}`。
5. 重连：`sys.resume {deviceId, token, lastSeq}`；能续则补发环形缓冲事件，不能续返回 `resyncRequired:true`，客户端重拉快照。

**M1 方法**：

| 域 | 方法 |
|---|---|
| 系统 | `sys.hello`、`sys.auth`、`sys.resume`、`sys.ping`、`sys.info` |
| 配对 | `pair.request`、`pair.status` |
| 会话 | `session.list`、`session.page`、`session.follow`（订阅）、`session.unfollow`、`session.create`、`session.prompt`、`session.cancel`、`session.rename`、`session.selectModel`、`session.modelCatalog` |
| 审批 | `approval.decide` |
| 设备 | `device.list`、`device.revoke`（owner） |

**M1 事件**（服务端归一化，Flutter 只做 UI reducer）：

- `session.snapshot`：header + 最近记录 + cursor + 运行状态。
- `session.message`：`{id, role:'user'|'assistant', text, ts}`（durable 消息）。
- `session.assistant`：`{attemptId, index, kind:'text'|'reasoning', delta}`（流式文本/推理）。
- `session.tool`：`{callId, phase:'call'|'result', name, args?, result?, isError?, error?}`。
- `session.turn`：`{turn, phase:'start'|'end', reason?}`。
- `session.status`：`{sessionId, running}`。
- `session.changed`：列表增删/活动变化。
- `approval.request`：`{approvalId, sessionId, toolName, callId?, argsPreview?, reason?, expiresAt}`。

**审批策略**：插件 `ctx.on('approval/request', handler, { prepend: true })`。有 operator 设备在线时手机优先，超时（默认 60s）`return next()` 交给桌面 UI；无手机在线直接 `next()`。手机只提供 `allowed-once` / `rejected`，不做“永久允许”。

**安全模型**：自签名 TLS（首次启动生成，存 `~/.dsh/mobile-gateway/tls/`）+ 证书指纹 pinning；设备令牌 + 权限 scope（viewer/operator，M2 再加 terminal/admin）；只允许私网来源；每 IP 连接/请求限速；配对码 10 分钟、错 3 次作废；审计 `audit.jsonl`（默认只记方法/会话/结果，不记正文）。

---

## 桌面插件实现要点

### DSH 集成

- 插件入口：`export function apply(ctx, config)` + `export const Config`（Standard Schema）；用 `ctx.effect()` 管理服务/心跳/发现的启动与回收。
- **不要声明硬 `inject`**（dsh-link 有过全或无导致静默 INACTIVE 的事故）；用 `dsh-services.ts` 运行时安全解析 `sessionController`、`workspaceFiles`、`terminalController`、`webServer`，缺失时给清晰错误。
- 会话桥：
  - `sessionController.list()` → 列表。
  - `sessionController.page({address:{kind:'session',sessionId}, throughSeq, maxMessages})` → 历史。
  - `sessionController.follow({address, assistantStream:true}, signal)` → 快照 + durable 事件 + assistant 流。
  - `sessionController.prompt({requestId, sessionId, mode:'queue', content:[{type:'text',text}], clientTimeZone})`。
  - `sessionController.cancel/rename/create/modelCatalog/selectModel` 按 dsh-link 已验证的形状适配。
- 事件归一化在 `session-bridge.ts` 完成：把 `user/message`、`assistant/message`、`tool/call`、`tool/result`、`turn/start|end`、`assistant-stream` 的 `text-delta/reasoning-delta/tool-call-delta` 转成上表事件；assistant 增量按 50–80ms 合并，避免刷爆手机。
- 审批桥：从 `tool/call` 缓存 `callId → {name,args}`，审批事件里带上 `argsPreview`；超时清理。
- 列表实时性：监听 `api-session/added|removed|status|activity`，广播 `session.changed`。

### 监听与配对

- `server.ts`：`https.createServer`（TLS 1.3，`selfsigned` 生成 CA/leaf，SAN 覆盖本机 LAN IPv4/主机名）+ `ws` 的 `noServer` upgrade；只允许 `127.0.0.1`、`10/8`、`172.16/12`、`192.168/16`、链路本地；非私网直接断开。
- mDNS：`bonjour-service` 发布 `_dsh-mobile._tcp`，TXT `{v:1,id,name,port,fp}`；**配对码不进 mDNS**，只进二维码/面板。
- 二维码 payload：`dsh-mobile://pair?host=<LAN IP>&port=9450&fp=SHA256:...&code=123456&v=1`。
- 本机面板：
  - 优先注册到 `ctx.webServer`（web profile），路径 `/dsh-mobile/*`，同源校验 + 仅回环。
  - Electron 无 `webServer` 时，启动独立的 `127.0.0.1:panelPort` 面板服务，日志输出带一次性 token 的 URL；同时写 `pairing.html` 兜底。
  - 面板显示：连接状态、二维码、当前配对码/倒计时、已配对设备（tier/最后在线/吊销）、日志尾部。
- DSH 设置页模块 `client/panel.js` 复用 dsh-link 的 `window.__ModuleLoader__.load` + `ctx.slots.inject('settings.section', ...)` 模式；Electron 下不可用则走独立面板 URL。

### 打包/安装

`package.json`：

```json
{
  "name": "@local/dsh-mobile-gateway",
  "version": "0.1.0",
  "type": "module",
  "main": "lib/index.js",
  "dsh": {
    "bundle": { "patch": "./cordis.patch.yml" },
    "client": { "platform": "web", "inject": ["@deepseek-ai/dsh-client-ui-settings"] }
  },
  "engines": { "dsh": ">=0.2.1-alpha.1 <0.3.0" },
  "dependencies": { "ws": "^8", "bonjour-service": "^1", "selfsigned": "^2", "qrcode": "^1" }
}
```

`cordis.patch.yml` 只做一件事：`insert` 一行 `id: dsh-mobile-gateway, name: '@local/dsh-mobile-gateway'`。

安装脚本 `scripts/dev-install.ps1`：`npm pack` → `G:\DSH\resources\runtime\cli\bin\dsh.cmd plugin add <tgz>`；失败时回退为在 `~/.dsh/profiles/desktop/package.json` 增加 `file:` 依赖 + `pnpm install`，并提示重启 DSH。M0 先用 `dsh plugin --help` 确认子命令名。

---

## Flutter App 实现要点

**依赖**：`flutter_riverpod`、`go_router`、`drift` + `sqlite3_flutter_libs`、`flutter_secure_storage`、`web_socket_channel`、`nsd`、`mobile_scanner`、`flutter_local_notifications`、`flutter_foreground_task`、`intl`。

**网络层**：

- `tls_pin.dart`：`HttpClient..badCertificateCallback` 里取 `X509Certificate.der`，SHA-256 与配对时固定的 `fp` 比对；不匹配立即断开并提示“证书已变化，请重新配对”。
- `ws_client.dart`：连接 `wss://host:port/mobile`，`sys.hello` → `sys.auth`/`pair.request` → 事件循环；请求 id 关联 Future；指数退避重连（1s→30s）；`lastSeq` 续传；失败返回 `resyncRequired` 时重拉快照。
- 心跳 15s、45s 无响应判死；Android 前台服务保活，通知文案“已连接电脑 · <host>”。

**状态**：

- `connectionProvider`：连接阶段、设备信息、tier、错误。
- `sessionsProvider`：列表 + `session.changed` 增量。
- `chatProvider(sessionId)`：时间线 reducer；处理 `session.snapshot/message/assistant/tool/turn/status`；按 messageId/callId upsert，流式文本节流重排。
- `approvalProvider`：待审批队列、倒计时、批准/拒绝。
- 本地 drift：会话列表/消息缓存/待发送队列；M1 只做缓存，离线发送 M2。

**页面**：

1. `ConnectPage`：mDNS 发现列表、扫码、手动 IP:端口、指纹确认、配对码输入、设备名。
2. `SessionsPage`：列表（标题/时间/运行中/模型）、下拉刷新、搜索、新建会话。
3. `ChatPage`：消息时间线、流式助手气泡、工具调用卡片（名称/参数/结果/错误）、运行状态条、停止按钮、输入框、模型选择。
4. `ApprovalSheet`：工具名、原因、参数预览、倒计时、允许一次/拒绝。
5. `SettingsPage`：连接信息、设备权限、解除配对、前台服务开关、关于。

**Android**：`INTERNET`、`ACCESS_NETWORK_STATE`、`ACCESS_WIFI_STATE`、`CHANGE_WIFI_MULTICAST_STATE`、`CAMERA`、`POST_NOTIFICATIONS`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_DATA_SYNC`；通知渠道；电池优化白名单引导。

---

## 实施阶段与退出条件

### Phase 0 — 环境与骨架（0.5–1 天）

- 安装 Flutter SDK 到 `C:\DevTools\flutter`（中国镜像：`FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`、`PUB_HOSTED_URL=https://pub.flutter-io.cn`）；设置 `JAVA_HOME=C:\DevTools\jdk\jdk-17.0.20.1+1`、`ANDROID_HOME=C:\Users\29316\AppData\Local\Android\Sdk`、`GRADLE_USER_HOME=C:\DevTools\gradle-home`。
- `flutter doctor -v` 全绿；启动 `zcode_test` 模拟器；`flutter devices` 可见。
- 新建仓库骨架、协议文档、插件 `package.json`/patch、Flutter `flutter create --platforms=android app`。
- **退出**：`flutter build apk --debug` 成功；插件空壳能被 DSH 加载（日志出现 `dsh-mobile-gateway`）。

### Phase 1 — 连接、配对、面板（2–3 天）

- 实现 `server.ts`：TLS 自签、WSS、LAN 过滤、限速、心跳、信封编解码。
- 实现 `pairing.ts`/`devices.ts`：6 位码、TTL、尝试限制、token 哈希、设备列表/吊销。
- 实现 `discovery.ts` mDNS；`panel.ts` + `client/panel.js` 显示二维码/码/设备。
- Node e2e：用临时客户端完成 hello → pair → auth → ping → resume。
- **退出**：手机模拟器/Node 客户端可配对；重启插件后 token 免配对；错误码/超时/限速用例通过。

### Phase 2 — 会话桥、流式、审批（3–5 天）

- `session-bridge.ts` 接入 `sessionController`：list/page/follow/create/prompt/cancel/rename/modelCatalog/selectModel。
- 事件归一化 + 50–80ms 合并；`session.snapshot/message/assistant/tool/turn/status` 全部打通。
- `approvals.ts`：prepend 监听、手机审批、超时回退桌面、`callId→args` 缓存。
- 安装到 `~/.dsh/profiles/desktop`，用真实 DSH 会话跑 `tools/e2e-session.mjs`：列会话 → 打开 → prompt → 收流 → 审批 → 取消。
- **退出**：真实 DSH 上完成一次“手机下发任务 + 流式输出 + 手机审批”的端到端；断线重连后收到 `session.snapshot` 恢复。

### Phase 3 — Flutter M1 UI（4–6 天）

- 连接页/配对页/会话列表/对话时间线/工具卡片/审批 Sheet/设置页。
- TLS pinning、请求超时、重连、seq 续传、前台服务、通知权限。
- `flutter analyze` 0 error；`flutter test` 覆盖 reducer/协议编解码/指纹校验。
- 模拟器安装 debug APK，连接电脑插件完成端到端。
- **退出**：M1 七条验收标准全部通过（见上）。

### Phase 4 — 加固与交付（2–3 天）

- 权限矩阵、审计日志、限速、错误文案、空状态/离线态/证书变化提示。
- 打包：插件 tgz + 安装脚本；Flutter debug APK；README/排障/验收清单。
- **退出**：新机器按 README 可在 15 分钟内完成安装、配对、跑通一次任务。

---

## 验证方式

**插件单测/集成**（`plugin/`）：

```powershell
npm test            # node:test：信封、配对、token、权限、限速、归一化
npm run typecheck
node tools/e2e-pair.mjs      # 临时客户端：hello/pair/auth/resume
node tools/e2e-session.mjs   # 真实 DSH：list/page/follow/prompt/approval
```

**Flutter**：

```powershell
flutter analyze
flutter test
flutter build apk --debug
flutter run -d emulator-5554
```

**人工验收脚本**：

1. PC 启动 DSH（`G:\DSH\DeepSeek Harness.exe`），确认插件日志有监听地址/二维码。
2. 模拟器打开 App → 扫码/手动 IP → 输配对码 → 会话列表出现真实会话。
3. 打开一个会话 → 发“列出当前工作区文件并总结” → 观察助手文本流、工具卡片。
4. 在 PC 端触发一次需要审批的工具调用 → 手机弹出审批 → 允许一次 → Agent 继续完成。
5. 关闭 Wi-Fi 10 秒再开 → App 自动重连 → 会话状态恢复。
6. App 退到后台/锁屏 10 分钟 → 前台服务保持，回来仍在线。

---

## 风险与对策

| 风险 | 对策 |
|---|---|
| DSH Host 服务形状随版本变化 | 所有调用集中在 `dsh-services.ts`/`session-bridge.ts`；启动时能力探测；`engines.dsh` 限定版本；e2e 在真实 DSH 跑 |
| Electron 无 `webServer`，设置面板不可用 | 插件自带独立回环面板 + 一次性 token URL；DSH 设置页模块作为增强 |
| 审批 waterfall 与桌面 UI 抢答 | `prepend` + 手机优先 + 60s 超时 `next()`；配置可切 `desktop-first`；e2e 覆盖双端同时在线 |
| Android 杀后台/厂商限制 | 前台服务 + 电池优化白名单引导；重连退避；M2 通知兜底 |
| mDNS 在校园网/AP 隔离失效 | 二维码/手动 IP 作为 P0 兜底；不承诺跨 VLAN |
| 自签证书变更导致连不上 | 二维码/发现 TXT 带指纹；证书变化时 App 明确提示“重新配对”；支持面板一键轮换 |
| Flutter 依赖下载慢/失败 | 使用 flutter-io.cn 镜像；先跑 `flutter doctor`/空项目，再引依赖 |
| 流式帧过多拖垮手机 | 服务端 50–80ms 合并；单帧上限；背压丢中间帧、保留最新文本 |

---

## 后续（不在本期实现）

- **M2**：文件双向互传（分块+哈希）、任务完成/待审批通知、远程终端（独立 `terminal` scope + 命令白名单 + 二次确认 + 审计）。
- **M3**：Office 文档、邮件/日历/待办、知识库/WebDAV、MCP 可视化管理；每个方向独立插件、独立发布。
- **iOS**：协议与 UI 分层保持平台无关，M1 不建 iOS 工程。

## 本期不做

公网访问/中继、iOS 上架、替代 DSH 运行时、Office/MCP 功能、远程终端、文件传输、通知推送（仅保留前台服务常驻通知）。