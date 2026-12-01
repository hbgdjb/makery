/* dsh-mobile-deferred-tools */
/**
 * Local DSH Mobile P1: model-driven schema loading for low-frequency tools.
 *
 * The registry marks a configured name set with `deferLoading: true`; the
 * OpenAI-compatible adapters drop those schemas from the request, so the model
 * only sees names in this prompt section plus the two resident tools below.
 * `tool_search` returns the full definition text, and `tool_call` executes the
 * named tool through the ordinary tool pipeline (approval, guards, timeouts,
 * sandbox escalation all still apply to the nested call).
 *
 * This is the local-mode equivalent of ZCode's LocalToolSearch +
 * DeferredToolCall pair. It intentionally does not change any tool's execute
 * body; it only hides/loads schemas and forwards the nested result.
 */
import { defineTool } from "./index.js";

const name = "deferred-tools";
const inject = ["tools", "systemPrompt"];

const SEARCH_TOOL = "tool_search";
const CALL_TOOL = "tool_call";
const SECTION_ORDER = 3050;
const DEFAULT_RESULTS = 5;
const MAX_RESULTS = 10;
const MAX_RENDER_CHARS = 24000;

function isDeferred(definition) {
	return definition?.deferLoading === true;
}

function deferredDefinitions(tools, scope) {
	return tools.definitions(scope).filter(isDeferred);
}

function definitionText(definition) {
	return JSON.stringify({
		name: definition.name,
		description: definition.description ?? "",
		parameters: definition.parameters ?? { type: "object", additionalProperties: true }
	});
}

function selectDefinitions(definitions, query, limit) {
	const raw = String(query ?? "").trim();
	const select = /^select\s*:\s*(.*)$/i.exec(raw);
	if (select !== null) {
		const names = select[1].split(/[,\s]+/u).filter(Boolean);
		return definitions.filter((definition) => names.includes(definition.name)).slice(0, limit);
	}
	const terms = raw.toLowerCase().split(/\s+/u).filter(Boolean);
	if (terms.length === 0) return definitions.slice(0, limit);
	const scored = definitions.map((definition) => {
		const toolName = definition.name.toLowerCase();
		const description = String(definition.description ?? "").toLowerCase();
		let score = 0;
		for (const term of terms) {
			if (toolName === term) score += 12;
			else if (toolName.includes(term)) score += 6;
			if (description.includes(term)) score += 2;
		}
		return { definition, score };
	}).filter((entry) => entry.score > 0);
	scored.sort((a, b) => b.score - a.score || a.definition.name.localeCompare(b.definition.name));
	return scored.slice(0, limit).map((entry) => entry.definition);
}

function renderDefinitions(definitions) {
	const header = definitions.length === 0 ? "No deferred tool matched this query." : `Loaded ${definitions.length} deferred tool definition${definitions.length === 1 ? "" : "s"}. Call one with tool_call {name, input}.`;
	const lines = [header];
	for (const definition of definitions) lines.push(`<function>${definitionText(definition)}</function>`);
	let text = lines.join("\n");
	if (text.length > MAX_RENDER_CHARS) text = `${text.slice(0, MAX_RENDER_CHARS)}\n[… truncated: refine the query for fewer tools]`;
	return text;
}

function joinResultContent(result) {
	const blocks = result?.content ?? [];
	const parts = [];
	for (const block of blocks) {
		if (block?.type === "text" && typeof block.text === "string") parts.push(block.text);
		else parts.push(JSON.stringify(block));
	}
	return parts.join("\n");
}

/**
 * Register the search/load tools and the prompt section that lists deferred
 * names. Every name list is resolved at assembly/execute time, so tools that
 * appear or disappear later (plugins, MCP, presets) stay accurate.
 * @param ctx - plugin context providing `tools` and `systemPrompt`.
 */
