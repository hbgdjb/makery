#!/usr/bin/env node
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

function arg(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 ? process.argv[index + 1] : fallback;
}
const device = JSON.parse(fs.readFileSync(arg('device', 'tools/.device.json'), 'utf8'));
const sessionId = arg('session', '');
if (!sessionId) throw new Error('--session required');

function rpc(ws, method, params) {
  const id = `c_${Math.random().toString(36).slice(2, 10)}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`timeout: ${method}`)), 15000);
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

const ws = new WebSocket(`wss://${device.host}:${device.port}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});
await rpc(ws, 'sys.auth', { deviceId: device.deviceId, token: device.token });
const projections = await rpc(ws, 'session.projections', { sessionId });
console.log('projections:', JSON.stringify(projections).slice(0, 500));
const page = await rpc(ws, 'session.page', { sessionId, throughSeq: projections?.asOfSeq ?? -1, maxMessages: 200 });
console.log('records:', page.records.length, 'hasMore:', page.hasMore);
for (const record of page.records) {
  const event = record.event;
  const data = event?.data ?? {};
  let summary = '';
  if (event.type === 'user/message' || event.type === 'assistant/message') {
    const content = event.type === 'user/message' ? data.content : data.message?.content;
    summary = JSON.stringify(content)?.slice(0, 160) ?? '';
  } else if (event.type === 'tool/result') {
    summary = JSON.stringify(data.message?.content)?.slice(0, 160) ?? '';
  } else {
    summary = JSON.stringify(data)?.slice(0, 160) ?? '';
  }
  console.log(`${event.seq} ${event.type} ${summary}`);
}
ws.close();
