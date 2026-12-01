import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeConfig } from '../lib/config.js';
import { ApprovalBridge } from '../lib/approvals.js';

function harness(timeoutMs = 5000) {
  const broadcasts = [];
  let handler;
  const config = normalizeConfig({});
  config.security.approvalTimeoutMs = timeoutMs;
  const bridge = new ApprovalBridge(
    {
      on(_name, callback) {
        handler = callback;
        return () => undefined;
      },
    },
    config,
    {
      hasOperator: () => true,
      broadcast: (event, data) => broadcasts.push({ event, data }),
      resolveSessionId: async () => 's1',
      toolInfo: () => ({ name: 'write', arguments: '{"path":"x"}' }),
      log: () => undefined,
    },
  );
  bridge.start();
  return { bridge, broadcasts, approve: (...args) => handler(...args) };
}

const request = {
  toolName: 'write',
  callId: 'call-1',
  reason: 'needs approval',
  agent: { id: 's1' },
};

test('approval decision broadcasts request, notify, and resolved', async () => {
  const { bridge, broadcasts, approve } = harness();
  const pending = approve(request, async () => 'desktop');
  await new Promise((resolve) => setTimeout(resolve, 10));

  const requested = broadcasts.find((entry) => entry.event === 'approval.request');
  assert.ok(requested);
  assert.equal(requested.data.sessionId, 's1');
  assert.equal(requested.data.toolName, 'write');
  assert.ok(broadcasts.some((entry) => entry.event === 'notify' && entry.data.kind === 'approval'));

  assert.equal(bridge.decide(requested.data.approvalId, 'rejected'), true);
  assert.equal(await pending, 'rejected');
  const resolved = broadcasts.find((entry) => entry.event === 'approval.resolved');
  assert.deepEqual(resolved.data, { approvalId: requested.data.approvalId, outcome: 'rejected' });
  await assert.rejects(async () => bridge.decide(requested.data.approvalId, 'rejected'), /不存在|已结束/);
});

test('approval timeout falls through to the desktop and resolves clients', async () => {
  const { broadcasts, approve } = harness(30);
  let desktopCalls = 0;
  // The approval timer is unref'd so a real Host can exit; keep this test alive.
  const keepalive = setInterval(() => {}, 50);
  const result = await approve(request, async () => {
    desktopCalls += 1;
    return 'allowed-once';
  });
  clearInterval(keepalive);
  assert.equal(result, 'allowed-once');
  assert.equal(desktopCalls, 1);
  const resolved = broadcasts.find((entry) => entry.event === 'approval.resolved');
  assert.equal(resolved.data.outcome, 'timeout');
});