function apply(ctx) {
	ctx.tools.register(defineTool({
		name: SEARCH_TOOL,
		description: "Load the full schema of one or more deferred tools. Only names are visible until this call; after it, invoke the tool through tool_call with { name, input }. Query forms: \"select:<name>[,<name>...]\" for exact selection, or space-separated keywords matched against tool names and descriptions. Use this only when the task needs a deferred capability; resident tools are called directly.",
		parameters: {
			query: {
				type: "string",
				required: true,
				description: "Exact selection (select:tool_name) or keywords describing the capability."
			},
			max_results: {
				type: "number",
				description: `Maximum definitions to return. Defaults to ${DEFAULT_RESULTS}; capped at ${MAX_RESULTS}.`
			}
		},
		output: {
			schema: {
				type: "object",
				additionalProperties: false,
				properties: {
					text: { type: "string", required: true },
					count: { type: "integer", required: true },
					names: { type: "array", required: true, items: { type: "string" } }
				}
			},
			render: (_args, value) => [{ type: "text", text: value.text }]
		},
		isConcurrencySafe: () => true,
		execute(args, exec) {
			const definitions = deferredDefinitions(ctx.tools, exec.agent);
			const requested = Number(args.max_results ?? DEFAULT_RESULTS);
			const limit = Math.max(1, Math.min(Number.isFinite(requested) ? Math.floor(requested) : DEFAULT_RESULTS, MAX_RESULTS));
			const selected = selectDefinitions(definitions, args.query, limit);
			return {
				text: renderDefinitions(selected),
				count: selected.length,
				names: selected.map((definition) => definition.name)
			};
		}
	}));

	ctx.tools.register(defineTool({
		name: CALL_TOOL,
		description: "Execute one deferred tool after tool_search has loaded its definition. Pass the exact tool name and an input object matching that definition's parameters. The nested call runs through the normal tool pipeline (permissions, approvals, guards, timeouts), and its text result is returned here. Only deferred tools may be invoked through this tool; call resident tools directly.",
		parameters: {
			name: {
				type: "string",
				required: true,
				description: "Exact deferred tool name returned by tool_search."
			},
			input: {
				type: "json",
				required: true,
				description: "Input object matching the deferred tool's parameters schema. Pass {} when it takes no arguments."
			}
		},
		output: {
			schema: {
				type: "object",
				additionalProperties: false,
				properties: {
					text: { type: "string", required: true }
				}
			},
			render: (_args, value) => [{ type: "text", text: value.text }]
		},
		isConcurrencySafe: () => false,
		timeoutMs: 600000,
		async execute(args, exec) {
			const definitions = deferredDefinitions(ctx.tools, exec.agent);
			const target = definitions.find((definition) => definition.name === args.name);
			if (target === undefined) throw new Error(`tool_call: "${args.name}" is not a deferred tool in this session; resident tools must be called directly, and deferred tools must be loaded with tool_search first.`);
			if (exec.agent === undefined) throw new Error("tool_call requires an owning agent session");
			const batch = await ctx.tools.execute({
				calls: [{
					id: `deferred_${exec.callId ?? Date.now()}_${target.name}`,
					name: target.name,
					arguments: JSON.stringify(args.input ?? {})
				}],
				agent: exec.agent,
				signal: exec.signal
			});
			for (const context of batch.additionalContexts ?? []) {
				if (typeof exec.deferContext === "function") exec.deferContext(context);
			}
			if (batch.concluded === true && typeof exec.concludeTurn === "function") exec.concludeTurn();
			const result = batch.results?.[0]?.result;
			/* v8 ignore next -- a one-call batch always settles one result */
			if (result === undefined) throw new Error(`tool_call: "${target.name}" produced no result`);
			const text = joinResultContent(result);
			if (result.isError === true) throw new Error(`tool_call: "${target.name}" failed: ${text}`);
			return { text };
		}
	}));

	ctx.systemPrompt.section({
		name: "tool:deferred",
		order: SECTION_ORDER,
		text: ({ scope }) => {
			const definitions = deferredDefinitions(ctx.tools, scope);
			if (definitions.length === 0) return "";
			return [
				"Deferred tools are registered but their schemas are not loaded. Use tool_search ({\"query\":\"select:<name>\"} or keywords) to load a definition, then invoke it through tool_call ({\"name\":<name>, \"input\":{...}}). Do not call a deferred tool directly.",
				`Deferred: ${definitions.map((definition) => definition.name).join(", ")}`
			].join("\n");
		}
	});
}

export { apply, inject, name };
