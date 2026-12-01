import test from 'node:test';
import assert from 'node:assert/strict';
import { RpcError, authorize, toWireError } from '../lib/protocol.js';

test('RpcError keeps its code, message, retryable and details', () => {
  const wire = toWireError(
    new RpcError('PLUGIN_PROTECTED', 'blocked', {
      retryable: true,
      details: { bundle: '@local/dsh-mobile-gateway' },
    }),
  );
  assert.deepEqual(wire, {
    code: 'PLUGIN_PROTECTED',
    message: 'blocked',
    retryable: true,
    details: { bundle: '@local/dsh-mobile-gateway' },
  });
});

test('upstream management errors map to stable plugin codes', () => {
  const error = Object.assign(new Error('management-required'), {
    code: 'management-required',
    details: { reason: 'protected' },
  });
  const wire = toWireError(error);
  assert.equal(wire.code, 'PLUGIN_PROTECTED');
  assert.deepEqual(wire.details, { reason: 'protected' });
});

test('market errors preserve their upstream code', () => {
  const error = Object.assign(new Error('fetch failed'), {
    code: 'plugin-market/fetch-failed',
  });
  assert.equal(toWireError(error).code, 'MARKET_FETCH_FAILED');
});

test('authorize rejects unknown methods and insufficient tiers', () => {
  assert.throws(() => authorize('owner', 'unknown.method'), /未知方法/);
  assert.throws(() => authorize('viewer', 'plugins.install'), /需要 owner/);
  assert.doesNotThrow(() => authorize('owner', 'plugins.install'));
});
