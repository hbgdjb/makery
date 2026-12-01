import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { normalizeConfig } from '../lib/config.js';
import { RpcError } from '../lib/protocol.js';
import { SessionBridge, classifyFollowFailure } from '../lib/session-bridge.js';

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

test('session bridge normalizes snapshot, messages, tools, and assistant deltas', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-bridge-'));
  const config = {
    ...normalizeConfig({}),
    dataDir: dir,
  };

  const frames = [
    {
      type: 'snapshot',
      header: { id: 's1' },
      cursor: 3,
      hasMore: false,
      projections: { asOfSeq: 3, values: {} },
      records: [
        {
          type: 'event',
          event: { type: 'user/message', seq: 1, time: 1000, data: { id: 'u1', source: { kind: 'user' }, content: [{ type: 'text', text: 'hello' }] } },
        },
        {
          type: 'event',
          event: { type: 'assistant/message', seq: 2, time: 2000, data: { message: { id: 'a1', content: [{ type: 'text', text: 'world' }] } } },
        },
        {
          type: 'event',
          event: { type: 'tool/call', seq: 3, time: 2500, data: { callId: 'tc1', name: 'fs_read', arguments: '{"path":"a.txt"}' } },
        },
      ],
    },
    {
      type: 'event',
      event: {
        type: 'tool/result',
        seq: 4,
        time: 3000,
        data: { message: { toolCallId: 'tc1', content: [{ type: 'text', text: 'file body' }] } },
      },
    },
    {
      type: 'assistant-stream',
      frame: {
        type: 'start',
        attemptId: 'at1',
        revision: 1,
        index: 0,
        startedAfterSeq: 4,
        turn: 1,
        step: 1,
      },
    },
    {
      type: 'assistant-stream',
      frame: {
        type: 'chunk',
        attemptId: 'at1',
        revision: 1,
        index: 0,
        chunk: { type: 'text-delta', index: 0, text: 'streamed ' },
      },
    },
    {
      type: 'assistant-stream',
      frame: {
        type: 'chunk',
        attemptId: 'at1',
        revision: 1,
        index: 0,
        chunk: { type: 'text-delta', index: 1, text: 'answer' },
      },
    },
    {
      type: 'assistant-stream',
      frame: {
        type: 'chunk',
        attemptId: 'at1',
        revision: 1,
        index: 1,
        chunk: { type: 'tool-call-delta', index: 1, id: 'tc2', name: 'bash', argumentsDelta: '{"cmd":' },
      },
    },
    {
      type: 'assistant-stream',
      frame: {
        type: 'chunk',
        attemptId: 'at1',
        revision: 1,
        index: 1,
        chunk: { type: 'tool-call-delta', index: 1, id: 'tc2', name: 'bash', argumentsDelta: '"pwd"}' },
      },
    },
    { type: 'event', event: { type: 'turn/end', seq: 5, time: 4000, data: { turn: 1, reason: 'completed' } } },
  ];

  const ctx = {
    sessionController: {
      async list() {
        return { items: [{ sessionId: 's1', updatedAt: 1, running: false, blank: false, projections: { values: { title: 'Demo' } } }] };
      },
      follow() {
        return (async function* () {
          for (const frame of frames) {
            await sleep(2);
            yield frame;
          }
        })();
      },
    },
  };

  const events = [];
  const bridge = new SessionBridge(ctx, config, {
    emit: (event, data) => events.push({ event, data }),
    log: () => undefined,
  });
  const handle = bridge.follow('s1');
  await sleep(200);
  handle.unsubscribe();

  const names = events.map((entry) => entry.event);
  assert.ok(names.includes('session.snapshot'));
  assert.ok(names.includes('session.tool'));
  assert.ok(names.includes('session.turn'));

  const snapshot = events.find((entry) => entry.event === 'session.snapshot').data;
  assert.equal(snapshot.items.length, 3);
  assert.equal(snapshot.items[0].data.role, 'user');
  assert.equal(snapshot.items[1].data.text, 'world');
  assert.equal(snapshot.items[2].data.name, 'fs_read');

  const result = events.find((entry) => entry.event === 'session.tool' && entry.data.phase === 'result');
  assert.equal(result.data.result, 'file body');
  assert.equal(result.data.name, 'fs_read');

  const deltas = events.filter(
    (entry) =>
      entry.event === 'session.assistant' &&
      entry.data.phase === 'chunk' &&
      entry.data.kind === 'text',
  );
  assert.equal(deltas.length, 1, 'text deltas should be coalesced');
  assert.equal(deltas.map((entry) => entry.data.delta).join(''), 'streamed answer');

  const toolDeltas = events.filter(
    (entry) => entry.event === 'session.assistant' && entry.data.kind === 'tool-call',
  );
  assert.equal(toolDeltas.length, 1, 'tool-call deltas should be coalesced');
  assert.equal(toolDeltas[0].data.delta, '{"cmd":"pwd"}');

  const list = await bridge.list();
  assert.equal(list.items[0].title, 'Demo');
});

