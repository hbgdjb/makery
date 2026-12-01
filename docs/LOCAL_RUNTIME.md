# 本地 DSH 运行时

本文说明 Android 单 APK 内置 DSH Host 的组成、启动流程、网关、模型配置和已知边界。

## 1. 组成

| 组件 | 当前实现 |
|---|---|
| DSH 内核 | `@deepseek-ai/dsh-* 0.2.2-rc.1`，使用原 Agent loop 和 Cordis 插件体系 |
| Node | Termux Node 24.22.2 ARM64，以 `jniLibs/libnode.so` 从 `nativeLibraryDir` 执行 |
| 网关 | `@local/dsh-mobile-gateway 0.1.29`，监听 `127.0.0.1:9450` |
| DSH Web | `127.0.0.1:3080`，App 内 WebView 打开 |
| shell / 工具 | bash 5.3、git 2.56、ripgrep 15.2、Python 3.14、pnpm 11.28.5 |
| PTY | node-pty 1.2.0-beta.15，Android ARM64 重编 |
| 图片 | `@img/sharp-wasm32` |
| Office | LibreOffice WASM（`patch_libreoffice_android_wasm.py` 允许 Android 回退） |
| 运行时标记 | `dsh-0.2.2-rc.1-android-55` |

## 2. 启动链路

```text
App 启动
  └─ DshRuntime.installIfNeeded()
       ├─ 检查 files/dsh/runtime/.version
       ├─ 解压 assets/dsh-runtime.zip
       ├─ 解压 assets/abi/<abi>/libs.zip / git.zip / python.zip
       ├─ 准备 pnpm store 与插件依赖
       └─ 写版本标记
  └─ DshRuntimeService（前台服务 + partial wake lock）
       └─ ProcessBuilder(nativeLibraryDir/libnode.so)
            └─ DSH Host（profile=local，
                入口 node_modules/@deepseek-ai/dsh/lib/bin.js）
                 ├─ gateway 127.0.0.1:9450
                 └─ dsh-web-app 127.0.0.1:3080
  └─ App 读取 files/dsh/local-connect.json
       └─ 自动 pairing 并连接 /mobile
```

首次启动需要解压约 136 MB 运行时和工具链，耗时会因设备存储速度而不同。

## 3. 运行时目录

```text
files/dsh/
  runtime/                 DSH JS、node_modules、pnpm store
  home/.dsh/               DSH_HOME、profile、会话
  model-config.yml         启动 --patch 覆盖
  local-connect.json       本机配对信息（0600）
  host.log                 Host 日志
```

可执行文件全部以 `lib*.so` 放在 `jniLibs`，启动时在私有目录建立同名软链并设置 `LD_LIBRARY_PATH`。

## 4. 网关

`@local/dsh-mobile-gateway` 负责：

- dsm/1 WebSocket 协议、配对、设备和 RPC；
- 会话列表、快照、流式 assistant delta、工具、turn、审批、提问；
- 本机模型配置动态应用；
- 工具参数错误的结构化上报；
- 终端、文件、通知等桥接；
- 插件中心：`plugins.list/settings/setSettings/indexes/setIndexes/catalog/detail/entryDetail/inspect/install/uninstall/update/cancelInstall/operation/lastOperation/checkUpdates`。安装/卸载/更新由 Host 内的 `pluginManager` 执行，网关维护操作快照并广播 `plugin.operation`；不使用 WebView 自动化。
- 插件保护：`@local/dsh-mobile-gateway` 在 runtime 的 `PROTECTED_PLUGINS` 中；网关侧再次拒绝停用/卸载自身和受保护目标。内核插件条目只读，App 通过 Bundle 开关管理可选功能。
- 安装来源：默认只接受已配置索引的 registry 包名/精确版本；本地路径、file:/git/tarball、自定义 registry 需要开启 `allowAdvancedSources` 并二次确认。安装前用 `inspect` 校验 expectedName/expectedVersion，失败不启动操作。
- 操作串行：同一时间只允许一个 install/update/uninstall；事件带发起设备并只向 owner/发起者发送；spec 凭据脱敏；15 分钟超时；`lastOperation` 持久化，Host 重启后显示 `OPERATION_INTERRUPTED`。
- 载荷：`plugins.list` 默认剥离 base64 图标，支持 `includeEntries/includeRows/includeIcons`；detail Markdown 截断 512KB。

