#!/usr/bin/env node
/**
 * Set the running DSH Mobile gateway's model route (test helper).
 *
 * Usage:
 *   node tools/p1/set_model.mjs --device <device.json> --base-url <url> --model <id> [--key <key>] [--name <name>]
 */
import fs from "node:fs";
import { WebSocket } from "../../plugin/node_modules/ws/wrapper.mjs";

function arg(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 ? process.argv[index + 1] : fallback;
}

const deviceFile = arg("device", "tools/.device.json");
const device = JSON.parse(fs.readFileSync(deviceFile, "utf8"));
const wsHost = arg("ws-host", device.host);
const wsPort = arg("ws-port", device.port);
const baseURL = arg("base-url", "");
const model = arg("model", "");
const apiKey = arg("key", "");
const searchKey = arg("search-key", "");
const name = arg("name", "Test Model");
const preset = arg("preset", "");
const flag = (name) => process.argv.includes(`--${name}`);
if (!baseURL || !model) throw new Error("--base-url and --model are required");

const ws = new WebSocket(`wss://${wsHost}:${wsPort}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => { ws.once("open", resolve); ws.once("error", reject); });

function rpc(method, params, timeoutMs = 30000) {
  const id = `c_${Math.random().toString(36).slice(2, 10)}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`timeout: ${method}`)), timeoutMs);
    function onMessage(data) {
      const message = JSON.parse(data.toString());
      if (message.id !== id) return;
      clearTimeout(timer);
      ws.off("message", onMessage);
      if (message.ok) resolve(message.result);
      else reject(Object.assign(new Error(message.error?.message || "rpc error"), { code: message.error?.code }));
    }
    ws.on("message", onMessage);
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

const auth = await rpc("sys.auth", { deviceId: device.deviceId, token: device.token });
console.log(`auth tier=${auth.tier}`);
const result = await rpc("models.configure", {
  preset,
  baseURL,
  model,
  api: "openai-completions",
  apiKey,
  searchApiKey: searchKey,
  name,
  models: [model],
  modelsSource: "provider",
  vision: false,
  useSavedKey: flag("use-saved-key"),
  useSavedSearchKey: flag("use-saved-search-key"),
  savedKeyActive: flag("saved-key-active"),
  savedSearchKeyActive: flag("saved-search-key-active"),
  revokeModelKey: flag("revoke-model-key"),
  revokeSearchKey: flag("revoke-search-key"),
  clearModelKey: flag("clear-model-key"),
  clearSearchKey: flag("clear-search-key"),
  reuseModelKeyForSearch: flag("reuse-model-key-for-search"),
});
console.log(JSON.stringify(result));
ws.close();
