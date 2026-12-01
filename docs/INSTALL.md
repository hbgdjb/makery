# 安装与验收（M1 + M2）

> 工程实际路径：`G:\dsh-harness-mobile-work`。不要放回中文路径，Flutter analyzer 在中文路径下会崩。
> 工作区 `G:\新建文件夹\zcode\研究\deepseek-harness-mobile` 是指向它的 junction。

## 1. 依赖

| 组件 | 位置 |
|---|---|
| Flutter SDK | `C:\DevTools\flutter`（3.47.9） |
| JDK 17 | `C:\DevTools\jdk\jdk-17.0.20.1+1` |
| Android SDK | `C:\Users\29316\AppData\Local\Android\Sdk` |
| NDK | `...\Sdk\ndk\28.2.13676358`（r28c，Tencent 镜像安装） |
| Node / pnpm | DSH 运行时自带 |
| DSH CLI | `G:\DSH\resources\runtime\cli\bin\dsh.cmd` |

构建前设置：

```powershell
$env:JAVA_HOME='C:\DevTools\jdk\jdk-17.0.20.1+1'
$env:ANDROID_HOME='C:\Users\29316\AppData\Local\Android\Sdk'
$env:GRADLE_USER_HOME='C:\Users\29316\.gradle'
$env:FLUTTER_STORAGE_BASE_URL='https://storage.flutter-io.cn'
$env:PUB_HOSTED_URL='https://pub.flutter-io.cn'
```

## 2. 构建并安装插件

```powershell
cd G:\dsh-harness-mobile-work\plugin
& 'G:\DSH\resources\runtime\primary-runtime\dependencies\node\bin\node.exe' `
  'G:\DSH\resources\runtime\primary-runtime\dependencies\pnpm\bin\pnpm.cjs' install
.\scripts\dev-install.ps1 -Profile mobiletest
```

脚本会：`tsc` 构建 → `pnpm pack` → `dsh plugin add` → 把 bundle 加进 profile 的 `dsh.profile.bundles`。

## 3. 启动测试 profile

```powershell
& 'G:\DSH\resources\runtime\cli\bin\dsh.cmd' --profile mobiletest --no-open --port 3082
```

- Web UI：`http://127.0.0.1:3082/?token=...`（启动日志会打印）
- 配对面板（web profile）：`http://127.0.0.1:3082/dsh-mobile/`
- 独立面板兜底：`C:\Users\29316\.dsh\mobile-gateway\panel-url.txt`
- 插件监听：`wss://<LAN IP>:9450/mobile`
- TLS 指纹与配对码都在面板里。
- 面板「连接地址」会列出局域网 / Tailscale（`100.x`）/ IPv6 ULA；点选后二维码切换主地址，其余地址写入 `alt`。跨网段、校园网配置见 [`REMOTE_ACCESS.md`](REMOTE_ACCESS.md)。

## 4. 构建 APK

```powershell
cd G:\dsh-harness-mobile-work\app
flutter build apk --debug
# 分发包
flutter build apk --release
```

产物：

- 调试：`build\app\outputs\flutter-apk\app-debug.apk`
- 发布：`build\app\outputs\flutter-apk\app-release.apk`；仓库内的分发副本是 `dist\dsh-mobile-1.0.0-release.apk`，校验值见同目录 `.sha256`。

构建注意：

- Gradle 用本机缓存的 9.4.1（`GRADLE_USER_HOME=C:\Users\29316\.gradle`）。
- AGP 9.2.1 / Kotlin 2.3.0（本机缓存版本）；新版模板的 9.1.0/2.4.0 在离线环境取不到。
- 所有 Android 子项目被 `android/build.gradle.kts` 强制到 `compileSdk=36`、`buildToolsVersion=36.1.0`；旧插件默认的 34/36.0.0 没有安装。
- Maven 走阿里云镜像；`C:\Users\29316\.gradle\init.d\aliyun-mirrors.gradle` 给所有 buildscript 注入镜像，Flutter SDK 的 `packages/flutter_tools/gradle/settings.gradle.kts` 也打了镜像补丁（备份 `.bak-dsh-mobile`）。
- NDK 28.2.13676358 与 CMake 3.22.1 从 Tencent 镜像安装；缺任意一个，Flutter/Gradle 会尝试访问 `dl.google.com` 并超时。
- `pubspec.yaml` 用 dependency_overrides 把 `path_provider_android` 钉在 2.2.17、`shared_preferences_android` 钉在 2.4.0；新版本走 JNI，需要 CMake/NDK 原生构建。
- 项目 Kotlin 2.3.0（缓存版本）；Flutter 提示未来需 ≥2.3.20，不影响当前构建。
- `file_picker 11.0.3` 在 AGP 9 下假定启用了 built-in Kotlin，而 Flutter 模板设置了 `android.builtInKotlin=false`，会导致 `FilePickerPlugin` 没被编译。`app/android/build.gradle.kts` 里对 `file_picker` 显式 `apply org.jetbrains.kotlin.android` 并设 `jvmTarget=17`；升级 file_picker 后如果出现同样报错，先检查这段兼容代码是否还需要。

