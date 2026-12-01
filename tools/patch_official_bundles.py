#!/usr/bin/env python3
"""Protect the mobile gateway from plugin-manager disable/remove operations.

DSH's plugin manager refuses to disable or remove plugins listed in
`@deepseek-ai/dsh-official-bundles`'s `PROTECTED_PLUGINS`. The mobile gateway is
shipped as a profile bundle, so without this patch an owner client can disable
the gateway's own loader entry, close port 9450, and persist the disable in the
profile patch.

This script adds `@local/dsh-mobile-gateway` to that set. The change is a runtime
patch (inside `runtime/dsh/node_modules`), not an upstream dependency edit.

Usage:
  python tools/patch_official_bundles.py <runtime-dir>
  python tools/patch_official_bundles.py <runtime-dir> --check
  python tools/patch_official_bundles.py <runtime-dir> --revert

Exit codes:
  0  patched / check passed / revert succeeded
  1  check failed (not patched)
  2  target runtime or package not found
  3  anchor missing or unsupported version
"""
from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

TARGET_NAME = "@local/dsh-mobile-gateway"
MARKER = "/* dsh-mobile-protected-plugins */"
BACKUP_SUFFIX = ".dsh-mobile-protected-plugins.bak"
ANCHOR = "const PROTECTED_PLUGINS = new Set(["
RELATIVE = (
    Path("dsh/node_modules/@deepseek-ai/dsh-official-bundles/lib/index.js"),
    Path("node_modules/@deepseek-ai/dsh-official-bundles/lib/index.js"),
)
SUPPORTED_VERSION = "0.2.2-rc.1"


def candidates(root: Path) -> list[Path]:
    found: list[Path] = []
    for rel in RELATIVE:
        path = root / rel
        if path.is_file() and path not in found:
            found.append(path)
    if not found:
        for path in sorted(root.rglob("dsh-official-bundles/lib/index.js")):
            if path.is_file() and path not in found:
                found.append(path)
    return found


def package_version(target: Path) -> str | None:
    manifest = target.parent.parent / "package.json"
    try:
        return json.loads(manifest.read_text(encoding="utf-8")).get("version")
    except (OSError, json.JSONDecodeError):
        return None


def patched(text: str) -> bool:
    return MARKER in text and TARGET_NAME in text


def apply_patch(target: Path, check_only: bool) -> int:
    text = target.read_text(encoding="utf-8")
    version = package_version(target)
    if version is not None and version != SUPPORTED_VERSION:
        print(
            f"warning: {target} package version is {version}, expected {SUPPORTED_VERSION}",
            file=sys.stderr,
        )
    if patched(text):
        print(f"already patched: {target}")
        return 0
    if ANCHOR not in text:
        print(f"anchor not found (unsupported version?): {target}", file=sys.stderr)
        return 3
    if check_only:
        print(f"not patched: {target}", file=sys.stderr)
        return 1
    backup = target.with_name(target.name + BACKUP_SUFFIX)
    if not backup.exists():
        shutil.copyfile(target, backup)
    insertion = (
        f"{ANCHOR}\n"
        f"\t{MARKER}\n"
        f'\t"{TARGET_NAME}",'
    )
    target.write_text(text.replace(ANCHOR, insertion, 1), encoding="utf-8")
    print(f"patched {target} ({TARGET_NAME})")
    return 0


def revert(target: Path) -> int:
    backup = target.with_name(target.name + BACKUP_SUFFIX)
    if not backup.is_file():
        print(f"no backup: {backup}", file=sys.stderr)
        return 1
    shutil.copyfile(backup, target)
    backup.unlink()
    print(f"reverted {target}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("runtime", type=Path, help="DSH runtime directory (contains dsh/node_modules)")
    parser.add_argument("--check", action="store_true", help="verify the patch is present")
    parser.add_argument("--revert", action="store_true", help="restore the original files")
    args = parser.parse_args()

    if not args.runtime.is_dir():
        print(f"missing runtime directory: {args.runtime}", file=sys.stderr)
        return 2

    targets = candidates(args.runtime)
    if not targets:
        print("dsh-official-bundles not found; nothing to patch", file=sys.stderr)
        return 2

    if args.revert:
        results = [revert(target) for target in targets]
        return 0 if all(result == 0 for result in results) else 1

    results = [apply_patch(target, args.check) for target in targets]
    if args.check:
        return 0 if all(result == 0 for result in results) else 1
    if any(result == 3 for result in results):
        return 3
    return 0 if all(result == 0 for result in results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
