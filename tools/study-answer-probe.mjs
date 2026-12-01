#!/usr/bin/env node
/**
 * Send one answer to an existing study session and observe the judge gate.
 * Usage: node tools/study-answer-probe.mjs --session <id> --text "..."
 */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

function arg(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 ? process.argv[index + 1] : fallback;
}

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

function waitFor(ws, predicate, timeoutMs = 120000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error('timeout waiting for event'));
    }, timeoutMs);
    function onMessage(data) {
      const raw = JSON.parse(data.toString());
      if (!raw.event) return;
      if (!predicate(raw)) return;
      clearTimeout(timer);
      ws.off('message', onMessage);
      resolve(raw);
    }
    ws.on('message', onMessage);
  });
}

const sessionId = arg('session', '');
if (!sessionId) throw new Error('pass --session');
const text = arg('text', '我的回答：2 定义为 1 的后继 S(1)，而 1+1 = S(1)，所以 1+1=2。');

const device = JSON.parse(fs.readFileSync('G:/dsh-harness-mobile-work/tools/.device.json', 'utf8'));
const ws = new WebSocket('wss://127.0.0.1:9450/mobile', { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});
await rpc(ws, 'sys.auth', { deviceId: device.deviceId, token: device.token });
console.log('auth ok');

const before = await rpc(ws, 'study.state', { sessionId });
console.log('state before:', JSON.stringify(before));

const snapshotPromise = waitFor(ws, (m) => m.event === 'session.snapshot' && m.data?.sessionId === sessionId, 30000);
await rpc(ws, 'session.follow', { sessionId });
await snapshotPromise;

const judgePromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.tool' && m.data?.name === 'study_judge',
  120000,
).catch((error) => ({ error: error.message }));
const askPromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.tool' && m.data?.name === 'study_ask',
  120000,
).catch((error) => ({ error: error.message }));
const turnPromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.turn' && m.data?.phase === 'end',
  120000,
).catch((error) => ({ error: error.message }));

await rpc(ws, 'session.prompt', { sessionId, text }, 30000);

const judge = await judgePromise;
console.log('judge event:', JSON.stringify(judge).slice(0, 800));
const ask = await askPromise;
console.log('next ask:', JSON.stringify(ask).slice(0, 500));
const turn = await turnPromise;
console.log('turn:', JSON.stringify(turn).slice(0, 200));

const after = await rpc(ws, 'study.state', { sessionId });
console.log('state after:', JSON.stringify(after));
ws.close();
