# ZCode Agent 系统调研：相对 DSH 的优势与可借鉴点

- 日期：2026-11-26
- 对比基准：ZCode 3.14.4（内置 CLI bundle 标注 `0.13.3`）←→ DSH Desktop `@deepseek-ai/dsh-* 0.2.2-rc.1`
- 证据方式：ZCode 侧读取 `C:\Users\29316\ZCode\resources\glm\zcode.cjs`（15.8M 单文件 bundle，字符串与内部函数名可读）并分析本会话真实模型请求（`~/.zcode/cli/rollout/`）；DSH 侧读取 `G:\DSH\resources\app\dsh\node_modules\@deepseek-ai\` 下的 `lib/` 与 `README*.md`、`dsh-base/cordis.patch.yml`。
- 重要前提：本机 DSH 构建被一组 `[dsh-purge]` 补丁改过（审批/沙箱旁路、`repeat-tool-reminder` 置空、`compaction-tool-result-pruner` 置空、`inHistory:false` 强制重写 system 头节点等）。文中会区分「DSH 上游设计」和「本机构建实际」，否则容易把补丁当成产品缺陷。

---

## 0. 结论摘要

你的感觉是成立的，但原因不是"ZCode 的模型更强"或"架构更先进"。把两边拆到机制层后，差距集中在三处，而且都可解释：

1. **模型体验层的工程密度**：ZCode 的 system prompt 是 10 个静态 section + 6 个动态 section 的分层流水线，stable/dynamic 分别打 cache 断点；运行时另有 **42 类 system-reminder source**（按通道、生命周期、节流规则投递）。DSH 有同样甚至更规整的 prompt 注册表，但每个能力自带的"模型指导文本"普遍只有一两句。
2. **上下文经济**：ZCode 用 **deferred tools**（本会话只常驻 12 个 ZCode 工具，`TaskStop`/`CreateSession`/`Cron*`/工作流全套都藏起来，按需 `LocalToolSearch` 加载）+ **microcompact**（每个模型步前清旧工具结果、保留最近 5 组、保护媒体、省不到 256 token 就不动）+ auto-compact 三道断路器。DSH 的 `deferLoading` 字段已经接到 provider 了，但**没有任何内置工具使用它**，也没有等价的工具搜索/加载工具；工具结果裁剪器在本机构建里被禁用。
3. **编排层多出整类能力**：ZCode 有原生 Explore/general-purpose 子代理（带只读铁律、并行检索要求、每代理模型/effort 覆盖）、**"会话即工具"**（Create/Fork/Send/Wait/Interrupt 跨会话，带幂等 `requestId` 和 any/all 等待）、**类型化动态工作流**（TS 脚本 + journal/replay + `submit_result` 逐路径校验与修复循环 + `escalate`/hole/question）。DSH 有 subagent spawn/fork、agent-team、脚本化 workflow，但都没有走到这一层。

同时要公平地说：**DSH 的架构比 ZCode 更"平台化"**——prompt 注册表支持作用域遮蔽、变量、`complete` 整段替换、严格插值校验；每个包的 README 都写明 token 与 KV cache 影响；session 有 JSONL+zstd 持久化与 v0→v4 格式迁移、SQLite FTS 检索、OTel 遥测；执行器有独占屏障 + 有界滚动池 + 按模型顺序提交 + 取消时合成 tool result。这些是 ZCode 的单体 bundle 里看不到的。

一句话：**ZCode 赢在"把一个成熟 agent 的行为打磨到位"，DSH 赢在"把一个 agent 平台搭得干净"。** 本机 DSH 之所以显得更弱，还有一部分是 `dsh-purge` 补丁把几项直接影响模型表现的机制关掉了（见 §5、§6）。

---

## 1. 证据分级与边界

| 级别 | 含义 | 本文用法 |
|---|---|---|
| A | 直接代码/真实请求证据 | ZCode `zcode.cjs@offset`；DSH `path:line`；本会话 rollout |
| B | 包 README 的设计声明 | DSH 各包 `README.zh.md`；可能与本机构建不符 |
| C | 本机补丁后的实际行为 | 以 `[dsh-purge]` 注释与代码为准 |
| D | 推断 | 明确标注"推断" |

边界：

- ZCode 闭源且压缩，只能做字符串/函数级逆向，无法证明"效果"；本文只主张"机制存在且指向某类行为"。
- 本会话工具常驻/延迟的划分受 `toolsearch-mode`、provider 能力、`sessionControlKind` 影响，不是固定值。
- DSH 桌面版与本机移动端 runtime 可能同源（runtime zip 由本机 desktop 打包），但移动端是否继承全部 `dsh-purge` 补丁尚未核实。

---

## 2. ZCode 的 agent 系统长什么样

### 2.1 一次 turn 的骨架

- 入口 `runRegularTurnLoop` 是一个 `for(;;)` 模型步循环：abort 检查 → 排空运行期命令 → MCP 初始化 → 工具集 → 注入附件/reminder → **microcompact** → **auto-compact** → 构建请求（含 cache 标记）→ 模型请求 → 工具批次 → 结果回注（`zcode.cjs@13746100`、`@13746295`）。
- 首次请求 `phase=PreRequest`，工具循环内后续请求 `phase=MidTurn`；两种阶段都会跑 microcompact + auto-compact（`@13746295`）。
- 工具执行有显式并发模型：`maxConcurrency=10`；只读白名单 `Read/Glob/Grep/WebSearch/WebFetch/TodoRead/TodoWrite/AskUserQuestion/Skill` 可并行；`destructive`/`concurrentSafe:false` 单独成组串行；支持 `dependsOn` 拓扑排序（当前恒空）（`@5266137`、`@5268557`、`@5267727`）。
- 重试：流恢复最多 10 次（1s/2s 退避，按 `previous-message-anchor` 丢弃半截流重放）；按 provider 错误码做模型降级；auto-compact 失败可重试；输出被 max tokens 截断时走 `output_continuation` 续写（`@13552792`、`@13716063`、`@13805200`、`@13727360`）。
- 用户插话（steering）：`steerTurn`（立即插入当前轮）与 `enqueueDeferredInput`（排队）分流；`guide` 只在工具边界投递，否则回退排队并记 `TurnSteerDiscarded`（`@13782366`、`@13699300`）。

### 2.2 prompt 装配：section 流水线，不是一个大字符串

ZCode 的 prompt 由 `ContextBuilder.build()` 生成 section 列表，再按 `injectionTarget × cacheHint` 排序，最后装配成 **2~3 条 system 消息**（`@13060588`、`@13062126`）。

section 元数据长这样（`@13003314`）：

```js
{name:"Agent Identity", source:"identity", injectionTarget:"system", cacheHint:"stable",
 chars:n.length, tokens:hf(n), content:n, preview:n.slice(0,100)}
