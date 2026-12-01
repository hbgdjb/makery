# MAKERY 会话编年（2026-11-09 → 2026-12-01）

> 范围：ZCode「研究」项目下 29 条会话（28 条历史 + 本整理会话）。
> 方法：读取会话库中的用户真实发言与助手可见文本；工具调用细节、截图与终端输出不在纪要内；版本/哈希以会话原文为准，无法确认处标注「未确认」。
> 排序：按会话开始时间；多条会话曾并行，时间有重叠。
> 标记：★ MAKERY 主线；○ 专题/可行性研究；△ 与 MAKERY 无关的环境/工具调研。
> 未单列：1 条 Selection side chat（`sess_23b0b61d`，父会话 97f）与 17 条子代理会话；它们是主线会话的派生上下文，需要时从父会话追溯。

## 索引

| # | 开始 | 会话 | 标记 | 一句话结果 |
|---:|---|---|---|---|
| 1 | 11-09 | [先列计划再开工](#1-先列计划再开工) | ★ | M1 远程闭环：配对、会话流、审批、文件、终端全部跑通 |
| 2 | 11-10 | [继续 M1 实施计划并复述进度](#2-继续-m1-实施计划并复述进度) | ★ | 从远程客户端转向单 APK 本机运行时；UI 黑白化、流式治理、L4 |
| 3 | 11-11 | [安装 MotionHarness CLI](#3-安装-motionharness-cli) | △ | 便携 Node 22 + Chrome for Testing 装好动画 CLI |
| 4 | 11-13 | [智能手表手环远控 dsh 可行性](#4-智能手表手环远控-dsh-可行性) | ○ | 拆成「通知动作 → 手表 App → 独立直连」三档 |
| 5 | 11-14 | [分析并部署 RoutineMiku/apkstart](#5-分析并部署-routinemikuapkstart) | △ | WSA 替代品尽调：形态好、成熟度与安全不足 |
| 6 | 11-17 | [改进安卓 agent 软件项目](#6-改进安卓-agent-软件项目) | ★ | 多卷工作区、插件中心 P2、特别版三线落地 |
| 7 | 11-18 | [依据文件改进工程的主要测试版](#7-依据文件改进工程的主要测试版) | ★ | steer/queue 状态机、来源过滤、`version.json` 版本体系 |
| 8 | 11-18 | [vivo办公套件新源码包查收](#8-vivo办公套件新源码包查收) | ★ | 选择性移植 Git/LibreOffice/Vision/文件链接，修上游两个 bug |
| 9 | 11-18 | [检查 MD 文件事项完成情况](#9-检查-md-文件事项完成情况) | ★ | 10 项里 0 项完成；顺手揪出「重新订阅」是空操作 |
| 10 | 11-18 | [检查插件系统内核与外部插件](#10-检查插件系统内核与外部插件) | ★ | gateway 钉成不可停用；插件中心重构 + CHANGELOG |
| 11 | 11-19 | [根据计划改进项目](#11-根据计划改进项目) | ★ | 技能管理、默认索引、插件 UI 槽位探测 |
| 12 | 11-19 | [查看并改进现有内容](#12-查看并改进现有内容) | ★ | 插件移动端表面 `main/sessionView/rightTab` 接线 |
| 13 | 11-19 | [评估 MD 内容集成项目可行性](#13-评估-md-内容集成项目可行性) | ★ | CodeGraph 1.3.0 + 会话性能卡片 1.3.1 |
| 14 | 11-20 | [对项目改进](#14-对项目改进) | ★ | 宿主所有权 1.3.2、派生副本 1.3.3、实验插件调研 |
| 15 | 11-20 | [只读确认计划与待改进操作](#15-只读确认计划与待改进操作) | ★ | 模型配置热应用、Key 分槽、15→51 预设 |
| 16 | 11-20 | [在 GitHub 搜索开源字体 Allo](#16-在-github-搜索开源字体-allo) | ★ | Allo ROND 100 + 寒蝉全圆体全 App 迁移 |
| 17 | 11-20 | [排查安卓 Agent 会话管理与网页预览缺失](#17-排查安卓-agent-会话管理与网页预览缺失) | ★ | 1.3.4 工作区/置顶归档 + 原生 HTML 预览 |
| 18 | 11-20 | [改名与 Logo 图标设计建议](#18-改名与-logo-图标设计建议) | ○ | 品牌规范：DSHM、环+核、Allo 字标（部分落地） |
| 19 | 11-21 | [分析 GPT 学习模式截图与架构](#19-分析-gpt-学习模式截图与架构) | ★ | 学习模式 1.4.0→1.4.4，从硬门控改为 AI 判断 |
| 20 | 11-23 | [排查并修复会话坏死问题](#20-排查并修复会话坏死问题) | ★ | 1.4.5 五缺口修复；特别版可选本地模型 |
| 21 | 11-25 | [排查内置本地模型模块缺陷](#21-排查内置本地模型模块缺陷) | ★ | 1.6.0 本地纯聊天、Team Lead 抑制、chips 单行 |
| 22 | 11-25 | [规划设置用量面板](#22-规划设置用量面板) | ★ | 1.6.1 跨会话 token 面板 + 222 模型价格目录 |
| 23 | 11-26 | [调研 ZCode Agent 系统相对 DSH 的优势](#23-调研-zcode-agent-系统相对-dsh-的优势) | ★ | P0/P1/P2 落地，1.6.1 最终 build 2611 |
| 24 | 11-27 | [整理工作区全部会话内容](#24-整理工作区全部会话内容) | ○ | 产出 MAKERY 档案；准备 GitHub 私有仓库 |
| 25 | 11-28 | [项目加装 KaTeX 数学公式显示](#25-项目加装-katex-数学公式显示) | ★ | 1.7.0 KaTeX、退出码 75、流式修复、attempt cache、安全审计与 1.7.1 P0 |
| 26 | 11-30 | [检查项目占用 G 盘空间](#26-检查项目占用-g-盘空间) | ○ | 清理约 49G，dist 只留当前产物 |
| 27 | 11-30 | [第 15 条待修与整体优化](#27-第-15-条待修与整体优化) | ★ | 1.7.2/1.7.3/1.7.4：稳定性、流式、长消息、天翼AI |
| 28 | 12-01 | [排查模型供应商密钥保存失效问题](#28-排查模型供应商密钥保存失效问题) | ★ | 1.7.4 Key 修复 + MAKERY 1.8.0 更名 |
| 29 | 12-01 | [密钥排查副本（已归档）](#29-密钥排查副本已归档) | ○ | 同题单轮只读排查，结论合并到 28 |

---

## 一、起点：从远程 M1/M2 到本机运行时（11-09 → 11-14）

### 1. 先列计划再开工

- **日期 / 规模**：2026-11-09 22:28 → 11-10 15:14；7 条用户消息。
- **用户目标**：只说「先列计划再开工」，用「先停下 / 继续 / 做下一步」控制节奏；第 5–7 条重复反馈「界面不喜欢，不够简洁」。
- **落地**：`@local/dsh-mobile-gateway` 初版——TLS 自签 + WSS（9450）、6 位配对码、设备令牌、mDNS、配对面板、会话 list/page/follow、流式事件归一化、审批桥、审计、viewer/operator 分级。M1 七条验收通过；M2 完成文件互传、远程终端（白名单 + 二次确认 + 审计）、任务通知、多端审批同步。工程从中文路径迁到 `repository root`，工作区用 junction。
- **关键决策**：
  1. 隔离 `mobiletest` profile + 双端口（3082/9450），不污染日常 desktop；
  2. 自签 TLS + 指纹 pin + 每设备 token + 权限分级；
  3. 审批条挂 `MaterialApp.builder`，任意路由都浮在最上层；
  4. 终端按真实 Host `controller.terminal().attach()` 重写，不自造接口；
  5. 前台服务 + 常驻通知作为安卓长连接保活基础。
- **验证**：插件单测 5/5→8/8、Flutter 3/3、analyze 0；模拟器 + 真机 e2e：配对、真实会话、流式、审批拒绝回传、文件 21,441 B 下载、`terminal.create` 跑 `pwd`、附件上传后模型回复 `hello-from-emulator`。
- **遗留**：「允许一次」审批未做自动化回归；二维码扫描未在模拟器相机实测；构建依赖本机镜像/缓存。
- **素材**：从零把 DSH 手机远控的 M1/M2 闭环跑通，全部有 e2e 证据。

### 2. 继续 M1 实施计划并复述进度

- **日期 / 规模**：2026-11-10 14:03 → 11-17 21:37；76 条用户消息，是跨度最长的一份。
- **用户目标**：先读上一轮计划、复述进度再开工；随后连续推动 UI 重做（Kimi/GLM 黑白、首页不要任务列表、DSHM 粒子字标、MiMo 首页效果），并追问「为什么不独立版本」「社区插件兼容」「完整的运行时一个都不能少」「为什么在 DSH 里又套一层 DSH」。
- **落地**：
  - **UI**：少层级、大留白、胶囊输入；彻底黑白化；首页移除任务列表；DSHM 约 1.5k 粒子字标（入场聚合、指针旋涡/回弹）；工具/思考单行；过程面板自动收起；修掉底部弹层灰色横条。
  - **本机运行时**：先在 x86_64 模拟器用 Termux Node 26 + 解包 DSH runtime 做 spike，再产品化为 APK 内 `libnode.so`（Node 24.22.2）+ DSH `0.2.2-rc.1` 原内核；自动配对；bash 5.3、git 2.56.0、rg 15.2.0、Python 3.14.10、pnpm 11.28.5；node-pty 用 NDK 编译、sharp/LibreOffice WASM 跑通 docx→PDF；vivo 真机跑通 Host。
  - **网络**：CIDR 白名单（含 Tailscale/CGNAT、IPv6 ULA）、多地址 failover；随后按用户要求关闭远控（`remoteEnabled=false`），代码保留。
  - **流式**：网关每会话 40ms 合并（修复 `frame.index===0` 被 `||` 当假值）；App 独立 `ValueNotifier` + 滚动节流 + typewriter；真机 400 词长回复 `gfxinfo` 0 janky，约 8.5fps→34fps。
  - **能力**：8 个官方实验 bundle、模型选择/effort、语音输入、用量卡、四种权限模式、四种 Agent 预设、原生插件开关、附件 fsync/hardlink 兼容、`read_image` EACCES、问题卡、`web_search` Key、Key 分槽、`models.configure` 免重启、模型自动探测。
  - **L4**：pi-ai 流式参数修复 + `ToolArgumentRepair`（坏参数 `{}` 占位、同 step 重发、每 turn 2 次）+ App L1/L2/L3。
- **关键决策**：不自研 Agent，嵌入原内核；放弃 proot，用 WASM 补原生模块；本地优先、远控可选；流式双端治理；模型配置动态应用；原生入口优先于 WebView。
- **验证**：Flutter 3→9/9、网关 9→20/20、L4 11/11；模拟器真实模型长回复、工具、附件、问题卡、模型切换；vivo 真机 Host/工具链/流畅度。
- **遗留**：arm64 包多因手机不在 adb 列表未装；真实供应商 Key 端到端未跑；vivo 后台冻结仍需用户设置；release 仍 debug 签名、Key 未进 Keystore；本地模型引擎仍是 stub。
- **素材**：一个 APK 里装下真实 DSH 0.2.2 内核、Node 24 与完整工具链，手机离线自成 Host，远控只是可开关的一项能力。

### 3. 安装 MotionHarness CLI

- **日期 / 规模**：2026-11-11 12:02–12:16；1 条用户消息；与 DSHM 无关。
- **目标**：安装 `@motionharness/cli`，跑 `mh doctor`，读 `mh skill`，为后续动画工程做准备。
- **落地**：CLI 要求 Node ≥22.15，系统是 20.18.1；未升级系统 Node，另装便携 Node 22.23.4，把 `mh` 启动壳放到 `.local\bin`；装便携 Chrome for Testing 157 并设 `MH_BROWSER_PATH`；`mh doctor`、`mh new`、`mh preview`、`mh render` 全链路跑通。
- **决策**：不动系统 Node；shell 启动壳隔离环境；浏览器独立安装；daemon 重启才读新环境变量；交付前 `preview --file` 复核成片。
- **遗留**：真实需求工程未开始；`buildValidated=false` 只做声明级校验。
- **素材**：用便携 Node 22 + Chrome for Testing 把动画 CLI 隔离装好，不改系统环境。

### 4. 智能手表手环远控 dsh 可行性

- **日期 / 规模**：2026-11-13 15:27–15:31；1 条用户消息；纯设计分析。
- **目标**：探讨手表/手环远控 DSH 的可能性。
- **结论**：可行，但拆成「看提醒 / 批审批 / 完整对话」三件事；手表前两件现实，完整对话体验差；手环基本只能看提醒。路线四档：档 0 手机通知加 action（1–2 天，所有能镜像通知的手表可用）；档 1 Wear OS 伴随 App（1–2 周）；档 2 手表直连 gateway（3–4 周起）；档 3 手环专有平台（每平台 2–4 周）。
- **关键决策**：主线选手机中转，不选手表直连（本机 gateway 只绑 `127.0.0.1:9450`，手表连不到）；审批只给「允许一次」+ 二次确认；手腕交互做减法；不复用 Flutter（Wear OS 无官方支持）。
- **遗留**：国行 Wear OS 的 GMS/Data Layer 未知；审批 60 秒超时、通知 action、`approval.pending`、紧凑状态接口均未实现。
- **素材**：先让通知长出批准/拒绝按钮，再谈手表 App，最后才考虑脱离手机。

### 5. 分析并部署 RoutineMiku/apkstart

- **日期 / 规模**：2026-11-14 14:22–14:41；2 条用户消息；第三方项目尽调。
- **目标**：判断 `RoutineMiku/apkstart` 是什么、是否值得替代 MuMu、本机是否装上。
- **结论**：Windows 安卓应用运行器，类似 WSA 替代品；Electron + adb + Android Emulator + Android 14 x86_64 镜像；双击 APK 建独立窗口、共享目录、开机自启；MIT，2026-10-29 创建，两周 1.9k star。本机核查**没有落地痕迹**；issue #2 的 4 项 P0 至少 3 项仍在（包名未校验导致路径写入、416 当完成、无 SHA-256 校验）。与 MuMu 对比：普通 App/桌面图标/独立窗口选 ApkStart；手游/多开/按键映射/长期稳定选 MuMu。C 盘仅剩 17.7 GB，完整版首次约 20 GB，应便携版装 D/E 盘。
- **决策**：不在本机安装；若试用只装可信 APK、不放敏感文件进共享目录；不卸载 MuMu；测试隔离。
- **素材**：一次对 WSA 替代方案的尽调：形态胜、成熟度输。

---

## 二、工程化：1.1.0（11-17 → 11-19）

### 6. 改进安卓 agent 软件项目

- **日期 / 规模**：2026-11-17 21:39 → 11-18 17:52；20 条用户消息。
- **目标**：按既有计划改进工程；追问 U 盘算不算外部存储；要求做「特别版」：只改模型设置页、固定供应商与部分模型、内置 Key 给别人用；模型范围从四款收缩为 DeepSeek V4.1 Flash，再新增 Agnes `agnes-3.0-flash`。
- **落地**：
  - **多卷工作区**：`StorageVolumes.kt` 枚举主卷/可移除卷，`workspaceInfo.volumes`，新建工作区可选 SD/U 盘；旧 JSON 无 `volumeId` 可解析；不新增存储权限。
  - **插件中心 P2**：确认 DSH 自带 `pluginManager`/`pluginMarket`；网关 0.1.22 新增 `plugins.*` 全套 RPC；`PluginBridge` 状态机 + `plugin.operation` 事件；Host 入口改 `dsh/lib/bin.js`；runtime android-47。
  - **特别版**：独立包名 `com.dshmobile.dsh_mobile.special`，构建期从 `.secrets` 注入 Key；固定 Open Design `deepseek-v4.1-flash` + Agnes `agnes-3.0-flash`；最终收口到 1.1.0 / build 2026111801 / gateway 0.1.25 / android-50（见 `VERSION-HISTORY`）。
- **关键决策**：只用应用专属目录，不申请 All files/SAF；`volumeId` 可选、零迁移；创建失败不回退；插件复用 DSH 原生 API；特别版构建期注入 Key、模型页只读。
- **验证**：analyze 0、Flutter 32→52/52、网关 20→30/30；x64 模拟器模型页仅四模型、GLM 5.3 Flash 返回 `OK`、重启保留；Agnes `/models` 确认 ID、`max_tokens=65536` 返回 200。
- **遗留**：真机 SD/U 盘与拔插卡未验；插件中心 UI 未真机验收；两版不能同时运行（同占 3080/9450/9451）；APK 内 Key 可提取。
- **素材**：同一套 Flutter 代码既能产完整正式版，也能构建期裁剪出只含两个模型的特别版，两包共存、数据隔离。

### 7. 依据文件改进工程的主要测试版

- **日期 / 规模**：2026-11-18 14:59–19:43；5 条用户消息。
- **目标**：按文档改进主测试版；追问「为什么每次说话都带灰底信息」；要求设计版本号方案。
- **落地**：
  - **steer/queue**：确认 DSH `sessionController.prompt` 原生支持 `mode: 'steer'|'queue'`；网关 0.1.23 加 `delivery`/`requestId`，运行中默认 steer、空闲 queue，仅上游明确拒绝时回退；App 用 `PendingPrompt` 显示发送中/已插入/已排队/已发送/失败/状态未知。
  - **灰底过滤**：根因是把过滤改成合成来源黑名单，`time-context`/`model-selection` 漏进聊天；改为严格白名单并记日志，网关 0.1.25。
  - **版本体系**：根 `version.json` 单一版本源（app 1.1.0 / build 2026111801 / gateway 0.1.25 / android-50）；`tools/version.py` 提供 check/next/bump/stamp；构建号 `YYYYMMDDnn` 直接作 versionCode；`dist/manifest.json`、`SHA256SUMS`、旧包进 `dist/archive`。
- **关键决策**：按 `requestId` 对账而非文本去重；严格白名单优于补黑名单；语义版本与日期构建号双轨；关于页显示全链路版本。
- **验证**：Flutter 61→65/65、网关 34/34、L4 11/11；x64 真实模型执行中插话显示「已插入，等待下一步生效」，下一步执行 `echo STEER_OK`；版本页显示 1.1.0 (2026111801)、网关 0.1.25、android-50。
- **遗留**：模拟器上整行胶囊点击无响应，「排队」切换未实机点按。
- **素材**：把「引导消息到底有没有插进去」从玄学变成可对账的状态机，`requestId` 贯穿网关、DSH 内核与手机端待处理区。

### 8. vivo办公套件新源码包查收

- **日期 / 规模**：2026-11-18 19:59–22:12；5 条用户消息。
- **目标**：查收新源码包；反馈图片识别不可用（后自查是没开「图片输入」）；要求视觉能力自动开启、文件链接可点开；要求先用模拟器。
- **落地**：
  - 包基线 android-48 / gateway 0.1.23，落后本机 0.1.25/android-50，故**选择性移植**而非整包覆盖。
  - 修正包内两个真实 bug：git helper 全量软链会报 `cannot handle remote-https as a builtin`，改为仅同尺寸多调用副本链 `libgit.so`、真实 helper 保留字节并补执行位；`BASH_ENV` 对 `bash -c` 无效，改为 `files/dsh/bin` 写 `dsh`/`dsoffice` PATH shim。
  - 包内误带 `tools/.device-p2.json`（配对 token）与 `local.properties`，修 `package_source.py` 排除规则并建议轮换令牌。
  - **Vision 默认开启**：旧配置无 `vision` 字段按开启，只有显式 `vision:false` 才走文本；Flutter/Native/RuntimeChannel/网关四层一致。
  - **文件链接**：`MarkdownBody` 加 `onTapLink`；`file_links.dart` 解析 `dsh-resource://`、`sandbox:`、`file://`、工作区相对路径；文本/图片底部预览。
- **验证**：Flutter 65→72/72、网关 34/34、analyze 0；模拟器 android-52、网关 0.1.26；`git ls-remote` 返回 HEAD；`dsh --version` 0.2.2-rc.1；`dsoffice` docx→PDF 244 KB（wasm）；`hello.md` 显示 `FILE_PREVIEW_OK`。
- **遗留**：真机 Git clone/push、Office 中文字体、Vision 真实模型、`web_search` 未验。
- **素材**：源码包不是拿来覆盖的，而是拿来取件的；移植的同时修了上游两个 bug。

### 9. 检查 MD 文件事项完成情况

- **日期 / 规模**：2026-11-18 21:31 → 11-19 21:25；4 条用户消息。
- **目标**：只读核对 MD 里的事项做了没有；随后开工；指出权限四项中计划模式应独立；顺带编译特别版。
- **结论**：10 个修复项 **0 个完整落地**、2 个部分覆盖；额外发现「重新订阅」是空操作（`force:false` + 服务端复用已有订阅），真正重建入口是「刷新会话」。
- **落地**：
  - 网关 0.1.31：`FollowHandle` 增 `ready`/`isActive`；`session.follow` 等首帧、15s 超时；冷读失败按可重试性重试 3 次指数退避；错误分类 `SESSION_CORRUPT/BUSY/NOT_FOUND/INCOMPATIBLE/UPSTREAM`；per-session 锁、`session.history`、`host.flush`。
  - App：20s 看门狗、错误条展开/复制、按错误码显示重试且 `force:true`、失败降级只读、加载失败禁用发送；Runtime 停止等待 4→10s。
  - 权限拆分：面板只留「变更前确认/自主模式/完全访问」，计划模式为独立开关，chip 显示「自主模式 · 计划」；网关 0.1.32 / android-58。
  - 特别版同 build 2026111908（Open Design + Agnes）。
- **验证**：网关 75/75、Flutter 90/90；手工破坏会话日志后 3 秒内显示完整 `SESSION_CORRUPT`，可展开/复制；权限面板三级 + 独立计划开关截图验证。
- **遗留**：文档 P2（core 容错/repair、`SESSION_HEADER_LOST`、`session.repair`）未做；同 build 1908 源码包出现两个 SHA，未确认哪个为准。
- **素材**：用户一句「我记不到做没做」，换来一次逐行核对——10 项里 0 项完成，还揪出「重新订阅」是空操作。

### 10. 检查插件系统内核与外部插件

- **日期 / 规模**：2026-11-18 21:58 → 11-19 09:52；6 条用户消息。
- **目标**：只读检查插件系统，分内核/外部列一张表；要求整体优化、先列计划；根目录新增版本更迭 MD。
- **结论**：内核 211 行插件声明、208 个唯一模块；local profile 实际激活 11 个 bundle；外部仅 gateway 0.1.27。六项问题：分组不严格、gateway 可被自停用（高危）、产物版本不一致、市场索引为空、Android 生态限制、鉴权面完整。5.2 在隔离 `DSH_HOME` 复现：gateway `removable=true`，`setPluginEnabled(false)` 真的把 9450 关掉。
- **落地**：A+B 双保险——把 gateway 写入 DSH `PROTECTED_PLUGINS`（`tools/patch_official_bundles.py`，`--check/--apply/--revert`），网关侧拒绝停用/卸载；gateway 0.1.28、runtime android-54；Flutter 插件中心重构（内核/手机连接/已安装/官方可选/其他、内核只读折叠、停用二次确认、卸载输包名、友好错误、操作恢复、索引竞态修复）；根目录 `CHANGELOG.md` 回填并纳入 `version.py check`。
- **关键决策**：内核层保护而非只挡 UI；网关侧第二道防御；安装默认只允许已配置索引 registry；操作串行 + 15 分钟超时 + `lastOperation` 持久化；`plugins.list` 默认剥离 base64 图标。
- **验证**：保护检查 5/5 PASS；网关 53/53、Flutter 83/83、analyze 0、version check OK；APK 内确认 0.1.28/保护 marker/L4 marker。
- **遗留**：无 adb 设备，未做模拟器/真机安装验证；特别版仍 1801/0.1.25；真实 HTTPS 索引、pnpm wrapper、安装后重启重连未验。
- **素材**：插件中心最危险的一键不是装错插件，而是把手机自己的网关关掉——这次直接从内核层钉成不可停用。

### 11. 根据计划改进项目

- **日期 / 规模**：2026-11-19 09:19–12:18；2 条用户消息。
- **目标**：按计划改进；补充 `dsh-plugin-catalog` 索引 URL；追问「创造模式做的插件 UI 有没有专门地方展示」。
- **落地**：
  - **技能管理**：探测确认 `skill-filesystem` 默认扫描 `$DSH_HOME/skills`，无需新增实例或改 profile；网关 0.1.29 新增 `skills.list/read/save/delete/setEnabled/install/export/validate`；校验 zip-slip、100 文件/2MB/单文件 512KB/`SKILL.md` 200KB/6 层、frontmatter；临时目录 + rename；启停 `skills/`↔`skills-off/`；内置技能删除写 tombstone；`maxFrameBytes` 1MB→4MB。
  - **App**：设置→技能列表/详情/Markdown 预览/编辑/文件预览/导入导出/启停/删除；内置 `docx-report`、`git-workflow`、`android-log-triage`。
  - **插件索引**：首次打开「发现」且无索引时写一次 `https://cdn.jsdelivr.net/npm/dsh-plugin-catalog/index.json`，删除后不自动加回。
  - **插件 UI**：普通插件自建 UI 在 DSH Web Plugins 页，槽位含 `plugins.bundle.config`、`row.config`、`item`、`detail.actions/.badge/.section`、`tab`；创造模式三个落点 `sidebar-left`/`sidebar-right`/`page`；手机端只能经 App 内 DSH WebView 查看；写入 `docs/PLUGIN_UI.md`。
- **验证**：网关 65/65、Flutter 89/89、analyze 0；x64 模拟器 3 个内置技能、导入 zip/同名覆盖/导出/预览全通过；mock 模型调用 `skill` 返回 `SKILL_TOOL_OK`。
- **遗留**：vivo 真机未装；真实模型「自然语言自动选技能」未验；P4 技能包分发/URL 安装未做。
- **素材**：技能不用再装一个插件——DSH 本来就扫 `$DSH_HOME/skills`，手机端只补一层管理与校验。

### 12. 查看并改进现有内容

- **日期 / 规模**：2026-11-19 13:06–15:50；3 条用户消息。
- **目标**：看方案并改进；明确「手机远控先不做」；继续做完。
- **落地**：先按 DSH 客户端源码核对原稿，纠正多个会直接失败的前提：`sidebar-left` 是 `sidebar.panellist` + `ctx.layout.selectPanel(id)`；`page` 是 `conversation.view`，无公开选中 tab API；`sidebar-right` 是 `sidebarRightTabs.register` + `openTab(kind)`；查询参数会被 303 跳转丢掉，改用 `#dshMobile=` fragment；网关缺 `exports["./client"]`；手机 360dp 撑不住右栏，改为平板/横屏条件项；v1 复用 `DshWebActivity`。
- **实现**：`package.json` 增 `exports["./client"]`；新增 `mobile-contributions.ts` 校验 `dsh.mobile` schemaVersion 2（main/sessionView/rightTab，禁 URL/path、保留字/重复/上限）；网关 0.1.30 新增 `plugins.mobileContributions`；App 增 Drawer「插件」分组（≤3 条 + 管理 + 全部）、`PluginPageHub`、Chat「更多」插件区、详情「移动端入口」、`DshWebActivity` 标题/徽标/外链拦截/401/403/状态轮询。
- **关键决策**：fragment 而非 query；清单 + 运行时发现双轨；`page` 放 Chat 更多（session-bound）；右栏手机降级；复用已验过 Cookie 的 `DshWebActivity`；插件只声明贡献，不做 DOM 抓取。
- **验证**：网关 70/70、Flutter 90/90、analyze 0；headless Chrome：`#dshMobile=1&kind=main&id=plugins` 渲染 Plugins 页，测试插件 main 显示「插件演示」，view 使 tab 变「对话/轨迹/演示报告」，`[data-sidebar-opener]` 隐藏；模拟器 Drawer「插件演示」+ WebView 返回键正常。
- **遗留**：Android `sessionView` 未单独复测；`rightTab` 无带 `sidebarRightTabs` 的插件做设备验证；手机远控 `panel.js` 未接线。
- **素材**：不新增一行 WebView 依赖，靠一个 `#dshMobile` 片段和一份贡献清单，把插件 Web UI 接进原生抽屉与会话菜单。

### 13. 评估 MD 内容集成项目可行性

- **日期 / 规模**：2026-11-19 20:58 → 11-20 12:43；8 条用户消息。
- **目标**：只读确认 CodeGraph 接入可行性；追问方案 A 能否关闭、设置页要不要 UI；开工；顺带特别版；清点 1.0.0 至今更新并写客观 MD；在上下文用量里显示首字用时/输出速度。
- **落地**：
  - **CodeGraph 1.3.0**：确认 CodeGraph 1.6.3 不是纯 Rust，而是 Node + JS/WASM + `node:sqlite`；裁剪包约 135 MB，APK 资产约 15.5 MB；复用 DSH Node 24.22.2 与 Termux SQLite FTS5；经 `dsh-mcp-client` 以 stdio 启动，cwd 指向无 `.codegraph/` 的空目录，使 `projectPath` 必填以服务多工作区；新增 8 个 RPC；默认关闭。
  - **特别版**：同 build 2026111910，含 codegraph.zip，默认关闭。
  - **1.3.1 会话性能**：上下文用量底部新增卡片，首 token 平均、输出速度、模型/工具/解码耗时、轮次/步骤；取自 `sessionStats` 投影，不新增 RPC，缺字段显示「—」。
- **关键决策**：不打包 glibc Node/Linux kernel；默认关闭、手动建索引；关闭分三层（全局硬关闭/单工作区软关闭/删索引与组件，默认保留索引）；不做「仅当前会话」第四种开关；强制 `CODEGRAPH_KERNEL=0`、`NO_DAEMON=1`、`NO_WATCH=1`、关遥测。
- **验证**：2 文件 init 895ms；84 文件 22.6s/DB 11.9MB；单文件增量 2.1s；MCP 工具出现并返回源码；关闭重启后工具消失、索引保留；1.3.1 mock 会话首 token 745ms、模型 1.6s、工具 566ms、解码 86ms。
- **遗留**：1k+ 文件大项目与 vivo 真机未测；自动增量未验；重建/删除 UI 未逐项点击；特别版仍 1.3.0/1910。
- **素材**：单 APK 内置裁剪版 CodeGraph，在手机本地建索引，Agent 通过 MCP 按工作区查代码图谱，默认关闭、可一键硬关闭。

---

## 三、1.3.x：会话、模型、字体、品牌（11-20 → 11-21）

### 14. 对项目改进

- **日期 / 规模**：2026-11-20 14:17–17:53；8 条用户消息。
- **目标**：以既有分析文档为计划改进；追问新版为何仍无法恢复坏死会话、是否彻底没救、模拟器是否还要 MuMu；只读核查官方实验插件；给出精确复现「切小屏/后台冻结后退出再进」，要求只做修复路线评估。
- **落地**：
  - **1.3.2 / build 2026112002 / gateway 0.1.34 / android-61**：`local-connect.json` v2、`host.lock` 单写者锁、bind 失败退出码 70、配对码持久化、EPIPE/SIGHUP 防护；Kotlin 先接管（v2 ready + `/proc/<pid>/cmdline` + 9450 可达）→清理→`setsid` 启动；App 删除 3 次硬熔断与伪造 `SESSION_CORRUPT`、连接即重订阅、断连 20s 自动重启宿主。
  - **1.3.3 / build 2026112003 / gateway 0.1.35 / android-62**：横幅显示真实错误码，新增 `session.fork`「修复副本」，从最后一个完整回合派生新会话，原日志不动。
  - 产出只读文档《case-studies/experimental-plugins-android.md》。
- **关键决策**：会话文件未坏，不做截断修复，改为宿主所有权 + 订阅自愈；单写者锁 + bind 成功才发布；旧会话只派生不改字节；自动重试有上限（300ms→8s、2 分钟冷却）；模拟器改用 SDK AVD（可 `adb root`、避免与 MuMu 抢 adb）。
- **验证**：网关 85→87/87、Flutter 90/90；x64 `kill -9` 宿主约 20s 自动拉起、历史保留；fork 实测源会话→新会话，follow 36 项快照、history 114 事件；插件核查 8 bundle/25 bundle 219 条目。
- **遗留**：孤儿接管分支未在 AOSP 复现，需 vivo 复测；「冻结后永久卡死」只出评估（根因 `acquireSessionLock` 无界等待 + 锁泄漏 + 超时错配），建议 P0 有界锁/`SESSION_STALLED`/watchdog/`session.recover` 未实施。
- **素材**：宿主被杀或冻结后可自愈接管，旧会话可「修复副本」续写，官方实验插件的能力边界被逐项摸清。

### 15. 只读确认计划与待改进操作

- **日期 / 规模**：2026-11-20 15:51–18:58；3 条用户消息。
- **目标**：只读核对代码位置与后续操作；追问 51 个预设会不会加；确认后开工。
- **落地**：先纠正文档与代码树不符（仍是 15 条预设、无搜索/分组），快照到 `.backup/`；确认 P0 三项成立（两个隐式重启触发点、大小写/默认端口算出第二槽位并隐式删 Key、先网关后原生）；完成 P0–P2 + 51 条预设，版本 **1.3.3 / build 2026112004 / gateway 0.1.36 / android-63**：
  - Base URL 统一 `URI` 规范化（小写 host、去默认端口/尾斜杠/`chat/completions`），Dart/网关/Kotlin 同规则；
  - 旧槽位 Key 读取时自动迁移；只有显式「清除已保存 Key」才删；
  - Host 启动记录 `env_model_key_fp`/`env_search_key_fp`，热应用后 `markModelKeyActive`，只改模型不重启；
  - 预设 15→51（国内 19/国际 18/本地 5/中转 9；其中 1 条自定义入口，实际预置端点 50），默认 `open-design`，搜索 + 分组；
  - 私网免 Key、Vision 仅默认模型声明图片、长度校验、同源重定向、Key 1200ms 防抖、清理其他端点 Key。
- **关键决策**：先修保存链路再加预设；用「Host 是否已持有该槽位 Key + 指纹」判定是否重启；槽位算法变更配 legacy→new 迁移；prefs 先落盘、覆盖层后写（启动可重建）；预设端点按「起点，不保证永久可用」处理。
- **验证**：x64 实测首填 Key 不重启（PID 11720→11720）、留空 Key 只改模型不重启、显式清 Key 只重启一次且槽位/全局 Key 均删；51 条预设分组/搜索正常；Flutter 101/101、网关 88/88。
- **遗留**：arm64 未装 vivo；51 条端点/示例模型未逐条联网验证。
- **素材**：模型配置从「改一次重启一次」变为热应用，51 个供应商预设可选可搜，Key 不丢、旧配置不失效。

### 16. 在 GitHub 搜索开源字体 Allo

- **日期 / 规模**：2026-11-20 16:16–22:09；9 条用户消息。
- **目标**：找 Allo；确认无中文；出样张；喜欢圆角，找相似字体；确认本地保存与许可；把安卓 Agent 项目字体全换（先只读方案）；问是否直接换系统字体；最后选 App 内替换。
- **结论**：Allo 为 `joshpuckett/allo`，OFL 1.1，v1.0.3，可变轴 `opsz/wght/ROND`，实测 697 码位、汉字 0，必须配中文回退。选定 **Allo ROND 100 + 寒蝉全圆体 ChillRoundF v3**；样张落在 `原型/`。
- **落地**：**1.3.4 build 2026112008/2009**：
  - 生成 Allo ROND 100、opsz 14 的 400/500/600/700 静态字重（单档约 102 KB，共约 0.4 MB），完整寒蝉作中文 fallback；
  - `ThemeData(fontFamily:'Allo', fontFamilyFallback:['ChillRound'])`；AppBar/输入框/SnackBar；四套 Markdown；代码/终端保留 monospace + 寒蝉 fallback；
  - `DSHM` 粒子字标改 Allo ROND 100、w600、tracking -2%；
  - 关于页新增「开源许可」，`LicenseRegistry` 注册 OFL。
- **关键决策**：只改 App 内 Flutter 主题，不换系统字体（普通 APK 无权改 `/system/fonts`，Allo 无中文，寒蝉仅 400 会让系统粗体退化）；静态实例而非可变字体（规避 Flutter 自定义轴/字重匹配问题）；寒蝉不做子集（规避 Reserved Font Name 条款）；代码/终端保留 monospace。
- **验证**：x64 `zcode_skills` 首页/抽屉/设置/关于/许可/会话/技能 Markdown 正常，1.3× 无溢出；Flutter 108/108；APK `FontManifest.json` 确认四档 Allo + ChillRound + 许可。
- **遗留**：arm64 未上真机；WebView/`DshWebActivity` 标题栏、dsoffice 不在范围；中文 w600 是合成。
- **素材**：全应用统一为 Allo 圆角字体的 ROND 100 静态字重 + 寒蝉全圆体中文回退，连粒子字标和开源许可页一起换掉。

### 17. 排查安卓 Agent 会话管理与网页预览缺失

- **日期 / 规模**：2026-11-20 17:36 → 11-21 15:33；3 条用户消息。
- **目标**：只读排查会话为何不能像电脑那样删除/归档/置顶、看不出工作区；HTML 为何只能看源码；只做本机，远控搁置；整理成 MD；确认后开工。
- **结论**：不是权限/开关，是能力没接线。gateway 0.1.35 只有 `session.rename` 等，无 `workspace.*`；Host `workspaceController` 已有 baseline/archive/pin/delete；App 解析了 `SessionSummary.cwd` 但从不显示；HTML 落入「纯文本」分支（`file.read` 上限 2000 行）。**删除会话做不了**，DSH 无 API。
- **落地**：**1.3.4 / build 2026112007 / gateway 0.1.37 / android-64**：
  - 会话按 DSH Workspace 分组（无记录用 cwd 匹配，仍无则「未分组」）；行内 `...`/长按置顶、重命名、归档、分叉、复制 ID；默认排除归档 + 「已归档」过滤；归档运行中会话确认并停止；抽屉显示工作区；
  - gateway 新增 `workspace.list/pinSession/unpinSession/archiveSession/unarchiveSession/rename/delete`；`file.stat` 返回 `workspaceRoot`；
  - 原生 `HtmlPreviewActivity`：UTF-8 `loadDataWithBaseURL`，相对 CSS/JS/图片经 `https://dsh-preview.local` 拦截且必须位于工作区；禁 file/content/JS 桥，CSP，外链系统浏览器，失败回退文本；聊天链接与工作区文件共用入口；Markdown `http(s)` 外链系统浏览器。
- **关键决策**：本机优先、远控只留一句暂缓；删除以归档替代；HTML 用 WebView + 虚拟 origin 而非给 gateway 加 `baseFile`；安全边界按工作区子树 + 禁文件访问 + CSP；编辑入口放行内菜单。
- **验证**：网关 93/93、Flutter 108/108；x64 三组工作区分组、置顶/归档/过滤；HTML CSS 背景/SVG/JS `HTML PREVIEW JS OK`；外链打开 Chrome。
- **遗留**：删除会话仍不可用；工作区删除 RPC 已暴露但无 UI；特别版未跟进 1.3.4；arm64 仅构建。
- **素材**：手机端补齐会话置顶/归档/重命名/工作区分组，并让 HTML 在工作区内以沙箱网页真实渲染，而非只给源码。

### 18. 改名与 Logo 图标设计建议

- **日期 / 规模**：2026-11-20 20:20–21:00；3 条用户消息；全程只读。
- **目标**：判断名字要不要改、Logo/图标怎么做；指出 DSH 手机版已有各种名字；最后拍板「就用大写的 DSHM」。
- **结论**：不改包名，只把 DSHM 扶正为字标。现状三套标：启动图标黑底白环 10 个随机缺口（环径约 74%）、`BrandMark` 细线环 1.2px + 38% 核、首页 serif 采样 DSHM 粒子字；规范与脚本对不上（180/120 vs 160/110）。名字三层（系统标签/App 名/首页 DSHM），DSHM 从未解释。
- **规范**：系统标签 DSHM / DSHM 特别版；首页 hero 大写粒子 DSHM；副标「本机 DSH 运行时」；关于页「DSHM（DSH Mobile）」；页脚 DSHM 1.3.4；包名/仓库不动。字标 Allo ROND 100、wght 500–600、tracking -2%，四字母收成方块；图标继续环+核：环外径 62dp、线宽 4.4dp、核 22dp、单个 32° 缺口在右上 45°，纯黑 `#0B0B0B`/纯白 `#FFFFFF`；补 adaptive/monochrome/round、24px 加粗无缺口、splash 只放 mark。
- **决策**：只改显示名不改 `applicationId`；图标不塞 DSHM 四字；拒绝 10 个随机缺口；粒子标只在 ≥96px；品牌故事可读作「环=灯罩、核=灯芯」（「掌灯」方案最终未采纳）。
- **验证**：无构建/截图；GitHub 重名扫描确认 DSHM 也不是独占（`sol5766/dshm` 等）。
- **遗留**：会话本身未落地；后续 build 2026112009 只落了 Allo 字标；adaptive/monochrome/round/24px/splash 与 `ParticleMark` 合并仍待做；DSHM 需靠副标/卖点区分。
- **素材**：DSHM 不是远程壳，而是把真实 DSH Host、完整工具链、插件/技能/代码图谱与本地模型全量装进单 APK，跑在手机里。

---

## 四、1.4–1.6：学习模式、稳定性、本地模型、用量、Agent 调研（11-21 → 11-26）

### 19. 分析 GPT 学习模式截图与架构

- **日期 / 规模**：2026-11-21 14:11 → 11-23 19:59；11 条用户消息。
- **目标**：从 GPT App「学习模式」截图出发，做一个交互层面的「模式」，不是又一个 Agent 预设；可在设置页进入；最后要求课程工作区 + 按课程 rubric；把特别版 DeepSeek V4.1 Flash 换成 eco；体验后认为强制追问太严格，希望把决定权交给 AI。
- **落地**：
  - **1.4.0 / build 2026112101 / gateway 0.1.40 / android-67**：照 plan mode 做 per-session mode；`study` projection（active/phase/pendingQuestion/attempts/lastVerdict）；`study:policy` section；`study_report`/`study_ask`/`study_judge`；`/study` 命令；`study.capabilities/state/setMode`；App 设置「模式」分组、学习页、新会话「标准/学习」、会话 chip、待答横幅、三张 native 卡片；多图答卷（最多 6 附件）。
  - **1.4.1 / build 2026112102 / gateway 0.1.41 / android-68**：用户消息 `images[]` + `session.attachment`，84×84 缩略图，点开缩放。
  - **1.4.2 / build 2026112103 / gateway 0.1.42 / android-69**：`agent/turn-stopping` 硬门控，强制每轮 `study_ask`。
  - **1.4.3 / build 2026112201 / gateway 0.1.43 / android-70**：课程管理（名称/工作区/rubric），进入课程前写 `<workspace>/.dsh-study/rubric.md`，Agent 先读后评分；真实模型在 rubric 工作区读到「总分 77 分」并回答 77。
  - **1.4.4 / build 2026112301 / gateway 0.1.44 / android-71**：移除硬门控，改为 AI 判断何时检验；保留 pending、同轮不可自判、先 judge 再换小问题；纯元问题/解释请求直接回答。
- **关键决策**：模式 ≠ 预设（模式是交互契约/状态/完成条件，预设是人格/插件/工具集；模式可叠加、可中途进出）；状态用 durable projection 而非内存；总分由 App 从逐题分求和，不信任模型算术；判定顺序由工具强制（同轮不可自判、先 judge 再换问题）；1.4.4 把「要不要追问」交回模型。
- **验证**：网关 93/93、Flutter 110→113/113；mobiletest 真实模型 `study_ask→用户作答→study_judge(false)→更小问题`；x64 debug 设置入口/学习页/新会话/chip/卡片/横幅；`mock-study.cjs` 跑通 ask→judge；1.4.4 用户要求「只回复 OK、不要提问」时模型回 OK 后结束，未被强制追问。
- **遗留**：arm64 真机未连接；1.4.0 图片 bubble 缩略图在 1.4.1 才补；P3 门控后续调整。
- **素材**：学习模式不是第五个 Agent 预设，而是叠加在任意预设上的 per-session 模式；追问从「每轮强制」改为「AI 判断」。

### 20. 排查并修复会话坏死问题

- **日期 / 规模**：2026-11-23 20:15 → 11-24 20:51；4 条用户消息。
- **目标**：全面排查会话坏死：退出换模型坏死、后台冻结坏死、删后台坏死，之前修复无效；准备编译新 APK；特别版固定两个模型导致不能用下载的本地模型；最后要求停掉模拟器。
- **结论**：五个独立缺口叠加——①旧会话持久化 `modelSelection`，换 provider 后模型被移除 → `UNKNOWN_MODEL`；②冻结宿主端口仍监听、pid 仍活，`start()` 误判 `RUNNING`；③WebSocket 无应用层心跳，假连接永远「已在线」；④非聊天页无运行时监管；⑤升级静默保留旧网关/接管孤儿宿主。
- **落地**：**1.4.5 / build 2026112302 / gateway 0.1.45 / android-73**：
  - 网关 `modelEpoch` + `migrateLiveSessions`；`session.prompt` 前 `ensureSessionModel`，冷会话兜底迁移；
  - 客户端 `_lastInboundAt`、15s ping、45s 无入站判假连接、回前台 `sys.ping`、`bootId` 换代重置 `_lastSeq`；
  - 每次新连接强制 `_follow(force:true)`；后台暂停记录所有场景；`SESSION_BUSY/CORRUPT` 提供「重启本机」；
  - Kotlin `isProcessStopped()` 拒绝 T/t/Z/X；`restartIfUnresponsive()` loopback TLS 握手（2.5s×2）；升级前 `cleanupStaleHosts()`、用 APK 内置 gateway 覆盖旧 package；
  - App 本机模式 15s 监管；所有重启入口统一 `startLocalMode()`。
  - **1.5.0 本地 GGUF**：`packages/dsh_model_runtime` 移植 llama.cpp 官方 Android 推理核心，替换自研 JNI；`nativeResetConversation` / `nativeProcessAssistantMessage` 做多轮前缀回放；预编译 `libdsh_llama.so`（arm64 9.6 MB / x86_64 10.2 MB，16KB 对齐）；推理跑独立 `:inference` 进程；`LocalModelServer` 提供 `127.0.0.1:18321/v1`；新增 `dsh-local` 预设与 `lfm25-1.2b-instruct`（约 731 MB）。第一次 release 构建因 R8 混淆 Gson DTO 导致 `/v1/models` 500（`Abstract classes can't be instantiated! Class name: jm`），加 `consumer-rules.pro` 保留 `com.dshmobile.modelruntime.**` 后修复。
  - **特别版 1.5.1**：模型页新增「本地模型（内置推理）」分组，`applySpecialEditionLocalModel` 写 `127.0.0.1:18321/v1` 覆盖层，loopback 哑键 `dsh-local`，启动时保留本地选择（build 2026112405 / gateway 0.1.46 / android-74）。
- **验证**：网关 95/95、Flutter 113/113；Windows mobiletest 换模型后旧会话迁移并返回 `ONLINE-TWO`；x64 升级 android-71→73 后设备内 gateway 0.1.45、会话/配对保留；`kill -9` 约 15s 自愈；`SIGSTOP` 首页约 105s、聊天页回前台约 7s；`am force-stop` 后继续会话。1.5.0：`dsh_model_runtime` 18/18、App 113/113；x64 release 本地端点 `/v1/models` 返回空列表、`.so` 解压、旧会话/配对保留。1.5.1：网关 97/97、Flutter 113/113；x64 特别版模型页显示本地分组，选中后 `model-config.yml` 写 `127.0.0.1:18321/v1`，force-stop 后保留，请求到达本地端点并报 GGUF 加载错误（占位文件）而非 `MISSING_CREDENTIAL`。
- **遗留**：vivo 真机未验；`SESSION_BUSY` 未构造真实写锁；跨 provider 迁移未单独造数；1.5.0 未下载 731 MB 模型，只验证服务/目录；1.5.1 用占位 GGUF，真实生成未验；Host 重启会中断执行中的回合（历史不丢）。
- **素材**：会话坏死不是单点故障，是五个缺口叠加；「Host 活着」不等于「Host 能服务」。

### 21. 排查内置本地模型模块缺陷

- **日期 / 规模**：2026-11-25 20:54 → 11-26 14:03；9 条用户消息。
- **目标**：排查内置本地模型模块的漏洞；担心 Agent 对本地小模型输入压力过大；提出分「纯聊天 / 极简工具」两种；指出设置首页有另一个入口；要求自己先测；反馈出现 Team Lead；输入框上方 chips 超出屏幕，要求优化。
- **排查出的主链路断路**：
  - **P0-1 本地端点一次生成后永不结束**：`LocalModelServer` 的 `await for (runtime.generate())` 收到 `generation.done` 只记录、不 `break`；`runtime.generate()` 返回长期存在的 broadcast controller，只有 `dispose()` 才关闭；所有请求串行挂在 `_tail` 上。第一个聊天 Future 永不完成，后续 `/v1/models` 和聊天全部排队；非流式永远收不到响应，流式吐若干 token 后永远等不到结束块/`[DONE]`，只能重启 App。临时 Dart 探针 2 秒内 `TimeoutException` 复现。
  - **P0-2 system prompt 与历史在 Dart 层被丢弃**：`local_server.dart` 把 OpenAI `messages` 传进 `GenerationRequest`，但 `runtime.dart` 构造 `scoped` 时只复制 `jobId/modelId/prompt/kind/maxTokens/temperature/imageWidth/imageHeight/steps`，没有 `messages/systemPrompt/topK/topP`；原生 `LlamaEngine.kt` 因 `messages` 不存在永远走 legacy 单轮分支。后果：system prompt 不进模型、历史不重放、KV 跨请求累积、同模型切会话串味、tool/function 消息与图片全丢。
  - **P1 级问题**：7 个当前引擎跑不了的模型（生图/TTS/OCR）仍显示可下载；下载无 `expectedSize`/`If-Range`/中途换源/合并磁盘峰值保护；本地端点无 Authorization、固定 18321 + `dsh-local`，同机任意 App 可连接甚至冒充；`:inference` 无 binder death/idle unload/前台服务；本地模型缺 `contextWindow/maxTokens` 元数据，DSH 默认 1M/128k，4K 本地模型永不触发压缩。
  - **「输入压力」结论**：不是模型扛得住，而是代码把 messages 丢了。DSH Agent 请求含 20+ 工具 schema、完整历史、工具结果、64KB AGENTS.md，整请求易到 2万–5万 token；1.2B/4K 模型直接接会「真卡」。因此先做纯聊天，极简工具只作为下一步。
- **落地**：
  - **1.6.0 / build 2026112501 / gateway 0.1.47 / android-75**：`runtime.generate` 改为按 job 独立流，done/error 后关闭；透传 `messages/systemPrompt/topK/topP`；`local_server` done 后结束、180s 空闲超时、4MB 请求体上限、`/v1/models` 不进生成队列、token 预算、真实 usage；本地模型强制 `contextWindow=4096`、`maxTokens=512`、`vision=false`，网关写入元数据；新增「本地纯聊天」preset（零工具、无 AGENTS.md/plan/delegation/web/compaction，`dsh-local-tool-gate` 拒绝全局遗留工具）；`local_server_test.dart` 新增 3 个回归测试。
  - **Team Lead 修复（build 2026112603）**：`dsh-experimental-agent-team` 把每个顶层会话当 Team Lead，`team:identity` 是 required context，`persona.complete` 压不住；`dsh-working-directory` 的 required context 会作为最后一条 user 消息发给本地端点。修复为 `tool-agent-team` 支持 `skipPresets` 跳过 `local-chat`、`working-directory` 支持 `skipContextPresets` 返回空上下文、App 在保存本地模型时新建会话自动带 `agentPreset: local-chat`。
  - **chips 优化**：build 2026112604 用 `Wrap` 解决窄屏/1.3× 字体裁切；build 2026112605 按用户建议把上下文用量环移到顶部模型名右侧，底部 chips 单行横向滚动，composer 不再增高。
- **关键决策**：本地小模型不能照搬完整 Agent 上下文；用独立 preset + 工具门禁做「真的零工具」；system + 最近轮次按 token 预算裁剪；超长输入明确 400，不让原生静默截断；UI chips 保持单行，用量 chip 上移。
- **验证**：`dsh_model_runtime` analyze 0、21/21；网关 97/97；App 113/113；x64 实测保存本地 GGUF 后首页发 hello 自动「本地纯聊天」，首轮回复 `Hello! How can I help you today?`，无 Team Lead/`send_message`/working-directory 文本；会话日志 system 仅本地 persona 283 字符；chips 单行、用量 2.3% 显示在模型名右侧。
- **遗留**：**「本地极简工具」未实现**——只落了 `local-chat`；`local-minimal` 的只读 `read/glob/grep`、OpenAI function calling、`role: tool` 回传仍是方案。P1-1/P1-2/P1-3/P1-4 大多未修：不支持的模型仍可下载、下载完整性/续传/磁盘峰值、本地端点无鉴权、`:inference` 生命周期。真实 GGUF 下载后生成未验（测试用侧载 LFM + 占位文件）；arm64 真机未验。
- **素材**：本地小模型不是「把完整 Agent 塞进 1.2B」，而是单独的零工具纯聊天 preset + token 预算。
- **后续（2026-11-28）**：本地模型模块暂时移出构建——`packages/dsh_model_runtime` 保留，但 App 不再依赖它，不启动 `LocalModelServer`、不注册 `dsh-local`/本地纯聊天 preset、不暴露设置页/特别版分组/18321 端点；待温度、上下文与工具预算完善后重新接入。当前 1.8.0 不含，旧 1.6.1/2612 APK 仍有。

### 22. 规划设置用量面板

- **日期 / 规模**：2026-11-25 22:26 → 11-26 14:39；9 条用户消息。
- **目标**：设置里加用量面板；先只规划不动文件；价格表先等等；默认记录总量；纯展示不跳转；派子代理收集价格；换 DeepSeek V4.1 Flash Eco；提醒与上游模型名对照；中转站不标价，只标官方供应商；追问为什么只有几家，GPT/Claude 呢。
- **落地**：**1.6.1 / build 2026112503 / gateway 0.1.48 / android-77**（后续并入 gateway 0.1.49 / android-80）：
  - 设置→核心→「用量统计」：今天/7 天/30 天/全部 token 总量、输入/输出/缓存命中、按小时（今天）或按天趋势、按模型分组、最近会话明细；
  - 网关 `usage.headline`（viewer，汇总会话摘要 `tokenUsage`）与 `usage.summary`（读会话日志折叠；fork 跳过继承前缀；子代理计入并标记）；
  - 增量索引 `$DSH_HOME/.dsh/mobile-gateway/usage-index.json`，首次冷扫描 6s 预算分片，App 自动续扫；日桶 400 天/小时桶 3 天，明细/响应限 50/12；
  - 价格目录 222 模型/28 家官方供应商（CNY/1M；USD 按 6.678179 折算）；DeepSeek 谷价（高峰约翻倍）并补 `deepseek-v4-pro`；本地 GGUF 记 0；中转站/订阅制/免费网关不标价，显示「未定价」且不计入总额。
- **关键决策**：纯展示、不跳转；只统计提供商上报的 token，不虚构；fork 跳过继承前缀避免重复计数；用增量索引避免每次全量扫日志；价格只标官方，不标中转站；DeepSeek 按谷价并明示高峰低估。
- **验证**：网关 110/110（新增 13 条 usage 折叠/聚合/增量缓存/定价）；Flutter 117/117；x64 设置副标题「累计 212 tokens」、页面 212 tokens（输入 178/输出 34/缓存 0%）、7/30 天趋势、按模型 100% 本地、最近会话；下拉刷新数值不重复；footer 口径正确。
- **遗留**：旧会话/无 usage 显示 0；本地 GGUF 只有输出与估算输入；DeepSeek 峰谷未按调用时刻细分；2605 APK 内仍是旧价表，需 2611 重建后生效。
- **素材**：移动端也值得有一个「不跳转、不虚构」的 token 账本；价格只标官方刊例价，中转站不猜。

### 23. 调研 ZCode Agent 系统相对 DSH 的优势

- **日期 / 规模**：2026-11-26 13:32–22:39；5 条用户消息。
- **目标**：查 ZCode Agent 系统相对 DSH 的优势；感觉 ZCode 对 AI 适应力强、效果好；随后连续「开始做吧 / 继续下一步」，要求把可借鉴点落地。
- **结论**：差距不在模型强弱，而在三处工程密度——
  1. 模型体验层：ZCode 10 静态 + 6 动态 system section、42 类 system-reminder；
  2. 上下文经济：deferred tools（12 常驻/30+ 延迟）+ microcompact + auto-compact 三道断路器；
  3. 编排层：Explore/general-purpose 子代理、会话即工具、类型化动态工作流。
  DSH 架构更平台化（Cordis、prompt 注册表、JSONL+zstd/FTS/OTel、执行器语义）；本机桌面 DSH 被 `dsh-purge` 补丁改过，但移动端 runtime 不含这些补丁（全树 grep 命中 0）。
- **落地（1.6.1）**：
  - **P0 / build 2026112606 / gateway 0.1.49 / android-81**：工具文案（read/write/edit/bash/glob/grep）+ 压缩检查点（对话语言、安全指令逐字保留、尾部互不可见）；`tools/p0/patch_model_guidance.py`；`--require-p0-guidance` 门禁。
  - **P1 / build 2026112607–2609 / android-82–84**：20 个低频工具 `deferLoading`；`tool_search`/`tool_call` 常驻；`tool:deferred` prompt 段；`dsh-llm` 无 toolUpdate 路由真正过滤；`dsh-token-meter` 排除 deferred schema。实测请求工具 44→24，deferred schema 占 48.1%（约 4,666 token/请求）。
  - **P2 / build 2026112610–2611 / android-85–86**：7 个 `session_*` 工具（list/read/create/fork/send/wait/interrupt），全部 deferred；cwd 严格相等，create/fork 固定调用方 cwd；send 只投递，wait any/all，interrupt 保留历史。mock E2E：父会话 `tool_search → session_create → session_wait` 得到 `CHILD-OK` → `session_read` → `SESSION-E2E-OK`；修 `pendingInput:false` 被误判。
- **关键决策**：先做 P0 文案（一两天见效）再做 P1 延迟工具、P2 会话工具；延迟工具走 `tool_search`/`tool_call` 嵌套但保留完整审批/guard/超时/沙箱；会话工具 cwd 严格授权，不做跨 workspace；移动端小模型按能力分档（small/medium/large），不照搬 ZCode 的全量 prompt。
- **验证**：`patch_model_guidance.py --check`、`test_deferred.mjs`、`test_session_tools.mjs`；x64 设备 `.installed=android-81/83/86`；会话日志解码确认 P0 文案进入 system prompt、P1 `request/header` 44 工具中 20 deferred、P2 真实子会话返回 `CHILD-OK`；网关 110/110、Flutter 117/117。
- **遗留**：workflow journal/typed result 未做；arm64 真机未验；本地模型未端到端调用 `tool_search`（P1 用 mock 证明）；P2 只验证同 workspace。
- **素材**：ZCode 赢在「把一个成熟 agent 的行为打磨到位」，DSH 赢在「把一个 agent 平台搭得干净」；DSHM 1.6.1 把前者的上下文经济与会话编排借了过来。

### 24. 整理工作区全部会话内容

- **日期**：2026-11-27 21:04 起，12-01 继续；本会话。
- **目标**：把「研究」工作区全部会话整理成可用于项目介绍的素材；后续扩展为 GitHub 发布准备。
- **产出**：本文件、[MAKERY 项目介绍](project-introduction.md)、[MAKERY 专题索引](topic-index.md)、[README](README.md)；原始逐会话文本导出在 `.tmp/session-digests*/`（临时，已脱敏）。
- **方法**：从 ZCode 会话库读取 28 条历史会话的真实用户发言与助手可见文本；按时间/主题分组；与仓库 `CHANGELOG.md`、`PROJECT-STATE.md`、`VERSION-HISTORY.md` 交叉校验版本与产物；冲突处标注「未确认」。
- **发布准备**：新建 `makery` 私有仓库，根目录放 App 源码，`research/` 放本档案；排除 `.secrets`、`.device.json`、`dist/`、`app/build/`、`node_modules/`、运行时 zip 与原生库；先私有核对，再公开。
- **素材**：这本身就是一条「项目档案如何从会话堆里长出来」的样例：先抽取，再分组，再与权威版本记录对齐，最后写成可引用的介绍与索引。

### 25. 项目加装 KaTeX 数学公式显示

- **日期 / 规模**：2026-11-28 17:08 → 11-30 21:07；9 条用户消息。
- **目标**：给聊天加 KaTeX 数学公式，避免乱码；只在模拟器验证；追问退出码 75；记录/修复「断线后已发送但不生效」「后台回来 37 秒思考/正文被 6 秒新尝试替换」；最后要求审查 Agent 的根本问题。
- **落地**：
  - **1.7.0 / build 2026112802**：`smart_latex 2.1.0`（内置修复版 KaTeX 引擎 + 20 个字体）接入聊天/技能/插件/插件市场四处 Markdown；行内/块级公式、货币/转义、代码围栏、非法 TeX 回退；流式 `SmartLatexText` 即时渲染已闭合公式；补齐 KaTeX/字体许可；`tools/mock-math-server.cjs` 确定性 mock。
  - **build 2026112803**：退出码 75 自愈——`DshRuntime.start()` 先等 5 秒尝试接管，失败后扫描 `/proc` 清理 stale `host.lock` 并重试；`cleanupStaleHosts()` 不再依赖 `local-connect.json`/`host.lock` 存在。
  - **build 2026112906**：任何进入 `connected` 的转换都 `session.follow(force:true)`，每次 prompt ack 后再补一次，修复「已发送，等待开始」；**build 2026112908**：`AttemptCacheStore` 保存上一 attempt 的 reasoning/正文，新 attempt 或错误结束时显示「上次尝试未完成」卡片。
  - **11-30 安全审计（13 页）**：C-1 Android 非完全访问模式 bash 没有文件系统隔离；C-2 模型 Key 在 Agent 可读路径且可无审批 `web_fetch` 外发。**1.7.1 / build 2026113009 / gateway 0.1.50 / android-92** 落地 P0：非完全模式 bash `SANDBOX_UNAVAILABLE`、Key Keystore AES-GCM + 旧明文迁移、`shared_prefs`/`/proc/*/environ`/`local-connect`/`.device`/`dsh_runtime.xml` 读 denylist、`web_fetch` 审批 + 查询串脱敏 + 拒 loopback/private/link-local、权限文案改真实语义、`ApprovalHost` 修复审批不显示。
- **关键决策**：不逐消息/逐公式用 WebView，改用原生 `smart_latex`；退出码 75 由启动前扫描/清锁解决，而不是只报错；重连/发送后强制 follow，接受「每条 prompt 多一次 snapshot」的成本；attempt cache 只保证旧内容可恢复，不承诺阻止新 attempt；安全审计先静态确认可达路径，再用 canary/denylist/审批做动态验证，不把静态审计说成渗透测试。
- **验证**：Flutter 127→131/131、网关 110/110；x64 `zcode_test` 验证公式、退出码 75 旧/新对照、杀 Host 后重连发送、attempt cache 前缀判定、安全 P0 canary/读拒绝/web_fetch 审批；arm64 均构建，真机未验。
- **遗留**：审计 P1/P2 未修（运行期总预算、子会话权限继承、独立 runtime 进程/turn 续跑、插件隔离）；vivo 冻结/重启本身仍可能中断 turn；退出码 75 的「收到 75 后再接管」分支未被强制触发；本地模型模块在 11-28 被暂时移出构建。
- **素材**：公式用原生 KaTeX 而不是 WebView；「只读」不能只写在文案里——1.7.1 把 bash 直接 fail-closed，把 Key 移出 Agent 可读路径。

### 26. 检查项目占用 G 盘空间

- **日期 / 规模**：2026-11-30 21:29–22:12；1 条用户消息。
- **目标**：检查项目是否占用太多 G 盘，能否释放。
- **结论**：G 盘 200G 已用满、只剩 72M；「研究」目录本身只有 38M；主工程 `dsh-harness-mobile-work` 45G（dist 28G、app 15G），`dsh-runtime-build` 7.4G，另有本地模型 70G 等非项目占用。
- **清理**：删除 `app/android/java_pid*.hprof` 4.0G、`app/.dart_tool` 3.7G、`app/build` 6.2G、模块 build/example build 2.4G、44 个 `hold-*` 6.4G、dist 里 62 个旧 APK/33 个旧源码包/archive 约 26.6G；dist 只保留当前 1.7.1/3009 的 x64/arm64/源码。项目 45G→1.6G，G 盘可用 72M→51G。
- **关键决策**：只删可再生构建产物，不动源码/assets/android/src；本地模型目录 70G 未动；删除后首次构建会慢（需 `flutter pub get`/全量编译）。
- **素材**：发布前先做仓库瘦身——源码仓库不应带 dist/build/历史 APK。

### 27. 第 15 条待修与整体优化

- **日期 / 规模**：2026-11-30 21:24 → 12-01 17:05；5 条用户消息。
- **目标**：看第 15 条待修，同时扫描整体优化；先 x64 验证，再构建 arm64。
- **结论**：15.1 已闭环（2906 强制 follow），只剩每条 prompt 多一次 snapshot 的成本；15.2 已缓解（per-session 尝试缓存 + 500ms 节流），但根因仍在——vivo 冻结/重启 Host 后 DSH 会开始新 attempt，App 拦不住，DSH 也不会自动续跑。
- **落地**：
  - **1.7.2 / build 2026113010–3011 / gateway 0.1.51 / android-93**：attempt cache 改 per-session `chat_attempt_cache_v2`（旧 v1 自动迁移、24h 清理）、落盘 1s→500ms；`DshRuntimeService.onDestroy` stop 移后台线程；本机模式只保留一个前台服务；`ApprovalHost` 队列化；用量 deadline 截断不写 `updatedAt`；释放 `HtmlPreviewActivity` WebView；logs/CodeGraph 移出主线程；网关 `toolCalls` 删除+2048 上限、上传/下载 5min TTL、图片上传去 base64 往返；`provisionPlugins` 修复旧 profile 的 `pnpm-lock.yaml` 损坏。
  - **1.7.3 / build 2026120101 / gateway 0.1.52 / android-94**：流式 `_liveBlock` 无数学分隔符直接 `Text`、>12,000 字符降级、已提交消息 `_MemoMarkdownBody` 缓存；离开运行中会话不再立即 unfollow（`turn/end` 仍能发完成通知）；WS 背压（终端 >2MB 丢帧、总 >8MB 关闭重连）；chips/复制按钮 `Semantics` + 32–36dp 点击区。
  - **1.7.4 / build 2026120102 / gateway 0.1.52 / android-94**：长消息 >6,000 字符按安全边界分段，`ListView` 只布局可见段；复制仍全文。
  - 后续 1.7.4 的 `0103`（天翼AI 预设）与 `0104`（TeleAI developer-role compat）也在本阶段落地：`teleai` 预设、`supportsDeveloperRole=false` 等四个 compat，网关 0.1.53 / android-95。
- **验证**：Flutter 131→135/135、网关 111/111；x64 覆盖安装 `pnpm install exit=0`、单前台服务、完成通知、9,700 字符长回复分段、终端背压；arm64 0102 已构建，真机待验。
- **遗留**：15.2 根因（新 attempt 替换旧 attempt）未解；流式分段每段独立 `SelectableText`，跨段选择不如单段；arm64 真机未验。
- **素材**：稳定性不是「再加一个重试」——先让 try/attempt 可见、可恢复，再谈阻止重来；发布前顺手修掉旧 profile 的 pnpm-lock 损坏，升级才不会再静默跳过插件安装。

### 28. 排查模型供应商密钥保存失效问题

- **日期 / 规模**：2026-12-01 19:36–22:23；6 条用户消息。
- **目标**：模型供应商页显示「已保存 Key」，实际 401，要重填一次才行；先只读方案、开工、确认 P2；随后提出换名（不再拘泥 DSH）、定位初/中度用户、给出 MAKERY 并查重。
- **根因**：DSH `.dsh/.credentials.yaml` 优先于 Host 启动环境；网关热应用 Key 会写托管文件；切到另一家「已保存 Key」供应商走重启分支时未清托管值，重启后原生注入的新 Key 被旧 Key 覆盖；原生又按启动环境指纹标「生效」，UI 显示已保存、再次留空保存也不修正；撤销 Key 不重启、断连保存也会被托管值覆盖。
- **落地**：
  - **1.7.4 / build 2026120105 / gateway 0.1.54 / android-96**：重启分支先清 `DSH_MODEL_API_KEY`/`DEEPSEEK_API_KEY` 托管值；不重启分支自愈「标记生效但托管值 ≠ 启动环境」；撤销 Key 强制重启；原生注入 `DSH_MOBILE_MODEL_KEY_STATE=env|none`/`DSH_MOBILE_SEARCH_KEY_STATE=env`，网关启动对账清理托管副本；Key 未生效时提示「保存后重启生效」。
  - **build 2026120106**：Key 状态缓存键从 Base URL 改为 `preset|api|baseURL`；401 中文提示 + 「模型服务」入口。
  - **1.8.0 / build 2026120108**：品牌更名 MAKERY；启动器/首页粒子字/About/抽屉页脚/通知/运行时文案统一；包名 `com.dshmobile.dsh_mobile`（`.special`）与数据/会话目录不变；产物前缀 `makery-*`。
- **关键决策**：先修凭据生命周期再加 P2 状态键；把「是否重启」建立在「Host 是否已持有该槽位 Key + 指纹」上；启动环境与托管文件只允许一个事实源；品牌只改显示层，不迁移包名/数据；先查重再定名，不做商标注册。
- **验证**：网关 114/114、Flutter 136/136；x64 mock 回显 Authorization 尾号：热应用 A→`AAA111`、切已保存 B 重启→`BBB222`、伪造「托管 A + env B + active」自愈→`BBB222`、断连保存重启→`BBB222`、撤销→`MISSING_CREDENTIAL`；1.8.0 x64 安装 `application-label=MAKERY`、versionCode 2026120108、首页粒子字正常；arm64 已构建待真机。
- **遗留**：arm64 真机未验；P2/401 提示未做专项点击回归；MAKERY 商标/域名/Google Play 未正式检索；特别版仍是 1.5.1。
- **素材**：界面显示「已保存」不等于 Host 能用——`.credentials.yaml` 与启动 env 的优先级会把上一家 Key 带过来；MAKERY 只改品牌层，包名和数据不动，覆盖安装保留一切。

### 29. 密钥排查副本（已归档）

- **日期 / 规模**：2026-12-01 20:09；1 条用户消息；已归档。
- **内容**：与第 28 条同题的只读排查副本，只有一条用户消息与一段根因/方案说明；结论合并到第 28 条，不单独展开。
- **素材**：同一问题在多个会话里重复出现时，保留主会话 + 标注副本，避免档案重复。

---

## 五、跨会话主线（给介绍用的归纳）

1. **产品路线**：远程 M1/M2 → 本机真实 Host → 单 APK 完整运行时 → 插件/技能/CodeGraph/学习模式/本地模型/用量 → 安全 P0 → MAKERY 品牌。远控从主线降为可开关能力；本地模型在 1.8.0 暂时移出。
2. **UI 路线**：Kimi/GLM 黑白极简 → 首页去列表 → DSHM 粒子字标 → 思考/工具单行 → 过程面板自动收起 → chips 单行 → 用量 chip 上移 → 长消息分段/KaTeX → MAKERY 字标。用户对「不要蓝、不要乱、不要占空间」的要求贯穿始终。
3. **工程路线**：`version.json` 单一版本源 + `YYYYMMDDnn` 构建号 + `dist/manifest.json`/SHA-256 + `version.py check`；每个功能都带 x64 模拟器验证与测试计数。
4. **稳定性路线**：1.3.2 宿主所有权 → 1.3.3 派生副本 → 1.4.5 五缺口 → 1.6.1 会话工具/延迟工具 → 1.7.0 强制 follow/attempt cache → 1.7.1 安全 fail-closed → 1.7.2/1.7.3 前台服务/审批队列/背压。核心命题从「能跑」变成「Host 活着且能服务」。
5. **插件路线**：P0 只读盘点 → P1 原生生命周期 → P2 保护/来源/操作恢复 → 移动端表面 → 默认索引/技能/实验插件边界。
6. **模型路线**：15 预设 → 51 预设 + Key 分槽 + 热应用 → 本地 GGUF + 纯聊天 preset → 用量/价格 → 1.7.4 Key 托管值对账 + 天翼AI compat → 1.8.0 本地模型暂停。模型页从「配置表单」变成「可解释的运行时状态」。
7. **设计路线**：DSHM 命名 → Allo ROND 100 + 寒蝉 → 环+核图标 → 严格黑白 → MAKERY 更名。品牌与 UI 是同一套约束的两个面。
8. **安全路线**：2026-11-30 静态审计 → 1.7.1 shell fail-closed / Key Keystore / 读 denylist / web_fetch 审批 → 后续 P1/P2（预算、子会话权限、独立进程、插件隔离）。
9. **方法路线**：先只读/先计划 → 小步验证 → 写文档 → 再落地；用户多次用「先不动文件」「先列计划」「先在模拟器跑通」把风险前移。

---

## 六、引用与维护

- **逐字原文**：ZCode 会话库按 session id 可读（`ReadSession`）；本工作区 `.tmp/session-digests/<session-id>.md` 与 `.tmp/session-digests-v2/` 是本次导出，含用户真实发言与助手可见文本，不含工具调用，已做密钥脱敏。
- **版本冲突**：同一功能在不同会话可能出现中间版本（如特别版 0.1.24/android-49 与最终 0.1.25/android-50；1.7.4 的 0102–0106 分属不同批次）；以仓库 `CHANGELOG.md` / `PROJECT-STATE.md` / `dist/manifest.json` 为准，本文保留「会话当时」的数字并标注。
- **未确认项**：少数哈希在会话原文被省略（如 `58aca2d5…98804f2`），本文不复原；需要精确值时查 `dist/*.sha256`。
- **更新方式**：新会话结束后，在索引表加一行，补对应小节；跨会话主线如发生变化，改第五节。
