# Testing

## 1. 静态与单测

```powershell
cd G:\dsh-harness-mobile-work\packages\dsh_model_runtime
flutter analyze
flutter test

cd example\android
.\gradlew :dsh_model_runtime:testDebugUnitTest
```

当前结果：插件 analyze 0 issues、Dart 18/18、Kotlin 20/20、主 App analyze 0 issues、
主 App test 7/7。

兼容性单测覆盖：A/B/C/D 档、内存硬门槛、推荐内存偏紧、存储不足、Vulkan CPU 回退、
已安装模型、每类只推荐一个模型。主 App 模拟器已确认“本机推荐”卡片、“仅显示可运行模型”
开关和 Qwen3.5 0.8B 的“内存偏紧”提示；Native `DEVICE_INCOMPATIBLE` 是代码级硬门槛，
UI 会先禁用“不适用”模型的下载，未绕过 UI 触发。

真实目录复核：RapidOCR det/rec 两个 ONNX 已实下，大小和 SHA-256 与目录一致；
其余大文件未整包下载。共享组件的存储去重由 `ModelStorageTest` 覆盖。

Kotlin 单测覆盖：

- `CatalogParserTest`：schema/ID/文件名/SHA/HTTP/release 过滤/真实内置目录。
- `SegmentedDownloaderTest`：分片边界、并行下载、暂停续传、无 Range、多源切换、SHA 失败。
- `DeviceProbeTest`：RAM 档位边界。

Dart 单测覆盖：模型/设备/快照 DTO、事件类型解析、格式化。

## 2. 模拟器 E2E

准备：

```powershell
# 1) mock 服务（服务端每个连接限速，12 路并行约 48 KiB/s）
node tools\mock-model-server.mjs --port 18080 --throttle 4096

# 2) 模拟器反向端口
adb reverse tcp:18080 tcp:18080

# 3) 安装 example
cd example
flutter build apk --debug --target-platform android-x64
adb install -r build\app\outputs\flutter-apk\app-debug.apk
adb shell pm grant com.dshmobile.modelruntime.example android.permission.POST_NOTIFICATIONS
```

已验收流程（`emulator-5554`，Android 16 / x86_64）：

1. 设备预检：显示 `A · 入门`、RAM、存储、ABI x86_64、Vulkan、OpenCL。
2. catalog：11 条真实模型 + 2 个共享组件（24 个文件，全部有 SHA-256）+ `联调演示模型`；生图模型显示本体/共享体积拆分。
3. 点演示模型“下载” → 许可证对话框 → 勾选并同意。
4. 通知栏出现 `dsh_model_download`（ID 4202）；进度/速度/ETA 更新。
5. 下载到约 96% 点“暂停” → `state.json` 变 `paused`，分片保留。
6. `adb shell am force-stop com.dshmobile.modelruntime.example`；重新打开：
   - 页面显示 `96.5% · 继续/取消`（状态恢复）。
7. 点“继续” → 只请求剩余 Range，完成后 `install.json.verifiedAt` 写入；
   文件 SHA-256 = `d521072d...8141a5`。
8. 点“删除” → 模型目录消失。
9. 点右上角“检查推理进程”：
   - `pid` 为 `:inference` 进程 PID，`mainProcessPid` 为主进程 PID；
   - `adb shell ps -A | grep modelruntime` 同时看到两个进程。
10. `--corrupt` 模式重跑：`state.json` 出现 `SHA_MISMATCH`，分片/合并文件被清理。

截图保存在工作区 `e2e-*.png`（如果从该工作区运行）。

## 3. 主 App 集成

```powershell
cd G:\dsh-harness-mobile-work\app
flutter pub get
flutter analyze
flutter build apk --debug --target-platform android-x64
```

主 App 设置页新增“本地模型 → 模型管理”；debug 构建在未连接本机 DSH 时也可从
`ConnectPage` 的“本地模型（调试）”进入。

## 4. 16KB 对齐审计

```powershell
python -I tools/check_elf_alignment.py app-release.apk
```

主 App `app-release.apk`（2026-11-16，arm64 目标）结果：

```text
27 libraries checked, 1 below 16KB
lib/arm64-v8a/libpnpm.so: min PT_LOAD p_align=4096 (4KB/legacy)
```

- 已从主 App 的 `packaging.jniLibs` 排除 `lib/armeabi-v7a/**`，去掉第三方 AAR 带入的
  32 位库（其中 `libbarhopper_v3.so` 为 4 KB）。
- 剩余 `libpnpm.so` 是宿主已有的 Termux 预编译 pnpm 二进制，不属于本模块；
  引擎阶段/运行时升级时需要重新构建或替换为 16 KB 对齐版本。
- 本模块 0.2.0 新增 `libdsh_llama.so`（arm64-v8a 6.5 MB / x86_64 6.9 MB）；两者 PT_LOAD
  对齐均为 16 KB，`python -I tools/check_elf_alignment.py android/src/main/jniLibs` 通过。

## 5. llama.cpp 引擎 E2E（2026-11-20）

- 模型：`Qwen3.5-0.8B-Q4_K_M.gguf`，532,517,120 B，SHA-256
  `bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517`（catalog 一致）。
- 安装：示例 App 正常下载；本地调试也可用 `adb push` 放进
  `files/models/qwen3.5-0.8b-q4km/` 并写入 `install.json`（注意目录属主必须是 App UID，
  否则 `listFiles()`/marker 读不到，表现为“已用 0 B”）。
- 操作：示例 App → Qwen3.5 0.8B → “试跑” → “开始”。
- 证据：`adb logcat -d | grep DSH_GEN` 输出逐 token delta；主进程与
  `:inference` 进程 PID 不同（`adb shell pidof <pkg>` / `<pkg>:inference`）。
- 结果：同一 `:inference` 进程内连续两次生成成功（48/37/43/128 token，中文回答），
  每次 job 只有一条 `generation.done`；第二次开始前 KV 已清空。
- 裸 `llama-cli`（同源码、同 NDK）：prompt 16.4 t/s，generation 10.2 t/s（3 GB 模拟器）。

## 6. 已知测试限制

- 没有 arm64 真机测试记录；x86_64 模拟器没有验证 Vulkan/OpenCL 后端（当前 CPU-only）。
- 真实模型 URL/SHA 未补全时，只能验证 mock 演示模型。
- Android 15+ `dataSync` 6 小时上限没有用真实长下载触发；`onTimeout` 路径按代码审查覆盖。
