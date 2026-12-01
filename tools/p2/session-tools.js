/* dsh-mobile-session-tools */
/**
 * Local DSH Mobile P2: model-facing session orchestration.
 *
 * The seven tools let one agent list/read its workspace sessions, create or
 * fork a session, queue or steer a user message into another session, wait for
 * one or more sessions to settle, and interrupt a live turn. They are declared
 * `deferLoading: true` so P1 keeps them out of the resident request until
 * `tool_search` loads them.
 *
 * Authorization copies the conservative rule used by `dsh-tool-session-query`:
 * a target session is visible only when its header cwd is exactly the caller
 * session's cwd. SessionController itself performs no workspace check.
 */
import { randomUUID } from "node:crypto";
import { brandString } from "@deepseek-ai/dsh-brand";
import { defineTool } from "./index.js";

const name = "session-tools";
const inject = ["tools", "agents", "sessionController", "sessionQuery"];

const MAX_TEXT = 4000;
const MAX_SESSIONS = 100;

function callerOf(exec) {
	const agent = exec.agent;
	if (agent === undefined) throw new Error("session tools require an agent-bound caller");
	const cwd = agent.session.header.cwd;
	if (cwd === undefined) throw new Error("the caller session has no cwd; session orchestration is unavailable");
	return { agent, cwd };
}

async function authorize(ctx, cwd, sessionId) {
	const rows = await ctx.sessionQuery.filterSessions([
		{ kind: "id", values: [sessionId] },
		{ kind: "cwd", values: [cwd] }
	]);
	if (rows.length !== 1) throw new Error(`session "${sessionId}" is outside the caller workspace`);
}

function textOfContent(content) {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	return content.filter((block) => block?.type === "text" && typeof block.text === "string").map((block) => block.text).join("\n");
}

function messageText(event) {
	const data = event?.data ?? {};
	const message = data.message ?? data;
	return textOfContent(message?.content ?? data.content);
}

function latestAssistant(records) {
	for (const record of records ?? []) {
		const event = record?.type === "event" ? record.event : record;
		if (event?.type === "assistant/message") {
			const text = messageText(event);
			if (text.length > 0) return text.slice(0, MAX_TEXT);
		}
	}
	return null;
}

function contextFor(exec) {
	let cancelled = false;
	const signal = exec.signal;
	return {
		signal,
		get cancelled() { return cancelled || signal?.aborted === true; },
		cancel() { cancelled = true; }
	};
}

async function createSession(ctx, args, exec, cwd) {
	const created = await ctx.sessionController.create({
		cwd,
		...(args.agent_preset === undefined ? {} : { agentPreset: args.agent_preset })
	});
	const sessionId = created.sessionId;
	await authorize(ctx, cwd, sessionId);
	if (args.provider !== undefined && args.model !== undefined) {
		await ctx.sessionController.selectModel({
			sessionId,
			provider: args.provider,
			model: args.model,
			...(args.reasoning_effort === undefined ? {} : { reasoningEffort: args.reasoning_effort })
		});
	}
	return sessionId;
}

async function deliver(ctx, args, exec, sessionId, mode) {
	if (args.interrupt === true) {
		ctx.sessionController.cancel({ sessionId });
	}
	const receipt = await ctx.sessionController.prompt({
		requestId: brandString(randomUUID()),
		sessionId,
		mode,
		content: [{ type: "text", text: args.message }]
	}, exec.signal);
	return receipt.accepted === true;
}

async function waitOne(ctx, sessionId, timeoutMs, signal) {
	try {
		return await ctx.sessionController.wait({
			sessionId,
			timeoutMs,
			afterSeq: -1,
			maxMessages: 30
		}, signal);
	} catch (error) {
		if (error?.code === "session/wait-timeout") return { reason: "timeout" };
		throw error;
	}
}

function hasPendingInput(value) {
	if (value === undefined || value === null || value === false) return false;
	if (value === true) return true;
	if (typeof value === "object") return Object.keys(value).length > 0;
	return false;
}

function waitSummary(sessionId, waited) {
	const state = waited.state ?? {};
	return {
		sessionId,
		reason: waited.reason ?? "unknown",
		running: state.running === true,
		pendingInput: hasPendingInput(state.pendingInput),
		queued: Array.isArray(state.queue) ? state.queue.length : 0,
		latestAssistant: latestAssistant(waited.output?.records)
	};
}

