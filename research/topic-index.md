# MAKERY Engineering Documentation Index

> 更新日期：2026-12-01
> 用途：按问题定位 MAKERY 的工程文档、技术专题与安全审计。
> 当前基线：App `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `android-96`。

## 1. 按主题选择文档

| 主题 | 文档 |
|---|---|
| 项目定位、能力、架构、设计与版本历程 | [Project Introduction](project-introduction.md) |
| 1.3.0 → 1.8.0 版本更新摘要 | [Release Notes](release-notes-1.3.0-1.8.0.md) |
| 会话工作区、置顶归档与 HTML 预览 | [Session Management & HTML Preview](case-studies/session-management-and-html-preview.md) |
| 官方实验性 bundle 在 Android 上的能力边界 | [Experimental Plugins on Android](case-studies/experimental-plugins-android.md) |
| 学习模式的架构与 1.4.0–1.4.4 演进 | [Study Mode](case-studies/study-mode.md) |
| 会话生命周期故障的根因与 1.4.5 修复 | [Session Necrosis](case-studies/session-necrosis.md) |
| ZCode Agent 机制分析与可借鉴项 | [ZCode Agent System](case-studies/zcode-agent-system.md) |
| Android 本地 Agent 后台冻结机制与方案 | [Android Local Agent Freeze](case-studies/android-local-agent-freeze.md) |
| 2026-11-30 安全审计与 1.7.1 P0 修复 | [Agent Security Audit](security/agent-audit-20261130/report.md) |
| 最新版本、产物哈希、构建链、待办 | 根目录 `PROJECT-STATE.md` |
| 逐版本构建记录 | 根目录 `CHANGELOG.md` |
| 1.0.0–1.3.1 版本索引 | `docs/VERSION-HISTORY.md` |
| 名称、字体、图标与黑白 UI | [Project Introduction](project-introduction.md) §4 + `design/` |

## 2. 技术专题

### 2.1 Session Management & HTML Preview

- **问题**：Android 客户端为什么无法按工作区分组、置顶/归档/重命名会话；HTML 文件为什么只显示源码。
- **结论**：DSH Host 具备 `workspaceRegistry` 的置顶/归档/分组能力，但手机网关仅暴露少量会话 RPC；HTML 在客户端被归入纯文本分支。问题属于能力未接线，而非权限或配置。
- **落地**：App `1.3.4` / build `2026112007` / gateway `0.1.37` / runtime `android-64`。会话按 Host workspace 分组，支持置顶、归档、重命名、分叉与复制 Session ID；新增原生 `HtmlPreviewActivity`，以工作区路径拦截、CSP、禁用 file/content 访问的方式渲染相对 CSS/JS/图片，外链交给系统浏览器。
- **边界**：DSH `0.2.2-rc.1` 无删除会话 API，产品以归档替代；删除工作区仅移除记录，不删除目录或会话。

### 2.2 Experimental Plugins on Android

- **问题**：Android 本地 profile 默认挂载的 8 个官方实验 bundle 是否生效；哪些能力需要原生适配。
- **结论**：8 个 bundle 均可加载。纯服务端/Agent 工具/权限行为有 6 个可用；带界面的官方客户端模块均声明 `platform: "web"`，Flutter 原生界面不渲染；forge 的 GitHub PR/评审依赖 `gh`，Android 运行时缺少 `gh`、`curl`、`jq`。
- **建议**：按“能力探测 → 原生入口 → 深度面板”推进；优先会话搜索、权限面板 `auto`、思考翻译、团队/工作树；GitHub 接入优先 REST token，不打包 `gh`。
- **边界**：调研基线为 1.3.3 / gateway 0.1.35 / runtime android-62；1.6–1.8 未逐项复验。

### 2.3 Study Mode

- **问题**：如何实现“学习者作答后检验理解、确认掌握后结束”的会话模式，而不是新增 Agent 预设。
- **结论**：以 DSH `plan-mode` 为参照实现 per-session mode：`study` projection 持久化 `active/phase/pendingQuestion/attempts/lastVerdict`；`study:policy` section 仅在激活时注入；`study_report`、`study_ask`、`study_judge` 三个工具；`/study` 命令与 `study.capabilities/state/setMode` RPC；客户端渲染评分、问题、判定三类原生卡片。
- **版本**：1.4.0 模式与多图答卷；1.4.1 图片缩略图；1.4.2 轮次级硬门控；1.4.3 课程工作区与课程 rubric；1.4.4 移除硬门控，改为模型判断何时检验。
- **边界**：最新实现为 1.4.4 / gateway 0.1.44 / runtime android-71；arm64 真机未验收。

### 2.4 Session Necrosis

- **问题**：退出后换模型、后台冻结、划掉后台导致旧会话不可继续；此前的连接层修复无效。
- **结论**：五个独立缺口叠加：会话级 `modelSelection` 持久化、冻结宿主假 `RUNNING`、WebSocket 无应用层心跳、非聊天页无运行时监管、升级静默保留旧网关/接管孤儿宿主。
- **修复**：1.4.5 / build `2026112302` / gateway `0.1.45` / runtime `android-73`。网关执行会话模型迁移；客户端增加 45 秒入站帧判定、回前台 `sys.ping`、新连接强制重订阅；Kotlin 以 loopback TLS 握手探活并重建宿主；本机模式增加 15 秒全局监管；升级前清理孤儿宿主并覆盖旧网关。
- **验证**：x64 `zcode_test` 验证换模型迁移、`kill -9` 约 15 秒自愈、`SIGSTOP` 首页约 105 秒/聊天页回前台约 7 秒恢复、`am force-stop` 后继续会话。
- **边界**：arm64 真机未验收；`SESSION_BUSY` 未构造真实写锁场景。

### 2.5 ZCode Agent System

- **问题**：ZCode 的 Agent 系统在模型体验、上下文经济与编排层有哪些可借鉴机制。
- **结论**：差异集中在三处：分层 system prompt 与 42 类运行时 reminder；deferred tools + microcompact + auto-compact；Explore/general-purpose 子代理、会话即工具与类型化工作流。DSH 的平台化能力（Cordis、prompt 注册表、持久化/OTel、执行器语义）仍是其优势。
- **落地（1.6.1）**：P0 工具文案与压缩检查点（build 2026112606 / android-81）；P1 20 个低频工具 `deferLoading` + `tool_search`/`tool_call`（build 2026112607–2609 / android-82–84）；P2 7 个 `session_*` 工具（build 2026112610–2611 / android-85–86）。请求工具 schema 从 44 个降至 24 个，约减少 4,666 token/请求。
- **边界**：ZCode 为闭源压缩包，偏移级证据存在推断成分；本机桌面 DSH 受 `dsh-purge` 补丁影响，移动端 runtime 未受污染。

### 2.6 Android Local Agent Freeze

- **问题**：本地 Agent/端侧推理在 Android 切后台后为何被冻结或终止；可用的合规、ADB、root 与 OEM 方案。
- **结论**：Android 后台限制由多套机制叠加：Cached Apps Freezer、Phantom Process Killer、Doze/Light Doze、App Standby Buckets、前台服务新规、OEM 省电与 App Hibernation。前台服务不是免死金牌；Android 15 对 dataSync/mediaProcessing 设有 24 小时累计上限。
- **路线**：官方合规（正确 `foregroundServiceType`、WorkManager expedited、电池白名单）；免 root ADB/device_config；root/Magisk；OEM 设置引导；架构级中断恢复（独立进程、检查点、闲置卸载、任务拆分）。
- **用途**：解释 MAKERY 的宿主所有权、尝试缓存、前台服务与中断恢复设计；说明应用侧无法单方面消除冻结。
- **边界**：整理于 2026-11-30，信息以 GitHub 仓库/Issue 为主；具体命令与系统上限需按 ROM/Android 版本复核。

### 2.7 Agent Security Audit

- **对象**：build `2026112908`（App 1.7.0 / runtime android-89 / gateway 0.1.49）。
- **性质**：只读源码/配置静态审计，不是渗透测试；Critical 为静态可达路径，未执行真实攻击。
- **两个 Critical**：Android 非完全访问模式缺少文件系统隔离，`bash` 可绕过只读/工作区边界；模型 API Key 位于 Agent 可读路径，`web_fetch` 可无审批外发。
- **P0 修复**：1.7.1 / build `2026113009` / gateway `0.1.50` / runtime android-92：非完全模式 `bash` fail-closed；Key 改 Android Keystore AES-256-GCM；`read`/`glob`/`grep` 增加凭据路径 denylist；`web_fetch` 审批、查询串脱敏、拒绝 loopback/private/link-local；权限文案改为真实语义；修复审批栏不显示。
- **未完成（P1/P2）**：运行期总预算、子会话权限继承、独立 runtime 进程与 turn 续跑、插件/扩展隔离。
- **状态**：见 [`security/agent-audit-20261130/STATUS.md`](security/agent-audit-20261130/STATUS.md)。

## 3. 设计资料

| 资料 | 位置 | 说明 |
|---|---|---|
| Allo 混排样张 | `design/Allo混排样张.html`、`.png` | Allo ROND 100 与中文混排 |
| 圆角字体对比 | `design/圆角字体对比.html`、`.png` | Allo / 寒蝉 / Figtree / Nunito / Quicksand / Rubik |
| 字体与许可 | `design/assets/` | 字体文件、OFL 许可与 `NOTICE.md` |

名称规范：
- 产品名 **MAKERY**，副标“你的手机 Agent 创作间”；启动器 `MAKERY` / `MAKERY 特别版`。
- 英文字标 Allo ROND 100，wght 500–600，tracking -2%；中文回退寒蝉全圆体 v3.0。
- 图标为环+核：108dp 画布，环外径 62dp、线宽 4.4dp、核 22dp、单个 32° 缺口位于右上 45°；黑白双色，无灰阶。
- 小尺寸使用断环+实心核；≥96px 使用粒子标；24px 通知图标单独加粗、无缺口。

## 4. 仓库权威文档

| 文档 | 作用 |
|---|---|
| `PROJECT-STATE.md` | 当前产物、哈希、验证记录、构建链、运行时补丁、待办 |
| `CHANGELOG.md` | 逐版本、逐 build 的变更记录（1.3.2–1.8.0） |
| `docs/VERSION-HISTORY.md` | 1.0.0–1.3.1 版本、构建、网关与运行时索引 |
| `docs/ACCEPTANCE.md` | 验收清单 |
| `docs/LOCAL_RUNTIME.md` | 本机运行时、网关、模型配置、工具参数恢复 |
| `docs/TROUBLESHOOTING.md` | 会话连接、后台恢复、安全 P0、终端背压 |
| `docs/SKILLS.md`、`docs/PLUGIN_UI.md`、`docs/CODEGRAPH.md` | 技能、插件 UI 槽位、代码图谱 |
| `docs/SPECIAL_EDITION.md` | 特别版构建与风险 |
| `SECURITY.md` | 安全状态、使用建议与漏洞报告方式 |

## 5. 引用与发布约定

1. **版本四元组**：功能引用统一写 `app / build / gateway / runtime`。
2. **验证范围**：截至 2026-12-01，绝大多数验证在 x64 `zcode_test`（API 35）完成；arm64 真机（vivo）未系统验收，不应表述为“全机型验证”。
3. **特别版**：最新为 `1.5.1 / build 2026112405 / gateway 0.1.46 / runtime android-74`；内置 Key 可提取，仅限自用/小范围分发。
4. **上游关系**：MAKERY 使用 DSH `0.2.2-rc.1` 内核并进行移动端改造，不是 DeepSeek 官方产品；对外表述应为“基于 DSH 内核深度改造”。
5. **安全表述**：1.7.1 已修复审计 P0；P1/P2 未完成，不应表述为“生产就绪”。
6. **更新方式**：版本变更时同步 `CHANGELOG.md`、`PROJECT-STATE.md` 与 `project-introduction.md` 的版本/历程；专题文档仅在结论变化时修改。
