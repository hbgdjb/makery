#!/usr/bin/env python3
"""Install the DSH Mobile P2 session-orchestration tools.

Depends on the P1 deferred-tool layer (tool_search/tool_call). It:
  1. copies `session-tools.js` to `@deepseek-ai/dsh-tools/lib/`
  2. adds a `./session-tools` export and file entry
  3. mounts the plugin row in `@deepseek-ai/dsh-web-app/cordis.patch.yml`
     after the session controller it injects

The seven tools self-declare `deferLoading: true`, so they stay out of the
resident request until `tool_search` loads them.

Usage:
  python tools/p2/patch_session_tools.py <path-to-runtime>/dsh
  python tools/p2/patch_session_tools.py <path> --check
  python tools/p2/patch_session_tools.py <path> --revert
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

MARKER = "/* dsh-mobile-session-tools */"
YAML_MARKER = "# dsh-mobile-session-tools"
SOURCE = Path(__file__).resolve().parent / "session-tools.js"

TOOLS_REL = "@deepseek-ai/dsh-tools"
WEB_REL = "@deepseek-ai/dsh-web-app/cordis.patch.yml"

EXPORT_OLD = """    "./deferred": {
      "default": "./lib/deferred.js"
    }
  },"""

EXPORT_NEW = """    "./deferred": {
      "default": "./lib/deferred.js"
    },
    "./session-tools": {
      "default": "./lib/session-tools.js"
    }
  },"""

FILES_OLD = """    "lib/deferred.js","""

FILES_NEW = """    "lib/deferred.js",
    "lib/session-tools.js","""

YAML_OLD = """    # Session commands, cold reads, and live control over Typert Remote.
    - id: session-controller
      name: '@deepseek-ai/dsh-api-session-controller'"""

YAML_NEW = """    # Session commands, cold reads, and live control over Typert Remote.
    - id: session-controller
      name: '@deepseek-ai/dsh-api-session-controller'

    # dsh-mobile-session-tools: model-facing session orchestration.
    - id: tool-session-orchestration
      name: '@deepseek-ai/dsh-tools/session-tools'"""


def paths(root: Path) -> dict[str, Path]:
    tools = root / "node_modules" / TOOLS_REL
    return {
        "index": tools / "lib/index.js",
        "package": tools / "package.json",
        "plugin": tools / "lib/session-tools.js",
        "web": root / "node_modules" / WEB_REL,
    }


def backup(path: Path) -> None:
    target = path.with_name(path.name + ".dsh-p2.bak")
    if path.exists() and not target.exists():
        shutil.copy2(path, target)


def replace_once(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"anchor count {count} (expected 1) in {path}: {old[:90]!r}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def check(root: Path) -> bool:
    p = paths(root)
    ok = True
    if not p["plugin"].exists():
        print(f"MISSING {p['plugin']}")
        ok = False
    else:
        text = p["plugin"].read_text(encoding="utf-8")
        if MARKER not in text or "name: \"session_create\"" not in text:
            print(f"BAD {p['plugin']}")
            ok = False
    if p["package"].exists():
        text = p["package"].read_text(encoding="utf-8")
        if '"./session-tools"' not in text or "./lib/session-tools.js" not in text:
            print(f"UNPATCHED {p['package']}")
            ok = False
    if p["web"].exists():
        text = p["web"].read_text(encoding="utf-8")
        if YAML_MARKER not in text or "@deepseek-ai/dsh-tools/session-tools" not in text:
            print(f"UNPATCHED {p['web']}")
            ok = False
    deferred = p["index"].with_name("deferred.js")
    if not deferred.exists():
        print("MISSING P1 deferred.js")
        ok = False
    if ok:
        print(f"P2 session tools verified: {p['plugin']}, {p['web']}")
    return ok


def patch(root: Path) -> None:
    p = paths(root)
    deferred = p["index"].with_name("deferred.js")
    if not deferred.exists():
        raise SystemExit("P1 deferred-tool layer is missing; run tools/p1/patch_deferred_tools.py first")
    for key in ("package", "web"):
        if not p[key].exists():
            raise SystemExit(f"missing target: {p[key]}")

    if not p["plugin"].exists():
        if not SOURCE.exists():
            raise SystemExit(f"missing plugin source: {SOURCE}")
        shutil.copy2(SOURCE, p["plugin"])
        print(f"installed {p['plugin']}")
    else:
        shutil.copy2(SOURCE, p["plugin"])
        print(f"refreshed {p['plugin']}")

    package_text = p["package"].read_text(encoding="utf-8")
    if "./session-tools" not in package_text:
        backup(p["package"])
        replace_once(p["package"], EXPORT_OLD, EXPORT_NEW)
        replace_once(p["package"], FILES_OLD, FILES_NEW)
        print(f"patched {p['package']}")
    else:
        print(f"skip (already patched) {p['package']}")

    web_text = p["web"].read_text(encoding="utf-8")
    if YAML_MARKER not in web_text:
        backup(p["web"])
        replace_once(p["web"], YAML_OLD, YAML_NEW)
        print(f"patched {p['web']}")
    else:
        print(f"skip (already patched) {p['web']}")


def revert(root: Path) -> None:
    p = paths(root)
    for key in ("package", "web"):
        backup_path = p[key].with_name(p[key].name + ".dsh-p2.bak")
        if backup_path.exists():
            shutil.copy2(backup_path, p[key])
            backup_path.unlink()
            print(f"reverted {p[key]}")
    if p["plugin"].exists():
        p["plugin"].unlink()
        print(f"removed {p['plugin']}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", help="runtime `dsh` root, e.g. G:/dsh-runtime-build/runtime/dsh")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--revert", action="store_true")
    args = parser.parse_args()
    root = Path(args.root)
    if not (root / "node_modules").is_dir():
        raise SystemExit(f"not a runtime dsh root: {root}")
    if args.revert:
        revert(root)
        return 0
    if args.check:
        return 0 if check(root) else 1
    patch(root)
    return 0 if check(root) else 1


if __name__ == "__main__":
    sys.exit(main())
