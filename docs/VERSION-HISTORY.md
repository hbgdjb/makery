# DSH Mobile 版本记录（1.0.0 → 1.3.0）

> 记录日期：2026-11-20
> 范围：标准版 `com.dshmobile.dsh_mobile`。
> 依据：`CHANGELOG.md`、`PROJECT-STATE.md`、`version.json`、`dist/manifest.json`、`dist/SHA256SUMS`。
> 规则：按 app 版本和 build 逐条记录；没有单独留档的构建明确标注，不补写未记录内容。

## 版本与 build 索引

| App | Build | 日期 | 网关 | 运行时 | 产物 |
|---|---:|---|---|---|---|
| 1.0.0 | 固定命名 | 2026-11-09 – 11-17 | 0.1.0 – 0.1.21 | android-18 – 46 | `dist/archive/` |
| 1.1.0 | 2026111801 | 2026-11-18 | 0.1.25 | android-50 | 标准版 arm64/x64 |
| 1.1.0 | 2026111802 – 1804 | 2026-11-18 | 0.1.26 阶段 | android-52 阶段 | 构建存在，变更未单独留档 |
| 1.1.0 | 2026111805 | 2026-11-18 | 0.1.26 | android-52 | 标准版 arm64/x64 |
| 1.1.0 | 2026111806 | 2026-11-18 | 0.1.27 | android-53 | 标准版 arm64/x64 |
| 1.1.0 | 2026111807 | 2026-11-18 | 0.1.28 | android-54 | 标准版 arm64/x64 |
| 1.1.0 | 2026111808 | 2026-11-18 | 0.1.28 | android-54 | 标准版 arm64/x64 |
| 1.2.0 | 2026111903 | 2026-11-19 | 0.1.29 | android-55 | 标准版 arm64/x64 |
| 1.2.0 | 2026111904 | 2026-11-19 | 0.1.29 | android-55 | 标准版 arm64/x64 |
| 1.2.0 | 2026111905 | 2026-11-19 | 0.1.30 | android-56 | 标准版 arm64/x64 |
| 1.2.0 | 2026111906 | 2026-11-19 | 0.1.31 | android-57 | 标准版 arm64/x64 |
| 1.2.0 | 2026111908 | 2026-11-19 | 0.1.32 | android-58 | 标准版 arm64/x64 |
| 1.3.0 | 2026111910 | 2026-11-19 | 0.1.33 | android-59 | 标准版 arm64/x64 |
| 1.3.1 | 2026112001 | 2026-11-20 | 0.1.33 | android-59 | 标准版 arm64/x64 |

---

## 1.0.0

### 2026-11-09 – 2026-11-10

- M1/M2：Flutter Android 客户端 + 远程 DSH Host。
- WSS 会话流、审批、文件、终端、通知、设备配对与令牌。
- 插件网关初版 `@local/dsh-mobile-gateway`：LAN TLS/WSS、配对、mDNS、面板。
- 建立 `dsm/1` 协议、验收清单与故障排查文档。

### 2026-11-11

- 首个 `1.0.0` release APK，归档于 `dist/archive/`。
- 网络扩展：CIDR allowlist，包含 Tailscale/CGNAT、IPv6 ULA；多地址/二维码 alt；地址回退；证书指纹。
- 确定本机 Android DSH 运行时方向：Bionic-only + 真实 DSH kernel，不引入 proot。

### 2026-11-14

- 本机 DSH 运行时 MVP 验收：
  - 首次解压、Host 启动、自动配对。
  - PTY bash、git、ripgrep、Python、pnpm。
  - sharp WASM、LibreOffice WASM。
  - WebView 插件页、保活/电池白名单。
- vivo 真机流式卡顿修复：
  - 网关 40ms 合并器。
  - App typewriter 平滑缓冲。
  - 记录显示 `dumpsys gfxinfo` 0 janky，帧率从约 8.5fps 提升到约 34fps。
- 网关 `0.1.3`，运行时 `android-18`。

### 2026-11-15

- 工作区：
  - 默认 app-external workspace。
  - 原生目录选择。
  - `MANAGE_EXTERNAL_STORAGE`。
  - 工作区自动分配与选择器。
