# 本地推理引擎：llama.cpp

状态（2026-11-24）：**推理核心已替换为官方 llama.android 实现（ai_chat.cpp 移植）**，
AIDL 契约不变。真机（vivo V2564A, arm64）用 LFM2.5-1.2B-Instruct Q4_K_M 跑通
加载 → 流式 23 token 中文回答（约 23 tok/s），`:inference` 进程正常。

## 数据链路

```
Flutter UI
  └─ MethodChannel generate / loadEngine / parseGgufMetadata
      └─ ModelManager（主进程）
          └─ InferenceClient（持久绑定，不能一调用就 unbind）
              └─ IInferenceService (AIDL, :inference 进程)
                  └─ LlamaEngine（线程 + 单模型）
                      └─ LlamaNative (JNI)
                          └─ libdsh_llama.so（官方 ai_chat.cpp 核心，静态链接 llama + llama-common）
```

- 核心移植自 llama.cpp 官方 Android 示例（`examples/llama.android/lib/src/main/cpp/ai_chat.cpp`）：
  - 对话模板通过 llama-common 的 `common_chat_templates` 渲染（GGUF 内置模板优先）
  - 系统提示用 `nativeProcessSystemPrompt` 在加载后立即预填充，多轮对话上下文保留在
    native context 内（官方语义：assistant 回复在 EOG 时写回历史）
  - **采样参数逐请求生效**：`nativeProcessUserPrompt(prompt, nPredict, temp, topK, topP)`
    每次重建 `common_sampler`
  - 上下文长度/线程数可配：`nativeLoad(path, ctx, threads, gpuLayers)`（n_ctx 512–32768，
    gpuLayers 透传但当前为 CPU 构建）；超长时按官方逻辑做 context shift
- JNI 采用 step API（`nativeProcessUserPrompt` → 反复 `nativeNextToken`），避免从 native
  线程回调 JVM；UTF-8 多字节 token 在 native 侧缓冲，Kotlin 只看到完整字符
- `ModelManager.loadEngine()` 会把 catalog 里的 `engine` 字段注入 options；
  `InferenceService` 据此选择 `LlamaEngine` 或 `StubEngine`
- 绑定必须常驻：`InferenceClient` 在第一次调用后保持 `bindService`，否则每次调用结束
  unbind 会把持有原生上下文的 `:inference` 进程一起回收。`unload()` 才会释放绑定
- 生成在 `:inference` 的独立线程执行，binder 立即返回 jobId；token 通过
  `IInferenceCallback` → `ModelEventBus` → EventChannel 流式送到 UI
- 取消：Kotlin 侧标记，生成循环在 token 之间退出（**官方核心无 abort 钩子，不能中断
  正在进行的 decode**；下一次 `processUserPrompt` 会重置短期状态）

## GGUF 元数据

- 移植官方 `GgufMetadataReader`（纯 Kotlin，无 suspend）到
  `com.dshmobile.modelruntime.gguf`，MethodChannel 暴露 `parseGgufMetadata(path)`：
  返回版本、name/sizeLabel、architecture、contextLength、blockCount、heads、
  experts、tokenizer 模型、chatTemplate 是否存在、license、语言/标签等摘要
- Dart API：`DshModelRuntime.parseGgufMetadata(path)`

## 原生库

| ABI | 文件 | 大小（stripped） | 说明 |
| --- | --- | --- | --- |
| arm64-v8a | `android/src/main/jniLibs/arm64-v8a/libdsh_llama.so` | 9.6 MB | 真机（vivo V2564A 已验证） |
| x86_64 | `android/src/main/jniLibs/x86_64/libdsh_llama.so` | 10.2 MB | 模拟器 |

- `BUILD_SHARED_LIBS=OFF`，llama + llama-common + ggml 静态链接进单一 `.so`；
  `c++_static`，运行时只依赖 `liblog/libm/libdl/libc`
- 两个 ABI 的 PT_LOAD 对齐均为 16 KB（`-Wl,-z,max-page-size=16384`）
- CMake 关键开关：`LLAMA_BUILD_COMMON=ON`、`LLAMA_BUILD_MTMD=OFF`、`LLAMA_CURL=OFF`、
  `GGML_BACKEND_DL=OFF`、`GGML_OPENMP=OFF`、`GGML_NATIVE=OFF`、
  `GGML_CPU_KLEIDIAI=OFF`（KleidiAI 走 FetchContent 拉 GitHub，离线构建必须关）
- 注意 `add_dependencies(dsh_llama llama-common-base cpp-httplib)`：llama.cpp 以
  `EXCLUDE_FROM_ALL` 加入时单目标构建不会自动带上这两个归档
- 引擎源码快照：`G:\llamacpp-fork`（含 LFM3/sensenova_loop 等自定义架构）
- 许可：MIT，全文随 APK 放在 `android/src/main/assets/licenses/llama.cpp.LICENSE`

### 重新构建

```bash
export LLAMA_CPP_DIR=G:/llamacpp-fork
export NDK=.../Android/Sdk/ndk/28.2.13676358
# 本机 SDK 自带 cmake 3.22 是坏改版，显式指定可用的 CMake/Ninja：
export CMAKE=.../Kitware.CMake.../cmake-4.4.4-windows-x86_64/bin/cmake.exe
export NINJA=.../Android/Sdk/cmake/3.22.1/bin/ninja.exe
./tools/build_llama_android.sh          # 默认 arm64-v8a x86_64
```

脚本输出到 `android/src/main/jniLibs/<abi>/`，并自动跑 16 KB 对齐检查。Gradle 不需要
`externalNativeBuild`，jniLibs 会直接打进 AAR/APK。

## 已验证（2026-11-24，真机）

- 设备：vivo V2564A（Android 16 / SDK 37，arm64-v8a，11.3 GB RAM）
- App：`packages/dsh_model_runtime/example`（debug，arm64 APK）
- 模型：LFM2.5-1.2B-Instruct-Q4_K_M（730,895,168 B，
  SHA-256 `b1b3de114215d9507409a662a501a631095a479a419584e8a2ded6304b19b4f5`），
  由 App 自身下载器经本地 Range 服务器（adb reverse）下载并 SHA 校验安装
- 链路：`loadEngine` → `:inference` 加载 GGUF → `generate` 流式 23 token 中文回答
  （"我是一个智能语言助手，专为帮助你获取信息、完成任务和提升效率而设计。"），
  `generation.done code=null tokens=23`
- 下载链路顺带验证：12 路分片 + Range 断点续传 + 单源失败重试 + SHA 校验 + 原子安装

## 限制 / 下一步

- 文本 LLM only；mmproj / 视觉输入未接入（`LLAMA_BUILD_MTMD=OFF`，JNI 无 mmproj 参数）
- CPU-only；`gpuLayers` 参数已透传但未验证 Vulkan/OpenCL 后端
- 单模型、单生成任务；`ENGINE_BUSY` 保护，不做并发排队
- 取消只能停在 token 边界（无 decode 中断）
- App 主 UI 尚未接入本地模型聊天（只有 example 的"试跑"面板；聊天走 DSH Host 网关）
- sd.cpp / ONNX Runtime（RapidOCR）、sherpa-onnx（Kokoro）仍是 stub
- 低内存设备建议减小 `EngineOptions.contextSize`；1.2B Q4 + 4096 ctx 在 11 GB 真机
  可用内存充裕
