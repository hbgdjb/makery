#!/usr/bin/env node
/**
 * Verify prompt-image refs in session events and the session.attachment RPC.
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
await rpc(ws, 'study.setMode', { sessionId, active: true });

const files = [
  ['G:/dsh-harness-mobile-work/study-1.png', 'answer-1.png'],
  ['G:/dsh-harness-mobile-work/study-2.png', 'answer-2.png'],
];
const receipts = [];
for (const [path, name] of files) {
  const bytes = fs.readFileSync(path);
  const started = await rpc(ws, 'file.upload.start', {
    sessionId,
    name,
    size: bytes.length,
    mediaType: 'image/png',
  });
  await rpc(ws, 'file.upload.chunk', {
    uploadId: started.uploadId,
    data: bytes.toString('base64'),
  });
  const finished = await rpc(ws, 'file.upload.finish', { uploadId: started.uploadId });
  receipts.push({ receiptId: finished.receiptId, kind: 'image' });
  console.log('uploaded', name, finished.receiptId);
}

const snapshotPromise = waitFor(ws, (m) => m.event === 'session.snapshot' && m.data?.sessionId === sessionId, 30000);
await rpc(ws, 'session.follow', { sessionId });
await snapshotPromise;

const userMessagePromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.message' && m.data?.role === 'user',
  60000,
);
const turnPromise = waitFor(
  ws,
  (m) => m.data?.sessionId === sessionId && m.event === 'session.turn' && m.data?.phase === 'end',
  120000,
).catch((error) => ({ error: error.message }));

const ack = await rpc(ws, 'session.prompt', {
  sessionId,
  text: '这是两页答卷，请只回复收到的图片数量。',
  attachments: receipts,
}, 30000);
console.log('prompt:', JSON.stringify(ack));

const userMessage = await userMessagePromise;
console.log('user message:', JSON.stringify(userMessage.data).slice(0, 800));
const images = Array.isArray(userMessage.data?.images) ? userMessage.data.images : [];
for (const image of images) {
  const result = await rpc(ws, 'session.attachment', {
    sessionId,
    attachment: image,
  }, 30000);
  const data = String(result?.data ?? '');
  console.log('attachment', image.name, 'base64 bytes:', data.length, 'prefix:', data.slice(0, 16));
}
const turn = await turnPromise;
console.log('turn:', JSON.stringify(turn).slice(0, 200));
ws.close();
