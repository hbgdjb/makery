import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { writeLocalConnect, writeLocalConnectError, clearLocalConnectError } from '../lib/local.js';

test('local-connect.json carries the loopback pairing data atomically', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-local-connect-'));
  const file = writeLocalConnect(dir, {
    host: '127.0.0.1',
    port: 9450,
    path: '/mobile',
    fingerprint: 'SHA256:AA:BB',
    code: '123456',
    expiresAt: 123456789,
  });
  assert.equal(file, path.join(dir, 'local-connect.json'));
  const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
  assert.equal(parsed.v, 2);
  assert.equal(parsed.host, '127.0.0.1');
  assert.equal(parsed.port, 9450);
  assert.equal(parsed.path, '/mobile');
  assert.equal(parsed.fingerprint, 'SHA256:AA:BB');
  assert.equal(parsed.code, '123456');
  assert.equal(parsed.expiresAt, 123456789);
  assert.equal(parsed.pid, process.pid);
  assert.equal(parsed.ready, true);
  assert.equal(parsed.bootId, '');
  assert.equal(fs.existsSync(`${file}.tmp`), false);
});

test('local-connect v2 records the ownership proof the app validates', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-local-connect-'));
  const file = writeLocalConnect(dir, {
    host: '127.0.0.1',
    port: 9450,
    path: '/mobile',
    fingerprint: 'SHA256:AA:BB',
    code: '123456',
    expiresAt: 123456789,
    pid: 4242,
    bootId: 'boot-abc',
    hostToken: 'token-1',
    startedAt: 111,
    ready: true,
  });
  const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
  assert.equal(parsed.pid, 4242);
  assert.equal(parsed.bootId, 'boot-abc');
  assert.equal(parsed.hostToken, 'token-1');
  assert.equal(parsed.startedAt, 111);
  assert.equal(parsed.ready, true);
});

test('startup errors are recorded separately and cleared on success', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-local-connect-'));
  const file = writeLocalConnectError(dir, {
    code: 'PORT_IN_USE',
    message: 'listen EADDRINUSE',
    host: '0.0.0.0',
    port: 9450,
  });
  const parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
  assert.equal(parsed.code, 'PORT_IN_USE');
  assert.equal(parsed.pid, process.pid);
  assert.equal(fs.existsSync(path.join(dir, 'local-connect.json')), false);
  clearLocalConnectError(dir);
  assert.equal(fs.existsSync(file), false);
});
