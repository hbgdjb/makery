# DSH Mobile 完整高级设置与原生插件中心方案

> 这份文档是给实现 AI / 工程师的施工说明。目标不是“再包一层 WebView”，而是把当前依赖 DSH Web UI 的插件安装、卸载、索引、详情和高级设置迁到原生 Flutter UI；DSH Web UI 只保留为插件专属配置和异常兜底。
>
> 先读第 1 节“现状审计”和第 5 节“技术架构”，再按第 9 节分阶段实施。第 0 节是硬约束。
>
> **v2（2026-11-17）**：安装路线改为三级优先级——A. DSH 运行时 API → B. DSH CLI → C. profile+pnpm 兼容层；C 只作兜底，不再是默认。补充“准热插拔”边界（不追求 Host 不重启的真热插拔）；P0 决策门按 A/B/C 严格顺序选择。
>
> **实施状态（2026-11-18）**：P0 已完成，结论为路线 A，证据见 [`../PLUGIN_API_PROBE.md`](../PLUGIN_API_PROBE.md)。P1 已实现（设置首页 2.0 骨架 + 原生只读插件中心）。P2 已实现（原生安装/更新/卸载/取消/索引/Discover/详情），Windows 本机 Host 验证通过；Android 真机待验收。P3+ 未开始。

---

## 0. 给实现 AI 的指令

1. **不要重写 DSH 内核，不要修改 `@deepseek-ai/dsh-*` 的源码。** 本项目只改 `app/`（Flutter + Android Kotlin）和 `plugin/`（`@local/dsh-mobile-gateway`）。
2. **不要用 WebView 自动化、JS 注入、模拟点击来实现插件安装。** 这套 UI 会随 DSH Web 改版失效，而且无法可靠处理失败回滚。
3. **不要删除 `DshWebActivity`。** 它是插件专属配置、未适配页面和故障排查的兜底入口；只是不再放在设置首页的主路径上。
4. **不要把插件安装做成“直接改 `package.json` 不跑 pnpm”。** 依赖树、lockfile、node_modules 必须由 pnpm 维护。
5. **默认禁止安装脚本。** 第三方插件以本机权限运行，`pnpm add` 必须默认带 `--ignore-scripts`；需要原生编译或 postinstall 的插件在移动端视为不兼容，明确报错，不要静默放行。
6. **安装/卸载/更新必须在 Host 停止时改 profile。** 不要在 DSH Host 正在运行时 `pnpm add/remove` 它自己的 `node_modules`。
7. **任何 profile 写入前先备份。** 失败必须回滚到上一份 `package.json`、`pnpm-lock.yaml`，并重新启动 Host；不能让用户停在“Host 起不来”的状态。
8. **只允许卸载本 App 记录过的用户插件。** 内置 bundle、`@local/dsh-mobile-gateway`、DSH 运行时依赖一律只读。官方/内置条目即使出现在 `dependencies` 里也不能卸载。
9. **不要新增 Android 权限。** 插件安装不需要 `MANAGE_EXTERNAL_STORAGE`，也不需要 SAF；profile 在 App 私有目录。
10. **远程连接保持关闭。** `AppController.remoteEnabled == false` 的现状不要改；本方案只服务本机模式。
11. **不要引入新的状态管理库。** 继续用现有的 `ChangeNotifier` + `StatefulWidget` + `MobileClient`。
12. **所有文件/进程操作放到后台线程。** 不要在 Flutter UI isolate 或 Android 主线程做 pnpm、递归统计目录大小、zip 导出。
13. **先探测再实现。** DSH 0.2.2 的插件索引格式、`pluginManager` 的完整方法、Web UI 的插件 HTTP 接口都没有在本仓库中公开；第 9 节 P0 必须先做能力探测，不能凭猜测写死。
14. **安装路线按优先级选择：A. DSH 运行时自带 API（最优先）→ B. DSH CLI（`dsh plugin add/remove`，次优先）→ C. profile + pnpm 兼容层（仅当前两者不可用时）。** 不要跳过 A/B 直接写 C；C 的具体规则见第 5.3 节。任何情况下都不要退回去做 WebView 自动化。
15. **每阶段结束都要跑 `flutter analyze`、`flutter test`、`plugin` 的 `pnpm test` 和 `pnpm run typecheck`，并在报告里贴结果。**

---

## 1. 现状审计

### 1.1 一句话结论

当前原生 UI 只覆盖了“已安装插件的开关”；**安装/卸载/更新、插件索引、Discover、插件详情、插件专属配置，以及网关/工具/诊断等高级设置仍然依赖 DSH Web UI**。下一步的正确形态是：

- **插件中心**：原生完成“已安装 / 发现 / 索引 / 详情 / 安装 / 更新 / 卸载 / 启用停用 / 失败回滚”。
- **设置 2.0**：原生完成“运行时、模型、工作区存储、新会话默认、工具与权限、通知后台、日志诊断、外观”。
- **DSH Web UI**：只保留“插件专属配置表单”和“上游实验页面”的兜底入口，不再作为主流程。

### 1.2 原生已经覆盖的能力

| 能力 | 现状 | 代码位置 |
|---|---|---|
| 本机运行时安装/启动/停止/重启 | 已原生 | `app/lib/core/runtime/runtime_controller.dart`、`RuntimeChannel.kt` |
| 模型服务（供应商/端点/Key/探测/保存） | 已原生 | `app/lib/features/models/model_settings_page.dart` |
| 本地模型下载/校验/删除/设备预检 | 已原生 | `app/lib/features/models/local_models_page.dart` |
| 工作区创建/切换/自动分配 | 已原生 | `app/lib/features/workspace/workspace_page.dart`、`app_controller.dart` |
| 会话级模型选择、Agent 预设、权限/计划模式 | 已原生 | `app/lib/features/chat/chat_page.dart` |
| 插件/实验 bundle 的启用停用 | 已原生，仅开关 | `app/lib/features/plugins/plugins_page.dart` |
| 电池优化/厂商后台/自启动/开发者选项 | 已原生跳转 | `settings_page.dart`、`RuntimeChannel.kt` |
| 主机日志查看 | 已原生，弹窗只读 | `settings_page.dart` |
| 主题外观 | 已原生 | `ui/theme.dart`、`ui/widgets.dart` |

### 1.3 仍然依赖 DSH Web UI 的能力

| 能力 | 当前入口 | 代码事实 |
|---|---|---|
| 安装/卸载插件 | 设置 →「DSH 高级设置（Web）」 | `settings_page.dart:120-128`、`:310`；`_openDshWeb()` 读取 `connect.webUrl` 后用 `DshWebActivity` 打开 |
| 插件市场/Discover | WebView 侧栏 → Plugins | `docs/ACCEPTANCE.md:120`、`:129`；验收要求出现 Built-in plugin settings / Experimental plugins / Custom plugin indexes |
| 自定义插件索引 | WebView | 同上 |
| 插件详情、README、版本、配置 | WebView | 原生插件页只读 `plugins.list` |
| 插件安装后的失败处理/回滚 | 无原生实现 | `DshWebActivity.kt` 只是 WebView，没有 JS bridge |
| 网关 features/terminal allowlist/上传上限/审计 | 无 UI | `plugin/src/config.ts` 定义了完整 schema，但 App 没有暴露 |
| 运行时 profile、端口、存储占用、依赖重建 | 无 UI | `DshRuntime.kt` 有内部路径和 `provisionPlugins()`，没有查询接口 |
| 审计日志查看/导出 | 无 UI | `plugin/src/audit.ts` 只被配对面板使用 `tail(80)` |
| 新会话默认预设/默认权限 | 无全局设置 | 当前只能在每个会话里手动切换 |

### 1.4 关键代码事实（实现时不要违背）

1. **插件列表 RPC 只有三个方法。** `plugin/src/protocol.ts:50-52` 只有 `plugins.list`、`plugins.setBundleEnabled`、`plugins.setPluginEnabled`；没有 install/uninstall/update/catalog/index/detail/config。
2. **网关只是转发 `pluginManager` 的三个方法。** `plugin/src/session-bridge.ts:624-641`：
   ```ts
   const manager = this.pluginManager();
   const [bundles, plugins] = await Promise.all([
     manager.listBundles?.(),
     manager.listPlugins?.(),
   ]);
   return { bundles: bundles ?? [], plugins: plugins ?? [] };
   ```
   启用停用分别调用 `manager.setBundleEnabled(name, enabled)`、`manager.setPluginEnabled(id, enabled)`。
3. **原生插件页明确把安装/卸载留给 Web。** `plugins_page.dart:185`：
   > “这些开关直接作用于本机 DSH Host，不需要进入另一个界面。安装/卸载新插件仍可在 DSH 高级设置中完成。”
4. **WebView 入口没有桥。** `DshWebActivity.kt` 只启用 JS/DOM storage/database/cookies，加载 `EXTRA_URL`，`onBackPressed` 回退历史；没有 `addJavascriptInterface`、没有网络拦截、没有回调。
5. **本机 profile 的真实位置。** `DshRuntime.kt`：
   - `root = filesDir/dsh`
   - `runtimeDir = root/runtime`
   - `dshDir = runtimeDir/dsh`
   - `homeDir = runtimeDir/home`
   - profile = `homeDir/.dsh/profiles/local`
   对应文档口径 `files/dsh/runtime/home/.dsh/profiles/local`。
6. **pnpm 已经在 App 内可用。** `DshRuntime.linkAll()` 把 `libpnpm.so` 链到 `bin/pnpm`；`buildEnvironment()` 设置 `HOME`、`PATH`（含 `binDir`）、`LD_LIBRARY_PATH`、`PNPM_HOME`、`DSH_PNPM_JS`、证书变量。`provisionPlugins()` 已经用这套环境在 profile 里执行 `pnpm install --prefer-offline`。
7. **App 升级会保留用户插件。** `DshRuntime.mergeProfileSupport()` 合并 staged 与 live 的 `dependencies`，并把 staged 官方 bundles 在前、用户新增 bundles 在后合并进 `dsh.profile.bundles`。原生安装写入的内容只要格式正确，升级不会丢。
8. **Host 是 App 进程的子进程。** `DshRuntime.start()` 用 `ProcessBuilder(nodePath, entry, --profile local, ...)` 启动；`DshRuntimeService` 是 `specialUse` 前台服务，`onDestroy()` 会 `stop()` Host。安装期间可以利用这个前台服务保活，但要加“维护模式”避免服务自动把 Host 又拉起来。
9. **App 当前只做本机模式。** `AppController.remoteEnabled = false`（`app_controller.dart:20`），设置页隐藏远程连接/地址/指纹。新 UI 不要重新暴露远程配置。
10. **设置页是纯分组列表。** `settings_page.dart` 用 `_group()` + `_row()` 手写卡片；没有通用设置组件。新 UI 应先抽组件，再迁移页面，避免一次性重写导致回归。
11. **共享视觉组件已存在。** `ui/theme.dart` 的 `AppPalette` 是黑白语义色（浅色 bg `#F5F5F5`、surface `#FFFFFF`、text `#0B0B0B`；深色 bg `#000000`、surface `#191919`）；`ui/widgets.dart` 有 `CircleIconButton`、`BrandMark`、`StatusDot`、`SectionHeader`、`EmptyState`、`SheetHandle`、`SheetAction`、`showAppearanceSheet`。新 UI 必须复用，不要引入彩色强调色。
12. **现有插件的字段是弱类型。** `plugins_page.dart` 对 `name`、`packageName`、`moduleName`、`entryId`、`version`、`description`、`meta.description`、`availability`、`readOnlyReason`、`listedByDefault`、`enabled` 都做了兜底。新模型也要允许字段缺失，不能假设 DSH 一定返回。
13. **新会话当前不应用全局默认。** `AppController.createSession()`（`app_controller.dart:411-439`）只做 `client.createSession(cwd: ...)`，没有设置预设/权限。全局默认需要在创建后通过现有 RPC 应用。
14. **审计日志只给面板用了 80 行。** `PairingPanel` 调 `audit.tail(80)`；没有 RPC 暴露给 App。
15. **网关配置有完整 schema，但没有持久化覆盖层。** `plugin/src/config.ts` 的字段包括 `features.files/terminal/notifications`、`terminal.allowedCommands`、`limits.maxUploadBytes`、`audit.enabled/content` 等；这些值目前只从 DSH 传入的 `rawConfig` 读取。

