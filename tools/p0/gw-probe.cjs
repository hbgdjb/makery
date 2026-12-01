#!/usr/bin/env node
/**
 * Diagnostic WebSocket client for the local DSH Mobile gateway.
 *
 * It pairs with the loopback gateway, creates a session, sends TEST_FETCH,
 * and logs approval events plus every connection tier the gateway reports.
 *
 * Usage:
 *   node tools/p0/gw-probe.cjs <pair-code> [prompt]
 */
const path = require("node:path");
const WebSocket = require(path.join(
  "G:",
  "dsh-runtime-build",
  "runtime",
  "dsh",
  "node_modules",
  "ws",
));

const CODE = String(process.argv[2] || "");
const PROMPT = String(process.argv[3] || "TEST_FETCH probe");
if (!CODE) {
  console.error("usage: node tools/p0/gw-probe.cjs <pair-code> [prompt]");
  process.exit(2);
}

const ws = new WebSocket("wss://127.0.0.1:19450/mobile", {
  rejectUnauthorized: false,
});
const pending = new Map();
let nextId = 1;

function rpc(method, params = {}) {
  const id = String(nextId++);
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    ws.send(JSON.stringify({ v: 1, id, method, params }));
    setTimeout(() => {
      if (!pending.has(id)) return;
      pending.delete(id);
      reject(new Error(`timeout ${method}`));
    }, 15000);
  });
}

ws.on("open", async () => {
  try {
    console.log("connected");
    const hello = await rpc("sys.hello");
    console.log("hello", JSON.stringify(hello));
    const paired = await rpc("pair.request", { code: CODE, label: "P0 probe" });
    console.log("paired tier=", paired.tier, "device=", paired.deviceId);
    const created = await rpc("session.create", {
      cwd: "/storage/emulated/0/Android/data/com.dshmobile.dsh_mobile/files/workspace",
    });
    console.log("created", JSON.stringify(created));
    await rpc("session.prompt", {
      sessionId: created.sessionId,
      text: PROMPT,
      delivery: "queue",
    });
    console.log("prompt sent", PROMPT);
  } catch (error) {
    console.error("probe failed", error);
    ws.close();
  }
});

ws.on("message", (raw) => {
  let message;
  try {
    message = JSON.parse(String(raw));
  } catch {
    return;
  }
  if (message.id !== undefined && pending.has(String(message.id))) {
    const entry = pending.get(String(message.id));
    pending.delete(String(message.id));
    if (message.ok === true) entry.resolve(message.result);
    else entry.reject(new Error(JSON.stringify(message.error)));
    return;
  }
  if (message.event !== undefined) {
    if (message.event.startsWith("approval")) {
      console.log("EVENT", message.event, JSON.stringify(message.data));
    }
    if (message.event === "session.error") {
      console.log("SESSION ERROR", JSON.stringify(message.data));
    }
  }
});

ws.on("error", (error) => console.error("ws error", error.message));
