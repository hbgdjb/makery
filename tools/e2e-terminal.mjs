#!/usr/bin/env node
/** Focused terminal diagnostic: shells, create, follow frames, command output. */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

const device = JSON.parse(fs.readFileSync('tools/.device.json', 'utf8'));
const ws = new WebSocket(`wss://${device.host}:${device.port}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});

let nextId = 1;
const pending = new Map();
const frames = [];

ws.on('message', (data) => {
  const message = JSON.parse(data.toString());
  if (message.event === 'terminal.frame') {
    frames.push(message.data.frame);
    return;
  }
  const waiter = pending.get(message.id);
  if (!waiter) return;
  pending.delete(message.id);
  if (message.ok) waiter.resolve(message.result);
  else waiter.reject(Object.assign(new Error(message.error?.message || 'rpc error'), { code: message.error?.code }));
});

function rpc(method, params = {}, timeoutMs = 20000) {
  const id = `c_${nextId++}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error(`timeout: ${method}`));
    }, timeoutMs);
    pending.set(id, {
      resolve: (value) => { clearTimeout(timer); resolve(value); },
      reject: (error) => { clearTimeout(timer); reject(error); },
    });
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const auth = await rpc('sys.auth', { deviceId: device.deviceId, token: device.token });
console.log('auth', auth.tier);
await rpc('sys.hello');
const sessions = await rpc('session.list');
const sessionId = sessions.items[0].sessionId;
console.log('session', sessionId);

try {
  const shells = await rpc('terminal.shells', { sessionId });
  console.log('shells', (shells.shells ?? []).map((shell) => `${shell.name}=${shell.path}`).join(' | '));
} catch (error) {
  console.log('shells failed', error.message);
}
const environment = await rpc('terminal.environment', { sessionId });
console.log('environment', environment);

const before = await rpc('terminal.list', { sessionId });
console.log('terminals before', before.terminals.map((item) => `${item.id}:${item.state}`).join(',') || '(none)');
const terminal = await rpc('terminal.create', { sessionId });
console.log('created', JSON.stringify(terminal));
const follow = await rpc('terminal.follow', { sessionId, id: terminal.id, attachmentId: 'att_diag' });
console.log('follow', follow.streamId);
await sleep(2500);
console.log('frames before command', frames.length);
for (const frame of frames) console.log('  pre', frame.type, JSON.stringify(frame).slice(0, 300));

frames.length = 0;
await rpc('terminal.command', { sessionId, id: terminal.id, attachmentId: 'att_diag', command: 'pwd' });
await sleep(3000);
console.log('frames after pwd', frames.length);
for (const frame of frames) console.log('  post', frame.type, JSON.stringify(frame).slice(0, 400));

frames.length = 0;
const size = await rpc('terminal.resize', { sessionId, id: terminal.id, attachmentId: 'att_diag', cols: 80, rows: 24 }).then(() => 'ok', (error) => error.message);
console.log('resize', size);
await sleep(800);
for (const frame of frames) console.log('  resize', frame.type, JSON.stringify(frame).slice(0, 300));

try {
  await rpc('terminal.close', { sessionId, id: terminal.id }, 30000);
  console.log('close ok');
} catch (error) {
  console.log('close failed:', error.message);
}
ws.close();
