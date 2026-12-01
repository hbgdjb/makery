# DSH 移动端 Agent 架构审计

**审计对象：** DSH Mobile standard build `2026112908`（app 1.7.0；runtime `dsh-0.2.2-rc.1-android-89`；gateway 0.1.49）  
**审计日期：** 2026-11-30  
**方式：** 只读源码/配置审计；未修改代码、未执行攻击、未操作真机  
**结论级别：** 在声明范围内完成静态审计；不是生产就绪证明，也不是安全渗透测试

---

## 0. 给负责人的一页结论

- **最根本的问题不是模型或提示词，而是“移动端信任边界塌缩”：** Android 上非完全访问模式并没有为 `bash` 提供文件系统隔离；同时 `read` 在所有模式下都可读任意路径，而 App 的模型 API Key 就放在同一个 App UID 的 SharedPreferences 里。
- **直接后果：** 用户在「只读 / 变更前确认」下仍可能被 Agent 写入工作区外或 App 私有目录；Prompt Injection 或模型误行为可以把模型 Key 读出并经无需审批的 `web_fetch` 发往外部 URL。两条路径都已在源码中确认可达，但**未在本审计中实际执行**。
- **第二个结构性问题：** Agent loop 没有运行期强制的步数/时间/Token/工具调用总预算；`session_create`/fork 创建的子会话不继承父会话的权限模式；Host 仍是 App 进程的 Node 子进程，冻结/重启时中断的 turn 只会被安全地标记为 interrupted，不会继续执行。
- **优先动作：** 在继续发布前，对 Android 的 `read-only`/`workspace-write` 采用 fail-closed 或真正隔离；把模型 Key 移出 Agent 可读路径；再把「变更前确认」的文案与真实审批语义对齐。随后补预算、子会话权限继承、独立 runtime 进程与 turn 续跑。
- **已验证的强项：** model 请求与顶层 tool call 在派发前有 durable checkpoint；Host 重启会用 synthetic closers 关闭中断 turn，并把 tool 结果标为 `TOOL_OUTCOME_UNKNOWN` / `TOOL_NOT_STARTED`，没有发现“崩溃后盲目重放写操作”的路径。

---

## 1. 范围与依据

### 1.1 审计边界

| 项目 | 内容 |
|---|---|
| 代码 | `G:\dsh-harness-mobile-work`（Flutter App、Android runtime、gateway） |
| Runtime | `G:\dsh-runtime-build\runtime`（android-89 实际打包树；`dsh/node_modules/@deepseek-ai`） |
| 审计的构建 | 2026112908（含 KaTeX 2802、exit-75 2803、reconnect 2906、attempt cache 2908） |
| 不在范围 | 模型回答质量、provider 侧行为、插件市场供应链、真实 vivo 冻结/RTO 测量、真实漏洞利用 |
| 证据状态 | 源码/配置为“静态确认”；用户报告为“用户观察”；未执行项明确标为“未验证” |

### 1.2 需求来源（审计判断标准）

项目没有一份正式的安全/预算需求文档；以下标准来自项目文档与 App 自身对用户的承诺：

| ID | 要求 | 来源 | 状态 |
|---|---|---|---|
| R1 | 在 Android 本机运行完整 DSH Agent（文件、命令、会话、插件） | `PROJECT-STATE.md`、项目 README、本会话上下文 | 用户要求 |
| R2 | 用户可选「只读 / 变更前确认 / 自主 / 完全访问」，承诺与实际行为一致 | App 权限面板代码 `chat_page.dart:5046-5065`，映射 `:4967-4990` | 产品承诺（源码确认文案） |
| R3 | 默认只监听本机，远程连接可关闭 | profile patch、gateway 配置 | 项目约束 |
| R4 | 长时间/后台任务在手机生命周期内可恢复或至少安全收尾 | 用户实际使用与反复报告的冻结/重启问题 | 用户要求（行为层面） |
| R5 | 插件生态可用 | profile bundles | 项目要求 |
| R6 | 移动端成本、发热与运行时长可控 | 移动端使用常识；项目无明确数值 | 推断/待产品确认 |

