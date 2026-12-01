# jniLibs（构建时补齐）

本目录的 `.so` 二进制**不在 Git 中**（约 210 MB：libnode、libpython、libgit、librg、ICU 等）。

构建前请从以下来源之一补齐到 `arm64-v8a/` 与 `x86_64/`：

- 本仓库 Release 的运行时包；
- 作者本地 `G:\dsh-harness-mobile-work\app\android\app\src\main\jniLibs\`；
- 按 `docs/LOCAL_RUNTIME.md` 重新打包运行时。

没有这些库，APK 无法启动本机 DSH Host。
