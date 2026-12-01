#!/usr/bin/env python3
"""Allow @deepseek-ai/libreoffice-kit 0.1.5 to use its WASM engine on Android.

The published resolver only falls back to WASM on `linux`:

    if (platform !== "linux") throw new Error(`Unsupported LibreOfficeKit host: ...`);

Android runs Node with `process.platform === "android"`, so every conversion
fails with `unavailable` even though `@deepseek-ai/libreoffice-kit-wasm` is
installed and platform independent. This script widens the guard in both the
Node API and the CLI. The WASM engine is portable; fonts are discovered through
`XDG_DATA_DIRS=/system` (set by DshRuntime), which resolves to /system/fonts.

Usage:
  python patch_libreoffice_android_wasm.py <runtime-dir>
  python patch_libreoffice_android_wasm.py <runtime-dir> --check
  python patch_libreoffice_android_wasm.py <runtime-dir> --revert
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

OLD = 'if (platform !== "linux") throw new Error(`Unsupported LibreOfficeKit host: ${platform}-${arch}`);'
NEW = 'if (platform !== "linux" && platform !== "android") throw new Error(`Unsupported LibreOfficeKit host: ${platform}-${arch}`);'
BACKUP_SUFFIX = ".android-wasm.bak"
RELATIVE = (
    Path("node_modules/@deepseek-ai/libreoffice-kit/lib/index.js"),
    Path("node_modules/@deepseek-ai/libreoffice-kit/lib/cli.js"),
)


def candidates(root: Path) -> list[Path]:
    """Return every libreoffice-kit entry file under a runtime tree."""
    found: list[Path] = []
    for base in (root, root / "dsh"):
        for rel in RELATIVE:
            path = base / rel
            if path.is_file() and path not in found:
                found.append(path)
    if not found:
        # Fall back to a bounded walk so nested layouts still work.
        for path in sorted(root.rglob("libreoffice-kit/lib/index.js")):
            found.append(path)
        for path in sorted(root.rglob("libreoffice-kit/lib/cli.js")):
            if path not in found:
                found.append(path)
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("runtime", type=Path, help="DSH runtime directory (contains node_modules)")
    parser.add_argument("--check", action="store_true", help="verify the patch is present")
    parser.add_argument("--revert", action="store_true", help="restore the original files")
    args = parser.parse_args()

    if not args.runtime.is_dir():
        print(f"missing runtime directory: {args.runtime}", file=sys.stderr)
        return 2

    targets = candidates(args.runtime)
    if not targets:
        print("libreoffice-kit not found; nothing to patch", file=sys.stderr)
        return 2

    if args.revert:
        restored = 0
        for target in targets:
            backup = target.with_name(target.name + BACKUP_SUFFIX)
            if backup.is_file():
                shutil.copyfile(backup, target)
                backup.unlink()
                restored += 1
                print(f"reverted {target}")
        if restored == 0:
            print("no backups found", file=sys.stderr)
            return 1
        return 0

    changed = 0
    missing = 0
    for target in targets:
        text = target.read_text(encoding="utf-8")
        if NEW in text:
            print(f"already patched: {target}")
            continue
        if OLD not in text:
            print(f"anchor not found (unsupported version?): {target}", file=sys.stderr)
            missing += 1
            continue
        if args.check:
            print(f"not patched: {target}", file=sys.stderr)
            missing += 1
            continue
        backup = target.with_name(target.name + BACKUP_SUFFIX)
        if not backup.exists():
            shutil.copyfile(target, backup)
        target.write_text(text.replace(OLD, NEW, 1), encoding="utf-8")
        changed += 1
        print(f"patched {target}")

    if args.check:
        return 0 if missing == 0 else 1
    if missing:
        return 1
    print(f"done: {changed} file(s) changed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