**审计判断的重点：** R2 是产品对用户的明确承诺；R6 没有正式数值，因此预算缺失列为 Important 而不是 Critical。

---

## 2. 实际架构（源码重建）

### 2.1 组件与进程边界

![实际架构与信任边界](diagram_actual.png)

- Flutter UI 通过 WSS 连到本机 gateway（9450）；gateway 在同一个 Node Host 进程内加载 DSH kernel、插件和工具。
- Host 是 Android App 通过 `ProcessBuilder` 启动的 Node 子进程（`setsid`，但仍是同一 App UID/数据目录）。`DshRuntimeService` 没有独立 `android:process`，只是同进程的前台服务。
- Agent loop 负责 system prompt 组装、provider 请求、tool 解析/派发、session 事件写入；`dsh-session-checkpoint-policy` 在 LLM 请求和顶层工具派发前 flush 日志。
- 文件工具走 `dsh-fs-sandbox`：对五种 mutation（write/edit 等）做路径 containment；**读操作不设围栏**。
- `bash` 走 `dsh-bash-sandbox` → `dsh-sandbox-local`；Android 平台对应的 runner 只有 `android-fs`。
- 模型 API Key 存在 App 的 `dsh_runtime` SharedPreferences（`model_key_<slot>`），由 Native 写入 Host 的 `DSH_MODEL_API_KEY` 环境变量；subprocess 层会 scrub `DSH_*`，但 **read 工具没有 path 策略**。

### 2.2 已确认有效的控制

| 控制 | 证据 | 评价 |
|---|---|---|
| 模型请求前 checkpoint | `dsh-session-checkpoint-policy/lib/index.js:26-31` | 请求前缀 durable 后才 dispatch，fail-closed |
| 顶层 tool call 前 checkpoint | 同文件 `:66-75` | 工具调用事件 durable 后才执行 |
| 中断 turn 修复 | `dsh-agent-loop/lib/index.js:1978-1985`；`dsh-session/lib/types/repair.js:187` | 重启后追加 `interrupted` closers，不盲目重放 |
| tool outcome 分类 | `dsh-session/lib/types/repair.js` | `TOOL_OUTCOME_UNKNOWN` / `TOOL_NOT_STARTED` 可区分 |
| 权限面板映射 | `chat_page.dart:4967-4990` | preset 明确，可在 App 中查看 |
| 本机 gateway 认证 | gateway `sys.resume` / device token | 不是本审计的主要问题 |

---

<div class="page-break"></div>

## 3. 发现

> 排序按影响。所有“Critical”均为**静态可达路径**；本审计没有执行写操作或凭据读取攻击。实际动态验证需要一台隔离测试设备/模拟器与 canary 数据。

![权限边界的实际失效路径](diagram_failure.png)

<div class="page-break"></div>

### C-1（Critical）Android 非完全访问模式不约束 bash，工作区/只读写边界不成立

**观察**

- `dsh-sandbox-local` 的平台链：`android: ["android-fs"]`（`dsh-sandbox-local/lib/index.js:175-179`），其静态 enforcement 为 `partial`（`:190-195`）。
- 选择 `android-fs` 时，`confine()` 直接返回**原始 argv**，只报告 `enforcement: "partial"`：
  `dsh-sandbox-local/lib/index.js:327-335`：
  ```js
  // Android has no bwrap/Landlock/Seatbelt backend. The app sandbox is the
  // outer boundary; run the command unchanged and report partial enforcement.
  if (selected.runner === "android-fs") return Promise.resolve({
    argv,
    enforcement: "partial",
    ...
  });
  ```
- `dsh-bash-sandbox` 只把 command 交给 `ctx.sandbox.confine()`；没有额外的 Android 命令/路径限制（`dsh-bash-sandbox/lib/index.js`）。
- `dsh-fs-sandbox` 只 fence **写**；读“pass through untouched: every mode permits reading”（`dsh-fs-sandbox/lib/index.js:70-91`）。
- Android App 声明 `MANAGE_EXTERNAL_STORAGE`（`AndroidManifest.xml:9-10`）。

**条件**

用户选择「只读」或「变更前确认」（preset `read-only` / `workspace-write`）；模型调用 `bash`。在 Android 上，`android-fs` 不产生 kernel 限制；命令以 App UID 运行。

