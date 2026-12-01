import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PluginBridge } from '../lib/plugin-bridge.js';

const GATEWAY = '@local/dsh-mobile-gateway';

function harness({ acceptedName = '@scope/pkg', acceptedVersion = '1.2.3' } = {}) {
  const dataDir = mkdtempSync(join(tmpdir(), 'dsh-plugin-policy-'));
  const installCalls = [];
  const manager = {
    ownerContext: {
      on() {
        return () => undefined;
      },
    },
    inspect(spec) {
      return Promise.resolve({
        accepted: {
          name: acceptedName,
          version: acceptedVersion,
          bundle: true,
          spec,
        },
      });
    },
    registries() {
      return Promise.resolve({ registry: 'https://registry.npmjs.org/' });
    },
    listBundles() {
      return Promise.resolve([
        {
          name: GATEWAY,
          availability: 'profile',
          installed: true,
          enabled: true,
          removable: true,
          readOnlyReason: 'management-required',
        },
      ]);
    },
    listPlugins() {
      return Promise.resolve([
        {
          entryId: 'include:dsh-mobile-gateway',
          moduleName: GATEWAY,
          enabled: true,
          readOnlyReason: 'management-required',
        },
      ]);
    },
    installBundle(spec, options) {
      installCalls.push({ spec, options });
      return new Promise(() => undefined);
    },
    removeBundle() {
      return Promise.resolve({ changed: true, application: 'applied' });
    },
    updateBundle() {
      return Promise.resolve({ changed: true, application: 'applied' });
    },
    cancelInstall() {
      return Promise.resolve({ status: 'not-running' });
    },
    readBundleDetail() {
      return Promise.resolve({ status: 'found', markdown: '# x' });
    },
    listVersions() {
      return Promise.resolve({ status: 'listed', versions: [] });
    },
  };
  const bridge = new PluginBridge(
    { pluginManager: manager },
    {},
    dataDir,
    { emit: () => undefined, log: () => undefined },
  );
  return { bridge, dataDir, installCalls };
}

test('advanced sources are rejected until explicitly enabled', async () => {
  const { bridge, installCalls } = harness();
  await assert.rejects(
    bridge.install({ spec: '/tmp/local-plugin', advanced: true }),
    /高级安装来源未开启/,
  );
  assert.equal(installCalls.length, 0);

  bridge.setSettings({ allowAdvancedSources: true });
  const { operation } = await bridge.install({
    spec: '/tmp/local-plugin',
    advanced: true,
  });
  assert.equal(operation.kind, 'install');
  assert.equal(installCalls.length, 1);
  assert.equal(installCalls[0].spec, '/tmp/local-plugin');
});

test('plain installs reject non-registry sources', async () => {
  const { bridge, installCalls } = harness();
  for (const spec of [
    '/tmp/local-plugin',
    'file:/tmp/plugin.tgz',
    'git+https://example.com/repo.git',
    'https://example.com/plugin.tgz',
    './relative',
  ]) {
    await assert.rejects(bridge.install({ spec }), /普通安装只允许/);
  }
  assert.equal(installCalls.length, 0);
});

test('expected name/version must match the preflight result', async () => {
  const { bridge, installCalls } = harness();
  await assert.rejects(
    bridge.install({
      spec: '@scope/pkg@1.2.3',
      expectedName: '@scope/other',
      expectedVersion: '1.2.3',
    }),
    /安装目标不一致/,
  );
  await assert.rejects(
    bridge.install({
      spec: '@scope/pkg@1.2.3',
      expectedName: '@scope/pkg',
      expectedVersion: '9.9.9',
    }),
    /安装版本不一致/,
  );
  assert.equal(installCalls.length, 0);
});

test('protected packages cannot be installed', async () => {
  const { bridge } = harness({ acceptedName: GATEWAY });
  await assert.rejects(
    bridge.install({ spec: GATEWAY, expectedName: GATEWAY }),
    /不能安装受保护组件/,
  );
});

test('gateway cannot be uninstalled or updated', async () => {
  const { bridge } = harness();
  await assert.rejects(bridge.uninstall({ name: GATEWAY }), /不能修改/);
  await assert.rejects(
    bridge.update({ name: GATEWAY, version: '0.1.28' }),
    /不能修改/,
  );
});

test('a custom registry must be in the configured registry list', async () => {
  const { bridge } = harness();
  await assert.rejects(
    bridge.install({
      spec: '@scope/pkg@1.2.3',
      registry: 'https://evil.example.com/',
      expectedName: '@scope/pkg',
      expectedVersion: '1.2.3',
    }),
    /不在 DSH 已配置/,
  );
});

test('only one plugin operation may run at a time', async () => {
  const { bridge } = harness();
  const first = await bridge.install({ spec: '@scope/pkg@1.2.3' });
  assert.equal(first.operation.state, 'running');
  await assert.rejects(
    bridge.install({ spec: '@scope/pkg@1.2.3' }),
    /已有插件操作正在进行/,
  );
});

test('settings and interrupted operations survive a gateway restart', async () => {
  const { bridge, dataDir } = harness();
  bridge.setSettings({ allowAdvancedSources: true });
  await bridge.install({ spec: 'git+https://example.com/repo.git', advanced: true });

  const restarted = new PluginBridge(
    { pluginManager: {} },
    {},
    dataDir,
    { emit: () => undefined, log: () => undefined },
  );
  assert.equal(restarted.settings().allowAdvancedSources, true);
  const last = restarted.lastOperation();
  assert.equal(last?.state, 'failed');
  assert.equal(last?.errorCode, 'OPERATION_INTERRUPTED');
});
