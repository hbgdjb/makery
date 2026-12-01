# Android 本地 Agent 切后台被系统冻结：问题与解决方案整理

> 适用场景：手机上运行的本地 Agent（端侧 LLM 推理 / 子进程推理 / 常驻服务），切到后台后被系统冻结或杀死，导致推理中断、连接断开、任务丢失。
> 整理时间：2026-11-30，信息来源以 GitHub 仓库与 Issue 为主。

---

## 1. 先分清：是谁动了你的进程

Android 对后台的限制是**多套机制叠加**，对号入座才能对症下药：

| # | 机制 | 起始版本 | 触发条件 | 表现 | 可否干预 |
|---|------|---------|---------|------|---------|
| 1 | **Cached Apps Freezer（缓存应用冻结）** | Android 11 引入，12+ 默认启用 | App 进入缓存态一段时间（切后台约 30 秒起） | 整个进程被冻结（所有线程挂起），内存还在；回前台瞬间解冻 | 部分可（开发者选项 / ADB） |
| 2 | **Phantom Process Killer（幽灵进程查杀）** | Android 12 (API 31) | 后台 App 派生的子进程总数超过 32 个，或子进程 CPU 占用过高 | 子进程被 `SIGKILL`（signal 9），主 App 未必死 | 可（ADB / Magisk） |
| 3 | **Doze 深度休眠 / Light Doze** | Android 6 / 7 | 设备静止 + 熄屏 + 未充电（Light Doze 无需静止） | 网络冻结、Job/Alarm 延迟；Doze DEEP 下 **WakeLock 只是"登记不执行"**，CPU 仍被挂起 | 部分 |
| 4 | **App Standby Buckets（待机群组）** | Android 9 (API 28) | 用户长期不交互 → rare / restricted 桶 | 限制后台网络、作业执行频率、CPU 配额 | 可（ADB 重置） |
| 5 | **前台服务新规** | Android 12/14/15 逐步收紧 | 未声明 `foregroundServiceType`、后台启动 FGS、超时 | `ForegroundServiceStartNotAllowedException`；Android 15 起 dataSync/mediaProcessing 24 小时内累计 **6 小时上限**，超时不停止直接 ANR | 可（合规改造） |
| 6 | **OEM 定制省电**（MIUI 神隐模式、EMUI 启动管理、One UI、ColorOS 等） | 各厂商 | 厂商私有策略 | LRU 强杀、禁自启、断后台网络，**无视前台服务和 WakeLock** | 可（厂商设置页） |
| 7 | **App Hibernation（应用休眠）** | Android 11+ | 用户数月未打开 | 权限回收、静态广播接收器被撤销 | 提醒用户定期打开 |

**诊断特征（logcat 关键字）：**
- `ActivityManager: freezing <pid> <pkg>` / `sync unfroze` → 机制 1（Freezer）
- `[Process completed (signal 9)]`、子进程消失但主进程还在 → 机制 2（Phantom Killer）
- `Killing ... (adj 900): cached` → 机制 4/6（低优先级清理）
- `PowerManagerService: uid=... is idle, forcing doze` → 机制 3
- `ForegroundServiceStartNotAllowedException` / `onTimeout` / `ForegroundServiceDidNotStopInTimeException` → 机制 5

---

## 2. GitHub 方案地图（按路线分类）

### 路线 A：官方合规路线（应用架构层，无 root，上架安全）

这是 Google 允许的"长后台"唯一正路，也是其他一切手段的地基。

**核心做法：**
1. 前台服务 + 常驻通知，Android 14+ **必须**在 Manifest 声明 `android:foregroundServiceType` 并申请对应权限，类型与实际行为不符会被拒启/下架
2. 类型选择：推理/同步类用 `dataSync`（注意 6 小时累计上限）、媒体类用 `mediaPlayback`、Android 14+ 短任务用 `shortService`（上限约 3 分钟）
3. Android 12+ 不能从后台直接启动 FGS → 用 **WorkManager expedited work**（`setExpedited`）中转，系统允许其升级为前台服务
4. `PARTIAL_WAKE_LOCK` 防 CPU 休眠，但 Doze DEEP 下失效，需与 FGS 配合
5. 申请电池优化白名单：`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 权限 + `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 意图（注意 Play 商店对滥用此权限有审核限制）