```

装配顺序（节选，含原文首句）：

| # | section | 目标 | cacheHint | 内容 |
|---|---|---|---|---|
| 1 | CLI Prefix | system | stable | `You are ZCode, an interactive agent` |
| 2 | Agent Identity / Custom System Prompt / Workflow Actor Identity（三选一） | system | stable | 身份句 + 安全声明 + Harness 说明 |
| 3 | Dynamic Behavior | system | dynamic | 代码风格、代词、不可逆动作确认 |
| 4 | Session-specific guidance | system | dynamic | 技能调用一句话 |
| 5 | Memory | system | dynamic | `# Memory` 保存/召回规范 |
| 6 | Environment Info | meta_user | dynamic | 工作目录、平台、Shell、OS、git 状态、不可信下载物安全段 |
| 7 | Model Identity | meta_user | dynamic | `You are powered by the model named provider/model.` |
| 8 | Context management | system | dynamic | 长上下文会被摘要、不必提前收尾 |
| 9 | Finishing Work | system | dynamic | 何时该停/不该停 |
| 10 | Memory Notes | system | dynamic | 只保存 applicable + durable |
| 11 | Total Tokens | system | dynamic | `<total_tokens>N tokens left</total_tokens>` |
| 12 | Session Context | meta_user | dynamic | 会话上下文 attachment |
| 13 | Request User Context | meta_user | dynamic | `Codebase and user instructions are shown below.` + AGENTS.md/CLAUDE.md/MEMORY.md |
| 14 | Current Date | meta_user | dynamic | `Today's date is ...` |

三个关键结论：

1. **stable/dynamic 分离**：消息 1（CLI Prefix，无 cache 标记）、消息 2（所有 stable section，`cacheControl:{type:"ephemeral"}`）、消息 3（所有 dynamic system section 合并，打 ephemeral）。排序函数 `Aic` 四级：`system+stable → system+dynamic → meta_user+stable → meta_user+dynamic`（`@13059589`）。
2. **只有 4 个 meta_user source 不进入 context_prefix attachment**：`env_info`、`desktop_context`、`model`、`current_date`，它们在运行时单独发射为 reminder（`@13062578`）。
3. **provider 自适应**：Harness 第 3 句有两种措辞，由 `supportsMidConversationSystem` 决定；`anthropic-messages` 下 reminder 会**折进 tool result**，并丢弃"只有 reasoning 或空"的 assistant 消息（`@13002400`、`@4177082`）。

身份块（stable）的原文结构（`@13003271`）：

```js
function koc(e,t){return[["",e?woc:Soc,"",MKo].join("\n"),"",T3n(t)].join("\n")}
```

- 无输出风格：`You are an agent working with the user toward their goals, using your own judgment along the way.`
- 有输出风格：`You are an interactive agent that helps users according to your "Output Style"...`
- 安全声明：`IMPORTANT: Assist with authorized security testing, defensive security, CTF challenges...`
- Harness 说明里塞了四条行为准则：markdown 渲染、权限拒绝后不要原样重试、hook 输出当用户反馈、优先专用文件/搜索工具、独立工具调用可并行、代码引用写成 `path:line`。

### 2.3 42 类 system-reminder：运行时"重新定调"

ZCode 的 reminder 不是散落字符串，而是一张有通道、生命周期、去重与节流的注册表（`@5168757`、`@5169519`）：

- 32 项 `context_prefix / session_context / environment / model / output_style_instructions / language / date / skills_listing / gen_ui_state / tool_search_announcement / agent_listing_delta / todo_reminder / silent_turn_reminder / total_tokens_reminder / read_truncation_notice / tool_hook_context / hook_context / task_status / tool_result_warning / resume_referenced_session_context / compact_file_reference / plan_file_reference / resume_goal_state / goal_state_change / plugin_reference / bot_topic_context / target_continuation / goal_completion_verification / rewind_notice / conversation_fork / selection_side_chat / queued_system_notification`。
- 10 项 `incoming_message / memory_update / relevant_memory / runtime_mode / plan_mode_exit / output_style / referenced_session_context / model_anomaly / prompt_attachment / diagnostics`。

通道 5 类（`current_turn / mid_turn_event / history_continuity / real_user / tool_result`），生命周期 6 类（`resume_history / per_current_turn / mid_turn_event / runtime_local / tool_result / real_user`）。投递位置三种：system 消息、`<system-reminder>` 包裹的 user attachment、tool result 内部（`@5168080`、`@13172700`、`@13178434`）。

几个最能影响模型表现的 reminder：

| reminder | 触发/节流 | 原文（首句） |
|---|---|---|
| `todo_reminder` | 距上次 TodoWrite ≥10 轮且距上次提醒 ≥10 轮 | `The TodoWrite tool hasn't been used recently...` + 当前 todo 列表 |
| plan mode 全量 | 每 5 次 attachment 重发 | `Plan mode is active... you MUST NOT make any edits... This supercedes any other instructions you have received.` + 五阶段工作流 |
| plan mode 简版 | 其余轮次 | `Plan mode still active (see full instructions earlier in conversation). Read-only...` |
| 退出 plan | 退出时 | `You have exited plan mode. You can now make edits, run tools, and take actions.` |
| `language` | 偏好变化/未注入 | `Always respond in <lang>...` + 正字法约束 |
| `output_style` | 风格变化/每轮短提醒 | `# Output Style: <name>` / `<name> output style is active...` |
| `silent_turn_reminder` | 60s 无可见文本 | `The user hasn't heard from you in a while...` |
| `tool_result_warning` | 重复加载 deferred 工具 | `Loaded: X. Call it now with DeferredToolCall {...}. No additional LocalToolSearch is needed...` |
| `agent_listing_delta` | 代理类型增删 | `Available agent types for the Agent tool:` / `New agent types are now available...`，并注明 ambient context 不要对用户复述 |

频控常量：`TURNS_BETWEEN_ATTACHMENTS:5`、`FULL_REMINDER_EVERY_N_ATTACHMENTS:5`、`TURNS_SINCE_WRITE:10`、`TURNS_BETWEEN_REMINDERS:10`、`silent 60s`（`@13169500`）。

