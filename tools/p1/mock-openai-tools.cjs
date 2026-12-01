#!/usr/bin/env node
/**
 * Deterministic OpenAI-compatible mock used to exercise the P1 deferred-tool
 * chain on the Android runtime. It answers every prompt with:
 *   1. tool_search  {query: "select:get_goal"}
 *   2. tool_call    {name: "get_goal", input: {}}
 *   3. final text   "P1-E2E-OK"
 *
 * Usage: node tools/p1/mock-openai-tools.cjs [port]
 */
const http = require("node:http");
const PORT = Number(process.argv[2] || 18080);
const MODEL = "mock-tools";

function sse(res) {
  res.writeHead(200, {
    "content-type": "text/event-stream",
    "cache-control": "no-cache",
    connection: "keep-alive"
  });
}

function chunk(payload) {
  return `data: ${JSON.stringify(payload)}\n\n`;
}

function toolCall(id, name, args) {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{
      index: 0,
      delta: {
        role: "assistant",
        tool_calls: [{
          index: 0,
          id,
          type: "function",
          function: { name, arguments: JSON.stringify(args) }
        }]
      },
      finish_reason: null
    }]
  };
}

function toolFinish() {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta: {}, finish_reason: "tool_calls" }]
  };
}

function textChunk(text) {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta: { content: text }, finish_reason: null }]
  };
}

function stopChunk() {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
    usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 }
  };
}

/** Count tool outcomes that came back from the harness. */
function toolOutcomes(messages) {
  const outcomes = [];
  for (const message of messages ?? []) {
    if (message?.role === "tool") outcomes.push(message.tool_call_id ?? message.name ?? "tool");
    if (Array.isArray(message?.content)) {
      for (const block of message.content) {
        if (block?.type === "tool-result" || block?.type === "tool_result") {
          outcomes.push(block.toolCallId ?? block.tool_call_id ?? block.name ?? "tool");
        }
      }
    }
  }
  return outcomes;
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
  req.on("data", (chunk) => { body += chunk; });
  req.on("end", () => {
    let parsed = {};
    try { parsed = JSON.parse(body || "{}"); } catch { /* keep empty */ }
    const outcomes = toolOutcomes(parsed.messages);
    const stream = parsed.stream !== false;
    console.log(`[mock] request model=${parsed.model} tools=${(parsed.tools ?? []).length} outcomes=${outcomes.join(",") || "(none)"}`);

    if (!stream) {
      const message = outcomes.length === 0
        ? { role: "assistant", content: null, tool_calls: [{ id: "call_search_1", type: "function", function: { name: "tool_search", arguments: JSON.stringify({ query: "select:get_goal" }) } }] }
        : outcomes.length === 1
          ? { role: "assistant", content: null, tool_calls: [{ id: "call_call_1", type: "function", function: { name: "tool_call", arguments: JSON.stringify({ name: "get_goal", input: {} }) } }] }
          : { role: "assistant", content: "P1-E2E-OK" };
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "chatcmpl-mock", object: "chat.completion", created: 0, model: MODEL, choices: [{ index: 0, message, finish_reason: outcomes.length >= 2 ? "stop" : "tool_calls" }], usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 } }));
      return;
    }

    sse(res);
    if (outcomes.length === 0) {
      res.write(chunk(toolCall("call_search_1", "tool_search", { query: "select:get_goal" })));
      res.write(chunk(toolFinish()));
    } else if (outcomes.length === 1) {
      res.write(chunk(toolCall("call_call_1", "tool_call", { name: "get_goal", input: {} })));
      res.write(chunk(toolFinish()));
    } else {
      res.write(chunk(textChunk("P1-E2E-OK")));
      res.write(chunk(stopChunk()));
    }
    res.write("data: [DONE]\n\n");
    res.end();
  });
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`mock OpenAI tools server on http://0.0.0.0:${PORT}/v1 (model ${MODEL})`);
});
