# MAKERY 研究专题索引

> 整理日期：2026-12-01
> 用途：写项目介绍、对外说明、技术复盘时，快速定位「哪份文档回答了哪个问题」。
> 配套文档：[MAKERY 项目介绍](project-introduction.md)、[MAKERY 会话编年](session-chronicle.md)。
> 当前基线：App `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `android-96`。

## 0. 按目的选文档

| 你想回答的问题 | 先读 |
|---|---|
| 一句话讲清 MAKERY 是什么、凭什么不一样 | [MAKERY 项目介绍](project-introduction.md) §0–§2 |
| 某个功能从哪来、哪版上线、怎么验证 | [MAKERY 会话编年](session-chronicle.md) + 仓库 `CHANGELOG.md` |
| 会话列表为什么能置顶/归档、HTML 为什么能预览 | [本机会话管理与网页预览排查](case-studies/session-management-and-html-preview.md) |
| 官方实验性插件在安卓上到底能不能用 | [官方实验性插件安卓适配分析](case-studies/experimental-plugins-android.md) |
| 学习模式为什么是一个「模式」而不是预设 | [学习模式架构方案](case-studies/study-mode.md) |
| 会话为什么会「坏死」、1.4.5 修了什么 | [会话坏死排查与修复](case-studies/session-necrosis.md) |
| ZCode 的 Agent 系统哪些机制值得借鉴 | [ZCode Agent 系统调研](case-studies/zcode-agent-system.md) |
| Android 本地 Agent 切后台为什么会被冻结 | [后台冻结问题解决方案整理](case-studies/android-local-agent-freeze.md) |
| 1.7.1 为什么做 shell fail-closed / Key Keystore | [2026-11-30 安全审计](security/agent-audit-20261130/report.md) + 会话编年 §25 |
| 最新版本、产物哈希、构建链、真机待办 | 仓库 `PROJECT-STATE.md`（`repository root`） |
| 1.0 → 1.3.1 的逐版本变化 | 仓库 `docs/VERSION-HISTORY.md` |
| 1.3.2 → 1.8.0 的逐构建变化 | 仓库 `CHANGELOG.md` |
| MAKERY 品牌、字体、图标、黑白 UI 的取舍 | [MAKERY 项目介绍](project-introduction.md) §4 + `原型/` + 会话「改名与 Logo 图标设计建议」「排查模型供应商密钥保存失效问题」（MAKERY 命名段） |

---

## 1. 专题文档

### 1.1 《DSH-Mobile-本机会话管理与网页预览排查》

- **回答的问题**：手机端为什么看不到会话属于哪个工作区、不能置顶/归档/重命名；为什么点 HTML 只能看到源码。
- **核心结论**：不是权限或开关问题，是能力没有接线。DSH Host 本身有 `workspaceRegistry` 的置顶/归档/分组能力，网关只暴露了极少量会话 RPC；HTML 预览则是手机端只有「图片/文本」两条分支，`.html` 被当普通文本读。
- **落地**：App `1.3.4` / build `2026112007` / gateway `0.1.37` / runtime `android-64`。会话按 Host workspace 分组、置顶、归档、重命名、分叉、复制 Session ID；原生 `HtmlPreviewActivity` 用 `WebViewAssetLoader` 思路的本地拦截 + CSP + 禁 file/content 访问，相对 CSS/JS/图片可用，外链交系统浏览器。
- **重要边界**：DSH `0.2.2-rc.1` **没有删除会话 API**，产品上用归档替代；删除工作区只删记录，不删目录和会话。
- **适合引用**：会话管理、HTML 预览、安全边界、DSH 能力探测方法。
- **注意**：文中的「排查时版本」是 1.3.3；文末「实施状态」才是 1.3.4 落地结果，引用时不要混用版本。

### 1.2 《DSH官方实验性插件-安卓适配分析》

- **回答的问题**：安卓本地 profile 默认挂载的 8 个官方实验 bundle 是否生效；哪些能原生适配、哪些只能留在 WebView。
- **核心结论**：8 个 bundle 都能加载；分三层——
  1. 纯服务端 / Agent 工具 / 权限行为：6 个可用（会话搜索、智能体团队、自动授权审查、徽章技能、会话标题、forge 的 worktree 部分）；
  2. 带界面的官方客户端模块全部声明 `platform: "web"`，Flutter 原生界面不会渲染，只能在 App 内 `DshWebActivity` 看到；
  3. forge 的 GitHub PR/评审依赖 `gh`，安卓运行时没有 `gh`（`curl`/`jq` 也缺）。
- **建议路线**：能力探测 → 原生入口 → 深度面板；优先做会话搜索、权限面板 `auto` 项、思考翻译、团队/工作树面板；GitHub 优先 REST token，不打包 `gh`。
- **适合引用**：插件生态的真实边界、「原生 vs WebView」的产品取舍、安卓运行时能力矩阵（`node:sqlite` FTS5 ✅、git ✅、gh ❌、fetch+CA ✅、node-pty ✅）。
- **注意**：调研基线是 1.3.3 / gateway 0.1.35 / runtime android-62；后续 1.6–1.8 未逐项复验这些实验插件。

### 1.3 《DSH 学习模式：架构方案》

- **回答的问题**：如何把 GPT App 的「学完后反问、确认懂了才结束」做成 MAKERY 的「模式」，而不是第五个 Agent 预设。
- **核心结论**：照 DSH `plan-mode` 的形态做 per-session mode：`study` projection 持久状态、`study:policy` system prompt section、`study_report` / `study_ask` / `study_judge` 三个工具、`agent/pre-step` 提醒、`/study` 命令、`study.capabilities/state/setMode` RPC、App 三张原生卡片与待答横幅。
- **版本轨迹**：
  - 1.4.0：模式 + 多图答卷（gateway 0.1.40 / runtime android-67）；
  - 1.4.1：聊天图片缩略图回显；
  - 1.4.2：`agent/turn-stopping` 硬门控，强制每轮 `study_ask`；
  - 1.4.3：课程工作区 + 按课程 rubric；
  - 1.4.4：**移除硬门控**，改为 AI 判断何时追问（gateway 0.1.44 / runtime android-71）。
- **为什么 1.4.4 改**：真实体验后用户认为「每轮强制反问」太严格；保留 pending 问题、同轮不可自判、先 judge 再换小问题等工具级门控，把「要不要追问」交回模型。
- **适合引用**：模式 vs 预设的架构区分、持久状态机、AI 主导 vs 规则强制的产品判断。
- **注意**：文中同时记录了 1.4.2/1.4.3/1.4.4 的发布哈希；引用最新状态以 1.4.4 为准。

### 1.4 《DSH Mobile 会话坏死排查与 1.4.5 修复》

- **回答的问题**：为什么退出换模型、后台冻结、划掉后台之后旧会话会「坏死」；为什么之前的修复「装了不生效」。
- **核心结论**：五个独立缺口叠加——
  1. 会话持久化 `modelSelection`，换 provider 后旧模型被移除 → 每轮 `UNKNOWN_MODEL`；
  2. 宿主被冻结/卡死时端口仍监听、pid 仍存活 → `start()` 和 App 都误判 `RUNNING`；
  3. WebSocket 没有应用层心跳 → 假连接永远「已在线」；
  4. 非聊天页没有运行时监管；
  5. 运行时升级静默保留旧网关 / 接管孤儿宿主 → 修复不生效。
- **落地**：App `1.4.5` / build `2026112302` / gateway `0.1.45` / runtime `android-73`。网关做 `modelEpoch` + 会话模型迁移；客户端 45 秒无入站帧判假连接、回前台 `sys.ping`、每次新连接强制重订阅；Kotlin `restartIfUnresponsive` 用 loopback TLS 握手探活；全局 15 秒监管；升级时先清理孤儿宿主并覆盖旧网关。
- **验证**：网关 95/95、Flutter 113/113；x64 `zcode_test` 实测换模型迁移、`kill -9` 约 15 秒自愈、`SIGSTOP` 首页约 105 秒/聊天页回前台约 7 秒恢复、`am force-stop` 后继续会话。
- **适合引用**：稳定性工程、根因分析、验证方法、移动端后台限制。
- **注意**：arm64 真机（vivo）当时代未验；`SESSION_BUSY` 按钮未构造真实写锁场景。

### 1.5 《ZCode Agent 系统相对 DSH 的优势与可借鉴点》

- **回答的问题**：为什么 ZCode 的 Agent「感觉更聪明」；哪些机制可以移植到 MAKERY。
- **核心结论**：差距集中在三处——
  1. 模型体验层的工程密度：ZCode 10 静态 + 6 动态 system section、42 类 system-reminder；
  2. 上下文经济：deferred tools（本会话 12 常驻 / 30+ 延迟）+ microcompact + auto-compact 三道断路器；
  3. 编排层：Explore/general-purpose 子代理、会话即工具（Create/Fork/Send/Wait/Interrupt）、类型化动态工作流。
- **公平面**：DSH 架构更平台化——Cordis 插件、prompt 作用域/变量/整段替换、JSONL+zstd + 格式迁移 + FTS + OTel、执行器独占屏障/滚动池/按模型顺序提交。
- **落地（1.6.1）**：
  - P0：工具文案/压缩检查点改进（build 2026112606 / runtime android-81）；
  - P1：20 个低频工具 `deferLoading` + `tool_search` / `tool_call` 常驻（build 2026112607–2609 / runtime android-82–84）；
  - P2：7 个 `session_*` 会话编排工具（build 2026112610–2611 / runtime android-85–86）。
- **适合引用**：与 ZCode 的对比、延迟工具、会话即工具、prompt 工程、移动端小模型分档建议。
- **注意**：ZCode 闭源压缩，offset 级证据有推断成分；本机桌面 DSH 被 `dsh-purge` 补丁改过，但 2026-11-26 已核实移动端 runtime 不含这些补丁。该文档在 2026-11-28 更新到 45728 字节，含 P0/P1/P2 落地记录。

### 1.6 《Android 本地 Agent 切后台被系统冻结：问题与解决方案整理》

- **回答的问题**：本地 Agent/端侧推理为什么切后台会被冻结或杀死；有哪些官方/免 root/root/OEM/架构级路线。
- **核心结论**：Android 后台限制是多套机制叠加——Cached Apps Freezer、Phantom Process Killer、Doze/Light Doze、App Standby Buckets、前台服务新规、OEM 省电、App Hibernation；FGS 不是免死金牌，Pixel 有误冻案例；Android 15 的 dataSync 24 小时累计 6 小时上限。
- **路线**：A 官方合规（FGS + 正确 type + WorkManager expedited + 电池白名单）；B 免 root ADB/device_config 禁 Phantom Killer、诊断 Freezer/Doze；C Root/Magisk；D OEM 引导（dontkillmyapp、MIUI/EMUI/One UI/ColorOS）；E 架构级绕过（推理独立进程、检查点、悬浮窗、闲置卸载、任务拆小）。
- **适合引用**：解释 MAKERY 为什么要做尝试缓存/宿主所有权/前台服务；对外说明「不是 App 能单方面解决冻结」。
- **注意**：整理于 2026-11-30，信息以 GitHub 仓库/Issue 为主；部分命令/上限需按具体 ROM/Android 版本复核。

### 1.7 《DSH 移动端 Agent 架构审计（2026-11-30）》

- **回答的问题**：这个 Agent 有没有根本性架构/安全问题；1.7.1 的安全 P0 修了什么。
- **审计对象**：build `2026112908`（app 1.7.0；runtime `android-89`；gateway `0.1.49`）。只读源码/配置，未执行攻击、未操作真机。
- **两个 Critical**：
  - **C-1**：Android 非完全访问模式没有真正的文件系统隔离——`dsh-sandbox-local` 的 `android-fs` `confine()` 直接返回原始 argv，`dsh-fs-sandbox` 只 fence 写；用户选「只读/变更前确认」时 bash 仍可改工作区外/App 私有目录。
  - **C-2**：模型 API Key 以明文存在 App SharedPreferences；`read` 无 path 策略、Host 同 UID，`web_fetch` 可无审批外发——Prompt Injection/模型误行为可读 Key 并带进 URL。
- **四个 Important**：无运行期总预算；子会话不继承父权限；Host 是 App 子进程、turn 中断不续跑；「变更前确认」名不副实（普通 write/bash 不逐次审批）。
- **修复状态**：P0 三项已在 **1.7.1 / build 2026113009 / gateway 0.1.50 / android-92** 落地——Android shell fail-closed、Key Keystore AES-GCM + 读 denylist、`web_fetch` 审批/查询串脱敏/拒私网字面地址、权限文案改真实语义；`ApprovalHost` 修复审批栏不显示。
- **适合引用**：安全复盘、信任边界、为什么「只读」需要 fail-closed、为什么 Key 要移出 Agent 可读路径。
- **注意**：这是**静态审计**，不是渗透测试；P1/P2（总预算、子会话权限继承、独立 runtime 进程/turn 续跑、插件隔离）仍未修。报告含 13 页 PDF/HTML 与两张图。

---

## 2. 设计资产与原型

| 资产 | 位置 | 说明 |
|---|---|---|
| Allo 混排样张 | `原型/Allo混排样张.html`、`.png` | Allo ROND 100 与中文混排效果 |
| 圆角字体对比 | `原型/圆角字体对比.html`、`.png` | Allo / 寒蝉 / Figtree / Nunito / Quicksand / Rubik 等对比 |
| 字体文件 | `原型/assets/*.ttf` | `allo-variable-v103.ttf`、`chillroundf-v3.ttf`、`noto-sans-sc-vf.ttf` 等 |
| 许可 | `原型/assets/licenses/` | 各字体 OFL 文本；`NOTICE.md` 汇总 |

品牌结论（当前）：
- 名称：**MAKERY**（大写），副标「你的手机 Agent 创作间」；启动器 `MAKERY` / `MAKERY 特别版`；About「基于 DSH 内核深度改造」，引擎 `DSH 0.2.2-rc.1`。
- 前身 DSHM；「掌灯 / 本体 / 核舟」被否决；备选 BASALT/MODU/TINKER 未采用。
- 英文字标：Allo ROND 100，wght 500–600，tracking -2%；中文回退寒蝉全圆体 v3.0。
- 图标：环 + 核；环外径 62dp、线宽 4.4dp、核 22dp、单个 32° 缺口在右上 45°；补 adaptive / monochrome / round，24px 单独做加粗无缺口版。
- UI：严格黑白、无蓝色；首页无列表；思考与工具过程单行、完成后面板自动收起；长消息分段、KaTeX 原生渲染。

---

## 3. 项目仓库里的权威文档

工程在 `repository root`（工作区里的 `deepseek-harness-mobile` 是指向它的符号链接）。

| 文档 | 作用 |
|---|---|
| `README.md` | 功能说明、运行架构、构建、已知限制（1.8.0 已同步 MAKERY） |
| `PROJECT-STATE.md` | 交接状态：当前产物/哈希、最近验证、构建链、运行时补丁、坑、待办 |
| `CHANGELOG.md` | 逐版本逐 build 的改动记录（1.3.2 → 1.8.0 最完整） |
| `docs/VERSION-HISTORY.md` | 1.0.0 → 1.3.1 的版本/build/网关/运行时索引 |
| `docs/ACCEPTANCE.md` | 验收清单（M1/M2、网络、本地运行时、安全边界） |
| `docs/LOCAL_RUNTIME.md` | 本机运行时、网关、模型配置、工具参数恢复 |
| `docs/TROUBLESHOOTING.md` | §15 会话连接/后台恢复、§16 安全 P0、终端背压等 |
| `docs/SKILLS.md` / `docs/PLUGIN_UI.md` / `docs/CODEGRAPH.md` | 技能、插件 UI 槽位、代码图谱 |
| `docs/SPECIAL_EDITION.md` | 特别版风险与构建（内置 Key 可提取，不要公开分发） |
| `docs/INSTALL.md` | 安装与环境配置 |

---

## 4. 工作区内的计划文件

| 文件 | 内容 |
|---|---|
| `.zcode/plans/plan-sess_3708ae3b-...md` | 最初的 M1 计划：远程 DSH Host + Flutter 原生 UI + 局域网网关；后来项目转向「本机运行时」 |
| `.zcode/plans/plan-sess_97f2a035-...md` | 从 M1 到本机运行时的过渡计划 |
| `.zcode/plans/plan-sess_7978070a-...md` | 插件系统整体优化计划（保护、来源策略、操作恢复、分组） |

这些计划保留「当时的决策上下文」，适合做项目演进的证据；**不要把它们当作当前状态**。

---

## 5. GitHub 发布说明

- 新仓库：`hbgdjb/makery`，先 Private 核对，再按需要转 Public。
- 内容：App 源码（`app/`、`plugin/`、`packages/`、`protocol/`、`tools/`、`docs/`）+ `research/` 档案。
- 不进仓库：`.secrets/`、`.device*.json`、`dist/`、`app/build/`、`node_modules/`、`app/android/app/src/main/assets/dsh-runtime.zip`、`jniLibs/*.so`、`abi/*.zip`、原始会话导出。
- 构建所需的大二进制（runtime zip、libnode/toolchain、CodeGraph 资产）从 Release 或本地 `dist/` 补齐；README 会写明。
- 公开前检查：许可证、第三方 notices、审计报告状态、截图/日志是否含 Key/IP/设备信息。

---

## 6. 引用约定

1. **版本四元组**：引用功能时尽量写全 `app / build / gateway / runtime`，避免只写「最新版」。
2. **真机状态**：截至 2026-12-01，绝大多数验证在 x64 `zcode_test`（API 35）完成；arm64 真机（vivo）仍待验。介绍时不要写「已全机型验证」。
3. **特别版**：最新停在 `1.5.1 / build 2026112405 / gateway 0.1.46 / runtime android-74`；内置 Key 可提取，只能自用/小范围，不要公开分发。
4. **上游关系**：MAKERY 使用 DSH `0.2.2-rc.1` 内核并做了移动端改造，但不是 DeepSeek 官方移动端；对外介绍时用「基于 DSH 内核深度改造」而不是「官方版」。
5. **安全状态**：1.7.1 已修 P0；P1/P2 未完成，不能宣称「生产就绪」。
6. **会话引用**：会话 id 与日期见 [MAKERY 会话编年](session-chronicle.md)；需要逐字证据时到 `.tmp/session-digests*/` 查原始导出（临时文件，不作为交付物）。
7. **更新方式**：每次新增会话或版本，先更新 `session-chronicle.md` 的表格，再在 `project-introduction.md` 的「发展历程」补一行；专题文档只在结论变化时改。
