# DSH 插件 API 能力探测（P0）

> 日期：2026-11-17（初始探测）；2026-11-18 优化落地见 §6  
> 运行时：DSH `0.2.2-rc.1`（初始探测 `dsh-0.2.2-rc.1-android-46`；当前 `android-54`）  
> 对照方案：[高级设置与插件中心 v2](plans/advanced-settings-plugin-center-v2.md)

## 1. 结论

**插件安装/卸载走路线 A：DSH 运行时自带 `pluginManager`。**

- `pluginManager` 已随 `@deepseek-ai/dsh-base` 挂载，网关现有的 `plugins.list` / `setBundleEnabled` / `setPluginEnabled` 就是调用它。
- 安装、卸载、更新、取消、版本检查、详情读取都有原生方法，**不需要 Native 手写 profile、pnpm 命令或备份回滚**。
- 安装由 Host 内的 `pluginManager` 调 pnpm 完成；失败时它自己恢复 `package.json` 和 `pnpm-lock.yaml`。
- 安装不要求先停 Host：base bundle 已挂载 HMR（`root: []` 只关闭源码文件监听，不关闭 profile recomposition），Plugin Manager 操作通常返回 `applied`；只有返回 `restart-required` 时才由 App 调 Native 重启 Host（App 不退出，即“准热插拔”）。
- `pluginMarket` 已随 `@deepseek-ai/dsh-experimental-plugin-market-bundle` 挂载，Discover、索引、条目详情和兼容性都走原生服务；索引格式是 DSH 的 format 1。
- 路线 B（`dsh plugin` CLI）和路线 C（Native profile+pnpm）本期不需要。

## 2. 证据

### 2.1 服务挂载

```text
runtime/dsh/node_modules/@deepseek-ai/dsh-base/cordis.patch.yml
  - id: plugin-manager
    name: '@deepseek-ai/dsh-plugin-manager'

runtime/dsh/node_modules/@deepseek-ai/dsh-experimental-plugin-market-bundle/cordis.patch.yml
  - id: plugin-market
    name: '@deepseek-ai/dsh-plugin-market'
```

本机 `home/.dsh/profiles/local/package.json` 的 `dsh.profile.bundles` 已包含
`@deepseek-ai/dsh-base` 和 `@deepseek-ai/dsh-experimental-plugin-market-bundle`。

### 2.2 `pluginManager` 方法

来源：`@deepseek-ai/dsh-plugin-manager/lib/index.js` 的 `PluginManager` 类与
`lib/typert.remote-client.js` 的生成 schema。

| 方法 | 用途 | 关键返回 |
|---|---|---|
| `listBundles()` | 已安装/内置/可选 bundle | `name/official/availability/version/enabled/installed/optional/removable/updatable/readOnlyReason/source/installTarget/rows/error` |
| `listPlugins()` | 当前 Loader 插件条目 | `entryId/moduleName/enabled/phase/readOnlyReason/patchId` |
| `inspect(spec, { registry? })` | 安装前检查 spec | `accepted`（name/version/bundle/registry）或 `refused`（problem/reason） |
| `installBundle(spec, { enabled?, saveExact?, requestId?, approvedBuilds?, registry? })` | 安装 | `changed/application/stage/target/error/packageResult/bundle/version/pendingBuilds/restartReason` |
| `removeBundle(name)` | 卸载 | 与 install 同形 |
| `updateBundle(name, version, { requestId? })` | 更新 | `from/to/step/result/restore` |
| `cancelInstall(requestId)` | 取消安装 | `cancelled / not-running / too-late` |
| `waitForInstall(requestId)` | 追回丢失的安装结果 | 安装结果或 `null` |
| `listVersions(name, { registry? })` | 检查更新 | `status/installed/versions/omitted/attempts` |
| `readBundleDetail(name, language, { npmFileSources? })` | 读取 README/详情 | `{ status: 'found'|'none', origin, path, markdown }` |
| `registries()` | 可用 registry | `registry/fallbackRegistries/resolved` |

