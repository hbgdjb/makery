import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PluginBridge } from '../lib/plugin-bridge.js';

function harness() {
  const broadcasts = [];
  const handlers = new Map();
  let installResolve;
  let installReject;
  let removeResolve;
  let updateResolve;
  const installCalls = [];
  const removeCalls = [];
  const updateCalls = [];
  let savedIndexes = null;

  const manager = {
    ownerContext: {
      on(name, callback) {
        handlers.set(name, callback);
        return () => handlers.delete(name);
      },
    },
    installBundle(spec, options) {
      installCalls.push({ spec, options });
      return new Promise((resolve, reject) => {
        installResolve = resolve;
        installReject = reject;
      });
    },
    removeBundle(name) {
      removeCalls.push(name);
      return new Promise((resolve) => {
        removeResolve = resolve;
      });
    },
    updateBundle(name, version, options) {
      updateCalls.push({ name, version, options });
      return new Promise((resolve) => {
        updateResolve = resolve;
      });
    },
    cancelInstall(operationId) {
      return Promise.resolve({ status: operationId === 'op_missing' ? 'not-running' : 'cancelled' });
    },
    inspect(spec, options) {
      return Promise.resolve({ status: 'accepted', name: spec, options });
    },
    readBundleDetail(name, language) {
      return Promise.resolve({ status: 'found', name, language, markdown: '# Hello' });
    },
    registries() {
      return Promise.resolve({ registry: 'https://registry.npmjs.org/' });
    },
    listVersions(name) {
      return Promise.resolve({
        status: 'listed',
        installed: '1.0.0',
        versions: [{ version: '1.1.0' }],
      });
    },
  };

  const market = {
    listIndexes() {
      return Promise.resolve([{ url: 'https://example.com/index.json' }]);
    },
    setIndexes(urls) {
      savedIndexes = urls;
      return Promise.resolve({ saved: true, urls });
    },
    search(url, query) {
      return Promise.resolve({ url, query, plugins: [], total: 0 });
    },
    readEntryDetail(url, name, version, language, options) {
      return Promise.resolve({
        status: 'found',
        url,
        name,
        version,
        language,
        options,
        markdown: '# Entry',
      });
    },
  };

  const bridge = new PluginBridge(
    { pluginManager: manager, pluginMarket: market },
    {},
    mkdtempSync(join(tmpdir(), 'dsh-plugin-bridge-')),
    {
      emit: (event, data) => broadcasts.push({ event, data }),
      log: () => undefined,
    },
  );

  return {
    bridge,
    broadcasts,
    handlers,
    manager,
    market,
    installCalls,
    removeCalls,
    updateCalls,
    savedIndexes: () => savedIndexes,
    resolveInstall: (value) => installResolve(value),
    rejectInstall: (error) => installReject(error),
    resolveRemove: (value) => removeResolve(value),
    resolveUpdate: (value) => updateResolve(value),
  };
}

async function tick() {
  await new Promise((resolve) => setTimeout(resolve, 0));
  await new Promise((resolve) => setTimeout(resolve, 0));
}

test('install starts an operation, forwards the request id and succeeds', async () => {
  const h = harness();
  const { operation } = await h.bridge.install({ spec: '@scope/pkg@1.2.3' });

  assert.equal(operation.state, 'running');
  assert.equal(operation.kind, 'install');
  assert.equal(h.installCalls.length, 1);
  assert.equal(h.installCalls[0].options.requestId, operation.operationId);
  assert.equal(h.installCalls[0].options.enabled, true);
  assert.equal(h.installCalls[0].options.saveExact, true);
  assert.ok(
    h.broadcasts.some(
      (entry) => entry.event === 'plugin.operation' && entry.data.state === 'running',
    ),
  );

  h.resolveInstall({
    changed: true,
    application: 'applied',
    stage: 'enable',
    target: '@scope/pkg',
    bundle: '@scope/pkg',
    version: '1.2.3',
  });
  await tick();

  const snapshot = h.bridge.operation(operation.operationId);
  assert.equal(snapshot.state, 'success');
  assert.equal(snapshot.application, 'applied');
  assert.equal(snapshot.bundle, '@scope/pkg');
  assert.equal(snapshot.version, '1.2.3');
  assert.equal(h.bridge.lastOperation().operationId, operation.operationId);
  assert.equal(h.handlers.size, 0);
  assert.ok(
    h.broadcasts.some(
      (entry) => entry.event === 'plugin.operation' && entry.data.state === 'success',
    ),
  );
});

