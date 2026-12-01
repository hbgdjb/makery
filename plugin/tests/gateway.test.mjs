import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { normalizeConfig } from '../lib/config.js';
import { DeviceStore } from '../lib/devices.js';
import { PairingManager } from '../lib/pairing.js';
import { MobileGatewayServer } from '../lib/server.js';
import { ensureTls } from '../lib/tls.js';
import { AuditLog } from '../lib/audit.js';
import { WebSocket } from 'ws';

function tempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-test-'));
}

function testConfig(dir) {
  return {
    ...normalizeConfig({}),
    dataDir: dir,
    host: '127.0.0.1',
    port: 0,
    path: '/mobile',
    panel: { enabled: false, port: 0 },
    tls: { enabled: true, dir: path.join(dir, 'tls') },
    discovery: { enabled: false, serviceType: 'dsh-mobile', intervalMs: 3000 },
    security: {
      ...normalizeConfig({}).security,
      allowNonLan: false,
      approvalTimeoutMs: 500,
    },
  };
}

function connect(port) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`wss://127.0.0.1:${port}/mobile`, { rejectUnauthorized: false });
    const timer = setTimeout(() => reject(new Error('connect timeout')), 3000);
    ws.once('open', () => {
      clearTimeout(timer);
      resolve(ws);
    });
    ws.once('error', (error) => {
      clearTimeout(timer);
      reject(error);
    });
  });
}

function call(ws, method, params) {
  const id = `c_${Math.random().toString(36).slice(2, 10)}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error(`timeout: ${method}`));
    }, 3000);
    function onMessage(data) {
      const message = JSON.parse(data.toString());
      if (message.id !== id) return;
      clearTimeout(timer);
      ws.off('message', onMessage);
      if (message.ok) resolve(message.result);
      else {
        const error = new Error(message.error?.message || 'rpc error');
        error.code = message.error?.code;
        reject(error);
      }
    }
    ws.on('message', onMessage);
    ws.send(JSON.stringify({ v: 1, id, method, params }));
  });
}

function waitEvent(ws, eventName) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.off('message', onMessage);
      reject(new Error(`timeout waiting event ${eventName}`));
    }, 3000);
    function onMessage(data) {
      const message = JSON.parse(data.toString());
      if (message.event !== eventName) return;
      clearTimeout(timer);
      ws.off('message', onMessage);
      resolve(message);
    }
    ws.on('message', onMessage);
  });
}

const bridge = {
  async list() {
    return { items: [{ sessionId: 's1', title: 'Test session', updatedAt: 1, running: false, blank: false }] };
  },
  async page() {
    return { records: [], hasMore: false };
  },
  follow() {
    return { unsubscribe() {} };
  },
  async prompt() {
    return { accepted: true };
  },
  async cancel() {
    return { accepted: true };
  },
  async create() {
    return { sessionId: 's2' };
  },
  async rename() {
    return { title: 'x', seq: 1 };
  },
  async selectModel() {
    return { selected: {} };
  },
  async modelCatalog() {
    return { groups: [] };
  },
  async resolveSessionIdForAgent() {
    return 's1';
  },
  toolInfo() {
    return {};
  },
};

const approvals = {
  decide() {
    return true;
  },
  pendingCount() {
    return 0;
  },
};

test('device store hashes tokens and supports revoke', () => {
  const dir = tempDir();
  const store = new DeviceStore(dir);
  const paired = store.pair('Pixel', 'operator');
  assert.equal(paired.device.label, 'Pixel');
  assert.equal(store.authenticate(paired.device.deviceId, paired.token)?.tier, 'operator');
  assert.equal(store.authenticate(paired.device.deviceId, 'wrong'), null);
  const raw = fs.readFileSync(path.join(dir, 'devices.json'), 'utf8');
  assert.equal(raw.includes(paired.token), false, 'token must not be persisted in plaintext');
  assert.equal(store.revoke(paired.device.deviceId), true);
  assert.equal(store.authenticate(paired.device.deviceId, paired.token), null);
});

test('pairing code attempts and expiry', () => {
  const dir = tempDir();
  const config = testConfig(dir);
  const pairing = new PairingManager(config, () => 'SHA256:AA');
  pairing.start();
  const code = pairing.currentCode().code;
  assert.equal(pairing.verifyCode('000000' === code ? '111111' : '000000').ok, false);
  assert.equal(pairing.verifyCode(code).ok, true);
  assert.equal(pairing.currentCode(), null);
});

test('server: hello, pair, auth, session list, resume replay', async () => {
  const dir = tempDir();
  const config = testConfig(dir);
  const tls = ensureTls(path.join(dir, 'tls'));
  const devices = new DeviceStore(dir);
  const pairing = new PairingManager(config, () => tls.fingerprint);
  pairing.start();
  const audit = new AuditLog(dir, true, false);
  const server = new MobileGatewayServer({
    ctx: {},
    config,
    tls,
    devices,
    pairing,
    bridge,
    approvals,
    audit,
    log: () => undefined,
  });
  await server.start();
  try {
    const ws1 = await connect(server.port);
    const hello = await call(ws1, 'sys.hello', {});
    assert.equal(hello.proto, 'dsm/1');
    assert.equal(hello.pairingRequired, true);

    const code = pairing.currentCode().code;
    const paired = await call(ws1, 'pair.request', { code, label: 'Test phone' });
    assert.ok(paired.token);
    // Loopback is the bundled app controlling its own Host, so it gets owner
    // even though LAN pairings default to operator.
    assert.equal(paired.tier, 'owner');

    const list = await call(ws1, 'session.list', {});
    assert.equal(list.items[0].sessionId, 's1');

    const eventPromise = waitEvent(ws1, 'test.event');
    server.broadcast('test.event', { x: 1 });
    const event = await eventPromise;
    assert.ok(event.seq > 0);

    const secondPromise = waitEvent(ws1, 'test.event');
    server.broadcast('test.event', { x: 2 });
    const second = await secondPromise;
    assert.ok(second.seq > event.seq);

    ws1.close();
    await new Promise((resolve) => setTimeout(resolve, 50));

    const ws2 = await connect(server.port);
    const resumed = await call(ws2, 'sys.resume', {
      deviceId: paired.deviceId,
      token: paired.token,
      lastSeq: second.seq - 1,
    });
    assert.equal(resumed.resyncRequired, false);
    assert.ok(resumed.replayed >= 1);
    ws2.close();
  } finally {
    server.stop();
  }
});

test('server rejects a bad token', async () => {
  const dir = tempDir();
  const config = testConfig(dir);
  const tls = ensureTls(path.join(dir, 'tls'));
  const devices = new DeviceStore(dir);
  const pairing = new PairingManager(config, () => tls.fingerprint);
  pairing.start();
  const server = new MobileGatewayServer({
    ctx: {},
    config,
    tls,
    devices,
    pairing,
    bridge,
    approvals,
    audit: new AuditLog(dir, false, false),
    log: () => undefined,
  });
  await server.start();
  try {
    const ws = await connect(server.port);
    await assert.rejects(
      () => call(ws, 'sys.auth', { deviceId: 'dev_missing', token: 'bad' }),
      (error) => error.code === 'AUTH_FAILED',
    );
    ws.close();
  } finally {
    server.stop();
  }
});