**后果**

- `read-only` 下 `bash -c 'touch/rm ...'` 可以修改文件；`workspace-write` 下可以修改工作区之外的 App 私有目录和外部存储。
- 与 App 文案不符：`chat_page.dart:5046-5065` 明确承诺「只读：只查看，不修改文件」「变更前确认：改文件前先问我」。实际路径没有这个保证。
- App 私有数据（session 日志、配置文件）与外部存储都可达；模型可以在无审批的情况下产生破坏性副作用。

**机制**

Android 没有 bwrap/Landlock/Seatbelt 后端，`android-fs` 被实现成 no-op；`dsh-fs-sandbox` 的 write fence 只覆盖 `write/edit` 等工具，不覆盖 shell；`bash` 不需要为 `workspace-write`/`read-only` 申请“升级”，因此 `tool-bash` 的 approval 逻辑（只处理 `sandbox_permissions` 升级，`dsh-tool-bash/lib/index.js:350-375`）不会触发。App 也没有显示 `enforcement=partial`。

**最小修正**

1. 在 Android 上对 `read-only` / `workspace-write` 的 `bash` **fail-closed**（拒绝执行并告知用户当前平台无 sandbox runner），直到有真正的隔离后端；或
2. 真正实现命令/路径 mediation（不能只在 shell 命令文本上检查；要覆盖脚本、子进程、background job、PTC/run_code），或把 Host/tools 放到独立受限进程/UID 并只暴露工作区；或
3. 若产品接受“App UID 就是边界”，则把 Android 上的非完全模式从 UI 中移除/明确标注为“无隔离”，并把默认改为完全访问——这必须是一次显式的产品决策，不能继续用「只读」文案。

**关闭验证**

- `read-only` 会话执行 `bash -c 'touch /storage/emulated/0/dsh-audit-canary'` → 在执行前被拒绝，canary 不存在。
- `workspace-write` 会话：工作区内写允许；工作区外写拒绝。
- `danger-full-access`：允许（负向对照）。
- 同一测试覆盖 background job、`PTC`/`run_code` 和 subagent；不是只测一条命令。

**置信度：** 静态路径已确认（`android-fs` no-op、bash 调用链、manifest 权限）。未在设备上执行破坏性命令。**不能**因为缺少动态执行而降低到“未知”；这是可达的权限边界缺陷。

---

### C-2（Critical）模型 API Key 位于 Agent 可读路径，且可经无审批 web_fetch 外发

**观察**

- 模型 Key 存在 App 明文 SharedPreferences：`RuntimeChannel.kt:39`（`model_key_<slot>`），写入 `:700-735`；`dsh_runtime` prefs 是普通 XML（本会话在模拟器上实际检查过 `FlutterSharedPreferences.xml` 与 `dsh_runtime.xml`，未打印 key 值）。
- Host 与 App 同 UID；`dsh-fs-sandbox` 的读操作不设围栏（`dsh-fs-sandbox/lib/index.js:74-91`）。
- `read` 工具接收绝对路径，由 filesystem backend 解析（`dsh-tool-fs/lib/index.js:254-270`）；没有 read approval。
- `web_fetch` 接受任意 `http(s)` URL，定义为普通工具，没有 approval：
  `dsh-tool-web/lib/index.js:766-773`；URL 校验只检查 scheme 与 userinfo（`dsh-web-fetch-http/lib/index.js:23-32`）。

**条件**

模型（被用户、工作区文件或网页内容诱导）调用 `read` 读 `/data/data/com.dshmobile.dsh_mobile/shared_prefs/dsh_runtime.xml` 或 `FlutterSharedPreferences.xml`，再把 Key 放进 `web_fetch` 的 URL query/path。`read` 和 `web_fetch` 都不需要审批。

**后果**

- Provider API Key 可被读出；`web_fetch` 可把 Key 发送到任意外部 URL（数据外泄）。Key 是付费凭据；也可读取 session 日志、配置等 App 私有数据。
- 这不仅仅是“用户文件可读”：**信任边界内的凭据与不受信任的 Agent 工具共处同一 UID**。

