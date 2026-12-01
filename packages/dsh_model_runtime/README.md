# dsh_model_runtime

DSHM 的本地模型运行时插件（Android-only，headless）。

第一版打通 **ModelManager**：内置 catalog、设备预检、下载、暂停/继续/取消、12 路分片并行、Range 断点续传、多源失败切换、SHA-256、原子安装、许可证接受与商用限制。**InferenceEngine** 的 AIDL 契约保持稳定，`:inference` 进程已接入真实 **llama.cpp**（CPU，GGUF 文本模型；Qwen3.5-0.8B 已在模拟器跑通流式生成）。sd.cpp / ONNX Runtime / sherpa-onnx 仍是 stub。实现与构建见 [docs/ENGINE.md](docs/ENGINE.md)。

UI 不在本插件内，主 App 通过 `MethodChannel` / `EventChannel` 调用。

## 快速开始

```powershell
cd G:\dsh-harness-mobile-work\packages\dsh_model_runtime
flutter pub get
flutter analyze
flutter test
```

构建 example（模拟器 x86_64）：

```powershell
cd example
flutter build apk --debug --target-platform android-x64
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

联调用的 mock 服务（默认 8 MiB，已知 SHA-256）：

```powershell
node tools/mock-model-server.mjs --port 18080 --throttle 4096
adb reverse tcp:18080 tcp:18080
```

## 目录

```text
lib/
  dsh_model_runtime.dart          # 对外导出
  src/models.dart                 # DTO / 枚举 / 格式化
  src/events.dart                 # 事件解析
  src/runtime.dart                # MethodChannel + EventChannel 封装
android/src/main/kotlin/com/dshmobile/modelruntime/
  DshModelRuntimePlugin.kt        # FlutterPlugin / 双 Channel
  ModelRuntimeHost.kt             # Context / 路径 / 网络 / 偏好
  ModelRuntimeHolder.kt           # 主进程内持有 Manager（Service 共用）
  ModelManager.kt                 # 编排：catalog/download/verify/delete/engine
  catalog/                        # catalog schema + 纯解析器
  download/                       # 分片下载器 / 状态持久化 / 前台服务
  storage/                        # 目录布局 / install.json / SHA-256
  device/                         # RAM/存储/ABI/Vulkan/OpenCL 预检
  license/                        # 许可证接受状态
  engine/                         # AIDL 客户端
  inference/                      # :inference 进程与 StubEngine
android/src/main/aidl/            # IInferenceService / IInferenceCallback
android/src/main/assets/          # model_catalog.json
tools/                            # mock 服务 / catalog 构建与校验 / 16KB 审计
example/                          # 最小联调宿主
docs/                             # API / CATALOG / TESTING
```

## 设备推荐与兼容性

`DeviceProbe` 返回档位（A/B/C/D）、总/可用 RAM、存储、ABI、CPU 核数、Vulkan、OpenCL
和推荐量化。Dart 侧 `evaluateModelCompatibility()` 把目录模型分为：

- `本机推荐`：档位、最低内存、推荐内存、可用存储都满足；
- `可运行`：满足最低内存/存储，但档位低于本机推荐或缺少 Vulkan；
- `内存偏紧`：`recommendedRamMb` 高于本机总 RAM，下载前二次确认；
- `不适用`：`minRamMb` 高于本机总 RAM，或存储不足（共享组件只算缺失部分）。

Native 的 `ModelManager.validateDownload()` 会对 `minRamMb` 做硬拦截（错误码
`DEVICE_INCOMPATIBLE`），UI 不能绕过；`recommendedRamMb` 只做提示。Vulkan 缺失只提示
“CPU 回退”，不禁止下载。

主 App 页面提供“本机推荐”（每个类别最高一档）和“仅显示可运行模型”筛选。

## 存储布局

```text
<externalFilesDir>/models/
  <modelId>/
    <fileName>...
    install.json                  # 版本、大小、SHA、共享引用、校验时间、许可证版本
  _shared/<sharedId>/
    <fileName>...                 # 生图编码器 / VAE，多模型共用
  downloads/<modelId>/
    state.json                    # 阶段/进度/错误
    <fileIndex>/
      meta.json                   # 总大小 / ETag / 分片数
      part_000.bin ...
      merged.bin
  downloads/_shared/<sharedId>/   # 共享组件的下载现场