- 官方 bundle 挂载：session-search、agent-team、auto-review、cot-translation、badge-skill、forge、plugin-market、session-titles。
- `mergeProfileSupport` 合并 staged bundles。
- 模型与会话：
  - 模型选择器。
  - 会话状态/用量。
  - Agent 预设：标准/PTC/极简/Cordis。
  - 权限/计划模式四态。
  - 上下文百分比卡片。
- 语音输入（RecognizerIntent）。
- 附件上传。
- `read_image` EACCES 修复。
- 审批/问题卡片。
- 后台/电池/自启动入口。
- 聊天：
  - 推理单行折叠。
  - 过程面板（执行过程卡片）。
  - 工具行紧凑化。
  - 自动滚动修复。
  - `MALFORMED_RESPONSE` 同步重试。
- 原生插件页：bundles + 插件开关。
- 本地模式启用，远程模式关闭。
- 网关 `0.1.4` – `0.1.13`，运行时 `android-21` – `android-38`。

### 2026-11-16

- 本地模型目录 v2：
  - 11 条模型 + 2 个共享组件，24 文件，全部 SHA-256。
  - 生图编码器/VAE 去重。
  - Kokoro 中文包。
  - RapidOCR 补齐。
  - 设备兼容性/内存预检。
- 流式稳定性：
  - typewriter 改为连续时间比例 30fps。
  - 滚动 80ms 节流。
  - snapshot 按 key 合并。
  - `followLost` 与「重新订阅」。
  - 单飞 `connectSaved` 与 socket generation。
- 工具参数 JSON 容错：
  - `dsh-llm-pi-ai` 累积/去重/提取首个完整 JSON。
  - 修复尾随 prose、重复 JSON、尾逗号、单引号、智能引号、裸换行。
  - 截断或不同 JSON 拒绝。
- 模型 Key 分槽：按 `preset + api + 规范化 Base URL` 隔离；切换 provider 不串 Key；清除/恢复默认显式入口。
- 网关 `0.1.14` – `0.1.19`，运行时 `android-40` – `android-42`。

### 2026-11-17

- L4 工具参数自动修复：
  - `dsh-agent-loop` 在参数 JSON 解析失败时不执行工具。
  - 合成 `ToolArgumentRepair` error tool_result，并在同一 step 重发。
  - 每 turn 预算 2 次。
  - `tools/l4/*` 提供 check/apply/revert 与 11 项行为验证。
- 原生插件中心 P0/P1：
  - 确认 DSH 自带 `pluginManager`/`pluginMarket` 路线。
  - 设置首页 2.0。
  - 只读插件中心：系统/已安装/可选 Bundle、搜索、详情、启停。
- Host 入口改为 `node_modules/@deepseek-ai/dsh/lib/bin.js`，去掉桌面 `packageManager` facts。
- pnpm 回退到 PATH 中的移动 wrapper。
- 修复 PowerShell 文本管线写入 BOM 导致 `plugin/package.json` 加载失败、9450 不监听的问题。
- 工作区多卷 A 路线：
  - `StorageVolumes.kt` 枚举可移除存储。
  - 新建工作区可选设备存储/SD 卡/U 盘。
  - 拔卡显示「存储未挂载」。
  - 旧记录按路径前缀兼容。
- 网关 `0.1.20` – `0.1.21`，运行时 `android-45` – `android-46`。

---

## 1.1.0

### build 2026111801

- 版本体系：
  - `version.json` 成为单一版本源。
  - 构建号规则 `YYYYMMDDnn`。
  - `tools/version.py show/check/next/bump/stamp`。
  - 构建脚本自动命名，并维护 `dist/manifest.json`、`dist/SHA256SUMS`。
  - 设置 → 关于 显示完整版本。
- 原生插件中心 P2：
  - 网关新增 `plugins.indexes/setIndexes/catalog/detail/entryDetail/registries/inspect/install/uninstall/update/cancelInstall/operation/lastOperation/checkUpdates`。
  - 安装/卸载/更新走 DSH `pluginManager`；失败由 Host 恢复 profile。
  - Discover、索引管理、README、安装进度、取消与重启。
- 中途引导（steer/queue）：
  - `session.prompt` 支持 `delivery` 与 `requestId`。
  - 未确认引导显示在输入框上方待处理区。
  - 排队/插话不切断过程面板。
- 网关 `0.1.25` 严格来源过滤：
  - 手机记录只保留 `source.kind === 'user'`。
  - `time-context`、`model-selection` 等 Host 上下文全部过滤并记日志。
