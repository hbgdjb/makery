#!/usr/bin/env python3
"""Apply the P0 trust-boundary fixes to a DSH Mobile runtime tree.

These are defense-in-depth patches over published `lib/index.js` bundles:
  1. `dsh-bash-sandbox`      fail closed for Android non-full-access shell
  2. `dsh-fs-sandbox`        credential-path read denylist
  3. `dsh-tool-fs-search`    apply the same denylist to glob/grep (ripgrep)
  4. `dsh-tool-web`          require approval for Android web_fetch egress
  5. `dsh-web-fetch-http`    reject literal loopback/private destinations

Usage:
  python tools/p0/patch_security_boundary.py <path-to-runtime>/dsh/node_modules
  python tools/p0/patch_security_boundary.py <path> --check

The script is idempotent: a file carrying its marker is skipped. A `.dsh-p0sec.bak`
backup is written before the first transformation of each file.
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

MARKERS = {
    "@deepseek-ai/dsh-bash-sandbox/lib/index.js": "/* dsh-mobile-p0-shell-fail-closed */",
    "@deepseek-ai/dsh-fs-sandbox/lib/index.js": "/* dsh-mobile-p0-read-denylist */",
    "@deepseek-ai/dsh-tool-fs-search/lib/index.js": "/* dsh-mobile-p0-read-denylist */",
    "@deepseek-ai/dsh-tool-web/lib/index.js": "/* dsh-mobile-p0-web-egress */",
    "@deepseek-ai/dsh-web-fetch-http/lib/index.js": "/* dsh-mobile-p0-web-egress */",
}

BASH_IMPORT_OLD = '''import { SandboxUnavailableError, classifyRunnerFailure, isRunnerSpawnFailure, matchesSignature, matchesSignature as matchesSignature$1 } from "@deepseek-ai/dsh-sandbox";
import { LocalBashExecutor } from "@deepseek-ai/dsh-bash-local";'''

BASH_IMPORT_NEW = '''import { SandboxUnavailableError, classifyRunnerFailure, isRunnerSpawnFailure, matchesSignature, matchesSignature as matchesSignature$1 } from "@deepseek-ai/dsh-sandbox";
import { HarnessError } from "@deepseek-ai/dsh-llm";
import { LocalBashExecutor } from "@deepseek-ai/dsh-bash-local";
/* dsh-mobile-p0-shell-fail-closed */
var AndroidShellDisabledError = class extends HarnessError {
\tconstructor(mode) {
\t\tsuper(`sandbox mode "${mode}" is requested, but Android has no kernel shell sandbox (android-fs only reports partial enforcement); refusing to run bash unconfined. Switch this session to danger-full-access to run shell commands, or use the path-fenced read/write/edit/glob/grep tools.`, "SANDBOX_UNAVAILABLE");
\t\tthis.name = "AndroidShellDisabledError";
\t}
};'''

BASH_EXEC_OLD = '''\t\tconst { mode } = policy;
\t\tif (mode === "danger-full-access") return SandboxBashExecutor.decorateResult'''

BASH_EXEC_NEW = '''\t\tconst { mode } = policy;
\t\t/* dsh-mobile-p0-shell-fail-closed */
\t\tif (process.platform === "android" && mode !== "danger-full-access") throw new AndroidShellDisabledError(mode);
\t\tif (mode === "danger-full-access") return SandboxBashExecutor.decorateResult'''

FS_HELPER_OLD = '''//#endregion
//#region lib/types/index.js
/**
* `SandboxedFileSystem`: the sandbox-enforcing implementation of the'''

FS_HELPER_NEW = '''//#endregion
//#region lib/types/index.js
/* dsh-mobile-p0-read-denylist */
const PROTECTED_READ_PATTERNS = [
\t/\\/shared_prefs(?:\\/|$)/i,
\t/\\/proc\\/[^/]+\\/environ$/i,
\t/\\/local-connect\\.json$/i,
\t/\\/\\.device[^/]*\\.json$/i,
\t/\\/device-[^/]*\\.json$/i,
\t/\\/dsh_runtime\\.xml$/i
];
function isProtectedReadPath(path) {
\tconst normalized = String(path).replaceAll("\\\\", "/");
\treturn PROTECTED_READ_PATTERNS.some((pattern) => pattern.test(normalized));
}
/**
* `SandboxedFileSystem`: the sandbox-enforcing implementation of the'''

FS_METHODS_OLD = '''\tget sandboxMode() {
\t\treturn this.defaultMode;
\t}
'''

FS_METHODS_NEW = '''\tget sandboxMode() {
\t\treturn this.defaultMode;
\t}
\t/* dsh-mobile-p0-read-denylist */
\tassertReadable(target) {
\t\tif (isProtectedReadPath(String(target.targetKey))) throw new FsError(`cannot read "${target.displayPath}": this path is protected because it may contain host credentials`, "FS_SANDBOX_DENIED");
\t}
\tasync readText(target, signal) {
\t\tthis.assertReadable(target);
\t\treturn super.readText(target, signal);
\t}
\tstreamText(target, signal) {
\t\tthis.assertReadable(target);
\t\treturn super.streamText(target, signal);
\t}
\tasync readBytes(target, signal, maxBytes) {
\t\tthis.assertReadable(target);
\t\treturn super.readBytes(target, signal, maxBytes);
\t}
\tasync readByteRange(target, range, signal) {
\t\tthis.assertReadable(target);
\t\treturn super.readByteRange(target, range, signal);
\t}
\tasync listDir(target, signal) {
\t\tthis.assertReadable(target);
\t\treturn super.listDir(target, signal);
\t}
'''

SEARCH_IMPORT_OLD = '''import { isAbsolute, join, parse, relative, sep } from "node:path";
import { defineTool } from "@deepseek-ai/dsh-tools";
import { existsSync } from "node:fs";
import { HarnessError } from "@deepseek-ai/dsh-llm";
import { ItemRetainer, TextRetainer } from "@deepseek-ai/dsh-output-retention";'''

SEARCH_IMPORT_NEW = '''import { isAbsolute, join, parse, relative, resolve, sep } from "node:path";
import { defineTool } from "@deepseek-ai/dsh-tools";
import { existsSync } from "node:fs";
import { HarnessError } from "@deepseek-ai/dsh-llm";
import { ItemRetainer, TextRetainer } from "@deepseek-ai/dsh-output-retention";
/* dsh-mobile-p0-read-denylist */
const PROTECTED_SEARCH_PATTERNS = [
\t/\\/shared_prefs(?:\\/|$)/i,
\t/\\/proc\\/[^/]+\\/environ$/i,
\t/\\/local-connect\\.json$/i,
\t/\\/\\.device[^/]*\\.json$/i,
\t/\\/device-[^/]*\\.json$/i,
\t/\\/dsh_runtime\\.xml$/i
];
function isProtectedSearchPath(path) {
\tconst normalized = String(path).replaceAll("\\\\", "/");
\treturn PROTECTED_SEARCH_PATTERNS.some((pattern) => pattern.test(normalized));
}
function assertSearchAllowed(toolName, searchPath, workdir) {
\tconst roots = [workdir];
\tif (searchPath !== void 0) roots.push(isAbsolute(searchPath) ? searchPath : resolve(workdir, searchPath));
\tif (roots.some(isProtectedSearchPath)) throw new SearchError(`${toolName} cannot search a protected credential path; use the session workspace instead`, "SEARCH_FAILED");
}'''

SEARCH_RUN_OLD = '''async function runRipgrep(ctx, exec, toolName, argv, rawOutputMaxBytes, graceMs, stderrMaxBytes) {
\tif (exec.signal.aborted) throw new SearchError(`${toolName} was aborted before completion (tool timeout or caller cancellation)`, "SEARCH_ABORTED");
\tconst workdir = exec.agent === void 0 ? process.cwd() : await ctx.workingDirectory.ensure(exec.agent, exec.signal);'''

SEARCH_RUN_NEW = '''async function runRipgrep(ctx, exec, toolName, argv, searchPath, rawOutputMaxBytes, graceMs, stderrMaxBytes) {
\tif (exec.signal.aborted) throw new SearchError(`${toolName} was aborted before completion (tool timeout or caller cancellation)`, "SEARCH_ABORTED");
\tconst workdir = exec.agent === void 0 ? process.cwd() : await ctx.workingDirectory.ensure(exec.agent, exec.signal);
\tassertSearchAllowed(toolName, searchPath, workdir);'''

SEARCH_GLOB_OLD = '''const run = await runRipgrep(ctx, exec, "glob", buildGlobCommand(input), caps.rawOutputMaxBytes, caps.graceMs, caps.stderrMaxBytes);'''

SEARCH_GLOB_NEW = '''const run = await runRipgrep(ctx, exec, "glob", buildGlobCommand(input), input.path, caps.rawOutputMaxBytes, caps.graceMs, caps.stderrMaxBytes);'''

SEARCH_GREP_OLD = '''\t\tasync execute(args, exec) {
\t\t\tconst run = await runRipgrep(ctx, exec, "grep", buildGrepCommand(parseGrepArgs(args)), caps.rawOutputMaxBytes, caps.graceMs, caps.stderrMaxBytes);'''

SEARCH_GREP_NEW = '''\t\tasync execute(args, exec) {
\t\t\tconst input = parseGrepArgs(args);
\t\t\tconst run = await runRipgrep(ctx, exec, "grep", buildGrepCommand(input), input.path, caps.rawOutputMaxBytes, caps.graceMs, caps.stderrMaxBytes);'''

WEB_EXEC_OLD = '''\t\tasync execute(args, exec) {
\t\t\tconst input = parseFetchArgs(args);
\t\t\tconst result = await ctx.web.fetch({ url: input.url }, exec.signal);'''

WEB_EXEC_NEW = '''\t\tasync execute(args, exec) {
\t\t\tconst input = parseFetchArgs(args);
\t\t\t/* dsh-mobile-p0-web-egress */
\t\t\tif (process.platform === "android") {
\t\t\t\tconst policy = ctx.get("sandboxPolicy")?.resolve(exec.agent === void 0 ? {} : { session: exec.agent.session });
\t\t\t\tif (policy?.mode !== "danger-full-access") {
\t\t\t\t\tconst approval = ctx.get("approval");
\t\t\t\t\tif (approval === void 0) throw new Error("web_fetch requires approval on Android, but no approval service is composed");
\t\t\t\t\tif (exec.agent === void 0) throw new Error("web_fetch requires approval on Android, but the call has no agent to route it through");
\t\t\t\t\tlet destination;
\t\t\t\t\ttry {
\t\t\t\t\t\tconst url = new URL(input.url);
\t\t\t\t\t\tdestination = `${url.origin}${url.pathname}${url.search.length === 0 ? "" : "?<redacted>"}`;
\t\t\t\t\t} catch {
\t\t\t\t\t\tdestination = "(invalid URL)";
\t\t\t\t\t}
\t\t\t\t\tconst outcome = await approval.request({
\t\t\t\t\t\tagent: exec.agent,
\t\t\t\t\t\ttoolName: "web_fetch",
\t\t\t\t\t\tcallId: exec.callId,
\t\t\t\t\t\treason: `fetch external URL ${destination}`,
\t\t\t\t\t\tdisplayReason: `允许访问外部网址？\\n${destination}`,
\t\t\t\t\t\t...exec.signal === undefined ? {} : { signal: exec.signal }
\t\t\t\t\t});
\t\t\t\t\tif (outcome !== "allowed-once") throw new Error(`web_fetch to ${destination} was not approved (${outcome}); do not retry or work around it`);
\t\t\t\t}
\t\t\t}
\t\t\tconst result = await ctx.web.fetch({ url: input.url }, exec.signal);'''

HTTP_HELPER_OLD = '''function parseFetchUrl(input) {'''

HTTP_HELPER_NEW = '''/* dsh-mobile-p0-web-egress */
function isPrivateFetchHost(hostname) {
\tconst host = hostname.toLowerCase().replace(/^\\[|\\]$/g, "");
\tif (host === "localhost" || host === "::1" || host === "::") return true;
\tif (/^f[cd][0-9a-f]{2}:/i.test(host) || /^fe[89ab][0-9a-f]:/i.test(host)) return true;
\tconst octets = host.split(".");
\tif (octets.length !== 4 || octets.some((part) => !/^\\d+$/.test(part))) return false;
\tconst [a, b] = octets.map(Number);
\treturn a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127);
}
function parseFetchUrl(input) {'''

HTTP_CHECK_OLD = '''\tif (url.username.length > 0 || url.password.length > 0) throw new WebError("credentials in URLs are not allowed", "WEB_BLOCKED_URL");
\treturn url;'''

HTTP_CHECK_NEW = '''\tif (url.username.length > 0 || url.password.length > 0) throw new WebError("credentials in URLs are not allowed", "WEB_BLOCKED_URL");
\tif (isPrivateFetchHost(url.hostname)) throw new WebError(`private or loopback destination "${url.hostname}" is not allowed`, "WEB_BLOCKED_URL");
\treturn url;'''

PATCHES = {
    "@deepseek-ai/dsh-bash-sandbox/lib/index.js": [
        (BASH_IMPORT_OLD, BASH_IMPORT_NEW),
        (BASH_EXEC_OLD, BASH_EXEC_NEW),
    ],
    "@deepseek-ai/dsh-fs-sandbox/lib/index.js": [
        (FS_HELPER_OLD, FS_HELPER_NEW),
        (FS_METHODS_OLD, FS_METHODS_NEW),
    ],
    "@deepseek-ai/dsh-tool-fs-search/lib/index.js": [
        (SEARCH_IMPORT_OLD, SEARCH_IMPORT_NEW),
        (SEARCH_RUN_OLD, SEARCH_RUN_NEW),
        (SEARCH_GLOB_OLD, SEARCH_GLOB_NEW),
        (SEARCH_GREP_OLD, SEARCH_GREP_NEW),
    ],
    "@deepseek-ai/dsh-tool-web/lib/index.js": [
        (WEB_EXEC_OLD, WEB_EXEC_NEW),
    ],
    "@deepseek-ai/dsh-web-fetch-http/lib/index.js": [
        (HTTP_HELPER_OLD, HTTP_HELPER_NEW),
        (HTTP_CHECK_OLD, HTTP_CHECK_NEW),
    ],
}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("modules", help="path to <runtime>/dsh/node_modules")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = Path(args.modules)
    if not root.is_dir():
        print(f"missing node_modules: {root}")
        return 2

    failed = False
    for relative, replacements in PATCHES.items():
        path = root / relative
        if not path.exists():
            print(f"MISSING {relative}")
            failed = True
            continue
        text = path.read_text(encoding="utf-8")
        marker = MARKERS[relative]
        if marker in text:
            print(f"PATCHED {relative}")
            continue
        if args.check:
            print(f"UNPATCHED {relative}")
            failed = True
            continue
        for old, new in replacements:
            if old not in text:
                print(f"ANCHOR MISSING {relative}: {old.splitlines()[0][:80]}")
                failed = True
                break
            text = text.replace(old, new, 1)
        else:
            backup = path.with_name(path.name + ".dsh-p0sec.bak")
            if not backup.exists():
                shutil.copy2(path, backup)
            path.write_text(text, encoding="utf-8")
            print(f"APPLIED {relative}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
