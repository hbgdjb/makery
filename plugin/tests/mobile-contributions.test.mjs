import test from 'node:test';
import assert from 'node:assert/strict';
import {
  collectMobileContributions,
  parseMobileManifest,
} from '../lib/mobile-contributions.js';

const pkg = (extra = {}) => ({
  name: '@acme/demo',
  version: '1.2.3',
  dsh: {
    client: { platform: 'web', immediately: true },
    ...extra,
  },
  exports: { '.': './lib/index.js', './client': './client/panel.js' },
});

test('parses the three placements and derives sessionBound', () => {
  const result = parseMobileManifest('@acme/demo', '1.2.3', {
    schemaVersion: 2,
    entries: [
      { id: 'dashboard', title: '看板', icon: 'dashboard', placement: 'main', target: 'dashboard', order: 20 },
      { id: 'report', title: '报告', icon: 'description', placement: 'sessionView', target: 'report', order: 40 },
      { id: 'logs', title: '日志', icon: 'terminal', placement: 'rightTab', target: 'acmeLogs', mode: 'page' },
    ],
  }, false);
  assert.equal(result.invalid.length, 0);
  assert.equal(result.entries.length, 3);
  assert.deepEqual(result.entries.map((entry) => entry.sessionBound), [false, true, true]);
  assert.equal(result.entries[2].mode, 'page');
  assert.equal(result.entries[2].bridgeUnavailable, false);
});

test('falls back to the extension icon and keeps invalid entries out of the result', () => {
  const result = parseMobileManifest('@acme/demo', '1.0.0', {
    schemaVersion: 2,
    entries: [
      { id: 'ok', title: 'OK', icon: 'not-an-icon', placement: 'main', target: 'ok' },
      { id: 'bad', title: 'Bad', icon: 'extension', placement: 'settings', target: 'x' },
    ],
  }, false);
  assert.equal(result.entries.length, 1);
  assert.equal(result.entries[0].icon, 'extension');
  assert.equal(result.invalid.length, 1);
  assert.match(result.invalid[0].reason, /placement/);
});

test('rejects URLs, reserved names, duplicates and oversized titles', () => {
  const result = parseMobileManifest('@acme/demo', '1.0.0', {
    schemaVersion: 2,
    entries: [
      { id: 'url', title: 'URL', icon: 'extension', placement: 'main', target: 'url', url: 'https://x' },
      { id: 'settings', title: 'Settings', icon: 'extension', placement: 'main', target: 'settings' },
      { id: 'dup', title: 'Dup', icon: 'extension', placement: 'main', target: 'dup' },
      { id: 'dup', title: 'Dup2', icon: 'extension', placement: 'main', target: 'dup2' },
      { id: 'long', title: 'x'.repeat(41), icon: 'extension', placement: 'main', target: 'long' },
      { id: 'bad', title: '<script>', icon: 'extension', placement: 'main', target: 'bad' },
    ],
  }, false);
  assert.equal(result.entries.length, 1);
  assert.equal(result.entries[0].entryId, 'dup');
  const reasons = result.invalid.map((item) => item.reason).join(' | ');
  assert.match(reasons, /not allowed/);
  assert.match(reasons, /reserved/);
  assert.match(reasons, /duplicate id/);
  assert.match(reasons, /too long/);
  assert.match(reasons, /HTML/);
});

test('a non-v2 manifest is refused without entries', () => {
  const result = parseMobileManifest('@acme/demo', '1.0.0', {
    schemaVersion: 1,
    entries: [{ id: 'x', title: 'X', icon: 'extension', placement: 'main', target: 'x' }],
  }, false);
  assert.equal(result.entries.length, 0);
  assert.match(result.invalid[0].reason, /schemaVersion/);
});

test('collector skips disabled bundles and marks a missing client half', () => {
  const manifests = {
    '@acme/enabled': pkg({
      mobile: {
        schemaVersion: 2,
        entries: [{ id: 'a', title: 'A', icon: 'extension', placement: 'main', target: 'a' }],
      },
    }),
    '@acme/no-client': {
      name: '@acme/no-client',
      version: '1.0.0',
      dsh: {
        mobile: {
          schemaVersion: 2,
          entries: [{ id: 'b', title: 'B', icon: 'extension', placement: 'main', target: 'b' }],
        },
      },
    },
  };
  const result = collectMobileContributions(
    [
      { name: '@acme/enabled', version: '1.0.0', installed: true, enabled: true },
      { name: '@acme/disabled', version: '1.0.0', installed: true, enabled: false },
      { name: '@acme/no-client', version: '1.0.0', installed: true, enabled: true },
    ],
    (name) => manifests[name] ?? null,
  );
  assert.equal(result.entries.length, 2);
  assert.equal(result.entries.find((entry) => entry.plugin === '@acme/enabled').bridgeUnavailable, false);
  assert.equal(result.entries.find((entry) => entry.plugin === '@acme/no-client').bridgeUnavailable, true);
  assert.equal(result.invalid.length, 0);
});
