#!/usr/bin/env python3
"""Build the standard DSH Mobile APK with version stamping.

The ABI assets (assets/abi/<abi> and jniLibs/<abi>) must already be staged.

Examples:
  python tools/build_standard.py
  python tools/build_standard.py --target-platform android-x64
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path

from version import (
    APP,
    DIST,
    check,
    ensure_unique_build,
    record_artifact,
    stamp_asset,
)

ROOT = Path(__file__).resolve().parent.parent


def _default_dir(name: str, fallback: str) -> str:
    value = os.environ.get(name, "").strip().strip('"')
    return value if value and Path(value).is_dir() else fallback


def build(args: argparse.Namespace) -> int:
    if check() != 0:
        return 1
    abi = "x64" if args.target_platform.endswith("x64") else "arm64"
    data = ensure_unique_build("standard", abi)
    stamp_asset("standard", abi, data)
    print(f"构建标准版：app={data['app']} build={data['build']} abi={abi}")

    if not args.skip_build:
        env = os.environ.copy()
        env["JAVA_HOME"] = _default_dir("JAVA_HOME", r"C:\DevTools\jdk\jdk-17.0.20.1+1")
        env["ANDROID_HOME"] = _default_dir(
            "ANDROID_HOME", r"C:\Users\29316\AppData\Local\Android\Sdk"
        )
        env["ANDROID_SDK_ROOT"] = env["ANDROID_HOME"]
        env.setdefault("PUB_HOSTED_URL", "https://pub.flutter-io.cn")
        env.setdefault("FLUTTER_STORAGE_BASE_URL", "https://storage.flutter-io.cn")
        flutter = os.environ.get("FLUTTER_BIN", "").strip().strip('"') or (
            r"C:\DevTools\flutter\bin\flutter.bat"
        )
        command = [
            flutter,
            "build",
            "apk",
            "--release",
            "--target-platform",
            args.target_platform,
            "--build-name",
            data["app"],
            "--build-number",
            str(data["build"]),
        ]
        print("$ " + " ".join(command))
        completed = subprocess.run(command, cwd=APP, env=env, check=False)
        if completed.returncode != 0:
            return completed.returncode

    built = APP / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
    if not built.is_file():
        raise SystemExit(f"构建完成但找不到 APK：{built}")
    output = args.output or (
        DIST
        / f"makery-standard-v{data['app']}-build{data['build']}-{abi}.apk"
    )
    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(built, output)
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(output.suffix + ".sha256").write_text(
        f"{digest}  {output.name}\n", encoding="utf-8", newline="\n"
    )
    record_artifact("standard", abi, output, digest, data)
    print(f"完成：{output}")
    print(f"SHA-256：{digest}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--target-platform",
        default="android-arm64",
        choices=["android-arm64", "android-x64"],
    )
    parser.add_argument("--output", type=Path, help="覆盖输出路径")
    parser.add_argument("--skip-build", action="store_true", help="只复制已有 APK")
    return build(parser.parse_args())


if __name__ == "__main__":
    raise SystemExit(main())
