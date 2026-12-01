# DSH Mobile 本机会话管理与 HTML 预览排查

> 性质：排查记录 + 改造建议；**方案已在 App 1.3.4 / build 2026112007 落地**。  
> 范围：**仅本机模式**（手机内置 DSH Runtime）。远控模式已由 `AppController.remoteEnabled = false` 关闭，本文不涉及远控实现。  
> 排查时版本：App `1.3.3` / build `2026112003`；Gateway `0.1.35`；Runtime `dsh-0.2.2-rc.1-android-62`。  
> 项目路径：`deepseek-harness-mobile/`（指向 `G:\dsh-harness-mobile-work`）。

## 实施状态（2026-11-20）

- 版本：App `1.3.4` / build `2026112007`，Gateway `0.1.37`，Runtime `dsh-0.2.2-rc.1-android-64`。
- 会话：已实现 Host Workspace 分组（回退 App 工作区/未分组）、置顶、归档/取消归档、重命名、分叉、复制 Session ID、「已归档」过滤；归档运行中会话会确认并停止任务；归档行不再显示置顶入口。
- HTML：已实现原生 `HtmlPreviewActivity`。主文档按 UTF-8 读取后 `loadDataWithBaseURL`，相对 CSS/JS/图片通过 `https://dsh-preview.local` 拦截并校验必须位于会话工作区内；禁用 file/content 访问与 JS 桥，注入 CSP，外链交系统浏览器，失败回退纯文本。聊天链接与「工作区文件」共用该入口。
- 其他：聊天 Markdown 的 `http(s)` 外链改由系统浏览器打开；`file.stat` 返回 `workspaceRoot`。
- 验证：x64 `zcode_test` 实测三组工作区、置顶/归档/恢复、HTML 的 CSS/SVG/JS、外链 Chrome；网关 93/93，Flutter tests 108/108，analyze 0 errors。
- 仍未做：删除会话（DSH 无 API）、手机端删除工作区入口、远控模式、特别版跟进 1.3.4。
- 产物：`dist/dsh-mobile-standard-v1.3.4-build2026112007-{arm64,x64}.apk`，源码 `dist/dsh-mobile-source-v1.3.4-build2026112007.zip`。

---

## 0. 结论（排查时）

这两项都不是开关、权限或配置问题，而是**能力没有接线**：

1. **会话管理**  
   DSH Host 本身支持工作区、归档、置顶；但手机 gateway 只暴露了极少量会话 RPC，Flutter 会话列表也没有行菜单。  
   本机模式已经把 `cwd` 传给 Host，所以“属于哪个工作区”的数据实际在会话摘要里，只是 UI 从未展示。

2. **HTML 预览**  
   手机底栏预览器只有「图片 / 纯文本」两条分支；`.html` 被当作普通文本读取，所以只看到源码。  
   桌面有专门的 HTML 文档渲染器（沙箱 iframe + DOMPurify）；本机模式文件就在手机上，具备做本地 WebView 预览的条件。

3. **删除会话**  
   DSH `0.2.2-rc.1` 没有删除会话的接口；桌面会话菜单也没有“删除会话”，只有归档。  
   桌面能删的是“工作区”（只从工作区列表移除，文件夹和会话记录保留）。手机端不应先做“删除会话”，应做归档。

---

## 1. 会话管理与工作区

### 1.1 手机端现状

会话列表页 `app/lib/features/sessions/sessions_list_page.dart`：

- 过滤只有「全部 / 运行中 / 今天」（`:72-82`）。
- 行内容只有标题 + 「执行中/相对时间 · 模型」，整行只有点击打开，没有长按或 `...` 菜单（`:156-220`）。
- 抽屉中的「历史会话」同样只有标题（`sessions_page.dart:549-602`）。
- 聊天页「会话操作」只有工作区文件、终端、Agent 预设、模型、用量、会话状态、停止、刷新、修复（fork），没有重命名/归档/置顶（`chat_page.dart:4133-4293`）。

App 内没有 `session.rename` 的调用入口，也没有任何归档/置顶相关字符串。

### 1.2 桌面与本机的能力对照

