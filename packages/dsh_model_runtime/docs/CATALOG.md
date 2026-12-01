# Catalog schema

`android/src/main/assets/model_catalog.json` 分两部分：

- `sharedFiles[]`：被多个模型共用的组件（生图文本编码器 / VAE），存储到 `_shared/<id>/`；
- `models[]`：模型本体；`sharedFiles` 字段引用共享组件 ID。

```json
{
  "schemaVersion": 1,
  "sharedFiles": [
    {
      "id": "img-text-encoder-qwen3-4b",
      "name": "Qwen3-4B 文本编码器",
      "fileName": "Qwen3-4B-Q4_K_M.gguf",
      "size": 2497280256,
      "sha256": "7485fe6f…fdf5",
      "url": "https://hf-mirror.com/Qwen/Qwen3-4B-GGUF/resolve/main/Qwen3-4B-Q4_K_M.gguf",
      "mirrors": ["https://huggingface.co/…"],
      "note": "FLUX.2 / Z-Image 共用"
    }
  ],
  "models": [
    {
      "id": "flux2-klein-4b-q4",
      "family": "image",
      "sharedFiles": ["img-text-encoder-qwen3-4b", "img-vae-flux-ae"],
      "files": [
        {
          "name": "flux-2-klein-4b-Q4_K_M.gguf",
          "size": 2604311104,
          "sha256": "0b25d143…9a15",
          "url": "https://hf-mirror.com/…"
        }
      ]
    }
  ]
}
```

## 字段

| 字段 | 位置 | 说明 |
|---|---|---|
| `schemaVersion` | 顶层 | 目前只接受 `1` |
| `sharedFiles[].id` | 顶层 | `[A-Za-z0-9._-]{1,64}`，不能是 `_shared` |
| `sharedFiles[].fileName` | 顶层 | 相对路径，允许 `split_files/vae/ae.safetensors` |
| `sharedFiles[].size/sha256/url/mirrors` | 顶层 | 与模型文件相同 |
| `models[].id` | 模型 | 同上；`_shared` 保留 |
| `models[].files[].name` | 模型 | 相对路径；允许 `dict/jieba.dict.utf8`，禁止 `..`/绝对路径/反斜杠 |
| `models[].files[].size` | 模型 | 精确字节数 |
| `models[].files[].sha256` | 模型 | 64 位十六进制；`null` = 未校验 |
| `models[].sharedFiles` | 模型 | 共享组件 ID 数组 |
| `models[].license.commercialUse` | 模型 | false 时默认禁止下载 |
| `models[].disabled` / `disabledReason` | 模型 | 预留：包不完整/格式不可用时禁止下载 |
| `models[].debugOnly` | 模型 | true 只在 debuggable 构建可见 |
| `minRuntimeVersion` | 顶层 | 预留；远程 manifest 用 |

## 当前目录（2026-11-16 导入 v2 真实数据）

- **11 条模型 + 2 个共享组件 + 24 个文件**，全部带完整 SHA-256，`unverified = 0`。
- 没有 `disabled` 条目（上一版的 5 条缺口已补齐）。

### 共享组件（`_shared` 去重）

| id | 文件 | 字节数 |
|---|---|---|
| `img-text-encoder-qwen3-4b` | `Qwen3-4B-Q4_K_M.gguf` | 2,497,280,256 |
| `img-vae-flux-ae` | `split_files/vae/ae.safetensors` | 335,304,388 |

存储位置：

```text
models/_shared/img-text-encoder-qwen3-4b/Qwen3-4B-Q4_K_M.gguf
models/_shared/img-vae-flux-ae/split_files/vae/ae.safetensors
```

FLUX.2 Klein 4B/9B、Z-Image Turbo 都引用这两个组件；安装第二个生图模型只多下扩散本体。
`ModelStorage.isInstalled` / `verify` 会同时检查本体与共享组件；删除模型时只有最后一个
引用者消失才删除共享文件。

