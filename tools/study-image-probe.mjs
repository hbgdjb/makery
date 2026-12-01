#!/usr/bin/env node
/**
 * Upload a PNG through the gateway, attach it to a study prompt, and observe
 * the turn. Verifies the mediaType -> uploadImageStream -> image receipt path.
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

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
const started = await rpc(ws, 'file.upload.start', {
  sessionId,
  name: 'answer-sheet.png',
  size: Buffer.from(png, 'base64').length,
  mediaType: 'image/png',
});
console.log('upload start:', JSON.stringify(started));
await rpc(ws, 'file.upload.chunk', { uploadId: started.uploadId, data: png });
const finished = await rpc(ws, 'file.upload.finish', { uploadId: started.uploadId });
console.log('upload finish:', JSON.stringify({ receiptId: finished.receiptId, name: finished.name, size: finished.size, mediaType: finished.mediaType }));

const snapshotPromise = waitFor(ws, (m) => m.event === 'session.snapshot' && m.data?.sessionId === sessionId, 30000);
await rpc(ws, 'session.follow', { sessionId });
await snapshotPromise;

const errorPromise = waitFor(ws, (m) => m.data?.sessionId === sessionId && m.event === 'session.error', 30000).catch((error) => ({ error: error.message }));
const turnPromise = waitFor(ws, (m) => m.data?.sessionId === sessionId && m.event === 'session.turn' && m.data?.phase === 'end', 120000).catch((error) => ({ error: error.message }));
const assistantPromise = waitFor(ws, (m) => m.data?.sessionId === sessionId && m.event === 'session.message' && m.data?.role === 'assistant', 120000).catch((error) => ({ error: error.message }));

const ack = await rpc(ws, 'session.prompt', {
  sessionId,
  text: '这张图是一页答卷。请只回复收到的图片数量。',
  attachments: [{ receiptId: finished.receiptId, kind: 'image' }],
}, 30000);
console.log('prompt ack:', JSON.stringify(ack));

const error = await Promise.race([errorPromise, new Promise((resolve) => setTimeout(() => resolve({ none: true }), 5000))]);
console.log('early error:', JSON.stringify(error).slice(0, 500));
const assistant = await assistantPromise;
console.log('assistant:', JSON.stringify(assistant).slice(0, 500));
const turn = await turnPromise;
console.log('turn:', JSON.stringify(turn).slice(0, 300));
const state = await rpc(ws, 'study.state', { sessionId });
console.log('study.state:', JSON.stringify(state).slice(0, 500));
ws.close();
