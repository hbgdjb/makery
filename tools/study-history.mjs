#!/usr/bin/env node
/** Print raw session page records around study tools/state. */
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
      else reject(new Error(`${message.error?.code} ${message.error?.message}`));
    }
    ws.on('message', onMessage);
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

const sessionId = arg('session', '');
if (!sessionId) throw new Error('--session required');
const device = JSON.parse(fs.readFileSync('G:/dsh-harness-mobile-work/tools/.device.json', 'utf8'));
const ws = new WebSocket('wss://127.0.0.1:9450/mobile', { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});
await rpc(ws, 'sys.auth', { deviceId: device.deviceId, token: device.token });
const projections = await rpc(ws, 'session.projections', { sessionId });
console.log('asOfSeq:', projections?.asOfSeq);
const page = await rpc(ws, 'session.page', { sessionId, throughSeq: projections?.asOfSeq ?? -1, maxMessages: 300 });
console.log('records:', page.records.length);
for (const record of page.records) {
  const event = record.event;
  const data = event?.data ?? {};
  let summary = '';
  if (event.type === 'tool/call' || event.type === 'tool/result') {
    const content = data.message?.content;
    summary = JSON.stringify({ name: data.name, args: data.arguments, content, error: data.error }).slice(0, 700);
  } else if (event.type === 'study/state') {
    summary = JSON.stringify(data).slice(0, 400);
  } else if (event.type === 'assistant/message') {
    summary = JSON.stringify(data.message?.content)?.slice(0, 200) ?? '';
  } else if (event.type === 'user/message') {
    summary = JSON.stringify(data.content)?.slice(0, 200) ?? '';
  } else {
    continue;
  }
  console.log(`${event.seq} ${event.type} ${summary}`);
}
ws.close();