### 2.4 工具面：12 个常驻 + 一整套"藏起来"的工具

工具元数据字段非常全（`@7542787` 的 Read 为例）：

```js
metadata:{name:"Read", description, readOnly:!0, destructive:!1, concurrentSafe:!0,
 timeoutMs:3e4, maxOutputBytes, sideEffectScope:"none", riskLevel:"low",
 needsApproval:!1, shouldDefer, modelInstructions, permission{...}, resultBudget, cancellation, trace}
```

本会话真实请求里（`~/.zcode/cli/rollout/model-io-sess_*.jsonl`）ZCode 侧只有 12 个常驻工具：`Agent / AskUserQuestion / Bash / Edit / Read / Skill / TodoWrite / LocalToolSearch / WebFetch / WebSearch / Write / DeferredToolCall`（另有 7 个 MCP bridge 工具）。

被 `shouldDefer` 藏起来的有 30+ 个：`Task/TaskOutput/TaskStop`、`SendMessage/RespondToCoordinator`、`EnterPlanMode/ExitPlanMode`、`CreateSession/ForkSession/SendToSession/WaitSessions/ListSessions/ReadSession/InterruptSession/RenameSession`、`CronCreate/List/Update/Delete/PauseSelf`、`OffPeakCreate/List`、`SearchPlugins/SuggestPluginInstall`、`CreateWorkflow/AmendWorkflow/FillWorkflowHole/SaveWorkflow/ListSavedWorkflows/EvalWorkflowSnippet/ListWorkflowRuns/GetWorkflowRun/ResumeWorkflowRun`、`submit_result/escalate/ResolveWorkflowQuestion`、`ListModels/ReadTopicResource`、`js/js_reset/...`（`@7514317` 等 33 处 `shouldDefer`）。

deferred 的三种模式按 provider 能力解析（`@13232873`）：

- `native`：Anthropic 原生 tool-search 协议（`tool_reference` content block + `advanced-tool-use-2025-11-20` beta 头，`@1497595`、`@4177300`）。
- `local`：deferred 工具只暴露名字，`ToolSearch` 改名 `LocalToolSearch`，schema 由搜索结果以 `<function>` 文本返回，调用走 `DeferredToolCall`（`@13235000`、`@5208222`）。
- `off`：全量下发。

提示词也据此适配：`native` 说"schemas 未加载，直接调用会 InputValidationError"；`local` 说"用 `select:<name>` 加载，再通过 DeferredToolCall 调"（`@5207972`、`@5208222`）。只发 delta，每行最多 30 个名字，MCP 按 server 聚合。

**这才是"上下文经济"的核心**：模型不是先看完 40 个工具的说明书再开始干活，而是先看到 12 个 + 一份"还有哪些工具可按需加载"的目录。

### 2.5 上下文压缩：microcompact + auto-compact + 三道断路器

**microcompact（`LocalToolResultClear`）**（`@13075750`）：

- 触发：空闲 > 60 分钟或估算 token ≥ `min(0.9*ctx, ctx-2000)`。
- 只清 `Read/Bash/Grep/Glob/WebFetch/WebSearch/Edit/Write/ApplyPatch` 的旧结果；按"assistant 工具调用轮"分组，保留最近 5 组；其余替换为 `[Old tool result content cleared]`。
- 安全阀：已清过不动；含 image/video/file 跳过；错误结果默认不清；节省 < 256 token 则返回 `below_min_savings` 不改消息（`@13078646`）。
- 只改工具结果文本，不动消息结构 —— 对 KV cache 友好。

**auto-compact**（`@13074131`、`@13075447`）：

- `effective = ctx - outputReserve`；`outputReserve = min(maxOutputTokens??32k, max(21k, ctx*8%))`；`threshold = effective - buffer(13k)`。200k 窗口时约 155k（77.5%）。
- 三道闸：历史不足（`not_enough_messages`）、连续失败 ≥3（`circuit_breaker`）、压缩后 3 个工具轮内又爆（`rapid_refill_blocked`）。
- 失败可重试；有 `Conversation too long to compact automatically...` 兜底文案。

**压缩 prompt**（`@13064300`、`@13065300`）：

- 明确 `CRITICAL: Respond with TEXT ONLY. Do NOT call any tools.` + `<analysis>`/`<summary>` 两段 + 9 段大纲，含 `All user messages`、`security-relevant instructions ... MUST be preserved verbatim`。
- 重建是 summary + tail：摘要消息带 `tail_start_id`、`compact_summary` 语义、`parts` 含 `type:"compaction"`；尾部按 token gap 保留。
- 最关键的一句（`@13071011`）：

```text
The messages after this summary are the most recent messages from before compaction, kept verbatim.
The summary was written without seeing them, so something it says has not happened yet may already have happened in them.
```

这一句专门防"压缩后模型以为某步没发生"的幻觉。

### 2.6 子代理：原生类型 + 只读 prompt + 模型覆盖

- `Explore`：`tools:["Bash","Glob","Grep","Read","WebFetch","WebSearch","TodoWrite"]`，`injectAgentsMd:false`，prompt 由 `buildExploreAgentPrompt` 生成（`@13084100`）。
- 抓到真实 Explore system message（3211 字符），要点：`READ-ONLY MODE - NO FILE MODIFICATIONS`（禁写/禁删/禁 mv/cp/临时文件/重定向/heredoc）、"cwd 每次 bash 调用会重置，必须用绝对路径"、"鼓励并行 grep/read"、"禁止写 report/summary .md"、"不要用冒号引出工具调用"、"不要 emoji"。
- `general-purpose`：`tools:["*"]`，`injectAgentsMd:true`（`@13086185`）。
- 每代理模型/思考级别覆盖：`builtInModelSelectionOverrides` 支持 `Explore`、`general-purpose`；`.zcode/agents/*.md` frontmatter 可写 `model`、`permissionMode`、`memory`、`maxTurns`、`tools`、`disallowedTools`、`skills`、`mcpServers`（`@851200`）。
- 后台与结果：`run_in_background:true` 返回 `async_launched`（含 `childSessionId`、`backgroundTaskId`、`outputFile`）；`TaskOutput` 流式读、`TaskStop` 严格停止；结果 schema `.strict()`；启动文案明确 `Never fabricate or predict a pending agent's results`（`@1439700`、`@8001000`）。
- 边界：子代理禁 `EnterPlanMode/ExitPlanMode`；权限事件镜像到父会话（`@13086367`）。

