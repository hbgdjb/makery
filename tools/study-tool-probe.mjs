#!/usr/bin/env node
/**
 * Study-mode tool probe: enable the mode, ask the model to call study_ask,
 * wait for the tool event/result, then print the pending state.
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

function waitFor(ws, predicate, timeoutMs = 90000) {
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
const catalog = await rpc(ws, 'session.modelCatalog', {}).catch((error) => ({ error: error.message }));
console.log('modelCatalog:', JSON.stringify(catalog).slice(0, 300));

await rpc(ws, 'study.setMode', { sessionId, active: true });
console.log('study on');

const snapshotPromise = waitFor(ws, (m) => m.event === 'session.snapshot' && m.data?.sessionId === sessionId, 30000);
await rpc(ws, 'session.follow', { sessionId });
const snapshot = await snapshotPromise;
console.log('snapshot items:', snapshot.data.items.length, 'running:', snapshot.data.running);

const toolPromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.tool' && m.data?.name === 'study_ask',
  90000,
);
const turnPromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.turn' && m.data?.phase === 'end',
  120000,
);
const assistantPromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.message' && m.data?.role === 'assistant',
  120000,
);

const promptText = '请调用 study_ask 工具，参数 ref 为“测试”，prompt 为“请说明 1+1 为什么等于 2”。不要输出其他文字。';
await rpc(ws, 'session.prompt', { sessionId, text: promptText }, 30000);

try {
  const tool = await toolPromise;
  console.log('tool event:', JSON.stringify({ phase: tool.data.phase, name: tool.data.name, arguments: tool.data.arguments, result: tool.data.result }).slice(0, 800));
} catch (error) {
  console.log('no study_ask tool event:', error.message);
}

try {
  const assistant = await assistantPromise;
  console.log('assistant:', String(assistant.data.text).slice(0, 300));
} catch (error) {
  console.log('no assistant message:', error.message);
}

try {
  const turn = await turnPromise;
  console.log('turn end:', JSON.stringify(turn.data).slice(0, 200));
} catch (error) {
  console.log('no turn end:', error.message);
}

const state = await rpc(ws, 'study.state', { sessionId });
console.log('study.state:', JSON.stringify(state));
ws.close();
