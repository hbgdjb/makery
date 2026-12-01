#!/usr/bin/env node
/**
 * Deterministic OpenAI-compatible mock for the P2 session-orchestration E2E.
 *
 * Parent prompt "parent task" drives:
 *   session_list -> session_create(child) -> session_wait(child)
 *   -> session_read(child) -> final "SESSION-E2E-OK"
 * The child prompt "CHILD-TASK-ONLY" gets a plain "CHILD-OK" answer.
 *
 * Usage: node tools/p2/mock-session-server.cjs [port]
 */
const http = require("node:http");
const PORT = Number(process.argv[2] || 18081);
const MODEL = "mock-session";

function chunk(payload) { return `data: ${JSON.stringify(payload)}\n\n`; }
function base(finish, delta) {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta, finish_reason: finish }]
  };
}
function toolChunk(id, name, args) {
  return base(null, {
    role: "assistant",
    tool_calls: [{ index: 0, id, type: "function", function: { name, arguments: JSON.stringify(args) } }]
  });
}
function textChunk(text) { return base(null, { content: text }); }
function stopChunk() {
  return { ...base("stop", {}), usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 } };
}

function outcomes(messages) {
  const list = [];
  for (const message of messages ?? []) {
    if (message?.role === "tool") list.push(message.tool_call_id ?? message.name ?? "tool");
    if (Array.isArray(message?.content)) {
      for (const block of message.content) {
        if (block?.type === "tool-result" || block?.type === "tool_result") {
          list.push(block.toolCallId ?? block.tool_call_id ?? block.name ?? "tool");
        }
      }
    }
  }
  return list;
}

function lastUserText(messages) {
  for (let i = (messages ?? []).length - 1; i >= 0; i--) {
    const message = messages[i];
    if (message?.role !== "user") continue;
    if (typeof message.content === "string") return message.content;
    if (Array.isArray(message.content)) return message.content.filter((b) => b?.type === "text").map((b) => b.text).join("\n");
  }
  return "";
}

function lastSessionId(messages) {
  const text = JSON.stringify(messages ?? []);
  const matches = [...text.matchAll(/session-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g)];
  return matches.length === 0 ? "" : matches[matches.length - 1][0];
}

function seesChildPrompt(messages) {
  for (const message of messages ?? []) {
    if (message?.role !== "user") continue;
    const text = typeof message.content === "string"
      ? message.content
      : Array.isArray(message.content)
        ? message.content.filter((b) => b?.type === "text").map((b) => b.text).join("\n")
        : "";
    if (text.includes("CHILD-TASK-ONLY")) return true;
  }
  return false;
}

function plan(messages) {
  const seen = outcomes(messages);
  if (seen.length === 0 && seesChildPrompt(messages)) {
    return { child: true };
  }
  const childId = lastSessionId(messages);
  if (seen.length === 0) {
    return {
      name: "tool_search",
      args: { query: "select:session_list,session_create,session_wait,session_read" }
    };
  }
  if (seen.length === 1) return { name: "tool_call", args: { name: "session_list", input: {} } };
  if (seen.length === 2) return { name: "tool_call", args: { name: "session_create", input: { message: "CHILD-TASK-ONLY" } } };
  if (seen.length === 3) return { name: "tool_call", args: { name: "session_wait", input: { session_ids: [childId], timeout_ms: 20000 } } };
  if (seen.length === 4) return { name: "tool_call", args: { name: "session_read", input: { session_id: childId, max_messages: 5 } } };
  return { final: "SESSION-E2E-OK" };
}

const server = http.createServer((req, res) => {
  if (req.method === "GET" && req.url === "/v1/models") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ object: "list", data: [{ id: MODEL, object: "model", owned_by: "mock" }] }));
    return;
  }
  if (req.method !== "POST" || !req.url?.includes("/chat/completions")) {
    res.writeHead(404, { "content-type": "application/json" });
    res.end(JSON.stringify({ error: { message: "not found" } }));
    return;
  }
  let body = "";
  req.on("data", (part) => { body += part; });
  req.on("end", () => {
    let parsed = {};
    try { parsed = JSON.parse(body || "{}"); } catch { /* keep empty */ }
    const step = (parsed.tools ?? []).length === 0
      ? { final: "Session Title" }
      : plan(parsed.messages);
    console.log(`[mock-session] tools=${(parsed.tools ?? []).length} outcomes=${outcomes(parsed.messages).length} plan=${JSON.stringify(step).slice(0, 120)}`);

    const stream = parsed.stream !== false;
    if (!stream) {
      const message = step.child
        ? { role: "assistant", content: "CHILD-OK" }
        : step.final !== undefined
          ? { role: "assistant", content: step.final }
          : { role: "assistant", content: null, tool_calls: [{ id: `call_${step.name}`, type: "function", function: { name: step.name, arguments: JSON.stringify(step.args) } }] };
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "chatcmpl-mock", object: "chat.completion", created: 0, model: MODEL, choices: [{ index: 0, message, finish_reason: step.name ? "tool_calls" : "stop" }], usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 } }));
      return;
    }

    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
    if (step.child) {
      res.write(chunk(textChunk("CHILD-OK")));
      res.write(chunk(stopChunk()));
    } else if (step.final !== undefined) {
      res.write(chunk(textChunk(step.final)));
      res.write(chunk(stopChunk()));
    } else {
      res.write(chunk(toolChunk(`call_${step.name}`, step.name, step.args)));
      res.write(chunk(base("tool_calls", {})));
    }
    res.write("data: [DONE]\n\n");
    res.end();
  });
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`mock session server on http://0.0.0.0:${PORT}/v1 (model ${MODEL})`);
});