- 网关版本区间 `0.1.22` – `0.1.25`，运行时 `android-47` – `android-50`。

### build 2026111802 – 2026111804

- 构建存在，但与 build 1801/1805 之间的具体改动未单独留档。
- 产物和哈希保留在 `dist/` 与 `dist/SHA256SUMS`。
- 该阶段记录涉及网关 `0.1.26` 准备、审计修复合并与重复 x64 构建号递增。

### build 2026111805

- 审计修复合并：
  - Git 远程：`GIT_EXEC_PATH`、真实 `git-remote-http(s)` helper、默认 `.gitconfig`。
  - `dsh` / `dsoffice` PATH shim。
  - LibreOffice WASM Android 回退。
  - Vision 图片输入：Dart/Native/网关三侧。
- 网关 `0.1.26`，运行时 `android-52`。
- x64 模拟器验证：
  - `git ls-remote`。
  - `dsh --version`。
  - `dsoffice capabilities`。
  - docx→PDF。
  - APK 内运行时补丁与无 `.android-wasm.bak`。

### build 2026111806

- Vision 默认开启：
  - 旧配置没有 `vision`/`input` 字段时按支持图片处理。
  - 只有显式 `vision: false` 才保持文本路由。
  - Native `writeModelConfig`、`RuntimeChannel.setModelConfig`、网关 `models.configure` 三侧一致。
- 聊天文件链接可点击：
  - `dsh-resource://file/session/<sid>/<path>`。
  - `sandbox:`。
  - `file://`。
  - 工作区相对路径。
  - 文本/图片在底部弹层预览，图片支持缩放。
- 标准版 arm64/x64 APK 与源码包产出。
- 源码包包含 `PROJECT-STATE.md`。
- 网关 `0.1.27`，运行时 `android-53`。

### build 2026111807

- 网关升级到 `0.1.28`，运行时标记 `dsh-0.2.2-rc.1-android-54`。
- 运行时保护：
  - `@local/dsh-mobile-gateway` 加入 `PROTECTED_PLUGINS`。
  - 新增 `tools/patch_official_bundles.py`。
  - 新增 `tools/verify_plugin_protection.mjs`。
  - `zip_runtime.py --require-protected-plugins` 门禁。
  - gateway 条目和 Bundle 不能被 App/Web/CLI 停用或卸载。
- Gateway 安全：
  - 安装默认只允许已配置索引的 registry 包。
  - 本地路径/file:/git/tarball/自定义 registry 需要显式开启高级来源并二次确认。
  - 安装前校验 expectedName/expectedVersion。
  - 拒绝受保护包。
- Gateway 正确性：
  - `setBundleEnabled`/`setPluginEnabled` 的 `failed`/`overridden` 结果改为错误。
  - 保留 DSH 错误码/details。
  - `setIndexes` 非数组返回 `BAD_REQUEST`。
- 操作生命周期：
  - 同一时间只允许一个插件操作。
  - 操作事件带发起设备并只发给 owner/发起者。
  - spec 凭据脱敏。
  - 15 分钟超时。
  - `lastOperation` 持久化，Host 重启后显示中断状态。
- 载荷优化：
  - `plugins.list` 默认剥离 base64 图标。
  - 支持 `includeEntries`/`includeRows`/`includeIcons`。
  - detail Markdown 截断。
- 插件中心：
  - 内核/受保护/已安装/官方可选/其他分组。
  - 内核条目折叠只读。
  - gateway 卡片明确「手机连接组件」。
  - 停用确认、卸载输入包名确认。
  - 错误统一为友好文案并可复制。
  - 离开进度页后可恢复上次操作。
  - 索引/目录请求竞态和 Discover 空白修复。
  - 高级安装入口。
- 版本维护：
  - 根目录新增 `CHANGELOG.md`，回填到项目开始。
  - `tools/version.py check` 校验当前 app/build 与 CHANGELOG。
  - 标准版/特别版/源码包构建前置 check。
- 验证：
  - 网关 `npm test` 53/53、typecheck 通过。
  - Flutter analyze 0、`flutter test` 83/83。
  - 运行时保护检查全部通过。
  - 标准版 arm64/x64 APK 已构建。

### build 2026111808