test('model configure normalizes the endpoint and isolates credentials', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-model-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const credentials = new Map();
  const updates = [];
  const ctx = {
    settings: {
      async update(key, value) {
        updates.push({ key, value });
      },
    },
    credentials: {
      async set(key, value) {
        credentials.set(key, value);
      },
      async unset(key) {
        credentials.delete(key);
      },
      async resolve(key) {
        return credentials.has(key) ? { value: credentials.get(key) } : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });

  const saved = await bridge.configureModel({
    preset: 'deepseek',
    name: 'DeepSeek',
    baseURL: ' https://api.deepseek.com/v1/chat/completions/ ',
    api: 'openai-completions',
    model: 'deepseek-chat',
    models: ['deepseek-chat', 'deepseek-chat'],
    apiKey: 'key-A',
    reuseModelKeyForSearch: true,
    vision: true,
  });
  assert.equal(saved.credentialsApplied, true);
  assert.equal(saved.keyApplied, true);
  assert.equal(saved.vision, true);
  assert.equal(credentials.get('DSH_MODEL_API_KEY'), 'key-A');
  assert.equal(credentials.get('DEEPSEEK_API_KEY'), 'key-A');
  const providerUpdate = updates.find((item) => item.key === 'llm-pi-ai');
  assert.equal(
    providerUpdate.value.providers.local.baseURL,
    'https://api.deepseek.com/v1',
  );
  assert.equal(
    providerUpdate.value.providers.local.models.length,
    1,
    'duplicate model ids should collapse',
  );
  assert.deepEqual(
    providerUpdate.value.providers.local.models[0].input,
    ['text', 'image'],
    'vision models must declare image input',
  );

  const defaulted = await bridge.configureModel({
    preset: 'openai',
    name: 'OpenAI',
    baseURL: 'https://api.openai.com/v1',
    api: 'openai-completions',
    model: 'gpt-4.1',
    models: ['gpt-4.1'],
    clearModelKey: true,
    clearSearchKey: true,
  });
  assert.equal(defaulted.vision, true, 'vision defaults on when omitted');
  const defaultUpdate = updates.filter((item) => item.key === 'llm-pi-ai').at(-1);
  assert.deepEqual(
    defaultUpdate.value.providers.local.models[0].input,
    ['text', 'image'],
    'default vision declares image input',
  );
  assert.equal(credentials.has('DSH_MODEL_API_KEY'), false);
  assert.equal(credentials.has('DEEPSEEK_API_KEY'), false);

  await assert.rejects(
    () =>
      bridge.configureModel({
        preset: 'deepseek',
        name: 'DeepSeek',
        baseURL: 'https://api.deepseek.com/v1',
        api: 'openai-completions',
        model: 'not-in-list',
        models: ['deepseek-chat'],
        modelsSource: 'provider',
      }),
    (error) => error.code === 'MODEL_NOT_FOUND',
  );

  await assert.rejects(
    () =>
      bridge.configureModel({
        preset: 'custom',
        baseURL: 'ftp://example.com/v1',
        api: 'openai-completions',
        model: 'x',
      }),
    (error) => error.code === 'BAD_REQUEST',
  );
});