| 能力 | 桌面 DSH | Host API | Gateway 0.1.35 | 手机 App |
|---|---|---|---|---|
| 置顶 / 取消置顶 | 有 | `workspaceController.pinSession / unpinSession` | 无 | 无 |
| 归档 / 取消归档 | 有 | `workspaceController.archiveSession / unarchiveSession` | 无 | 无 |
| 重命名 | 有 | `sessionController.rename` | **有** `session.rename` | 无 UI 入口 |
| 分叉 | 有 | `sessionController.fork` | **有** `session.fork` | 有（「修复会话（派生副本）」） |
| 复制 Session ID | 有 | 客户端本地操作 | 不需要 RPC | 无 |
| 删除会话 | **无** | **无** | 无 | 无 |
| 删除工作区 | 有 | `workspaceController.delete` | 无 | 无 |
| 按工作区分组 | 有 | `workspaceController.list` / `workspaceRegistry` | 无 | 无 |

### 1.3 根因 A：Gateway 没有接 workspace 能力

`plugin/src/protocol.ts:29-52` 的方法表里，会话管理只有：

- `session.rename`
- `session.create` / `session.fork` / `session.prompt` / `session.cancel` / `session.selectModel`

没有 `workspace.list`，也没有 `workspace.pinSession / unpinSession / archiveSession / unarchiveSession / rename / delete`。

手机 gateway 的 `session.list` 走的是 `sessionController.list()`，扁平列表（`plugin/src/session-bridge.ts:425-436`）：

- 返回所有会话，不按归档过滤；
- 只带 `cwd`、`model` 等摘要字段，不带工作区标题、置顶/归档状态；
- 归档集合、置顶集合存放在 `workspaceRegistry`，gateway 从未读取。

DSH Host 实际具备这些能力（`@deepseek-ai/dsh-api-workspace-controller/lib/index.js`）：

- `baseline()` 返回工作区列表 + `archivedSessionIds` + `pinnedSessionIds`（`:64-70`）
- `archiveSession`（`:297`）、`unarchiveSession`（`:317`）
- `pinSession`（`:326`）、`unpinSession`（`:343`）
- `delete(workspace)`（`:251`）
- 工作区视图含 `workspaceId / path / title / sessionIds`（`:29-39`）

结论：即使 Flutter 端今天加上按钮，调用 gateway 也会得到 `UNKNOWN_METHOD`，因为协议层没有这些方法。

### 1.4 根因 B：工作区信息没有在 UI 使用

本机模式下，App 的创建会话流程是：

```dart
// app/lib/app_controller.dart:634-663
final id = await client.createSession(
  cwd: isLocalMode ? workspace?.path : null,
);
```

本机模式会传 `cwd`，所以 Host 里的 session header 是有目录的；`session.list` 的 `summaryOf` 也会返回 `cwd`（`plugin/src/session-bridge.ts:292-305`），App 的 `SessionSummary` 也解析了它（`core/models.dart:97-132`）。

但列表、抽屉、聊天页都没有显示这个字段。现有 UI 是扁平时间列表，没有：

- 工作区分组头；
- 行内的 workspace 名称/路径 chip；
- 「未分组」分组；
- 置顶优先排序；
- 归档过滤。

桌面的工作区视图由 `workspaceRegistry` 提供：按 `workspace.sessionIds` 分组，组头显示工作区标题/路径，未归属会话进入「未分组」（`@deepseek-ai/dsh-client-ui-workspace/lib/client.js:1027-1044`）。手机没有这一层。

需要区分两套“工作区”：

| 概念 | 归属 | 用途 |
|---|---|---|
| App `WorkspaceRecord` | 手机本地 SharedPreferences | 新建会话时选目录、展示存储卷、管理目录 |
| DSH Workspace | Host `workspaceRegistry` | 桌面侧分组、标题、`sessionIds`、置顶/归档的上下文 |

本机模式下两者路径可以对应：App 的 `WorkspaceRecord.path` 就是传给 Host 的 `cwd`。因此**最低成本的“显示属于哪个工作区”不需要改 gateway**：用 `session.cwd` 匹配 App 的 workspace 路径即可。完整桌面式分组、标题、置顶/归档则仍需要 gateway 暴露 Host 的 workspace 数据。