- 插件中心收尾：
  - 上次操作横幅只在运行中/失败/24 小时内显示。
  - 官方可选组件继续隐藏平台不支持的条目。
- 标准版 arm64/x64 最终产物。
- 网关 `0.1.28`，运行时 `android-54`。
- 验证：
  - Flutter analyze 0、`flutter test` 83/83。
  - 网关 53/53。
  - 运行时保护 5/5 PASS。

---

## 1.2.0

### build 2026111903（技能管理）

- 网关新增技能 RPC：
  - `skills.list/read/save/delete/setEnabled/install/export/validate`
- App 设置 → 技能：
  - 列表、详情、编辑 `SKILL.md`。
  - 导入/导出 zip。
  - 启停、删除。
- 内置技能：
  - `docx-report`。
  - `git-workflow`。
  - `android-log-triage`。
- 校验：
  - kebab-case 名称。
  - 路径与 zip-slip。
  - 100 文件 / 2 MB / 单文件 512 KB / `SKILL.md` 200 KB / 6 层。
  - frontmatter、base64。
- 导入：临时目录 + 原子 rename，失败回滚。
- 启停：`skills/` ↔ `skills-off/` 原子迁移。
- 删除内置技能写 tombstone，不会在下次启动时复活。
- 网关 `security.maxFrameBytes` 默认从 1 MB 提高到 4 MB。
- 网关 `0.1.29`，运行时 `dsh-0.2.2-rc.1-android-55`。
- 修复：
  - 系统返回键不回传页面结果导致技能列表开关状态陈旧。
  - 导入外层包一层目录的 zip 时本地预检误判缺少根目录 `SKILL.md`。
- 验证：
  - 网关 `npm test` 65/65、typecheck 通过。
  - Flutter analyze 0、`flutter test` 89/89。
  - x64 模拟器：3 个内置技能可见；新建、编辑保存、停用/启用、删除、导入 zip、同名覆盖、导出、文件预览通过。
  - mock 模型调用 `skill` 工具加载 `ui-test-skill`，输出 `SKILL_TOOL_OK`。

### build 2026111904（默认插件索引）

- 插件中心首次打开且本机没有任何索引时，自动写入社区索引 `https://cdn.jsdelivr.net/npm/dsh-plugin-catalog/index.json`（format 1）。
- 写入成功后记录本地标记；用户删除索引后不会自动加回。
- 新增 `docs/PLUGIN_UI.md`：
  - Web Plugins 页配置槽位。
  - 创造模式 `sidebar-left`/`sidebar-right`/`page` 三个落点。
  - DSH Mobile 通过 App 内 WebView 展示插件 UI。
- 验证：
  - Flutter analyze 0、`flutter test` 89/89。
  - x64 模拟器「发现」页写入索引 URL。
  - 测试 AVD 无外网，索引下载在模拟器内失败；宿主机验证 URL 为 format 1（约 4.7 MB）。

### build 2026111905（插件移动端表面 P1）

- 网关 `0.1.30`，运行时 `android-56`。
- 网关新增 `exports["./client"] -> mobile-bridge.js`。
- 新增 `plugins.mobileContributions` 与 `dsh.mobile` schemaVersion 2：
  - `main`（Drawer）。
  - `sessionView`（Chat 更多菜单）。
  - `rightTab`（平板/横屏）。
  - 禁止 URL/path，限制标题、ID、target、数量和保留字。
- bridge 支持 `#dshMobile=…` 片段激活：
  - `main` 走 `ctx.layout.selectPanel`。
  - `sessionView` 走 `uiWorkspace.openSession` + `conversation.view` tab 点击。
  - `rightTab` 走 `ctx.sidebarRight.openTab`。
  - 隐藏 `[data-sidebar-opener]`，发布 `window.__dshMobile` 状态。
- App：
  - Drawer「插件」分组（≤3 条 + 管理/全部页面）。
  - Chat「更多」插件区。
  - `PluginPageHub`。
  - 插件详情「移动端入口」。
  - `DshWebActivity` 标题/徽标/状态/外链拦截。
  - `RuntimeChannel.openPluginSurface`。
- 认证意图使用 URL fragment，而不是查询参数，避免 launch-token 认证 `303 Location: ./` 丢参数。
- 验证：
  - 网关 `npm test` 70/70。
  - Flutter analyze 0、`flutter test` 90/90。
  - `compileDebugKotlin` 通过。
  - x64 模拟器 Drawer「插件」、`DshWebActivity`、WebView `main` 页面通过。
