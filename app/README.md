# Flutter App

这是 MAKERY 的 Flutter 客户端与 Android Kotlin 宿主。仓库根目录的 [`README.md`](../README.md) 有完整构建说明；本文只放最短路径。

```bash
cd app
flutter pub get
flutter analyze
flutter test
```

构建前必须把以下二进制放回仓库（默认不入 Git）：

- `android/app/src/main/assets/dsh-runtime.zip`
- `android/app/src/main/assets/abi/<abi>/libs.zip`、`python.zip`
- `android/app/src/main/jniLibs/<abi>/*.so`
- 可选：`android/app/src/main/assets/codegraph.zip`

然后从仓库根目录运行：

```bash
python tools/build_standard.py --target-platform android-arm64
```

当前源码基线：App `1.8.0` / build `2026120108` / gateway `0.1.54` / runtime `android-96`。