### 1.5 路线分层：哪些是 DSH 原生，哪些是兼容层

| 能力 | 路线 | 是否 DSH 原生 |
|---|---|---|
| 插件列表、启用/停用 | 网关转发 `pluginManager.listBundles/listPlugins/setBundleEnabled/setPluginEnabled` | 是 |
| 会话 Agent 预设、权限/计划模式 | `agentPresets` / `permissionPresets` 的 select/set | 是 |
| 模型配置 | DSH `settings` / `credentials` | 是 |
| 文件、终端、审批桥 | DSH 对应服务 | 是 |
| 插件安装/卸载/更新 | A：`pluginManager.install/remove`（若存在）；B：`dsh plugin add/remove`；C：profile + pnpm | A/B 是；C 是 DSH 兼容层，不是 DSH 安装 API |
| 插件索引/Discover | 网关拉取索引 JSON；若 P0 确认 DSH 索引接口则复用 | 视 P0 结论；否则自建 |
| 插件专属配置 | P2 先走 DSH Web；P3 看 DSH 是否提供配置 API | 暂时是 DSH Web；未来视 API |
| 新会话默认 | App 存偏好，创建后调 DSH `selectAgentPreset` / `setPermission` | 偏好是自建，执行是 DSH 原生 |
| 网关 features/终端白名单/上传上限/审计 | 自有 gateway 插件 + `mobile-settings.json` 覆盖 | 不是 DSH 核心，属于本网关层 |
| 设置 UI、插件中心、存储统计、诊断导出 | Flutter + Kotlin | 不是 DSH 能力，移动端自建 |

**结论：**

- **运行时能力尽量走 DSH 原生**：列表、开关、预设、权限、模型、文件/终端/审批。
- **安装/卸载优先找 DSH 原生入口**：A（运行时 API）> B（CLI）> C（profile+pnpm）。C 不是“外挂”，但也不是 DSH 暴露的安装接口，必须按兼容层对待，承担 DSH 版本变化风险。
- **UI 和移动端设置是我们自己的层**：DSH 不提供，也不应该为了“纯原生”把这些塞进 DSH。
- **不做真热插拔**：DSH 的 bundle 在 Host 启动时加载，Node 模块缓存/原生模块/Cordis 服务图无法安全卸载；只做“App 不退出、只重启 Host”的准热插拔。详见 5.4.1。

---

## 2. 目标与非目标

### 2.1 目标

1. **原生插件中心**：已安装列表、启用停用、详情、版本、来源、更新检查、安装、卸载、索引管理、Discover、失败回滚。
2. **原生高级设置**：运行时信息、模型服务、工作区与存储、新会话默认、工具与权限、通知与后台、日志与诊断、外观。
3. **设置首页重构**：从“一列入口 + Web 兜底”变成“状态卡 + 分组 + 页面级详情”。
4. **可恢复**：插件安装失败、Host 起不来、断网、空间不足，都能回到安装前状态并重新连接。
5. **可测试**：核心逻辑（profile 修改、bundle 合并、保护名单、回滚、配置校验）有纯逻辑测试；UI 有 widget 测试；真机有验收清单。
6. **不增加权限、不依赖远程、不修改 DSH 内核。**

### 2.2 非目标

- 不做插件市场的内容审核、评分、评论、下载统计。
- 不做插件签名体系（如果 DSH 索引没有签名，原生 UI 也不能伪造）。
- 不把 DSH Web UI 的所有页面都重做；只做移动端高频、稳定、有明确数据来源的部分。
- 不在本方案里实现工作区 A 路线（外置存储卷选择）；它单独实施，但设置页要预留“工作区与存储”入口。
- 不实现远程配对/地址/证书管理；`remoteEnabled` 保持 false。
- 不做插件热更新。安装/更新后统一重启 Host。

---

## 3. 信息架构（IA）

### 3.1 设置首页 Settings 2.0

```text
┌──────────────────────────────────────────┐
│ ←  设置                                  │
│                                          │
│ ┌──────────────────────────────────────┐ │
│ │ ● 本机 DSH 运行中        v0.2.2      │ │
│ │ 127.0.0.1:9450 · 已连接              │ │
│ │ [重启]  [日志]  [诊断]               │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 核心                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 模型服务            供应商/端点/Key › │ │
│ │ 插件中心            12 已安装 · 2 可更新 › │
│ │ 工作区与存储        默认 · 外置卷     › │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 行为                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 新会话默认          标准 · 确认模式   › │ │
│ │ 工具与权限          文件/终端/上传    › │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 系统                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 通知与后台          电池/自启动       › │ │
│ │ 开发者选项          系统页面          › │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 诊断                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 日志与诊断          Host/网关/审计    › │ │
│ │ 运行时信息          版本/路径/端口    › │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 外观                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 主题                跟随系统          › │ │
│ └──────────────────────────────────────┘ │
└──────────────────────────────────────────┘
```

要点：

- **移除**首页的「DSH 高级设置（Web）」行；Web 入口移到「插件中心 → 右上角 ⋯ → 在 DSH Web 中打开」和「日志与诊断 → 高级工具」。
- 顶部的运行时状态卡是唯一“当前状态”入口；点按进入「运行时信息」。
- 「插件中心」右侧显示 `已安装数量 · 可更新数量`；没有更新时不显示后半句。
- 「工作区与存储」合并现有工作区页和存储占用；A 路线实施后在这里加“存储卷”。
- 「新会话默认」是本方案新增的 App 级偏好，只影响新建会话。
- 远程相关分组在 `AppController.remoteEnabled == false` 时完全不渲染。

### 3.2 插件中心

```text
┌──────────────────────────────────────────┐
│ ←  插件中心                    ⋯         │
│ [搜索插件、索引...]                       │
│                                          │
│ ┌ 已安装 ─┬─ 发现 ─┬─ 索引 ┐              │
│                                          │
│ 系统 Bundle                              │
│ ┌──────────────────────────────────────┐ │
│ │ DSH Core                 内置 · 只读 │ │
│ │ Agent Teams              内置 · [开] │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 已安装 Bundle                            │
│ ┌──────────────────────────────────────┐ │
│ │ @scope/dsh-plugin-x      v1.2.3  [开]│ │
│ │ 一句话描述                可更新 ›   │ │
│ └──────────────────────────────────────┘ │
│ ┌──────────────────────────────────────┐ │
│ │ @local/dsh-mobile-gateway v0.1.20    │ │
│ │ 本机网关 · 受保护          [开] ›    │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 插件条目                                 │
│ ┌──────────────────────────────────────┐ │
│ │ file-bridge              [开]        │ │
│ │ terminal-bridge          [开]        │ │
│ └──────────────────────────────────────┘ │
└──────────────────────────────────────────┘
```

「发现」：

```text
┌──────────────────────────────────────────┐
│ 发现                                     │
│ [索引: 全部 ▾]                           │
│ ┌──────────────────────────────────────┐ │
│ │ 插件标题                 v1.4.0       │ │
│ │ 作者 · 一句话描述                     │ │
│ │ [安装] 或 [更新] 或 [已安装]          │ │
│ └──────────────────────────────────────┘ │
└──────────────────────────────────────────┘
```

「索引」：

```text
┌──────────────────────────────────────────┐
│ 索引                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 官方实验索引                          │ │
│ │ https://.../index.json               │ │
│ │ 42 个插件 · 2 分钟前    [刷新] [删除] │ │
│ └──────────────────────────────────────┘ │
│ [+ 添加索引]                             │
└──────────────────────────────────────────┘
```

「插件详情」：

```text
┌──────────────────────────────────────────┐
│ ←  插件详情                    ⋯         │
│ ┌──────────────────────────────────────┐ │
│ │ [icon] 插件标题        v1.2.3        │ │
│ │ @scope/dsh-plugin-x                   │ │
│ │ 作者 · MIT · 主页                     │ │
│ │ [已启用]  [可更新]  [第三方]          │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 启用                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 在本机 DSH 中启用          [开关]    │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 说明                                     │
│ README 渲染（Markdown）                   │
│                                          │
│ 配置                                     │
│ ┌──────────────────────────────────────┐ │
│ │ 该插件暂未提供原生配置                 │ │
│ │ [在 DSH Web 中配置]                   │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ 危险操作                                 │
│ ┌──────────────────────────────────────┐ │
│ │ 卸载插件                              │ │
│ └──────────────────────────────────────┘ │
└──────────────────────────────────────────┘
```

### 3.3 高级设置页面

| 页面 | 内容 | 数据来源 |
|---|---|---|
| 新会话默认 | 默认 Agent 预设、默认权限模式、默认计划模式 | 新增 `presets.list`、`permissions.catalog` + App 偏好 |
| 工具与权限 | 文件、终端、通知开关；终端命令白名单；上传上限；审计内容 | 新增 `gateway.settings.get/set` |
| 工作区与存储 | 默认工作区、外置卷、占用统计、清理缓存、重建依赖 | 现有工作区 + 新增 Native `storageInfo` |
| 运行时信息 | 版本、profile 路径、Host 端口、Web 端口、运行时长、重启/重装 | Native `runtimeInfo` |
| 日志与诊断 | Host 日志、网关审计、插件操作记录、导出诊断包 | Native `runtime.logs` + 新增 `diagnostics.audit` + 导出 |
| 通知与后台 | 现有电池优化/后台耗电/自启动；通知开关说明 | 现有 Native 跳转 |
| 外观 | 现有主题选择 | 现有 |

### 3.4 路由表

| 路由/页面 | 入口 | 说明 |
|---|---|---|
| `SettingsHomePage` | 会话首页右上角设置 | 替换现有 `SettingsPage` 的根，内部可复用 `_row` 组件 |
| `PluginCenterPage` | 设置 → 插件中心 | 三个 Tab |
| `PluginDetailPage` | 已安装/发现条目 | 详情、README、配置、卸载 |
| `PluginIndexesPage` | 插件中心 → 索引 | 索引增删改查 |
| `PluginInstallFlow` | 发现/详情/索引 | 全屏安装进度页，不可误触返回 |
| `AgentDefaultsPage` | 设置 → 新会话默认 | App 级偏好 |
| `ToolsSettingsPage` | 设置 → 工具与权限 | 网关配置覆盖 |
| `WorkspaceStoragePage` | 设置 → 工作区与存储 | 现有工作区 + 存储 |
| `RuntimeInfoPage` | 设置状态卡 / 运行时信息 | 版本、路径、端口、重启 |
| `DiagnosticsPage` | 设置 → 日志与诊断 | 日志 Tab、导出 |
| `NotificationSettingsPage` | 设置 → 通知与后台 | 现有系统跳转 + 说明 |

---

## 4. 详细功能规格

### 4.1 插件中心

#### 4.1.1 已安装

**数据合并规则：**

1. 调 `plugins.list` 拿运行中的 `bundles` 和 `plugins`（现有 RPC，保持兼容）。
2. 调 Native `pluginProfile` 拿 profile 的 `package.json` 依赖、`dsh.profile.bundles`、本 App 的 `plugin-manifest.json` 清单（`files/dsh/plugin-manifest.json`）、node_modules 中每个包的基础元数据（版本、description、author、homepage、license）。
3. 合并键：优先 `bundle.name` / `packageName`；插件条目用 `entryId`。
4. 运行中列表负责 `enabled`、`readOnlyReason`、`availability`、`listedByDefault`；profile 负责 `installedAt`、`spec`、`source`、`uninstallable`。
5. 两边不一致时：
   - profile 有、运行中无：显示「已安装，未加载」+「查看日志」；不要当作未安装。
   - 运行中有、profile 无：显示「随运行时内置」+ 只读。
6. 字段缺失一律兜底，不抛异常。

**分组：**

- 「系统 Bundle」：`availability == 'installation'` 或 `shipped == true` 或受保护名单。
- 「已安装 Bundle」：profile 中有依赖、且是本 App 或用户安装的 bundle。
- 「插件条目」：`plugins.list` 的 `plugins`，用于细粒度开关。