test('saved key reuse only skips restart when the running host owns it', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-model-active-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const credentials = new Map([
    ['DSH_MODEL_API_KEY', 'key-A'],
    ['DEEPSEEK_API_KEY', 'key-A'],
  ]);
  const updates = [];
  const ctx = {
    settings: {
      async update(key, value) {
        updates.push({ key, value });
      },
    },
    credentials: {
      async set(key, value) {
        credentials.set(key, value);
      },
      async unset(key) {
        credentials.delete(key);
      },
      async resolve(key) {
        return credentials.has(key) ? { value: credentials.get(key) } : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  const base = {
    preset: 'deepseek',
    name: 'DeepSeek',
    baseURL: 'https://api.deepseek.com/v1',
    api: 'openai-completions',
    model: 'deepseek-chat',
    models: ['deepseek-chat', 'deepseek-reasoner'],
    useSavedKey: true,
    useSavedSearchKey: true,
  };

  const active = await bridge.configureModel({
    ...base,
    savedKeyActive: true,
    savedSearchKeyActive: true,
  });
  assert.equal(active.requiresRestart, false);
  assert.equal(credentials.get('DSH_MODEL_API_KEY'), 'key-A');
  assert.equal(credentials.get('DEEPSEEK_API_KEY'), 'key-A');

  const inactive = await bridge.configureModel({
    ...base,
    savedKeyActive: false,
    savedSearchKeyActive: false,
  });
  assert.equal(inactive.requiresRestart, true);
  // The next launch rebuilds both refs from Native prefs; a managed copy left
  // behind would shadow the launch environment after the restart.
  assert.equal(credentials.has('DSH_MODEL_API_KEY'), false);
  assert.equal(credentials.has('DEEPSEEK_API_KEY'), false);

  const searchInactive = await bridge.configureModel({
    ...base,
    savedKeyActive: true,
    savedSearchKeyActive: false,
  });
  assert.equal(searchInactive.requiresRestart, true);

  const vision = await bridge.configureModel({
    ...base,
    apiKey: 'key-A',
    useSavedKey: false,
    useSavedSearchKey: false,
    model: 'deepseek-chat',
    models: ['deepseek-chat', 'deepseek-reasoner'],
    vision: true,
  });
  assert.equal(vision.requiresRestart, false);
  const visionUpdate = updates
    .filter((item) => item.key === 'llm-pi-ai')
    .at(-1).value.providers.local.models;
  assert.deepEqual(
    visionUpdate.find((item) => item.id === 'deepseek-chat').input,
    ['text', 'image'],
  );
  assert.equal(
    visionUpdate.find((item) => item.id === 'deepseek-reasoner').input,
    undefined,
    'only the selected model declares image input',
  );

  await bridge.configureModel({
    ...base,
    useSavedKey: false,
    useSavedSearchKey: false,
    revokeModelKey: true,
    revokeSearchKey: true,
  });
  assert.equal(credentials.has('DSH_MODEL_API_KEY'), false);
  assert.equal(credentials.has('DEEPSEEK_API_KEY'), false);
});

test('active saved key drops a managed value that shadows the launch env', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-model-shadow-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const stored = new Map([
    ['DSH_MODEL_API_KEY', 'key-stale'],
    ['DEEPSEEK_API_KEY', 'key-stale'],
  ]);
  const ctx = {
    settings: { async update() {} },
    credentials: {
      async set(ref, value) {
        stored.set(ref, value);
      },
      async unset(ref) {
        stored.delete(ref);
      },
      async resolve(ref) {
        return stored.has(ref)
          ? { value: stored.get(ref), source: 'file' }
          : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  process.env.DSH_MODEL_API_KEY = 'key-env';
  process.env.DEEPSEEK_API_KEY = 'key-env';
  try {
    const result = await bridge.configureModel({
      preset: 'deepseek',
      name: 'DeepSeek',
      baseURL: 'https://api.deepseek.com/v1',
      api: 'openai-completions',
      model: 'deepseek-chat',
      models: ['deepseek-chat'],
      useSavedKey: true,
      useSavedSearchKey: true,
      savedKeyActive: true,
      savedSearchKeyActive: true,
    });
    assert.equal(result.requiresRestart, false);
    assert.equal(
      stored.has('DSH_MODEL_API_KEY'),
      false,
      'the launch key must win over the stale managed value',
    );
    assert.equal(stored.has('DEEPSEEK_API_KEY'), false);
  } finally {
    delete process.env.DSH_MODEL_API_KEY;
    delete process.env.DEEPSEEK_API_KEY;
  }
});

test('revoking a launch-env key forces a restart', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-model-revoke-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const stored = new Map([
    ['DSH_MODEL_API_KEY', 'key-env'],
    ['DEEPSEEK_API_KEY', 'key-env'],
  ]);
  const ctx = {
    settings: { async update() {} },
    credentials: {
      async set(ref, value) {
        stored.set(ref, value);
      },
      async unset(ref) {
        stored.delete(ref);
      },
      async resolve(ref) {
        return stored.has(ref)
          ? { value: stored.get(ref), source: 'file' }
          : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  process.env.DSH_MODEL_API_KEY = 'key-env';
  process.env.DEEPSEEK_API_KEY = 'key-env';
  try {
    const result = await bridge.configureModel({
      preset: 'custom',
      name: 'Custom',
      baseURL: 'https://api.example.com/v1',
      api: 'openai-completions',
      model: 'model-a',
      models: ['model-a'],
      useSavedKey: false,
      useSavedSearchKey: false,
      revokeModelKey: true,
      revokeSearchKey: true,
    });
    assert.equal(result.requiresRestart, true);
    assert.equal(stored.has('DSH_MODEL_API_KEY'), false);
    assert.equal(stored.has('DEEPSEEK_API_KEY'), false);
  } finally {
    delete process.env.DSH_MODEL_API_KEY;
    delete process.env.DEEPSEEK_API_KEY;
  }
});

test('TeleAI model entries carry role and thinking compatibility', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-teleai-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const credentials = new Map();
  const updates = [];
  const ctx = {
    settings: {
      async update(key, value) {
        updates.push({ key, value });
      },
    },
    credentials: {
      async set(key, value) {
        credentials.set(key, value);
      },
      async unset(key) {
        credentials.delete(key);
      },
      async resolve(key) {
        return credentials.has(key) ? { value: credentials.get(key) } : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });

  await bridge.configureModel({
    preset: 'teleai',
    name: '天翼AI / 星辰',
    baseURL: 'https://api-maas.teleai.com.cn/v1',
    api: 'openai-completions',
    model: 'Xing4.1-Preview',
    models: ['Xing4.1-Preview', 'TeleChat3-438B-A24B'],
    apiKey: 'key-A',
    vision: false,
  });
  const update = updates.filter((item) => item.key === 'llm-pi-ai').at(-1);
  const entry = update.value.providers.local.models[0];
  assert.deepEqual(entry.compat, {
    supportsDeveloperRole: false,
    supportsStore: false,
    supportsReasoningEffort: false,
    thinkingFormat: 'qwen',
  });
  assert.equal(entry.input, undefined);
});

test('turn errors are structured and auto-repair prompts stay hidden', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-repair-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const frames = [
    {
      type: 'snapshot',
      header: { id: 's1' },
      cursor: 2,
      hasMore: false,
      projections: { asOfSeq: 2, values: {} },
      records: [
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 1,
            time: 1000,
            data: {
              id: 'u-hidden',
              source: { kind: 'user' },
              content: [{ type: 'text', text: '[[dsh:auto-repair]] retry tool call' }],
            },
          },
        },
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 2,
            time: 1001,
            data: {
              id: 'u-visible',
              source: { kind: 'user' },
              content: [{ type: 'text', text: 'hello' }],
            },
          },
        },
      ],
    },
    {
      type: 'event',
      event: {
        type: 'turn/end',
        seq: 3,
        time: 2000,
        data: {
          turn: 1,
          reason: {
            kind: 'error',
            error: {
              code: 'MALFORMED_RESPONSE',
              message: 'Tool call "read": MULTIPLE_JSON: read returned two different JSON values',
            },
          },
        },
      },
    },
  ];
  const ctx = {
    sessionController: {
      follow() {
        return (async function* () {
          for (const frame of frames) {
            await sleep(1);
            yield frame;
          }
        })();
      },
    },
  };
  const events = [];
  const bridge = new SessionBridge(ctx, config, {
    emit: (event, data) => events.push({ event, data }),
    log: () => undefined,
  });
  const handle = bridge.follow('s1');
  await sleep(50);
  handle.unsubscribe();

  const snapshot = events.find((entry) => entry.event === 'session.snapshot').data;
  assert.deepEqual(
    snapshot.items.map((item) => item.data.text),
    ['hello'],
    'auto-repair prompt must not reach the phone transcript',
  );
  const error = events.find((entry) => entry.event === 'session.error');
  assert.equal(error.data.recoverable, true);
  assert.equal(error.data.failure.class, 'MULTIPLE_JSON');
  assert.equal(error.data.failure.tool, 'read');
  assert.equal(error.data.failure.retryable, true);
});

test('session bridge flattens the reconnect assistant baseline', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-baseline-'));
  const config = {
    ...normalizeConfig({}),
    dataDir: dir,
  };
  const frames = [
    {
      type: 'snapshot',
      header: { id: 's1' },
      cursor: 5,
      hasMore: false,
      projections: { asOfSeq: 5, values: {} },
      records: [],
      assistantStream: {
        revision: 7,
        activeAttempt: {
          attemptId: 'at-live',
          startedAfterSeq: 3,
          turn: 1,
          step: 2,
          nextIndex: 4,
          stream: [
            {
              type: 'text-chunks',
              time0: 1000,
              index: 0,
              dt: [10],
              texts: ['Hello ', 'world'],
            },
            {
              type: 'reasoning-chunks',
              time0: 1100,
              index: 1,
              dt: [],
              texts: ['thinking '],
            },
            {
              type: 'chunk',
              time: 1200,
              chunk: { type: 'text-delta', index: 2, text: '!' },
            },
          ],
        },
      },
    },
  ];
  const ctx = {
    sessionController: {
      follow() {
        return (async function* () {
          for (const frame of frames) {
            await sleep(1);
            yield frame;
          }
        })();
      },
    },
  };
  const events = [];
  const bridge = new SessionBridge(ctx, config, {
    emit: (event, data) => events.push({ event, data }),
    log: () => undefined,
  });
  const handle = bridge.follow('s1');
  await sleep(50);
  handle.unsubscribe();

  const baseline = events.find(
    (entry) => entry.event === 'session.assistant' && entry.data.phase === 'start',
  );
  assert.ok(baseline, 'baseline start should be emitted');
  assert.equal(baseline.data.attemptId, 'at-live');
  assert.equal(baseline.data.revision, 7);
  assert.equal(baseline.data.baseline.text, 'Hello world!');
  assert.equal(baseline.data.baseline.reasoning, 'thinking ');
});

