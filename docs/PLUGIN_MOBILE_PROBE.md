# 插件移动端表面探测记录（P0）

> 日期：2026-11-19
> 宿主：Windows 10，`--profile mobiletest`，web `3082` / gateway `9450`
> 运行时：DSH `0.2.2-rc.1`（release `c59d10a`）
> 网关：`@local/dsh-mobile-gateway`（开发构建，含 `exports["./client"]` + `client/mobile-bridge.js`）
> 相关：[插件移动端界面方案 v2](../../新建文件夹/vivo办公套件/DSH_Mobile_插件移动端界面方案-v2.md)、`docs/PLUGIN_UI.md`

## 1. 结论

| 检查 | 结果 |
|---|---|
| 网关客户端半进入 boot graph | **通过**：`entries` 含 `{"id":"@local/dsh-mobile-gateway","url":"plugins/??@local/dsh-mobile-gateway/client.js&rev=…","immediately":true}` |
| 客户端半内容 | **通过**：抓取 combo bundle 得到 `mobile-bridge.js`，不是旧的 `panel.js` |
| 认证 303 后 fragment 保留 | **通过**（Windows Chrome）：最终 `location.hash` 仍为 `#dshMobile=…` |
| `main` 激活 | **通过**：`selectPanel('plugins')` 与测试插件 `mobile-demo` 都渲染了目标页面 |
| `conversation.view` 激活 | **通过**：`uiWorkspace.openSession(session)` + 点击 `[data-conversation-tabs] button[role=tab]`，tab 行出现「对话 / 轨迹 / 演示报告」，且「演示报告」被选中 |
| `[data-sidebar-opener]` 隐藏 | **通过**：`getComputedStyle(...).display === 'none'` |
| `plugins.mobileContributions` | **通过**：测试插件返回 2 条 manifest 条目（main + sessionView），`invalid: []` |
| `rightTab` | **未测**：mobiletest profile 没有注册右栏 tab 的插件；留给 P2 |
| Android x64 WebView（`zcode_skills`） | **通过（main 路径）**：Drawer「插件」→「插件演示」→ `DshWebActivity` 标题/徽标 → WebView 渲染测试插件 main 页面；fragment 跨 303 并完成 `selectPanel`；返回原生首页 |
| Android `sessionView` | **未测**：设备上未配置模型/会话，tab 行为以 Windows 会话实测为准 |

截图：`docs/screenshots/plugin-drawer.png`（Drawer 入口）、`docs/screenshots/plugin-surface.png`（插件表面）。

## 2. 关键证据

### 2.1 boot graph

`window.__DSH_BOOT__` 的 `entries` 中出现网关客户端行；抓取该行的 combo URL 得到：

```text
// DSH Mobile plugin-surface bridge.
...
```

说明补齐 `exports["./client"]` 后，客户端半确实由 `dsh-client-modules` 加载；这也反过来确认旧包缺导出时 `panel.js` 不会进入 boot graph。

### 2.2 fragment

带 token 的 URL 首次 GET `/` 返回 `303 Location: ./`；Chrome 最终页面的：

```json
{
  "hash": "#dshMobile=1&kind=main&id=plugins",
  "status": "ok",
  "ready": true,
  "datasetStatus": "ok",
  "datasetSurface": "1"
}
```

查询参数在 303 后会丢失，fragment 保留；因此 v2 方案使用 fragment 是必要的。

### 2.3 main

`#dshMobile=1&kind=main&id=plugins`：

```json
{
  "status": "ok",
  "kind": "main",
  "target": "plugins",
  "text": "工作区\n插件\n安装、启用和配置插件\n刷新\n添加插件"
}
```

测试插件 `#dshMobile=1&kind=main&id=mobile-demo`：

```text
工作区
插件演示

这是 DSH Mobile 插件表面的测试页面。它验证 sidebar.panellist + main 的激活路径。
```

### 2.4 conversation.view

