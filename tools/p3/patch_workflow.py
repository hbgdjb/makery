#!/usr/bin/env python3
"""P3 workflow enhancements: typed final results + run journal + resume.

Two bundles are patched in place:
  1. dsh-tool-workflow: `result_schema` validation, automatic run records under
     $DSH_HOME/workflows/runs, and a deferred `workflow_resume` tool.
  2. dsh-workflow-ptc: parent-side agent journal keyed by script hash + prompt
     + schema + provider/model + occurrence; replay-only misses fail loudly.

Usage:
  python tools/p3/patch_workflow.py <runtime>/dsh
  python tools/p3/patch_workflow.py <path> --check
  python tools/p3/patch_workflow.py <path> --revert
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

MARKER = "/* dsh-mobile-workflow-typed-journal */"

TOOL_REL = "@deepseek-ai/dsh-tool-workflow/lib/index.js"
ENGINE_REL = "@deepseek-ai/dsh-workflow-ptc/lib/index.js"

TOOL_IMPORT_OLD = """import z from "@deepseek-ai/schemastery";
import { defineTool } from "@deepseek-ai/dsh-tools";"""

TOOL_IMPORT_NEW = """import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import z from "@deepseek-ai/schemastery";
import { assertSupportedJsonSchema, defineTool, ToolOutputError, validateJsonSchemaValue } from "@deepseek-ai/dsh-tools";
import { dshHomePath } from "@deepseek-ai/dsh-home-paths";"""

TOOL_HELPERS = r'''/* dsh-mobile-workflow-typed-journal */
/** Directory for resumable workflow run records. */
const workflowRunsDir = () => dshHomePath("workflows", "runs");
/** Deterministic record path; run ids are opaque strings. */
function workflowRunFile(runId) {
	return join(workflowRunsDir(), `${encodeURIComponent(runId)}.json`);
}
/** Read a run record, or undefined when absent/unreadable. */
function loadWorkflowRun(runId) {
	try {
		return JSON.parse(readFileSync(workflowRunFile(runId), "utf8"));
	} catch {
		return undefined;
	}
}
/** Persist one run record; failures never change the tool result. */
function saveWorkflowRun(record, logger) {
	try {
		mkdirSync(workflowRunsDir(), { recursive: true });
		const file = workflowRunFile(record.runId);
		const temporary = `${file}.tmp`;
		writeFileSync(temporary, JSON.stringify(record));
		renameSync(temporary, file);
	} catch (error) {
		logger?.warn?.(`workflow run record ${record.runId} was not saved: ${String(error)}`);
	}
}
/** Serialize a journal Map for JSON storage. */
function journalRecord(journal) {
	return journal instanceof Map ? Object.fromEntries(journal) : {};
}
'''

TOOL_JOB_OLD = """function jobOutcomeOf(result, name, maxChars) {
\tswitch (result.stopReason) {
\t\tcase "completed": return {
\t\t\tstatus: "completed",
\t\t\tdetail: `${result.agentsStarted} agent${result.agentsStarted === 1 ? "" : "s"}`,
\t\t\tresult: renderResult(name, result.agentsStarted, result.value, maxChars)
\t\t};"""

TOOL_JOB_NEW = """function jobOutcomeOf(result, name, maxChars, resultSchema) {
\tswitch (result.stopReason) {
\t\tcase "completed": {
\t\t\tconst violations = resultSchema === void 0 ? [] : validateJsonSchemaValue(resultSchema, result.value, "result");
\t\t\tif (violations.length > 0) return {
\t\t\t\tstatus: "failed",
\t\t\t\tdetail: `result schema: ${violations.join("; ")}`
\t\t\t};
\t\t\treturn {
\t\t\t\tstatus: "completed",
\t\t\t\tdetail: `${result.agentsStarted} agent${result.agentsStarted === 1 ? "" : "s"}`,
\t\t\t\tresult: renderResult(name, result.agentsStarted, result.value, maxChars)
\t\t\t};
\t\t}"""

TOOL_BG_SIG_OLD = "function startBackgroundRun(ctx, args, parent, toolCall, recordsRun, deps) {"
TOOL_BG_SIG_NEW = "function startBackgroundRun(ctx, args, parent, toolCall, recordsRun, deps, journal, resultSchema) {"

TOOL_BG_START_OLD = """\t\t\t\trun = ctx.workflowEngine.start({
\t\t\t\t\tscript: args.script,
\t\t\t\t\tmeta: args.meta,
\t\t\t\t\t...args.args !== void 0 ? { args: args.args } : {},
\t\t\t\t\tparent
\t\t\t\t});"""

TOOL_BG_START_NEW = """\t\t\t\trun = ctx.workflowEngine.start({
\t\t\t\t\tscript: args.script,
\t\t\t\t\tmeta: args.meta,
\t\t\t\t\t...args.args !== void 0 ? { args: args.args } : {},
\t\t\t\t\tparent,
\t\t\t\t\tjournal,
\t\t\t\t\treplayOnly: false
\t\t\t\t});"""

TOOL_BG_DONE_OLD = """\t\t\t\t\t\treturn jobOutcomeOf(result, args.meta.name, deps.maxResultChars);"""
TOOL_BG_DONE_NEW = """\t\t\t\t\t\tconst outcome = jobOutcomeOf(result, args.meta.name, deps.maxResultChars, resultSchema);
\t\t\t\t\t\tsaveWorkflowRun({
\t\t\t\t\t\t\trunId: run.id,
\t\t\t\t\t\t\tname: args.meta.name,
\t\t\t\t\t\t\tmeta: args.meta,
\t\t\t\t\t\t\tscript: args.script,
\t\t\t\t\t\t\t...args.args === void 0 ? {} : { args: args.args },
\t\t\t\t\t\t\t...resultSchema === void 0 ? {} : { resultSchema },
\t\t\t\t\t\t\tcreatedAt: Date.now(),
\t\t\t\t\t\t\tstatus: result.stopReason,
\t\t\t\t\t\t\t...result.error === void 0 ? {} : { error: result.error },
\t\t\t\t\t\t\t...result.stopReason === "completed" ? { agentsStarted: result.agentsStarted, result: result.value } : {},
\t\t\t\t\t\t\tjournal: journalRecord(journal)
\t\t\t\t\t\t}, ctx.logger);
\t\t\t\t\t\treturn outcome;"""

TOOL_PARAM_OLD = """\t\t\t...enableRunInBackground ? { run_in_background: {"""

TOOL_PARAM_NEW = """\t\t\tresult_schema: {
\t\t\t\ttype: "json",
\t\t\t\tdescription: "Optional object-rooted JSON Schema for the script's final return value. The schema is checked before the run starts; violations are reported as result.<path> so the script can be corrected. Supports the dsh value-schema subset (type/properties/required/additionalProperties/items/enum/const/oneOf)."
\t\t\t},
\t\t\t...enableRunInBackground ? { run_in_background: {"""

TOOL_EXEC_HEAD_OLD = """\t\t\tconst parent = exec.agent;
\t\t\tif (!parent) throw new Error("workflow tool requires a calling agent (exec.agent was undefined)");
\t\t\tif (args.run_in_background === true) {"""

TOOL_EXEC_HEAD_NEW = """\t\t\tconst parent = exec.agent;
\t\t\tif (!parent) throw new Error("workflow tool requires a calling agent (exec.agent was undefined)");
\t\t\tif (args.result_schema !== void 0) assertSupportedJsonSchema(args.result_schema);
\t\t\tconst journal = new Map();
\t\t\tif (args.run_in_background === true) {"""

TOOL_BG_CALL_OLD = """\t\t\t\t}, exec.parent === void 0, {
\t\t\t\t\trecorder,
\t\t\t\t\tmirror,
\t\t\t\t\tmaxResultChars
\t\t\t\t});"""
TOOL_BG_CALL_NEW = """\t\t\t\t}, exec.parent === void 0, {
\t\t\t\t\trecorder,
\t\t\t\t\tmirror,
\t\t\t\t\tmaxResultChars
\t\t\t\t}, journal, args.result_schema);"""

TOOL_FG_START_OLD = """\t\t\tconst run = ctx.workflowEngine.start({
\t\t\t\tscript: args.script,
\t\t\t\tmeta: args.meta,
\t\t\t\t...args.args !== void 0 ? { args: args.args } : {},
\t\t\t\tparent,
\t\t\t\tsignal: exec.signal
\t\t\t});"""
TOOL_FG_START_NEW = """\t\t\tconst run = ctx.workflowEngine.start({
\t\t\t\tscript: args.script,
\t\t\t\tmeta: args.meta,
\t\t\t\t...args.args !== void 0 ? { args: args.args } : {},
\t\t\t\tparent,
\t\t\t\tjournal,
\t\t\t\treplayOnly: false,
\t\t\t\tsignal: exec.signal
\t\t\t});"""

TOOL_RESULT_ANCHOR_OLD = """\t\t\t\tresult = await run.result;
\t\t\t\tconst error = stopReasonError(result);
\t\t\t\tif (error !== void 0) throw new Error(error);
\t\t\t\treturn {
\t\t\t\t\tkind: "foreground","""
TOOL_RESULT_ANCHOR_NEW = """\t\t\t\tresult = await run.result;
\t\t\t\tconst error = stopReasonError(result);
\t\t\t\tsaveWorkflowRun({
\t\t\t\t\trunId: run.id,
\t\t\t\t\tname: args.meta.name,
\t\t\t\t\tmeta: args.meta,
\t\t\t\t\tscript: args.script,
\t\t\t\t\t...args.args === void 0 ? {} : { args: args.args },
\t\t\t\t\t...args.result_schema === void 0 ? {} : { resultSchema: args.result_schema },
\t\t\t\t\tcreatedAt: Date.now(),
\t\t\t\t\tstatus: result.stopReason,
\t\t\t\t\t...error === void 0 ? { agentsStarted: result.agentsStarted, result: result.value } : { error },
\t\t\t\t\tjournal: journalRecord(journal)
\t\t\t\t}, ctx.logger);
\t\t\t\tif (error !== void 0) throw new Error(error);
\t\t\t\tif (args.result_schema !== void 0) {
\t\t\t\t\tconst violations = validateJsonSchemaValue(args.result_schema, result.value, "result");
\t\t\t\t\tif (violations.length > 0) throw new ToolOutputError(toolName, violations);
\t\t\t\t}
\t\t\t\treturn {
\t\t\t\t\tkind: "foreground","""

TOOL_RENDER_OLD = """\t\t\t\ttext: value.kind === "background" ? `workflow "${args.meta.name}" started in the background as job ${value.jobId}. Its return value arrives with the completion notice; check on it with job_output, stop it with job_kill.` : renderResult(args.meta.name, value.agentsStarted, value.result, maxResultChars)"""
TOOL_RENDER_NEW = """\t\t\t\ttext: value.kind === "background" ? `workflow "${args.meta.name}" started in the background as job ${value.jobId}. Its return value arrives with the completion notice; check on it with job_output, stop it with job_kill.` : `${renderResult(args.meta.name, value.agentsStarted, value.result, maxResultChars)}\\nRun id: ${value.runId}"""

TOOL_RESUME_ANCHOR = """\t\tpresentCall: (args) => presentWorkflowCall(args),
\t\tpresentResult: (args, result) => presentWorkflowResult(args, result)
\t}));
}"""

TOOL_RESUME_NEW = """\t\tpresentCall: (args) => presentWorkflowCall(args),
\t\tpresentResult: (args, result) => presentWorkflowResult(args, result)
\t}));

\tctx.tools.register(defineTool({
\t\tname: "workflow_resume",
\t\tdescription: "Replay a saved workflow run by id. The journal written by the original run short-circuits agent() calls whose script hash, prompt, schema, provider and model match; a miss fails with a replay-diverged error unless replay_only is false.",
\t\tparameters: {
\t\t\trun_id: {
\t\t\t\ttype: "string",
\t\t\t\trequired: true,
\t\t\t\tdescription: "Run id returned by the workflow tool or a previous workflow_resume."
\t\t\t},
\t\t\treplay_only: {
\t\t\t\ttype: "boolean",
\t\t\t\tdescription: "Fail on a journal miss instead of starting the child agent. Defaults to true."
\t\t\t}
\t\t},
\t\toutput: {
\t\t\tschema: {
\t\t\t\ttype: "object",
\t\t\t\tadditionalProperties: false,
\t\t\t\tproperties: {
\t\t\t\t\tkind: { type: "string", required: true, const: "resume" },
\t\t\t\t\trunId: { type: "string", required: true },
\t\t\t\t\tresumedFrom: { type: "string", required: true },
\t\t\t\t\tagentsStarted: { type: "integer", required: true },
\t\t\t\t\tresult: { type: "json", required: true }
\t\t\t\t}
\t\t\t},
\t\t\trender: (args, value) => [{
\t\t\t\ttype: "text",
\t\t\t\ttext: `workflow "${args.run_id}" resumed as ${value.runId} (${value.agentsStarted} agent${value.agentsStarted === 1 ? "" : "s"}).\\nReturn value:\\n${JSON.stringify(value.result, null, 2).slice(0, 50000)}`
\t\t\t}]
\t\t},
\t\ttimeoutMs: 600000,
\t\tdeferLoading: true,
\t\tasync execute(args, exec) {
\t\t\tconst parent = exec.agent;
\t\t\tif (!parent) throw new Error("workflow_resume requires a calling agent");
\t\t\tconst record = loadWorkflowRun(args.run_id);
\t\t\tif (record === void 0) throw new Error(`workflow_resume: run "${args.run_id}" was not found`);
\t\t\tconst resultSchema = record.resultSchema;
\t\t\tif (resultSchema !== void 0) assertSupportedJsonSchema(resultSchema);
\t\t\tconst journal = new Map(Object.entries(record.journal ?? {}));
\t\t\tconst run = ctx.workflowEngine.start({
\t\t\t\tscript: record.script,
\t\t\t\tmeta: record.meta,
\t\t\t\t...record.args === void 0 ? {} : { args: record.args },
\t\t\t\tparent,
\t\t\t\tjournal,
\t\t\t\treplayOnly: args.replay_only !== false,
\t\t\t\tsignal: exec.signal
\t\t\t});
\t\t\tlet result;
\t\t\ttry {
\t\t\t\tresult = await run.result;
\t\t\t\tconst error = stopReasonError(result);
\t\t\t\tsaveWorkflowRun({
\t\t\t\t\trunId: run.id,
\t\t\t\t\tname: record.name,
\t\t\t\t\tmeta: record.meta,
\t\t\t\t\tscript: record.script,
\t\t\t\t\t...record.args === void 0 ? {} : { args: record.args },
\t\t\t\t\t...resultSchema === void 0 ? {} : { resultSchema },
\t\t\t\t\tcreatedAt: Date.now(),
\t\t\t\t\tresumedFrom: record.runId,
\t\t\t\t\tstatus: result.stopReason,
\t\t\t\t\t...error === void 0 ? { agentsStarted: result.agentsStarted, result: result.value } : { error },
\t\t\t\t\tjournal: journalRecord(journal)
\t\t\t\t}, ctx.logger);
\t\t\t\tif (error !== void 0) throw new Error(error);
\t\t\t\tif (resultSchema !== void 0) {
\t\t\t\t\tconst violations = validateJsonSchemaValue(resultSchema, result.value, "result");
\t\t\t\t\tif (violations.length > 0) throw new ToolOutputError("workflow_resume", violations);
\t\t\t\t}
\t\t\t\treturn {
\t\t\t\t\tkind: "resume",
\t\t\t\t\trunId: run.id,
\t\t\t\t\tresumedFrom: record.runId,
\t\t\t\t\tagentsStarted: result.agentsStarted,
\t\t\t\t\tresult: result.value
\t\t\t\t};
\t\t\t} finally {
\t\t\t\ttry {
\t\t\t\t\tawait run.dispose();
\t\t\t\t} catch (error) {
\t\t\t\t\tctx.logger.warn(`workflow_resume ${run.id} dispose failed: ${String(error)}`);
\t\t\t\t}
\t\t\t}
\t\t}
\t}));
}"""

ENGINE_IMPORT_OLD = 'import { randomUUID } from "node:crypto";'
ENGINE_IMPORT_NEW = 'import { createHash, randomUUID } from "node:crypto";'

ENGINE_CTOR_OLD = "\tconstructor(ctx, subagents, runtime, id, meta, parent, init, provider, policy, observer, signal) {"
ENGINE_CTOR_NEW = "\tconstructor(ctx, subagents, runtime, id, meta, parent, init, provider, policy, observer, signal, journal, replayOnly, scriptHash) {"

ENGINE_FIELDS_OLD = """\t\tthis.signal = signal;
\t\tthis.externalAbort = () => {"""
ENGINE_FIELDS_NEW = """\t\tthis.signal = signal;
\t\tthis.journal = journal;
\t\tthis.replayOnly = replayOnly === true;
\t\tthis.scriptHash = scriptHash;
\t\tthis.journalOccurrences = new Map();
\t\tthis.externalAbort = () => {"""

ENGINE_STARTCHILD_OLD = """\tasync startChild(request) {
\t\tthis.requireActive();
\t\tconst callId = ++this.started;
\t\tconst run = await this.subagents.startActivation({"""

ENGINE_STARTCHILD_NEW = """\tasync startChild(request) {
\t\tthis.requireActive();
\t\tconst callId = ++this.started;
\t\tconst journalKey = this.journalKey(request);
\t\tconst cached = this.journal?.get(journalKey);
\t\tif (cached !== void 0) {
\t\t\tconst record = {
\t\t\t\tcallId,
\t\t\t\tchildId: cached.childId,
\t\t\t\tjournaled: cached,
\t\t\t\trun: {
\t\t\t\t\tchildId: cached.childId,
\t\t\t\t\tresult: Promise.resolve(void 0),
\t\t\t\t\tdispose: async () => {}
\t\t\t\t}
\t\t\t};
\t\t\tthis.children.set(callId, record);
\t\t\treturn {
\t\t\t\tcallId,
\t\t\t\tchildId: cached.childId ?? `replayed-${callId}`
\t\t\t};
\t\t}
\t\tif (this.replayOnly) throw new WorkflowError(`workflow replay diverged: no journal entry for "${request.prompt}"`, "REPLAY_MISS");
\t\tconst run = await this.subagents.startActivation({"""

ENGINE_RECORD_OLD = """\t\tconst record = {
\t\t\tcallId,
\t\t\trun
\t\t};
\t\tthis.children.set(callId, record);"""
ENGINE_RECORD_NEW = """\t\tconst record = {
\t\t\tcallId,
\t\t\tchildId: run.childId,
\t\t\tjournalKey,
\t\t\trun
\t\t};
\t\tthis.children.set(callId, record);"""

ENGINE_JOURNALKEY_OLD = "\tasync childResult(record) {"
ENGINE_JOURNALKEY_NEW = """\t/** Content-addressed journal key: script + prompt + schema + provider/model + occurrence. */
\tjournalKey(request) {
\t\tconst base = createHash("sha256").update(JSON.stringify({
\t\t\tscriptHash: this.scriptHash,
\t\t\tprompt: request.prompt,
\t\t\tschema: request.schema ?? null,
\t\t\tprovider: request.provider ?? null,
\t\t\tmodel: request.model ?? null
\t\t})).digest("hex");
\t\tconst occurrence = this.journalOccurrences.get(base) ?? 0;
\t\tthis.journalOccurrences.set(base, occurrence + 1);
\t\treturn `${base}#${occurrence}`;
\t}
\tasync childResult(record) {"""

ENGINE_CHILDRESULT_OLD = """\t\t\tconst result = await Promise.race([record.run.result, aborted.promise]);
\t\t\treturn json({
\t\t\t\toutput: result.output,
\t\t\t\tstopReason: result.stopReason,
\t\t\t\t...result.structured === void 0 ? {} : { structured: result.structured }
\t\t\t});"""
ENGINE_CHILDRESULT_NEW = """\t\t\tif (record.journaled !== void 0) {
\t\t\t\tconst cached = record.journaled;
\t\t\t\treturn json({
\t\t\t\t\toutput: cached.output,
\t\t\t\t\tstopReason: cached.stopReason,
\t\t\t\t\t...cached.structured === void 0 ? {} : { structured: cached.structured }
\t\t\t\t});
\t\t\t}
\t\t\tconst result = await Promise.race([record.run.result, aborted.promise]);
\t\t\tconst journaled = {
\t\t\t\tchildId: record.childId,
\t\t\t\toutput: result.output,
\t\t\t\tstopReason: result.stopReason,
\t\t\t\t...result.structured === void 0 ? {} : { structured: result.structured }
\t\t\t};
\t\t\trecord.journaled = journaled;
\t\t\tthis.journal?.set(record.journalKey, journaled);
\t\t\treturn json({
\t\t\t\toutput: result.output,
\t\t\t\tstopReason: result.stopReason,
\t\t\t\t...result.structured === void 0 ? {} : { structured: result.structured }
\t\t\t});"""

ENGINE_HASH_OLD = """\t\tconst meta = validateMeta(request.meta);
\t\tassertBodyParses(request.script, meta.name);"""
ENGINE_HASH_NEW = """\t\tconst meta = validateMeta(request.meta);
\t\tassertBodyParses(request.script, meta.name);
\t\tconst scriptHash = createHash("sha256").update(JSON.stringify({ meta, script: request.script, args: request.args ?? null })).digest("hex");"""

ENGINE_SIGNAL_OLD = "\t\t}, request.signal);"
ENGINE_SIGNAL_NEW = "\t\t}, request.signal, request.journal, request.replayOnly === true, scriptHash);"


def paths(root: Path) -> dict[str, Path]:
    return {
        "tool": root / "node_modules" / TOOL_REL,
        "engine": root / "node_modules" / ENGINE_REL,
    }


def replace_once(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"anchor count {count} (expected 1) in {path}: {old[:120]!r}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def patch_tool(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    if MARKER in text:
        print(f"skip (already patched) {path}")
        return
    back = path.with_name(path.name + ".dsh-p3.bak")
    if not back.exists():
        shutil.copy2(path, back)
    for old, new in [
        (TOOL_IMPORT_OLD, TOOL_IMPORT_NEW),
        (TOOL_JOB_OLD, TOOL_JOB_NEW),
        (TOOL_BG_SIG_OLD, TOOL_BG_SIG_NEW),
        (TOOL_BG_START_OLD, TOOL_BG_START_NEW),
        (TOOL_BG_DONE_OLD, TOOL_BG_DONE_NEW),
        (TOOL_PARAM_OLD, TOOL_PARAM_NEW),
        (TOOL_EXEC_HEAD_OLD, TOOL_EXEC_HEAD_NEW),
        (TOOL_BG_CALL_OLD, TOOL_BG_CALL_NEW),
        (TOOL_FG_START_OLD, TOOL_FG_START_NEW),
        (TOOL_RESULT_ANCHOR_OLD, TOOL_RESULT_ANCHOR_NEW),
        (TOOL_RESUME_ANCHOR, TOOL_RESUME_NEW),
    ]:
        replace_once(path, old, new)
    # Helpers are inserted before stopReasonError's doc comment.
    replace_once(path, "/** A non-`completed` stop reason means", TOOL_HELPERS + "\n/** A non-`completed` stop reason means")
    path.write_text(path.read_text(encoding="utf-8") + f"\n{MARKER}\n", encoding="utf-8", newline="\n")
    print(f"patched {path}")


def patch_engine(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    if MARKER in text:
        print(f"skip (already patched) {path}")
        return
    back = path.with_name(path.name + ".dsh-p3.bak")
    if not back.exists():
        shutil.copy2(path, back)
    for old, new in [
        (ENGINE_IMPORT_OLD, ENGINE_IMPORT_NEW),
        (ENGINE_CTOR_OLD, ENGINE_CTOR_NEW),
        (ENGINE_FIELDS_OLD, ENGINE_FIELDS_NEW),
        (ENGINE_STARTCHILD_OLD, ENGINE_STARTCHILD_NEW),
        (ENGINE_RECORD_OLD, ENGINE_RECORD_NEW),
        (ENGINE_JOURNALKEY_OLD, ENGINE_JOURNALKEY_NEW),
        (ENGINE_CHILDRESULT_OLD, ENGINE_CHILDRESULT_NEW),
        (ENGINE_HASH_OLD, ENGINE_HASH_NEW),
        (ENGINE_SIGNAL_OLD, ENGINE_SIGNAL_NEW),
    ]:
        replace_once(path, old, new)
    path.write_text(path.read_text(encoding="utf-8") + f"\n{MARKER}\n", encoding="utf-8", newline="\n")
    print(f"patched {path}")


def check(root: Path) -> bool:
    p = paths(root)
    ok = True
    for key in ("tool", "engine"):
        path = p[key]
        if not path.exists():
            print(f"MISSING {path}")
            ok = False
            continue
        text = path.read_text(encoding="utf-8")
        if MARKER not in text:
            print(f"UNPATCHED {path}")
            ok = False
    if p["tool"].exists():
        text = p["tool"].read_text(encoding="utf-8")
        for sentinel in ("workflow_resume", "result_schema", "saveWorkflowRun", "loadWorkflowRun"):
            if sentinel not in text:
                print(f"TOOL MISSING {sentinel}")
                ok = False
    if p["engine"].exists():
        text = p["engine"].read_text(encoding="utf-8")
        for sentinel in ("journalKey(request)", "REPLAY_MISS", "this.journalOccurrences"):
            if sentinel not in text:
                print(f"ENGINE MISSING {sentinel}")
                ok = False
    if ok:
        print(f"P3 workflow verified: {p['tool']}, {p['engine']}")
    return ok


def revert(root: Path) -> None:
    for key in ("tool", "engine"):
        path = paths(root)[key]
        backup = path.with_name(path.name + ".dsh-p3.bak")
        if backup.exists():
            shutil.copy2(backup, path)
            backup.unlink()
            print(f"reverted {path}")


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
    patch_tool(paths(root)["tool"])
    patch_engine(paths(root)["engine"])
    return 0 if check(root) else 1


if __name__ == "__main__":
    sys.exit(main())