test('prompt defaults to steer only while the session is running', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-prompt-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const calls = [];
  const ctx = {
    sessionController: {
      async prompt(request) {
        calls.push(request);
        return { accepted: true };
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });

  const idle = await bridge.prompt({ sessionId: 's1', text: 'first', requestId: 'req-idle' });
  assert.equal(calls.at(-1).mode, 'queue');
  assert.deepEqual(idle, { accepted: true, requestId: 'req-idle', delivery: 'queue' });

  bridge.markRunning('s1', true);
  const steering = await bridge.prompt({ sessionId: 's1', text: 'change X', requestId: 'req-steer' });
  assert.equal(calls.at(-1).mode, 'steer');
  assert.deepEqual(steering, { accepted: true, requestId: 'req-steer', delivery: 'steer' });

  const explicit = await bridge.prompt({
    sessionId: 's1',
    text: 'next task',
    requestId: 'req-queue',
    delivery: 'queue',
  });
  assert.equal(calls.at(-1).mode, 'queue');
  assert.deepEqual(explicit, { accepted: true, requestId: 'req-queue', delivery: 'queue' });
  assert.equal(explicit.fallback, undefined);
});

test('prompt falls back to queue only when steer is rejected as unsupported', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-fallback-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const modes = [];
  let failFirst = true;
  const ctx = {
    sessionController: {
      async prompt(request) {
        modes.push(request.mode);
        if (request.mode === 'steer' && failFirst) {
          failFirst = false;
          throw new RpcError('session/steer-unavailable', 'steering is unavailable');
        }
        return { accepted: true };
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  bridge.markRunning('s1', true);

  const ack = await bridge.prompt({ sessionId: 's1', text: 'focus', requestId: 'req-1' });
  assert.deepEqual(modes, ['steer', 'queue']);
  assert.deepEqual(ack, {
    accepted: true,
    requestId: 'req-1',
    delivery: 'queue',
    fallback: true,
  });
});

test('prompt does not retry an ambiguous transport failure', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-ambiguous-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  let calls = 0;
  const ctx = {
    sessionController: {
      async prompt() {
        calls += 1;
        throw new RpcError('UPSTREAM', 'socket hang up', { retryable: true });
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  bridge.markRunning('s1', true);

  await assert.rejects(
    () => bridge.prompt({ sessionId: 's1', text: 'focus', requestId: 'req-1' }),
    /socket hang up/,
  );
  assert.equal(calls, 1, 'ambiguous failures must not be delivered twice');
});

test('only source.kind=user reaches the phone transcript', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-source-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const frames = [
    {
      type: 'snapshot',
      header: { id: 's1' },
      cursor: 6,
      hasMore: false,
      projections: { asOfSeq: 6, values: {} },
      records: [
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 1,
            time: 1000,
            data: {
              id: 'u1',
              source: { kind: 'user', rpcId: 'req-1' },
              content: [{ type: 'text', text: 'human prompt' }],
            },
          },
        },
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 2,
            time: 1100,
            data: {
              id: 'u2',
              source: { kind: 'runtime-context' },
              content: [{ type: 'text', text: 'injected context' }],
            },
          },
        },
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 3,
            time: 1200,
            data: {
              id: 'u3',
              source: { kind: 'time-context' },
              content: [{ type: 'text', text: 'Time sampled while preparing turn 1' }],
            },
          },
        },
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 4,
            time: 1250,
            data: {
              id: 'u4',
              source: { kind: 'model-selection' },
              content: [{ type: 'text', text: '[model changed: a → b]' }],
            },
          },
        },
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 5,
            time: 1300,
            data: {
              id: 'u5',
              source: { kind: 'future-plugin' },
              content: [{ type: 'text', text: 'unknown source' }],
            },
          },
        },
        {
          type: 'event',
          event: {
            type: 'user/message',
            seq: 6,
            time: 1350,
            data: {
              id: 'u6',
              content: [{ type: 'text', text: 'missing source' }],
            },
          },
        },
      ],
    },
  ];
  const ctx = {
    sessionController: {
      follow() {
        return (async function* () {
          for (const frame of frames) {
            await sleep(1);
            yield frame;
          }
        })();
      },
    },
  };
  const events = [];
  const logs = [];
  const bridge = new SessionBridge(ctx, config, {
    emit: (event, data) => events.push({ event, data }),
    log: (level, message) => logs.push(`${level}:${message}`),
  });
  const handle = bridge.follow('s1');
  await sleep(30);
  handle.unsubscribe();

  const snapshot = events.find((entry) => entry.event === 'session.snapshot').data;
  assert.equal(snapshot.items.length, 1);
  assert.equal(snapshot.items[0].data.requestId, 'req-1');
  assert.equal(snapshot.items[0].data.sourceKind, 'user');
  for (const kind of [
    'runtime-context',
    'time-context',
    'model-selection',
    'future-plugin',
    'undefined',
  ]) {
    assert.ok(
      logs.some((line) => line.includes(`source.kind=${kind}`)),
      `dropped ${kind} should be logged`,
    );
  }
});