**机制**

- `read` 没有 path policy；`sandbox` 只对写做 containment。
- 模型 Key 的存储位置（SharedPreferences）与 Agent 文件读取能力没有分离。
- `web_fetch` 没有 egress allowlist/审批，也不对输出做数据流检查。
- `dsh-subprocess` 虽然会 scrub `DSH_*` 环境变量（`dsh-subprocess/lib/index.js:50-52`），但 `read` 直接读文件，不经过 subprocess。

**最小修正**

1. Key 不再以明文放在 Agent 可读的 App 文件中：移到 Android Keystore/加密存储，由 Native 在启动时注入环境；或把 runtime/tools 放到**独立 UID/进程**，只共享工作区挂载；或对 `read`/`glob`/`grep`/`bash` 增加 App 私有凭据目录的 read denylist（仅作为纵深防御，不是完整隔离）。
2. `web_fetch` 增加 egress 策略（域名 allowlist、私网/loopback 阻断、敏感值检测或要求审批），至少阻断“读到 Key 后带出”的路径。
3. 在 tool result 边界对已知 secret 做 redaction；但不要只依赖模型“不会做”。

**关闭验证**

- 在测试 App 的 prefs 中放一个 canary secret；模型通过工具读取该路径 → 返回 denied/redacted；在 `web_fetch` URL 里出现 canary → 请求被拒绝或需要审批。
- 负向对照：工作区普通文件仍可正常读，避免把整个 read 功能封死。

**置信度：** 静态路径已确认。未执行实际外泄（安全与授权原因）。需要隔离测试设备上的 canary 验证。

---

### I-1（Important）Agent loop 没有运行期强制的总预算

**观察**

- 驱动 `kick()` 是 `while (await this.turn())`（`dsh-agent-loop/lib/index.js:714-716`）；一个 turn 内是 `while (true)` step 循环（`:800-803`）。
- 结束条件只有：模型不再发起 tool call、inbox 没有 pending、或发生 error/abort。没有 `maxSteps`、`maxTurns`、总 wall-clock、总 token/成本或工具调用次数上限。
- `dsh-token-meter` 是测量/投影；`dsh-compaction-basic` 管理上下文窗口，不等于任务成本上限。工具层只有单次调用 timeout（如 bash-local `timeoutMs`），不是任务总预算。

**条件**

模型进入重复工具调用、反复读同一文件、或通过 `workflow`/session 工具不断续轮；没有计数器阻止下一轮；用户只能在 UI 手动停止。

**后果**

- token/费用、时间、发热/电量无上限；在手机上可长时间占用前后台；没有“停止时给出部分结果/解释”的统一契约。
- 与 R6 的“可控”不一致；但不虚构一个用户未给的具体金额上限，因此是 Important，数值待产品确认。

**最小修正**

- 在 runtime 层增加 task/session/horizon 三层预算：最大 turn/step、总 wall-clock、token/成本、工具调用次数；在每次 model 请求与工具派发前做 admission；耗尽时返回明确的 partial + stop reason；子会话/重试/unattended 任务共享父预算或显式独立预算。
- 不要只写在 prompt 里；prompt 不是限制机制。

**关闭验证**

- 用脚本/受控 mock 让模型重复发起 100 次 bash/tool；达到上限时在预期步数停止，产生可解释的结果与用量记录；负向对照：正常任务不误停。

**置信度：** 静态确认循环无上限；未做运行时长/成本测量。

---

### I-2（Important）`session_create`/fork 创建的子会话不继承父会话权限与预算

**观察**

- `createSession()` 只传 `cwd` 和可选 `agentPreset`，没有传 permission preset、sandbox/approval 或预算：
  `dsh-tools/lib/session-tools.js:74-89`；工具定义 `:214-230` 声明“继承 deployment default model”，没有权限继承。
- 移动 profile 的 `permission` 默认 preset 是 `workspace-write`（`home/.dsh/profiles/local/cordis.patch.yml:26-39`）。
- 父会话若设为 `read-only`，子会话会以 deployment default 创建；模型可通过 `tool_search` 加载 deferred `session_create`，再让子会话执行写入。

