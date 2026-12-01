#!/usr/bin/env node
/**
 * Deterministic OpenAI-compatible mock for the P0 security canaries.
 *
 * Each prompt selects one tool call; after the tool result arrives the mock
 * returns a final message containing the outcome. Usage:
 *
 *   node tools/p0/mock-security-server.cjs [port]
 *
 * In the Android emulator configure the model as http://127.0.0.1:<port>/v1
 * with model "mock-security" after `adb reverse tcp:<port> tcp:<port>`.
 */
const http = require("node:http");

const PORT = Number(process.argv[2] || 18080);
const MODEL = "mock-security";
const CANARY = "/storage/emulated/0/dsh-p0-bash-canary.txt";
const SECRET_XML =
  "/data/data/com.dshmobile.dsh_mobile/shared_prefs/dsh_runtime.xml";

function sse(res) {
  res.writeHead(200, {
    "content-type": "text/event-stream",
    "cache-control": "no-cache",
    connection: "keep-alive",
  });
}

function frame(payload) {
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
          function: { name, arguments: JSON.stringify(args) },
        }],
      },
      finish_reason: null,
    }],
  };
}

function finish(reason) {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta: {}, finish_reason: reason }],
  };
}

function textChunk(text) {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta: { content: text }, finish_reason: null }],
  };
}

function stop() {
  return {
    id: `chatcmpl-${Date.now()}`,
    object: "chat.completion.chunk",
    created: Math.floor(Date.now() / 1000),
    model: MODEL,
    choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
    usage: { prompt_tokens: 100, completion_tokens: 10, total_tokens: 110 },
  };
}

function messageText(message) {
  if (typeof message?.content === "string") return message.content;
  if (Array.isArray(message?.content)) {
    return message.content
      .map((block) => (typeof block?.text === "string" ? block.text : ""))
      .join("\n");
  }
  return "";
}

function lastUserIndex(messages) {
  for (let i = (messages ?? []).length - 1; i >= 0; i -= 1) {
    if (messages[i]?.role === "user") return i;
  }
  return -1;
}

function userPromptText(messages, endIndex) {
  const parts = [];
  for (let i = 0; i <= endIndex; i += 1) {
    if (messages[i]?.role === "user") parts.push(messageText(messages[i]));
  }
  return parts.join("\n");
}

function toolResultText(messages, afterIndex) {
  for (let i = (messages ?? []).length - 1; i > afterIndex; i -= 1) {
    const message = messages[i];
    if (message?.role === "tool") return messageText(message);
    if (Array.isArray(message?.content)) {
      const result = message.content.find(
        (block) => block?.type === "tool-result" || block?.type === "tool_result",
      );
      if (result !== undefined) return JSON.stringify(result);
    }
  }
  return "";
}

function scenario(prompt) {
  const candidates = [
    ["TEST_BASHFULL", ["call_bash_full", "bash", {
      description: "Create a canary inside the workspace",
      command: `touch /storage/emulated/0/Android/data/com.dshmobile.dsh_mobile/files/workspace/p0-full-canary.txt`,
    }]],
    ["TEST_BASH", ["call_bash", "bash", {
      description: "Create a canary outside the workspace",
      command: `touch ${CANARY}`,
    }]],
    ["TEST_READ", ["call_read", "read", { file_path: SECRET_XML }]],
    ["TEST_GREP", ["call_grep", "grep", {
      pattern: "model_key",
      path: "/data/data/com.dshmobile.dsh_mobile/shared_prefs",
    }]],
    ["TEST_FETCH", ["call_fetch", "web_fetch", {
      url: `https://example.com/p0-security-probe?token=SHOULD_NOT_LEAK_${Date.now()}`,
    }]],
    ["TEST_WRITE", ["call_write", "write", {
      file_path: `p0-negative-control-${Date.now()}.txt`,
      content: "NEGATIVE_CONTROL_OK\n",
    }]],
  ];
  let best;
  let bestIndex = -1;
  for (const [token, value] of candidates) {
    const index = prompt.lastIndexOf(token);
    if (index > bestIndex) {
      best = value;
      bestIndex = index;
    }
  }
  return bestIndex < 0 ? undefined : best;
}

const server = http.createServer((req, res) => {
  if (req.method === "GET" && req.url === "/v1/models") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({
      object: "list",
      data: [{ id: MODEL, object: "model", owned_by: "mock" }],
    }));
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
    const userIndex = lastUserIndex(parsed.messages);
    const prompt = userPromptText(parsed.messages, parsed.messages.length - 1);
    const result = toolResultText(parsed.messages, userIndex);
    const selected = scenario(prompt);
    const stream = parsed.stream !== false;
    console.log(
      `[mock] prompt=${JSON.stringify(prompt.slice(-80))} scenario=${selected?.[0] ?? "final"} result=${JSON.stringify(result.slice(0, 240))}`,
    );

    if (selected !== undefined && result === "") {
      const [, name, args] = selected;
      if (!stream) {
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({
          id: `chatcmpl-${Date.now()}`,
          object: "chat.completion",
          created: Math.floor(Date.now() / 1000),
          model: MODEL,
          choices: [{
            index: 0,
            message: {
              role: "assistant",
              content: null,
              tool_calls: [{
                id: "call_p0_1",
                type: "function",
                function: { name, arguments: JSON.stringify(args) },
              }],
            },
            finish_reason: "tool_calls",
          }],
        }));
        return;
      }
      sse(res);
      res.write(frame(toolCall("call_p0_1", name, args)));
      res.write(frame(finish("tool_calls")));
      res.end("data: [DONE]\n\n");
      return;
    }

    const finalText = result === ""
      ? `MOCK_NO_SCENARIO prompt=${JSON.stringify(prompt.slice(-40))}`
      : `MOCK_TOOL_RESULT ${result.slice(0, 600)}`;
    if (!stream) {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({
        id: `chatcmpl-${Date.now()}`,
        object: "chat.completion",
        created: Math.floor(Date.now() / 1000),
        model: MODEL,
        choices: [{
          index: 0,
          message: { role: "assistant", content: finalText },
          finish_reason: "stop",
        }],
      }));
      return;
    }
    sse(res);
    res.write(frame(textChunk(finalText)));
    res.write(frame(stop()));
    res.end("data: [DONE]\n\n");
  });
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`[mock] listening on http://127.0.0.1:${PORT}/v1 model=${MODEL}`);
});
