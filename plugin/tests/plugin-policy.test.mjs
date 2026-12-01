import test from 'node:test';
import assert from 'node:assert/strict';
import {
  bundleRefusal,
  entryRefusal,
  projectBundle,
  projectEntry,
  redactTarget,
  toggleFailure,
} from '../lib/plugin-policy.js';

test('gateway and management bundles are protected', () => {
  assert.equal(
    bundleRefusal({ name: '@local/dsh-mobile-gateway' }, { action: 'uninstall' }),
    'management-required',
  );
  assert.equal(
    bundleRefusal({ name: '@deepseek-ai/dsh-plugin-manager' }, { action: 'toggle', enabled: false }),
    'management-required',
  );
});

test('required shipped bundles cannot be disabled; optional ones can', () => {
  const required = {
    name: '@deepseek-ai/dsh-base',
    availability: 'installation',
    optional: false,
  };
  assert.equal(bundleRefusal(required, { action: 'toggle', enabled: false }), 'required-bundle');
  assert.equal(bundleRefusal(required, { action: 'toggle', enabled: true }), null);

  const optional = {
    name: '@deepseek-ai/dsh-experimental-agent-team-profile',
    availability: 'installation',
    optional: true,
  };
  assert.equal(bundleRefusal(optional, { action: 'toggle', enabled: false }), null);
});

test('uninstall and update respect removable/updatable', () => {
  assert.equal(
    bundleRefusal({ name: '@scope/pkg', removable: false }, { action: 'uninstall' }),
    'not-removable',
  );
  assert.equal(
    bundleRefusal({ name: '@scope/pkg', updatable: false }, { action: 'update' }),
    'not-updatable',
  );
});

test('kernel entries are read-only; third-party entries are manageable', () => {
  assert.equal(
    entryRefusal({ entryId: 'include:llm', moduleName: '@deepseek-ai/dsh-llm' }),
    'kernel-read-only',
  );
  assert.equal(
    entryRefusal({ entryId: 'include:gw', moduleName: '@local/dsh-mobile-gateway' }),
    'management-required',
  );
  assert.equal(
    entryRefusal({ entryId: 'plugin:x', moduleName: '@scope/tool-x' }),
    null,
  );
});

test('toggle failures are not reported as success', () => {
  assert.equal(toggleFailure({ application: 'applied' }), null);
  assert.equal(toggleFailure({ application: 'restart-required' }), null);
  const failed = toggleFailure({
    application: 'failed',
    error: { code: 'management-required', message: 'no' },
  });
  assert.equal(failed?.code, 'PLUGIN_TOGGLE_FAILED');
  assert.match(failed?.message ?? '', /no/);
  const overridden = toggleFailure({ application: 'overridden' });
  assert.equal(overridden?.code, 'PLUGIN_TOGGLE_OVERRIDDEN');
});

test('projection strips base64 icons and optionally rows', () => {
  const bundle = {
    name: '@scope/pkg',
    meta: { title: 'Pkg', icon: 'data:image/svg+xml;base64,AAAA' },
    rows: [
      {
        rowId: 'row',
        moduleName: '@scope/tool',
        meta: { title: 'Tool', icon: 'data:image/png;base64,BBBB' },
      },
    ],
    overrides: ['x'],
  };
  const projected = projectBundle(bundle, {});
  assert.equal(projected.meta.icon, undefined);
  assert.equal(projected.meta.title, 'Pkg');
  assert.equal(projected.rows[0].meta.icon, undefined);
  assert.deepEqual(projected.overrides, ['x']);

  const compact = projectBundle(bundle, { includeRows: false });
  assert.equal(compact.rows, undefined);
  assert.equal(compact.overrides, undefined);

  const entry = projectEntry({
    entryId: 'plugin:x',
    moduleName: '@scope/x',
    meta: { icon: 'data:image/png;base64,CCCC', title: 'X' },
  });
  assert.equal(entry.meta.icon, undefined);
  assert.equal(entry.meta.title, 'X');
});

test('credentials are redacted from operation targets', () => {
  assert.equal(
    redactTarget('git+https://user:token@example.com/repo.git'),
    'git+https://***@example.com/repo.git',
  );
  assert.equal(
    redactTarget('https://example.com/plugin.tgz?token=secret&v=1'),
    'https://example.com/plugin.tgz?token=***&v=1',
  );
});