const MESSAGE_PARAMETERS = {
	message: { type: "string", required: true, description: "User message text." },
	mode: { type: "string", enum: ["queue", "steer"], description: "queue = next turn; steer = next step of the running turn. Defaults to queue." }
};

function apply(ctx) {
	ctx.tools.register(defineTool({
		name: "session_list",
		description: "List sessions in the caller workspace with id, title, running state, availability, activity time and output-token total. Use before choosing a session to read, send to, wait on or interrupt.",
		parameters: {
			limit: { type: "integer", description: `Maximum rows to return (1-${MAX_SESSIONS}). Defaults to 25.` },
			include_titles: { type: "boolean", description: "Read each session title. Defaults to true." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => true,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			const limit = Math.max(1, Math.min(Number(args.limit ?? 25) || 25, MAX_SESSIONS));
			const listed = await ctx.sessionController.list({}, exec.signal);
			const rows = listed.items.filter((row) => row.cwd === cwd).slice(0, limit);
			const sessions = [];
			for (const row of rows) {
				const title = args.include_titles === false ? null : (await ctx.sessionQuery.readTitle(row.sessionId, exec.signal))?.title ?? null;
				sessions.push({
					sessionId: row.sessionId,
					title,
					running: row.running === true,
					agentAvailable: row.agentAvailable === true,
					blank: row.blank === true,
					cwd: row.cwd ?? null,
					updatedAt: row.updatedAt ?? null,
					outputTokens: row.projections?.values?.tokenUsage?.totals?.outputTokens ?? 0
				});
			}
			return JSON.stringify({ sessions });
		}
	}));

	ctx.tools.register(defineTool({
		name: "session_read",
		description: "Read recent user/assistant messages from one session in the caller workspace without executing or activating it. Use after session_list or session_wait to inspect another session's progress.",
		parameters: {
			session_id: { type: "string", required: true, description: "Target session id." },
			max_messages: { type: "integer", description: "Maximum recent user/assistant messages (1-50). Defaults to 10." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => true,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			await authorize(ctx, cwd, args.session_id);
			const max = Math.max(1, Math.min(Number(args.max_messages ?? 10) || 10, 50));
			const page = await ctx.sessionController.events({
				address: { kind: "session", sessionId: args.session_id },
				maxMessages: max
			}, exec.signal);
			const messages = [];
			for (const record of page.records ?? []) {
				const event = record?.type === "event" ? record.event : record;
				if (event?.type !== "user/message" && event?.type !== "assistant/message") continue;
				messages.push({
					role: event.type === "user/message" ? "user" : "assistant",
					text: messageText(event).slice(0, MAX_TEXT)
				});
			}
			return JSON.stringify({ sessionId: args.session_id, messages });
		}
	}));

	ctx.tools.register(defineTool({
		name: "session_create",
		description: "Create a new root session in the caller workspace and optionally queue its first user message. Returns immediately with the new session id; use session_wait/session_read to follow its progress. The session inherits the deployment default model unless provider+model are given.",
		parameters: {
			message: { type: "string", description: "Optional first user message. Omit to create an idle session." },
			agent_preset: { type: "string", description: "Optional agent preset id." },
			provider: { type: "string", description: "Optional model provider; requires model." },
			model: { type: "string", description: "Optional model id; requires provider." },
			reasoning_effort: { type: "string", description: "Optional reasoning effort for the selected model." },
			interrupt: { type: "boolean", description: "Interrupt the new session's running turn before the message. Rarely useful." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => false,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			const sessionId = await createSession(ctx, args, exec, cwd);
			let accepted = false;
			if (typeof args.message === "string" && args.message.trim().length > 0) {
				accepted = await deliver(ctx, { ...args, message: args.message, interrupt: args.interrupt === true }, exec, sessionId, "queue");
			}
			return JSON.stringify({ sessionId, accepted, cwd });
		}
	}));

	ctx.tools.register(defineTool({
		name: "session_fork",
		description: "Fork a session in the caller workspace at an inclusive event sequence (or the latest completed turn), optionally queueing a message into the child. Returns the child session id.",
		parameters: {
			source_session_id: { type: "string", required: true, description: "Session to fork." },
			at_seq: { type: "integer", description: "Inclusive source event seq. Omit for the latest completed turn." },
			message: { type: "string", description: "Optional user message for the child." },
			provider: { type: "string", description: "Optional provider for the child; requires model." },
			model: { type: "string", description: "Optional model for the child; requires provider." },
			reasoning_effort: { type: "string", description: "Optional reasoning effort for the selected model." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => false,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			await authorize(ctx, cwd, args.source_session_id);
			const forked = await ctx.sessionController.fork({
				sessionId: args.source_session_id,
				...(args.at_seq === undefined ? {} : { atSeq: args.at_seq })
			});
			const sessionId = forked.sessionId;
			await authorize(ctx, cwd, sessionId);
			if (args.provider !== undefined && args.model !== undefined) {
				await ctx.sessionController.selectModel({
					sessionId,
					provider: args.provider,
					model: args.model,
					...(args.reasoning_effort === undefined ? {} : { reasoningEffort: args.reasoning_effort })
				});
			}
			let accepted = false;
			if (typeof args.message === "string" && args.message.trim().length > 0) {
				accepted = await deliver(ctx, { ...args, message: args.message, interrupt: false }, exec, sessionId, "queue");
			}
			return JSON.stringify({ sessionId, sourceSessionId: args.source_session_id, accepted });
		}
	}));

	ctx.tools.register(defineTool({
		name: "session_send",
		description: "Queue or steer a user message into an existing session in the caller workspace. queue delivers at the next turn; steer interrupts the running turn at its next step. Returns immediately unless the target rejects the message.",
		parameters: {
			session_id: { type: "string", required: true, description: "Target session id." },
			...MESSAGE_PARAMETERS,
			interrupt: { type: "boolean", description: "Cancel the target's current turn before delivering. Defaults to false." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => false,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			await authorize(ctx, cwd, args.session_id);
			const mode = args.mode === "steer" ? "steer" : "queue";
			const accepted = await deliver(ctx, args, exec, args.session_id, mode);
			return JSON.stringify({ sessionId: args.session_id, accepted, mode });
		}
	}));

	ctx.tools.register(defineTool({
		name: "session_wait",
		description: "Wait for one or more sessions in the caller workspace to become idle or need input. Returns each session's state and latest assistant text. When only waiting remains, end the turn instead of sleeping or polling.",
		parameters: {
			session_ids: {
				type: "array",
				required: true,
				description: "Session ids to wait for (1-10).",
				items: { type: "string" }
			},
			mode: { type: "string", enum: ["any", "all"], description: "any = first settled; all = every session. Defaults to all." },
			timeout_ms: { type: "integer", description: "Total wait budget (1000-300000). Defaults to 30000." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => false,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			const ids = [...new Set((args.session_ids ?? []).filter((id) => typeof id === "string" && id.length > 0))].slice(0, 10);
			if (ids.length === 0) throw new Error("session_wait requires at least one session id");
			for (const id of ids) await authorize(ctx, cwd, id);
			const budget = Math.max(1000, Math.min(Number(args.timeout_ms ?? 30000) || 30000, 300000));
			const deadline = Date.now() + budget;
			const mode = args.mode === "any" ? "any" : "all";
			const sessions = [];
			let timedOut = false;
			for (const id of ids) {
				const remaining = Math.max(1, deadline - Date.now());
				const waited = await waitOne(ctx, id, remaining, exec.signal);
				const summary = waitSummary(id, waited);
				sessions.push(summary);
				if (summary.reason === "timeout") timedOut = true;
				if (mode === "any" && summary.reason !== "timeout") break;
				if (Date.now() >= deadline) { timedOut = true; break; }
			}
			return JSON.stringify({ sessions, timedOut, mode });
		}
	}));

	ctx.tools.register(defineTool({
		name: "session_interrupt",
		description: "Cancel the current turn of a live session in the caller workspace. History and already-streamed text are kept; pending input stays queued. Only live sessions can be interrupted.",
		parameters: {
			session_id: { type: "string", required: true, description: "Target session id." }
		},
		output: {
			schema: { type: "string" },
			render: (_args, value) => [{ type: "text", text: value }]
		},
		isConcurrencySafe: () => false,
		deferLoading: true,
		async execute(args, exec) {
			const { cwd } = callerOf(exec);
			await authorize(ctx, cwd, args.session_id);
			const result = ctx.sessionController.cancel({ sessionId: args.session_id });
			return JSON.stringify({ sessionId: args.session_id, accepted: result?.accepted === true });
		}
	}));
}

export { apply, inject, name };