关键事件：

- `session.snapshot`：按 key 合并，不进入重放环；
- `session.assistant`：40ms 合批；重连时带 `baseline {attemptId,revision,text,reasoning}`；
- `session.error`：带 `recoverable` 和 `failure {stage,class,tool,retryable,retryHint}`；
- `session.status`：包含 `running` / `followLost`。

### 4.1 中途引导（steer / queue）

- `session.prompt` 支持可选 `delivery: 'steer' | 'queue'` 和 App 生成的 `requestId`。未显式指定时，网关按会话是否正在运行选择：运行中默认 `steer`，空闲默认 `queue`。
- 返回 `{accepted, requestId, delivery, fallback?}`。上游明确以“模式不支持”拒绝 steer 时才回退 queue 并标记 `fallback`；超时、断网等不确定失败不重试，避免重复投递。
- DSH 把 `requestId` 持久化为用户消息的 `source.rpcId`。`session.message` 的 user wire 带回 `requestId` 与 `sourceKind`，App 按 `requestId` 精确对账；文本只作为旧网关的唯一匹配兜底。
- 只有 `source.kind === 'user'` 的消息进入手机记录。时间快照（`time-context`）、模型切换通知（`model-selection`）、技能目录、审批、定时消息、工具注册表等 Host 上下文只对模型可见，不显示在聊天里；被过滤的来源会写日志，便于诊断未来新增的人类来源。
- App 把未确认引导放在输入框上方“待处理”区：发送中 / 已插入，等待下一步生效 / 已排队，当前任务结束后执行 / 发送失败 / 状态未知。服务端确认后才按事件顺序进入对话，因此不会切断过程面板，也不会被重连快照清除；同一文本的多条引导按不同 `requestId` 区分。
- 执行中发送不会重置本轮计时、`_bodyStarted`、`_turnHasActivity` 或 `_waitingForAssistant`；排队消息在当前 turn 结束后显示“排队消息等待执行”，而不是闪回空闲态。

## 5. 模型配置

设置 →「模型服务」写入两条路径：

1. 网关 `models.configure`：更新 DSH settings 和 credentials，通常无需重启；
2. Native `setModelConfig`：写 SharedPreferences + `model-config.yml`，供下次启动 `--patch` 和 `apiKeyEnv` 使用。

Key 按 `preset + api + 规范化 Base URL` 分槽存储。切换供应商、端点或协议时不会复用旧 Key；清空 Key 或恢复默认可显式清除。网关无法安全读取 Native 分槽 Key 时返回 `requiresRestart`，App 会重启 Host 后使用正确 Key。

模型发现由 Native `discoverModels` 执行：输入 Key 或该槽已保存 Key 都可探测，Key 不回到 Dart。支持 OpenAI `/models`、Anthropic `/v1/models`（分页）、Gemini `/v1beta/models`、Ollama `/api/tags`，默认过滤非对话模型。保存只接受探测结果或显式手动输入的模型；预设模型只作为“常见模型”提示，不进入保存列表。配置会记录 `modelsSource` / `discoveredAt`，用于下次打开页面展示来源和旧配置警告。

无 Key 时不再注入 `dummy`；DSH 会报明确的凭据缺失。

## 6. 工具参数容错

`dsh-llm-pi-ai` 在流式阶段按 tool call 累积原始参数：

- delta / cumulative / duplicate 合并；
- 提取首个完整 JSON；
- 接受空白、deep-equal 重复、无 `{["` 的纯说明尾；
- 修复尾逗号、单引号、智能引号、字符串内裸换行；
- 拒绝两个不同 JSON、截断、数组、超过 256KB。

