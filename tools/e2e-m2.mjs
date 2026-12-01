#!/usr/bin/env node
/** M2 backend smoke: file list/read/upload/download + terminal create/command. */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

const device = JSON.parse(fs.readFileSync('tools/.device.json', 'utf8'));
const ws = new WebSocket(`wss://${device.host}:${device.port}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});

function rpc(method, params, timeoutMs = 20000) {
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

function waitEvent(predicate, timeoutMs = 15000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error('timeout waiting event'));
    }, timeoutMs);
    function onMessage(data) {
      const message = JSON.parse(data.toString());
      if (!message.event || !predicate(message)) return;
      clearTimeout(timer);
      ws.off('message', onMessage);
      resolve(message);
    }
    ws.on('message', onMessage);
  });
}

const auth = await rpc('sys.auth', { deviceId: device.deviceId, token: device.token });
console.log('auth', auth.tier, auth.server.fingerprint.slice(0, 16));
const hello = await rpc('sys.hello', {});
console.log('capabilities', hello.capabilities);

const sessions = await rpc('session.list', {});
const sessionId = sessions.items[0].sessionId;
console.log('session', sessionId);

const listing = await rpc('file.list', { sessionId, path: '.' });
console.log('files', listing.entries.slice(0, 8).map((entry) => `${entry.type}:${entry.name}`).join(', '));
let textPath = null;
const probeDirs = listing.entries
  .filter((entry) => entry.type === 'directory' && !entry.name.startsWith('.'))
  .map((entry) => entry.name);
probeDirs.unshift('.zcode/plans', '.zcode');
for (const dir of probeDirs) {
  let nested;
  try {
    nested = await rpc('file.list', { sessionId, path: dir });
  } catch {
    continue;
  }
  const textFile = nested.entries.find((entry) => entry.type === 'file' && /\.(md|txt|json)$/i.test(entry.name));
  if (textFile) {
    textPath = `${dir}/${textFile.name}`;
    break;
  }
}
if (textPath) {
  const page = await rpc('file.read', { sessionId, path: textPath, offset: 1, limit: 20 });
  console.log('read', textPath, 'lines=', page.lines, 'eof=', page.eof);
  const dl = await rpc('file.download.start', { sessionId, path: textPath });
  const chunk = await rpc('file.download.chunk', { downloadId: dl.downloadId, offset: 0, length: 4096 });
  console.log('download', dl.name, dl.size, 'chunkBytes=', chunk.data.length, 'eof=', chunk.eof);
} else {
  console.log('read/download skipped: no text file found');
}

const uploadStart = await rpc('file.upload.start', { sessionId, name: 'm2-smoke.txt', size: 5 });
await rpc('file.upload.chunk', { uploadId: uploadStart.uploadId, data: Buffer.from('hello').toString('base64') });
const upload = await rpc('file.upload.finish', { uploadId: uploadStart.uploadId });
console.log('upload receipt', upload.receiptId, upload.file?.name);

console.log('terminal list', (await rpc('terminal.list', { sessionId })).terminals.length);
const terminal = await rpc('terminal.create', { sessionId });
console.log('terminal created', terminal.id, terminal.state, terminal.cwd);
const attachmentId = 'att_smoke';
const follow = await rpc('terminal.follow', { sessionId, id: terminal.id, attachmentId });
const outputPromise = waitEvent((message) => {
  if (message.event !== 'terminal.frame' || message.data?.streamId !== follow.streamId) return false;
  const frame = message.data?.frame;
  return frame?.type === 'output' && /pwd|zcode/i.test(String(frame.data ?? ''));
}, 20000);
await rpc('terminal.command', { sessionId, id: terminal.id, attachmentId, command: 'pwd' });
const frame = await outputPromise;
console.log('terminal frame', frame.data?.frame?.type, String(frame.data?.frame?.data ?? '').trim().slice(0, 160));
await rpc('terminal.close', { sessionId, id: terminal.id });
ws.close();
