#!/usr/bin/env node
/**
 * P2 plugin lifecycle smoke test against a running local DSH profile.
 *
 * Usage:
 *   node tools/e2e-plugin.mjs --panel http://127.0.0.1:3080/dsh-mobile
 *   node tools/e2e-plugin.mjs --panel ... --spec /abs/path/to/plugin --advanced --then-uninstall
 *
 * Pairing uses the panel's one-time code; the QR host is replaced with
 * 127.0.0.1 because the local profile binds loopback only.
 */
import fs from 'node:fs';
import { WebSocket } from '../plugin/node_modules/ws/wrapper.mjs';

function arg(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 ? process.argv[index + 1] : fallback;
}

const panel = arg('panel', 'http://127.0.0.1:3080/dsh-mobile');
const host = arg('host', '127.0.0.1');
const save = arg('save', 'tools/.device-p2.json');
const spec = arg('spec', '');
const uninstall = arg('uninstall', '');
const thenUninstall = process.argv.includes('--then-uninstall');
const advanced = process.argv.includes('--advanced');
const indexUrl = arg('index-url', '');
const clearIndexes = process.argv.includes('--clear-indexes');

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
      else {
        reject(
          Object.assign(new Error(message.error?.message || 'rpc error'), {
            code: message.error?.code,
            details: message.error?.details,
          }),
        );
      }
    }
    ws.on('message', onMessage);
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

async function connectAndAuth() {
  const status = await (await fetch(`${panel}/status`)).json();
  const qr = status.qr?.uri;
  if (!qr) throw new Error('panel did not return a QR payload');
  const url = new URL(qr);
  const port = url.searchParams.get('port');
  const code = url.searchParams.get('code');
  const fp = url.searchParams.get('fp');
  const ws = new WebSocket(`wss://${host}:${port}/mobile`, {
    rejectUnauthorized: false,
  });
  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });
  const hello = await rpc(ws, 'sys.hello', {});
  console.log(`hello ${hello.name} ${hello.proto}`);
  if (fs.existsSync(save)) {
    const saved = JSON.parse(fs.readFileSync(save, 'utf8'));
    try {
      await rpc(ws, 'sys.auth', {
        deviceId: saved.deviceId,
        token: saved.token,
      });
      console.log('authenticated with saved device');
      return ws;
    } catch (error) {
      console.log(`saved device rejected (${error.message}); pairing again`);
    }
  }
  if (!code) throw new Error('panel QR carries no pairing code');
  const paired = await rpc(ws, 'pair.request', { code, label: 'e2e-plugin' });
  fs.writeFileSync(
    save,
    JSON.stringify(
      {
        host,
        port: Number(port),
        fingerprint: fp,
        deviceId: paired.deviceId,
        token: paired.token,
        savedAt: Date.now(),
      },
      null,
      2,
    ),
    { mode: 0o600 },
  );
  console.log(`paired ${paired.deviceId} tier=${paired.tier}`);
  return ws;
}

async function waitOperation(ws, operationId, timeoutMs = 300000) {
  const started = Date.now();
  let last = '';
  for (;;) {
    const result = await rpc(ws, 'plugins.operation', { operationId });
    const operation = result.operation;
    if (!operation) return null;
    const line = `${operation.state} · ${operation.step ?? '-'} · ${operation.message ?? ''}`;
    if (line !== last) {
      console.log(`  ${line}`);
      last = line;
    }
    if (operation.state !== 'running') return operation;
    if (Date.now() - started > timeoutMs) throw new Error('operation timed out');
    await new Promise((resolve) => setTimeout(resolve, 700));
  }
}

async function main() {
  const ws = await connectAndAuth();
  try {
    const list = await rpc(ws, 'plugins.list', {});
    console.log(
      `bundles=${list.bundles?.length ?? 0} plugins=${list.plugins?.length ?? 0}`,
    );
    const indexes = await rpc(ws, 'plugins.indexes', {});
    console.log(`indexes=${indexes.indexes?.length ?? 0}`);
    if (clearIndexes) {
      await rpc(ws, 'plugins.setIndexes', { urls: [] });
      console.log('indexes cleared');
    }
    if (indexUrl) {
      await rpc(ws, 'plugins.setIndexes', { urls: [indexUrl] });
      console.log(`index configured: ${indexUrl}`);
      const page = await rpc(
        ws,
        'plugins.catalog',
        { url: indexUrl, limit: 20 },
        40000,
      );
      console.log(`catalog total=${page.total} entries=${page.entries?.length ?? 0}`);
      for (const entry of page.entries ?? []) {
        const version = entry.defaultVersion ?? '-';
        const status = entry.installation?.status ?? '-';
        const spec = entry.versions?.find(
          (item) => item.version === version,
        )?.install?.spec;
        console.log(`  ${entry.name}@${version} ${status} ${spec ?? ''}`);
      }
    }
    if (spec) {
      console.log(`installing ${spec}${advanced ? ' (advanced source)' : ''}`);
      if (advanced) {
        await rpc(ws, 'plugins.setSettings', { allowAdvancedSources: true });
      }
      const started = await rpc(ws, 'plugins.install', {
        spec,
        saveExact: false,
        advanced,
      });
      console.log(`operation=${started.operation?.operationId}`);
      const finished = await waitOperation(ws, started.operation?.operationId);
      console.log(
        `install ${finished?.state} application=${finished?.application} bundle=${finished?.bundle ?? '-'} version=${finished?.version ?? '-'}`,
      );
      if (finished?.errorMessage) {
        console.log(`error: ${finished.errorCode}: ${finished.errorMessage}`);
      }
      if (finished?.output) {
        console.log('---- output tail ----');
        console.log(finished.output.split('\n').slice(-20).join('\n'));
      }
      const after = await rpc(ws, 'plugins.list', {});
      const name = finished?.bundle ?? '';
      const present = (after.bundles ?? []).some(
        (bundle) => bundle.name === name,
      );
      console.log(`bundle present after install: ${present}`);
      if (thenUninstall && name) {
        console.log(`uninstalling ${name}`);
        const uninstallStart = await rpc(ws, 'plugins.uninstall', { name });
        const removed = await waitOperation(
          ws,
          uninstallStart.operation?.operationId,
        );
        console.log(`uninstall ${removed?.state} application=${removed?.application}`);
        const final = await rpc(ws, 'plugins.list', {});
        console.log(
          `bundle present after uninstall: ${(final.bundles ?? []).some(
            (bundle) => bundle.name === name,
          )}`,
        );
      }
    } else if (uninstall) {
      console.log(`uninstalling ${uninstall}`);
      const started = await rpc(ws, 'plugins.uninstall', { name: uninstall });
      const finished = await waitOperation(ws, started.operation?.operationId);
      console.log(`uninstall ${finished?.state} application=${finished?.application}`);
    }
  } finally {
    ws.close();
  }
}

await main();