### 1.5 关于“删除”

#### 删除会话

DSH `0.2.2-rc.1` 没有删除会话的 Remote 方法。`sessionController` 的 Remote 方法只有：

`attachment / cancel / create / fork / list / modelCatalog / openWorkspacePath / page / projections / prompt / rename / search / selectModel / updateQueue / workspacePathApplications`

桌面会话右键菜单也只有：置顶/取消置顶、重命名、分叉、复制 Session ID、归档/取消归档（`dsh-client-ui-workspace/lib/client.js:4338-4405`）。

桌面 bundle 中的说明也明确写着：会话日志在 `root` 下累积，直到外部移除；seam 无删除接口。

所以：

- **不要承诺“删除会话”**；当前 DSH 没有这个能力。
- 产品上应使用**归档**：从默认列表隐藏，日志保留，可恢复；归档运行中的会话时可选择停止任务。
- 如果一定要“真删除”，需要改 Host 侧（新增 API + 日志/索引清理 + 多客户端一致性），不是手机端单独能完成的。

本机模式还有一个诱惑：App 能直接访问 `files/dsh/runtime/home/sessions` 下的日志文件，似乎可以物理删除。但不建议：

- DSH 还有 session-query / sqlite 索引与投影缓存，直接删文件会造成索引残留、其他入口异常；
- Host 正在运行时删除日志没有生命周期保证；
- 这与桌面行为不一致。

#### 删除工作区

桌面支持“删除工作区”，语义是**只移除工作区记录**，不删目录、不删会话记录；这些会话会变成「未分组」（`dsh-client-ui-workspace/lib/client.js:4808-4810`）。

手机当前没有工作区删除 UI。若要做，建议：

- 只删除 App 的 `WorkspaceRecord`（以及未来 Host 的 workspace 记录），不动目录；
- 明确提示“目录和会话记录会保留”；
- 不要把它和“删除会话”混为一个操作。

### 1.6 本机化改造建议

#### 阶段 1：App 只读展示（不改 gateway）

目标：先在现有数据上让用户看到工作区。

- 在 `SessionsListPage` 和抽屉里，用 `session.cwd` 匹配 `AppController.workspaces` 的 `path`：
  - 匹配成功：显示 workspace 名称；
  - 未匹配：显示 cwd 的 basename 或「未分组」；
  - 存储卷未挂载：显示「存储未挂载」。
- 列表按 workspace 分节：`工作区 A / 工作区 B / 未分组`。
- 路径比较要做规范化（统一 `/`、去掉尾部 `/`；Host 可能返回 realpath，App 记录可能是原始路径）。
- 需要把 `cwd` 从列表传进 `ChatPage`（当前 ChatPage 只接收 `title/model`，没有 `cwd`），或在页面内从 controller 查。

收益：立刻解决“看不出属于哪个工作区”，改动只在 Flutter，风险低。

#### 阶段 2：Gateway 接 workspace，App 加会话操作

Gateway 新增（建议版本 `0.1.36`）：

- `workspace.list`：返回工作区列表 + `archivedSessionIds` + `pinnedSessionIds`；
- `workspace.pinSession` / `workspace.unpinSession`；
- `workspace.archiveSession` / `workspace.unarchiveSession`；
- `workspace.rename` / `workspace.delete`（工作区管理用，非会话删除）；
- `session.create` 透传 `workspaceId`（本机可继续用 cwd，远控将来直接可用）。

实现方式：

- 读：直接用 Host 的 `workspaceRegistry`（`list()`、`archivedSessionIds`、`pinnedSessionIds`）；
- 写：调用 `workspaceController` 的 `archiveSession / unarchiveSession / pinSession / unpinSession`，保留桌面同款校验、`stopActivity` 和错误语义；
- `session.list` 仍可保留扁平列表，由 App 用 workspace 的 `sessionIds` 与归档集合组合；不必改现有会话摘要。

App 新增：