**行交互：**

- 点击行 → 详情。
- 开关 → 现有 `setBundleEnabled` / `setPluginEnabled`；操作中禁用开关并显示 16px 进度圈；成功后刷新，失败回滚开关状态并提示。
- 长按/右滑不实现，避免误操作。

**排序：**

1. 有更新 > 运行中 > 已停用；
2. 受保护/内置在前；
3. 同组按名称 `case-insensitive` 排序。

#### 4.1.2 发现

**数据来源：**

- 已配置索引的聚合目录（见 4.1.3）。
- 没配索引时显示空态：
  - 标题：「还没有插件索引」
  - 说明：「添加一个 HTTPS 索引，或从包名安装已知插件。」
  - 按钮：「添加索引」「从包名安装」。
- 「从包名安装」是 P2 的兜底入口，输入 `@scope/pkg@1.2.3`，走同一套安装流程；必须显示风险确认。

**搜索：**

- 本地过滤：名称、标题、描述、作者、tags。
- 不调用远程搜索接口，避免索引协议不确定。
- 输入防抖 200ms；空结果有明确空态。

**排序：**

- 已安装 > 可更新 > 未安装；
- 官方/已验证 > 第三方；
- 名称排序。

**安装按钮状态：**

| 状态 | 文案 | 行为 |
|---|---|---|
| 未安装 | 安装 | 打开确认 → 安装流程 |
| 已安装同版本 | 已安装 | 禁用；点击进详情 |
| 已安装旧版本 | 更新 | 打开确认 → 更新流程 |
| 安装中 | 安装中… | 禁用 |
| 不兼容 | 不兼容 | 禁用；点击显示原因（如 engines.dsh 不匹配） |

#### 4.1.3 索引

**索引模型：**

```json
{
  "id": "idx_...",
  "name": "官方实验索引",
  "url": "https://example.com/dsh-plugins.json",
  "enabled": true,
  "lastFetchedAt": 1730000000000,
  "lastError": null,
  "pluginCount": 42
}
```

**行为：**

- 添加：URL 必须 `https://`；仅 debug 构建允许 `http://127.0.0.1` / `http://10.0.2.2`。
- 拉取：由网关 RPC `plugins.catalog` 代理（Node `fetch`，避免 CORS 和 TLS 差异）；Native 不直接发 HTTP。
- 校验：响应必须是 JSON；条目必须有 `name`；版本必须是字符串；限制响应大小（如 2MB）和条目数（如 2000）。
- 刷新：单索引刷新；失败保留上一次成功缓存，显示 `lastError`，不要把列表清空。
- 删除：二次确认；删除索引不卸载已安装插件。
- 排序：用户可拖动排序；P2 先按添加顺序。
- 缓存：App 本地保存最后一次成功目录（`SharedPreferences` 或 `plugin-index-cache.json`），离线时展示缓存并标注「离线缓存」。

**兼容策略：**

- P0 探测 DSH Web UI 的「Custom plugin indexes」实际格式。
- 如果格式简单且稳定，`plugins.catalog` 直接解析 DSH 格式。
- 如果格式未知/不稳定，使用 4.1.7 的 fallback schema；不要同时维护两套解析器，选一套并在文档中记录。

#### 4.1.4 详情

**数据来源：**

- `plugins.detail`（新增）或 Native 读取 `profile/node_modules/<name>/package.json` + `README.md`。
- 运行中状态来自 `plugins.list`。
- 更新信息来自 `plugins.checkUpdates` 或本地缓存目录。

**展示：**

- Hero：图标（有则显示，否则首字母块）、标题、包名、版本、作者、license、主页。
- 徽章：内置 / 第三方 / 已启用 / 可更新 / 只读 / 不兼容。
- README：`flutter_markdown` 已存在，直接渲染；限制高度/可滚动；图片加载失败要有占位。
- 配置：
  - P2：显示「该插件暂未提供原生配置」+「在 DSH Web 中配置」。
  - P3：如果 `plugins.detail` 返回 `configSchema`，用 schema 生成表单；否则保持 Web 兜底。
- 危险操作：卸载（仅 `uninstallable == true`）。
- 更新：仅 `hasUpdate == true` 且非只读。

**卸载确认文案：**

> 卸载会从本机 DSH profile 移除该插件及其依赖，并重启本机 DSH。工作区文件、会话和模型配置不会删除。

需要输入包名最后一段或勾选确认（二选一，推荐勾选 + 红色按钮）。

#### 4.1.5 安装 / 更新 / 卸载流程

**统一入口：**

```dart
final op = await controller.plugins.install(
  spec: '@scope/pkg@1.2.3',
  expectedName: '@scope/pkg',
  allowScripts: false,
);
```

**全屏进度页 `PluginInstallFlowPage`：**

- 不可下拉关闭；返回键在 `writingProfile` 之前可取消，之后只显示「请稍候」。
- 步骤列表：
  1. 检查空间与网络
  2. 停止本机 DSH
  3. 备份 profile
  4. 下载并安装依赖
  5. 写入 bundle 清单
  6. 启动本机 DSH
  7. 验证插件加载
- 当前步骤显示 spinner + 文案；已完成步骤显示勾；失败步骤显示红色感叹号。
- 底部：进度百分比、错误详情折叠、取消/重试/查看日志。
- 成功后：显示「安装完成」+ 插件名/版本 +「返回插件中心」；自动刷新列表并重连。
- 失败后：显示错误码、简短原因、「已回滚到安装前」；提供「查看日志」「重试」。
- 安装期间 App 连接会断开，这是预期；进度页由 Native EventChannel 驱动，不依赖 WS。

**更新：**

- 与安装同一条状态机，`kind = update`；先记录旧版本，失败回滚到旧版本。
- 更新前检查 `engines.dsh`；不匹配直接拒绝，不进入安装。

**卸载：**

- 停止 Host → 备份 → `pnpm remove <name>` → 从 `dsh.profile.bundles` 移除 → 从 manifest 移除 → 启动 Host → 验证。
- 卸载后如果 `node_modules` 里还有残留，不手动删；交给 pnpm。
- 卸载不删除工作区、会话、插件自己的数据目录（除非插件声明了数据目录，P3 再考虑）。

#### 4.1.6 插件配置

P2 不做通用配置表单，原因：

- DSH 插件配置的存储位置和 schema 未在本仓库公开。
- 贸然编辑 `dsh.yml` / `cordis.yml` 可能破坏 Host 启动。

P3 的条件：

- P0 能确认 DSH 提供稳定的 `pluginManager` 配置读写 API，或插件 packages 声明了可读的 config schema。
- 如果只能读不能写，详情页展示只读配置。
- 如果配置写入需要重启，明确提示。

**P2 详情页配置区文案：**

> 该插件暂未提供原生配置。你仍然可以在 DSH Web 中修改它的专属设置。

按钮：「在 DSH Web 中打开」→ `DshWebActivity` 打开 `connect.webUrl`。这是唯一保留的 Web 主路径。

#### 4.1.7 索引 fallback schema

仅在 P0 确认 DSH 索引格式不可直接复用时使用。**不要把它说成 DSH 官方格式。**

```json
{
  "schemaVersion": 1,
  "name": "Team DSH Plugins",
  "plugins": [
    {
      "name": "@scope/dsh-plugin-x",
      "title": "Plugin X",
      "description": "一句话描述",
      "author": "Team",
      "homepage": "https://example.com",
      "license": "MIT",
      "tags": ["files", "search"],
      "versions": [
        {
          "version": "1.2.3",
          "spec": "@scope/dsh-plugin-x@1.2.3",
          "publishedAt": "2026-11-01T00:00:00Z",
          "engines": { "dsh": ">=0.2.1 <0.3.0" }
        }
      ]
    }
  ]
}
```

解析规则：

- `name` 必填，必须匹配 npm 包名正则。
- `versions` 至少一项；取最高 semver 作为 `latestVersion`。
- `spec` 缺省用 `${name}@${version}`。
- `engines.dsh` 只做展示和粗判，不实现完整 semver（除非引入依赖；优先用简单范围比较，P3 再完善）。
- 未知字段保留，不报错。

---

### 4.2 高级设置

#### 4.2.1 新会话默认

**为什么需要：**

当前每个会话都要手动切预设/权限。用户希望“新建会话默认就是某种工作方式”。

**实现方式：**

- App 级偏好，不改 DSH 全局配置：
  - `default_agent_preset`（string，空 = 不设置）
  - `default_permission_preset`（string，空 = 不设置）
  - `default_plan_mode`（bool，默认 false）
- 进入页面时通过新增 RPC 拉取可选目录：
  - `presets.list` → `{ presets: [...] }`
  - `permissions.catalog` → `{ presets: [...], planAvailable: bool }`
- 保存到 `SharedPreferences`。
- `AppController.createSession()` 创建成功后，依次：
  ```dart
  if (preset != null) await client.selectAgentPreset(id, preset);
  if (permission != null || planMode) {
    await client.setPermission(id, preset: permission, planMode: planMode);
  }
  ```
  每一步独立 try/catch；失败只记录，不阻塞会话创建。首轮 prompt 之前应用即可。
- 文案：「只影响新建会话，不改变已有会话。」
- 如果 `presets.list` / `permissions.catalog` 不可用（旧网关），页面显示「当前运行时暂不支持」，不阻塞其他设置。

**注意：**

- `selectAgentPreset` 在首轮后锁定；新建会话创建后立刻调用，合法。
- `setPermission` 的 `planMode` 只有 `planAvailable == true` 时显示开关。
- 不要在设置页创建临时会话来探测预设。

#### 4.2.2 工具与权限

**可编辑项（只暴露安全的网关配置）：**

| 配置 | UI | 默认 | 说明 |
|---|---|---|---|
| `features.files` | 开关 | true | 关闭后文件桥不可用 |
| `features.terminal` | 开关 | false | 关闭后终端桥不可用；打开需二次确认 |
| `features.notifications` | 开关 | true | 关闭后不推送任务/审批通知 |
| `terminal.allowedCommands` | 命令芯片编辑 | 见 config.ts | 逗号分隔；空 = 不允许任何命令 |
| `limits.maxUploadBytes` | 数字 + 单位 | 32 MiB | 1 KiB–512 MiB |
| `audit.enabled` | 开关 | true | 关闭后不写 audit.jsonl |
| `audit.content` | 开关 | false | 打开会记录提示词/命令正文，需红色警告 |

**不暴露：**

- `host`、`port`、`path`、`tls`、`pairing`、`security.*`、`panel.*`、`discovery.*`。
- 这些属于本机运行时/远程安全边界，移动端 UI 改了容易把 App 自己锁死。

**持久化设计：**

- 新增 `plugin/src/settings.ts`：`GatewaySettingsStore` 读写 `dataDir/mobile-settings.json`。
- `apply(ctx, rawConfig)` 里：
  1. 先按 `rawConfig` 计算 `dataDir`（不允许覆盖 `dataDir`）。
  2. 读取 `mobile-settings.json`。
  3. 深合并到 `rawConfig`，再 `normalizeConfig()`。
  4. 优先级：内置默认 < DSH 行配置 < 原生覆盖。
- `gateway.settings.get` 返回 `effective`、`overrides`、`defaults`、`restartRequired`。
- `gateway.settings.set` 校验后原子写入；返回 `restartRequired: true`（这些字段都在 `apply()` 时读取，不能热更）。
- UI 保存后提示「重启本机 DSH 后生效」，提供「立即重启」。
- 「恢复默认」= 删除对应 override 键，不要写回默认值。

**终端白名单编辑：**

- 用 `Wrap` 芯片展示；添加时校验命令只含 `[A-Za-z0-9_./-]`，不允许空格、`;`、`|`、`&`、`>`、`<`。
- 删除芯片即移除。
- 保存前显示变更摘要。
- 空列表明确提示「任何终端命令都会被拒绝」。

#### 4.2.3 工作区与存储