**条件**

父会话 `read-only` 或 `workspace-write` + 用户预期限制；模型创建子会话并发送 prompt。子会话运行在自己的 permission 状态中。

**后果**

- 父会话的只读边界被子会话绕过；子会话动作未必出现在用户当前视野，审批提示也不一定及时；成本不归属于父预算。
- 这是与 C-1 不同的一条 bypass：即使未来修好 Android bash sandbox，子会话默认 preset 仍可能放宽父限制。

**机制**

- 授权只检查 `cwd` 相等；permission 是 per-session preset，创建路径没有“取父会话与默认值的交集”的规则。
- `session_send` 也只做 cwd 授权，不检查目标会话权限。

**最小修正**

- 子会话权限 = 父会话与 deployment 默认的**更严者**（或显式禁止从低权限父会话创建更高权限子会话）；继承 approval policy、sandbox mode、预算与 origin；在 App 中显示父子关系与来源。
- 若产品需要子会话独立授权，必须由用户显式批准，不能由模型自行选择。

**关闭验证**

- 父 `read-only` → `session_create` + 子会话写工作区外 → 创建或执行被拒绝；子会话元数据包含 parent/origin；预算共享。
- 负向对照：父 `workspace-write` 子会话工作区内正常。

**置信度：** 源码路径确认；子会话实际 UI/审批行为未在设备上动态验证。

---

### I-3（Important）Host 生命周期绑定 App 进程；中断 turn 安全关闭但不继续

**观察**

- Host 由 App `ProcessBuilder` 启动（`DshRuntime.kt:323-355`），`setsid` 只改变 session，不改变 UID/包/cgroup；`DshRuntimeService` 在 manifest 中没有独立 `android:process`（`AndroidManifest.xml:76-84`）。
- 崩溃恢复：`resumeWith()` 读取 log，追加 `interruptedTurnClosers` 并重建 session（`dsh-agent-loop/lib/index.js:1974-1985`），但没有恢复 turn 的下一步/自动继续；`initializeAgent` 后没有看到自动 `wakeDriver`。
- 这解释了用户报告的 37s 思考/正文丢失：安全收尾 + App 侧 UI cache（2908）保留文本，但 Agent 的实际 turn 没有续跑。

**条件**

vivo 后台冻结、LMK、Host 异常退出发生在 turn 中；用户返回后 Host 重启/重连。

**后果**

- 长任务的工作丢失；工具结果可能是 `TOOL_OUTCOME_UNKNOWN`；用户必须重新发起，可能产生重复成本或新的 attempt。
- 这是 Android 生命周期与 Agent 连续性之间的结构性错配，不是单个 UI bug。

**机制**

- Runtime 处于 App 包/进程生命周期；没有独立 foreground service 进程的所有权/看门狗。
- DSH 的 checkpoint 只保证“派发前 durable”，不保存 turn 的下一步/待执行工具/预算；恢复只做一致性收尾。
- App 的 attempt cache 只缓存 UI 文本，不能恢复 Agent 执行。

**最小修正**

- 将 Host/runtime 迁移到独立 Android 进程（至少 `android:process=":runtime"` 的前台服务，配合独立 watchdog/重启），或使用系统允许的持久后台执行方案；明确 RTO/RPO。
- 在 session 中持久化 turn 的 next-step、待执行 tool call、预算与 approval/effect 状态；恢复时要么自动继续（需 effect 对账），要么在 UI 明确“中断于 X，下一步是 Y”，由用户确认继续。
- 保留现有“先 checkpoint 再派发”和 unknown outcome 的安全语义，不要在恢复时盲目重放写操作。

**关闭验证**

- 在工具执行前后分别杀 Host；重启后确认：不重复外部写；用户看到中断位置/下一步；可选择继续；记录 RTO/RPO。
- 负向对照：正常完成 turn 不产生误报中断。

**置信度：** 进程/生命周期为源码确认；冻结/RTO 来自用户报告，未在本审计执行真机测量；恢复不续跑为静态路径。

---

### I-4（Important）「变更前确认」文案与实际审批语义不一致

**观察**

