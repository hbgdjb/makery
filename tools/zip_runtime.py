import argparse
import os
import sys
import zipfile
from pathlib import Path

MARKER = "/* dsh-l4-tool-arg-repair */"
PROTECTED_MARKER = "/* dsh-mobile-protected-plugins */"
PROTECTED_NAME = "@local/dsh-mobile-gateway"

parser = argparse.ArgumentParser(description="Pack a DSH runtime directory into the Android asset zip.")
parser.add_argument("source")
parser.add_argument("target")
parser.add_argument(
    "--require-l4",
    action="store_true",
    help="fail when @deepseek-ai/dsh-agent-loop does not carry the L4 tool-argument repair patch",
)
parser.add_argument(
    "--require-protected-plugins",
    action="store_true",
    help="fail when @deepseek-ai/dsh-official-bundles does not protect the mobile gateway",
)
parser.add_argument(
    "--require-p0-guidance",
    action="store_true",
    help="fail when the P0 model-guidance patches are missing from tool-fs / compaction-basic",
)
parser.add_argument(
    "--require-security-boundary",
    action="store_true",
    help="fail when the P0 Android shell/read/egress security patches are missing",
)
parser.add_argument(
    "--require-p1-deferred",
    action="store_true",
    help="fail when the P1 deferred-tool layer is missing from dsh-tools / dsh-base",
)
parser.add_argument(
    "--require-p2-session-tools",
    action="store_true",
    help="fail when the P2 session-orchestration tools are missing from dsh-tools / dsh-web-app",
)
parser.add_argument(
    "--require-workflow-journal",
    action="store_true",
    help="fail when the workflow typed-result / journal / resume patch is missing",
)
args = parser.parse_args()

source = Path(args.source)
target = Path(args.target)
if not source.is_dir():
    raise SystemExit(f"missing source: {source}")

if args.require_l4:
    loop_candidates = (
        source / "node_modules" / "@deepseek-ai" / "dsh-agent-loop" / "lib" / "index.js",
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-agent-loop" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-desktop-host" / "node_modules" / "@deepseek-ai" / "dsh-agent-loop" / "lib" / "index.js",
    )
    loop = next((path for path in loop_candidates if path.exists()), None)
    if loop is None:
        raise SystemExit(f"--require-l4: dsh-agent-loop not found under {source}")
    source_text = loop.read_text(encoding="utf-8")
    if MARKER not in source_text or "maybeRepairTruncatedToolCall" not in source_text:
        raise SystemExit(f"--require-l4: {loop} is not patched; run tools/l4/patch_dsh_agent_loop.py first")
    print(f"L4 verified: {loop}")

if args.require_protected_plugins:
    protected_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-official-bundles" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-official-bundles" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-desktop-host" / "node_modules" / "@deepseek-ai" / "dsh-official-bundles" / "lib" / "index.js",
    )
    protected = next((path for path in protected_candidates if path.exists()), None)
    if protected is None:
        raise SystemExit(f"--require-protected-plugins: dsh-official-bundles not found under {source}")
    protected_text = protected.read_text(encoding="utf-8")
    if PROTECTED_MARKER not in protected_text or PROTECTED_NAME not in protected_text:
        raise SystemExit(
            f"--require-protected-plugins: {protected} does not protect {PROTECTED_NAME}; "
            "run tools/patch_official_bundles.py first"
        )
    print(f"protected plugins verified: {protected}")

P0_MARKER = "/* dsh-mobile-p0-guidance */"
P0_SENTINELS = (
    "Do NOT re-read a file you just edited",
    "did not see the messages that follow this checkpoint",
)

if args.require_p0_guidance:
    p0_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-tool-fs" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-tool-fs" / "lib" / "index.js",
    )
    p0_fs = next((path for path in p0_candidates if path.exists()), None)
    if p0_fs is None:
        raise SystemExit(f"--require-p0-guidance: dsh-tool-fs not found under {source}")
    p0_compaction_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-compaction-basic" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-compaction-basic" / "lib" / "index.js",
    )
    p0_compaction = next((path for path in p0_compaction_candidates if path.exists()), None)
    if p0_compaction is None:
        raise SystemExit(f"--require-p0-guidance: dsh-compaction-basic not found under {source}")
    for path in (p0_fs, p0_compaction):
        text = path.read_text(encoding="utf-8")
        if P0_MARKER not in text:
            raise SystemExit(f"--require-p0-guidance: {path} is not patched; run tools/p0/patch_model_guidance.py first")
    combined = p0_fs.read_text(encoding="utf-8") + p0_compaction.read_text(encoding="utf-8")
    missing = [sentinel for sentinel in P0_SENTINELS if sentinel not in combined]
    if missing:
        raise SystemExit(f"--require-p0-guidance: missing sentinels {missing}")
    print(f"P0 guidance verified: {p0_fs}, {p0_compaction}")

