## 0.2.0

- 接入真实 llama.cpp 引擎（JNI step API，`:inference` 进程内单模型，CPU）。
- 新增 `libdsh_llama.so`：arm64-v8a / x86_64，静态链接 llama+ggml，16 KB 对齐。
- `InferenceClient` 改为持久绑定；`unload` 才释放，避免加载后的原生上下文被回收。
- `ModelManager.loadEngine` 注入 catalog `engine` 字段；`InferenceService` 按引擎路由。
- 新增 `LlamaEngine` / `LlamaNative`：GGUF chat template + ChatML 回退、UTF-8 分片缓冲、
  EOG/预算停止、取消与卸载。
- 示例 App 增加已安装 LLM 的“试跑”入口（流式输出）。
- 2026-11-20 验证：Qwen3.5-0.8B Q4_K_M（SHA 与 catalog 一致）在 Android 35 x86_64
  模拟器跑通，`llama-cli` 16.4 t/s prompt、10.2 t/s 生成；插件链路 48 token 中文回答。
- 工具：`tools/build_llama_android.sh`、`docs/ENGINE.md`、llama.cpp MIT 许可随包。

## 0.1.0

- 新增 `dsh_model_runtime` Flutter Plugin（Android-only，headless）。
- ModelManager：内置 catalog、设备预检、下载/暂停/继续/取消、12 路分片、Range 续传、
  多源切换、SHA-256、原子安装、删除/校验、许可证与商用限制。
- 前台下载服务 `ModelDownloadService`（dataSync，通知渠道 `dsh_model_download`）。
- 引擎契约：AIDL + `:inference` 进程 + `StubEngine`（`ENGINE_NOT_INSTALLED`）。
- 主 App 集成：设置页“本地模型”、`LocalModelsPage`、debug 调试入口。
- 工具：mock 模型服务、catalog 构建/校验、16KB ELF 审计。
- 单测：catalog/downloader/tier/storage/DTO/事件解析。
- 2026-11-16 真实 P0 数据 v2：11 条模型 + 2 个共享组件（24 文件，全部 SHA-256）；
  生图编码器/VAE 通过 `_shared` 去重；Kokoro 换 sherpa-onnx 中文包；RapidOCR 补齐 cls + 字典。
- 2026-11-16 设备适配：新增 `ModelCompatibility`（本机推荐/可运行/内存偏紧/不适用）、
  `downloadBytes`、本机推荐卡片、仅显示可运行筛选；Native 对 `minRamMb` 硬拦截
  `DEVICE_INCOMPATIBLE`；Vulkan 缺失只提示 CPU 回退。