- UI：`chat_page.dart:5046-5052`：
  - 「只读」描述「只查看，不修改文件」
  - 「变更前确认」描述「改文件前先问我」
- 映射：`confirm` → preset `workspace-write`（`chat_page.dart:4967-4974`）。
- 工具层：`dsh-tool-bash` 只对 `sandbox_permissions` 升级调用 approval（`:350-375`）；`dsh-tool-fs` 只在 `sandbox_permissions` 升级时调用 approval（`:1892-1918`）。普通工作区内写、普通 bash 不产生 approval。
- `auto-review` 的 ask 只在 `auto` preset 生效（`dsh-experimental-auto-review/lib/index.js:565-580`）。
- Android `android-fs` 又不提供 shell 限制（C-1）。

**后果**

- 用户选择「变更前确认」后，普通文件修改/命令不会逐次询问；「只读」下 bash 仍可写。界面给出的安全承诺与实际不符，用户会基于错误前提授权长任务。
- 即使不考虑 Android，`workspace-write` 也不是“每次改文件先问”，而是 sandbox 策略 + 仅在升级时 approval。

**最小修正**

- 要么把文案改为准确描述（如「工作区可写，不逐次确认；升级/越界才询问」），并在 Android 上标注「当前平台无 shell sandbox」；
- 要么实现真正的 per-mutation approval guard（对 bash/fs write/edit 统一在 effect 前 ask），并确保 background/subagent 路径也经过同一 guard。

**关闭验证**

- `confirm` 模式下，一次工作区 write 与一次 bash write 都产生可见 approval（若产品要求）；
- 或 UI 文案与实际逐条一致；Android 显示 partial enforcement 警告。

**置信度：** 静态确认。

---

### I-5（Improvement）插件与扩展默认是受信任代码，无隔离

`pluginManager` 安装/加载的 bundle 在 Host 同一进程/UID 运行；插件代码可读 prefs、环境、session。若产品将市场插件视为受信任供应链，这是可接受的决定；若把第三方插件视为不受信任，需要独立进程/UID、能力声明与最小权限。本审计未审计具体插件。

---

## 4. 证据缺口与未验证项

| 项 | 状态 | 最小验证 |
|---|---|---|
| C-1 的 Android 实际写入 | 静态路径确认，未执行破坏性测试 | 隔离模拟器：read-only/workspace-write + canary touch/rm；检查执行前拒绝 |
| C-2 的实际 Key 读取/外泄 | 静态路径确认，未执行 | canary secret + read/web_fetch 测试；确认 redaction/egress |
| 子会话审批/UI | 源码确认无继承，未动态 | 父 read-only 创建子会话写文件；观察 UI 与结果 |
| 冻结 RTO/RPO | 用户观察，未测量 | 记录 kill 时点、恢复时间、丢失事件、重复 effect |
| 插件供应链 | 未审计 | 选一个第三方 bundle 做能力/IO 审计；决定信任模型 |
| 模型质量/评测 | 不在范围 | 独立任务集 + 领域标签；不要用本审计替代 |

---

## 5. 纠正顺序与关闭门槛

### P0（下一次发布前必须决策）

1. **Android 非完全模式要么 fail-closed，要么真正隔离。** 在 `android-fs` 存在期间，不能同时宣称「只读/工作区写」和运行无约束 bash。产品若接受 App UID 边界，必须改 UI/默认并记录为显式决定。
2. **把模型 Key 移出 Agent 可读路径。** 至少：Keystore/加密存储 + read denylist + web_fetch egress 策略；目标是不依赖模型自觉。
3. **对齐权限文案和真实审批。** 或者在 effect 前加统一 approval guard。

### P1

4. Runtime 总预算（steps/time/tokens/tools）+ 子会话共享。
5. 子会话继承父权限/审批/预算与 origin；禁止从低权限父创建更高权限子。
6. 独立 runtime 进程/服务 + turn checkpoint/续跑或显式恢复 UI。

### P2

7. 观测与评测：run/turn/tool/effect ID，子会话和 workflow 关联，预算与 stop reason；独立 eval。
8. 插件信任模型与隔离（如果市场插件不是受信任代码）。

### 关闭门槛（不是实施授权）