```

- 共享组件只存一份；`ModelStorage.isInstalled` / `verify` 同时检查本体与共享组件。
- 删除模型时，只有最后一个引用共享组件的已安装模型消失才删除 `_shared/<id>`。
- 不需要 `MANAGE_EXTERNAL_STORAGE`；不可用 external 时回退到 `filesDir/models`。
- 下载前检查 `总大小 + 1 GB` 可用空间。
- 合并时边复制边算 SHA-256，并逐片删除，避免 9 GB 模型产生双倍空间峰值。
- App 被杀后重启：下载状态恢复为 `paused`，分片保留，UI 可继续。

## 下载行为

- 默认 12 路并行（`SegmentedDownloader.DEFAULT_PARALLEL`），最小分片 512 KiB。
- 先做 `Range: bytes=0-0` 探测；不支持 Range 时退化为单连接。
- `Accept-Encoding: identity`，避免 gzip 后长度与分片对不上。
- meta 签名 = 总大小 + 分片数 + ETag/Last-Modified；源换文件后旧分片整体作废。
- 多源按 `url` + `mirrors` 顺序探测，失败切换。
- 同一时间只允许一个活动下载。
- 前台服务：`ModelDownloadService`，`dataSync`，通知渠道 `dsh_model_download`，ID `4202`。
  Android 15+ 的 `dataSync` 6 小时上限由 `onTimeout` 转成“暂停并提示”。

## 引擎契约

```aidl
interface IInferenceService {
    String load(String modelId, String modelPath, String optionsJson);
    String generate(String requestJson, IInferenceCallback callback);
    void cancel(String jobId);
    void unload();
    String status();
}
```

- `InferenceService` 在 `android:process=":inference"`，`exported=false`。
- 绑定常驻：`InferenceClient` 首次调用后保持 bind，`unload()` 才释放；否则原生上下文会被回收。
- `LlamaEngine` 已接入：`load` 加载 GGUF 并创建 context，`generate` 在独立线程流式回调 token，
  `cancel` 通过 abort callback 中断 prefill/decode；`status` 返回 `engine=llama.cpp`、`:inference` PID。
- 未接入的引擎（sd.cpp / onnxruntime / sherpa-onnx）继续走 `StubEngine`，返回 `ENGINE_NOT_INSTALLED`。
- 生成结果不要走 Binder 传大图；后续引擎应先写临时文件，再返回路径。

## 模型目录

- v1 内置 `android/src/main/assets/model_catalog.json`。
- 2026-11-16 已导入真实 P0 元数据：11 条模型 + 2 个共享组件（24 个文件），全部带完整
  SHA-256，`unverified = 0`，没有 disabled 条目。
- 生图三件套：FLUX.2 Klein 4B/9B、Z-Image Turbo 共用 `_shared/img-text-encoder-qwen3-4b`
  （2.497 GB）和 `_shared/img-vae-flux-ae`（0.335 GB）；加第二个生图模型只多下扩散本体。
- Kokoro 使用 `csukuangfj/kokoro-int8-multi-lang-v1_0` 官方中文包（7 文件）；
  RapidOCR 补齐 det + cls + rec + `ppocr_keys_v1.txt`。
- 另有 1 条 debug-only 联调模型 `demo-tiny-llm`，release 解析时过滤。
- 用 `tools/build_catalog.py` 复核/补全 URL/大小/SHA-256，再跑 `tools/validate_catalog.py`。
- 远程签名 manifest 不在 v1 范围；`CatalogRepository.load()` 是后续替换点。

## 测试

```powershell
# Kotlin 单测（catalog / downloader / tier）
cd example\android
.\gradlew :dsh_model_runtime:testDebugUnitTest

# Dart 单测
cd ..\..
flutter test

# 16KB 审计（对最终 APK）
python -I tools/check_elf_alignment.py app-release.apk
```

本模块现在新增 2 个 `libdsh_llama.so`（arm64-v8a 6.5 MB / x86_64 6.9 MB，均 16 KB
对齐）；`python -I tools/check_elf_alignment.py app-release.apk` 可对最终 APK 复核。主 App
release APK 其余库的审计结果：27 个库中仅宿主已有的 `libpnpm.so` 为 4KB 对齐；已排除
第三方 AAR 带入的 armeabi-v7a 库。详见 `docs/TESTING.md` 与 `docs/ENGINE.md`。

## 已知限制

- llama.cpp 只覆盖文本 LLM（CPU，单模型单任务）；sd.cpp / ONNX Runtime / sherpa-onnx 未接入。
- arm64-v8a 已编译打包，但尚未在真机验证；模拟器只验证 x86_64。
- sd.cpp 对 FLUX.2 / Z-Image 的编码器加载参数需按锁定 commit 实测；catalog 已给出真实文件。
- Android 15+ `dataSync` 前台服务有 6 小时/24 小时限制；超时会自动暂停。
- 未做远程 manifest、SAF 导出、DSH Agent 本地 HTTP provider。
