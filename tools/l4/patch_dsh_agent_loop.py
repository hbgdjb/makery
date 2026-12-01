#!/usr/bin/env python3
"""Patch @deepseek-ai/dsh-agent-loop 0.2.2-rc.1 to keep a turn alive after a
tool-argument parse failure (the L4 layer of the DSH Mobile recovery plan).

The runtime ships the published bundle `lib/index.js`. This script patches that
bundle in place, with exact anchors, a backup, and an idempotency marker.

Usage:
  python patch_dsh_agent_loop.py <path-to-dsh-agent-loop>
  python patch_dsh_agent_loop.py <path> --check
  python patch_dsh_agent_loop.py <path> --revert
"""
from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

MARKER = "/* dsh-l4-tool-arg-repair */"
TARGET_VERSION = "0.2.2-rc.1"

HELPER = r'''
/* dsh-l4-tool-arg-repair */
/**
 * Return true when `raw` is exactly one JSON object. Tool arguments are a
 * single object by contract; arrays, scalars, empty text, duplicate objects,
 * truncated payloads and trailing prose all fail here.
 */
function isValidToolArguments(raw) {
	if (typeof raw !== "string") return false;
	const text = raw.trim();
	if (text.length === 0) return false;
	try {
		const value = JSON.parse(text);
		return value !== null && typeof value === "object" && !Array.isArray(value);
	} catch {
		return false;
	}
}

/**
 * Rebuild tool calls from the compact attempt stream. `BlockAssembler` drops
 * tool calls when the finish reason is `max-tokens`, so the normal `blocks()`
 * view cannot see the truncated call that must be answered.
 */
function toolCallsFromAttempt(live) {
	const calls = /* @__PURE__ */ new Map();
	const ensure = (index) => {
		let call = calls.get(index);
		if (call === void 0) {
			call = { id: "", name: "", arguments: "" };
			calls.set(index, call);
		}
		return call;
	};
	for (const record of live.stream) {
		if (record.type === "tool-call-chunks") {
			const call = ensure(record.index);
			if (record.id) call.id = record.id;
			if (record.name) call.name = record.name;
			call.arguments += record.args.join("");
			continue;
		}
		if (record.type !== "chunk") continue;
		const chunk = record.chunk;
		if (chunk.type === "block-start" && chunk.blockType === "tool-call") {
			ensure(chunk.index);
		} else if (chunk.type === "tool-call-delta") {
			const call = ensure(chunk.index);
			if (chunk.id) call.id = chunk.id;
			if (chunk.name) call.name = chunk.name;
			call.arguments += chunk.argumentsDelta;
		} else if (chunk.type === "block-end" && chunk.block?.type === "tool-call") {
			calls.set(chunk.index, {
				id: chunk.block.id,
				name: chunk.block.name,
				arguments: chunk.block.arguments
			});
		}
	}
	return [...calls.entries()].sort((left, right) => left[0] - right[0]).map((entry) => entry[1]);
}
'''

FIELD = "\t/** L4: tool-argument repairs spent in the current turn. */\n\ttoolArgRepairAttempts = 0;\n"

RESET_ANCHOR = "\t\tphase.turn = turn;\n"
RESET_INSERT = "\t\tphase.turn = turn;\n\t\tthis.toolArgRepairAttempts = 0;\n"

