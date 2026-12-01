import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { CodeGraphBridge } from '../lib/codegraph.js';

const log = () => {};

test('codegraph: disabled bridge refuses index operations', () => {
  const bridge = new CodeGraphBridge(log);
  const info = bridge.info();
  assert.equal(info.enabled, false);
  assert.equal(info.installed, false);
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'cg-disabled-'));
  try {
    assert.throws(
      () => bridge.start(workspace, 'init'),
      (error) => error && error.code === 'CODEGRAPH_DISABLED',
    );
  } finally {
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('codegraph: deleteIndex removes only .codegraph and rejects roots', () => {
  const bridge = new CodeGraphBridge(log);
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'cg-test-'));
  try {
    fs.mkdirSync(path.join(workspace, '.codegraph'));
    fs.writeFileSync(path.join(workspace, '.codegraph', 'codegraph.db'), 'x');
    fs.writeFileSync(path.join(workspace, 'keep.js'), 'const x = 1;');
    const result = bridge.deleteIndex(workspace);
    assert.equal(result.deleted, true);
    assert.equal(fs.existsSync(path.join(workspace, '.codegraph')), false);
    assert.equal(fs.existsSync(path.join(workspace, 'keep.js')), true);
    assert.throws(
      () => bridge.deleteIndex(path.parse(workspace).root),
      (error) => error && error.code === 'CODEGRAPH_INVALID_WORKSPACE',
    );
  } finally {
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});
