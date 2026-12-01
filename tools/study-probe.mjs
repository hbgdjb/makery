#!/usr/bin/env node
/**
 * Study-mode RPC probe: capabilities, create, setMode, state, projection.
 * Forces loopback because paired device files may advertise a stale LAN IP.
 */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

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

const deviceFile = 'G:/dsh-harness-mobile-work/tools/.device.json';
const device = JSON.parse(fs.readFileSync(deviceFile, 'utf8'));
const ws = new WebSocket('wss://127.0.0.1:9450/mobile', { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});

const hello = await rpc(ws, 'sys.hello', {});
console.log(`hello: ${hello.name} ${hello.proto}`);

let auth;
try {
  auth = await rpc(ws, 'sys.auth', { deviceId: device.deviceId, token: device.token });
  console.log(`auth: tier=${auth.tier}`);
} catch (error) {
  console.log(`auth failed (${error.code || error.message}); pairing with local-connect code`);
  const local = JSON.parse(fs.readFileSync('C:/Users/29316/.dsh/mobile-gateway/local-connect.json', 'utf8'));
  const paired = await rpc(ws, 'pair.request', { code: local.code, label: 'study-probe' });
  auth = { tier: paired.tier };
  fs.writeFileSync(deviceFile, JSON.stringify({
    host: '127.0.0.1',
    port: 9450,
    fingerprint: hello.fingerprint,
    deviceId: paired.deviceId,
    token: paired.token,
    savedAt: Date.now(),
  }, null, 2), { mode: 0o600 });
  console.log(`paired: ${paired.deviceId} tier=${paired.tier}`);
}

const capabilities = await rpc(ws, 'study.capabilities', {});
console.log('capabilities:', JSON.stringify(capabilities));

const created = await rpc(ws, 'session.create', {});
const sessionId = created.sessionId;
console.log('created:', sessionId);

const on = await rpc(ws, 'study.setMode', { sessionId, active: true });
console.log('setMode(true):', JSON.stringify(on));
const stateOn = await rpc(ws, 'study.state', { sessionId });
console.log('state(on):', JSON.stringify(stateOn));

const projections = await rpc(ws, 'session.projections', { sessionId });
console.log('projection keys:', Object.keys(projections?.values ?? projections ?? {}).sort().join(','));
console.log('study projection:', JSON.stringify((projections?.values ?? projections)?.study));

const off = await rpc(ws, 'study.setMode', { sessionId, active: false });
console.log('setMode(false):', JSON.stringify(off));
const stateOff = await rpc(ws, 'study.state', { sessionId });
console.log('state(off):', JSON.stringify(stateOff));

ws.close();