test('install reports restartRequired without failing', async () => {
  const h = harness();
  const { operation } = await h.bridge.install({ spec: '@scope/pkg@1.2.3' });
  h.resolveInstall({
    changed: true,
    application: 'restart-required',
    restartReason: 'no-hmr',
    stage: 'enable',
    target: '@scope/pkg',
    bundle: '@scope/pkg',
    version: '1.2.3',
  });
  await tick();

  const snapshot = h.bridge.operation(operation.operationId);
  assert.equal(snapshot.state, 'success');
  assert.equal(snapshot.restartRequired, true);
  assert.match(snapshot.message, /重启/);
});

test('install result failure keeps the error code and output tail', async () => {
  const h = harness();
  const { operation } = await h.bridge.install({ spec: '@scope/pkg@1.2.3' });
  h.resolveInstall({
    changed: false,
    application: 'failed',
    stage: 'install',
    target: '@scope/pkg',
    error: { code: 'incompatible-version', diagnostic: 'needs dsh 0.3' },
    packageResult: { output: `line 1\n${'x'.repeat(2500)}` },
  });
  await tick();

  const snapshot = h.bridge.operation(operation.operationId);
  assert.equal(snapshot.state, 'failed');
  assert.equal(snapshot.errorCode, 'incompatible-version');
  assert.equal(snapshot.errorMessage, 'needs dsh 0.3');
  assert.ok(snapshot.output.length <= 2000);
});

test('a rejected install becomes a failed operation', async () => {
  const h = harness();
  const { operation } = await h.bridge.install({ spec: '@scope/pkg@1.2.3' });
  h.rejectInstall(new Error('pnpm missing'));
  await tick();

  const snapshot = h.bridge.operation(operation.operationId);
  assert.equal(snapshot.state, 'failed');
  assert.equal(snapshot.errorMessage, 'pnpm missing');
});

test('install progress events update the operation step', async () => {
  const h = harness();
  const { operation } = await h.bridge.install({ spec: '@scope/pkg@1.2.3' });
  const handler = h.handlers.get('plugin-manager/install-state');
  assert.equal(typeof handler, 'function');
  handler({
    requestId: operation.operationId,
    phase: 'installing',
    attempt: { index: 1, total: 2, registry: 'https://registry.npmjs.org/' },
  });
  const snapshot = h.bridge.operation(operation.operationId);
  assert.match(snapshot.step, /1\/2/);
  assert.ok(
    h.broadcasts.some(
      (entry) => entry.data.operationId === operation.operationId && /1\/2/.test(entry.data.step),
    ),
  );
  h.resolveInstall({ changed: true, application: 'applied', target: '@scope/pkg' });
  await tick();
});

test('uninstall and update use the native manager and normalise nested results', async () => {
  const h = harness();
  const remove = await h.bridge.uninstall({ name: '@scope/pkg' });
  assert.equal(remove.operation.kind, 'uninstall');
  assert.deepEqual(h.removeCalls, ['@scope/pkg']);
  h.resolveRemove({ changed: true, application: 'applied', target: '@scope/pkg' });
  await tick();
  assert.equal(h.bridge.operation(remove.operation.operationId).state, 'success');

  const update = await h.bridge.update({ name: '@scope/pkg', version: '1.1.0' });
  assert.equal(update.operation.kind, 'update');
  assert.deepEqual(h.updateCalls.map((call) => call.name), ['@scope/pkg']);
  assert.equal(h.updateCalls[0].options.requestId, update.operation.operationId);
  h.resolveUpdate({
    from: '1.0.0',
    to: '1.1.0',
    step: 'install',
    result: {
      changed: true,
      application: 'applied',
      bundle: '@scope/pkg',
      version: '1.1.0',
    },
  });
  await tick();
  const snapshot = h.bridge.operation(update.operation.operationId);
  assert.equal(snapshot.state, 'success');
  assert.equal(snapshot.version, '1.1.0');
});