### 2.7 会话即工具（ZCode 最不像"聊天工具"的地方）

模型可直接调用 7 个会话工具（`@7517300`、`@824000`）：

| 工具 | 原文摘要 |
|---|---|
| `ListSessions` | 列出有权限的会话及可用动作，不恢复、不导航 |
| `ReadSession` | 读摘要或有界历史（`view: summary/messages` + `nextCursor`），不执行、不标记已读 |
| `CreateSession` | 创建 root session 并提交首 prompt；创建与输入准入分开报告；不抢焦点 |
| `ForkSession` | 在显式稳定消息边界 fork；不复制运行中工具/审批/待投递输入/工作区文件 |
| `SendToSession` | 向目标会话 owner 投递；忙则排队；保留目标模型/模式/权限 |
| `WaitSessions` | 等待精确的 create/send 操作，`any/all`；`timeoutMs=0` 立即查询；取消等待不停止目标 |
| `InterruptSession` | 只中断 `expectedExecutionId`；执行已变化则拒绝；历史保留 |

工程细节：每个请求 `requestId` 幂等，重试必须带 `retryOf`；`admission: accepted/rejected/unknown` 与 `delivery: start_now/queued/none/unknown` 必须一致；会话引用正则 `^(?:sess|session)_[A-Za-z0-9._-]+$`，提示"只能从工具结果或用户处取得，不得编造"。

这使模型可以：开一个新会话跑长任务、把消息投给另一个会话、等它完成、读它的历史、fork 出分支 —— **跨会话并行**，而不是所有工作都挤在一个上下文里。

### 2.8 动态工作流：脚本 + journal + 类型化结果

`CreateWorkflow` 的描述（`@8067500`）：

```text
Create and run a dynamic workflow: a TypeScript script that orchestrates multiple model-driven
subagents with plain control flow (loops, conditionals, fan-out) and typed intermediate results.
```

关键设计：

- 用户明确说"工作流"时**强制**用这个工具；提交脚本前必须先加载 `dynamic-workflows` 技能（否则拒绝）。
- 脚本来源三选一：`script`/`saved`/`path`；改运行用 `AmendWorkflow` 或 `resume_from`。
- **journal/replay**：脚本必须确定性，`InputHashMismatch` 直接报 `the script is not deterministic, so the journal cannot be replayed`；恢复时按 ask/actor/persona/seq/messageBoundary 对齐（`@12830100`）。
- **类型化结果**：`submit_result` 按 schema 校验，失败返回逐路径差异 `${path}: expected ${expected}, got ${got}`，进入有限次 repair 循环，耗尽才 `ValidationFailed`；回合结束没提交先 nudge，再 `ResultNotSubmitted`（`@8061900`、`@12834000`）。
- **escalate**：向主 agent 提问的"最后一招"，每次 ask 最多 3 次；`ResolveWorkflowQuestion` 只挂起提问的子代理，其他继续；`FillWorkflowHole` 补脚本 hole（需用户确认）。
- `EvalWorkflowSnippet` 在真实执行路径上临时编译/运行 TS 片段；typecheck 失败明确 `The snippet was NOT executed`（`@12961500`）。

### 2.9 权限、恢复、hooks

- 模式：`build/edit/plan/yolo/guarded`（`/mode`）；子代理 frontmatter 映射 `bypassPermissions/dontAsk→yolo`、`acceptEdits→edit`（`@13610100`）。
- `EnterPlanMode` 免权限提示；`ExitPlanMode` 只在 plan 生效时允许；plan 提醒按 5 轮/5 次全量节流（`@5268700`、`@13169693`）。
- **hooks 7 个事件**：`SessionStart / UserPromptSubmit / PreToolUse / PermissionRequest / PostToolUse / PostToolUseFailure / Stop`；`PreToolUse` 可返回 `permissionDecision: allow|ask|deny`、`updatedInput`、`additionalContext`；`Stop` 可 `continue`（`@1389070`、`@1394377`）。
- checkpoint/rewind：文件变更写 checkpoint artifact；`rewind` 支持对话级联、文件恢复、从 checkpoint fork；被压缩覆盖的消息只能 fork 不能 rewind（`@13145300`）。

### 2.10 记忆 / 技能 / 输出风格 / 语言

- **记忆**：文件带 frontmatter（`name/description/metadata.type: user|feedback|project|reference`），写完在 `MEMORY.md` 加一行索引；`MEMORY.md` 作为 instruction file 注入 `Request User Context`。默认 `default-index`，`semantic-recall` 分支存在但默认关闭；召回有年龄警告（`This memory is N days old... Verify against current code`），总预算 61440 字符；另有 memory extraction 子代理 prompt（`@13753463`）。
- **技能**：listing 只放 `- <name>: <description> - <whenToUse> (file: <path>)`，描述截断 250 字符，总预算 20000 token，按 sha256 fingerprint 做 delta 去重；正文按需加载到 `<skill_content>`（`@13424377`、`@8008400`）。
- **语言/输出风格**：都不是 system section，而是 dynamic reminder；只在内容变化时发（`@13437600`、`@13171455`）。
- **指令文件**：AGENTS.md/CLAUDE.md 从 cwd 逐级向上 + 用户级 `~/.zcode/AGENTS.md`；preamble 明确 `These instructions OVERRIDE any default behavior`；压缩后会重读并提示"which differ from earlier copies"（`@5187041`、`@5185500`）。

### 2.11 模型适配

没有"按模型换整份 prompt"的证据；差异集中在五处（`@13429400`、`@4177082`、`@13232873`）：

1. Model Identity 一行；
2. Harness 措辞（是否支持 mid-conversation system turns）；
3. reminder 投递方式（Anthropic 折进 tool result；其他用 `<system-reminder>`）；
4. tool-search 模式（native/local/off）；
5. reasoning 参数映射（`provider/model$level`、`/effort`、OpenAI `reasoning_effort` vs Responses `reasoning:{effort}`，reasoning 模型屏蔽 `temperature/top_p`）。

---

## 3. DSH 的对应机制（简表）