`application` 取值：`applied` / `restart-required` / `failed` / `cancelled` / `overridden`。
`restart-required` 时带 `restartReason`。HMR 服务由 base bundle 挂载（`root: []`），
Plugin Manager 的 profile recomposition 仍然可用，因此新装 bundle 通常能直接 `applied`。

### 2.3 安装状态事件

由 `pluginManager` 在 owner context 发出，均带调用方生成的 `requestId`：

```text
plugin-manager/install-state  { requestId, phase: installing|cancelling|applying, attempt? }
plugin-manager/install-log    { requestId, jobId, argv, cwd, stream, text, exitCode }
plugin-manager/update-state   { requestId, step: checking|removing|installing|restoring }
plugin-manager/operation      每次服务调用的开始/结果记录
plugin-manager/changed        操作完成；页面下次读取时生效
```

P1 只读插件中心不需要订阅；P2 安装进度页可用 `install-state` / `install-log` 或
`waitForInstall` + 轮询。

### 2.4 `pluginMarket` 方法

来源：`@deepseek-ai/dsh-plugin-market/lib/index.js` 与 README。

| 方法 | 用途 |
|---|---|
| `listIndexes()` | 已配置索引及上次读取错误 |
| `setIndexes(urls)` | 写入索引列表（经 Settings，替换整个列表） |
| `search(url, query)` | 分页搜索已配置索引；返回 `plugins/versions/installation/compatibility/fetchedAt/nextOffset` |
| `entry(url, name)` | 单条插件（非 Remote，可网关内部用） |
| `readEntryDetail(url, name, version, language, { refresh?, npmFileSources? })` | 条目 README/详情 |

索引格式：`@deepseek-ai/dsh-plugin-market-index` format 1；`parseMarketIndex` 校验，
`marketInstallTarget(name, version)` 生成 `{ spec, registry? }`。每条的
`install` 字段可直接交给 `pluginManager.installBundle`。

### 2.5 `pluginInventory`

`@deepseek-ai/dsh-host-plugin-inventory` 提供 `pluginInventory/list`，返回 Loader 当前
条目与每个 Agent preset 的插件组成，只读。现有 `plugins.list` 已包含 `listPlugins()`，
P1 可直接复用。

## 3. pnpm 启动与 Host 入口（已修复）

P1 时 `DshRuntime.kt` 直接启动：

```text
node --expose-internals dsh/node_modules/@deepseek-ai/dsh-desktop-host/lib/cli.js
  --profile local --no-open --port 3080
```

`cli.js` 的 `runDesktopCli()` 注入一个桌面布局的 `packageManager`，
指向移动端不存在的 `<runtimeDir>/../runtime/primary-runtime/dependencies/pnpm/bin/pnpm.mjs`。
`pluginManager` 安装时会优先使用这个 facts，导致 pnpm 启动失败。

**P2 修复**：`HOST_ENTRY` 改为 `node_modules/@deepseek-ai/dsh/lib/bin.js`，
直接使用 DSH 公共 CLI 入口。这样 `profileContext.packageManager` 为空，
`pluginManager` 回退到 `pnpmCommand: "pnpm"`，而 Host 的 `PATH` 已包含
`files/dsh/bin/pnpm`（`DshRuntime.linkAll()` 的 wrapper）。

验证：

- 在 Windows 上以同一入口启动 `--profile local`，3080/9450 均监听。
- 通过网关执行 `plugins.install`（本地纯 JS 测试 bundle），pnpm 12.10.1 成功写入
  `package.json`、`pnpm-lock.yaml` 和 `node_modules`，`plugins.list` 出现新 bundle。
- 执行 `plugins.uninstall` 后依赖和 bundle 选择被移除。
- Android 真机仍需复验 wrapper 的 `DSH_NODE_BIN` / `DSH_PNPM_JS` 环境。

## 4. 验证状态

### 4.1 已在 Windows + 本机 profile 验证

