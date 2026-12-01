# DSH 学习模式：架构方案

日期：2026-11-21
状态：实施中（v1）

## 1. 目标

在 DSH Mobile 中做一个真正的「模式」，而不是又一个 Agent 预设：

- 可在任意 preset（标准 / 极简 / PTC）之上叠加；
- 可在会话开始后进入或退出；
- 有独立的持久状态（待答问题、判定结果）；
- 有独立完成条件（模型判断需要检验时追问；一旦追问，用户答对/判定通过后才继续）；
- 有独立入口（设置页、新会话、会话内 chip）。

## 2. 预设与模式

| | Agent 预设 | 模式 |
|---|---|---|
| 回答的问题 | 谁来做：人格、插件组合、工具集 | 现在怎么做：交互契约、状态、完成条件 |
| 生命周期 | 首轮前选定，之后锁定 | 任意时刻进入 / 退出 |
| 互斥关系 | 一个会话只能一个 | 叠加在任意预设上 |
| DSH 对应物 | `@deepseek-ai/dsh-agent-preset` | `@deepseek-ai/dsh-plan-mode` |

学习模式属于第二列。实现上照 plan mode：

- `study:policy` system prompt section，按会话状态决定是否注入；
- `study/state` durable 事件 + `study` session projection；
- `study_report` / `study_ask` / `study_judge` 三个工具；
- `agent/pre-step` 检查待答问题；
- `/study` 命令；
- gateway RPC `study.capabilities` / `study.state` / `study.setMode`；
- App 入口与卡片渲染。

## 3. 状态机

```
off ──setMode(true)──> active
active ──study_ask──> awaiting_answer
awaiting_answer ──user prompt──> judging（pre-step 注入判定提醒）
judging ──study_judge(correct=true)──> active（清 pending）
judging ──study_judge(correct=false)──> awaiting_answer（attempts+1，必须重新提问）
任意状态 ──setMode(false)──> off
```

状态对象（完整写入 `study/state` 事件）：

```json
{
  "active": true,
  "phase": "awaiting_answer",
  "pendingQuestion": {
    "id": "q_...",
    "ref": "第26题",
    "prompt": "如果原数列不收敛于 A……",
    "hint": "从极限定义的否定开始"
  },
  "attempts": 0,
  "lastVerdict": { "correct": false, "gap": "缺致密性定理这一步", "at": 1760000000000 },
  "updatedAt": 1760000000000
}
```

phase 取值：`off` / `active` / `awaiting_answer`。

## 4. 服务端

实现位置：`plugin/src/study.ts`（gateway 包内，根作用域）。不新建包，原因是：
`dsh-base` 在根上挂了 `tools`、`system-prompt`、`session-projections`，gateway 作为根插件可以直接注册；新包会多一层打包和 profile 行。

约束：gateway 不能 `import` `@deepseek-ai/*`（profile 的 node_modules 没有这些包），因此：
- 工具用原始 `ToolDefinition` 对象注册（手写 JSON Schema），不依赖 `defineTool`；
- 投影的 `stateSchema` 用最小 `{ parse }` 形状（registry 只调用 `.parse`）；
- 消息注入用普通对象，不依赖 `createUserMessage`。

### 4.1 projection

```ts
{
  key: 'study',
  stateVersion: 1,
  stateSchema: { parse: (v) => v },   // 最小实现，registry 只调用 parse
  init: () => ({ active: false, phase: 'off', attempts: 0, updatedAt: 0 }),
  apply: (state, event) => event.type === 'study/state' ? event.data.state : state,
  wire: { viewSchema: { parse: (v) => v }, view: (s) => s }
}
```

### 4.2 prompt section

`name: 'study:policy'`，`order: 510`（PLAN_POLICY=500 之后，TEAM_POLICY=600 之前）。
`text(context)`：`context.agent` 不存在或该会话未激活时返回 `""`；激活时返回策略 + 当前 pending 问题。