test('cancel delegates to cancelInstall', async () => {
  const h = harness();
  assert.deepEqual(await h.bridge.cancel({ operationId: 'op_1' }), { status: 'cancelled' });
  assert.deepEqual(await h.bridge.cancel({ operationId: 'op_missing' }), {
    status: 'not-running',
  });
});

test('invalid targets are rejected before touching the manager', async () => {
  const h = harness();
  await assert.rejects(() => h.bridge.install({ spec: '   ' }), /spec/);
  await assert.rejects(() => h.bridge.install({ spec: '-evil' }), /不能以 - 开头/);
  await assert.rejects(() => h.bridge.uninstall({ name: 'bad name' }), /包名无效/);
  await assert.rejects(() => h.bridge.update({ name: '@scope/pkg', version: 'v 1' }), /版本无效/);
  assert.equal(h.installCalls.length, 0);
});

test('detail, inspect, registries and updates delegate to native services', async () => {
  const h = harness();
  const detail = await h.bridge.detail({ name: '@scope/pkg' });
  assert.equal(detail.markdown, '# Hello');
  assert.equal(detail.language, 'zh');

  const inspect = await h.bridge.inspect({
    spec: '@scope/pkg@1.2.3',
    registry: 'https://registry.npmjs.org/',
  });
  assert.equal(inspect.status, 'accepted');

  const registries = await h.bridge.registries();
  assert.equal(registries.registry, 'https://registry.npmjs.org/');

  const updates = await h.bridge.checkUpdates({
    names: ['@scope/pkg', '@scope/pkg', 'bad name', '@scope/other'],
  });
  assert.deepEqual(
    updates.updates.map((item) => item.name),
    ['@scope/other', '@scope/pkg'],
  );
  assert.ok(updates.updates.every((item) => item.result?.status === 'listed'));
});

test('index and catalog methods validate and delegate to pluginMarket', async () => {
  const h = harness();
  const indexes = await h.bridge.indexes();
  assert.equal(indexes.length, 1);

  const saved = await h.bridge.setIndexes({
    urls: ['https://example.com/a.json', 'https://example.com/a.json'],
  });
  assert.deepEqual(saved.urls, ['https://example.com/a.json']);
  assert.deepEqual(h.savedIndexes(), ['https://example.com/a.json']);

  await assert.rejects(
    h.bridge.setIndexes({ urls: ['http://example.com/index.json'] }),
    /HTTPS/,
  );
  await assert.rejects(
    h.bridge.setIndexes({ urls: ['https://user:pass@example.com/index.json'] }),
    /凭据/,
  );

  const page = await h.bridge.catalog({
    url: 'https://example.com/a.json',
    query: 'files',
    offset: 2,
    limit: 500,
  });
  assert.deepEqual(page.query, {
    text: 'files',
    offset: 2,
    limit: 100,
    sort: { kind: 'index' },
  });

  const defaults = await h.bridge.catalog({
    url: 'https://example.com/a.json',
  });
  assert.deepEqual(defaults.query, {
    offset: 0,
    limit: 40,
    sort: { kind: 'index' },
  });

  const entry = await h.bridge.entryDetail({
    url: 'https://example.com/a.json',
    name: '@scope/pkg',
    version: '1.2.3',
  });
  assert.equal(entry.markdown, '# Entry');
  assert.equal(entry.language, 'zh');
});
