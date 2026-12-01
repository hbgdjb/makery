#!/usr/bin/env node
/**
 * Deterministic OpenAI mock covering session_fork and session_send.
 *
 * Parent prompts select the scenario:
 *   "fork test" -> tool_search, session_create(CHILD), session_wait,
 *                  session_fork(child, FORK-TASK-ONLY), session_wait -> FORK-E2E-OK
 *   "send test" -> tool_search, session_create(CHILD), session_wait,
 *                  session_send(SEND-TASK-ONLY), session_wait, session_read
 *                  -> SEND-E2E-OK
 * Child sessions answer their own keyword prompt with CHILD-OK / FORK-OK /
 * SEND-OK.
 *
 * Usage: node tools/p2/mock-session-modes.cjs [port]
 */
const http = require("node:http");
const PORT = Number(process.argv[2] || 18082);
const MODEL = "mock-session";

function chunk(payload) { return `data: ${JSON.stringify(payload)}\n\n`; }
function frame(finish, delta) {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta, finish_reason: finish }]
  };
}
function toolFrame(name, args) {
  return frame(null, {
    role: "assistant",
    tool_calls: [{
      index: 0,
      id: `call_${name}`,
      type: "function",
      function: { name, arguments: JSON.stringify(args) }
    }]
  });
}
function textFrame(text) { return frame(null, { content: text }); }
function stopFrame() {
  return { ...frame("stop", {}), usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 } };
}

function outcomes(messages) {
  const list = [];
  for (const message of messages ?? []) {
    if (message?.role === "tool") list.push(message.tool_call_id ?? "tool");
    if (Array.isArray(message?.content)) {
      for (const block of message.content) {
        if (block?.type === "tool-result" || block?.type === "tool_result") list.push(block.toolCallId ?? "tool");
      }
    }
  }
  return list;
}

function userTexts(messages) {
  const texts = [];
  for (const message of messages ?? []) {
    if (message?.role !== "user") continue;
    if (typeof message.content === "string") texts.push(message.content);
    else if (Array.isArray(message.content)) texts.push(message.content.filter((b) => b?.type === "text").map((b) => b.text).join("\n"));
  }
  return texts;
}

function lastSessionId(messages) {
  for (let i = (messages ?? []).length - 1; i >= 0; i--) {
    const message = messages[i];
    const texts = [];
    if (typeof message?.content === "string") texts.push(message.content);
    if (Array.isArray(message?.content)) {
      for (const block of message.content) if (block?.type === "text" && typeof block.text === "string") texts.push(block.text);
    }
    for (const text of texts) {
      try {
        const value = JSON.parse(text);
        if (typeof value?.sessionId === "string" && value.sessionId.startsWith("session-")) return value.sessionId;
      } catch { /* not a JSON result */ }
    }
  }
  const text = JSON.stringify(messages ?? []);
  const matches = [...text.matchAll(/session-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g)];
  return matches.length === 0 ? "" : matches[matches.length - 1][0];
}

function childReply(messages) {
  if (outcomes(messages).length > 0) return undefined;
  const texts = userTexts(messages);
  for (let i = texts.length - 1; i >= 0; i--) {
    const text = texts[i];
    if (text.includes("SEND-TASK-ONLY")) return "SEND-OK";
    if (text.includes("FORK-TASK-ONLY")) return "FORK-OK";
    if (text.includes("CHILD-TASK-ONLY")) return "CHILD-OK";
  }
  return undefined;
}

function scenario(messages) {
  const first = userTexts(messages)[0] ?? "";
  if (first.includes("fork test")) return "fork";
  if (first.includes("send test")) return "send";
  return "none";
}

function plan(messages) {
  const seen = outcomes(messages).length;
  const mode = scenario(messages);
  const childId = lastSessionId(messages);
  if (mode === "fork") {
    if (seen === 0) return { name: "tool_search", args: { query: "select:session_create,session_wait,session_fork" } };
    if (seen === 1) return { name: "tool_call", args: { name: "session_create", input: { message: "CHILD-TASK-ONLY" } } };
    if (seen === 2) return { name: "tool_call", args: { name: "session_wait", input: { session_ids: [childId], timeout_ms: 20000 } } };
    if (seen === 3) return { name: "tool_call", args: { name: "session_fork", input: { source_session_id: childId, message: "FORK-TASK-ONLY" } } };
    if (seen === 4) return { name: "tool_call", args: { name: "session_wait", input: { session_ids: [childId], timeout_ms: 20000 } } };
    return { final: "FORK-E2E-OK" };
  }
  if (mode === "send") {
    if (seen === 0) return { name: "tool_search", args: { query: "select:session_create,session_wait,session_send,session_read" } };
    if (seen === 1) return { name: "tool_call", args: { name: "session_create", input: { message: "CHILD-TASK-ONLY" } } };
    if (seen === 2) return { name: "tool_call", args: { name: "session_wait", input: { session_ids: [childId], timeout_ms: 20000 } } };
    if (seen === 3) return { name: "tool_call", args: { name: "session_send", input: { session_id: childId, message: "SEND-TASK-ONLY", mode: "queue" } } };
    if (seen === 4) return { name: "tool_call", args: { name: "session_wait", input: { session_ids: [childId], timeout_ms: 20000 } } };
    if (seen === 5) return { name: "tool_call", args: { name: "session_read", input: { session_id: childId, max_messages: 6 } } };
    return { final: "SEND-E2E-OK" };
  }
  return { final: "UNKNOWN-SCENARIO" };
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
    const reply = (parsed.tools ?? []).length === 0 ? undefined : childReply(parsed.messages);
    const step = (parsed.tools ?? []).length === 0
      ? { final: "Session Title" }
      : reply !== undefined
        ? { final: reply }
        : plan(parsed.messages);
    console.log(`[mock-modes] tools=${(parsed.tools ?? []).length} outcomes=${outcomes(parsed.messages).length} scenario=${scenario(parsed.messages)} plan=${JSON.stringify(step).slice(0, 140)}`);

    if (parsed.stream === false) {
      const message = step.final !== undefined
        ? { role: "assistant", content: step.final }
        : { role: "assistant", content: null, tool_calls: [{ id: `call_${step.name}`, type: "function", function: { name: step.name, arguments: JSON.stringify(step.args) } }] };
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "chatcmpl-mock", object: "chat.completion", created: 0, model: MODEL, choices: [{ index: 0, message, finish_reason: step.name === undefined ? "stop" : "tool_calls" }], usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 } }));
      return;
    }

    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
    if (step.final !== undefined) {
      res.write(chunk(textFrame(step.final)));
      res.write(chunk(stopFrame()));
    } else {
      res.write(chunk(toolFrame(step.name, step.args)));
      res.write(chunk(frame("tool_calls", {})));
    }
    res.write("data: [DONE]\n\n");
    res.end();
  });
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`mock session modes on http://0.0.0.0:${PORT}/v1 (model ${MODEL})`);
});