策略要点：
- 机制级诊断，不写泛泛评语；
- 每条结论引用题号 / 步骤；
- 评分先输出分析，再调用 `study_report`；
- 需要检验理解时调用 `study_ask`，问题必须是“缺失的那一步”；
- 用户回复后先 `study_judge`；答错不揭答案，重新提问更小的步骤；
- pending 未清除前不得结束、不得开新主题；
- 不得用分数推断排名，说明试卷难度与样本局限。

### 4.3 tools

- `study_report`：参数 `{ payload: Report }`，结果 JSON `{kind:'report', ...payload}`。
- `study_ask`：参数 `{ ref, prompt, hint? }`，写状态；结果 JSON `{kind:'question', id, ...}`。
- `study_judge`：参数 `{ correct, gap?, feedback? }`，写状态；结果 JSON `{kind:'verdict', ...}`。
- 三者都带 `when: ({agent}) => active(agent.session)`，非学习模式不进入工具目录。

### 4.4 hooks

- `agent/pre-step`：会话处于 `awaiting_answer` 时，把“用户这条消息是在回答上一问，先判定”的提醒注入消息批次。
- `agent/post-step` 若不可用，v1 用“下一次 pre-step 检查上一轮是否产出 ask/judge”代替。

### 4.5 RPC

| 方法 | 权限 | 参数 | 返回 |
|---|---|---|---|
| `study.capabilities` | viewer | 无 | `{available, version}` |
| `study.state` | viewer | `{sessionId}` | 状态对象 |
| `study.setMode` | operator | `{sessionId, active}` | `{active, phase}` |

## 5. App

### 5.1 入口层

- 设置 → 新分组「模式」→「学习模式」行（状态 + chevron）。
- `StudyModePage`：说明、「开始学习」、继续上次、默认开关、规则入口。
- 新会话 workspace picker 增加「标准 / 学习」选择。
- Chat 内 chip 与「更多」菜单：进入 / 退出。

### 5.2 卡片

不改 wire。`session.tool` 已经携带 `name` / `arguments` / `result`，App 对 `study_*` 特判：

- `study_report` → 评分卡（总分、等级、用时、分题型表、逐题卡、四维条、认可项、下一步）。
- `study_ask` → 问题卡（题号、问题、提示、待答状态）。
- `study_judge` → 判定卡（正确 / 缺口）。

小计与总分由 App 从逐题分求和，不信任模型算术。

### 5.3 待答横幅

`study.state.phase === 'awaiting_answer'` 时，输入区上方显示问题摘要和“作答”提示；答对后消失。

## 6. 图片链路（与模式正交，但阅卷必需）

已实现（gateway 0.1.39）：

- `file.upload.start` 增加 `mediaType`；图片走 Host 的 `fileUploads.uploadImageStream`，凭据在 prompt 受理时解析成 image block。
- `session.prompt` 增加 `attachments: [{receiptId, kind}]`，服务端按 file receipt 去重后写入 content；单条最多 6 个附件。
- App 的文件选择改为多选；按扩展名判定 `image/jpeg|png|webp|gif`，上传后在输入区显示可移除的附件 chips。
- 验证：mobiletest 上传 1×1 PNG → prompt 带附件 → 真实模型回复“1”；模拟器上选两张图 → chips → 发送 → study_ask 问题卡 + 待答横幅。
- 缩略图回显（1.4.1）：`session.message` 的用户消息新增 `images[]`；新增 `session.attachment`（viewer）按 attachmentId 读取持久图片并返回 base64。App 用户气泡异步拉取 84×84 缩略图，点开可缩放预览；重连/回放后仍在。验证：mobiletest 两图 prompt 的用户消息含两个 ref，读取分别返回 102084 / 294160 字节；x64 debug 在 `zcode_test` 上发送两张图后气泡显示两张缩略图。

## 7. 分阶段

- **P0**：服务端骨架（projection / section / RPC / 状态机）。
- **P1**：三个工具 + 卡片渲染。
- **P2**：入口层（设置页、新会话、chip）。
- **P3**：门控（pre-step 判定提醒 + 工具级顺序；1.4.4 起不强制每轮追问）。
- **P4**：图片链路。