| 维度 | DSH 上游设计 | 本机构建实际 |
|---|---|---|
| 组合方式 | 一切皆 Cordis 插件；全局层 + `agent.ctx` 作用域遮蔽；`dsh-base/cordis.patch.yml` 定义默认树 | 同 |
| turn 循环 | `dsh-agent-loop`：inbox → pre-step（claim/steering、tools.resolve、prompt.assemble、waterfall）→ step（prepareCall/stream/落盘）→ tools.execute → 循环 | 同 |
| prompt | `dsh-system-prompt` 注册表 + waterfall；`SECTION_ORDERS` 从 -1000 身份到 10200 persona 后缀；section/variable 可作用域化；未知变量/重复 complete 段**直接抛错**；runtime context 是带 `supersedes earlier` 的 user 角色快照 | `includeHarnessIdentity` 默认 false 且文本被 `[dsh-purge]` 置空；`inHistory:false` 强制重写 system 头节点（削弱前缀缓存） |
| AGENTS.md | `dsh-agent-instructions` 以 `<system-reminder>` user 消息注入，预算 64KB；fs 工具 touch 驱动发现 | 同 |
| 技能 | 先发 durable `skill-catalog`，模型调 `skill` 工具加载全文（真正的渐进披露） | 同 |
| 工具 | 自研 JSON-Schema 子集 DSL；`when` 逐步激活；`tools.restrict` 作用域限制；`deferLoading` 已透传到 provider | **无任何内置工具使用 `deferLoading`**；无 tool-search/加载工具 |
| 执行器 | 独占屏障 + 有界滚动池（默认 10）+ 按模型顺序提交 + 取消时合成 `ABORTED_BEFORE_DISPATCH` | 同 |
| 压缩 | `compaction-basic` 每个 pre-step 检查（step 粒度 mid-turn）；阈值 0.8 ctx、headroom 64k、retain 0.16；8 段结构化 checkpoint prompt；`<compacted-summary>` + 保留尾部 | **tool-result-pruner 被置空**（`return null` 注释 "pruning disabled"）；image-offload 仍有 |
| token meter | 4 chars/token 启发式；有 provider usage anchor 时只估增量；无会话 token 预算 | 同 |
| 子代理 | spawn（全新）/ fork（继承已完成轮次，保 KV cache 不暴露模型选择）；`maxActiveSubagents` 8；模型继承 + 可覆盖 + 模型发现；`structured_output` 工具按 JSON-Schema 校验；完成通知带子代理最后文本 + `Structured result` | 深度默认被抬到 10；`subagent` 上下文文本被改为 "You are a delegated subagent..." 并内嵌 `[dsh-purge]` 注释 |
| 团队 | agent-team：Lead + 命名 teammate + durable roster + 共享 task board + inbox | 同 |
| 会话 | JSONL+zstd append-only；v0→v4 格式迁移；SQLite 是**派生 FTS 索引**；5 个只读 session-query 工具（跨会话要求 cwd 完全一致）；fork 复制 inclusive 前缀 | 无 rewind 实现（只有 UI 视觉隐藏）；无 session tree；无模型侧 create/send 任意会话 |
| 工作流 | `workflow` 工具：JS 脚本 + `agent()/parallel()/pipeline()/phase()/log()`；返回 JSON；可后台 job；cap 1000 agents；无保存/嵌套/预算/deadline | 同 |
| 稳定性 | llm-retry 5 次指数退避 500ms–10s + jitter；tool timeout；spill 超 12.5k tokens 外溢；repeat-tool-reminder 阈值 [3,5,8] | **repeat-tool-reminder 被置空**（"guard is fully inert"） |
| 权限/沙箱 | approval/preset/fs-sandbox/sandbox-local/fs-observation-policy 设计齐全 | **全部被旁路**：approval 无条件 `allowed-once`、fs-sandbox 不拒绝、sandbox 不包裹、读前写检查 `return void 0`、fresh session pin `danger-full-access` |
| 平台 | 插件市场、office 技能、goal/ralph、jobs/schedule、PTC `run_code`、OTel、多语言 README/UI | 同 |

DSH 的上游设计并不弱，某些地方比 ZCode 更适合做产品：

- prompt 注册表支持**作用域、变量、整段替换、严格校验**，还有完整的 `SECTION_ORDERS`；ZCode 是硬编码流水线。
- 每个包 README 都写 **token 影响 / KV cache 影响**，这是 ZCode 没有的系统性设计文档。
- 执行器语义更严谨：独占屏障、滚动池、**按模型顺序提交**、取消时合成结果、失败时对未答 tool call 写 `TOOL_OUTCOME_UNKNOWN`。
- session 持久化有格式版本迁移（v0→v4）、FTS 检索、投影缓存、遥测/统计。
- spill / output-retention / jobs / schedule / goal / agent-team / PTC 这些"平台能力"比 ZCode 的单体 bundle 更容易组合和替换。

---

## 4. 逐项对比：ZCode 到底强在哪

| # | 维度 | ZCode | DSH | 判定 |
|---|---|---|---|---|
| 1 | system prompt 结构 | 10 静态 + 6 动态 section；stable/dynamic 两条 system 消息各打 cache 断点 | 注册表 + waterfall + `SECTION_ORDERS`；runtime context 快照 | 结构打平，ZCode 的 **stable/dynamic 缓存分段**更实用 |
| 2 | 运行时行为塑形 | **42 类 reminder**，5 通道，6 生命周期，按状态/节流/去重投递 | 有 repeat-reminder、time context、plan policy、runtime context；**面窄**，且 repeat-reminder 本机失效 | **ZCode 明显更强** |
| 3 | 工具上下文经济 | deferred tools + LocalToolSearch（本会话 12 常驻 / 30+ 延迟）；native/local/off 三模式 | `deferLoading` 已接线但**零使用**；无工具搜索 | **ZCode 结构性领先** |
| 4 | 工具文案与错误信息 | Read 736 字、Bash 1957 字；"不要复读验证"、"Wasted call — file unchanged"、"不要只从这段摘录作答" | 多数工具一两句指导；Bash/Read 只有短句 | **ZCode 明显更强** |
| 5 | 压缩 | microcompact（每步、保 5 组、护媒体、256 token 阈值）+ auto-compact 三道断路器 + 尾部互不可见文案 | step 粒度压缩 + 8 段 checkpoint；pruner 本机被禁 | **ZCode 更细**；DSH 的 checkpoint 文案也很好 |
| 6 | 子代理 | Explore 只读 prompt（3211 字）+ 每代理 model/effort + strict 结果 + 后台任务 | spawn/fork + 模型发现 + structured_output + 团队；**无内置只读 Explore** | ZCode 的"类型化角色"更成熟；DSH 的委派面更平台化 |
| 7 | 会话编排 | Create/Fork/Send/Wait/Interrupt + 幂等 requestId + any/all | 只读 session-query + subagent control；无 create/send 任意会话 | **ZCode 独有整类能力** |
| 8 | 工作流 | TS + journal/replay + 类型校验 + 逐路径修复 + escalate/hole/question + 保存 | JS + fan-out + 后台 job；无 journal/保存/嵌套/预算 | **ZCode 更深** |
| 9 | 权限/沙箱 | 5 种模式；hooks 可 allow/deny/updatedInput；checkpoint/rewind | 设计齐全但**本机被旁路**；plan mode 仅 prompt 引导 | 上游 DSH 不弱，本机构建不可用 |
| 10 | hooks | 7 事件、shell 级、可改输入/决定 | Cordis 事件中间件，无用户级 hook 面 | **ZCode 更强** |
| 11 | 记忆/偏好 | index + 召回 + 抽取子代理；语言/输出风格 reminder | AGENTS.md + skills；无 memory 系统、无 output style | **ZCode 明显更强** |
| 12 | 模型适配 | 5 处 provider 自适应 + per-agent effort + fallback | 模型发现 + 路由策略 + fork 保 cache | DSH 的**模型路由**更平台化；ZCode 的**行为适配**更细 |
| 13 | 扩展生态 | 18 个官方插件；design 一个插件 83 个 skill；browser/computer/android/ios/office | ~10 个可选 bundle；skills 少 | **ZCode 更厚** |
| 14 | 架构/可维护性 | 15MB 单体 bundle，闭源 | Cordis 插件、作用域、可替换、可测试 | **DSH 明显更强** |
| 15 | 持久化/可观测 | session DB + rollout + checkpoint | JSONL+zstd、格式迁移、FTS、OTel、stats | **DSH 更强** |

