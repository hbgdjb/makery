#!/usr/bin/env node
/** Read `plugins.mobileContributions` from a paired local gateway. */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

const deviceFile = process.argv[2] || 'tools/.device-p2.json';
const device = JSON.parse(fs.readFileSync(deviceFile, 'utf8'));

function rpc(ws, method, params, timeoutMs = 20000) {
  const id = `p_${Math.random().toString(36).slice(2, 10)}`;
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
      else reject(Object.assign(new Error(message.error?.message || 'rpc error'), {
        code: message.error?.code,
      }));
    }
    ws.on('message', onMessage);
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

const ws = new WebSocket(`wss://${device.host}:${device.port}/mobile`, {
  rejectUnauthorized: false,
});
await new Promise((resolve, reject) => {
  ws.once('open', resolve);
  ws.once('error', reject);
});
try {
  const auth = await rpc(ws, 'sys.auth', {
    deviceId: device.deviceId,
    token: device.token,
  });
  console.log(`auth: tier=${auth.tier}`);
  const result = await rpc(ws, 'plugins.mobileContributions', {});
  console.log(JSON.stringify(result, null, 2));
} finally {
  ws.close();
}