METHOD = r'''
	/** L4: repairs allowed in one turn; 0 disables the feature. */
	toolArgRepairLimit() {
		if (process.env.DSH_TOOL_ARG_REPAIR === "0" || process.env.DSH_TOOL_ARG_REPAIR === "false") return 0;
		const rawMax = Number.parseInt(process.env.DSH_TOOL_ARG_REPAIR_MAX ?? "2", 10);
		return Number.isFinite(rawMax) && rawMax >= 0 ? rawMax : 2;
	}

	/**
	 * L4: commit one repaired assistant turn. The broken calls are persisted as
	 * a synthetic assistant message with `{}` placeholders, each answered by an
	 * isError tool result. Execution never sees the broken arguments; the step
	 * then continues so the model can re-issue the call.
	 *
	 * `settle` is true when the attempt has not been settled yet (the max-tokens
	 * path); parse-error paths settle `assistant/attempt` before calling this.
	 */
	commitToolArgRepair(live, request, turn, step, calls, reason, options = {}) {
		const entries = calls.map((block, index) => {
			const empty = typeof block.arguments !== "string" || block.arguments.trim().length === 0;
			const ok = empty || isValidToolArguments(block.arguments);
			return {
				id: block.id || brandString(`call-auto-repair-${turn}-${step}-${index}`),
				name: block.name,
				arguments: ok && !empty ? block.arguments : "{}",
				invalid: !ok
			};
		});
		const assistant = createAssistantMessage({
			content: [
				...options.extraContent ?? [],
				...entries.map((entry) => ({
					type: "tool-call",
					id: entry.id,
					name: entry.name,
					arguments: entry.arguments
				}))
			],
			source: {
				provider: request.provider,
				model: request.model,
				...options.replayState === void 0 ? {} : { replayState: options.replayState }
			}
		});
		const data = {
			turn,
			step,
			message: assistant
		};
		if (options.includeAttempt === true) {
			if (live.usage !== void 0) data.usage = live.usage;
			data.stream = live.stream;
		}
		if (options.settle === true) live.settle("assistant/message", () => this.session.append("assistant/message", data, { surfaceOp: "append" }).seq);
		else this.session.append("assistant/message", data, { surfaceOp: "append" });
		for (const entry of entries) {
			this.session.append("tool/call", {
				turn,
				step,
				callId: entry.id,
				name: entry.name,
				arguments: entry.arguments
			});
			const text = entry.invalid
				? `The tool call "${entry.name}" was not executed: its arguments were not a single complete JSON object (${reason}). Re-issue the call with exactly one valid JSON object: double quotes, no trailing commas, no comments, no duplicate objects, and no prose after the JSON. If there are multiple targets, split them into separate calls.`
				: `The tool call "${entry.name}" was not executed because another tool call in the same assistant message had invalid JSON arguments (${reason}). Re-issue it if it is still needed, with exactly one complete JSON object.`;
			const result = createToolResultMessage({
				callId: entry.id,
				isError: true,
				content: [{ type: "text", text }]
			});
			this.session.append("tool/result", {
				turn,
				step,
				message: result,
				error: {
					name: "ToolArgumentRepair",
					code: reason,
					reason
				}
			}, { surfaceOp: "append" });
		}
		this.toolArgRepairAttempts += 1;
		return true;
	}

	/**
	 * L4: downgrade a tool-argument parse failure from a turn-fatal LLM error to
	 * a tool-level error. Budget is per turn; DSH_TOOL_ARG_REPAIR=0 disables it,
	 * DSH_TOOL_ARG_REPAIR_MAX changes the budget (default 2).
	 */
	maybeRepairMalformedToolCall(live, request, turn, step, failure) {
		if (this.toolArgRepairAttempts >= this.toolArgRepairLimit()) return false;
		const code = typeof failure?.code === "string" ? failure.code : "";
		const message = typeof failure?.message === "string" ? failure.message : "";
		if (!/MALFORMED_RESPONSE|MULTIPLE_JSON|TRUNCATED|INVALID_TOOL_ARGS|INVALID_JSON/.test(`${code} ${message}`)) return false;
		let calls;
		try {
			// `blocks()` assembles open blocks; an unknown incomplete block type
			// throws, in which case there is nothing safe to repair.
			calls = live.blocks().filter((block) => block.type === "tool-call");
		} catch {
			return false;
		}
		if (calls.length === 0) return false;
		const invalid = calls.filter((block) => !isValidToolArguments(block.arguments));
		if (invalid.length === 0) return false;
		// A call without a name cannot become a valid provider message; leave the
		// original turn error untouched instead of fabricating an unusable call.
		if (calls.some((block) => typeof block.name !== "string" || block.name.length === 0)) return false;
		const reason = /two different JSON values|MULTIPLE_JSON/i.test(message)
			? "MULTIPLE_JSON"
			: /truncat|unexpected end/i.test(message)
				? "TRUNCATED"
				: code === "MALFORMED_RESPONSE"
					? "INVALID_JSON"
					: (code || "INVALID_JSON");
		return this.commitToolArgRepair(live, request, turn, step, calls, reason);
	}

	/**
	 * L4: answer a max-tokens truncation that left a tool call unfinished.
	 * The adapter reports `max-tokens` instead of a parse error, so the call is
	 * reconstructed from the raw attempt stream and answered with isError.
	 * Text/reasoning from the same attempt is kept in the synthetic message.
	 */
	maybeRepairTruncatedToolCall(live, request, turn, step) {
		if (this.toolArgRepairAttempts >= this.toolArgRepairLimit()) return false;
		let calls;
		try {
			calls = toolCallsFromAttempt(live);
		} catch {
			return false;
		}
		if (calls.length === 0) return false;
		if (calls.some((call) => typeof call.name !== "string" || call.name.length === 0)) return false;
		let extraContent;
		try {
			extraContent = live.blocks().filter((block) => block.type !== "tool-call");
		} catch {
			return false;
		}
		return this.commitToolArgRepair(live, request, turn, step, calls, "TRUNCATED", {
			settle: true,
			extraContent,
			includeAttempt: true,
			replayState: live.replayState
		});
	}
'''