- 复用 `WorkspacePage` 的工作区列表/新建/切换。
- 顶部显示当前默认工作区、路径、可用空间。
- A 路线实施后，新建工作区弹窗增加「存储位置」卷选择；本方案只预留入口，不重复实现 A 路线细节。
- 存储占用：
  - `runtimeBytes`：`files/dsh/runtime`（不含 home）
  - `homeBytes`：`files/dsh/runtime/home`
  - `pnpmStoreBytes`：pnpm store 目录
  - `logsBytes`：`host.log`、`pnpm-install.log`、`plugin-install.log`
  - `tmpBytes`：`files/dsh/tmp`
  - `workspacesBytes`：当前工作区根目录（可能在外置卷）
  - `freeBytes` / `totalBytes`：当前工作区所在卷
- 清理：
  - 「清理临时文件」：删 `tmp` 下的旧文件，不删运行中的 socket/pty 临时目录。
  - 「清理日志」：保留最近 N 天或截断，不直接删 `host.log`（Host 可能正在写；先 rotate）。
  - 「重建依赖」：高级操作，停止 Host → 备份 → `pnpm install --prefer-offline` → 启动；失败回滚。
  - 不要提供「一键清空所有数据」；危险操作放到开发者选项并二次确认。

#### 4.2.4 运行时信息

显示：

- DSH 版本（`runtime.status.version`）
- 运行时标记（`RUNTIME_VERSION`，如 `dsh-0.2.2-rc.1-android-45`）
- profile 路径
- Host 端口 `9450` / Web 端口 `3080`
- 运行时长（Native 记录启动时间）
- 进程状态（running/starting/error）
- 按钮：重启、查看日志、重新安装运行时（危险）、复制诊断信息

「重新安装运行时」：

- 仅在开发者选项显示。
- 会重新解压 assets、合并 profile，可能耗时数分钟；必须确认。
- 不删除 `home`（会话/凭据），但会重装 `runtime`；说明清楚。

#### 4.2.5 日志与诊断

**Tab：**

1. Host 日志：Native `runtime.logs(lines)`，支持 200/500/1000 行、搜索、复制、自动滚动到底。
2. 网关审计：新增 RPC `diagnostics.audit`，返回 `audit.jsonl` 尾部；字段包括 method、device、session、ok、duration；默认不显示正文。
3. 插件操作：`plugin-ops.json` 的历史记录（安装/卸载/更新/回滚/失败），用于排障。

**导出诊断包：**

- 生成 `dsh-diagnostics-<timestamp>.zip`：
  - `host.log`（尾部或全量，限制 5MB）
  - `audit.jsonl`（尾部 2000 行）
  - `plugin-ops.json`
  - `runtime-info.json`
  - `profile-package.json`（脱敏）
  - `plugin-manifest.json`
  - `device-info.json`（Android 版本、ABI、App 版本、可用空间）
- 脱敏：
  - 删除/替换 `apiKey`、`token`、`Authorization`、`password`、`secret`、`DSH_MODEL_API_KEY`、`DEEPSEEK_API_KEY`。
  - 不打包 `devices.json`、`local-connect.json`、`.env`、`model-config.yml`。
- 分享：
  - 优先用 Android `FileProvider` + `ACTION_SEND`；需要新增 provider 和 `res/xml/file_paths.xml`。
  - 如果不做分享，至少显示保存路径并提供「复制路径」；但手机用户无法访问私有目录，所以 P3 必须做分享或保存到 Downloads。
- 导出在后台线程；显示进度/失败原因。

#### 4.2.6 通知与后台

- 保留现有电池优化、后台耗电管理、自启动、开发者选项入口。
- 增加说明卡：
  - 「本机 DSH 需要常驻前台服务；系统清理后台会导致会话中断。」
  - 「如果通知不出现，请检查系统通知权限和电池优化。」
- 不做通知渠道自定义（P4 可选）。

---

### 4.3 状态、错误与空态

| 场景 | UI |
|---|---|
| 首次进入插件中心，加载中 | 3–5 个骨架行 + 22px 进度圈 |
| `plugins.list` 失败 | 错误卡：「无法读取插件列表」+ 原因 + 重试；不要显示空列表 |
| profile 读取失败 | 警告条：「插件文件可能损坏」+ 查看日志 + 重新扫描 |
| 没有索引 | `EmptyState` + 添加索引/从包名安装 |
| 索引拉取失败 | 保留缓存；索引行显示「上次刷新失败」；详情可展开错误 |
| 安装中 | 全屏进度页；禁止返回 |
| 安装失败 | 红色错误卡 + 「已回滚」+ 重试/日志 |
| Host 起不来 | 全屏「本机 DSH 启动失败」+ 重试启动 + 安全模式（停用最近插件）+ 日志 |
| 插件不兼容 | 黄色/灰色提示（不使用彩色强调，用 `warning` 语义）+ 原因 |
| 只读插件 | 开关禁用；行尾「只读」 |
| 离线 | 顶部细条「当前离线，展示缓存目录」；安装按钮禁用 |
| 空间不足 | 安装前检查；提示需要空间 + 清理入口 |

**错误码建议：**

```text
PLUGIN_SPEC_INVALID
PLUGIN_NOT_FOUND
PLUGIN_INCOMPATIBLE
PLUGIN_NETWORK
PLUGIN_DISK_FULL
PLUGIN_INSTALL_FAILED
PLUGIN_PROFILE_WRITE_FAILED
PLUGIN_VERIFY_FAILED
PLUGIN_ROLLBACK_FAILED
PLUGIN_PROTECTED
PLUGIN_BUSY
PLUGIN_UNSUPPORTED_SCRIPTS
```

---

## 5. 技术架构

### 5.1 三条通道

```text
Flutter UI
  │
  ├── 1) 现有 dsm/1 WebSocket RPC（经 MobileClient）
  │      plugins.list / setBundleEnabled / setPluginEnabled
  │      新增 plugins.detail / plugins.catalog / plugins.checkUpdates
  │      新增 gateway.settings.get/set / diagnostics.audit
  │      新增 presets.list / permissions.catalog
  │
  ├── 2) Native MethodChannel `dsh_mobile/runtime`
  │      pluginProfile / pluginInstall / pluginUninstall / pluginCancel
  │      storageInfo / runtimeInfo / exportDiagnostics
  │
  └── 3) Native EventChannel `dsh_mobile/plugin_operations`
         安装/更新/卸载进度与结果
```

**职责划分：**

| 层 | 负责 | 不负责 |
|---|---|---|
| Flutter | 页面、交互、状态、缓存、表单校验 | 不直接跑 pnpm、不直接改 profile |
| 网关插件（Node） | 运行中插件列表/开关、索引拉取、更新检查、审计读取、网关配置读写 | 不停止 Host、不跑安装 |
| Native Kotlin | Host 生命周期、profile 读写、pnpm 安装、备份/回滚、存储统计、诊断导出 | 不解析插件 README/市场 UI |
| DSH Host | 加载 bundle/plugin、执行 Agent | 不直接暴露安装 UI |

这样做的原因：

- 安装必须停 Host；只有 Native 能可靠地停/起 Host，并在 Host 不在时继续跑进度。
- 索引拉取需要 Node 的 `fetch` 和 TLS 环境；放在网关里比 Kotlin 重新实现简单。
- 运行中开关复用现有 `pluginManager`，不要重复造轮子。

### 5.2 数据来源与合并

**运行中：**

```text
plugins.list -> bundles[] + plugins[]
```

**停止时 / profile：**

```text
pluginProfile -> {
  profilePath,
  dependencies: { name: spec },
  bundles: [name],
  manifest: [{ name, spec, installedAt, source, indexUrl }],
  packages: [{ name, version, description, author, homepage, license, hasReadme }]
}
```

**合并后的 `PluginBundleView`：**

```json
{
  "name": "@scope/dsh-plugin-x",
  "title": "Plugin X",
  "version": "1.2.3",
  "description": "一句话描述",
  "author": "Team",
  "homepage": "https://example.com",
  "license": "MIT",
  "enabled": true,
  "readOnly": false,
  "readOnlyReason": null,
  "shipped": false,
  "availability": "installed",
  "listedByDefault": true,
  "source": "user",
  "spec": "@scope/dsh-plugin-x@1.2.3",
  "installedAt": 1730000000000,
  "uninstallable": true,
  "hasUpdate": false,
  "latestVersion": "1.2.3",
  "indexUrl": "https://example.com/dsh-plugins.json"
}
```

字段规则：

- `source`: `builtin` / `user` / `external`（Web 安装或手动改 profile，无 manifest）。
- `uninstallable`: 仅 `source == user` 且非受保护。
- `readOnly`: 运行中 `readOnlyReason` 非空、shipped、或受保护。
- `enabled`: 运行中列表优先；Host 停止时用 profile 的 `bundles` 包含关系推断。
- `version`: 运行中优先，其次 node_modules/package.json。

### 5.3 安装路线与 Profile 写入规则

#### 5.3.1 路线矩阵：DSH 原生优先

| 路线 | 触发条件 | 执行者 | Host 停机 | 说明 |
|---|---|---|---|---|
| **A. DSH 运行时 API** | P0 确认 `pluginManager` 有稳定的 `install/remove/update`，且可在运行中调用 | 网关 RPC + Native 重启 | 可能不需要；若返回 `restartRequired` 则只重启 Host | 最原生，优先。安装/卸载逻辑完全交给 DSH |
| **B. DSH CLI** | P0 确认移动端 runtime 带 `dsh` CLI，`dsh plugin add/remove --profile local` 可非交互执行 | Native 执行 CLI | 需要 | 次优先。CLI 自己维护 profile/lockfile，Native 只负责停/起和回滚 |
| **C. Profile + pnpm 兼容层** | A/B 都不可用 | Native `PluginProfileManager` | 需要 | 兜底。复用 DSH profile 契约和 pnpm，但不是 DSH 安装 API |

**选择规则：**

1. 先做 P0；不要在没有探测结果时直接写 C。
2. 如果 A 可用：网关新增 `plugins.install/remove/update` RPC；Native 只负责停/起 Host、进度、备份/回滚。**不要**同时保留 C 的写入逻辑作为默认路径。
3. 如果 A 不可用、B 可用：Native 调 `dsh plugin add/remove`，不要自己拼 `package.json`；只在 CLI 失败时做备份/回滚。
4. 如果 A/B 都不可用：才启用 C（下面 5.3.2 的规则）。
5. 无论走哪条路线，UI、进度、备份、回滚、安全模式共用一套状态机（5.4）。

**为什么 A 优先：**

- DSH 自己知道 bundle 的安装语义、版本约束、配置合并和未来迁移规则。
- 不需要我们追着 DSH 的 profile 格式变化跑。
- 如果 A 支持运行时 reload，才有可能逼近“真热插拔”；不支持就只重启 Host。

**A 的接口形态（P0 后确定）：**

```text
plugins.install   { spec, allowScripts? } -> { accepted, operationId?, restartRequired }
plugins.uninstall { name }                -> { accepted, restartRequired }
plugins.update    { name, spec? }         -> { accepted, restartRequired }
```

- 如果 A 的调用会导致 Host 退出，WS RPC 会断；此时改为“网关写请求文件 + Native 停 Host 后执行”，不要依赖 RPC 返回。
- 如果 A 明确不支持 install，只提供 `reload`，则 reload 只能用于开关/配置，不能用于装包。

#### 5.3.2 兼容层：Profile 写入规则（仅路线 C）

> 只有 P0 结论为“A/B 都不可用”时才启用本节。不要把本节当成默认实现。

**目标文件：**

```text
files/dsh/runtime/home/.dsh/profiles/local/package.json
files/dsh/runtime/home/.dsh/profiles/local/pnpm-lock.yaml
files/dsh/runtime/home/.dsh/profiles/local/node_modules/
```

**只改两个位置：**

1. `dependencies`：
   ```json
   {
     "dependencies": {
       "@scope/dsh-plugin-x": "1.2.3"
     }
   }
   ```
   - 由 `pnpm add --save-exact` 写入，不要手工拼版本。
   - 卸载由 `pnpm remove` 移除。
