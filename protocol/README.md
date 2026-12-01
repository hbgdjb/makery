# dsm/1 — DSH Mobile Gateway Protocol (M2)

M1：连接/配对、会话列表、历史、流式执行、审批。
M2：文件双向互传、任务完成/待审批通知、远程终端（白名单 + 二次确认 + 审计）。

## 1. Transport

- `wss://<host>:<port>/mobile`，TLS 1.3，自签名证书。
- 客户端必须校验证书 SHA-256 指纹（`sys.hello.fingerprint` 或二维码 `fp`），不匹配立即断开。
- 文本帧 UTF-8 JSON；单帧上限 1 MiB。
- 心跳：WebSocket ping/pong 15s；应用层 `{"v":1,"type":"ping"}` 可选。

## 2. Envelopes

Request:

```json
{"v":1,"id":"c-1","method":"session.list","params":{}}
```

Success:

```json
{"v":1,"id":"c-1","ok":true,"result":{"items":[]}}
```

Failure:

```json
{"v":1,"id":"c-1","ok":false,"error":{"code":"AUTH_REQUIRED","message":"请先配对或认证","retryable":false}}
```

Event:

```json
{"v":1,"event":"session.message","seq":42,"data":{"sessionId":"s-1","id":"m1","role":"assistant","text":"...","ts":1760000000000}}
```

`seq` 是服务端单调递增的事件序号；客户端记录最后收到的 `seq`，重连时通过 `sys.resume.lastSeq` 续传。

## 3. Handshake / pairing

1. `sys.hello`（未认证可用）→

```json
{
  "proto": "dsm/1",
  "version": "0.1.0",
  "serverId": "SHA256:...",
  "bootId": "boot_...",
  "name": "DSH Mobile Gateway",
  "fingerprint": "SHA256:...",
  "pairingRequired": true,
  "capabilities": {"sessions": true, "approvals": true, "files": true, "terminal": false, "notifications": true}
}
```

2. 首次配对 `pair.request`：

```json
{"code":"123456","label":"Pixel 9"}
```

→ `{deviceId, token, tier, server}`。`token` 只返回一次，客户端存入安全存储。

3. 再次连接 `sys.auth`：

```json
{"deviceId":"dev_...","token":"..."}
```

4. 断线重连 `sys.resume`：

```json
{"deviceId":"dev_...","token":"...","lastSeq":41}
```

→ `{tier, resyncRequired, replayed, server}`。`resyncRequired=true` 时客户端重新拉 `session.list` 并重新 `session.follow`。

## 4. Methods (M1 core)

| Method | Tier | Params | Result |
|---|---|---|---|
| `sys.hello` | — | `{}` | server info |
| `sys.auth` | — | `{deviceId, token}` | `{tier, device, server}` |
| `sys.resume` | — | `{deviceId, token, lastSeq}` | `{tier, resyncRequired, replayed, server}` |
| `sys.info` | viewer | `{}` | server info |
| `pair.request` | — | `{code, label}` | `{deviceId, token, tier, server}` |
| `pair.status` | viewer | `{}` | `{paired, device, server}` |
| `device.list` | owner | `{}` | `{devices}` |
| `device.revoke` | owner | `{deviceId}` | `{revoked}` |
| `session.list` | viewer | `{}` | `{items}` |
| `session.page` | viewer | `{sessionId, throughSeq?, beforeSeq?, maxMessages?}` | `{records, hasMore}` |
| `session.projections` | viewer | `{sessionId}` | `{asOfSeq, values}` |
| `session.follow` | viewer | `{sessionId}` | `{subscribed, sessionId}` |
| `session.unfollow` | viewer | `{sessionId}` | `{unsubscribed}` |
| `session.create` | operator | `{cwd?, workspaceId?, agentPreset?}` | `{sessionId}` |
| `session.prompt` | operator | `{sessionId, text, requestId?, receiptId?, delivery?}` | `{accepted, requestId, delivery, fallback?}` |
| `session.cancel` | operator | `{sessionId}` | `{accepted}` |
| `session.rename` | operator | `{sessionId, title}` | `{title, seq}` |
| `session.selectModel` | operator | `{sessionId, provider, model, reasoningEffort?}` | `{selected}` |
| `session.modelCatalog` | viewer | `{}` | model catalog |
| `approval.decide` | operator | `{approvalId, outcome}` | `{decided}` |

`session.follow` 后服务端推送归一化事件；同一连接对同一会话重复 follow 会替换旧订阅。

`session.prompt` 的 `delivery` 为 `steer`（运行中在最近的 step 边界插入）或 `queue`（当前轮结束后再处理）；省略时网关按会话运行状态选择。`requestId` 由客户端生成，DSH 会把它持久化为用户消息的 `source.rpcId`，并在 `session.message` 的 user 数据中带 `requestId` / `sourceKind`，供客户端精确对账。上游明确拒绝 steer 时网关回退 queue 并返回 `fallback: true`；超时或传输失败不自动重试。

