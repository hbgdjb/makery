#!/usr/bin/env node
/**
 * Deterministic OpenAI mock for the workflow typed-result / journal E2E.
 *
 * Parent prompt "workflow test":
 *   tool_search -> workflow (agent WF-ASK, typed result) ->
 *   workflow_resume(runId, replay_only) -> WORKFLOW-E2E-OK
 * Parent prompt "typed fail":
 *   tool_search -> workflow returning {text:123} against a string schema ->
 *   TYPED-FAIL-OBSERVED
 *
 * The child prompt "WF-ASK" answers "WF-CHILD-OK" without tools.
 *
 * Usage: node tools/p3/mock-workflow-server.cjs [port]
 */
const http = require("node:http");
const PORT = Number(process.argv[2] || 18083);
const MODEL = "mock-workflow";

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
    tool_calls: [{ index: 0, id: `call_${name}`, type: "function", function: { name, arguments: JSON.stringify(args) } }]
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
      for (const block of message.content) if (block?.type === "tool-result" || block?.type === "tool_result") list.push(block.toolCallId ?? "tool");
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
function scenario(messages) {
  const first = userTexts(messages)[0] ?? "";
  if (first.includes("typed fail")) return "typed-fail";
  if (first.includes("workflow test")) return "workflow";
  return "none";
}
function runId(messages) {
  const text = JSON.stringify(messages ?? []);
  const match = /Run id: ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/.exec(text);
  return match === null ? "" : match[1];
}
function childReply(messages) {
  if (outcomes(messages).length > 0) return undefined;
  if (userTexts(messages).some((text) => text.includes("WF-ASK"))) return "WF-CHILD-OK";
  return undefined;
}
function plan(messages) {
  const seen = outcomes(messages).length;
  const mode = scenario(messages);
  if (mode === "workflow") {
    if (seen === 0) return { name: "tool_search", args: { query: "select:workflow,workflow_resume" } };
    if (seen === 1) return { name: "tool_call", args: { name: "workflow", input: {
      meta: { name: "wf-echo", description: "Echo one subagent answer with a typed result." },
      script: 'const text = await agent("WF-ASK"); return { text };',
      result_schema: {
        type: "object",
        properties: { text: { type: "string" } },
        required: ["text"],
        additionalProperties: false
      }
    } } };
    if (seen === 2) return { name: "tool_call", args: { name: "workflow_resume", input: { run_id: runId(messages), replay_only: true } } };
    return { final: "WORKFLOW-E2E-OK" };
  }
  if (mode === "typed-fail") {
    if (seen === 0) return { name: "tool_search", args: { query: "select:workflow" } };
    if (seen === 1) return { name: "tool_call", args: { name: "workflow", input: {
      meta: { name: "wf-typed-fail", description: "Return a wrongly typed value." },
      script: "return { text: 123 };",
      result_schema: {
        type: "object",
        properties: { text: { type: "string" } },
        required: ["text"],
        additionalProperties: false
      }
    } } };
    return { final: "TYPED-FAIL-OBSERVED" };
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
    console.log(`[mock-workflow] tools=${(parsed.tools ?? []).length} outcomes=${outcomes(parsed.messages).length} scenario=${scenario(parsed.messages)} plan=${JSON.stringify(step).slice(0, 160)}`);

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
  console.log(`mock workflow server on http://0.0.0.0:${PORT}/v1 (model ${MODEL})`);
});
