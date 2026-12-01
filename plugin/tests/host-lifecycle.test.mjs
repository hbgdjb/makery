import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { acquireHostLock, readHostLock } from '../lib/host-lock.js';
import { PairingManager } from '../lib/pairing.js';
import { normalizeConfig } from '../lib/config.js';

function tempDir(prefix) {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

test('host lock is exclusive while the holder is alive', async () => {
  const dir = tempDir('dsh-host-lock-');
  const child = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], {
    stdio: 'ignore',
  });
  try {
    await new Promise((resolve) => setTimeout(resolve, 150));
    const file = path.join(dir, 'host.lock');
    fs.writeFileSync(
      file,
      JSON.stringify({ pid: child.pid, bootId: 'boot-child', startedAt: Date.now() }),
    );
    const result = acquireHostLock(dir, {
      pid: process.pid,
      bootId: 'boot-us',
      startedAt: Date.now(),
    });
    assert.equal(result.ok, false);
    assert.equal(result.holder?.pid, child.pid);
    assert.equal(result.holder?.bootId, 'boot-child');
  } finally {
    child.kill('SIGKILL');
  }
});

test('host lock takes over a stale pid and releases cleanly', () => {
  const dir = tempDir('dsh-host-lock-');
  const file = path.join(dir, 'host.lock');
  // A pid that cannot exist: pid 1 belongs to init, so use an absurd value and
  // verify the liveness probe rejects it.
  fs.writeFileSync(file, JSON.stringify({ pid: 2 ** 22 + 12345, bootId: 'dead', startedAt: 1 }));
  const result = acquireHostLock(dir, {
    pid: process.pid,
    bootId: 'boot-us',
    startedAt: Date.now(),
  });
  assert.equal(result.ok, true);
  assert.equal(readHostLock(dir)?.bootId, 'boot-us');
  result.release();
  assert.equal(fs.existsSync(file), false);
});

test('host lock allows the same process to re-acquire (plugin reload)', () => {
  const dir = tempDir('dsh-host-lock-');
  const first = acquireHostLock(dir, {
    pid: process.pid,
    bootId: 'boot-1',
    startedAt: 1,
  });
  assert.equal(first.ok, true);
  const second = acquireHostLock(dir, {
    pid: process.pid,
    bootId: 'boot-2',
    startedAt: 2,
  });
  assert.equal(second.ok, true);
  // The first holder must not delete the second holder's file.
  first.release();
  assert.equal(readHostLock(dir)?.bootId, 'boot-2');
  second.release();
});

test('pairing code survives a host restart', () => {
  const dir = tempDir('dsh-pairing-');
  const config = normalizeConfig({});
  const first = new PairingManager(config, () => 'fp', dir);
  first.start();
  const code = first.currentCode();
  assert.ok(code);
  first.stop();

  const second = new PairingManager(config, () => 'fp', dir);
  second.start();
  assert.equal(second.currentCode()?.code, code.code);
  assert.equal(second.verifyCode(code.code).ok, true);
});

test('an expired persisted pairing code is replaced', () => {
  const dir = tempDir('dsh-pairing-');
  fs.writeFileSync(
    path.join(dir, 'pairing.json'),
    JSON.stringify({ code: '000001', expiresAt: Date.now() - 1000, attempts: 0 }),
  );
  const config = normalizeConfig({});
  const manager = new PairingManager(config, () => 'fp', dir);
  manager.start();
  const code = manager.currentCode();
  assert.ok(code);
  assert.notEqual(code.code, '000001');
});

test('a consumed pairing code does not resurrect after restart', () => {
  const dir = tempDir('dsh-pairing-');
  const config = normalizeConfig({});
  const first = new PairingManager(config, () => 'fp', dir);
  first.start();
  const code = first.currentCode();
  assert.equal(first.verifyCode(code.code).ok, true);
  assert.equal(fs.existsSync(path.join(dir, 'pairing.json')), false);
  const second = new PairingManager(config, () => 'fp', dir);
  second.start();
  assert.notEqual(second.currentCode()?.code, code.code);
});