- 会话行 `...` 菜单或长按：置顶、取消置顶、重命名、归档、取消归档、分叉、复制 Session ID；
- 归档过滤：`全部 / 已归档`（或桌面式 default/only）；
- 置顶排序：置顶会话在所属工作区或未分组内排最前；
- 归档前若会话正在运行，提示“归档会停止当前任务”或让用户选择；
- 重命名复用已有 `session.rename`（gateway 已支持）。

#### 阶段 3：工作区管理

- 在工作区页增加重命名、删除记录（不删目录）；
- 如需 Host 工作区标题与 App 名称同步，再决定是否调用 `workspace.rename`；
- 远控恢复时，这套 gateway API 天然可复用，不需要重写协议。

---

## 2. HTML 网页预览

### 2.1 手机端现有链路

聊天里的 Markdown 文件链接：

- `chat_page.dart:2534` → `linkedFilePath()` → `_showLinkedFile()`（`:2539-2558`）
- 打开 `_LinkedFileSheet`（`:5696-5890`）

这个 sheet 只有两条分支：

1. `_isImage`：`png/jpg/webp/gif/bmp` → `file.readBytes` + `Image.memory`（`:5720-5723`、`:5870-5876`）
2. 其他：`file.read` 读文本（默认 2000 行上限）→ 等宽 `SelectableText`（`:5741-5751`、`:5877-5889`）

`.html` 没有专门分支，所以只看到源码。

另外：

- 「工作区文件」页里，`.html` 被归入 textual，弹出文本对话框（`features/files/files_page.dart:74-124`）。
- `http(s)` 链接被 `linkedFilePath()` 直接过滤为 null（`file_links.dart:29-30`），点击无反应。

### 2.2 桌面实现

桌面有专门的文档预览插件 `@deepseek-ai/dsh-client-ui-sidebar-documentpreview`：

- 内置 HTML 渲染器，扩展名 `html/htm`，加载完整字节（`lib/client.js:4868-4871`）。
- `HtmlFrame` 读取 HTML 及相对 CSS/JS（`readBytes(..., { baseFile })`），打包后放进 `sandbox="allow-scripts"` 的不透明 iframe（`:4691-4746`、`:4903`、`:4744`）。
- `packHtml` 只内联 `<script src>` 和 `<link rel=stylesheet>`；HTML 经 DOMPurify 清洗，CSP 限制网络/框架（`:4595-4625`、`:4570-4575`）。

所以桌面是“渲染成一个隔离网页”，不是显示源码。它也不是完整浏览器：相对图片等仍受沙箱限制。

### 2.3 本机模式下的实现条件

本机模式的 HTML 文件就在手机上，位于 App 私有工作区目录，具备比远控更好的条件：

- `file.stat` 的 Host 实现会返回 `absolutePath`（`@deepseek-ai/dsh-api-workspace-files/lib/index.js:612`；gateway `server.ts` 已暴露 `file.stat`）。
- App 的 `SessionSummary.cwd` 就是该会话的工作区根目录；两者可计算相对路径。
- 不需要把文件搬到 HTTP 服务器；原生 WebView 可以直接读取本机文件。

#### 方案 A（推荐）：WebView + WebViewAssetLoader

新增一个独立的原生预览 Activity（或给现有 `DshWebActivity` 增加一个“本地 HTML”模式），用 AndroidX `WebViewAssetLoader` 把**该会话的工作区根目录**映射到一个虚拟 https origin：

```text
https://appassets.androidplatform.net/workspace/<相对路径>
```

然后 WebView 直接加载这个 URL：

- 相对 CSS/JS/图片会自动按目录解析，不需要手动打包资源；
- 不需要改 gateway 的 `file.readBytes`，也不需要 `baseFile`；
- 不受 `file.read` 的 2000 行限制；
- 能正确处理大文件。

所需改动：

1. `androidx.webkit:webkit` 依赖（当前 app 未显式依赖）。
2. 自定义 `PathHandler`（只允许会话 workspace 子树，拒绝 `..` 和符号链接逃逸），比直接 `InternalStoragePathHandler` 更可控。
3. 主 HTML 的 `WebResourceResponse` 加 CSP 头，或注入 CSP meta。
4. Flutter 侧新增原生 channel `openHtmlPreview`，参数：`workspaceRoot`、`relativePath`、`title`。
5. `ChatPage` / `FilesPage` 把 `cwd` 传进来；如果当前上下文没有 `cwd`，先从 `controller.sessions` 查或调用 `file.stat` 取 `absolutePath` 再反推相对路径。