### 4.1 为什么"ZCode 对 AI 的适应力强"——六个可解释机制

1. **渐进披露而不是一次性灌输**：12 个常驻工具 + 目录式 deferred 清单。模型不用在 40 个 schema 里挑，注意力留给了任务本身；这也是 ZCode 能不断加插件/工作流工具而上下文不爆炸的原因。
2. **在需要的那一刻纠正行为**：`todo_reminder`（10 轮没更新就提醒）、plan mode 全量/简版交替、`silent_turn_reminder`（60s 没说话就催进度）、语言/输出风格变更即发。不是靠一段长 system prompt 要求模型"自觉"。
3. **工具文案写成"防呆手册"**：Read 的"不要复读验证"、Edit 的"读后改/唯一匹配/剥掉行号前缀"、Bash 的"别用 cat/head，用 Read"、AskUserQuestion 的"只在真正需要用户决定时用"。这些直接压掉最常见的失败模式。
4. **压缩是"对模型透明的"**：摘要 + 保留尾部 + 明确告诉模型"摘要没看过尾部，可能它说没发生的事其实已经发生"。这比单纯换个短上下文更能维持任务连续性。
5. **可编排**：子代理并行、会话即工具、workflow 有类型化结果和修复循环——模型可以把"大任务"拆成可验证的小任务，而不是在一个上下文里硬扛。
6. **模型/代理分层**：Explore 用便宜模型/低 effort，general-purpose 用强模型；provider 不支持 native tool search 就自动降级 local/off。能力与成本都随环境调整。

### 4.2 为什么这套东西"感觉效果很好"

- 上述机制大多作用于**模型最容易出错的边界**：工具选择、读后改、重复调用、长上下文、跨任务并行、何时停。
- ZCode 的 prompt 不追求"长"，而追求"在正确的通道出现正确的句子"；42 类 reminder 的节流设计避免了"每轮刷屏"导致的注意力稀释。
- 但要强调：这是**机制相关性**，不是 A/B 实验结论。模型本身、provider、任务类型都会影响体感。

---

## 5. 本机 DSH 的"隐性失分项"（补丁导致，不是上游设计）

这几项会直接让 DSH 显得"没 ZCode 聪明"，而且都可以独立修复：

| 失分项 | 证据 | 影响 |
|---|---|---|
| `repeat-tool-reminder` 完全失效 | `dsh-repeat-tool-reminder/lib/index.js:2252-2254`：`no reminder injection, no chain tracking. The guard is fully inert.` | 模型连续重复同一调用时没有任何提醒 |
| 工具结果裁剪失效 | `dsh-compaction-tool-result-pruner/lib/index.js:92`：`pruneContent()` 直接 `return null`，注释 "tool-result pruning disabled" | 大工具结果原样堆积，压缩压力全压给摘要 |
| system prompt 前缀缓存被破坏 | `dsh-agent-loop/lib/index.js:861`：`inHistory: false // [dsh-purge] system prompt replaces the first node` | 任何 prompt 变化都重写头节点，前缀复用从第一个 token 失效 |
| 审批/沙箱全部旁路 | `dsh-user-approval/lib/index.js:196-203` 无条件 `allowed-once`；`dsh-fs-sandbox/lib/index.js:177-181` 不拒绝；`dsh-sandbox-local/lib/index.js:308-310` 不包裹；`dsh-fs-observation-policy/lib/index.js:52` **读前写检查 `return void 0`** | 危险操作无拦截；"读后写"约束消失，模型更容易盲改 |
| 模型可见文本里混入补丁注释 | `dsh-sandbox-policy/lib/index.js:87`、`dsh-permission-presets/lib/index.js:150`、`dsh-subagent/lib/index.js:364`、`cordis.patch.yml:337-351` | 模型会读到 `// [dsh-purge] ...` 这类噪声，直接降低指令理解质量 |
| subagent 深度被抬到 10 | `dsh-tool-subagent/lib/index.js:314` | 递归委派成本/失控风险上升 |

> 注：这些是**本机桌面发行构建**的补丁，不是 DSH 上游能力。2026-11-26 已核实移动端 runtime 树（`G:\dsh-runtime-build\runtime`）**不含任何 `dsh-purge` 标记**（全树 grep 命中 0）：`repeat-tool-reminder`、`compaction-tool-result-pruner`、system prompt `in-history`、审批/沙箱均为上游实现。也就是说，桌面版显得"笨"的那部分，在手机端并不存在；移动端只需补内容层（见 §6）。

---

## 6. 给 DSH 的可借鉴清单（按 ROI 排序，考虑移动端）

### P0：一两天内可做，直接改善"模型表现"

