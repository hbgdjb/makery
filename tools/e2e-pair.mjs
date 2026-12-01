#!/usr/bin/env node
/**
 * End-to-end pairing smoke test against a running DSH profile.
 *
 * Usage:
 *   node tools/e2e-pair.mjs --panel http://127.0.0.1:3082/dsh-mobile
 *   node tools/e2e-pair.mjs --panel http://127.0.0.1:3082/dsh-mobile --save tools/.device.json
 */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

function arg(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 ? process.argv[index + 1] : fallback;
}

const panel = arg('panel', 'http://127.0.0.1:3082/dsh-mobile');
const save = arg('save', 'tools/.device.json');
const wsHostOverride = arg('ws-host', '');
const wsPortOverride = arg('ws-port', '');

function rpc(ws, method, params) {
  const id = `c_${Math.random().toString(36).slice(2, 10)}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error(`timeout: ${method}`));
    }, 10000);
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

const status = await (await fetch(`${panel}/status`)).json();
const qr = status.qr?.uri;
if (!qr) throw new Error('panel did not return a QR payload');
const url = new URL(qr);
const host = wsHostOverride || url.searchParams.get('host');
const port = wsPortOverride || url.searchParams.get('port');
const code = url.searchParams.get('code');
const fp = url.searchParams.get('fp');
if (!host || !port || !code) throw new Error(`invalid QR payload: ${qr}`);

console.log(`pairing ${host}:${port} fp=${fp}` + (wsHostOverride || wsPortOverride ? ' (address overridden for adb forward)' : ''));
const ws = new WebSocket(`wss://${host}:${port}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});

const hello = await rpc(ws, 'sys.hello', {});
console.log(`hello: ${hello.name} ${hello.proto} ${hello.fingerprint}`);
const paired = await rpc(ws, 'pair.request', { code, label: 'e2e-pair' });
console.log(`paired: ${paired.deviceId} tier=${paired.tier}`);
const sessions = await rpc(ws, 'session.list', {});
console.log(`sessions: ${sessions.items.length}`);
for (const session of sessions.items.slice(0, 5)) {
  console.log(`  - ${session.sessionId}  ${session.running ? '●' : '○'}  ${session.title}`);
}
if (save) {
  fs.writeFileSync(
    save,
    JSON.stringify({ host, port, fingerprint: fp, deviceId: paired.deviceId, token: paired.token, savedAt: Date.now() }, null, 2),
    { mode: 0o600 },
  );
  console.log(`saved device to ${save}`);
}
ws.close();