#### 方案 B：读取字节 + `loadDataWithBaseURL`

- 用 `file.readBytes` 分块读完整 HTML，再 `loadDataWithBaseURL`。
- 问题：相对 CSS/JS/图片不会自动解析；需要自己改写资源引用并逐文件读取；大文件要多次 RPC；gateway 目前不支持 `baseFile`。
- 只适合“单文件、内联样式”的简单页面，不如方案 A。

#### 方案 C：Gateway 提供预览 HTTP 端点

- 由 gateway 起一个带鉴权的本地 HTTP 预览服务，WebView 加载 `http://127.0.0.1:...`。
- 本机模式没必要；更适合将来远控恢复后复用。远控暂缓，不建议现在做。

### 2.4 安全注意事项

Agent 生成的 HTML 可能包含脚本。桌面用 DOMPurify + 不透明 sandbox 隔离；手机 WebView 不能照搬“完全信任”：

- `setAllowFileAccess(false)`、`setAllowContentAccess(false)`；
- `setAllowFileAccessFromFileURLs(false)`、`setAllowUniversalAccessFromFileURLs(false)`；
- 不调用 `addJavascriptInterface`；
- 只通过 `WebViewAssetLoader` 暴露会话工作区子树，不暴露整个 App 私有目录；
- 在主文档响应中设置 CSP：`default-src 'none'; script-src 'unsafe-inline' https://appassets.androidplatform.net; style-src 'unsafe-inline' https://appassets.androidplatform.net; img-src data: https://appassets.androidplatform.net; connect-src 'none'; frame-src 'none'; base-uri 'none'`；
- 外部 `http(s)` 链接交给系统浏览器，`file:` / `content:` / `intent:` 一律拦截；
- 若不需要交互，提供一个“禁用 JS”的默认档位更稳妥。

如果后续要完全对齐桌面，可以再加一层 HTML 清洗（DOMPurify），但 WebViewAssetLoader 的源隔离 + CSP 已经能挡住大部分本地文件读取与外发。

### 2.5 其他入口

- `FilesPage` 的 `.html` 分支应与聊天 sheet 共用同一个预览入口，不再弹等宽文本。
- `http(s)` 链接建议单独处理：用系统浏览器打开（原生 `Intent.ACTION_VIEW` 或 Flutter `url_launcher`），不要混进 workspace 文件预览。
- 非 HTML 文本、图片保持现有行为。

---

## 3. 建议实施顺序

| 优先级 | 改动 | 层 | 依赖 | 风险 |
|---|---|---|---|---|
| P0 | 会话行显示 workspace 名称 / 分组头（cwd → WorkspaceRecord） | App | 无 | 低 |
| P0 | Gateway 增加 `workspace.list` + 归档/置顶 RPC | Gateway | Host `workspaceController` | 中 |
| P0 | App 会话行菜单、归档过滤、置顶排序、重命名入口 | App | 上述 RPC | 中 |
| P1 | 本机 HTML 预览 Activity（WebViewAssetLoader） | Native + App | `androidx.webkit` | 中高 |
| P1 | `ChatPage` / `FilesPage` 接入 HTML 预览；保持文本回退 | App | 上述 Activity | 中 |
| P2 | `http(s)` 外链打开系统浏览器 | App/Native | 无 | 低 |
| P2 | 工作区重命名 / 删除记录（不删目录） | Gateway + App | workspace RPC | 中 |
| 不做 | 删除会话 | — | Host 无 API | — |
| 暂缓 | 远控模式相关改造 | — | 用户已关闭 | — |

---

## 4. 验证清单

### 会话

- 在 workspace A / B 各建一个会话，列表能显示所属工作区与「未分组」。
- 置顶后重启 App / 重启 Host，置顶顺序仍在。
- 归档后从默认列表消失，切到「已归档」可见；取消归档恢复。
- 归档一个运行中的会话，确认停止任务的提示与行为。
- 重命名后列表、聊天页标题同步。
- 存储卷拔出后，对应工作区会话显示「存储未挂载」，不崩溃。
- 在手机上直接改 Host 的归档/置顶（通过 DSH Web UI）后，手机列表同步。