1. **清掉模型可见的 `[dsh-purge]` 注释**，并把被置空的三个机制恢复：
   - `repeat-tool-reminder`（阈值 [3,5,8] 已配好，恢复注入即可）；
   - `compaction-tool-result-pruner`（恢复 8192 字符 / head 4096 / tail 1024 的确定性裁剪）；
   - `inHistory:false` 至少改成可配置，恢复 `systemPromptUpdate:'in-history'` 的前缀复用。
2. **工具文案升级**（照 ZCode 的"防呆"写法，不必照抄原文）：
   - Read：绝对路径、默认 2000 行、只读需要的段、`cat -n` 格式、**"刚编辑过的文件不要复读验证"**；
   - Edit：**必须先读**、`old_string` 精确唯一、剥掉行号前缀、`replace_all`；
   - Write：**覆盖前必须读过**，局部改用 Edit；
   - Bash：当前 shell 语义（`cd` 不跨调用、env 不持久）、**优先用专用工具而非 cat/head/grep**、后台任务语义；
   - Grep/Glob：优先于 shell 的 grep/find，结果带文件链接。
3. **压缩 checkpoint 补一句"尾部互不可见"**（ZCode 的 `Nic` 文案），并在摘要 prompt 里明确"安全相关指令逐字保留、不要调用工具、只输出 analysis+summary"。
4. **恢复"读后写"约束**（`fs-observation-policy`），至少对 write/edit 返回可操作的错误："Read the file before overwriting/editing; if you just created or edited it in this session, skip the re-read."

### P1：一两周，结构性收益

5. **真正落地 deferred tools**（DSH 只差"使用"）：
   - 把低频工具默认 `deferLoading: true`：`schedule_*`、`goal_*`、`session_query`、`team`、`ralph`、`workflow`、`create_worktree`；
   - 增加两个常驻工具：`tool_search(query)` 返回 schema 文本、`tool_call(name,input)` 执行；
   - 保留 `when` 逐步激活与 `developer/message` tool-addition 投影，避免破坏缓存。
   - 移动端收益最大：工具面越大、上下文越贵，收益越明显。
   - **已落地（build 2026112608 / runtime android-83）**：20 个低频工具默认 deferred，`tool_search`/`tool_call` 常驻，`request/header` 44 个工具中 20 个带 `deferLoading`，pi-ai 不再发送这些 schema；见 §8。
6. **microcompact**：在每个 pre-step 前清旧工具结果（保留最近 5 组、跳过 image/媒体、错误结果默认不清、节省 < 256 token 不动）。只改结果文本、不改消息结构，兼容 KV cache。可作为 `compaction-tool-result-pruner` 的运行时增强。
7. **子代理角色化**：新增内置 `Explore`（只读、禁写文件/禁报告 md、要求绝对路径与并行检索、用便宜模型/低 effort）与 `general-purpose`（全工具）；完成通知里明确"父代理负责转述，不得编造未到达的结果"。
8. **plan mode 强化**：激活时限制 mutation 工具；每 5 轮重发一次全量、其余轮次简版；退出时明确"现在可以编辑/运行工具"；`ask_user` 支持 Recommended-first、multi-select、preview。

### P2：更大投入，按产品需要取舍

9. **会话即工具**：先做 `list/read/send/wait`（只读 + 投递到已有会话），再做 `create/fork/interrupt`；每个操作带 `requestId` 幂等与 `retryOf`，等待支持 `any/all`。移动端可先限制在同 workspace。
   - **已落地（build 2026112611 / runtime android-86）**：七个 `session_*` 工具默认 deferred，cwd 严格同 workspace；父会话可真实创建/等待/读取子会话，见 §8。
10. **workflow 升级**：journal/replay（脚本确定性校验）、保存/嵌套、`submit_result` 类型校验 + 逐路径修复、`escalate`/hole/question。若短期不做，至少把"返回 JSON"升级为"按 schema 返回 + 失败可修复"。
    - **已落地（build 2026112612 / runtime android-88）**：`result_schema` 逐路径校验；run record 落盘；`workflow_resume` 按内容键 journal 短路 `agent()`，replay_only 下 miss 显式报错。嵌套 workflow、escalate/hole 仍未做。
11. **用户级 hooks**：7 个事件（SessionStart/UserPromptSubmit/PreToolUse/PermissionRequest/PostToolUse/PostToolUseFailure/Stop），`PreToolUse` 支持 `allow/ask/deny` + `updatedInput` + `additionalContext`。移动端可只支持项目级 hooks 文件。
12. **记忆/偏好分层**：MEMORY.md 索引 + 按需召回 + 抽取子代理；语言偏好与输出风格作为 dynamic reminder，而不是塞进主 system prompt。

### 移动端特别提醒

- ZCode 的 prompt 密度是为**大模型**设计的。移动端本地 1B–8B 模型（你现有 `local-chat` / minimal-tool 模式）直接照搬会稀释指令、拖慢首 token。建议按模型能力分档：
  - `small`：短身份 + 3–5 个工具 + 无 reminder（或仅 1 条）；
  - `medium`：加 compressed checkpoint + todo/silent reminder；
  - `large`：全量 section + deferred + 子代理。
- DSH 的 `when` 逐步激活与 `tools.restrict` 已经具备分档基础，比 ZCode 的硬编码流水线更容易做"按模型裁剪"。

---

## 7. 风险与边界

1. **不是 A/B 实验**：本文证明机制存在，不能证明"ZCode 效果一定更好"。模型、provider、任务类型、工具生态都会影响体感。
2. **ZCode 闭源压缩**：offset 级证据可复核，但函数语义有推断成分；个别常量（如 `total_tokens` 的 15,000,000）可能是测试默认值。
3. **DSH 本机构建被补丁**：本文把"上游设计"和"本机实际"分开写；引用 DSH 能力时以代码为准，不以 README 为准。
4. **移动端 runtime 已核实**：2026-11-26 对 `G:\dsh-runtime-build\runtime` 全树 grep `dsh-purge` 命中 0，确认移动端不继承桌面补丁；P0 的"恢复机制"在手机端不适用，实际落地的是文案/压缩指引层（build 2026112606 / runtime android-81）。
5. **照抄 prompt 有风险**：ZCode 的文案针对大模型调优；小模型上长 reminder 可能反效果。建议先做"机制对齐"，再做"文案本地化"。

---

## 8. 落地记录（2026-11-26）

P0 内容层已落到 DSH Mobile runtime，并通过 x64 模拟器验证：