## 8. 验收

- 同一会话：标准 preset 下开学习 → 工具出现 → 退出 → 工具消失。
- 极简 preset 下同样可用。
- `study.state` 在 host 重启后仍能恢复（projection 来自 session log）。
- 用户答错时 pending 不清除；答对后清除。
- 卡片在历史回放和重连后仍可见。

## 9. 实施状态（2026-11-21）

已落地：

- 服务端 `plugin/src/study.ts`（gateway `0.1.43`）：`study` projection、`study:policy` section、`study_report` / `study_ask` / `study_judge`、`/study` 命令、`agent/pre-step` 提醒、`study.capabilities` / `study.state` / `study.setMode`。
- 判定顺序由工具强制：同一轮不能 judge 自己刚提的问题；用户新一轮必须先 judge，才能换更小的问题。这两条门控是跑真实模型时发现“模型自问自判 7 次”后补的。
- App：`MobileClient` 三个 study 方法、`AppController.enterStudy` / `refreshStudyCapabilities`、设置页「模式」分组、`StudyModePage`、workspace picker 的「标准 / 学习」选择、Chat 学习 chip、待答横幅、三张 native 卡片。
- 验证：gateway 93 tests / 0 fail；mobiletest RPC 探活（capabilities、state、setMode、projection）；真实模型下 `study_ask → 用户作答 → study_judge(false) → 更小问题`；Flutter 113 tests（含 2 个卡片 widget tests + 3 个课程序列化 tests）；x64 debug APK 在 `zcode_test` 上验证设置入口、学习页、新会话选择、会话内学习 chip。
- 模拟器 live 卡片：用 `mock-study.cjs`（OpenAI 兼容，18080）跑通 `study_ask` 问题卡 + 待答横幅 → 用户作答 → `study_judge(correct=true)` 判定卡 + 横幅消失。为此在设备 `dsh_runtime.xml` 注入了 `model_api_key=mock-key`，profile 的 baseURL 指向 `10.0.2.2:18080/v1`；这是测试环境，不是产品逻辑。
- 图片链路：gateway 0.1.39 + App 多图选择；mobiletest 真实模型收图，模拟器两张图 chips → 发送 → 问题卡通过。
- `study-grading` skill 源码已加入 `plugin/builtin-skills/study-grading/SKILL.md`；模拟器上手动复制到 `$DSH_HOME/skills`，技能页已显示。下一次网关打包会作为内置技能种子。