2. `dsh.profile.bundles` 数组：
   ```json
   {
     "dsh": {
       "profile": {
         "bundles": [
           "@deepseek-ai/...",
           "@local/dsh-mobile-gateway",
           "@scope/dsh-plugin-x"
         ]
       }
     }
   }
   ```
   - 安装：包名不在数组才 append。
   - 卸载：只移除目标包名；其余顺序不变。
   - 不要重排官方 bundle；`mergeProfileSupport()` 依赖 staged 在前、用户在后。

**不要碰：**

- `name`、`private`、`packageManager`、`scripts`、`workspaces`、`.npmrc`、`pnpm-workspace.yaml`、`gateway.tgz`。
- `dsh.profile` 的其他键（未知键保留）。
- `home/.dsh` 下的会话、凭据、`cordis.patch.yml`。

**写入方式：**

- 读 `JSONObject` → 修改 → 写临时文件 → `renameTo` 原子替换。
- 写入前备份到 `files/dsh/plugin-backups/<opId>/package.json` 和 `pnpm-lock.yaml`。
- 写失败不要留下半截文件。

**包名/版本校验：**

```kotlin
private val PACKAGE_NAME = Regex("^(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$")
private val VERSION = Regex("^[0-9A-Za-z][0-9A-Za-z.+-]*$")
```

- 只接受 `name` 或 `name@version`；不接受 `git+`、`file:`、`http:`、`workspace:`、`npm:` alias。
- 用 `ProcessBuilder` 参数数组，不经过 shell，杜绝注入。
- debug 构建可以额外允许 `file:/data/.../*.tgz`，用于本地测试；release 不允许。

**安装命令：**

```text
pnpm add --save-exact --prefer-offline --ignore-scripts <spec>
```

- 先检查 `freeBytes`，建议至少 200 MiB；不足直接 `PLUGIN_DISK_FULL`。
- 超时 180s；超时 kill 进程并回滚。
- 输出写 `files/dsh/plugin-install.log`，带时间戳和 exit code。
- 如果 `pnpm` 返回非 0：
  - 解析最后 20 行日志，提取 `ERR_PNPM_*` / `E404` / `ENOSPC` / `gyp` 等关键词。
  - 映射为用户可读错误；原始日志保留。

**安装脚本：**

- 默认 `--ignore-scripts`。
- 如果包声明了 `scripts.preinstall/install/postinstall` 且不是纯 JS，安装会成功但运行时可能失败；详情页显示「该插件包含安装脚本，已被跳过，可能不兼容」。
- 不提供“允许脚本”开关给普通用户；开发者选项里可以放开，但需要明确红色警告。

**回滚：**

1. 恢复 `package.json`、`pnpm-lock.yaml`。
2. 删除本次新增的 manifest 记录。
3. 执行：
   ```text
   pnpm install --offline --frozen-lockfile --ignore-scripts
   ```
   - 如果失败，再执行 `pnpm install --prefer-offline --ignore-scripts`。
4. 启动 Host。
5. 如果仍失败，标记 `PLUGIN_ROLLBACK_FAILED`，显示「需要重新安装运行时」入口；不要静默删除 node_modules。

**为什么不在 Host 运行时安装：**

- `pnpm add/remove` 可能重写 `node_modules`，正在运行的 Node 进程可能加载到半更新的包。
- 安装新 bundle 本来就需要重启 Host 才能加载；先停再装最干净。
- App 连接会断开，但 Native 前台服务和进度页能继续。

### 5.4 安装状态机

```text
queued
  -> validating         校验 spec/包名/版本/engines/磁盘/网络
  -> stoppingHost       停止 Host，进入维护模式
  -> backingUp          备份 package.json / lockfile
  -> installing         执行 pnpm
  -> writingProfile     写 bundle 清单 + manifest
  -> startingHost       启动 Host
  -> verifying          等端口 + 等 plugins.list 包含目标
  -> success

任意步骤失败:
  -> rollingBack        恢复备份 + pnpm install --offline
  -> restartingHost     用旧配置启动
  -> failed             记录错误，保留日志
```

**维护模式：**

- `DshRuntime` 增加 `maintenance` 标志。
- `DshRuntimeService.onStartCommand` 如果发现 `maintenance == true`，不要自动 `start()` Host；只更新通知。
- 安装开始：
  - 启动/保留 `DshRuntimeService` 前台服务，通知文案「正在安装插件」。
  - 调 `runtime.stopHostOnly()`，不销毁 service。
- 安装结束：
  - 清除 `maintenance`，调 `runtime.start()`。
  - 更新通知为「本机 DSH 运行中」。
- App 进程被杀：
  - service 仍在，操作线程在 service 进程里继续（同进程）；如果系统杀进程，操作记录保持 `installing`，下次启动提示「上次安装未完成」并提供恢复/回滚。
  - 操作状态持久化到 `files/dsh/plugin-ops.json`。

**验证：**

- 等 `9450` 端口可连接（复用 `waitForPort`）。
- 等 `plugins.list` 返回目标包名，最多 30s。
- 如果目标包在 profile 中但 `plugins.list` 不包含：
  - 读取 `host.log` 最后 200 行，找 `Failed to load` / `ERR_MODULE_NOT_FOUND` / `Cannot find module`。
  - 视为 `PLUGIN_VERIFY_FAILED`，回滚。

**安全模式（P2 可先做简化版）：**

- 记录 `lastSuccessfulBootAt`。
- 如果安装后连续 2 次启动失败（端口未就绪或 `plugins.list` 请求失败）：
  - 自动从 `dsh.profile.bundles` 移除最近安装的包（保留 dependency）。
  - 启动 Host。
  - 设置页显示横幅「上次安装的插件导致启动失败，已停用」。
- P4 再做完整的崩溃循环检测（冷启动计数、日志指纹）。

#### 5.4.1 准热插拔：只重启 Host，不重启 App

**先定义清楚：**

- **真热插拔**：Host 进程不重启，新插件直接进入运行中的 Cordis 服务图。
- **准热插拔**：App 进程不退出、Flutter UI 不重建、连接自动恢复，只重启本机 DSH Host 子进程。

**本方案只承诺准热插拔。** 原因：

- DSH 的 profile 和 `dsh.profile.bundles` 在 Host 启动时读取；`docs/TROUBLESHOOTING.md` 明确“装完必须重启 profile，热更新 `lib/` 不会重载”。
- Node 的 ESM/CJS 模块缓存不能可靠卸载；原生 addon 无法安全 unload。
- Cordis 的服务/工具图如果重复注册，会出现工具重复、事件重复、旧实例残留。
- `pnpm add/remove` 会重写 `node_modules`，运行中的 Host 可能加载到半更新状态。

**把停机压到最短：**

1. **预下载**：在 Host 仍运行时，先用 pnpm 的 store/fetch 能力把目标包下载到本地 store；不要在停止后才开始下载。
2. **预校验**：解析 `engines.dsh`、检查包名/版本、检查安装脚本、检查磁盘空间；不通过直接拒绝，不进入停 Host 阶段。
3. **最短停机窗口**：停 Host 后只做“备份 → 写 profile / 链接依赖 → 启动”，网络下载不占用这个窗口。
4. **本地缓存**：索引目录、包元数据、README 提前缓存；安装页不需要等网络。
5. **失败回滚**：回滚也在停机窗口内完成；如果回滚需要重新下载，优先用 store 的离线包。
6. **自动重连**：安装成功后 Native 启动 Host，Flutter 监听运行时状态，自动恢复 WS 连接；用户不需要手动点“重连”。

**不推荐的做法：**

- 双 Host 切换（旧 Host 保持 9450，新 Host 换端口，再切连接）：端口、会话状态、本地配对、WebView cookie 都要迁移，复杂度远高于收益。
- 在 Host 运行时 `pnpm add` 后再调 reload：依赖树已经变了，reload 不能保证旧模块被正确替换。
- 用 `import()` 加 cache-busting query 强行加载新插件：Cordis 的服务注册不是无状态函数，容易重复注册。

**UI 表达：**

- 不要写“热插拔”，写“安装完成后重启本机 DSH（App 不会退出）”。
- 进度页明确显示“正在重启本机 DSH”，避免用户以为 App 卡死。
- 如果停机超过 10 秒，显示“仍在启动，请稍候”，不要显示失败。

### 5.5 索引与目录

**为什么放在网关：**

- Node 24 自带 `fetch`，TLS 证书环境与 DSH 一致。
- 避免 Kotlin 重新实现 HTTPS、代理、重定向、超时。
- 索引响应可能很大，网关可以流式/限制大小。

**`plugins.catalog` 行为：**

```ts
async catalog(params: { indexUrl: string; query?: string; limit?: number }) {
  const url = new URL(params.indexUrl);
  if (url.protocol !== 'https:' && !isDebugLoopback(url)) {
    throw new RpcError('BAD_REQUEST', '索引必须使用 HTTPS');
  }
  const res = await fetch(url, { redirect: 'follow', signal: AbortSignal.timeout(15000) });
  if (!res.ok) throw new RpcError('UPSTREAM', `索引返回 HTTP ${res.status}`);
  const text = await res.text();
  if (text.length > 2 * 1024 * 1024) throw new RpcError('UPSTREAM', '索引超过 2MB');
  const json = JSON.parse(text);
  return normalizeCatalog(json); // 兼容 DSH 格式或 fallback schema
}
```

**缓存：**

- App 侧缓存每个索引的 normalized 结果 + `fetchedAt`。
- 刷新失败保留旧缓存；`lastError` 显示在索引行。
- 缓存不写 profile；写 `SharedPreferences` 或 `files/dsh/plugin-index-cache.json`（后者便于导出诊断）。
- 缓存大小限制 2MB/索引，最多 10 个索引。

**更新检查：**

- `plugins.checkUpdates` 输入 `{ names: string[] }`，网关对每个名字：
  - 如果来自索引：比对索引里的 latestVersion。
  - 如果不在索引：可选调用 npm registry `https://registry.npmjs.org/<name>` 的 `dist-tags.latest`。
  - 私有 registry：读 profile `.npmrc` 的 `registry`；鉴权 token 不要返回给客户端。
- 网络失败不阻塞插件中心；显示「无法检查更新」。
- 不自动更新。

### 5.6 网关配置覆盖

**新增文件：**

```text
<dataDir>/mobile-settings.json
```

示例：

```json
{
  "version": 1,
  "features": {
    "terminal": true
  },
  "terminal": {
    "allowedCommands": "ls,pwd,cat,git,node,pnpm"
  },
  "limits": {
    "maxUploadBytes": 67108864
  },
  "audit": {
    "content": false
  }
}
```

**加载顺序：**

```text
normalizeConfig(rawConfig) 之前：
  base = rawConfig ?? {}
  dataDir = resolveDataDir(base)
  overrides = readJson(dataDir/mobile-settings.json)
  merged = deepMerge(base, overrides)
  config = normalizeConfig(merged)
```

**校验：**

- `GatewaySettingsStore.validate(overrides)` 只允许白名单键。
- 数字范围、布尔、字符串数组/逗号串校验。
- 非法值拒绝写入，返回 `BAD_REQUEST` 和具体字段。
- 写入用临时文件 + rename。

**RPC：**

```text
gateway.settings.get -> {
  effective: { features, terminal, limits, audit },
  overrides: {...},
  defaults: {...},
  restartRequired: false
}
gateway.settings.set -> {
  saved: true,
  restartRequired: true,
  effective: {...}
}
```

**注意：**

- 这些字段在插件 `apply()` 时构造 bridge 使用，运行中不可变；必须重启。
- 不要允许改 `dataDir`，否则覆盖文件位置会漂移。
- DSH Web 也可能写插件配置；原生覆盖层优先级最高，UI 要注明「由 DSH Mobile 管理」。

### 5.7 新会话默认值

**新增 RPC：**

```text
presets.list -> { presets: [{ id, name, description }] }
permissions.catalog -> { presets: [{ id, name, description }], planAvailable: bool }
```

实现：

- `presets.list` 直接调 `agentPresets.remoteExportList()` 或 `list()`，不需要 session。
- `permissions.catalog` 调 `permissionPresets.catalog()`。
- 两个方法都是 `viewer` tier。