### 语言模型

| id | 文件 | 字节数 |
|---|---|---|
| `qwen3.5-0.8b-q4km` | `Qwen3.5-0.8B-Q4_K_M.gguf` | 532,517,120 |
| `qwen3.5-2b-q4km` | `Qwen3.5-2B-Q4_K_M.gguf` + `mmproj-BF16.gguf` | 1,280,835,840 + 671,372,992 |
| `qwen3.5-4b-q4km` | `Qwen3.5-4B-Q4_K_M.gguf` + `mmproj-BF16.gguf` | 2,740,937,888 + 675,569,344 |
| `phi4-mini-q4km` | `Phi-4-mini-instruct-Q4_K_M.gguf` | 2,491,874,272 |
| `gemma3-4b-qat-q4` | `gemma-3-4b-it-q4_0.gguf` | 3,155,051,328 |

### 生图模型（本体 + 共享组件）

| id | 本体 | 共享 |
|---|---|---|
| `flux2-klein-4b-q4` | `flux-2-klein-4b-Q4_K_M.gguf` 2,604,311,104 B | Qwen3-4B + ae VAE |
| `flux2-klein-9b-q4` | `flux-2-klein-9b-Q4_K_M.gguf` 5,673,900,320 B | Qwen3-4B + ae VAE |
| `z-image-turbo` | `z-image-turbo-Q4_K_M.gguf` 3,850,130,496 B | Qwen3-4B + ae VAE |

### TTS / OCR

- `kokoro-82m`：`csukuangfj/kokoro-int8-multi-lang-v1_0` 官方中文包，7 个文件：
  `model.int8.onnx`、`voices.bin`、`lexicon-zh.txt`、`tokens.txt`、
  `dict/jieba.dict.utf8`、`dict/hmm_model.utf8`、`dict/user.dict.utf8`。
- `rapidocr`：`SWHL/RapidOCR` 的 det + cls + rec，加 PaddleOCR 的
  `ppocr_keys_v1.txt`（4 个文件）。

### debug-only

`demo-tiny-llm` 固定 8 MiB，SHA-256：

```text
d521072d1cb032cc9ce2e25ba8c6fb6a03a20eb5a49c5206f21912b8fd8141a5
```

release 解析时过滤。

## 与旧目录的差异

- Qwen 官方不发 GGUF；改用 `unsloth/Qwen3.5-*-GGUF`。
- Qwen3.5-4B Q4_K_M 是 **2.741 GB**。
- Phi-4 Mini / Gemma 的 GGUF 仓库名按真实仓库修正。
- 两个 mmproj 文件名相同但哈希不同，分别放在 2B / 4B 模型目录，不共用 `_shared`。
- 生图编码器/VAE 已补齐，但 sd.cpp 加载参数需按锁定 commit 实测。
- Kokoro 已从 `.pth` 换成 sherpa-onnx 中文包；RapidOCR 已补 cls 与字典。

## 数据复核

- RapidOCR 的 det/rec 两个 ONNX 已通过 hf-mirror 实际下载，字节数与 SHA-256 与目录一致
  （`d2a772…` / `48fc40…`）。
- 其余大文件只导入仓库元数据，未整包下载。

## 命令

```powershell
# 复核/补全（需要访问 HF/ModelScope；不下载权重）
python -I tools/build_catalog.py

# 只检查现有目录
python -I tools/validate_catalog.py
```

`catalog_sources.json` 支持：

- `shared: true`：更新顶层 `sharedFiles[].fileName/size/sha256/url/mirrors`；
- `fileIndex`：多文件模型；
- `name`：本地相对路径（如 `dict/jieba.dict.utf8`）；
- `url` / `mirrors`：覆盖默认 HF 路径（如 PaddleOCR 的 GitHub 字典）。

`build_catalog.py` 只改目标文件字段，保留展示名、许可证、RAM、sharedFiles 引用等手工字段。
