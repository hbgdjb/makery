# jniLibs（本地模型模块）

`packages/dsh_model_runtime` 在 2026-11-28 已暂时移出 App 构建；本目录的预编译 `libdsh_llama.so` 二进制**不在 Git 中**。

如果重新接入本地模型：

- 按 `tools/build_llama_android.sh` 重新编译 `libdsh_llama.so`（arm64-v8a / x86_64）；
- 或从 Release 获取对应二进制；
- 同时恢复 `app/pubspec.yaml` 的依赖与 `LocalModelServer`/`dsh-local` preset 接线。