**App 侧：**

- `AppController` 增加：
  ```dart
  String? defaultAgentPreset;
  String? defaultPermissionPreset;
  bool defaultPlanMode = false;
  ```
- `init()` 从 `SharedPreferences` 读取。
- `createSession()` 后调用 `_applySessionDefaults(id)`；失败静默记录到 debug log。
- 设置页只展示后端实际返回的选项；不要硬编码四套预设名称（虽然当前是标准/PTC/极简/Cordis，未来可能变）。

### 5.8 与工作区 A 路线的关系

- 本方案的「工作区与存储」页面为 A 路线预留：
  - 工作区列表显示卷标签/路径。
  - 新建工作区弹窗后续加「存储位置」。
- 插件安装始终写 App 私有 profile，不受工作区卷影响。
- 不要把插件目录放到外置存储：Node 的 `node_modules`、符号链接、权限和 noexec 风险不适合 SD 卡。

---

## 6. 接口设计

### 6.1 新增 WebSocket RPC

在 `plugin/src/protocol.ts` 的 `METHOD_POLICY` 中注册：

| 方法 | tier | 参数 | 返回 | 说明 |
|---|---|---|---|---|
| `plugins.detail` | viewer | `{ name }` | `PluginDetail` | Host 运行中读取 node_modules/package.json/README；Host 停止时由 Native `pluginProfile` 兜底 |
| `plugins.catalog` | viewer | `{ indexUrl, query?, limit? }` | `{ entries, fetchedAt }` | 网关代理拉取索引 |
| `plugins.checkUpdates` | viewer | `{ names: string[] }` | `{ updates: [...] }` | 比对索引/npm registry |
| `gateway.settings.get` | owner | `{}` | `GatewaySettings` | 读取有效值/覆盖值 |
| `gateway.settings.set` | owner | `GatewaySettingsPatch` | `{ saved, restartRequired, effective }` | 写覆盖文件 |
| `diagnostics.audit` | owner | `{ lines?: number }` | `{ lines: string[] }` | 读 audit.jsonl 尾部 |
| `presets.list` | viewer | `{}` | `{ presets }` | 无会话拉取 Agent 预设 |
| `permissions.catalog` | viewer | `{}` | `{ presets, planAvailable }` | 无会话拉取权限预设 |

**不要新增：**

- `plugins.install` / `plugins.uninstall` 的 WS RPC **默认不要加**：如果安装要停 Host，WS 会断；用 Native。
  - 例外：P0 证明路线 A 的 `pluginManager.install` 能在 Host 运行中安全调用，且返回 `restartRequired`，才允许加 `plugins.install/remove/update`；此时 Native 只负责按 `restartRequired` 重启。
- `plugins.setConfig`：P3 再定。
- 任意 `shell.exec` / 通用文件写 RPC：安全边界不允许。

### 6.2 Native MethodChannel 新增

继续使用 `dsh_mobile/runtime`，避免新增通道注册成本。

| 方法 | 参数 | 返回 | 说明 |
|---|---|---|---|
| `pluginProfile` | `{}` | `PluginProfile` | 读 profile 依赖、bundles、manifest、node_modules 元数据 |
| `pluginInstall` | `{ spec, expectedName?, allowScripts?: false }` | `{ operationId }` | 启动安装状态机 |
| `pluginUninstall` | `{ name }` | `{ operationId }` | 启动卸载状态机 |
| `pluginCancel` | `{ operationId }` | `{ cancelled: bool }` | 仅在 writingProfile 前允许 |
| `pluginOperation` | `{ operationId }` | `PluginOperation` | 查询单次操作 |
| `pluginLastOperation` | `{}` | `PluginOperation?` | 启动时恢复未完成操作 |
| `pluginRollback` | `{ operationId }` | `{ operationId }` | 手动回滚 |
| `runtimeInfo` | `{}` | `RuntimeInfo` | 版本/路径/端口/uptime/大小 |
| `storageInfo` | `{}` | `StorageInfo` | 目录占用/剩余空间 |
| `clearCache` | `{ target: 'tmp'\|'logs'\|'pnpm' }` | `{ freedBytes }` | 清理；`pnpm` 需确认 |
| `exportDiagnostics` | `{}` | `{ path }` | 生成 zip；P3 可选分享 |

### 6.3 Native EventChannel

通道名：`dsh_mobile/plugin_operations`

事件：

```json
{
  "operationId": "op_1730000000000_ab12",
  "kind": "install",
  "target": "@scope/dsh-plugin-x",
  "state": "installing",
  "step": "下载并安装依赖",
  "progress": 0.45,
  "message": "pnpm add ...",
  "error": null,
  "startedAt": 1730000000000,
  "finishedAt": null,
  "restartRequired": true
}
```

- 每 200–500ms 或状态变化时发送；不要按 pnpm 每一行输出发送。
- `progress` 允许为 null（未知）。
- 最终事件 `state` 为 `success` / `failed` / `rolledBack`。
- App 退到后台时事件可能丢失；页面恢复时用 `pluginOperation` 主动查询。

### 6.4 数据模型（Dart）

建议新建 `app/lib/core/plugins/plugin_models.dart`：

```dart
class PluginBundle {
  final String name;
  final String? title;
  final String? version;
  final String? description;
  final String? author;
  final String? homepage;
  final String? license;
  final bool enabled;
  final bool readOnly;
  final String? readOnlyReason;
  final bool shipped;
  final String? availability;
  final String source; // builtin | user | external
  final String? spec;
  final int? installedAt;
  final bool uninstallable;
  final bool hasUpdate;
  final String? latestVersion;
  final String? indexUrl;
  // ...
}

class PluginEntry { ... }

class PluginProfile {
  final String profilePath;
  final Map<String, String> dependencies;
  final List<String> bundles;
  final List<InstalledPluginRecord> manifest;
  final List<PackageMeta> packages;
}

class PluginCatalogEntry { ... }

class PluginOperation {
  final String id;
  final String kind; // install | update | uninstall
  final String target;
  final String state;
  final String? step;
  final double? progress;
  final String? message;
  final PluginError? error;
  final int startedAt;
  final int? finishedAt;
  final bool restartRequired;
}
```

- 所有 `fromJson` 对缺失字段兜底。
- 不把 `dynamic` 直接传进 UI；在 repository 层转成强类型。

### 6.5 新增网关文件

```text
plugin/src/settings.ts        GatewaySettingsStore
plugin/src/catalog.ts         索引拉取/归一化
plugin/src/plugin-detail.ts   读取 package.json/README（可选，Native 也能做）
plugin/src/audit.ts           增加 tail(lines) 公开方法
plugin/src/protocol.ts        新方法注册
plugin/src/server.ts          分发
plugin/src/session-bridge.ts  presets.list / permissions.catalog / detail / catalog
plugin/src/index.ts           settings store 注入
```

### 6.6 新增 Native 文件

```text
app/android/.../runtime/PluginInstaller.kt          // 统一接口：install/remove/update
app/android/.../runtime/DshPluginInstaller.kt       // 路线 A：转发 DSH 运行时 API
app/android/.../runtime/DshCliInstaller.kt          // 路线 B：dsh plugin add/remove
app/android/.../runtime/ProfilePluginManager.kt     // 路线 C：profile + pnpm + manifest
app/android/.../runtime/PluginOperation.kt
app/android/.../runtime/PluginOperationRunner.kt
app/android/.../runtime/StorageInspector.kt
app/android/.../runtime/DiagnosticsExporter.kt
```

- `PluginInstaller`：接口 + 路线选择；上层只依赖它，不关心 A/B/C。
- `DshPluginInstaller`：P0 确认 A 可用后才创建；否则返回 `PLUGIN_ROUTE_UNAVAILABLE`。
- `DshCliInstaller`：P0 确认 B 可用后才创建；执行 `dsh plugin add/remove --profile local`，捕获 exit code。
- `PluginProfileManager`：路线 C 的纯文件/JSON/pnpm 逻辑，不依赖 Activity。
- `PluginOperationRunner`：状态机、线程、EventChannel；由 `RuntimeChannel` 持有。它只负责“停/起 Host、备份、回滚、进度”，具体安装动作委托给选中的 `PluginInstaller`。
- `StorageInspector`：后台统计目录大小；支持取消。
- `DiagnosticsExporter`：zip + 脱敏。

---

## 7. UI 规范

### 7.1 复用现有视觉

- 只使用 `AppPalette` 语义色；不要新增蓝色/紫色强调色。
- 主按钮：`inverse` 背景 + `onInverse` 文字。
- 危险按钮：`danger` 文字/边框；不要大面积红色填充。
- 卡片：`surface` 背景，圆角 18；行内浅色块用 `surfaceMuted`，圆角 14。
- 分割线：`hairline`，0.6px。
- 页面背景：`bg`。
- 标题：20–24px，`w600`；正文 13–15px；辅助 11–12px，`muted`/`faint`。
- 所有页面顶部沿用 `CircleIconButton` 返回 + 标题的模式。
- 底部弹窗沿用 `SheetHandle`、`SheetAction`；圆角顶部 24。

### 7.2 新增共享组件

建议新建 `app/lib/ui/settings_widgets.dart`（不要把所有东西塞进 `widgets.dart`）：

```dart
class SettingsSection extends StatelessWidget { ... }
class SettingsCard extends StatelessWidget { ... }
class SettingsTile extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
}
class SettingsSwitchTile extends StatelessWidget { ... }
class SettingsBadge extends StatelessWidget {
  final String text;
  final SettingsBadgeTone tone; // neutral | success | warning | danger
}
class SettingsEmpty extends StatelessWidget { ... }
class SettingsError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
}
class SettingsLoading extends StatelessWidget { ... }
class UsageBar extends StatelessWidget {
  final double fraction;
  final String label;
}
class LogViewer extends StatefulWidget {
  final String text;
  final bool monospace;
}
```

插件专用组件：

```dart
class PluginTile extends StatelessWidget { ... }
class PluginBadgeRow extends StatelessWidget { ... }
class PluginHero extends StatelessWidget { ... }
class PluginInstallStepList extends StatelessWidget { ... }
class PluginIndexTile extends StatelessWidget { ... }
class PluginSearchField extends StatelessWidget { ... }
class PluginTabBar extends StatelessWidget { ... }
```

### 7.3 关键交互

- **开关**：立即乐观更新？不要。先禁用 + spinner，RPC 成功后再更新；失败恢复原值。现有 `plugins_page.dart` 已这么做，沿用。
- **安装**：先确认，再全屏进度；不要用 SnackBar 作为唯一反馈。
- **卸载**：二次确认；按钮文案「卸载并重启」。
- **重启**：所有需要重启的设置，保存后显示底部条「重启后生效」+「立即重启」。
- **搜索**：输入框在 AppBar 下方，`surfaceMuted` 背景，圆角 14；清除按钮。
- **Tab**：自定义胶囊分段，选中 `inverse` + `onInverse`；未选中 `surfaceMuted` + `muted`。
- **列表**：`ListView.builder`，不要一次性 build 所有插件；README 详情页用 `SingleChildScrollView` + 限高。
- **长文本**：包名/路径用 `TextOverflow.ellipsis` + 点击复制。
- **空态**：必须给下一步动作，不只是“暂无数据”。
- **错误**：给错误码 + 简短原因 + 重试；详细日志放折叠区。
- **无障碍**：开关有 `Semantics(label: ...)`；触控目标 ≥48dp；支持字体缩放。

### 7.4 文案

- 插件页顶部说明：
  > 插件以本机权限运行，可能读取工作区、网络和本机配置。只安装你信任的来源。
- 安装确认：
  > 将从 `<index>` 安装 `<name>@<version>`。安装完成后会重启本机 DSH，连接会短暂中断。
- 脚本警告：
  > 该插件包含安装脚本，移动端默认跳过。它可能无法正常工作。
- 卸载确认：
  > 卸载会移除插件及依赖并重启本机 DSH。工作区文件、会话和模型配置不会删除。
- 工具设置：
  > 修改后需要重启本机 DSH 才能生效。
- 终端开关：
  > 开启后，Agent 可以通过终端执行白名单内的命令。只在你理解风险时开启。