IMPORT_OLD = 'import { AssistantStreamAccumulator, BlockAssembler, LlmAttemptId, LlmError, createAssistantMessage, createDeveloperMessage, createSystemMessage, createUserMessage, errorChain, markAgentLoopRequest } from "@deepseek-ai/dsh-llm";'
IMPORT_NEW = 'import { AssistantStreamAccumulator, BlockAssembler, LlmAttemptId, LlmError, createAssistantMessage, createDeveloperMessage, createSystemMessage, createToolResultMessage, createUserMessage, errorChain, markAgentLoopRequest } from "@deepseek-ai/dsh-llm";'

CATCH_OLD = '''				} catch (settlementError) {
					throw new AggregateError([error, settlementError], "Assistant stream failed and its durable settlement was rejected", { cause: error });
				}
				throw error;
'''
CATCH_NEW = '''				} catch (settlementError) {
					throw new AggregateError([error, settlementError], "Assistant stream failed and its durable settlement was rejected", { cause: error });
				}
				if (!signal.aborted && this.maybeRepairMalformedToolCall(live, request, turn, step, error)) continue;
				throw error;
'''

FINISH_OLD = '''					live.settle("assistant/attempt", () => this.session.append("assistant/attempt", {
						turn,
						step,
						stream: live.stream
					}).seq);
					const action = await this.dispatch.waterfall("agent/request-error", {
'''
FINISH_NEW = '''					live.settle("assistant/attempt", () => this.session.append("assistant/attempt", {
						turn,
						step,
						stream: live.stream
					}).seq);
					if (finish.kind === "error" && !signal.aborted && this.maybeRepairMalformedToolCall(live, request, turn, step, finish.failure)) continue;
					const action = await this.dispatch.waterfall("agent/request-error", {
'''

MAXTOKENS_OLD = '''				const message = createAssistantMessage({
					content: live.blocks(),
'''
MAXTOKENS_NEW = '''				if (finish.kind === "max-tokens" && !signal.aborted && this.maybeRepairTruncatedToolCall(live, request, turn, step)) continue;
				const message = createAssistantMessage({
					content: live.blocks(),
'''


