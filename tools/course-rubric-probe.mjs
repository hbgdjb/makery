#!/usr/bin/env node
/**
 * Verify that a study session reads the per-course rubric from
 * `<cwd>/.dsh-study/rubric.md` and follows it.
 */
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

const cwd = 'G:/dsh-harness-mobile-work/tools/rubric-workspace';
const created = await rpc(ws, 'session.create', { cwd });
const sessionId = created.sessionId;
console.log('session:', sessionId, 'cwd:', cwd);
await rpc(ws, 'study.setMode', { sessionId, active: true });

const events = [];
ws.on('message', (data) => {
  const raw = JSON.parse(data.toString());
  if (raw.data?.sessionId !== sessionId) return;
  if (raw.event === 'session.tool') {
    events.push({ type: 'tool', phase: raw.data.phase, name: raw.data.name, args: String(raw.data.arguments ?? '').slice(0, 180), result: String(raw.data.result ?? '').slice(0, 240) });
  } else if (raw.event === 'session.message') {
    events.push({ type: 'message', role: raw.data.role, text: String(raw.data.text ?? '').slice(0, 300) });
  } else if (raw.event === 'session.turn') {
    events.push({ type: 'turn', phase: raw.data.phase });
  }
});

const endPromise = new Promise((resolve) => {
  const timer = setTimeout(resolve, 150000);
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
await rpc(ws, 'session.follow', { sessionId });
const prompt = '请只回复工作区评分规则里的总分数字。先读取工作区的 .dsh-study/rubric.md。';
await rpc(ws, 'session.prompt', { sessionId, text: prompt }, 30000);
console.log('prompt sent');
await endPromise;
for (const event of events) console.log(JSON.stringify(event));
const state = await rpc(ws, 'study.state', { sessionId });
console.log('study.state:', JSON.stringify(state).slice(0, 400));
ws.close();