- 发布 runtime 不包含测试插件 `@dsh-mobile-test/mobile-demo`。

### build 2026111906（会话加载状态机与冷恢复）

- 网关 `0.1.31`，运行时 `android-57`。
- `session.follow` 只在收到首帧快照后返回成功。
- `FollowHandle` 新增 `ready`/`isActive`；死订阅不再复用。
- 冷读失败按可重试性最多重试 3 次，指数退避。
- follow 错误分类：
  - `SESSION_CORRUPT`。
  - `SESSION_BUSY`。
  - `SESSION_NOT_FOUND`。
  - `SESSION_INCOMPATIBLE`。
  - `UPSTREAM`。
- `agentPresets` 不再为计算 `locked` 调用 `resolveAgent`。
- 新增 per-session 锁，串行化冷读与预设选择。
- 新增 `session.history`：直接读 `sessionPersistence` 尾部，复用 torn-tail 恢复。
- 新增 `host.flush` RPC；退出本机运行时时先 flush。
- Kotlin `stop()` 的 SIGTERM 等待从 4s 提到 10s。
- App：
  - `_snapshotReceived` + 20s follow 看门狗。
  - `session.error`/follow 失败立即结束全屏 loading。
  - 错误条可点击展开、复制全文。
  - 重试按钮按错误码显示「重新订阅」，并以 `force:true` 重建订阅。
  - 加载失败/只读时禁用发送。
- 验证：
  - 网关 `npm test` 75/75、typecheck 0。
  - Flutter analyze 0、`flutter test` 90/90。
  - x64 模拟器正常冷重进显示历史。
  - 手工破坏会话日志后进入，3 秒内显示完整 `SESSION_CORRUPT`（含路径），不再转圈。
  - 恢复日志后会话正常加载。

### build 2026111908（计划模式与权限级别拆分）

- 权限面板改为 3 个权限项：
  - 变更前确认。
  - 自主模式。
  - 完全访问。
- 计划模式改为独立开关，不再作为第四个权限级别。
- 切换权限级别只发送 `preset`，不再顺带把 `planMode` 设为 `false`。
- 计划模式只通过 `setPlanMode` 单独开关。
- 只读会话（旧 `read-only` preset）显示为独立「只读」项。
- 输入框权限 chip 在计划模式开启时显示「自主模式 · 计划」等组合文案。
- 网关 `permissionState.planAvailable` 同时认可 `agentPresets` 注册表。
- 网关 `0.1.32`，运行时 `dsh-0.2.2-rc.1-android-58`。
- 验证：
  - Flutter analyze 0、`flutter test` 90/90。
  - x64 模拟器面板显示 3 个权限项 + 独立计划开关。
  - 开启计划后 chip 显示「自主模式 · 计划」。
  - 切换权限后计划仍开启，重开面板状态一致。

---

## 1.3.0

### build 2026111910（代码图谱实验功能）

- 新增实验功能「代码图谱」。
- 资产：
  - CodeGraph `1.6.3` 的 JS/WASM 负载。
  - 只保留 `lib/dist`、`lib/node_modules`、`lib/package.json`。
  - 压缩资产约 15 MB。
  - 首次启用解压约 135 MB。
- 运行方式：
  - 复用 DSH 自带 Node 24.22.2。
  - 复用 Termux SQLite FTS5。
  - 不打包官方 Linux 包里的 glibc Node。
  - 不加载平台原生 kernel。
- 运行时：
  - 解压 `codegraph.zip`。
  - 写 `codegraph` 命令 shim。
  - 生成/删除 `codegraph-mcp.yml`。
  - 写入/移除 `$DSH_HOME/AGENTS.md` 使用说明。
  - 组件安装失败时自动关闭开关。
- MCP：
  - DSH 通过 `@deepseek-ai/dsh-mcp-client` 启动本地 MCP server。
  - MCP server 使用空 `cwd`，没有默认项目。
  - Agent 通过 `projectPath` 查询工作区。
- 网关 `0.1.33` 新增：
  - `codegraph.info/status/operation`。
  - `codegraph.init/sync/rebuild/cancel/delete`。
- 索引任务：
  - 单飞。
  - 可取消。
  - 输出阶段日志。