def patch(text: str) -> str:
    if MARKER in text:
        if "maybeRepairTruncatedToolCall" not in text:
            raise AssertionError("an older L4 patch is present; run --revert before applying this version")
        return text
    assert IMPORT_OLD in text, "dsh-llm import anchor missing"
    text = text.replace(IMPORT_OLD, IMPORT_NEW, 1)
    assert "\tassistantAttemptCounter = 0;\n" in text, "class field anchor missing"
    text = text.replace(
        "\tassistantAttemptCounter = 0;\n",
        "\tassistantAttemptCounter = 0;\n" + FIELD,
        1,
    )
    assert RESET_ANCHOR in text, "turn reset anchor missing"
    text = text.replace(RESET_ANCHOR, RESET_INSERT, 1)
    helper_anchor = '//#region lib/types/inbox.js\n'
    assert helper_anchor in text, "module helper anchor missing"
    text = text.replace(helper_anchor, HELPER + helper_anchor, 1)
    assert "\tasync step(decision) {\n" in text, "step method anchor missing"
    text = text.replace("\tasync step(decision) {\n", METHOD + "\tasync step(decision) {\n", 1)
    assert CATCH_OLD in text, "stream catch anchor missing"
    text = text.replace(CATCH_OLD, CATCH_NEW, 1)
    assert FINISH_OLD in text, "finish error anchor missing"
    text = text.replace(FINISH_OLD, FINISH_NEW, 1)
    assert MAXTOKENS_OLD in text, "max-tokens anchor missing"
    text = text.replace(MAXTOKENS_OLD, MAXTOKENS_NEW, 1)
    return text


def resolve_target(root: Path) -> Path:
    """Accept the package dir, lib/index.js, or a runtime root with node_modules."""
    if root.is_file():
        return root
    candidates = (
        root / "lib" / "index.js",
        root / "node_modules" / "@deepseek-ai" / "dsh-agent-loop" / "lib" / "index.js",
        root / "node_modules" / "@deepseek-ai" / "dsh-desktop-host" / "node_modules" / "@deepseek-ai" / "dsh-agent-loop" / "lib" / "index.js",
    )
    for candidate in candidates:
        if candidate.exists():
            return candidate
    return candidates[0]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("package", help="path to @deepseek-ai/dsh-agent-loop, its lib/index.js, or a runtime root")
    parser.add_argument("--check", action="store_true", help="only verify that the patch can apply")
    parser.add_argument("--revert", action="store_true", help="restore lib/index.js from the .dsh-l4.bak backup")
    args = parser.parse_args()

    root = Path(args.package)
    target = resolve_target(root)
    if not target.exists():
        print(f"missing {target}", file=sys.stderr)
        return 2
    backup = target.with_suffix(".js.dsh-l4.bak")
    pkg_json = target.parent.parent / "package.json"
    version = ""
    if pkg_json.exists():
        try:
            version = json.loads(pkg_json.read_text(encoding="utf-8")).get("version", "")
        except Exception:
            version = ""
    if version and version != TARGET_VERSION:
        print(f"warning: expected {TARGET_VERSION}, found {version}", file=sys.stderr)

    if args.revert:
        if not backup.exists():
            print(f"no backup at {backup}", file=sys.stderr)
            return 2
        shutil.copy2(backup, target)
        print(f"reverted {target}")
        return 0

    original = target.read_text(encoding="utf-8")
    try:
        patched = patch(original)
    except AssertionError as error:
        print(f"patch anchors not found: {error}", file=sys.stderr)
        return 3

    if args.check:
        if patched == original:
            print(f"already patched: {target}")
        else:
            print(f"patch can apply: {target}")
        return 0

    if patched == original:
        print(f"already patched: {target}")
        return 0
    if not backup.exists():
        shutil.copy2(target, backup)
    tmp = target.with_suffix(".js.dsh-l4.tmp")
    tmp.write_text(patched, encoding="utf-8")
    tmp.replace(target)
    print(f"patched {target}")
    print(f"backup  {backup}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