test('follow ready resolves on the first snapshot and reports liveness', async () => {
  const config = {
    ...normalizeConfig({}),
    dataDir: fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-ready-')),
  };
  const ctx = {
    sessionController: {
      follow() {
        return (async function* () {
          await sleep(5);
          yield { type: 'snapshot', header: { id: 's1' }, cursor: 0, records: [] };
          await sleep(500);
        })();
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, { emit: () => undefined, log: () => undefined });
  const handle = bridge.follow('s1');
  assert.equal(handle.isActive(), true);
  await handle.ready;
  assert.equal(handle.isActive(), true);
  handle.unsubscribe();
  assert.equal(handle.isActive(), false);
});

test('follow ready rejects with the classified cold-read failure', async () => {
  const config = {
    ...normalizeConfig({}),
    dataDir: fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-corrupt-')),
  };
  const ctx = {
    sessionController: {
      follow() {
        return (async function* () {
          throw Object.assign(
            new Error('stored session "s1" is corrupt: empty or header-less'),
            { code: 'SESSION_QUERY_CORRUPT_SESSION' },
          );
        })();
      },
    },
  };
  const events = [];
  const bridge = new SessionBridge(ctx, config, {
    emit: (event, data) => events.push({ event, data }),
    log: () => undefined,
  });
  const handle = bridge.follow('s1');
  await assert.rejects(handle.ready, /header-less/);
  await sleep(20);
  const error = events.find((entry) => entry.event === 'session.error');
  assert.equal(error.data.code, 'SESSION_CORRUPT');
  assert.equal(error.data.retryable, false);
  assert.equal(error.data.followLost, true);
  assert.equal(handle.isActive(), false);
});

test('follow retries a transient writer-held failure and then becomes ready', async () => {
  const config = {
    ...normalizeConfig({}),
    dataDir: fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-busy-')),
  };
  let attempts = 0;
  const ctx = {
    sessionController: {
      follow() {
        attempts += 1;
        if (attempts === 1) {
          return (async function* () {
            throw Object.assign(new Error('session "s1" is already owned'), {
              code: 'SESSION_ALREADY_OWNED',
            });
          })();
        }
        return (async function* () {
          yield { type: 'snapshot', header: { id: 's1' }, cursor: 0, records: [] };
          await sleep(300);
        })();
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, { emit: () => undefined, log: () => undefined });
  const handle = bridge.follow('s1');
  await handle.ready;
  assert.equal(attempts, 2);
  handle.unsubscribe();
});

test('classifyFollowFailure separates corrupt, busy, missing, and transient errors', () => {
  assert.equal(
    classifyFollowFailure(
      Object.assign(new Error('stored session "s" is corrupt'), {
        code: 'SESSION_QUERY_CORRUPT_SESSION',
      }),
    ).code,
    'SESSION_CORRUPT',
  );
  assert.equal(
    classifyFollowFailure(new Error('session "s" is already owned')).code,
    'SESSION_BUSY',
  );
  assert.equal(
    classifyFollowFailure(new Error('session "s" not found')).code,
    'SESSION_NOT_FOUND',
  );
  assert.equal(classifyFollowFailure(new Error('socket hang up')).code, 'UPSTREAM');
});

test('history reads the stored tail directly and flushes the durability barrier', async () => {
  const config = {
    ...normalizeConfig({}),
    dataDir: fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-history-')),
  };
  const events = [
    {
      type: 'user/message',
      seq: 0,
      time: 1000,
      data: { id: 'u1', source: { kind: 'user' }, content: [{ type: 'text', text: 'one' }] },
    },
    {
      type: 'assistant/message',
      seq: 1,
      time: 2000,
      data: { message: { id: 'a1', content: [{ type: 'text', text: 'two' }] } },
    },
    {
      type: 'user/message',
      seq: 2,
      time: 3000,
      data: { id: 'u2', source: { kind: 'user' }, content: [{ type: 'text', text: 'three' }] },
    },
  ];
  let flushes = 0;
  let closed = 0;
  const persistence = {
    async open() {
      return {
        header: { id: 's1' },
        async read(offset, length) {
          return { events: events.slice(offset, offset + length) };
        },
        async close() {
          closed += 1;
        },
      };
    },
    async flush() {
      flushes += 1;
    },
  };
  const ctx = { sessionPersistence: persistence };
  const bridge = new SessionBridge(ctx, config, { emit: () => undefined, log: () => undefined });
  const result = await bridge.history('s1', 2);
  assert.equal(result.degraded, true);
  assert.equal(result.totalEvents, 3);
  assert.deepEqual(
    result.items.map((item) => item.data.text),
    ['two', 'three'],
  );
  assert.equal(closed, 1);
  const flushed = await bridge.flushHost();
  assert.equal(flushed.flushed, true);
  assert.equal(flushes, 1);
});

test('session.fork forwards the boundary and returns the child id', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-bridge-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const calls = [];
  const ctx = {
    sessionController: {
      async fork(request) {
        calls.push(request);
        return { ok: true, value: { sessionId: 'session-child' } };
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });

  const plain = await bridge.fork({ sessionId: 'session-source' });
  assert.deepEqual(calls[0], { sessionId: 'session-source' });
  assert.deepEqual(plain, { sessionId: 'session-child' });

  const exact = await bridge.fork({ sessionId: 'session-source', atSeq: 12 });
  assert.deepEqual(calls[1], { sessionId: 'session-source', atSeq: 12 });
  assert.deepEqual(exact, { sessionId: 'session-child' });
});

test('session.fork surfaces a controller refusal instead of a bare failure', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-bridge-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const ctx = {
    sessionController: {
      async fork() {
        return {
          ok: false,
          error: { code: 'session/fork-unavailable', message: 'no completed turn' },
        };
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  await assert.rejects(
    () => bridge.fork({ sessionId: 'session-broken' }),
    (error) => error.code === 'session/fork-unavailable' && /no completed turn/.test(error.message),
  );
});

test('prompt migrates a session whose recorded model disappeared', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-model-migrate-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  let selection = { provider: 'local', model: 'revoked-model' };
  const selected = [];
  let prompted = null;
  const ctx = {
    sessionController: {
      async modelCatalog() {
        return {
          default: { provider: 'local', model: 'new-model' },
          routableProviders: ['local'],
          groups: [{ id: 'local', name: 'Local', models: [{ id: 'new-model' }] }],
          failures: [],
        };
      },
      async projections() {
        return { values: { modelSelection: { next: selection, lastUsed: selection } } };
      },
      async selectModel(request) {
        selected.push(request);
        selection = { provider: request.provider, model: request.model };
        return { selected: { ...selection } };
      },
      async prompt(request) {
        prompted = request;
        return { accepted: true };
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });

  const ack = await bridge.prompt({ sessionId: 's-migrate', text: 'hello' });
  assert.equal(ack.accepted, true);
  assert.equal(selected.length, 1);
  assert.equal(selected[0].provider, 'local');
  assert.equal(selected[0].model, 'new-model');
  assert.equal(prompted.content[0].text, 'hello');

  // The repair is cached per model epoch: the next prompt must not re-select.
  await bridge.prompt({ sessionId: 's-migrate', text: 'again' });
  assert.equal(selected.length, 1);
});

test('prompt leaves an available model selection alone', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-model-valid-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  let selects = 0;
  const ctx = {
    sessionController: {
      async modelCatalog() {
        return {
          default: { provider: 'local', model: 'current-model' },
          routableProviders: ['local'],
          groups: [{ id: 'local', name: 'Local', models: [{ id: 'current-model' }] }],
          failures: [],
        };
      },
      async projections() {
        return {
          values: {
            modelSelection: {
              next: { provider: 'local', model: 'current-model' },
              lastUsed: { provider: 'local', model: 'current-model' },
            },
          },
        };
      },
      async selectModel() {
        selects += 1;
        return { selected: {} };
      },
      async prompt() {
        return { accepted: true };
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  await bridge.prompt({ sessionId: 's-valid', text: 'hi' });
  assert.equal(selects, 0);
});

test('loopback providers get a dummy credential when the key is empty', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-local-key-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const credentials = new Map();
  const ctx = {
    settings: { async update() {} },
    credentials: {
      async set(key, value) {
        credentials.set(key, value);
      },
      async unset(key) {
        credentials.delete(key);
      },
      async resolve(key) {
        return credentials.has(key) ? { value: credentials.get(key) } : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  const saved = await bridge.configureModel({
    preset: 'dsh-local',
    name: '内置本地 GGUF',
    baseURL: 'http://127.0.0.1:18321/v1',
    api: 'openai-completions',
    model: 'lfm25-1.2b-instruct',
    models: ['lfm25-1.2b-instruct'],
    apiKey: '',
    revokeModelKey: true,
    vision: false,
  });
  assert.equal(saved.keyApplied, false);
  assert.equal(
    credentials.get('DSH_MODEL_API_KEY'),
    'dsh-local',
    'llm-pi-ai rejects providers whose apiKeyEnv is missing',
  );
});

test('external providers still revoke the credential when no key is supplied', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-mobile-remote-key-'));
  const config = { ...normalizeConfig({}), dataDir: dir };
  const credentials = new Map([['DSH_MODEL_API_KEY', 'old-key']]);
  const ctx = {
    settings: { async update() {} },
    credentials: {
      async set(key, value) {
        credentials.set(key, value);
      },
      async unset(key) {
        credentials.delete(key);
      },
      async resolve(key) {
        return credentials.has(key) ? { value: credentials.get(key) } : undefined;
      },
    },
  };
  const bridge = new SessionBridge(ctx, config, {
    emit: () => undefined,
    log: () => undefined,
  });
  await bridge.configureModel({
    preset: 'openai',
    name: 'OpenAI',
    baseURL: 'https://api.openai.com/v1',
    api: 'openai-completions',
    model: 'gpt-4.1',
    models: ['gpt-4.1'],
    apiKey: '',
    revokeModelKey: true,
  });
  assert.equal(credentials.has('DSH_MODEL_API_KEY'), false);
});
