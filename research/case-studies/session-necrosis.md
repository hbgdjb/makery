# DSH Mobile 会话坏死排查与 1.4.5 修复

> 范围：本机模式（手机内置 DSH Runtime），标准版与特别版共用。
> 排查版本：App 1.4.4 / gateway 0.1.44 / runtime android-71。
> 修复版本：App 1.4.5 / build 2026112302 / gateway 0.1.45 / runtime android-73。
> 验证设备：x64 `zcode_test`（API 35）；arm64 真机待验。

## 0. 结论

“会话坏死”不是单点故障，而是五个独立缺口叠加。按用户可见现象：

| 现象 | 直接原因 | 为什么之前修不好 |
|---|---|---|
| 退出后换模型，旧会话再也发不出去 | DSH 为每个会话持久化 `modelSelection`；特殊版换模型会重启宿主并整体替换 provider 配置，旧会话仍指向已被移除的模型，之后每轮 `UNKNOWN_MODEL` | 之前只修 Key 生命周期和连接层，没有迁移会话级模型 |
| 后台冻结后会话不动 | 宿主被冻结（SIGSTOP）/卡死时端口仍监听、进程仍在，`start()` 与 App 都认为 `RUNNING`；WebSocket 也没有应用层心跳 | 1.3.2 只解决了“孤儿宿主被杀死”的情况，没解决“宿主活着但不能服务” |
| 划掉后台/宿主被杀后会话不可用 | 非聊天页没有运行时监管；聊天页的重连换了新 socket 却没有重新订阅 | 修复只做在 ChatPage，且判断依赖 `_connectionLost` |
| 网关修复“装了不生效” | 运行时升级会保留 `runtime/home`；离线 pnpm 失败时回滚旧 `node_modules`，或新 App 接管旧孤儿宿主，旧网关继续运行 | 没有校验设备内网关版本，也没有在替换运行时前结束孤儿 |

## 1. 关键机制（排查依据）

1. **会话模型是持久化的**：`session.projections.values.modelSelection.next` 记录 provider/model。`agent.model.select()` 会写事件；`resolveCallConfig` 在模型不存在时抛 `UNKNOWN_MODEL`。
2. **写锁属于 Agent，不属于订阅**：`session.follow` 是只读观察（`sessionQuery.observeSession`），不占写锁；`prompt` / `selectModel` / 权限操作会 `resolveAgent`，`agents.resume` 打开 `session.lock` 写句柄。因此“历史可读、实时订阅失败”不一定是日志坏了，可能是恢复 Agent 失败。
3. **宿主生命周期**：Kotlin `ProcessBuilder + setsid` 启动 Node；App 死亡后宿主可能作为孤儿存活，靠 `local-connect.json` v2 + `host.lock` 被下一次启动接管。
4. **运行时升级**：`installIfNeeded` 保留 `runtime/home`（会话、凭据、配对），只合并 profile 元数据；`node_modules` 由 `provisionPlugins()` 的离线 pnpm 重建，失败则回滚旧树。

## 2. 五个根因与证据

### 2.1 换模型 → 旧会话 `UNKNOWN_MODEL`

- 复现（Windows mobiletest 真实 Host）：会话选中 `local/deepseek-v4.1-flash` → `models.configure` 换成 `local/mock-two` → 再发消息，turn 直接以 `UNKNOWN_MODEL` 结束；`modelSelection.next` 仍是旧模型。
- 特殊版 `SpecialModelSettingsPage._save` 每次换模型都 `runtime.restart()`，所以“退出换模型”必然重启宿主，问题稳定出现。

### 2.2 冻结 → 假 `RUNNING`

- `DshRuntime.start()` 原来只检查 `status == RUNNING && 端口监听 && pid 存活`；被 SIGSTOP 的进程这三个条件全部满足。
- `adoptedHost()` 同样只检查 pid + 端口，会把冻结宿主当作可用宿主接管。
- 客户端 `MobileClient._startPing` 只发 ping，不检查 pong；宿主冻结后 socket 仍 `open`，App 永远显示“已连接”。实测 SIGSTOP 宿主后 45 秒内 App 无任何重连/报错。

### 2.3 重连 → 新 socket 没有订阅

- `ChatPage._onClientChanged` 原来只在 `_connectionLost || _followLost || _readOnly || !_snapshotReceived` 时重新订阅。心跳重连/静默断线不会设置 `_connectionLost`，于是 App 以为还订阅着旧流，聊天“在线但不再更新”。
- 网关侧 `conn.subscriptions` 随旧 socket 关闭而清空，新连接必须重新 `session.follow`。

### 2.4 非聊天页没有监管

- 实测 1.4.4：在首页 `kill -9` 宿主，App 连续 90 秒以上只做 connect 重试，不会调用 `startLocalMode()`；连接页只能手动点“启动本机 DSH”。
- 只有 ChatPage 有 20 秒 `_recoverConnection` 计时器。

### 2.5 升级静默保留旧网关 / 接管旧宿主

- 设备实测：升级前 `files/dsh/runtime/home/.dsh/profiles/local/node_modules/@local/dsh-mobile-gateway` 为 0.1.44，且不含 `ensureSessionModel`。
- `mergeProfileSupport` 只更新 `package.json` / `gateway.tgz`，不替换 `node_modules` 里的 gateway；`provisionPlugins` 失败会回滚旧树。
- `installIfNeeded` 在替换 `runtime/dsh` 前不结束孤儿宿主；启动时 `adoptedHost` 会合法接管旧运行时。