- 追问门控（1.4.4 / gateway `0.1.44`）：1.4.2 曾在 `agent/turn-stopping` 用 `agent.steer` 强制每轮调用 `study_ask`；实际体验表明强制反问过于严格，后续版本将是否追问的决定权交回模型。1.4.4 移除该强制注入，保留 pending 问题、同轮不可自判、先 judge 再换小问题等工具级门控。study policy 改为：模型判断何时检验；纯元问题/解释请求直接回答；只有学习者刚作答/证明且能指出最小缺口时才追问。验证：在“仅回复 OK、不要提问”的指令下，模型回复 OK 后立即结束，未被强制 `study_ask`，状态保持 `active`。
- 发布（2026-11-21）：app `1.4.2` / build `2026112103`，gateway `0.1.42` / runtime `android-69`。arm64 `dist/dsh-mobile-standard-v1.4.2-build2026112103-arm64.apk` SHA-256 `bb4ddf71b54329bd750af0181b4b73e769cc6c23d0fb6edc3b696663e7eafaf5`；x64 `c1a3ae46f4ffc688bab801b181af5af0b82389b88a7193208eb122ad9ef89714`；source `90c6ebf5bd24d8edb3986279a495efde79f732a6cb5745c8091a08a60a3e1f15`。1.4.0/1.4.1 产物已归档到 `D:\dsh-artifacts-20261121\`。
- x64 release 在 `zcode_test` 干净安装验证：设置「学习模式」入口、学习页、技能页 4 个启用（`study-grading` 已作为内置技能种子）；x64 debug 另验证两张图的气泡缩略图。

## 10. 课程工作区与按课程 rubric（1.4.3）

- 数据：`StudyCourse`（id / name / workspaceId / rubric / createdAt / updatedAt）存 SharedPreferences（`study_courses_v1`）；工作区仍用 App 的 `WorkspaceRecord`。
- UI：设置 → 模式 → 学习模式 → 课程；支持新建、编辑、删除课程；课程页编辑名称、工作区、评分规则（默认模板含数学分析分值表）；每条课程有「进入」。
- 落盘：进入课程前把 rubric 写到 `<workspace>/.dsh-study/rubric.md`；本地模式直接写，失败会提示并退回通用规则。
- Agent：gateway 0.1.43 的 study policy 要求先读该文件并按课程分值表/范围评分；允许只读 `.dsh-study/`，仍禁止 shell、web、写文件。
- 验证：mobiletest 真实模型在 rubric 工作区调用 `read` 读到“总分 77 分”并回答 77；`zcode_test` 上 1.4.3 x64 release 新建课程、保存后文件出现在工作区，进入课程后 ChatPage 标题为课程名、学习 chip 激活。
- 发布：app `1.4.3` / build `2026112201`，gateway `0.1.43` / runtime `android-70`。arm64 `dist/dsh-mobile-standard-v1.4.3-build2026112201-arm64.apk` SHA-256 `56d083b5f8167fedfb60ccdac79bea8b364bcd8e1622ed4b31fa10af1791ec63`；x64 `397eb099702e67b1ed39b0890fe3f5beb9ed4a93cc3c791bb25aac803a60aa4c`；source `14a7e3144cfb4fac28bf2bb64a5bb4062035801ec122327d61667891865df7e2`。1.4.0–1.4.2 产物归档到 D:。
- 发布（2026-11-23）：app `1.4.4` / build `2026112301`，gateway `0.1.44` / runtime `android-71`。standard arm64 `dist/dsh-mobile-standard-v1.4.4-build2026112301-arm64.apk` SHA-256 `432d5569fdd09d6c4363ad7d1661c7e5ba5be438917ffe0ee5051c4bcc56a61d`；standard x64 `e226387a869a28f50d96e8cc3798e19fcb714391b2665a27e18d50ba0144b1c5`；special arm64 `357096d312c3b403486056c3771da0ebe4271d3452526686dda566ff681cb732`；source `70bac21fce66d4eacd898217f8b6561b74cc5ebf002fffe7178fd05b687451e8`。1.4.0–1.4.3 产物归档到 `D:\dsh-artifacts-20261121\` / `D:\dsh-artifacts-20261122\` / `D:\dsh-artifacts-20261123\`。

未完成：

- arm64 真机验收（vivo 未连接）。

## 11. 特别版（1.4.4 / arm64）

- Open Design 的 `deepseek-v4.1-flash` 改为 `deepseek-v4.1-flash-eco`；Agnes 仍为 `agnes-3.0-flash`；`defaultModel` 为 eco。
- APK：`dist/dsh-mobile-special-v1.4.4-build2026112301-arm64.apk` SHA-256 `357096d312c3b403486056c3771da0ebe4271d3452526686dda566ff681cb732`；package `com.dshmobile.dsh_mobile.special`，versionName 1.4.4 / versionCode 2026112301；gateway 0.1.44 / runtime android-71；arm64。
- 验证：APK 内 `assets/special-edition.json` 的 defaultModel 与 Open Design models 均为 eco，Agnes 不变，两个 provider 都有 apiKey；版本 asset `edition=special`；runtime 含 gateway 0.1.44 与 `study-grading`；标准版 special asset / gradle flag 已复位；source 已重新 stamp 标准 arm64。1.4.3 特别版已归档。
- 说明：特别版密钥嵌入 APK，可被提取，不要公开；标准版与特别版可共存，但两个 Host 不能同时运行（3080/9450/9451 冲突）。
- 未做：特别版 x64 未构建；arm64 真机未连接。
