# 本地模型模块（dsh_model_runtime）

日期：2026-11-16 · 状态：v1 ModelManager 已接入，引擎契约已定义

## 是什么

`packages/dsh_model_runtime` 是一个 Android-only、headless 的 Flutter Plugin：

- **ModelManager（主进程）**：模型目录、下载/暂停/继续/取消、12 路分片、Range 续传、
  多源切换、SHA-256、存储空间、安装/校验/删除、设备预检、许可证与商用限制。
- **InferenceEngine（`:inference` 进程）**：AIDL 契约 + v1 空实现；
  真实 llama.cpp / sd.cpp 下一阶段接入。
- **UI**：留在 Flutter 主 App，模块只通过 `MethodChannel` / `EventChannel` 通信。

## 主 App 接入

`app/pubspec.yaml`：

```yaml
dependencies:
  dsh_model_runtime:
    path: ../packages/dsh_model_runtime
```

`app/lib/main.dart` 提供 `modelRuntimeProvider`，传给 `AppController.modelRuntime`。
设置页入口：`设置 → 本地模型 → 模型管理`；页面实现见
`app/lib/features/models/local_models_page.dart`。

debug 构建下，`ConnectPage` 还有“本地模型（调试）”按钮，方便未连接本机 DSH 时
单独验证页面。

## 用户能看到什么

- 设备档位：A/B/C/D + RAM、可用存储、ABI、Vulkan/OpenCL、推荐量化。
- 模型列表：语言/生图/语音/OCR 分组；体积、量化、最低 RAM、许可证徽标。
- 下载：进度/速度/ETA；暂停/继续/取消；通知栏同操作。
- 首次下载：许可证对话框（勾选 + 查看全文）。
- 未提供 SHA-256 的模型：二次确认；非商用模型默认拦截。
- 已安装：校验/删除；下载中断后重启 App 显示 paused + 继续。

## 存储与后台

```text
/storage/emulated/0/Android/data/com.dshmobile.dsh_mobile/files/models/
```

- 不需要 `MANAGE_EXTERNAL_STORAGE`。
- 下载服务 `ModelDownloadService` 使用 `dataSync` 前台服务，通知渠道
  `dsh_model_download`，ID 4202；与 DSH 运行时服务（`dsh_local_runtime` / 4103）互不影响。
- App 被杀后，下载状态和分片保留；重新进入页面显示 paused，可继续。
- Android 15+ `dataSync` 6 小时上限：`onTimeout` 自动暂停。

## 模型目录

- 内置 `packages/dsh_model_runtime/android/src/main/assets/model_catalog.json`。
- 2026-11-16 已导入 11 条真实模型 + 2 个共享组件（24 个文件，全部带完整 SHA-256）+
  1 条 debug-only 联调模型。
- 生图三件套 FLUX.2 Klein 4B/9B、Z-Image Turbo 共用 `_shared` 下的 Qwen3-4B 编码器
  （2.497 GB）和 ae VAE（0.335 GB）；安装第二个生图模型只多下扩散本体。
- Kokoro 使用 sherpa-onnx 官方中文包（7 文件）；RapidOCR 为 det + cls + rec + 字典。
- 复核/补全命令：

```powershell
cd packages\dsh_model_runtime
python -I tools/build_catalog.py
python -I tools/validate_catalog.py
```

- 远程签名 manifest、SAF 导出不在 v1。

## 引擎

- AIDL：`IInferenceService` / `IInferenceCallback`，`InferenceService` 在 `:inference`。
- v1 `engineStatus()` 返回 `engine_not_installed`，同时带 `pid` / `processName` /
  `mainProcessPid`；设置页“检查进程”可验证跨进程通路。
- 下一阶段：`LlamaEngine`（GGUF）与 `DiffusionEngine`（sd.cpp）实现同一 AIDL；
  生成结果写临时文件，返回路径，不走 Binder 传大图。
- 再下一阶段：在 `:inference` 起本地 OpenAI 兼容 HTTP 服务，由 DSH Agent 通过
  Cordis tool/provider 接入；不让 Node Host 直接调 AIDL。

## 设备适配与推荐

- 设备档位按总 RAM：A `<6 GB`、B `6–8 GB`、C `8–12 GB`、D `>=12 GB`。
- `evaluateModelCompatibility()` 按“档位 + 最低/推荐内存 + 可用存储”分为
  `本机推荐 / 可运行 / 内存偏紧 / 不适用`。
- 模型页顶部“本机推荐”每个类别只列最高一档；“仅显示可运行模型”隐藏不适用条目。
- `minRamMb` 高于设备总 RAM 时 Native 返回 `DEVICE_INCOMPATIBLE`，硬拦截下载；
  `recommendedRamMb` 不够只提示“内存偏紧”，用户二次确认后可下载。
- 存储判断使用 `downloadBytes`（本体 + 尚未安装的共享组件），共享组件已安装不重复计算。
- 无 Vulkan 只标“CPU 回退”，不禁止生图模型下载。

## 验证

```powershell
cd packages\dsh_model_runtime
flutter analyze
flutter test
cd example\android
.\gradlew :dsh_model_runtime:testDebugUnitTest
```

模拟器 E2E 步骤与结果见 `packages/dsh_model_runtime/docs/TESTING.md`。

## 已知限制

- 真实推理引擎未接入；sd.cpp 对 FLUX.2 / Z-Image 的编码器加载参数需按锁定 commit 实测。
- 本轮真实大模型下载未在模拟器上跑完（只验证了 8 MiB mock 模型）；RapidOCR det/rec
  已实下复核 SHA。
- 本模块 v1 不新增 `.so`；主 App release APK 的 16KB 审计为 27 个库中仅宿主已有的
  `libpnpm.so` 为 4KB 对齐（已排除第三方 AAR 带入的 armeabi-v7a 库）。
