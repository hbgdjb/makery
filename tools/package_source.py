#!/usr/bin/env python3
"""Package the DSH Mobile source tree with a versioned file name.

Excludes build outputs, binaries, secrets, and generated version assets.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import zipfile
from datetime import datetime
from pathlib import Path

from version import DIST, check, load, write_sums

ROOT = Path(__file__).resolve().parent.parent
PRUNE_NAMES = {
    "build",
    ".dart_tool",
    ".gradle",
    "node_modules",
    "__pycache__",
    ".cxx",
    ".idea",
    ".vscode",
    "dist",
    ".secrets",
    ".tmp",
    # Handover/port snapshots duplicate tracked sources and native binaries.
    "_handover_20261124",
    "_port_backup_20261123",
}
PRUNE_REL = {
    "app/android/app/src/main/assets/abi",
    "app/android/app/src/main/jniLibs",
    "app/android/app/src/special",
}
EXCLUDE_FILES = {
    "app/android/app/src/main/assets/dsh-runtime.zip",
    "tools/.device.json",
    "tools/.device-p2.json",
}
EXCLUDE_NAMES = {
    # Machine-specific build paths; every checkout generates its own.
    "local.properties",
    ".flutter-plugins-dependencies",
}
EXCLUDE_SUFFIXES = (
    ".apk",
    ".tgz",
    ".zip",
    ".log",
    ".png",
    ".jpg",
    ".hprof",
    ".bin",
)


def prune(rel_dir: str, names: list[str]) -> list[str]:
    keep = []
    for name in names:
        child = f"{rel_dir}/{name}" if rel_dir else name
        if name in PRUNE_NAMES or child in PRUNE_REL:
            continue
        keep.append(name)
    return keep


def file_allowed(rel: str) -> bool:
    rel = rel.replace("\\", "/")
    name = rel.rsplit("/", 1)[-1]
    return (
        rel not in EXCLUDE_FILES
        and name not in EXCLUDE_NAMES
        and not rel.endswith(EXCLUDE_SUFFIXES)
    )


def readme(data: dict) -> str:
    return f"""# DSH Mobile 工程源码包

版本：{data['app']} ({data['build']})
生成日期：{datetime.now().strftime('%Y-%m-%d')}

## 内容

- `dsh_mobile/`：DSH Mobile Flutter 主 App + Android 宿主 + 网关插件源码
- `dsh_mobile/plugin/`：`@local/dsh-mobile-gateway` {data['gateway']} 源码与测试
- `dsh_mobile/docs/`、`protocol/`、`tools/`：安装、验收、运行时说明与端到端脚本
- `dsh_model_runtime/`：本地模型模块 Flutter Plugin

## 未包含

为避免源码包过大，以下构建产物/二进制未包含：

- `app/build/`、`app/android/build/`、`.dart_tool/`、`.gradle/`
- `app/android/app/src/main/assets/dsh-runtime.zip`
- `app/android/app/src/main/assets/codegraph.zip`（用 `tools/build_codegraph_asset.py` 生成）
- `app/android/app/src/main/assets/abi/`
- `app/android/app/src/main/jniLibs/`
- `plugin/node_modules/`、`plugin/lib/`、`plugin/*.tgz`
- 最终 APK `dist/`
- `tools/.device.json` 等本机凭据

## 构建环境

- Flutter 3.47.9 / Dart 3.13.7
- JDK 17
- Android SDK 36 / Build Tools 36.1.0
- Node 24（网关与 DSH 运行时）
- Gradle 9.4.1 / AGP 9.2.1 / Kotlin 2.3.0

## 快速校验

```powershell
python tools/version.py check
cd dsh_mobile/app
flutter analyze
flutter test

cd ../plugin
npm test
```
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=None)
    args = parser.parse_args()

    if check() != 0:
        return 1

    data = load()
    output = args.output or (
        DIST / f"makery-source-v{data['app']}-build{data['build']}.zip"
    )
    output.parent.mkdir(parents=True, exist_ok=True)

    count = 0
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        archive.writestr("README-SOURCE.md", readme(data))
        for dirpath, dirnames, filenames in os.walk(ROOT):
            path = Path(dirpath)
            rel_dir = path.relative_to(ROOT).as_posix()
            if rel_dir == ".":
                rel_dir = ""
                dirnames[:] = [name for name in dirnames if name != "packages"]
            dirnames[:] = prune(rel_dir, dirnames)
            for name in filenames:
                full = path / name
                rel = full.relative_to(ROOT).as_posix()
                if not file_allowed(rel):
                    continue
                archive.write(full, f"dsh_mobile/{rel}")
                count += 1

        package = ROOT / "packages" / "dsh_model_runtime"
        for dirpath, dirnames, filenames in os.walk(package):
            path = Path(dirpath)
            rel_dir = path.relative_to(package).as_posix()
            if rel_dir == ".":
                rel_dir = ""
            dirnames[:] = prune(rel_dir, dirnames)
            for name in filenames:
                full = path / name
                rel = full.relative_to(ROOT).as_posix()
                if not file_allowed(rel):
                    continue
                archive.write(
                    full,
                    "dsh_model_runtime/" + full.relative_to(package).as_posix(),
                )
                count += 1

    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(output.suffix + ".sha256").write_text(
        f"{digest}  {output.name}\n", encoding="utf-8", newline="\n"
    )
    write_sums()
    print(f"完成：{output}（{count} 个文件）")
    print(f"SHA-256：{digest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