- 审计内容：
  > 开启后会记录提示词和命令正文，可能包含敏感信息。
- 诊断导出：
  > 诊断包会自动移除 API Key、令牌和配对信息。

---

## 8. 文件级改动清单

### 8.1 Flutter

| 文件 | 改动 |
|---|---|
| `app/lib/features/sessions/settings_page.dart` | 重构为 Settings Home 2.0；移除根级 Web 入口；保留现有系统跳转逻辑，抽到新页面/组件 |
| `app/lib/features/settings/settings_home_page.dart` | 新增；或直接把 `settings_page.dart` 重命名/迁移 |
| `app/lib/features/settings/plugin_center_page.dart` | 新增；三 Tab |
| `app/lib/features/settings/plugin_detail_page.dart` | 新增 |
| `app/lib/features/settings/plugin_indexes_page.dart` | 新增 |
| `app/lib/features/settings/plugin_install_flow_page.dart` | 新增；全屏进度 |
| `app/lib/features/settings/agent_defaults_page.dart` | 新增 |
| `app/lib/features/settings/tools_settings_page.dart` | 新增 |
| `app/lib/features/settings/workspace_storage_page.dart` | 新增；或复用 `workspace_page.dart` |
| `app/lib/features/settings/runtime_info_page.dart` | 新增 |
| `app/lib/features/settings/diagnostics_page.dart` | 新增 |
| `app/lib/features/plugins/plugins_page.dart` | 由新插件中心替代；可删除，或保留为内部组件 |
| `app/lib/core/plugins/plugin_models.dart` | 新增 |
| `app/lib/core/plugins/plugin_repository.dart` | 新增；合并 RPC + Native |
| `app/lib/core/plugins/plugin_operations.dart` | 新增；EventChannel 封装 |
| `app/lib/core/runtime/runtime_controller.dart` | 增加 pluginProfile/install/uninstall/storageInfo/runtimeInfo/exportDiagnostics 方法 |
| `app/lib/app_controller.dart` | 增加插件操作状态、新会话默认偏好、创建会话后应用默认、重连处理 |
| `app/lib/ui/settings_widgets.dart` | 新增共享设置/插件组件 |
| `app/lib/features/sessions/sessions_page.dart` | 设置入口指向新首页；无其他改动 |
| `app/lib/features/workspace/workspace_page.dart` | 预留卷选择入口；A 路线另行实现 |
| `app/test/...` | 新增 plugin model/repository/widget 测试 |

### 8.2 Kotlin

| 文件 | 改动 |
|---|---|
| `runtime/PluginInstaller.kt` | 新增；统一安装接口 + 路线选择（A/B/C） |
| `runtime/DshPluginInstaller.kt` | 新增（仅路线 A 可用时）；转发 DSH 运行时 API |
| `runtime/DshCliInstaller.kt` | 新增（仅路线 B 可用时）；执行 `dsh plugin add/remove` |
| `runtime/PluginProfileManager.kt` | 新增（路线 C）；profile 读写、manifest、保护名单、备份/回滚 |
| `runtime/PluginOperationRunner.kt` | 新增；状态机、线程、EventChannel；委托给 `PluginInstaller` |
| `runtime/PluginOperation.kt` | 新增；数据类/JSON |
| `runtime/StorageInspector.kt` | 新增；目录统计 |
| `runtime/DiagnosticsExporter.kt` | 新增；zip/脱敏 |
| `runtime/RuntimeChannel.kt` | 注册新方法；创建 EventChannel；生命周期绑定 |
| `runtime/DshRuntime.kt` | 暴露 `profileDir`、`runtimeDir`、`pnpmLauncher`、`pnpmEnvironment()`；增加 `stopHostOnly()`、`maintenance` 标志；复用 `provisionPlugins()` 环境 |
| `runtime/DshRuntimeService.kt` | 维护模式下不自动启动 Host；更新通知文案 |
| `AndroidManifest.xml` | 仅在需要诊断分享时加 FileProvider；不要加新权限 |
| `res/xml/file_paths.xml` | 新增（如果做分享） |

### 8.3 网关插件

| 文件 | 改动 |
|---|---|
| `plugin/src/protocol.ts` | 注册 8 个新 RPC |
| `plugin/src/server.ts` | 分发新 RPC |
| `plugin/src/session-bridge.ts` | `pluginsDetail`、`pluginsCatalog`、`checkUpdates`、`presetsList`、`permissionsCatalog`、`diagnosticsAudit` |
| `plugin/src/settings.ts` | 新增 `GatewaySettingsStore` |
| `plugin/src/catalog.ts` | 新增索引拉取/归一化 |
| `plugin/src/audit.ts` | 公开 `tail(lines)` |
| `plugin/src/index.ts` | 加载 settings store，注入 server |
| `plugin/src/config.ts` | 导出可编辑白名单/默认值（不要改现有 normalize 行为） |
| `plugin/src/types.ts` | 新 RPC 参数/结果类型（如项目有类型定义） |
| `plugin/tests/*.test.mjs` | 新增 settings/catalog/profile 保护名单测试 |

### 8.4 文档

- `docs/ACCEPTANCE.md`：新增插件中心/高级设置验收项。
- `docs/LOCAL_RUNTIME.md`：补充 profile 安装/回滚说明。
- `docs/TROUBLESHOOTING.md`：插件安装失败/回滚/Host 起不来。
- `docs/PLUGIN_API_PROBE.md`：P0 探测结果（新增）。

---

## 9. 分阶段实施

### P0：能力探测（必须先做）

**目标**：确认 DSH 0.2.2 到底给了什么，避免把方案建立在猜测上。

**步骤：**

1. 在 debug 构建中启用 WebView 调试：
   ```kotlin
   if (BuildConfig.DEBUG) WebView.setWebContentsDebuggingEnabled(true)
   ```
   用 `chrome://inspect` 打开 `DshWebActivity`，在 Plugins 页面抓 `fetch`/XHR：
   - 插件列表、索引、安装、配置分别调了哪些 HTTP 接口。
   - 请求/响应 JSON 结构。
   - 是否有 `index`、`registry`、`install`、`uninstall` 字段。
2. 在网关启动时打印 `pluginManager` 原型方法：
   ```ts
   const pm = getService<Record<string, any>>(ctx as any, 'pluginManager');
   log('info', `pluginManager methods: ${Object.getOwnPropertyNames(Object.getPrototypeOf(pm)).join(',')}`);
   ```
   记录是否有 `install/add/remove/update/refresh/readConfig/writeConfig`。
3. 在设备上做 profile 快照：
   - 打开 Web UI 前：复制 `package.json`、`pnpm-lock.yaml`、`dsh.profile.bundles`。
   - 在 Web UI 添加一个自定义索引、安装一个纯 JS 小插件。
   - 再快照，diff：
     - `dependencies` 怎么变；
     - `dsh.profile.bundles` 怎么变；
     - 索引列表存在哪个文件（`~/.dsh/settings*`、profile `dsh.yml`、localStorage/IndexedDB）。
4. 测试三条安装路线：
   - **A**：如果 `pluginManager` 有 `install/remove/update`，在 Host 运行时调用，记录是否成功、是否返回 `restartRequired`、是否会导致 Host 退出。
   - **B**：如果移动端 runtime 带 `dsh` CLI，执行 `dsh plugin add <spec> --profile local` / `dsh plugin remove <name> --profile local`，记录是否非交互、exit code、profile 变更。
   - **C**：`pnpm add` 在 Host 停止时是否成功；记录耗时、日志、磁盘占用。
   - 三条路线都记录“是否需要停 Host、是否重写 lockfile、是否保留用户 bundles”。
5. 测试一个故意坏的插件（依赖不存在/语法错误），观察 Host 启动日志和 Web UI 错误。
6. 测试插件配置写入位置：在 Web UI 改一个插件设置，diff profile 和 `~/.dsh`。
7. 测试“准热插拔”边界：插件启用/停用是否真的不重启 Host；安装后是否必须重启；重启 Host 的耗时。
8. 输出 `docs/PLUGIN_API_PROBE.md`，包含：
   - 可用的 DSH API 清单；
   - 索引格式；
   - 安装/卸载的正确文件变更；
   - 配置存储位置；
   - 不能复用的部分；
   - 最终选择：A（运行时 API）/ B（CLI）/ C（profile+pnpm），严格按 A→B→C；如果 A 只有部分能力，写清哪些操作降级到 B/C 及理由。

**P0 决策门（严格按顺序）：**

1. **A 可用**：`pluginManager` 有稳定 `install/remove/update`，且不要求 Host 先退出 → 走 A。网关加 `plugins.install/remove/update`；Native 只负责按 `restartRequired` 重启、进度、备份、回滚。
2. **A 不完全可用，但 B 可用**：`dsh plugin add/remove` 能在 Host 停止时非交互执行 → 走 B。Native 调 CLI，不手写 `package.json`。
3. **A/B 都不可用**：走 C（5.3.2）。此时必须在文档里明确写“兼容层”，不要宣称是 DSH 原生安装。
4. 如果索引格式无法复用，P2 先只做“从包名安装 + 本地 fallback 索引”，不要把 DSH 兼容性写成已完成。
5. 如果 A 只提供 `reload` 不提供安装，reload 只能用于开关/配置，不能当作安装 API。

**P0 交付物**：探测文档 + 一份 `package.json`/`pnpm-lock.yaml` diff 样例 + 结论。

### P1：Settings 2.0 骨架 + 插件中心只读（1 个迭代）

**范围：**

- 新建设置首页、分组、状态卡。
- 新建/迁移共享组件 `settings_widgets.dart`。
- 插件中心：已安装列表、搜索、详情（只读）、启用停用（复用现有 RPC）。
- 「发现/索引」先显示空态和“添加索引”占位，不接安装。
- 把「DSH 高级设置（Web）」从首页移到插件中心 overflow。
- 保留现有功能不回归：模型、工作区、电池、日志、主题。

**不做：**

- 安装/卸载。
- 索引拉取。
- 网关配置写。

**验收：**

- `flutter analyze` 0；`flutter test` 全绿。
- 真机：插件列表与旧页一致；开关成功/失败行为一致；Web 兜底仍可打开。
- 深浅色、字体缩放、空态/错误态正常。

### P2：原生插件生命周期（核心）

**范围：**

- 按 P0 结论实现 `PluginInstaller` 的一条主路线：
  - A：`DshPluginInstaller` + 网关 `plugins.install/remove/update`；
  - B：`DshCliInstaller` + `dsh plugin add/remove`；
  - C：`PluginProfileManager` + profile/pnpm。
- `PluginOperationRunner`：停/起 Host、备份、回滚、维护模式、进度页；不关心底层走 A/B/C。
- `pluginProfile`、`pluginInstall`、`pluginUninstall`、`pluginCancel`、`pluginOperation`。
- 索引：`plugins.catalog` + 索引管理 + Discover（按 P0 结论选格式）。
- 更新检查：`plugins.checkUpdates`（可先只支持索引内版本）。
- 插件详情：README、版本、作者、来源、受保护/只读、卸载。
- 准热插拔优化：安装前预下载/预校验，缩短 Host 停机窗口；不承诺 Host 不重启。
- 简化安全模式：安装后验证失败自动回滚；连续启动失败自动停用最近插件。

**不做：**

- 通用插件配置表单。
- 插件市场评分/评论。
- 自动更新。

**验收：**

- 用一个本地测试索引 + 纯 JS 测试 bundle（debug 允许 `file:` 或本地 HTTP registry）完成：
  - 安装 → 重启 → 出现在已安装 → 可启用/停用 → 详情正确。
  - 卸载 → 重启 → 从 profile 消失，`package.json`/bundles 干净。
  - 更新 → 版本变化；失败回滚到旧版本。
- 故障注入：
  - 离线/404 → `PLUGIN_NETWORK`/`PLUGIN_NOT_FOUND`，Host 仍用旧配置启动。
  - 磁盘不足 → `PLUGIN_DISK_FULL`，不进入安装。
  - 坏包导致 Host 起不来 → 自动回滚/停用，App 重连。
  - 安装中杀 App → 下次启动提示未完成操作，可恢复/回滚。
