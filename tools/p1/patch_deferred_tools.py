#!/usr/bin/env python3
"""Install the DSH Mobile P1 deferred-tool layer into the runtime tree.

What it does:
  1. copies `deferred.js` next to `@deepseek-ai/dsh-tools/lib/index.js`
  2. marks a low-frequency name set `deferLoading: true` in `tools.register`
  3. adds a `./deferred` export to the dsh-tools package manifest
  4. mounts the plugin row in `@deepseek-ai/dsh-base/cordis.patch.yml`

The OpenAI-compatible adapters already drop `deferLoading` schemas
(`dsh-llm-pi-ai/lib/index.js` `toolsOf`), so the model sees only names in the
`tool:deferred` prompt section plus the resident `tool_search` / `tool_call`
pair.

Usage:
  python tools/p1/patch_deferred_tools.py <path-to-runtime>/dsh
  python tools/p1/patch_deferred_tools.py <path> --check
  python tools/p1/patch_deferred_tools.py <path> --revert
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

MARKER = "/* dsh-mobile-deferred-tools */"
YAML_MARKER = "# dsh-mobile-deferred-tools"

TOOLS_REL = "@deepseek-ai/dsh-tools"
BASE_REL = "@deepseek-ai/dsh-base/cordis.patch.yml"
TOKEN_REL = "@deepseek-ai/dsh-token-meter/lib/types/estimate.js"
LLM_REL = "@deepseek-ai/dsh-llm/lib/index.js"
DEFERRED_SOURCE = Path(__file__).resolve().parent / "deferred.js"

# Low-frequency, model-facing tools. Resident tools keep their schemas: fs,
# bash, search, web, skill, todo, jobs, subagent control, ask/present, plan.
DEFERRED_NAMES = [
    # goal loop
    "create_goal",
    "get_goal",
    "update_goal",
    # scheduling
    "schedule_create",
    "schedule_edit",
    "schedule_list",
    "schedule_view",
    # prior-session query (experimental bundle)
    "session_search",
    "session_event_search",
    "session_event_read",
    "session_event_trace",
    "session_trace",
    # agent team (experimental profile)
    "spawn_teammate",
    "team_task_create",
    "team_task_get",
    "team_task_list",
    "team_task_update",
    "wait_agent",
    # workflow / ralph / worktree
    "workflow",
    "ralph",
    "create_worktree",
]

CONSTANT = f"""{MARKER}
/**
 * Local DSH Mobile P1: tools whose schemas stay deferred until tool_search
 * loads them. The name set is fixed here because registration is the only
 * point that sees every bundled and experimental tool; the deferred-tools
 * plugin then lists names, serves definitions, and executes nested calls.
 */
