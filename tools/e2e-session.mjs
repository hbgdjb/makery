#!/usr/bin/env node
/**
 * Real DSH session smoke test: auth with a paired device, subscribe to a
 * session, create one, prompt it, and wait for streaming events.
 *
 * Usage:
 *   node tools/e2e-session.mjs --device tools/.device.json
 *   node tools/e2e-session.mjs --device tools/.device.json --session <id> --no-prompt
 */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

function arg(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 ? process.argv[index + 1] : fallback;
}

const deviceFile = arg('device', 'tools/.device.json');
const device = JSON.parse(fs.readFileSync(deviceFile, 'utf8'));
const wsHost = arg('ws-host', device.host);
const wsPort = arg('ws-port', device.port);
const onlySession = arg('session', '');
const preset = arg('preset', '');
const noPrompt = process.argv.includes('--no-prompt');
const promptText = arg('text', '用一句话自我介绍，不要调用任何工具。');

function rpc(ws, method, params, timeoutMs = 15000) {
  const id = `c_${Math.random().toString(36).slice(2, 10)}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error(`timeout: ${method}`));
    }, timeoutMs);
    function onMessage(data) {
      const message = JSON.parse(data.toString());
      if (message.id !== id) return;
      clearTimeout(timer);
      ws.off('message', onMessage);
      if (message.ok) resolve(message.result);
      else reject(Object.assign(new Error(message.error?.message || 'rpc error'), { code: message.error?.code }));
    }
    ws.on('message', onMessage);
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

function waitFor(ws, predicate, timeoutMs = 60000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error('timeout waiting for event'));
    }, timeoutMs);
    function onMessage(data) {
      const message = JSON.parse(data.toString());
      if (!message.event) return;
      if (!predicate(message)) return;
      clearTimeout(timer);
      ws.off('message', onMessage);
      resolve(message);
    }
    ws.on('message', onMessage);
  });
}

const ws = new WebSocket(`wss://${wsHost}:${wsPort}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});

const auth = await rpc(ws, 'sys.auth', { deviceId: device.deviceId, token: device.token });
console.log(`auth: tier=${auth.tier} online=${auth.server.onlineDevices}`);

let sessionId = onlySession;
if (!sessionId && !process.argv.includes('--create')) {
  const list = await rpc(ws, 'session.list', {});
  sessionId = list.items[0]?.sessionId;
  console.log(`sessions: ${list.items.length}, using ${sessionId}`);
}
if (!sessionId) {
  const created = await rpc(ws, 'session.create', {});
  sessionId = created.sessionId;
  console.log(`created: ${sessionId}`);
}

const snapshotPromise = waitFor(ws, (message) => message.event === 'session.snapshot' && message.data?.sessionId === sessionId, 15000);
await rpc(ws, 'session.follow', { sessionId });
const snapshot = await snapshotPromise;
console.log(`snapshot: cursor=${snapshot.data.cursor} items=${snapshot.data.items.length} running=${snapshot.data.running}`);

if (preset) {
  const selected = await rpc(ws, 'session.selectAgentPreset', { sessionId, agentPreset: preset });
  console.log(`preset: ${selected.current ?? preset}`);
}

if (!noPrompt) {
  const eventPromise = waitFor(
    ws,
    (message) =>
      message.data?.sessionId === sessionId &&
      ((message.event === 'session.message' && message.data.role === 'assistant') ||
        (message.event === 'session.turn' && message.data.phase === 'end')),
    90000,
  );
  const prompt = await rpc(ws, 'session.prompt', { sessionId, text: promptText }, 30000);
  console.log(`prompt accepted: ${prompt.accepted}`);
  const event = await eventPromise;
  if (event.event === 'session.turn') console.log(`turn ended: ${event.data.reason}`);
  else console.log(`assistant: ${String(event.data.text).slice(0, 200)}`);
}

await rpc(ws, 'session.unfollow', { sessionId }).catch(() => undefined);
ws.close();