- App：
  - 设置 → 核心 → 代码图谱。
  - 默认关闭。
  - 总开关。
  - 工作区索引状态（符号/文件/大小/最后索引）。
  - 建立/同步/重建/删除索引。
  - 索引总占用、组件缓存。
  - 诊断信息、Host 日志。
  - 工作区页在启用时显示「代码图谱」图标。
- 关闭语义：
  - 全局关闭删除 MCP overlay。
  - 重启 DSH 后 CodeGraph 进程和 `mcp__codegraph__codegraph_explore` 工具消失。
  - 已有 `.codegraph/` 索引保留。
  - 组件缓存保留，可单独删除；下次启用重新解压。
- 验证（x64 模拟器）：
  - CodeGraph 1.6.3 可执行。
  - `node:sqlite` FTS5 建表成功。
  - 2 文件项目：init 895ms；完整 UI 路径 4.6s。
  - 84 文件项目：22.6s，DB 11.9 MB。
  - 单文件增量 sync：2.1s。
  - MCP 握手后模型工具列表出现 `mcp__codegraph__codegraph_explore`。
  - mock 模型调用返回源码，最终输出 `MCP_TOOL_OK`。
  - 关闭后重启：MCP 进程和工具消失，已有索引保留。
  - 聊天过程行显示「代码图谱 · greet main · 0.5s」。
  - 设置页显示 7 符号 / 2 文件 / 192 KB，组件缓存 134.9 MB。
- 门禁：
  - Flutter analyze 0。
  - Flutter tests 90/90。
  - 网关 tests 77/77。
  - `tools/version.py check` OK。

---

## 1.3.1

### build 2026112001（上下文用量增加会话性能）

- 「上下文用量」底部新增「会话性能」卡片。
- 数据来源：DSH 自带 `sessionStats` 投影，不新增网关 RPC。
- 显示字段：
  - 首 token 平均用时：`ttftMs / ttftSteps`。
  - 输出速度：`decodeTokens / (decodeMs / 1000)`，单位 tok/s。
  - 模型耗时：`llmMs`。
  - 工具耗时：`toolMs`。
  - 解码耗时：`decodeMs`。
  - 轮次 / 步骤：`turns / steps`。
- 字段为 0 或投影缺失时显示「—」。
- 网关 `0.1.33`，运行时 `dsh-0.2.2-rc.1-android-59`。
- 验证：
  - Flutter analyze 0；`flutter test` 90/90。
  - x64 模拟器打开已有会话的「上下文用量」，显示首 token 平均 745 ms、模型耗时 1.6 s、工具耗时 566 ms、解码耗时 86 ms、轮次/步骤 1/2。
  - 该 mock 会话未上报输出 token，因此输出速度显示「—」；真实供应商上报 usage 时按公式显示 tok/s。

## 当前标准版产物

| 产物 | SHA-256 |
|---|---|
| `dist/dsh-mobile-standard-v1.3.1-build2026112001-arm64.apk` | `0aeefe0696f68faaaf35ac997e3de348b91f13f5974b87a1c1cf299b872900b1` |
| `dist/dsh-mobile-standard-v1.3.1-build2026112001-x64.apk` | `c39c4bdf53bc0d92d94cc054d7c2b12c9ad344754e0c9ede3c78d7c4a99785c7` |
| `dist/dsh-mobile-source-v1.3.1-build2026112001.zip` | 见同名 `.sha256`（源码包包含本文件，避免自引用哈希） |

版本：app `1.3.1` / build `2026112001` / 网关 `0.1.33` / 运行时 `dsh-0.2.2-rc.1-android-59`。

## 未留档与未验证

- 1.0.0 早期为固定命名 APK，部分构建没有逐项变更留档。
- 1.1.0 的 build 2026111802 – 2026111804 构建存在，具体改动未单独留档。
- 最新 1.3.0 arm64 尚未在 vivo 真机安装验证。
- CodeGraph 未测大项目（1k+ 文件）和真机长时间前台索引。
- CodeGraph 文件监听只验证了 `fs.watch` 探针和手动 sync；自动增量同步、陈旧横幅未在真机逐项验收。
- CodeGraph「重建索引」「删除索引」「清理全部索引」UI 尚未逐项点击验收；网关/CLI 路径已实现。