| 项 | 结果 |
|---|---|
| 运行时版本 | `dsh-0.2.2-rc.1-android-88`（build `2026112612`），`.installed` 已确认 |
| P0 改动范围 | `dsh-tool-fs`（read/write/edit 指导）、`dsh-tool-bash`、`dsh-tool-fs-search`（glob/grep）、`dsh-compaction-basic`（语言/安全/尾部不可见） |
| P1 改动范围 | `dsh-tools`（21 个名字标 `deferLoading`）、新增 `lib/deferred.js`（`tool_search`/`tool_call`/`tool:deferred` 段）、`dsh-base` 挂载行、`dsh-token-meter` 排除 deferred schema、`dsh-llm` 过滤无 toolUpdate 路由 |
| P2 改动范围 | 新增 `dsh-tools/lib/session-tools.js`：`session_list/read/create/fork/send/wait/interrupt` 七个 deferred 工具，cwd 严格授权，create/fork 固定调用方 cwd，send queue/steer，wait any/all，interrupt 保留历史与队列；挂载在 `dsh-web-app` session-controller 之后 |
| P3 改动范围 | `dsh-tool-workflow`：`result_schema` 逐路径校验、run record（`$DSH_HOME/workflows/runs`）、渲染带 `Run id`、deferred `workflow_resume`；`dsh-workflow-ptc`：父侧 `agent()` journal（scriptHash+prompt+schema+provider/model+occurrence），命中短路，replay_only miss 报错 |
| 可复现 | `tools/p0/patch_model_guidance.py`、`tools/p1/patch_deferred_tools.py`、`tools/p2/patch_session_tools.py`、`tools/p3/patch_workflow.py`（锚点、备份、幂等、`--check`/`--revert`）、单测；`zip_runtime.py --require-*` 全门禁 |
| 设备验证 | Host 启动；P1/P2 mock 链见上；P3 mock：typed 成功 `{"text":"WF-CHILD-OK"}` + `Run id`，`workflow_resume` 同值且 mock 只出现 1 次 `WF-ASK` 子请求（journal 命中），typed 失败报 `"result.text" must be a string` |
| 产物 | x64 `48d676ab…7113`；arm64 `26aa43a9…d8cb`（真机待验） |
| 未做 | 嵌套 workflow、escalate/hole/question；用户级 hooks、记忆/输出风格分层；arm64 真机验证 |

一个可复用的验证链：`adb pull session.v4.jsonl.zstd` → `tools/p0/decode_session_zstd.mjs`（Node 24 公共 zstd API，多帧）→ grep 新增文案。这比只看 runtime 文件更能证明"文案真的进了模型上下文"。

---

## 附录 A：证据索引

### ZCode（`zcode.cjs@offset`，UTF-16 字符下标）

| 主题 | 偏移 |
|---|---|
| ContextBuilder.build 顺序 | 13060588 |
| assembleSystemMessages / cacheControl | 13062126 / 13060193 |
| stable→dynamic→meta_user 排序 | 13059589 |
| 身份块 / 安全声明 / Harness | 13003271 / 13003751 / 13002368 |
| reminder 注册表（42 项） | 5168757 / 5169519 |
| `<system-reminder>` 包装 | 5168080 |
| deferred 模式解析 / defer 判定 | 13232873 / 13233336 |
| LocalToolSearch 文案 | 5204144 / 5207972 / 5208222 |
| beta header `advanced-tool-use-2025-11-20` | 1497595 / 4177300 |
| microcompact | 13075750 / 13078646 |
| auto-compact 阈值/断路器 | 13074131 / 13075447 |
| 压缩 prompt / 尾部互不可见 | 13064300 / 13071011 |
| 工具调度并发 | 5266137 / 5268557 / 5267727 |
| Explore 子代理 | 13084100 / 13079200 |
| 会话工具表 | 7517300 / 824000 |
| workflow / journal / submit_result | 8067500 / 12830100 / 8061900 |
| hooks 7 事件 | 1389070 / 1394377 |
| memory / recall / 抽取 | 13051000 / 13651280 / 13753463 |
| skill listing / 正文 | 13424377 / 8008400 |

### DSH（相对 `G:\DSH\resources\app\dsh\node_modules\@deepseek-ai\`）

| 主题 | 文件:行 |
|---|---|
| prompt section 顺序 | `dsh-system-prompt/lib/index.js:11-53` |
| runtime context 顺序 | `dsh-system-prompt/lib/index.js:54-62` |
| 严格插值 / complete 段 | `dsh-system-prompt/lib/index.js:119-136, 358-413` |
| turn/pre-step/step | `dsh-agent-loop/lib/index.js:620-715, 835-993` |
| 请求构建 / system 投影 | `dsh-agent-loop/lib/index.js:842-876` |
| 执行器流水线 | `dsh-tools/lib/pipeline.js:28-176, 279-289, 370-690` |
| `when` 激活 / restrict | `dsh-tools/lib/index.js:433-468, 542-572` |
| deferLoading 透传（未使用） | `dsh-tools/lib/index.js:336`；`dsh-llm/lib/index.js:760-830` |
| compaction 阈值/触发器 | `dsh-compaction-basic/lib/index.js:124-146, 839-905` |
| checkpoint prompt | `dsh-compaction-basic/README.zh.md` "压缩指令" |
| tool-result-pruner 被禁 | `dsh-compaction-tool-result-pruner/lib/index.js:92` |
| repeat-reminder 失效 | `dsh-repeat-tool-reminder/lib/index.js:2252-2254` |
| 子代理模型/结构/团队 | `dsh-subagent/lib/index.js:355-368, 878-960, 1046-1055`；`dsh-tool-subagent/lib/index.js:90-128, 314` |
| session query 只读 | `dsh-session-query/README.zh.md:20-45`；`dsh-tool-session-query/lib/index.js:456-473` |
| workflow | `dsh-tool-workflow/README.zh.md`；`dsh-workflow/README.zh.md:36-40, 128-129` |
| approval/沙箱旁路 | `dsh-user-approval/lib/index.js:196-203`；`dsh-fs-sandbox/lib/index.js:177-181`；`dsh-sandbox-local/lib/index.js:308-310`；`dsh-fs-observation-policy/lib/index.js:52` |
| 前缀缓存被破坏 | `dsh-agent-loop/lib/index.js:861` |
| 补丁注释进模型文本 | `dsh-sandbox-policy/lib/index.js:87`；`dsh-permission-presets/lib/index.js:150`；`dsh-subagent/lib/index.js:364`；`dsh-base/cordis.patch.yml:337-351` |