SECURITY_MARKERS = {
    "@deepseek-ai/dsh-bash-sandbox/lib/index.js": "dsh-mobile-p0-shell-fail-closed",
    "@deepseek-ai/dsh-fs-sandbox/lib/index.js": "dsh-mobile-p0-read-denylist",
    "@deepseek-ai/dsh-tool-fs-search/lib/index.js": "dsh-mobile-p0-read-denylist",
    "@deepseek-ai/dsh-tool-web/lib/index.js": "dsh-mobile-p0-web-egress",
    "@deepseek-ai/dsh-web-fetch-http/lib/index.js": "dsh-mobile-p0-web-egress",
}

if args.require_security_boundary:
    for relative, marker in SECURITY_MARKERS.items():
        candidates = (source / "dsh" / "node_modules" / relative, source / "node_modules" / relative)
        path = next((item for item in candidates if item.exists()), None)
        if path is None:
            raise SystemExit(f"--require-security-boundary: missing {relative}")
        if marker not in path.read_text(encoding="utf-8"):
            raise SystemExit(
                f"--require-security-boundary: {path} is not patched; "
                "run tools/p0/patch_security_boundary.py first"
            )
    print("security boundary verified: 5 runtime patches")

P1_MARKER = "/* dsh-mobile-deferred-tools */"
P1_YAML_MARKER = "# dsh-mobile-deferred-tools"

if args.require_p1_deferred:
    tools_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-tools" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-tools" / "lib" / "index.js",
    )
    tools_index = next((path for path in tools_candidates if path.exists()), None)
    if tools_index is None:
        raise SystemExit(f"--require-p1-deferred: dsh-tools not found under {source}")
    tools_text = tools_index.read_text(encoding="utf-8")
    plugin = tools_index.with_name("deferred.js")
    if P1_MARKER not in tools_text or "registeredDefinition" not in tools_text:
        raise SystemExit(f"--require-p1-deferred: {tools_index} is not patched")
    if not plugin.exists() or P1_MARKER not in plugin.read_text(encoding="utf-8") or "const SEARCH_TOOL" not in plugin.read_text(encoding="utf-8"):
        raise SystemExit(f"--require-p1-deferred: {plugin} is missing or incomplete")
    base_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-base" / "cordis.patch.yml",
        source / "node_modules" / "@deepseek-ai" / "dsh-base" / "cordis.patch.yml",
    )
    base = next((path for path in base_candidates if path.exists()), None)
    if base is None:
        raise SystemExit(f"--require-p1-deferred: dsh-base not found under {source}")
    base_text = base.read_text(encoding="utf-8")
    if P1_YAML_MARKER not in base_text or "@deepseek-ai/dsh-tools/deferred" not in base_text:
        raise SystemExit(f"--require-p1-deferred: {base} does not mount the deferred-tools plugin")
    token_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-token-meter" / "lib" / "types" / "estimate.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-token-meter" / "lib" / "types" / "estimate.js",
    )
    token = next((path for path in token_candidates if path.exists()), None)
    if token is None:
        raise SystemExit(f"--require-p1-deferred: dsh-token-meter not found under {source}")
    token_text = token.read_text(encoding="utf-8")
    if "dsh-mobile-deferred-tools" not in token_text or "deferLoading !== true" not in token_text:
        raise SystemExit(f"--require-p1-deferred: {token} still counts deferred schemas")
    llm_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-llm" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-llm" / "lib" / "index.js",
    )
    llm = next((path for path in llm_candidates if path.exists()), None)
    if llm is None:
        raise SystemExit(f"--require-p1-deferred: dsh-llm not found under {source}")
    llm_text = llm.read_text(encoding="utf-8")
    if "dsh-mobile-deferred-tools" not in llm_text or "filter((tool) => tool.deferLoading !== true)" not in llm_text:
        raise SystemExit(f"--require-p1-deferred: {llm} still forwards deferred schemas on routes without tool updates")
    print(f"P1 deferred tools verified: {tools_index}, {plugin}, {base}, {token}, {llm}")

P2_MARKER = "/* dsh-mobile-session-tools */"
P2_YAML_MARKER = "# dsh-mobile-session-tools"