无法修复时抛 `MALFORMED_RESPONSE`。L4 补丁会在 `dsh-agent-loop` 内把它降级为工具级错误：写入一条 `ToolArgumentRepair` 的 isError `tool/result`（坏参数用 `{}` 占位，保留 call id/name），不执行任何工具，然后在同一个 step 内让模型重发。每个 turn 最多修复 2 次，超限才结束 turn。`DSH_TOOL_ARG_REPAIR=0` 可关闭，`DSH_TOOL_ARG_REPAIR_MAX` 可调整预算。

App 的 L1 自动续跑保留为兜底；修复消息带 `[[dsh:auto-repair]]` 哨兵，网关从聊天记录和快照中过滤。

## 7. 权限与安全

- 本机网关只监听 loopback；远程模式关闭。
- 文件访问默认限制在工作区；全盘访问需要用户显式授权 `MANAGE_EXTERNAL_STORAGE`。
- 工作区可选设备存储或 SD 卡上的应用专属目录（`Android/data/<pkg>/files/workspace`），不新增存储权限；拔卡后目录不可达，新建会话会明确报错。
- 回环连接（`127.0.0.1`）自动授予 owner，供本机 App 管理自己的插件；LAN 设备仍使用配对配置的 tier。
- sandbox 为 fs-only + 审批，不做 OS 级隔离。
- API Key 存 App 私有 SharedPreferences；迁移 Android Keystore 尚未完成。
- 不要把 `tools/.device.json`、运行时凭据或 API Key 提交到仓库。

## 8. 构建

```powershell
cd G:\dsh-harness-mobile-work\app
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64
```

构建前：

- `assets/dsh-runtime.zip` 已包含最新 gateway；
- `assets/abi/arm64-v8a` 与 `jniLibs/arm64-v8a` 已切换为目标 ABI；
- `RUNTIME_VERSION` 已递增；
- 使用 `useLegacyPackaging=true`、`extractNativeLibs=true`、`noCompress("zip")`。

标准版构建使用 `python tools/build_standard.py --target-platform android-arm64`，产物为 `dist/dsh-mobile-standard-v{app}-build{build}-arm64.apk`，并写入 `dist/manifest.json` 与 `.sha256`。

## 9. 已知限制

- Windows PowerShell / Windows ACL / Electron-only 插件不可用。
- 本地模型引擎仍是 stub，尚未接入 llama.cpp / sd.cpp。
- 自动探测模型仍使用输入框 Key，尚未使用已保存 Key。
- 模型能力元数据仅接入 `input`（Vision 开关：`input: [text, image]`）；contextWindow、maxOutputTokens、tools 尚未接入。
- 保存模型配置暂不检查运行中会话，也不批量迁移旧会话模型。
- 远程 LAN/Tailscale 代码保留，但当前默认关闭。

### 9.1 Android 工具链适配（android-55）

应用私有根目录指 `files/dsh`；`HOME` 是 `files/dsh/runtime/home`，所以 `$HOME/../..` 就是它。

- Git：`GIT_EXEC_PATH` 指向 `files/dsh/git/libexec/git-core`；`git.zip` 内置真实 `git-remote-http(s)` helper，`linkGitHelpers()` 只把与 `libexec/git` 同尺寸的多调用副本链到 `libgit.so`，真实 helper 和脚本保留自己的字节并补执行位；首次启动写 `$HOME/.gitconfig` 默认身份。
- `dsh` / `dsoffice`：`writeShellEnvironment()` 在 `files/dsh/bin` 写可执行 PATH shim（`#!/system/bin/sh` + `exec libnode.so`）。Termux bash 在 `bash -c` 下不会读取 `BASH_ENV`，所以 shim 是主路径；`dsh-env.sh` 仅保留给脚本文件调用。
- Office：`tools/patch_libreoffice_android_wasm.py` 放宽 `libreoffice-kit` 的平台守卫，`XDG_DATA_DIRS=/system` 让 WASM 使用 `/system/fonts`。
- Vision：模型服务页开关默认开启，写入 `vision`，Native 与网关都展开为 `input: [text, image]`；纯文本配置可显式关闭。