- 受保护包（gateway、内置 bundle）不能卸载；UI 显示只读。

### P3：完整高级设置

**范围：**

- 新会话默认（预设/权限/计划模式）。
- 工具与权限（网关配置覆盖 + 重启）。
- 工作区与存储（统计/清理/卷入口）。
- 运行时信息（版本/路径/端口/uptime）。
- 日志与诊断（审计 Tab、插件操作记录、导出 zip + 分享）。
- 插件配置：按 P0 结论，能读则只读展示，能写则 schema 表单；否则保留 Web 兜底。

**验收：**

- 设置新会话默认后，新建会话的 `session.agentPresets` / `permissionState` 正确。
- 关闭 terminal 后，`terminal.create` 返回 feature disabled；重启后仍生效。
- 修改 allowlist 后，未列出的命令被拒绝；重启后仍生效。
- 上传上限修改后，超过限制的 `file.upload.start` 被拒绝。
- 审计开关/正文开关生效；审计页能读尾部。
- 存储数字与实际目录一致；清理不删除会话/工作区。
- 诊断包包含预期文件，且不包含 Key/token/配对信息。
- `flutter analyze`、`flutter test`、`pnpm test`、`typecheck` 全绿。

### P4：打磨与合并

- 工作区 A 路线卷选择并入「工作区与存储」。
- 插件中心搜索、排序、缓存、离线态、骨架屏。
- 安全模式完整版（崩溃循环检测）。
- 插件配置 schema 表单（如果 P0/P3 证明可行）。
- 诊断分享 FileProvider。
- 性能：长列表、README 图片、日志大文本。
- 文档/验收更新。

---

## 10. 测试与验收

### 10.1 自动化

```bash
cd app
flutter analyze
flutter test

cd ../plugin
pnpm test
pnpm run typecheck
```

要求：

- `flutter analyze` 0 issues。
- Flutter 测试覆盖：
  - `PluginBundle.fromJson` 缺失字段；
  - 合并运行中/ profile 数据；
  - 受保护包不可卸载；
  - 安装状态机 UI（fake repository）；
  - 设置默认值应用；
  - 错误态/空态。
- 插件测试覆盖：
  - `GatewaySettingsStore` 白名单/范围/深合并；
  - 索引 normalize（DSH 格式/fallback）；
  - 包名/版本校验；
  - 保护名单；
  - `plugins.detail` 读取失败兜底。

### 10.2 真机验收清单

| # | 操作 | 判定 |
|---|---|---|
| 1 | 打开设置 | 新首页显示运行时状态卡、核心/行为/系统/诊断/外观分组；根级没有 Web 入口 |
| 2 | 插件中心 → 已安装 | 与旧页一致；内置/用户/只读/可更新标记正确 |
| 3 | 切换 bundle/plugin 开关 | 成功提示；失败恢复原值；Host 不崩 |
| 4 | 添加 HTTPS 索引 → 刷新 | 出现插件条目；数量/时间正确；断网保留缓存 |
| 5 | 从索引安装纯 JS 插件 | 进度页步骤完整；重启后已安装；可启用 |
| 6 | 更新插件 | 版本变化；详情正确；旧版本被替换 |
| 7 | 卸载插件 | 重启后消失；`package.json`/bundles 干净；工作区不受影响 |
| 8 | 安装不存在的包 | 错误可读；Host 用旧配置启动；App 重连 |
| 9 | 安装坏包导致启动失败 | 自动回滚/停用；设置页横幅；Host 可启动 |
| 10 | 安装中返回/杀 App | 下次启动提示未完成；可恢复/回滚；不留半截 profile |
| 11 | 设置新会话默认 | 新建会话自动应用预设/权限；已有会话不变 |
| 12 | 关闭 terminal | `terminal.create` 被拒绝；重启后仍关闭 |
| 13 | 修改终端白名单 | 未列出的命令被拒绝；已列出的可执行（在确认后） |
| 14 | 修改上传上限 | 超过限制的上传被拒绝 |
| 15 | 审计开关 | 关闭后不再写新记录；打开正文后有正文 |
| 16 | 存储统计 | 数字与实际目录接近；清理 tmp/logs 不删会话 |
| 17 | 导出诊断 | zip 可打开；包含 host.log/audit/plugin-ops/runtime-info；不含 Key/token |
| 18 | 深色/浅色/字体放大 | 无硬编码颜色、无溢出、按钮可点 |
| 19 | 无新权限 | `aapt dump permissions` 无新增危险权限 |
| 20 | 远程功能 | 设置中仍不显示远程连接/地址/指纹 |

### 10.3 回归

- 现有 `docs/ACCEPTANCE.md` 的 M1/M2/本地运行时项不能退化。
- 特别关注：
  - 本机自动配对/重连；
  - 会话流式输出；
  - 文件桥/终端/审批；
  - 模型配置动态应用；
  - 工作区 cwd；
  - 主题；
  - 安装器解压/升级 `mergeProfileSupport()`。

---

## 11. 风险与决策点

| 风险 | 影响 | 应对 |
|---|---|---|
| DSH 索引格式未知 | Discover 无法兼容 | P0 探测；不兼容就用 fallback schema；先做“从包名安装” |
| `pluginManager` 没有安装 API | 无法走 A 路线 | P0 探测 A；不可用则走 B（`dsh plugin add/remove`），A/B 都不行才走 C 兼容层（见 5.3.1） |
| DSH CLI 不可无头运行/交互阻塞 | B 路线不可用 | P0 用非交互参数验证退出码与 stdout；失败即降级 C |
| CLI 与运行时安装结果不一致 | profile 状态与 Host 认知不符 | 统一读回 profile `package.json` + `bundle list` 校验；不通过则回滚 |
| C 兼容层跟随 DSH 版本漂移 | 升级 DSH 后安装逻辑失效 | 固定 profile 契约测试；升级运行时跑 P0 回归；失败即提示“高级设置走 Web” |
| Host 停/起期间 App 断线 | 用户以为失败 | 全屏进度页 + Native 状态 + 自动重连 |
| App 进程被系统杀 | 安装中断、profile 半更新 | 前台服务 + 操作日志 + 原子写入 + 下次恢复/回滚 |
| pnpm 安装慢/网络差 | 超时 | 180s 超时、日志、重试、`--prefer-offline` |
| 存储不足 | 安装失败/运行时损坏 | 安装前检查 200MiB；清理入口 |
| 插件破坏 Host 启动 | App 无法使用 | 自动回滚 + 安全模式停用最近插件 |
| 插件权限过大 | 安全风险 | 安装前风险文案；只允许可信索引；不默认跑脚本 |
| 网关配置覆盖与 DSH Web 冲突 | 设置不一致 | 覆盖层最高优先级；UI 注明“由 DSH Mobile 管理”；只暴露安全字段 |
| 诊断包泄露密钥 | 隐私风险 | 严格脱敏；不打包 devices/local-connect/model-config；测试断言 |
| 旧网关没有新 RPC | UI 报 UNKNOWN_METHOD | 所有新 RPC 调用都要 catch，降级到“该功能需要更新运行时” |
| A 路线外置卷 | 与插件目录混淆 | 插件永远在私有 profile；工作区卷只影响会话 cwd |

### 需要用户/产品确认的决策

1. **索引格式**：是否坚持兼容 DSH Web 的「Custom plugin indexes」，还是接受 App 自有 fallback 索引？建议 P0 后决定。
2. **安装路线**：是否接受“A（DSH 运行时 API）→ B（DSH CLI）→ C（profile+pnpm 兼容层）”的严格优先级，并接受 C 只是兜底、可能随 DSH 升级回归？建议接受。
3. **安装脚本**：是否允许开发者在设置里放开？建议普通用户不可见，仅开发者选项。
4. **插件配置**：P2 是否接受“配置仍走 Web”，先把安装/卸载做成原生？建议接受，否则会被未知 API 卡住。
5. **诊断分享**：是否愿意新增 FileProvider？如果不愿意，P3 先保存到 Downloads。
6. **安全模式**：自动停用最近插件是否符合预期？建议默认开启，并显示横幅。

---

## 12. 给实现 AI 的报告格式

每阶段结束按下面格式回复：

```markdown
## 完成内容
- ...

## 路线判定（涉及插件安装/卸载时必填）
- 当前路线：A（DSH 运行时 API）/ B（DSH CLI）/ C（profile+pnpm 兼容层）
- 依据：探测到的命令/方法/返回码
- 是否重启 Host：...

## 修改文件
- `path`: 说明

## 验证结果
- `flutter analyze`: ...
- `flutter test`: ...
- `pnpm test`: ...
- `pnpm run typecheck`: ...
- 真机/模拟器：...

## 未验证 / 风险
- ...

## 需要确认
- ...
```

**禁止**：

- 不要只写“已完成”而不贴命令结果。
- 不要把“代码写完”当成“验收通过”。
- 不要跳过 A/B 直接声称走的是“DSH 原生安装”。
- 不要在未真机验证安装/回滚的情况下宣称插件中心可用。
- 不要隐藏 P0 的未知项；未知就写未知。

---

## 附录 A：P0 探测清单

- [ ] WebView 调试开启，能抓到 Plugins 页面的网络请求。
- [ ] 记录插件列表接口 URL/方法/响应。
- [ ] 记录索引列表/添加/刷新接口。
- [ ] 记录安装/卸载接口（如果存在）。
- [ ] 记录插件配置读写接口/存储位置。
- [ ] 打印 `pluginManager` 原型方法。
- [ ] 记录 `pluginManager` 是否有 `install/remove/update`，能否在 Host 运行中调用，是否返回 `restartRequired`。
- [ ] 记录移动端 runtime 是否带 `dsh` CLI，`dsh plugin add/remove --profile local` 能否非交互执行（exit code、stdout/stderr、耗时）。
- [ ] 记录现有 `setBundleEnabled/setPluginEnabled` 生效方式：即时生效，还是必须重启 Host。
- [ ] 打印 `permissionPresets` / `agentPresets` 可用方法。
- [ ] 安装前/后 `package.json` diff。
- [ ] 安装前/后 `pnpm-lock.yaml` diff。
- [ ] 安装前/后 `dsh.profile.bundles` diff。
- [ ] 索引配置落盘位置。
- [ ] Host 停止时 `pnpm add` 成功/失败/耗时。
- [ ] 坏插件启动日志。
- [ ] 结论：A / B / C 路线选择（严格按 A → B → C 顺序），以及是否需要“准热插拔”分层。

## 附录 B：受保护包规则

```text
永远只读：
- @local/dsh-mobile-gateway
- 任何 availability == 'installation' 的官方 bundle
- 任何 readOnlyReason 非空的条目
- 任何不在 `files/dsh/plugin-manifest.json` 中的依赖（标记 external，默认只读）
- DSH 运行时自身的依赖（如果无法判断，按 external 处理）

可卸载：
- manifest 中存在、source == user、且不在上述名单中的包
```

**接管外部安装：**

- 如果用户在 DSH Web 装了一个插件，manifest 没有记录：
  - 详情页显示「外部安装，原生卸载不可用」。
  - 提供「接管管理」按钮：二次确认后写入 manifest，之后可原生卸载。
  - 不要自动接管。

## 附录 C：最小可用安装测试夹具

用于 P2 真机验证，不进入 release：

```text
test-fixtures/
  dsh-plugin-hello/
    package.json
    index.js
    README.md
```

`package.json`：

```json
{
  "name": "@dsh-mobile-test/hello",
  "version": "0.1.0",
  "type": "module",
  "main": "index.js",
  "dsh": {
    "bundle": {}
  }
}
```

`index.js` 只打印一条日志，不注册任何工具。安装后验证：

- `dsh.profile.bundles` 出现 `@dsh-mobile-test/hello`；
- Host 启动日志出现插件加载；
- `plugins.list` 出现该 bundle；
- 卸载后消失。

如果测试环境不能访问 registry，debug 构建允许从本地 HTTP（`127.0.0.1`）或 `file:` tgz 安装，仅用于夹具；release 禁用。
