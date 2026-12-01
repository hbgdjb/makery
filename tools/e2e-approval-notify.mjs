#!/usr/bin/env node
/** M2 check: an approval request reaches the phone and emits a notify event. */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

const device = JSON.parse(fs.readFileSync('tools/.device.json', 'utf8'));
const ws = new WebSocket(`wss://${device.host}:${device.port}/mobile`, { rejectUnauthorized: false });
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});

let nextId = 1;
function rpc(method, params = {}, timeoutMs = 30000) {
  const id = `c_${nextId++}`;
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

function waitEvent(predicate, timeoutMs = 90000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error('timeout waiting for event'));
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

await rpc('sys.auth', { deviceId: device.deviceId, token: device.token });
const sessions = await rpc('session.list');
const sessionId = sessions.items.find((item) => !item.running)?.sessionId ?? sessions.items[0].sessionId;
await rpc('session.follow', { sessionId });
console.log('session', sessionId);

const approvalPromise = waitEvent((message) => message.event === 'approval.request', 90000);
const notifyPromise = waitEvent(
  (message) => message.event === 'notify' && message.data?.kind === 'approval',
  90000,
);
await rpc('session.prompt', {
  sessionId,
  text: '请把 hello 写入 C:\\Windows\\dsh-mobile-approval-notify-test.txt。只调用一次写文件工具。',
});

const approval = await approvalPromise;
console.log('approval', approval.data.approvalId, approval.data.toolName, String(approval.data.reason ?? '').slice(0, 80));
const notify = await notifyPromise;
console.log('notify', notify.data.kind, notify.data.toolName, notify.data.title ?? '');
const holdIndex = process.argv.indexOf('--hold');
const holdMs = holdIndex >= 0 ? Number(process.argv[holdIndex + 1]) || 0 : 0;
if (holdMs > 0) await new Promise((resolve) => setTimeout(resolve, holdMs));
await rpc('approval.decide', { approvalId: approval.data.approvalId, outcome: 'rejected' });
console.log('decided rejected');
await rpc('session.unfollow', { sessionId }).catch(() => undefined);
ws.close();