## 5. 模拟器验收

```powershell
# 启动 zcode_test 模拟器后
adb devices
adb install -r app\build\app\outputs\flutter-apk\app-debug.apk
```

App 内：

1. 电脑 IP 填 `10.114.107.195`（或 `ipconfig` 的 LAN IPv4），端口 `9450`，扫描面板二维码或手填指纹/配对码。
2. 连接成功后进入首页（问候 + 输入框）；点「全部会话」应看到真实会话列表。
3. 从「全部会话」打开会话 → 发消息 → 观察流式文本和工具卡片。
4. 电脑端触发审批 → 手机顶部审批条 → 允许/拒绝。
5. 关闭 Wi-Fi 10 秒再开 → 自动重连；杀掉 App 前通知栏应有前台服务。
6. 组网回退：手机装 Tailscale 并登录同一账号，在 LAN 下扫码配对 → 关 Wi-Fi 切移动数据 → App 应在数秒内从 LAN 地址切到 `100.x` 并重连。设置页「连接地址」应同时列出两条。

模拟器访问宿主机：可用 `10.0.2.2` 代替 LAN IP；mDNS 在模拟器里通常不可用，手动 IP/二维码即可。模拟器无法直接验证 Tailscale 打洞，回退逻辑用「一个不可达地址 + `10.0.2.2`」也能测。

## 6. M1 验收结果（2026-11-10）

已在 `zcode_test` 模拟器 + `mobiletest` profile 上验证：

- 手动 IP + 证书指纹 + 配对码配对成功；设备令牌持久化，DSH 重启后 App 自动重连。
- 真实会话列表（标题/模型/时间/运行状态）、历史消息、工具卡片加载成功。
- 手机发消息后 Agent 真实回复；`session.assistant` 流式增量与 `session.message` 最终消息都到达。
- 电脑端触发 `write` 的 danger-full-access 审批 → 手机顶部审批条 → 拒绝 → Agent 收到 `rejected` 并停止；`approval-debug.log` 记录 `decide`。
- 前台服务通知常驻（“已连接 10.0.2.2”），按 Home 后进程存活。
- mDNS 广播可被 `bonjour-service` 发现（TXT 带 `fp/port/path`）。
- 插件单测 16/16 通过（M1 当时 5/5；M2 后 9/9；2026-11-11 网络策略用例补到 16/16）；`flutter analyze` 0 issues；`flutter test` 7/7 通过。

## 7. M2 验收结果（2026-11-10）

后端 e2e（`node tools/e2e-m2.mjs`，`mobiletest` profile）：

- capabilities：`sessions/approvals/files/terminal/notifications` 全部 `true`。
- `file.list` → `.zcode`；`file.read` 读取 plan markdown 20 行；`file.download.start/chunk` 下载 21441 B；`file.upload.start/chunk/finish` 返回 receipt。
- `terminal.create` 返回 `running` + `cmd.exe`；`terminal.follow` 收到 snapshot/output/ack；`terminal.command pwd` 输出 `/g/新建文件夹/zcode/研究`；`terminal.resize` 返回 state；`terminal.close` 成功。
- 终端诊断脚本：`node tools/e2e-terminal.mjs`（shells/environment/follow/command/resize/close）。

App 验收（模拟器）：

