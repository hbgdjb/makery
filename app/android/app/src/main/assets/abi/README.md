# assets/abi（构建时补齐）

本目录按 ABI 存放构建期暂存的工具链压缩包：

- `arm64-v8a/libs.zip`、`arm64-v8a/python.zip`
- `x86_64/libs.zip`、`x86_64/python.zip`

这些文件**不在 Git 中**（约 110 MB）。构建前从 Release 或作者本地 `dist/` 补齐；构建脚本会按目标 ABI 暂存到 `assets/abi` 与 `jniLibs`。