### 4.1 M2 methods

| Method | Tier | Params | Result |
|---|---|---|---|
| `file.list` | viewer | `{sessionId, path?}` | `{path, entries:[{name,path,type,size?,mtimeMs?}]}` |
| `file.stat` | viewer | `{sessionId, path}` | `{path, type, size?, mtimeMs?}` |
| `file.read` | viewer | `{sessionId, path, offset?, limit?}` | `{path, offset, lines, text, eof}` |
| `file.readBytes` | viewer | `{sessionId, path, offset?, length?}` | `{path, offset, data(base64), eof}` |
| `file.download.start` | viewer | `{sessionId, path}` | `{downloadId, name, size}` |
| `file.download.chunk` | viewer | `{downloadId, offset, length}` | `{data(base64), offset, eof}` |
| `file.download.cancel` | viewer | `{downloadId}` | `{cancelled}` |
| `file.upload.start` | operator | `{sessionId, name, size}` | `{uploadId}` |
| `file.upload.chunk` | operator | `{uploadId, data(base64)}` | `{received}` |
| `file.upload.finish` | operator | `{uploadId}` | `{receiptId, file:{name,size}}` |
| `file.upload.cancel` | operator | `{uploadId}` | `{cancelled}` |
| `terminal.list` | operator | `{sessionId}` | `{terminals:[{id,title,shell,cwd,cols,rows,state,exitCode}]}` |
| `terminal.shells` | operator | `{sessionId}` | `{shells:[{path,name,args}]}` |
| `terminal.environment` | operator | `{sessionId}` | `{cwd,maxInputBytes,maxCols,maxRows,scrollback}` |
| `terminal.create` | operator | `{sessionId, shellPath?}` | terminal info |
| `terminal.follow` | operator | `{sessionId, id, attachmentId}` | `{streamId, attachmentId, id}` |
| `terminal.command` | operator | `{sessionId, id, attachmentId, command}` | `{accepted}` |
| `terminal.resize` | operator | `{sessionId, id, attachmentId, cols, rows}` | `{resized}` |
| `terminal.close` | operator | `{sessionId, id}` | `{closed}` |
| `skills.list` | viewer | `{}` | `{skills:[...], root, disabledRoot, restartRequired}` |
| `skills.read` | viewer | `{slug}` | `{...summary, skillMd, files:[{path,size,text?}]}` |
| `skills.validate` | viewer | `{entries:[{path,contentBase64}]}` | `{ok, errors, preview?}` |
| `skills.export` | operator | `{slug}` | `{slug, name, entries}` |
| `skills.save` | operator | `{slug?, skillMd, files?}` | `{slug, name, warnings}` |
| `skills.delete` | operator | `{slug}` | `{deleted}` |
| `skills.setEnabled` | operator | `{slug, enabled}` | `{slug, enabled}` |
| `skills.install` | operator | `{entries, overwrite?}` | `{slug, name, fileCount, warnings}` |

文件路径相对于会话工作区，使用 `/` 分隔；`..`、绝对路径、符号链接越界都会被拒绝。上传先分块写入临时区，`finish` 后返回 `receiptId`；把 `receiptId` 传给 `session.prompt` 即把文件交给 Agent。

`terminal.follow` 建立独占输入附件；`terminal.command` 只接受白名单命令，且拒绝换行、`; & | < >` 等串联/重定向。每次命令都写入 `audit.jsonl`（含命令原文）。终端输出通过 `terminal.frame` 瞬时事件推送。

`skills.*` 读写 `$DSH_HOME/skills`（启用）与 `$DSH_HOME/skills-off`（停用），由 DSH 自带的 `skill-filesystem` 扫描，网关不参与提示词注入。导入条目 `{path, contentBase64}` 必须全部通过服务端校验：相对路径、无 `..`、无符号链接、≤100 文件、≤2 MB、单文件 ≤512 KB、`SKILL.md` 在根目录、frontmatter 的 `name`/`description` 合法。`skills.install` 使用临时目录 + rename，失败回滚；`setEnabled` 在两个根之间原子迁移目录。返回不含绝对路径。

## 5. Events