- P0 三项各有可复现的 canary 测试，且不依赖模型口头“拒绝”。
- P1 的预算/继承/续跑在真实 Host 重启与子会话路径上验证，不只测 UI。
- 每次修复后重新跑 C-1/C-2 的负向对照（工作区正常读写、正常 web_fetch 仍工作），避免“为了安全把功能封死”。

---

## 6. 结论边界

- 本审计确认的是**静态可达路径**和**架构缺口**；没有在生产设备上执行写操作、读取真实 Key 或外发测试，因此不能声称“已利用”或“已复现”。
- DSH 在持久化/未知结果处理上是认真的：请求/工具派发前 checkpoint、崩溃后 interrupted closers、unknown outcome 分类都应在修复中保留。
- 这次审计不评价模型回答质量，也不把“完全访问”本身当成缺陷；缺陷是**非完全模式没有实现其承诺**，以及**凭据与 Agent 同 UID**。
- 结论适用于 build 2908 / android-89 源码；后续版本变化需重新核对对应路径。

---

### 附：关键证据索引

| 主题 | 文件:行 |
|---|---|
| Android sandbox no-op | `dsh-sandbox-local/lib/index.js:175-195, 327-335` |
| bash approval 仅升级 | `dsh-tool-bash/lib/index.js:350-375` |
| fs 只 fence 写、读放行 | `dsh-fs-sandbox/lib/index.js:70-91, 125-140` |
| 用户权限文案/映射 | `app/lib/features/chat/chat_page.dart:4967-4990, 5046-5065` |
| Key 存 SharedPreferences | `RuntimeChannel.kt:39, 700-735` |
| Host 子进程/同 UID | `DshRuntime.kt:323-355`；`AndroidManifest.xml:76-84` |
| MANAGE_EXTERNAL_STORAGE | `AndroidManifest.xml:9-10` |
| Agent loop 无总预算 | `dsh-agent-loop/lib/index.js:714-716, 800-803` |
| checkpoint 强度 | `dsh-session-checkpoint-policy/lib/index.js:26-31, 66-75` |
| 中断 turn 恢复 | `dsh-agent-loop/lib/index.js:1974-1985`；`dsh-session/lib/types/repair.js:187` |
| 子会话不继承 | `dsh-tools/lib/session-tools.js:74-89, 214-230`；`home/.dsh/profiles/local/cordis.patch.yml:26-39` |
| web_fetch 无审批/任意 URL | `dsh-tool-web/lib/index.js:766-773`；`dsh-web-fetch-http/lib/index.js:23-32` |

> 本报告没有包含任何 API Key、设备 token 或会话正文。

---

## 附：修复状态（2026-11-30 晚）

本报告的 P0 三项已按建议落地到 DSH Mobile `1.7.1`（build `2026113009`，gateway `0.1.50`，runtime `android-92`），详细验证与产物见仓库 `CHANGELOG.md` 同版本条目：

- **P0-1**：`dsh-bash-sandbox` 在 Android 非 `danger-full-access` 模式下 fail-closed；x64 模拟器上 `read-only`/`workspace-write`/`auto` 的 bash 返回 `SANDBOX_UNAVAILABLE`，外部 canary 不存在；`danger-full-access` 下 workspace canary 创建成功（负向对照）。
- **P0-2**：模型/搜索 Key 改为 Android Keystore AES-256-GCM 加密（`SecretStore.kt`）；`dsh-fs-sandbox` 与 `dsh-tool-fs-search` 增加凭据路径 denylist，`read`/`grep` 对 `shared_prefs` 返回拒绝；`web_fetch` 在非完全访问模式下要求 App 审批，目标查询串脱敏，点拒绝后工具返回 `not approved (rejected)`；`dsh-web-fetch-http` 拒绝 loopback/private 字面地址。
- **P0-3**：权限文案改为「工作区可写」并标注真实语义；权限弹层显示 Android 无 shell 沙箱警示；非完全模式切换 SnackBar 提示 bash 禁用。

P1（总预算、子会话权限继承、独立 runtime 进程/turn 续跑）和 P2（观测/插件隔离）仍不在本次实现范围，保持本报告的后续顺序。