- [x] 真实安装纯 JS 测试 bundle `@dsh-mobile-test/hello`，`packageResult` 退出码 0。
- [x] 安装结果为 `application: restart-required`（当前 profile 未启用 HMR 即时重组）。
- [x] 卸载成功，`plugins.list` 中消失。
- [x] 网关订阅 `plugin-manager/install-state`，客户端收到“正在安装依赖（源 1/2）”“正在应用插件”等阶段。
- [x] `plugins.indexes` / `plugins.setIndexes` / `plugins.catalog` 使用本地 HTTP format-1 索引验证通过。
- [x] 回环连接自动获得 owner（本机 App 控制自己的 Host），旧的 operator 本机令牌也生效。

### 4.2 仍需设备/真实网络

- [ ] Android 上 pnpm wrapper、`node_modules` 和 store 的写入。
- [ ] Native 重启 Host 后 App 自动重连并看到新 bundle。
- [ ] 取消、失败回滚、更新和版本检查的真实失败路径。
- [ ] HTTPS 索引、代理、TLS 与 `pluginMarket.search`。
- [ ] 磁盘不足、离线、坏包、安装脚本被 pnpm 拦截时的 UI 文案。

## 5. 对方案的修正

- 原方案 5.3.1 的 A/B/C 矩阵中，**A 已确认可用**，P2 直接实现 A。
- 原方案 5.3.2（profile + pnpm 兼容层）本期不实现。
- 原方案 5.4 的“停止 Host → 备份 → 安装”改为：
  `installBundle`（Host 运行中）→ HMR recomposition；若 `restart-required` 则 Native 重启 Host → 验证。
  备份/回滚由 DSH 自己做；Native 只负责重启和 UI 状态。
- 原方案 6.2 的 `pluginProfile/pluginInstall/...` Native 方法可缩减为
  `runtimeInfo/storageInfo` 和 Host 重启；安装动作走网关 RPC。

## 6. 2026-11-18 插件系统优化落地（网关 0.1.28 / runtime android-54）

- 运行时把 `@local/dsh-mobile-gateway` 加入 `PROTECTED_PLUGINS`：
  `tools/patch_official_bundles.py` 应用/检查/回滚，`tools/verify_plugin_protection.mjs`
  在隔离 Host 中验证 5 项保护，`tools/zip_runtime.py --require-protected-plugins` 作为打包门禁。
- 新增 `plugins.settings` / `plugins.setSettings`（owner），持久化 `plugin-settings.json`；
  `allowAdvancedSources` 默认关闭。
- `plugins.install` 默认只接受 registry 包名/精确版本；高级来源需 `advanced=true` 且设置已开启；
  安装前 `inspect` 校验 expectedName/expectedVersion；拒绝 gateway/受保护包；自定义 registry
  必须属于 DSH 已配置 registry 列表（高级来源除外，但仍校验 HTTPS/凭据）。
- `setBundleEnabled`/`setPluginEnabled` 不再把 `application=failed/overridden` 当成功；
  网关拒绝 gateway、management-required、kernel entry、required bundle、not-removable/not-updatable。
- 操作同一时间只允许一个；事件带 initiator 且只向 owner/发起设备发送；spec 凭据脱敏；
  15 分钟超时；`lastOperation` 持久化，Host 重启后为 `OPERATION_INTERRUPTED`。
- `plugins.list` 支持 `includeEntries/includeRows/includeIcons`，默认剥离 base64 图标；
  detail Markdown 截断 512KB；`plugins.setIndexes` 非数组返回 `BAD_REQUEST`。
- 错误映射保留 DSH code/details，并映射为 `PLUGIN_PROTECTED`、`PLUGIN_NOT_REMOVABLE`、
  `PLUGIN_TOGGLE_FAILED`、`MARKET_FETCH_FAILED` 等稳定错误码。
- 测试：网关 53/53、typecheck 通过；Flutter analyze 0、tests 83/83；
  `verify_plugin_protection.mjs` 5/5 PASS。
- 仍未在 Android 真机验证：pnpm wrapper、安装后重启重连、真实 HTTPS 索引、更新/取消/失败回滚。