**相关仓库：**
- **[prasad-vennam/Awesome-Android-AI-Agent-Skills](https://github.com/prasad-vennam/Awesome-Android-AI-Agent-Skills/blob/main/skills/android-background-execution/SKILL.md)** — 专门面向 AI Agent 场景的 Android 后台执行知识库：WorkManager、expedited 任务、长时前台服务、Doze 适配，API 30+ 系统化梳理。**最贴合"本地 Agent"主题的一篇**
- **[techskillplanet/android-local-agent](https://github.com/techskillplanet/android-local-agent)** — llama.cpp + GGUF（Qwen2.5-0.5B）的 Android 本地 Agent Sample，端云分层的参考实现
- **[github.com/topics/foreground-service](https://github.com/topics/foreground-service)** — 约 154 个仓库，含"永不停的前台服务"示例、Android 14 FGS 样板代码
- **react-native-background-actions**（npm/GitHub 可搜）— RN 前台服务封装，社区已有适配 Android 14 FGS 权限的补丁版本

### 路线 B：免 root 对抗路线（ADB / device_config，适合自己设备或技术型用户）

**禁用 Phantom Process Killer（Android 11+，免 root，按版本选命令）：**

```bash
# Android 12L / 13+
adb shell "settings put global settings_enable_monitor_phantom_procs false"

# Android 12（有 GMS，需先锁同步防止被重置）
adb shell "/system/bin/device_config set_sync_disabled_for_tests persistent; \
  /system/bin/device_config put activity_manager max_phantom_processes 2147483647"

# Android 12（无 GMS）
adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647"

adb reboot
```

**关联 Cached Apps Freezer / 待机群组的诊断与临时干预：**

```bash
# 查询/重置待机群组（ACTIVE=10）
adb shell am get-standby-bucket <包名>
adb shell am set-standby-bucket <包名> active

# 手动解冻/唤醒单个 App
adb shell am set-inactive <包名> false

# Doze 状态查询与关闭
adb shell dumpsys deviceidle get deep
adb shell dumpsys deviceidle disable

# 加入 Doze 白名单
adb shell dumpsys deviceidle whitelist +<包名>
```

**注意**：冻结器本身在 Pixel 上**无法免 root 完全关闭**，只能通过开发者选项「暂停已缓存的应用执行（Suspend execution for cached apps）」做实验性切换，或靠 FGS 合规声明降低误冻概率；`device_config` 会被 GMS 云端同步重置，所以必须先执行 `set_sync_disabled_for_tests`，且系统 OTA 后可能需重跑。

**相关仓库：**
- **[agnostic-apollo/Android-Docs](https://github.com/agnostic-apollo/Android-Docs/blob/master/en/docs/apps/processes/phantom-cached-and-empty-processes.md)** — Termux 核心维护者撰写的机制原理文档（phantom + cached + empty 进程全链路），**社区引用最多的一手资料**
- **[xodiosx/XoDos2 · signal9fix.md](https://github.com/xodiosx/XoDos2/blob/main/signal9fix.md)** — "signal 9 修复"清单：ADB 免 root 禁用幽灵查杀，附验证方法
- **[uno-km/termux-playwright · PHANTOM_PROCESS_KILLER_GUIDE](https://github.com/uno-km/termux-playwright/blob/main/docs/PHANTOM_PROCESS_KILLER_GUIDE.md)** — 针对"App 内嵌 Chromium/Node/Python 子进程"场景（与本地 Agent 的子进程推理架构高度相似）的完整禁用指南，覆盖 Android 12/13/14+
- **[TheHonestDearmer1/PersonalLearmNote · Termux 防杀后台笔记](https://github.com/TheHonestDearmer1/PersonalLearmNote/blob/HEAD/Linux/termux/Termux%E9%98%B2%E6%AD%A2%E6%9D%80%E5%90%8E%E5%8F%B0%20%E8%A7%A3%E5%86%B3signal%209%E9%94%99%E8%AF%AF.md)** — 中文整理，按系统版本分命令，含悬浮窗保前台技巧

### 路线 C：Root / Magisk 路线（自用设备最省事）

- **[ruvolof/DisablePhantomProcessKilling](https://github.com/ruvolof/DisablePhantomProcessKilling)** — Magisk 模块，**每次开机自动**禁用幽灵进程查杀，免手动重跑 ADB
- **[xodiosx/XoDos2 · signal9fix.md](https://github.com/xodiosx/XoDos2/blob/main/signal9fix.md)** — 同上，文档内也收录 root 方案

### 路线 D：OEM 适配路线（国产 ROM / 三星必做）

Android 原生保活做得再好，MIUI/EMUI/ColorOS/One UI 也能一句话全杀。GitHub 上的社区方案是"引导用户设置 + 检测豁免状态"：

**相关仓库：**
- **[urbandroid-team/dontkillmy-app](https://github.com/urbandroid-team/dontkillmy-app)** — 基准测试 App（开源）：量化你的机型杀后台有多狠，设置前后对比；配套 [dontkillmyapp.com](https://dontkillmyapp.com) 有每个厂商的逐步设置指南（MIUI 神隐模式、EMUI 启动管理、One UI 后台限制等）
- **[urbandroid-team/dont-kill-my-app](https://github.com/urbandroid-team/dont-kill-my-app)** — 同团队知识库仓库，各厂商行为档案 + 向 Google 报告设备问题的模板
- **[ivangonzalezg/react-native-background-guardian](https://github.com/ivangonzalezg/react-native-background-guardian)** — RN 库：WakeLock 管理 + 电池优化豁免申请 + **跳转小米/三星/华为等 OEM 专属电池设置页**，iOS 端 no-op
- **[fe-dudu/expo-ignore-battery-optimizations](https://github.com/fe-dudu/expo-ignore-battery-optimizations)** — Expo 插件：申请 `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
- **[losthakkun/react-native-battery-optimization-check](https://github.com/losthakkun/react-native-battery-optimization-check)** — RN：检测应用是否处于电池优化下并引导关闭
- **[github.com/topics/batterypermissionhelper](https://github.com/topics/batterypermissionhelper)** — Kotlin/Java 原生库：引导用户把 App 加入电池设置白名单

**各厂商手动设置要点**（来自 dontkillmyapp 指南，可在 App 内嵌引导页）：
- MIUI：关闭「神隐模式」对该 App 的限制 + 自启动管理中允许
- EMUI/HarmonyOS：手机管家 → 应用启动管理 → 手动管理 → 允许后台活动 + 自启动
- One UI：电池 → 后台使用情况 → 该 App 设为「不受限制」
- ColorOS：允许自启动 + 关闭深度睡眠优化

### 路线 E：架构级绕过（冻结来了也只丢一次请求，不丢任务）

社区里"本地 Agent"项目的共同经验：**不要和系统比谁硬，把任务设计成可中断可恢复**。

1. **推理与 UI 分进程**：长任务放独立进程 / 前台服务，主 UI 被杀不影响推理
2. **检查点续跑**：会话状态、KV cache、任务步骤落盘；回前台或被唤醒后从断点继续，而非重来
3. **悬浮窗保持前台**：一个可拖动的悬浮窗让 App 算"用户可感知"，绕过缓存态判定（Termux 社区技巧，OlliteRT 也用了悬浮窗做状态显示）
4. **闲置自动卸载 + 唤醒重载**：内存还给系统，降低被杀概率；下个请求来了重新加载模型（代价是几秒冷启动）
5. **任务拆小 + WorkManager 编排**：每个步骤是独立可重试单元，被杀后 WorkManager 负责重新拉起

**相关仓库/项目：**
- **OlliteRT**（GitHub 可搜，Apache-2.0）— 把安卓手机变成局域网 OpenAI 兼容推理服务器（基于 LiteRT-LM），带常驻前台服务、闲置自动卸载、悬浮窗状态、Prometheus 指标；**"Agent 壳被杀，推理服务仍存活"的典型架构**
- **[ionclaw/ionclaw](https://github.com/ionclaw/ionclaw)** — C++ Agent 编排器，llama.cpp + 本地 GGUF，覆盖 iOS/Android/嵌入式（见 [llama.cpp 讨论帖](https://github.com/ggml-org/llama.cpp/discussions/23985)）
- **[llm-d/llm-d-async · Issue #467](https://github.com/llm-d/llm-d-async/issues/467)** — 可恢复长时间生成的协议设计（`background: true` + partial output 续传），思路可移植到手机端中断恢复

### 参考案例 Issue（踩坑实录，排查时对照用）

- **[margelo/react-native-vision-camera · Issue #3005](https://github.com/margelo/react-native-vision-camera/issues/3005)** — Pixel + Android 14：前台服务明明在跑，30 秒后仍被 freezer 冻结（logcat 有 `freezing` 记录），一加/模拟器不复现。说明 **FGS 不是免死金牌**，Pixel 特定版本有误冻 bug
- **[home-assistant/android · Issue #7761](https://github.com/home-assistant/android/issues/7761)** — dataSync 前台服务的本地推送持续中断，需用户手动打开 App 才恢复——FGS 类型与系统判定不匹配的典型案例
- **GrapheneOS 论坛**[Cached Apps Freezer breaking foreground services](https://discuss.grapheneos.org/d/11574-cached-apps-freezer-breaking-foreground-services-pixel-7pro-qpr2) — Pixel 7 Pro QPR2 上 freezer 打断 FGS 的讨论

---

## 3. 按技术栈选型速查

| 你的形态 | 首选组合 |
|---------|---------|
| **原生 Kotlin App，App 内推理**（LiteRT / MLC / llama.cpp JNI） | FGS（正确 type）+ WorkManager expedited + 电池白名单 + 检查点续跑；测试机加 dontkillmy-app 基准 |
| **原生 App，子进程推理**（Termux/proot 内跑 llama.cpp、Python） | 必须：禁 Phantom Killer（ADB 或 Magisk）+ termux-wake-lock + 悬浮窗/前台通知；OEM 设置逐项过 |
| **React Native** | react-native-background-guardian + react-native-background-actions（Android 14 补丁版） |
| **Expo** | expo-ignore-battery-optimizations + expo 后台任务 + FGS 插件 |
| **手机当常驻推理服务器** | OlliteRT 模式：独立服务进程 + 闲置卸载 + 局域网 API，Agent 与推理解耦 |

---

## 4. 已知解决不了的坑（设计时留好退路）

1. **Pixel 的 Cached Apps Freezer 无法免 root 彻底关闭**，FGS 也可能被误冻（vision-camera #3005）→ 必须做中断恢复
2. **Android 15 起 dataSync / mediaProcessing 有 24 小时内 6 小时累计上限**，超时 `onTimeout()` 不停止直接 ANR → 7×24 常驻推理别押宝在 dataSync 类型上，考虑 `mediaPlayback`（需真实媒体场景，滥用在审核会被拒）或分时调度
3. **`device_config` 会被 GMS 云端同步重置**，OTA 后 ADB 方案可能失效 → 用 `set_sync_disabled_for_tests persistent` + 开机自检
4. **Doze DEEP 下 WakeLock 只是"登记不执行"**，线程卡住不是代码 bug → 调试时先查 `dumpsys deviceidle`
5. **后台启动 FGS 在 Android 12+ 被禁止** → 一切"事件触发后台拉起推理"的路径要走 WorkManager expedited 或高优先级 FCM
6. **Play 商店政策**：`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 仅限核心功能确需的场景，滥用会被下架 → 应用内做"设置引导页"而非硬申请

---

## 5. 推荐落地组合（针对轻量本地 Agent）

```
┌─ 第一层（必做）：合规保活
│   FGS + 常驻通知 + 正确 foregroundServiceType
│   + WorkManager expedited 编排长任务
│   + 电池优化白名单申请/引导
│
├─ 第二层（建议）：抗冻结设计
│   推理独立进程/服务
│   + 会话/KV cache 检查点落盘
│   + 悬浮窗或持续交互信号保持"可感知"
│   + 闲置自动卸载模型
│
├─ 第三层（按需）：设备级对抗（自己设备/企业内发）
│   ADB 禁 Phantom Killer（或 Magisk 模块）
│   + dontkillmy-app 指南逐项设置 OEM
│
└─ 兜底：任何时刻被杀 → 只丢当前一步，重启后从检查点继续
```

---

## 附：仓库清单一览

| 仓库 | 类型 | 解决什么 |
|------|------|---------|
| [agnostic-apollo/Android-Docs](https://github.com/agnostic-apollo/Android-Docs) | 原理文档 | Freezer + Phantom Killer 全机制 |
| [prasad-vennam/Awesome-Android-AI-Agent-Skills](https://github.com/prasad-vennam/Awesome-Android-AI-Agent-Skills) | Agent 场景知识库 | Agent 后台执行最佳实践（API 30+） |
| [xodiosx/XoDos2 signal9fix.md](https://github.com/xodiosx/XoDos2/blob/main/signal9fix.md) | ADB 方案 | 免 root 禁幽灵查杀 |
| [uno-km/termux-playwright](https://github.com/uno-km/termux-playwright) | ADB 方案 | 子进程型应用防杀完整指南 |
| [TheHonestDearmer1/PersonalLearmNote](https://github.com/TheHonestDearmer1/PersonalLearmNote) | 中文笔记 | Termux 防杀后台（分版本命令） |
| [ruvolof/DisablePhantomProcessKilling](https://github.com/ruvolof/DisablePhantomProcessKilling) | Magisk 模块 | 开机自动禁幽灵查杀 |
| [urbandroid-team/dontkillmy-app](https://github.com/urbandroid-team/dontkillmy-app) | 测试工具 | 机型杀后台基准 + 厂商指南 |
| [urbandroid-team/dont-kill-my-app](https://github.com/urbandroid-team/dont-kill-my-app) | 知识库 | 各 OEM 行为档案 |
| [ivangonzalezg/react-native-background-guardian](https://github.com/ivangonzalezg/react-native-background-guardian) | RN 库 | WakeLock + 白名单 + OEM 设置跳转 |
| [fe-dudu/expo-ignore-battery-optimizations](https://github.com/fe-dudu/expo-ignore-battery-optimizations) | Expo 插件 | 电池优化豁免 |
| [losthakkun/react-native-battery-optimization-check](https://github.com/losthakkun/react-native-battery-optimization-check) | RN 库 | 电池优化状态检测 |
| [topics/batterypermissionhelper](https://github.com/topics/batterypermissionhelper) | 原生库 | 电池白名单引导 |
| [techskillplanet/android-local-agent](https://github.com/techskillplanet/android-local-agent) | Sample | llama.cpp + Qwen 端侧 Agent |
| OlliteRT（GitHub 搜索） | 完整应用 | 手机=本地推理服务器，常驻保活 |
| [ionclaw/ionclaw](https://github.com/ionclaw/ionclaw) | Agent 框架 | 跨平台本地 Agent（llama.cpp） |
| [margelo/react-native-vision-camera #3005](https://github.com/margelo/react-native-vision-camera/issues/3005) | Issue 案例 | Pixel 14 freezer 误冻 FGS |
| [home-assistant/android #7761](https://github.com/home-assistant/android/issues/7761) | Issue 案例 | dataSync FGS 保活失效 |