- 会话页右上角「…」→「工作区文件」：目录浏览、文本预览、下载；符号链接越界会报错（工作区里的 `deepseek-harness-mobile` junction 属于预期拒绝）。
- 会话页右上角「…」→「远程终端」：显示真实 cmd banner，输入 `pwd` → 二次确认弹窗 → 执行 → 输出 `/g/新建文件夹/zcode/研究`；ANSI/OSC 已清理。
- 聊天页「+」选择 `mobile-upload.txt` → 附件 chip 显示 20 B → 发送 prompt → Agent 读取并回复 `hello-from-emulator`。
- 通知栏出现任务完成通知（会话标题）与「已连接 10.0.2.2」前台服务通知；待审批通知走同一 `notify` 通道。
- 多端审批同步：e2e 设备拒绝审批后，手机上的审批条通过 `approval.resolved` 自动收起，不会留下过期卡片。
- 插件单测 8/8（新增 terminal 白名单/串联/审计/附件冲突、审批结果广播/超时回退用例）。
- 2026-11-10 补丁：会话事件（`session.message/assistant/tool/turn`）统一补 `sessionId` 后再广播；`e2e-session --create` 实时事件复验通过，插件单测增至 9/9（现为 16/16）。

## 8. 已知限制

- 允许一次（allowed-once）路径与拒绝路径共用同一 `approval.decide` 通道，拒绝已验证；允许会真实写文件，未做自动化回归。
- mDNS 在模拟器/校园网 AP 隔离下可能不可用，手动 IP/二维码是必测兜底。
- `mobiletest` profile 的模型配置来自 desktop 的 `opendesign` provider；如果 key 失效，prompt 会 accepted 但模型不回复。
- 不要用 `desktop` profile 直接测试，除非用户明确同意重启桌面 DSH。
- 当前插件安装只在 `mobiletest`，不影响日常 `desktop`。
- 构建依赖本机镜像/缓存；换机器需先按第 1、4 节准备 NDK/CMake/Gradle 缓存与镜像。
- 终端默认关闭；开启需在 profile 的插件配置里设 `features.terminal: true`。命令白名单默认只含只读/常用命令，`rm`、`del`、`curl` 等不在默认列表。
- 终端进程属于 DSH Host 生命周期；DSH 重启后旧终端消失，手机需重新创建。极少数情况下关闭陈旧终端会返回 `terminal cleanup failed; surviving pid: 0`，重新创建即可。
- 文件页会列出工作区里的符号链接目录，但进入时会被工作区边界检查拒绝；这是安全策略，不是 Bug。
- 远程配对不在当前范围：必须先在局域网或可直连的组网环境完成配对；只保存了 LAN 地址时，出门后无法自动切换。
- 证书 SAN 只在生成时写入当时网卡地址；后续新增的 Tailscale 地址不会进入 SAN。App 用指纹固定不受影响，浏览器/`curl` 会报主机名不匹配。
- 一台手机当前只保存一台电脑；多电脑需要多份配对数据。
- 公网地址默认被网关拒绝；确需直连时改 `security.allowedCidrs` 并自行承担暴露风险。

## 9. 本机运行时打包（2026-11-14）

本机运行时不需要电脑 DSH，但打包时需要：

- `assets/dsh-runtime.zip`：DSH JS + `local` profile + 网关 tarball + pnpm store/缓存；
- `assets/abi/<abi>/{libs,git,python}.zip`：Termux 运行时资产；
- `jniLibs/<abi>/lib*.so`：Node/bash/git/rg/python/pnpm 等可执行文件与依赖库；
- `RUNTIME_VERSION` 与运行时 zip 内容同步递增。

构建单 ABI：

```powershell
# 切换 jniLibs/arm64-v8a 与 assets/abi/arm64-v8a 后
cd G:\dsh-harness-mobile-work\app
flutter build apk --release --target-platform android-arm64
```

产物：`dist\dsh-mobile-standard-v{app}-build{build}-arm64.apk`（由 `python tools/build_standard.py` 生成）。首次安装启动后：

1. 解压运行时（1–3 分钟）；
2. `pnpm install --prefer-offline` 安装 profile 依赖；
3. 自动配对 `127.0.0.1:9450`；
4. 设置页 →「DSH 设置 / 插件」进入应用内 WebView；
5. 设置页 →「模型 API Key」填入有效 Key 后重启；
6. 设置页 →「后台保活」允许电池优化豁免；vivo/iQOO 还需在系统电池/自启动设置中放行。
