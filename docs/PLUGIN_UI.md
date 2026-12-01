# 插件 UI 展示位置

> 运行时：DSH `0.2.2-rc.1`  
> 相关：`docs/PLUGIN_API_PROBE.md`、`docs/SKILLS.md`

## 1. 结论

DSH 插件可以带自己的浏览器端 UI，**有专门的位置**，但只在 DSH Web / Desktop 客户端里渲染：

- 普通插件：在 Web 侧边栏 **Plugins** 页面里注册配置页或贡献区；
- “创造模式”（个性化页面 / creation recommendations）：Creator 生成的新插件按用户选择落到三个固定位置之一：`sidebar-left`、`sidebar-right`、`page`。

DSH Mobile 的 Flutter 原生界面**没有通用插件 UI 容器**；插件 UI 目前只能在 App 内打开的 DSH WebView（设置里的「DSH 设置 / 插件」，或插件详情的「在 DSH Web 中打开」）里看到。

## 2. 普通插件的 UI 槽位

插件在 `package.json` 里声明浏览器半：

```json
{
  "dsh": {
    "client": {
      "platform": "web",
      "immediately": false,
      "inject": [
        "@deepseek-ai/dsh-client-ui-plugin-manager"
      ]
    }
  }
}
```

浏览器代码通过 `ctx.slots.inject(...)` / `ctx.slots.register(...)` 注册。与插件管理页相关的槽位：

| 槽位 | 显示位置 | 说明 |
|---|---|---|
| `plugins.item` | Plugins 页「内置插件设置」分组 | 官方插件自己的配置页，按 `label` 排序 |
| `plugins.bundle.config` | 某个 Bundle 详情页，描述与行列表之间 | 按 npm 包名匹配；适合整个 Bundle 的设置 |
| `plugins.row.config` | 某个插件行的详情页 | 键为 `<package name>#<row id>`；该行会出现 **Configure** |
| `plugins.detail.actions` | Bundle/行/官方插件详情页头部 | 额外操作按钮 |
| `plugins.detail.badge` | 标题旁 | 额外标签 |
| `plugins.detail.section` | 详情页正文下方 | 额外分区 |
| `plugins.tab` | Plugins 页顶部 | 额外 Tab（Discover 就是这样接进来的） |

插件也可以注册自己的侧边栏入口和主面板（`ctx.slots.inject('sidebar...')`），或把面板挂到会话右侧、输入区、覆盖层等槽位；具体槽位名以 `@deepseek-ai/dsh-client-ui-slots` 与各 client-ui 包的 README 为准。

## 3. 创造模式的 UI 落点

`@deepseek-ai/dsh-personalized-recommendations` 在回答下方提供“创建页面/小工具”的卡片。用户选择后，后台 Creator 生成一个新插件并安装到 profile；UI 必须落在三个位置之一：

| 位置 | 用途 | 典型场景 |
|---|---|---|
| `sidebar-left` | 全局功能：左侧入口打开主区域独立页面，不显示会话/轨迹 Tab | 长期记录、跨会话工具 |
| `sidebar-right` | 与会话关联的右侧查看器/编辑器/Context 面板 | 边看边聊、实时日志、任务结果检查 |
| `page` | 主区域新增 Tab，与会话/轨迹并列 | 会话内的流式输出或交互页面 |

实现上它复用现有 DSH 扩展点，不新增第四种 Slot。生成的插件仍然是普通 Cordis 插件 + 浏览器半，安装后由插件管理器加载。

## 4. DSH Mobile 里的现状

- **Flutter 原生端**：插件中心负责列表、详情、启停、安装/卸载和 README；不渲染插件自己的 React 页面。
- **WebView**：`DshWebActivity` 打开本机 DSH Web（`http://127.0.0.1:3080/` 的认证 URL）。插件的配置页、创造模式生成的面板都在这里显示。
- **入口**：
  - 设置 → 插件中心 → 某个插件详情 → 右上角「在 DSH Web 中打开」；
  - 插件详情的「插件专属设置」回退项；
  - 插件中心右上角菜单的「DSH Web」。
- **限制**：DSH Web 的侧边栏导航没有 URL 路由，不能从 Flutter 直接深链到某个插件页；只能打开 Web UI 后手动进入 Plugins。手机窄屏下 Web 侧边栏布局也可用，但体验不如原生。

## 5. 如果要在手机原生界面展示插件 UI

当前没有通用方案。可选路线：

1. **保持 WebView 回退（现状）**：插件 UI 在 DSH Web 里做，App 提供入口；零额外契约，但体验是网页。
2. **插件声明移动端页面**：新增一个类似 `dsh.mobile.page` 的 manifest 契约，由 Flutter 按声明渲染（WebView 子页或原生表单）。需要同时改 DSH、网关和 App，属于新功能。
3. **渲染器方案**：若插件 UI 基于可移植的组件 schema，可在 Flutter 实现一个渲染器；改动最大，但最原生。

在没有路线 2/3 之前，不要假设创造模式生成的页面会自动出现在 Flutter 侧边栏或首页；它只存在于 DSH Web 客户端。

## 6. 2026-11-19 移动端表面（P1 开发中）

- 网关新增 `client/mobile-bridge.js`（客户端半）与 `plugins.mobileContributions`（viewer RPC）；`package.json` 补 `exports["./client"]` 后客户端半才真正进入 boot graph。旧的 `client/panel.js`（手机远控设置）仍不在本次范围内。
- 清单格式为 `package.json` 的 `dsh.mobile`（schemaVersion 2）；placement 为 `main`、`sessionView`、`rightTab`，target 分别是 `main` key、`conversation.view` id、`sidebarRight` kind。
- 激活路径：`main` 用 `ctx.layout.selectPanel`；`sessionView` 用 `uiWorkspace.openSession` + 点击 `[data-conversation-tabs] button[role=tab]`；`rightTab` 用 `ctx.sidebarRight.openTab`（手机宽度不支持）。
- URL 用 `#dshMobile=1&…` 片段，不用查询参数；launch-token 认证的 `303 Location: ./` 会丢掉查询参数。
- Windows 宿主探测结果见 `docs/PLUGIN_MOBILE_PROBE.md`；Android WebView 的 fragment 行为、rightTab 和 APK 内 runtime 更新仍待验证。
