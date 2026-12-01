#!/usr/bin/env node
/**
 * Unit test for the P2 session-orchestration plugin against mocked services.
 * Usage (Node >= 24, from the repo):
 *   node tools/p2/test_session_tools.mjs
 */
import { apply } from "../../../dsh-runtime-build/runtime/dsh/node_modules/@deepseek-ai/dsh-tools/lib/session-tools.js";

const cwd = "/work";
const rows = [
  { sessionId: "s1", cwd, running: false, agentAvailable: true, updatedAt: 10, projections: { values: { tokenUsage: { totals: { outputTokens: 7 } } } } },
  { sessionId: "s2", cwd: "/other", running: false, agentAvailable: true, updatedAt: 11, projections: { values: {} } },
  { sessionId: "s3", cwd, running: false, agentAvailable: false, updatedAt: 12, projections: { values: {} } },
  { sessionId: "s4", cwd, running: false, agentAvailable: false, updatedAt: 13, projections: { values: {} } }
];

const registered = [];
const calls = [];
const ctx = {
  tools: {
    register(definition) {
      registered.push(definition);
      return () => undefined;
    }
  },
  sessionController: {
    async list() { return { items: rows }; },
    async events() {
      return {
        records: [
          { type: "event", event: { type: "user/message", data: { message: { content: [{ type: "text", text: "hello" }] } } } },
          { type: "event", event: { type: "assistant/message", data: { message: { content: [{ type: "text", text: "hi" }] } } } }
        ]
      };
    },
    async create(request) { calls.push(["create", request]); return { sessionId: "s3" }; },
    async selectModel(request) { calls.push(["selectModel", request]); return {}; },
    async prompt(request) { calls.push(["prompt", request]); return { accepted: true }; },
    async fork(request) { calls.push(["fork", request]); return { sessionId: "s4" }; },
    async wait(request) {
      calls.push(["wait", request]);
      return {
        reason: "idle",
        state: { running: false, pendingInput: null, queue: [] },
        output: { records: [{ type: "event", event: { type: "assistant/message", data: { message: { content: [{ type: "text", text: "done" }] } } } }] }
      };
    },
    cancel(request) { calls.push(["cancel", request]); return { accepted: true }; }
  },
  sessionQuery: {
    async readTitle(sessionId) { return { title: `T-${sessionId}` }; },
    async filterSessions(filters) {
      const id = filters.find((filter) => filter.kind === "id")?.values?.[0];
      const wanted = filters.find((filter) => filter.kind === "cwd")?.values?.[0];
      return rows.filter((row) => row.sessionId === id && row.cwd === wanted);
    }
  }
};

apply(ctx);

const tool = (name) => {
  const found = registered.find((definition) => definition.name === name);
  if (!found) throw new Error(`missing tool ${name}`);
  if (found.deferLoading !== true) throw new Error(`${name} is not deferred`);
  return found;
};
const exec = { agent: { session: { header: { cwd } } }, signal: new AbortController().signal };

const listed = JSON.parse(await tool("session_list").execute({}, exec));
if (listed.sessions.length !== 3 || listed.sessions.some((row) => row.cwd !== cwd)) throw new Error(`bad list: ${JSON.stringify(listed)}`);
if (listed.sessions[0].title !== "T-s1" || listed.sessions[0].outputTokens !== 7) throw new Error("list title/tokens wrong");

const read = JSON.parse(await tool("session_read").execute({ session_id: "s1" }, exec));
if (read.messages.length !== 2 || read.messages[1].text !== "hi") throw new Error(`bad read: ${JSON.stringify(read)}`);

let blocked = false;
try { await tool("session_read").execute({ session_id: "s2" }, exec); } catch (error) { blocked = String(error.message).includes("outside the caller workspace"); }
if (!blocked) throw new Error("foreign cwd should be rejected");

const created = JSON.parse(await tool("session_create").execute({ message: "child task", provider: "local", model: "mock" }, exec));
if (created.sessionId !== "s3" || created.accepted !== true) throw new Error(`bad create: ${JSON.stringify(created)}`);
if (!calls.some(([kind, request]) => kind === "prompt" && request.mode === "queue" && request.sessionId === "s3")) throw new Error("create did not queue message");
if (!calls.some(([kind]) => kind === "selectModel")) throw new Error("create did not select model");

const forked = JSON.parse(await tool("session_fork").execute({ source_session_id: "s1", message: "fork task" }, exec));
if (forked.sessionId !== "s4") throw new Error("fork child wrong");
if (!calls.some(([kind, request]) => kind === "fork" && request.sessionId === "s1")) throw new Error("fork not called");

const sent = JSON.parse(await tool("session_send").execute({ session_id: "s1", message: "steer", mode: "steer" }, exec));
if (sent.mode !== "steer") throw new Error("send mode wrong");
if (!calls.some(([kind, request]) => kind === "prompt" && request.mode === "steer")) throw new Error("steer prompt not sent");

const waited = JSON.parse(await tool("session_wait").execute({ session_ids: ["s1"], timeout_ms: 5000 }, exec));
if (waited.sessions[0].latestAssistant !== "done" || waited.timedOut !== false) throw new Error(`bad wait: ${JSON.stringify(waited)}`);

const stopped = JSON.parse(await tool("session_interrupt").execute({ session_id: "s1" }, exec));
if (stopped.accepted !== true) throw new Error("interrupt not accepted");

console.log("P2 session-tools unit test OK");
