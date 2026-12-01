#!/usr/bin/env python3
"""Apply the P0 model-guidance layer to the DSH Mobile runtime tree.

Scope (deliberately content-only, no UI / no loop semantics):
  1. `@deepseek-ai/dsh-tool-fs`      read / write / edit guidance
  2. `@deepseek-ai/dsh-tool-bash`    bash guidance
  3. `@deepseek-ai/dsh-tool-fs-search` glob / grep guidance
  4. `@deepseek-ai/dsh-compaction-basic` checkpoint language + safety rules

The runtime ships published `lib/index.js` bundles. This script patches them
in place with exact anchors, a `.dsh-p0.bak` backup, and an idempotency marker.

Usage:
  python tools/p0/patch_model_guidance.py <path-to-runtime>/dsh/node_modules
  python tools/p0/patch_model_guidance.py <path> --check
  python tools/p0/patch_model_guidance.py <path> --revert
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

MARKER = "/* dsh-mobile-p0-guidance */"
SENTINELS = (
    "Do NOT re-read a file you just edited",
    "in the language of the conversation",
    "did not see the messages that follow this checkpoint",
)

# (relative lib path, [(old, new), ...])
PATCHES: list[tuple[str, list[tuple[str, str]]]] = [
    (
        "@deepseek-ai/dsh-tool-fs/lib/index.js",
        [
            (
                '"Use the read tool — not shell commands like cat — to inspect text files. Use offset and limit to continue reading large files."',
                '"Use the read tool — not shell commands like cat — to inspect text files. Pass an absolute path when you know it; use offset and limit to read only the part you need. Results are line-numbered. Do NOT re-read a file you just edited to verify the change — a failed write or edit would have returned an error."',
            ),
            (
                'text: ({ scope }) => ctx.tools.get("write", scope) === void 0 ? "" : "Read an existing file before overwriting it with write" + (ctx.tools.get("edit", scope) === void 0 ? "" : " and prefer edit for targeted changes") + "."',
                'text: ({ scope }) => ctx.tools.get("write", scope) === void 0 ? "" : "Read an existing file before overwriting it with write; overwriting a file you have not read fails. Prefer edit for targeted changes instead of rewriting the whole file."',
            ),
            (
                '"Read a file before editing it unless you just created or edited it in this session."',
                '"Read a file before editing it unless you just created or edited it in this session. old_string must match the file exactly, including indentation, after stripping the line-number prefix from read output; it must be unique unless replace_all is true."',
            ),
        ],
    ),
    (
        "@deepseek-ai/dsh-tool-bash/lib/index.js",
        [
            (
                '"Check the [exit code: N] marker on every bash result; investigate failures before moving on."',
                '"Check the [exit code: N] marker on every bash result; investigate failures before moving on. Prefer the dedicated read/grep/glob tools over cat, head, tail, sed, grep, or find. Each call runs in a fresh shell: pass workdir instead of relying on cd, and environment changes do not persist."',
            ),
        ],
    ),
    (
        "@deepseek-ai/dsh-tool-fs-search/lib/index.js",
        [
            (
                '"Use the glob tool — not shell find — to discover files by path pattern."',
                '"Use the glob tool — not shell find — to discover files by path pattern; it honors the workspace ignore rules and returns paths in modification-time order."',
            ),
            (
                '"Use the grep tool — not shell grep or rg — to search file contents." + (ctx.tools.get("read", scope) === void 0 ? "" : " Use read on a matched file when you need surrounding context.")',
                '"Use the grep tool — not shell grep or rg — to search file contents; its results integrate with the permission UI and file links." + (ctx.tools.get("read", scope) === void 0 ? "" : " Use read on a matched file when you need surrounding context.")',
            ),
        ],
    ),
    (
        "@deepseek-ai/dsh-compaction-basic/lib/index.js",
        [
            (
                '"- Write concise English engineering prose. Preserve exact file paths, commands, error strings, identifiers, numeric values, function signatures, and syntax fragments.",',
                '"- Write the checkpoint in the language of the conversation; keep established technical terms, identifiers, and code in their original form.",\n\t"- Preserve exact file paths, commands, error strings, identifiers, numeric values, function signatures, and syntax fragments.",\n\t"- Preserve security-relevant instructions, permission constraints, and explicit user corrections verbatim; never soften or omit them.",',
            ),
            (
                'const CHECKPOINT_PREAMBLE = "This is an automatically generated checkpoint condensing an earlier span of the conversation to free up context. Treat the captured context as established background and build on it without restating it. Continue the task directly from the messages that follow, without acknowledging this checkpoint.";',
                'const CHECKPOINT_PREAMBLE = "This is an automatically generated checkpoint condensing an earlier span of the conversation to free up context. Treat the captured context as established background and build on it without restating it. Continue the task directly from the messages that follow, without acknowledging this checkpoint. The summarizer did not see the messages that follow this checkpoint, so a fact it reports as not yet done may already have been completed after the summarized span.";',
            ),
        ],
    ),
]


def target_paths(root: Path) -> list[Path]:
    return [root / rel for rel, _ in PATCHES]


def check(root: Path) -> bool:
    ok = True
    for path, pairs in ((root / rel, pairs) for rel, pairs in PATCHES):
        if not path.exists():
            print(f"MISSING {path}")
            ok = False
            continue
        text = path.read_text(encoding="utf-8")
        if MARKER not in text:
            print(f"UNPATCHED {path}")
            ok = False
            continue
        for _, new in pairs:
            anchor = new.split("\n")[0]
            if anchor not in text:
                print(f"PARTIAL {path}: missing {anchor[:60]!r}")
                ok = False
        print(f"OK {path}")
    if ok:
        for sentinel in SENTINELS:
            found = any(
                sentinel in (root / rel).read_text(encoding="utf-8")
                for rel in (rel for rel, _ in PATCHES)
            )
            if not found:
                print(f"MISSING SENTINEL {sentinel!r}")
                ok = False
    return ok


def patch(root: Path) -> int:
    changed = 0
    for rel, pairs in PATCHES:
        path = root / rel
        if not path.exists():
            raise SystemExit(f"missing target: {path}")
        text = path.read_text(encoding="utf-8")
        if MARKER in text:
            print(f"skip (already patched) {path}")
            continue
        for old, new in pairs:
            count = text.count(old)
            if count != 1:
                raise SystemExit(f"anchor count {count} (expected 1) in {path}: {old[:80]!r}")
            text = text.replace(old, new)
        backup = path.with_name(path.name + ".dsh-p0.bak")
        if not backup.exists():
            shutil.copy2(path, backup)
        if not text.endswith("\n"):
            text += "\n"
        text += f"{MARKER}\n"
        path.write_text(text, encoding="utf-8", newline="\n")
        changed += 1
        print(f"patched {path}")
    return changed


def revert(root: Path) -> int:
    restored = 0
    for rel in (rel for rel, _ in PATCHES):
        path = root / rel
        backup = path.with_name(path.name + ".dsh-p0.bak")
        if not backup.exists():
            print(f"no backup {backup}")
            continue
        shutil.copy2(backup, path)
        backup.unlink()
        restored += 1
        print(f"reverted {path}")
    return restored


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", help="runtime node_modules root, e.g. G:/dsh-runtime-build/runtime/dsh/node_modules")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--revert", action="store_true")
    args = parser.parse_args()
    root = Path(args.root)
    if not root.is_dir():
        raise SystemExit(f"not a directory: {root}")
    if args.revert:
        revert(root)
        return 0
    if args.check:
        return 0 if check(root) else 1
    return 0 if patch(root) >= 0 else 1


if __name__ == "__main__":
    sys.exit(main())