## 3. 修复

### 3.1 网关 0.1.45（`plugin/src/session-bridge.ts`）

- 新增 `modelEpoch` + `modelCheckedEpoch` 缓存。
- `models.configure` / `models.reset`：`invalidateModelChecks()`；配置成功后 `migrateLiveSessions()`，把存活会话的旧 `modelSelection` 迁移到新默认模型。
- `session.prompt`：发送前 `ensureSessionModel()`，按 epoch 只校验一次；模型不在当前 catalog 时 `selectModel(default)`，冷会话也覆盖。
- `session.selectModel`：成功后记录该会话已校验。
- 迁移失败只记日志，不阻断请求；App 仍可用模型服务页处理。

### 3.2 客户端探活（`app/lib/core/net/mobile_client.dart`）

- 记录 `_lastInboundAt`，任何事件/回包/pong 都刷新。
- 15 秒 ping；超过 45 秒没有任何入站帧判定假连接，主动 `_forceReconnect`。
- 新增 `checkLiveness()`：回前台先发 `sys.ping`（5 秒超时），失败立即断开重连。
- `sys.hello` 比对 `bootId`；宿主换代后重置 `_lastSeq`，避免回放旧事件（包括旧 `session.error`）。

### 3.3 会话页（`app/lib/features/chat/chat_page.dart`）

- 新增 `_clientWasConnected` 连接边沿：每次新连接都强制 `_follow(force: true)` 重新订阅。
- 后台暂停记录所有场景（不只在运行中）；回前台超过 5 秒先 `checkLiveness()`，再按需强制重订阅。
- 新增「重启本机」：`SESSION_BUSY` / `SESSION_CORRUPT` / 连续 3 次订阅失败时，先断开客户端、重启运行时、重连并重订阅（派生副本仍保留为最后手段）。
- `UNKNOWN_MODEL` / `MODEL_UNAVAILABLE` 归入模型错误，直接显示「模型服务」入口。
- `_refreshUsage` 用服务端 `modelSelection` 更新模型 chip，迁移后不再显示旧模型。

### 3.4 Android 运行时（`DshRuntime.kt` / `RuntimeChannel.kt`）

- `isProcessStopped()` 读取 `/proc/<pid>/stat`，接管与 `start()` 都拒绝 `T/t/Z/X` 状态。
- 新增 `restartIfUnresponsive()`：loopback TLS 握手（2.5s×2）证明 Node 事件循环活着；冻结时 `SIGKILL` 快速清理，卡死时走正常 `stop()/start()`。`startLocalMode()` 每次先走这里。
- `RuntimeChannel` 的 `restartIfUnresponsive` 先启动前台服务，避免冷启动的宿主没有服务保护。
- 升级路径：替换运行时时先 `cleanupStaleHosts()`；`mergeProfileSupport()` 读取 APK 内置 gateway 版本，与本地 package 不一致时直接覆盖，再交给 pnpm；pnpm 失败回滚的也是新树。

### 3.5 全局恢复（`app/lib/app_controller.dart`）

- 本机模式 15 秒监管：client 非 connected 且间隔 ≥45 秒时调用 `startLocalMode()`；配对被确保、`_startingLocal` 防重入。
- `startLocalMode()` 改为先 `restartIfUnresponsive()`，再 `start()`；已连接且本机模式则直接返回。
- 模型页 / 特别版模型页 / 设置页 / 插件页 / 代码图谱页的重启入口统一走 `startLocalMode()` 并校验 `status.isRunning`；特别版不再把重启失败报成成功。

## 4. 验证

- 网关 `npm test` 95/95（新增模型迁移与“可用模型不迁移”用例）。
- Flutter analyze 0 errors（4 条既有 info）；`flutter test` 113/113。
- Windows mobiletest 真实 Host：provider 换模型后旧会话自动迁移，回合返回 `ONLINE-TWO`，`modelSelection` 投影更新。
- x64 `zcode_test`：
  - 升级 android-71 → android-73：设备内 gateway 确认为 0.1.45，会话与配对保留。
  - 换模型：旧会话自动迁移并返回 `ONLINE-TWO`；App 内发送 `hello` 正常回复。
  - 首页 `kill -9` 宿主：约 15 秒自动重启并连上。
  - `SIGSTOP` 冻结宿主：首页路径约 105 秒自动重建（45 秒心跳 + 重连 + 探活/重启）；聊天页退后台再回前台路径约 7 秒恢复。
  - `am force-stop`：重新启动后宿主自动拉起，原会话继续对话。
  - 恢复后聊天历史、模型 chip、输入框均正常，无残留错误横幅。

## 5. 剩余风险

- vivo 真机的 App Freezer 行为与 AOSP 不同，手臂/冻结时机需真机复测；但“进程在、服务不在”的判定现在有 TLS 探活兜底。
- `SESSION_BUSY` 的「重启本机」按钮没有构造真实写锁冲突场景，只验证了代码路径。
- 模型迁移目前只在同一 `local` provider 被替换时实测；跨 provider（如 `opendesign` 被移除）走同一 `ensureSessionModel` 逻辑。
- 重启宿主会中断正在执行的回合；日志会在下次 resume 时闭合为“中断”，对话内容不丢失。
