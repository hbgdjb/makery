import test from 'node:test';
import assert from 'node:assert/strict';
import { WorkspaceBridge } from '../lib/workspace-bridge.js';

function fakeBridge(overrides = {}) {
  const registry = {
    list: () => [
      {
        id: 'w1',
        path: '/data/workspace/a',
        title: '工作区 A',
        sessionIds: ['s1', 's2'],
        createdAt: '2026-11-20T00:00:00.000Z',
        updatedAt: '2026-11-20T01:00:00.000Z',
      },
    ],
    archivedSessionIds: ['s2'],
    pinnedSessionIds: ['s1'],
  };
  const calls = [];
  const controller = {
    async pinSession(request) {
      calls.push(['pinSession', request]);
      return { pinnedSessionIds: ['s1'] };
    },
    async unpinSession(request) {
      calls.push(['unpinSession', request]);
      return { pinnedSessionIds: [] };
    },
    async archiveSession(request) {
      calls.push(['archiveSession', request]);
      return { archivedSessionIds: [request.sessionId] };
    },
    async unarchiveSession(request) {
      calls.push(['unarchiveSession', request]);
      return { archivedSessionIds: [] };
    },
    async rename(request) {
      calls.push(['rename', request]);
      return { workspace: { workspaceId: request.workspaceId, title: request.title } };
    },
    async delete(request) {
      calls.push(['delete', request]);
      return { deleted: true };
    },
    ...overrides,
  };
  const ctx = {
    reflect: {
      get(name) {
        if (name === 'workspaceRegistry') return registry;
        if (name === 'workspaceController') return controller;
        return undefined;
      },
    },
  };
  return { bridge: new WorkspaceBridge(ctx), calls };
}

test('workspace.list returns the registry baseline and pin/archive sets', () => {
  const { bridge } = fakeBridge();
  assert.deepEqual(bridge.list(), {
    items: [
      {
        workspaceId: 'w1',
        path: '/data/workspace/a',
        title: '工作区 A',
        sessionIds: ['s1', 's2'],
        createdAt: '2026-11-20T00:00:00.000Z',
        updatedAt: '2026-11-20T01:00:00.000Z',
      },
    ],
    archivedSessionIds: ['s2'],
    pinnedSessionIds: ['s1'],
  });
});

test('pin and archive forward the session and return the new sets', async () => {
  const { bridge, calls } = fakeBridge();
  assert.deepEqual(await bridge.pinSession('s1'), { pinnedSessionIds: ['s1'] });
  assert.deepEqual(await bridge.unpinSession('s1'), { pinnedSessionIds: [] });
  assert.deepEqual(await bridge.archiveSession('s2', false), {
    archivedSessionIds: ['s2'],
  });
  assert.deepEqual(calls, [
    ['pinSession', { sessionId: 's1' }],
    ['unpinSession', { sessionId: 's1' }],
    ['archiveSession', { sessionId: 's2' }],
  ]);
});

test('archive forwards stopActivity when the phone confirmed stopping', async () => {
  const { bridge, calls } = fakeBridge();
  await bridge.archiveSession('s2', true);
  assert.deepEqual(calls[0], ['archiveSession', { sessionId: 's2', stopActivity: true }]);
});

test('active sessions map to SESSION_ACTIVE so the phone can confirm stopping', async () => {
  const { bridge } = fakeBridge({
    async archiveSession() {
      const error = new Error('session s2 is active');
      error.code = 'workspace/session-active';
      error.activity = [{ kind: 'running' }];
      throw error;
    },
  });
  await assert.rejects(
    () => bridge.archiveSession('s2', false),
    (error) => {
      assert.equal(error.code, 'SESSION_ACTIVE');
      assert.deepEqual(error.details.activity, [{ kind: 'running' }]);
      return true;
    },
  );
});

test('workspace rename and delete stay on the controller', async () => {
  const { bridge, calls } = fakeBridge();
  await bridge.rename('w1', '  新名字  ');
  assert.deepEqual(await bridge.delete('w1'), { deleted: true });
  assert.deepEqual(calls, [
    ['rename', { workspaceId: 'w1', title: '新名字' }],
    ['delete', { workspaceId: 'w1' }],
  ]);
});