const MOBILE_DEFERRED_TOOL_NAMES = new Set({DEFERRED_NAMES!r});
"""

REGISTER_OLD = """\t\treturn this.layers.effect(this.ctx, (layer) => layer.tools.insert(name, {
\t\t\tdefinition,
\t\t\twhen: options.when
\t\t}), { label: "tools.register()" });"""

REGISTER_NEW = """\t\t/* dsh-mobile-deferred-tools: hide low-frequency schemas from the request. */
\t\tconst registeredDefinition = MOBILE_DEFERRED_TOOL_NAMES.has(name) ? {
\t\t\t...definition,
\t\t\tdeferLoading: true
\t\t} : definition;
\t\treturn this.layers.effect(this.ctx, (layer) => layer.tools.insert(name, {
\t\t\tdefinition: registeredDefinition,
\t\t\twhen: options.when
\t\t}), { label: "tools.register()" });"""

EXPORT_OLD = """    "./pipeline": {
      "types": "./lib/types/pipeline.d.ts",
      "default": "./lib/pipeline.js"
    }
  },"""

EXPORT_NEW = """    "./pipeline": {
      "types": "./lib/types/pipeline.d.ts",
      "default": "./lib/pipeline.js"
    },
    "./deferred": {
      "default": "./lib/deferred.js"
    }
  },"""

FILES_OLD = """    "lib/index.js",
    "lib/pipeline.js","""

FILES_NEW = """    "lib/index.js",
    "lib/pipeline.js",
    "lib/deferred.js","""

YAML_OLD = """    - id: tool-executor-ptc
      name: '@deepseek-ai/dsh-tool-executor-ptc'
      disabled: true"""

YAML_NEW = """    - id: tool-executor-ptc
      name: '@deepseek-ai/dsh-tool-executor-ptc'
      disabled: true

    # dsh-mobile-deferred-tools: on-demand schemas for low-frequency tools.
    - id: tool-deferred
      name: '@deepseek-ai/dsh-tools/deferred'"""

TOKEN_OLD = """    if (header?.tools === undefined || header.tools.length === 0)
        return 0;
    return Math.ceil(JSON.stringify(header.tools).length / CHARS_PER_TOKEN) + BLOCK_OVERHEAD;"""

TOKEN_NEW = """    /* dsh-mobile-deferred-tools: deferred schemas never reach the request. */
    const tools = header?.tools?.filter((tool) => tool?.deferLoading !== true);
    if (tools === undefined || tools.length === 0)
        return 0;
    return Math.ceil(JSON.stringify(tools).length / CHARS_PER_TOKEN) + BLOCK_OVERHEAD;"""

LLM_OLD = """\t\tlet immediateTools = tools;
\t\tif (tools?.some((tool) => tool.deferLoading === true)) immediateTools = tools.map(({ deferLoading: _loading, ...tool }) => tool);"""

LLM_NEW = """\t\t/* dsh-mobile-deferred-tools: a route without mid-conversation tool updates cannot receive deferred schemas. */
\t\tlet immediateTools = tools;
\t\tif (tools?.some((tool) => tool.deferLoading === true)) immediateTools = tools.filter((tool) => tool.deferLoading !== true).map(({ deferLoading: _loading, ...tool }) => tool);"""


def paths(root: Path) -> dict[str, Path]:
    tools = root / "node_modules" / TOOLS_REL
    return {
        "index": tools / "lib/index.js",
        "package": tools / "package.json",
        "deferred": tools / "lib/deferred.js",
        "base": root / "node_modules" / BASE_REL,
        "token": root / "node_modules" / TOKEN_REL,
        "llm": root / "node_modules" / LLM_REL,
    }


def replace_once(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"anchor count {count} (expected 1) in {path}: {old[:90]!r}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def backup(path: Path) -> Path:
    target = path.with_name(path.name + ".dsh-p1.bak")
    if path.exists() and not target.exists():
        shutil.copy2(path, target)
    return target


def check(root: Path) -> bool:
    p = paths(root)
    ok = True
    for key in ("index", "package", "deferred", "base", "token", "llm"):
        if not p[key].exists():
            print(f"MISSING {p[key]}")
            ok = False
    if p["deferred"].exists():
        text = p["deferred"].read_text(encoding="utf-8")
        if MARKER not in text or "const SEARCH_TOOL" not in text:
            print(f"BAD {p['deferred']}")
            ok = False
    if p["index"].exists():
        text = p["index"].read_text(encoding="utf-8")
        if MARKER not in text or MINIFIED_SET_CHECK not in text or "registeredDefinition" not in text:
            print(f"UNPATCHED {p['index']}")
            ok = False
    if p["package"].exists():
        text = p["package"].read_text(encoding="utf-8")
        if '"./deferred"' not in text or "./lib/deferred.js" not in text:
            print(f"UNPATCHED {p['package']}")
            ok = False
    if p["base"].exists():
        text = p["base"].read_text(encoding="utf-8")
        if YAML_MARKER not in text or "@deepseek-ai/dsh-tools/deferred" not in text:
            print(f"UNPATCHED {p['base']}")
            ok = False
    if p["token"].exists():
        text = p["token"].read_text(encoding="utf-8")
        if "dsh-mobile-deferred-tools" not in text or "deferLoading !== true" not in text:
            print(f"UNPATCHED {p['token']}")
            ok = False
    if p["llm"].exists():
        text = p["llm"].read_text(encoding="utf-8")
        if "dsh-mobile-deferred-tools" not in text or "filter((tool) => tool.deferLoading !== true)" not in text:
            print(f"UNPATCHED {p['llm']}")
            ok = False
    if ok:
        print(f"P1 deferred tools verified: {p['index']}, {p['base']}")
    return ok


MINIFIED_SET_CHECK = "MOBILE_DEFERRED_TOOL_NAMES = new Set("


def patch(root: Path) -> None:
    p = paths(root)
    for key in ("index", "package", "base", "token", "llm"):
        if not p[key].exists():
            raise SystemExit(f"missing target: {p[key]}")

    index_text = p["index"].read_text(encoding="utf-8")
    if MARKER not in index_text:
        backup(p["index"])
        replace_once(p["index"], "//#region lib/types/schema.js", CONSTANT + "\n//#region lib/types/schema.js")
        replace_once(p["index"], REGISTER_OLD, REGISTER_NEW)
        print(f"patched {p['index']}")
    else:
        print(f"skip (already patched) {p['index']}")

    package_text = p["package"].read_text(encoding="utf-8")
    if "./deferred" not in package_text:
        backup(p["package"])
        replace_once(p["package"], EXPORT_OLD, EXPORT_NEW)
        replace_once(p["package"], FILES_OLD, FILES_NEW)
        print(f"patched {p['package']}")
    else:
        print(f"skip (already patched) {p['package']}")

    base_text = p["base"].read_text(encoding="utf-8")
    if YAML_MARKER not in base_text:
        backup(p["base"])
        replace_once(p["base"], YAML_OLD, YAML_NEW)
        print(f"patched {p['base']}")
    else:
        print(f"skip (already patched) {p['base']}")

    token_text = p["token"].read_text(encoding="utf-8")
    if "dsh-mobile-deferred-tools" not in token_text:
        backup(p["token"])
        replace_once(p["token"], TOKEN_OLD, TOKEN_NEW)
        print(f"patched {p['token']}")
    else:
        print(f"skip (already patched) {p['token']}")

    llm_text = p["llm"].read_text(encoding="utf-8")
    if "dsh-mobile-deferred-tools" not in llm_text:
        backup(p["llm"])
        replace_once(p["llm"], LLM_OLD, LLM_NEW)
        print(f"patched {p['llm']}")
    else:
        print(f"skip (already patched) {p['llm']}")

    if not DEFERRED_SOURCE.exists():
        raise SystemExit(f"missing plugin source: {DEFERRED_SOURCE}")
    shutil.copy2(DEFERRED_SOURCE, p["deferred"])
    print(f"installed {p['deferred']}")


def revert(root: Path) -> None:
    p = paths(root)
    for key in ("index", "package", "base", "token", "llm"):
        backup_path = p[key].with_name(p[key].name + ".dsh-p1.bak")
        if backup_path.exists():
            shutil.copy2(backup_path, p[key])
            backup_path.unlink()
            print(f"reverted {p[key]}")
    if p["deferred"].exists():
        p["deferred"].unlink()
        print(f"removed {p['deferred']}")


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