if args.require_p2_session_tools:
    session_tools = tools_index.with_name("session-tools.js")
    if not session_tools.exists():
        raise SystemExit(f"--require-p2-session-tools: {session_tools} is missing")
    session_text = session_tools.read_text(encoding="utf-8")
    if P2_MARKER not in session_text or 'name: "session_create"' not in session_text:
        raise SystemExit(f"--require-p2-session-tools: {session_tools} is incomplete")
    package_text = tools_index.parent.parent.joinpath("package.json").read_text(encoding="utf-8")
    if '"./session-tools"' not in package_text:
        raise SystemExit("--require-p2-session-tools: dsh-tools does not export ./session-tools")
    web_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-web-app" / "cordis.patch.yml",
        source / "node_modules" / "@deepseek-ai" / "dsh-web-app" / "cordis.patch.yml",
    )
    web = next((path for path in web_candidates if path.exists()), None)
    if web is None:
        raise SystemExit(f"--require-p2-session-tools: dsh-web-app not found under {source}")
    web_text = web.read_text(encoding="utf-8")
    if P2_YAML_MARKER not in web_text or "@deepseek-ai/dsh-tools/session-tools" not in web_text:
        raise SystemExit(f"--require-p2-session-tools: {web} does not mount the session tools")
    print(f"P2 session tools verified: {session_tools}, {web}")

if args.require_workflow_journal:
    tool_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-tool-workflow" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-tool-workflow" / "lib" / "index.js",
    )
    workflow_tool = next((path for path in tool_candidates if path.exists()), None)
    if workflow_tool is None:
        raise SystemExit(f"--require-workflow-journal: dsh-tool-workflow not found under {source}")
    tool_text = workflow_tool.read_text(encoding="utf-8")
    for sentinel in ("/* dsh-mobile-workflow-typed-journal */", "workflow_resume", "result_schema", "Run id:"):
        if sentinel not in tool_text:
            raise SystemExit(f"--require-workflow-journal: {workflow_tool} is missing {sentinel!r}")
    engine_candidates = (
        source / "dsh" / "node_modules" / "@deepseek-ai" / "dsh-workflow-ptc" / "lib" / "index.js",
        source / "node_modules" / "@deepseek-ai" / "dsh-workflow-ptc" / "lib" / "index.js",
    )
    workflow_engine = next((path for path in engine_candidates if path.exists()), None)
    if workflow_engine is None:
        raise SystemExit(f"--require-workflow-journal: dsh-workflow-ptc not found under {source}")
    engine_text = workflow_engine.read_text(encoding="utf-8")
    for sentinel in ("/* dsh-mobile-workflow-typed-journal */", "REPLAY_MISS", "journalKey(request)"):
        if sentinel not in engine_text:
            raise SystemExit(f"--require-workflow-journal: {workflow_engine} is missing {sentinel!r}")
    print(f"workflow journal verified: {workflow_tool}, {workflow_engine}")

tmp = target.with_suffix(target.suffix + ".tmp")
if tmp.exists():
    tmp.unlink()
count = 0
# Host state that must never ship inside the APK: pairing codes, device
# tokens, TLS material, audit logs and ownership locks belong to the device.
GATEWAY_STATE = {
    "local-connect.json",
    "local-connect.json.tmp",
    "local-connect.error.json",
    "pairing.json",
    "pairing.json.tmp",
    "devices.json",
    "audit.jsonl",
    "host.lock",
    "panel-url.txt",
}


def excluded(arcname: str, name: str) -> bool:
    if name in GATEWAY_STATE:
        return True
    if "/.dsh/mobile-gateway/tls/" in f"/{arcname}":
        return True
    return False


with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as archive:
    for root, dirs, files in os.walk(source):
        dirs.sort()
        files.sort()
        root_path = Path(root)
        rel = root_path.relative_to(source).as_posix()
        if rel != ".":
            archive.write(root_path, rel + "/")
        for name in files:
            path = root_path / name
            arcname = (Path(rel) / name).as_posix() if rel != "." else name
            if (
                name.endswith(".dsh-l4.bak")
                or name.endswith(".dsh-l4.tmp")
                or name.endswith(".android-wasm.bak")
                or name.endswith(".dsh-mobile-protected-plugins.bak")
                or name.endswith(".dsh-p0.bak")
                or name.endswith(".dsh-p0sec.bak")
                or excluded(arcname, name)
            ):
                print(f"excluded {arcname}", file=sys.stderr)
                continue
            try:
                archive.write(path, arcname)
                count += 1
            except OSError as error:
                print(f"skip {path}: {error}", file=sys.stderr)
tmp.replace(target)
print(f"wrote {target} ({target.stat().st_size} bytes, {count} files)")