### HTML

- 含相对 CSS、JS、图片的 HTML 在手机内正常渲染。
- 超过 2000 行 / 超过 1 MB 的 HTML 能打开。
- 打断网后本地 HTML 仍能显示（不依赖外网）。
- 恶意样例尝试读取工作区外文件、`file:///data/...`、外发网络请求，均被拦截。
- 点击 HTML 里的 `http(s)` 链接跳到系统浏览器；返回后预览页仍在。
- 非 HTML 文本、图片行为不回退。
- 从「工作区文件」进入 HTML 与从聊天链接进入 HTML 结果一致。

---

## 5. 关键证据索引

### 手机端

- `app/lib/features/sessions/sessions_list_page.dart:72-82`：过滤只有全部/运行中/今天
- `app/lib/features/sessions/sessions_list_page.dart:156-220`：行无菜单、无工作区
- `app/lib/features/sessions/sessions_page.dart:549-602`：抽屉历史只有标题
- `app/lib/features/chat/chat_page.dart:4133-4293`：会话菜单无重命名/归档
- `app/lib/core/models.dart:97-132`：`SessionSummary.cwd` 已解析
- `app/lib/app_controller.dart:634-663`：本机模式传 `cwd`
- `app/lib/features/chat/chat_page.dart:2539-2558`：文件链接打开 sheet
- `app/lib/features/chat/chat_page.dart:5696-5890`：sheet 只有图片/文本分支
- `app/lib/features/files/files_page.dart:74-124`：`.html` 当文本
- `app/lib/features/chat/file_links.dart:29-30`：`http(s)` 链接被忽略

### Gateway

- `plugin/src/protocol.ts:29-52`：无 workspace/归档/置顶方法
- `plugin/src/server.ts:540-542`：`session.list` 直接转 bridge
- `plugin/src/session-bridge.ts:425-436`：扁平会话列表
- `plugin/src/session-bridge.ts:292-305`：摘要含 `cwd`，不含工作区/置顶/归档

### DSH Host

- `@deepseek-ai/dsh-api-workspace-controller/lib/index.js:64-70`：工作区 baseline + 归档/置顶集合
- 同文件 `:251`：删除工作区
- 同文件 `:297-345`：归档/取消归档、置顶/取消置顶
- `@deepseek-ai/dsh-api-session-controller/lib/index.js:666-681`：`session.create` 支持 `workspaceId` 或 `cwd`
- `@deepseek-ai/dsh-api-workspace-files/lib/index.js:612`：`file.stat` 返回 `absolutePath`
- `@deepseek-ai/dsh-client-ui-workspace/lib/client.js:1027-1044`：桌面按 workspace 分组 + 未分组
- 同文件 `:4338-4405`：桌面会话菜单（置顶/重命名/分叉/复制 ID/归档）
- 同文件 `:4808-4810`：删除工作区只移除记录，保留目录与会话

### 桌面 HTML 渲染

- `@deepseek-ai/dsh-client-ui-sidebar-documentpreview/lib/client.js:4595-4625`：`packHtml` 资源打包
- 同文件 `:4691-4746`：`HtmlFrame`
- 同文件 `:4744`：`sandbox="allow-scripts"`
- 同文件 `:4868-4871`：HTML 扩展名注册
- 同文件 `:4570-4575`：CSP 限制

---

## 6. 交付注意

- Gateway 版本变更需要同步：`plugin/package.json` bump、`profile/gateway.tgz`、`pnpm-lock.yaml` integrity、runtime zip 重打、`RUNTIME_VERSION` bump；用 `tools/version.py check` 校验。
- 新增 `androidx.webkit` 后，x64/arm64 都要重新检查 APK 打包与 WebView 初始化。
- 先在 `zcode_test` x64 模拟器验证，再出 arm64；不要先动 `dist` 里的正式产物。
- 远控恢复时，workspace RPC 可以直接复用；不需要现在为远控写第二套协议。
