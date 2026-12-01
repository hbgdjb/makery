#!/usr/bin/env node
/** Observe whether study mode forces a verification question when the model tries to end with prose. */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

function rpc(ws, method, params, timeoutMs = 20000) {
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

const device = JSON.parse(fs.readFileSync('G:/dsh-harness-mobile-work/tools/.device.json', 'utf8'));
const ws = new WebSocket('wss://127.0.0.1:9450/mobile', { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});
await rpc(ws, 'sys.auth', { deviceId: device.deviceId, token: device.token });
console.log('auth ok');

const created = await rpc(ws, 'session.create', {});
const sessionId = created.sessionId;
console.log('session:', sessionId);
await rpc(ws, 'study.setMode', { sessionId, active: true });

const events = [];
ws.on('message', (data) => {
  const raw = JSON.parse(data.toString());
  if (raw.event === 'session.message' && raw.data?.sessionId === sessionId) {
    events.push({ t: Date.now(), type: 'message', role: raw.data.role, text: String(raw.data.text ?? '').slice(0, 120) });
  } else if (raw.event === 'session.tool' && raw.data?.sessionId === sessionId) {
    events.push({ t: Date.now(), type: 'tool', phase: raw.data.phase, name: raw.data.name, args: String(raw.data.arguments ?? '').slice(0, 160) });
  } else if (raw.event === 'session.turn' && raw.data?.sessionId === sessionId) {
    events.push({ t: Date.now(), type: 'turn', phase: raw.data.phase });
  }
});

await rpc(ws, 'session.follow', { sessionId });
const endPromise = new Promise((resolve) => {
  const timer = setTimeout(resolve, 120000);
  const listener = (data) => {
    const raw = JSON.parse(data.toString());
    if (raw.event === 'session.turn' && raw.data?.sessionId === sessionId && raw.data?.phase === 'end') {
      clearTimeout(timer);
      ws.off('message', listener);
      resolve();
    }
  };
  ws.on('message', listener);
});

const prompt = process.argv[2] ?? '学习模式测试：请直接回复 OK。不要提问，不要调用任何工具。';
await rpc(ws, 'session.prompt', { sessionId, text: prompt }, 30000);
console.log('prompt sent');
await endPromise;

for (const event of events) console.log(JSON.stringify(event));
const state = await rpc(ws, 'study.state', { sessionId });
console.log('study.state:', JSON.stringify(state));
ws.close();