`#dshMobile=1&kind=view&id=mobile-demo-report&session=session-73e4c689-…`：

```json
{
  "status": "ok",
  "kind": "view",
  "target": "mobile-demo-report",
  "tabs": ["对话", "轨迹", "演示报告"],
  "openerDisplay": "none",
  "text": "工作区\n调试APK虚拟机插件\n创造模式\n对话\n轨迹\n演示报告\n会话演示报告\n\n这是 conversation.view 的测试页面。"
}
```

要点：

- `openSession` 必须在 Session controller 的列表 `phase === 'ready'` 且 `byId[sessionId]` 存在后调用；过早调用会抛错。
- 可见 tab 没有公开 API；只能按解析后的 label 点击 `button[role=tab]`。
- 会话为空白（没有 turn）时没有 tab 行，应返回 `unsupported`，不要误判为桥失败。

### 2.5 清单 RPC

测试插件 `test-fixtures/dsh-plugin-mobile-demo` 安装到 mobiletest profile 后：

```json
{
  "entries": [
    {
      "plugin": "@dsh-mobile-test/mobile-demo",
      "entryId": "dashboard",
      "placement": "main",
      "target": "mobile-demo",
      "sessionBound": false,
      "source": "manifest",
      "bridgeUnavailable": false
    },
    {
      "plugin": "@dsh-mobile-test/mobile-demo",
      "entryId": "report",
      "placement": "sessionView",
      "target": "mobile-demo-report",
      "sessionBound": true,
      "source": "manifest",
      "bridgeUnavailable": false
    }
  ],
  "invalid": [],
  "discovery": { "available": false }
}
```

### 2.6 Android x64 设备

- 设备：`zcode_skills` AVD（android-35，x86_64，1080x2400 / 420dpi），debug x64 APK。
- 运行时：`dsh-0.2.2-rc.1-android-56`；网关 `0.1.30`；首次启动 `pnpm install exit=0 gateway=true`。
- Drawer 出现「插件」分组和「插件演示」；点击后 `DshWebActivity` 标题为「插件演示」、带「插件」徽标，WebView 渲染测试插件的 `main` 页面（`sidebar.panellist + main` 路径）。
- 返回键关闭表面回到原生首页；fragment 跨 303 与 `selectPanel` 在 Android WebView 上均生效。
- `sessionView` 未在设备上单独复测（设备未配置模型、没有非空会话）；Windows 会话实测已覆盖 tab 点击路径。

## 3. 工具与复现

- `tools/probe-surface.mjs`：headless Chrome + CDP，打开带 fragment 的 DSH Web，读取 `window.__dshMobile`、DOM 标记、tab 列表和 opener 显示状态。
  ```bash
  node tools/probe-surface.mjs --url "http://127.0.0.1:3082/?token=…" \
    --fragment "dshMobile=1&kind=main&id=plugins"
  ```
- `tools/probe-mobile-contributions.mjs`：使用 `tools/.device-p2.json` 鉴权，调用 `plugins.mobileContributions`。
- `test-fixtures/dsh-plugin-mobile-demo`：声明 2 条贡献的纯 JS 测试插件；client 半注册 `sidebar.panellist` + `main` + `conversation.view`。

## 4. 未完成 / 下一步

- 在 Android 设备上用真实模型/非空会话复测 `sessionView` 的 tab 点击；当前设备只验证了 `main`。
- 安装一个注册 `sidebarRightTabs` 的插件，验证 `kind=right`、`openTab` 和 `[data-sidebar-right-open]`；确认 360dp 下 `too-narrow` 的降级文案。
- 手机远控 `client/panel.js` 仍不接线，属于另一项工作；bridge 独立为 `client/mobile-bridge.js`。
- 发布构建（build `2026111905` / gateway `0.1.30` / runtime `android-56`）已包含 bridge、RPC 和 App 入口；测试插件 `@dsh-mobile-test/mobile-demo` 不随发布 runtime 打包。
