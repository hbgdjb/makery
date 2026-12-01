# 特别版（固定供应商 / 内置 Key）

> 这是可选构建，不影响普通版。特别版使用独立包名 `com.dshmobile.dsh_mobile.special`，
> 模型设置页固定为内置供应商与模型子集，并内置构建时注入的 Key。

## 1. 安全警告

- **APK 里的 Key 一定会被提取。** `assets/special-edition.json` 可以被 `unzip` 直接读出；
  任何拿到 APK 的人都能用你的 Key 发请求。
- 费用、限流、封号、供应商条款风险由 Key 所有者承担。大多数供应商禁止共享/转售 Key。
- 不要把特别版 APK 公开上传；只发给可信的人。
- 更安全的替代：自建代理（Key 只在服务器）、让用户自填 Key、或短期令牌。
- 本仓库不会把 Key 写入源码、日志、文档或源码包；`.secrets/` 与特别版 asset 已加入 `.gitignore`。

## 2. 固定内容

| 项目 | 值 |
|---|---|
| 供应商 1 | Open Design（`https://amr-link.open-design.ai/v1`） |
| 供应商 1 模型 | DeepSeek V4.1 Flash (`deepseek-v4.1-flash`) |
| 供应商 2 | Agnes（`https://api.agnes-ai.cn/v1`） |
| 供应商 2 模型 | `agnes-3.0-flash`，`maxTokens=65536` |
| 默认模型 | DeepSeek V4.1 Flash |
| 包名 | `com.dshmobile.dsh_mobile.special` |
| 应用名 | DSH Mobile 特别版 |

模型设置页按供应商分组显示这些模型；供应商、端点、Key 均不可编辑。内置 Key 不返回给
Flutter，也不会出现在设置页或日志里。切换供应商时会写入对应端点/Key 并重启本机 DSH。

## 3. 构建

1. 把 Key 写入本地文件（一行，仅 Key）：

   ```text
   G:\dsh-harness-mobile-work\.secrets\special-key.txt   （Open Design）
   G:\dsh-harness-mobile-work\.secrets\agnes-key.txt     （Agnes）
   ```

2. 配置（已提供模板）：

   ```text
   G:\dsh-harness-mobile-work\.secrets\special-edition.json
   ```

   使用 `providers` 数组，每个供应商有自己的 `baseURL`、`api`、`keyFile` 和 `models`。
   `models` 可以写显示名或真实 ID；构建脚本会用各自的 Key 调 `/models` 自动匹配真实 ID。
   Agnes 的 `baseURL` 为 `https://api.agnes-ai.cn/v1`，协议按 OpenAI Chat Completions 处理。

3. 先检查各供应商实际模型列表（不打印 Key）：

   ```powershell
   python tools\build_special_edition.py --list-models
   ```

4. 构建：

   ```powershell
   python tools\build_special_edition.py
   ```

   产物：`dist\dsh-mobile-special-v{app}-build{build}-arm64.apk` 与 `.sha256`，并写入 `dist\manifest.json`。

脚本会临时把 `specialEdition=true` 写入 `android/gradle.properties`，构建后恢复；
临时 asset 也会在构建后删除。普通 `flutter build apk` 不会包含特别版 asset。

## 4. 行为

- App 启动时读取 asset，把固定 provider、模型列表和内置 Key 写入 `dsh_runtime` prefs 与模型 overlay。
- 普通模型设置页被替换为只读的特别版页面；用户只能在两个供应商的内置模型之间选择默认模型（Open Design `deepseek-v4.1-flash`、Agnes `agnes-3.0-flash`）。
- 用户的选择会在下次启动时保留；如果选择不在允许列表，回退到默认模型。
- Chat 的模型选择器仍由 DSH 的模型 catalog 驱动，因此只会看到这两个模型。
- 其他功能（工作区、插件中心、文件、终端等）与普通版一致。

## 5. 与正式版共存

- 包名不同：`com.dshmobile.dsh_mobile` 与 `com.dshmobile.dsh_mobile.special`，Android 视为两个独立应用；数据、SharedPreferences、工作区、会话、插件、设备令牌完全隔离。
- **不能同时运行两个本机 Host**：两边都绑定 `127.0.0.1:3080`（Web）、`9450`（网关）和 `9451`（面板）。先启动的那个会占用端口，后启动的 Host 会启动失败或连到对方的端口导致认证失败。
- 切换版本前，先强制停止另一个 App（系统设置 → 应用 → 强制停止），或重启手机后再打开目标版本。
- 两个版本各有一份完整运行时，存储占用约为 APK 250 MB ×2 + 解压运行时数百 MB ×2；存储紧张时只保留一个。
- 两个版本不共享工作区、会话或插件；需要跨版本使用同一目录时，目前没有原生入口。

## 6. 已验证 / 未验证

- 供应商模型列表已确认：Open Design 的 `deepseek-v4.1-flash`，Agnes 的 `agnes-3.0-flash`（`https://api.agnes-ai.cn/v1` 的 `/models` 返回）。
- 单供应商阶段已在 `zcode_test` x86_64 模拟器验证：安装、首次解压、pnpm provisioning、首页连接、模型切换、实际回复 `OK`、重启后保留。
- 多供应商代码已通过 `flutter analyze` / `flutter test` / Kotlin 编译；x86_64 多供应商包已安装并进入首页，按用户要求未继续逐页验证。
- 最终 ARM64 特别版：`dist/dsh-mobile-special-v1.1.0-build2026111801-arm64.apk`，SHA-256 `98550287d9ac0f1a628af3ae350a3076fbef11689276425c3b6e60a548ed425d`，包含网关 0.1.25 / runtime android-50。
- Agnes 的 `maxTokens=65536` 已写入模型元数据；直连 `agnes-3.0-flash` + `max_tokens=65536` 返回 200/OK。网关 0.1.25 只把 `source.kind === 'user'` 的消息放进手机记录，`time-context`、`model-selection` 等 Host 上下文均过滤。
- 未验证：真机安装/启动、Agnes 实际请求、供应商限流/余额策略、长期使用成本。
