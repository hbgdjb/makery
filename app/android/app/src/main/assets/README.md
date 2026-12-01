# assets（构建时补齐）

本目录只保留 `cacert.pem`。以下大文件**不在 Git 中**：

- `dsh-runtime.zip`（约 136 MB）：DSH Host 运行时 + 网关 + 工具链；
- `codegraph.zip`（约 15 MB）：裁剪版 CodeGraph JS/WASM 资产；
- `abi/<abi>/libs.zip`、`abi/<abi>/python.zip`：按 ABI 的工具链压缩包。

构建前从 Release 或作者本地 `dist/` 补齐。打包脚本：`tools/zip_runtime.py`、`tools/build_codegraph_asset.py`。