| Event | Data |
|---|---|
| `session.snapshot` | `{sessionId, header, cursor, running, items[]}`；`items` 为 `message/tool/turn` |
| `session.message` | `{sessionId, id, role:'user'|'assistant', text, ts}` |
| `session.assistant` | `{sessionId, attemptId, index, kind:'text'|'reasoning'|'tool-call', phase:'start'|'chunk'|'end', delta, toolCallId?, toolName?, outcome?}` |
| `session.tool` | `{sessionId, callId, phase:'call'|'result', name?, arguments?, result?, isError?, error?}` |
| `session.turn` | `{sessionId, turn, phase:'start'|'end', reason?}` |
| `session.status` | `{sessionId, running}` |
| `session.changed` | `{kind:'added'|'removed'|'activity', session?, sessionId?, updatedAt?}` |
| `session.error` | `{sessionId, code, message}` |
| `approval.request` | `{approvalId, sessionId, toolName, callId?, argsPreview?, reason?, expiresAt}` |
| `approval.resolved` | `{approvalId, outcome:'allowed-once'|'rejected'|'timeout'|'cancelled'}` |
| `notify` | `{kind:'turn-end'|'approval', sessionId, title?, reason?, approvalId?, toolName?}` |
| `terminal.frame` | `{streamId, frame:{type:'snapshot'|'output'|'state'|'ack', ...}}`（瞬时、无 seq） |

`session.assistant` 的文本、推理和工具参数增量在服务端按 40ms 合并（每个会话一个 flush 定时器）；`phase:'end'` 表示一次 assistant attempt 结束。
会话事件（`session.snapshot/message/assistant/tool/turn`）的 `data` 都带 `sessionId`；服务端会把事件广播给所有已认证设备，客户端必须按 `sessionId` 过滤自己正在跟的会话。

`notify` 用于手机本地通知：`turn-end` 在任务完成时推送（含会话标题），`approval` 在审批到达时推送。`terminal.frame` 是瞬时事件，不进入 resume 重放；断线重连后重新 `terminal.follow` 会收到完整 screen snapshot。

## 6. Approval flow

1. 电脑端 Agent 触发 `approval/request`。
2. 网关 `prepend` 监听；若没有在线 operator 设备，立即 `next()` 交给桌面 UI。
3. 有手机在线：推送 `approval.request`，等待 `approval.decide`。
4. 手机返回 `allowed-once` / `rejected` → 网关广播 `approval.resolved` 并把结果返回 DSH；其他在线设备据此收起审批卡片。
5. 超时（默认 60s）→ 广播 `approval.resolved {outcome:'timeout'}` → `next()`，桌面 UI 仍可处理。
6. Agent 取消或连接断开 → 广播 `approval.resolved {outcome:'cancelled'}` 并清理 pending；不留下悬挂审批。

## 7. File transfer

- 目录浏览与文本预览走 `file.list` / `file.read`；二进制下载走 `file.download.*`（base64 分块，默认 256 KiB/块）。
- 上传走 `file.upload.*`（base64 分块，默认 192 KiB/块），单文件上限 `limits.maxUploadBytes`（默认 32 MiB）。
- 上传完成返回 `receiptId`；`session.prompt` 的 `receiptId` 会作为 `{type:'file', receiptId}` 内容交给 Agent。
- 所有路径都在会话工作区内解析；越界、符号链接逃逸、目录当文件读取都会返回 `FORBIDDEN`/`BAD_REQUEST`。

## 8. Remote terminal

- 默认关闭（`features.terminal=false`）；开启后仍受 `terminal.allowedCommands` 白名单限制。
- 手机端每次执行都必须二次确认；网关再次校验白名单与命令串联。
- 终端进程属于会话，WebSocket 断开不会杀进程；重新 `terminal.follow` 恢复 screen snapshot。
- 审计记录：`{ts, method:'terminal.command', sessionId, ok, detail:{command}}`。

## 9. Error codes

`BAD_ENVELOPE` · `BAD_REQUEST` · `UNKNOWN_METHOD` · `AUTH_REQUIRED` · `AUTH_FAILED` · `ALREADY_PAIRED` · `PAIR_CODE_INVALID` · `PAIR_CODE_EXPIRED` · `PAIR_CODE_EXHAUSTED` · `FORBIDDEN` · `NOT_FOUND` · `UPSTREAM` · `RATE_LIMITED` · `DISCONNECTED` · `INTERNAL`

## 10. Security rules

- 仅私网来源（10/8、172.16/12、192.168/16、169.254/16、loopback、IPv6 ULA/link-local）；默认拒绝公网。
- TLS 1.3 + 证书指纹 pinning；证书变化必须重新配对。
- 设备令牌 32 字节随机，服务端只存 SHA-256；解绑立即断开该设备连接。
- 配对码 6 位、10 分钟、最多 3 次错误；成功后立即失效。
- 默认 operator 权限；文件功能默认开启、终端默认关闭；插件管理不开放给手机。
- 审计只记录方法、设备、会话、结果、耗时；默认不记录提示词正文；`terminal.command` 强制记录命令原文。
- 文件读取/写入限定在会话工作区，拒绝 `..`、绝对路径与符号链接逃逸；上传总量受 `limits.maxUploadBytes` 限制。
