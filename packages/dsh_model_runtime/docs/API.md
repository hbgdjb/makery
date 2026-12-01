# API

通道：

- `MethodChannel("dsh_model_runtime")`：命令/查询
- `EventChannel("dsh_model_runtime/events")`：下载/引擎/生成事件

所有事件都带 `modelId` 或 `jobId`；监听建立时 native 会先推一次当前下载快照。

## 方法

| 方法 | 参数 | 返回 | 说明 |
|---|---|---|---|
| `probeDevice` | — | `DeviceProfile` | RAM/存储/ABI/CPU/Vulkan/OpenCL/推荐量化/档位 |
| `catalog` | — | `List<ModelDescriptor>` | 含 `installState/receivedBytes/verified/licenseAccepted/ownBytes/sharedBytes/downloadBytes` |
| `storageInfo` | — | `StorageInfo` | 根目录、可用/总空间、模型占用 |
| `downloadState` | `modelId` | `DownloadSnapshot` | 当前任务快照 |
| `startDownload` | `modelId` | — | 校验许可证/商用/空间后入队 |
| `pause` | `modelId` | — | 合作式暂停，保留分片 |
| `resume` | `modelId` | — | 从分片偏移继续 |
| `cancel` | `modelId` | — | 停止并删除分片 |
| `delete` | `modelId` | — | 删除模型目录（下载中会拒绝） |
| `verify` | `modelId` | `VerifyResult` | 重新流式 SHA-256 |
| `licenseStatus` | `modelId` | `LicenseStatus` | 接受状态/商用标志/非商用开关 |
| `acceptLicense` | `modelId`, `licenseVersion` | — | 持久化接受 |
| `setAllowNonCommercial` | `value` | — | 是否允许 `commercialUse=false` |
| `allowNonCommercial` | — | `bool` | 读取开关 |
| `engineStatus` | — | `EngineStatus` | 绑定 `:inference`，返回 PID/进程名/原因 |
| `loadEngine` | `modelId`, `options` | `LoadResult` | v1 返回 `ENGINE_NOT_INSTALLED` |
| `generate` | `GenerationRequest` map | `jobId` | v1 只回调错误事件 |
| `cancelGeneration` | `jobId` | — | |
| `unloadEngine` | — | — | |
| `openUrl` | `url` | — | 只允许 HTTP(S)，用系统浏览器 |

## 事件

| type | 字段 | 说明 |
|---|---|---|
| `download.progress` | `modelId, stage, receivedBytes, totalBytes, speedBps, etaSeconds, currentFile, source` | 120 ms 节流；校验阶段 `stage=verifying` |
| `download.state` | `modelId, stage, receivedBytes, totalBytes, errorCode?, errorMessage?` | `queued/downloading/paused/verifying/ready/failed/idle` |
| `engine.state` | `modelId?, state, engine, reason?, pid?` | 后续引擎阶段使用 |
| `generation.delta` | `jobId, kind, delta?, progress?` | 文本/图片/进度 |
| `generation.done` | `jobId, result?, code?, message?` | |
| `error` | `scope, code, message, retryable, modelId?, jobId?` | |

## 错误码

`MODEL_NOT_FOUND`、`MODEL_NOT_DOWNLOADABLE`、`LICENSE_NOT_ACCEPTED`、`COMMERCIAL_BLOCKED`、`ALREADY_INSTALLED`、`DOWNLOAD_ACTIVE`、`DOWNLOAD_NOT_ACTIVE`、`NOT_INSTALLED`、`INSUFFICIENT_STORAGE`、`DEVICE_INCOMPATIBLE`、`NETWORK`、`SOURCE_UNAVAILABLE`、`SIZE_MISMATCH`、`SHA_MISMATCH`、`ENGINE_UNAVAILABLE`、`ENGINE_NOT_INSTALLED`、`INVALID_ARGUMENT`、`INTERNAL`。

`DEVICE_INCOMPATIBLE` 是 Native 的硬门槛：模型 `minRamMb` 高于设备总 RAM 时拒绝下载。
`recommendedRamMb` 只由 Dart `evaluateModelCompatibility()` 标为“内存偏紧”，不硬拦截。

## 兼容性

`evaluateModelCompatibility(model, device, freeStorageBytes)` 返回
`CompatibilityLevel.blocked / tight / runnable / recommended`，并给出原因列表。
`recommendedModelsForDevice()` 按 family 选一个最高档推荐模型。
`ModelDescriptor.downloadBytes` = 本体 + 尚未安装的共享组件，用于存储预检。

## Dart 类型

`ModelDescriptor`、`ModelFile`、`ModelLicense`、`DeviceProfile`、`StorageInfo`、`DownloadSnapshot`、`VerifyResult`、`LicenseStatus`、`EngineStatus`、`EngineOptions`、`GenerationRequest`、`GenerationEvent` 均在 `lib/src/models.dart`。事件类型在 `lib/src/events.dart`，解析函数有单元测试。
