import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import {
  UsageBridge,
  buildUsageSummary,
  emptySession,
  emptyUsage,
  foldUsageEvents,
  localDayKey,
  localHourKey,
  modelKey,
  normalizeUsage,
} from '../lib/usage-bridge.js';
import { estimateCost, priceFor } from '../lib/model-pricing.js';

const NOW = new Date(2026, 10, 25, 12, 0, 0).getTime();

function ev(type, time, data, seq) {
  return { type, seq, time, data };
}

function assistant(usage, time = NOW, seq = 2) {
  return ev('assistant/message', time, { usage }, seq);
}

function header(provider, model, time = NOW, seq = 1) {
  return ev('request/header', time, { header: { config: { provider, model } } }, seq);
}

function row(sessionId, updatedAt, overrides = {}) {
  return {
    sessionId,
    updatedAt,
    running: false,
    blank: false,
    projections: {
      values: {
        title: sessionId,
        modelSelection: { next: { provider: 'open-design', model: 'deepseek-v4.1-flash-eco' } },
        ...(overrides.values ?? {}),
      },
    },
    ...overrides.row,
  };
}

test('normalizeUsage accepts TokenUsage and OpenAI aliases', () => {
  assert.deepEqual(normalizeUsage({ uncachedInputTokens: 100, outputTokens: 50, cacheReadTokens: 10, cacheWriteTokens: 5 }), {
    uncachedInputTokens: 100,
    outputTokens: 50,
    cacheReadTokens: 10,
    cacheWriteTokens: 5,
  });
  assert.deepEqual(normalizeUsage({ inputTokens: 100, completionTokens: 20 }), {
    uncachedInputTokens: 100,
    outputTokens: 20,
    cacheReadTokens: 0,
    cacheWriteTokens: 0,
  });
  assert.equal(normalizeUsage({}), null);
  assert.equal(normalizeUsage(null), null);
});

test('foldUsageEvents attributes usage to the request header route and local buckets', () => {
  const entry = emptySession('s1');
  foldUsageEvents(entry, [
    header('open-design', 'deepseek-v4.1-flash-eco'),
    assistant({ uncachedInputTokens: 100, outputTokens: 50, cacheReadTokens: 10, cacheWriteTokens: 5 }),
  ]);
  const key = modelKey('open-design', 'deepseek-v4.1-flash-eco');
  assert.deepEqual(entry.totals, {
    uncachedInputTokens: 100,
    outputTokens: 50,
    cacheReadTokens: 10,
    cacheWriteTokens: 5,
  });
  assert.equal(entry.requests, 1);
  assert.deepEqual(entry.byModel[key], entry.totals);
  assert.ok(entry.day[localDayKey(NOW)][key]);
  assert.ok(entry.hour[localHourKey(NOW)][key]);
});

test('foldUsageEvents tracks a mid-session model switch', () => {
  const entry = emptySession('s1');
  foldUsageEvents(entry, [
    header('open-design', 'model-a', NOW, 1),
    assistant({ outputTokens: 10 }, NOW, 2),
    header('agnes', 'model-b', NOW + 1000, 3),
    assistant({ outputTokens: 20 }, NOW + 1000, 4),
  ]);
  assert.equal(entry.byModel[modelKey('open-design', 'model-a')].outputTokens, 10);
  assert.equal(entry.byModel[modelKey('agnes', 'model-b')].outputTokens, 20);
  assert.equal(entry.totals.outputTokens, 30);
});

test('foldUsageEvents skips the inherited prefix of a forked session', () => {
  const entry = emptySession('child');
  entry.fork = true;
  entry.inheritedDone = false;
  foldUsageEvents(entry, [
    header('open-design', 'inherited-model', NOW, 1),
    assistant({ outputTokens: 1000 }, NOW, 2),
    ev('session/end-seed', NOW, { inherited: true }, 3),
    header('agnes', 'own-model', NOW + 1000, 4),
    assistant({ outputTokens: 200 }, NOW + 1000, 5),
  ]);
  assert.equal(entry.inheritedDone, true);
  assert.equal(entry.totals.outputTokens, 200);
  assert.equal(entry.byModel[modelKey('agnes', 'own-model')].outputTokens, 200);
  assert.equal(entry.byModel[modelKey('open-design', 'inherited-model')], undefined);
  assert.equal(entry.requests, 1);
});

test('foldUsageEvents counts compaction summary usage on its own route', () => {
  const entry = emptySession('s1');
  foldUsageEvents(entry, [
    header('open-design', 'main-model', NOW, 1),
    ev('compaction/summary', NOW, {
      provider: 'agnes',
      model: 'summary-model',
      usage: { uncachedInputTokens: 300, outputTokens: 40 },
    }, 2),
  ]);
  assert.equal(entry.byModel[modelKey('agnes', 'summary-model')].uncachedInputTokens, 300);
  assert.equal(entry.totals.outputTokens, 40);
});

test('buildUsageSummary aggregates periods, models, trend and sessions', () => {
  const todayEntry = emptySession('today');
  todayEntry.title = '今天的会话';
  foldUsageEvents(todayEntry, [
    header('open-design', 'model-a', NOW, 1),
    assistant({ uncachedInputTokens: 1000, outputTokens: 100 }, NOW, 2),
  ]);
  const oldEntry = emptySession('old');
  oldEntry.title = '昨天的会话';
  const yesterday = NOW - 24 * 60 * 60 * 1000;
  foldUsageEvents(oldEntry, [
    header('agnes', 'model-b', yesterday, 1),
    assistant({ uncachedInputTokens: 4000, outputTokens: 400 }, yesterday, 2),
  ]);

  const scan = {
    complete: true,
    totalSessions: 2,
    scannedSessions: 2,
    pendingSessions: 0,
    refreshedSessions: 0,
    durationMs: 5,
  };
  const rows = [row('today', NOW), row('old', yesterday)];
  const summary = buildUsageSummary(rows, { today: todayEntry, old: oldEntry }, scan, NOW);

  assert.equal(summary.periods.today.uncachedInputTokens, 1000);
  assert.equal(summary.periods.last7.uncachedInputTokens, 5000);
  assert.equal(summary.periods.all.outputTokens, 500);
  assert.equal(summary.byModel.all.length, 2);
  assert.equal(summary.byModel.all[0].totalTokens, 4400);
  assert.equal(summary.daily.length, 2);
  assert.equal(summary.hourly.length, 24);
  assert.equal(summary.hourly[12].outputTokens, 100);
  assert.equal(summary.sessions.length, 2);
  assert.equal(summary.sessions[0].sessionId, 'today');
  assert.equal(summary.sessions[0].periods.today.uncachedInputTokens, 1000);
  assert.equal(summary.scan.complete, true);
});

test('buildUsageSummary estimates cost from the built-in price table', () => {
  const entry = emptySession('s1');
  foldUsageEvents(entry, [
    header('deepseek', 'deepseek-flash', NOW, 1),
    assistant({ uncachedInputTokens: 1_000_000, outputTokens: 1_000_000 }, NOW, 2),
  ]);
  const scan = {
    complete: true,
    totalSessions: 1,
    scannedSessions: 1,
    pendingSessions: 0,
    refreshedSessions: 0,
    durationMs: 1,
  };
  const rows = [row('s1', NOW)];

  const summary = buildUsageSummary(rows, { s1: entry }, scan, NOW);
  assert.equal(summary.cost.pricesConfigured, true);
  assert.equal(summary.cost.periods.all.available, true);
  assert.equal(summary.cost.periods.all.cny, 5.0086);
  assert.equal(summary.cost.periods.all.complete, true);
  assert.equal(summary.byModel.all[0].priced, true);
  assert.equal(summary.byModel.all[0].costCny, 5.0086);
});

test('buildUsageSummary reports unpriced models instead of inventing a cost', () => {
  const entry = emptySession('s1');
  foldUsageEvents(entry, [
    header('zhipu', 'glm-5.3-flash', NOW, 1),
    assistant({ uncachedInputTokens: 1_000_000 }, NOW, 2),
    header('agnes', 'unknown-model', NOW + 1, 3),
    assistant({ outputTokens: 10 }, NOW + 1, 4),
  ]);
  const scan = {
    complete: true,
    totalSessions: 1,
    scannedSessions: 1,
    pendingSessions: 0,
    refreshedSessions: 0,
    durationMs: 1,
  };
  const summary = buildUsageSummary([row('s1', NOW)], { s1: entry }, scan, NOW);
  assert.equal(summary.cost.periods.all.cny, 0.8);
  assert.equal(summary.cost.periods.all.complete, false);
  assert.deepEqual(summary.cost.periods.all.unpricedModels, ['agnes/unknown-model']);
});

test('official GPT/Claude/Google ids match through name normalization', () => {
  const oneMillionIn = {
    uncachedInputTokens: 1_000_000,
    outputTokens: 0,
    cacheReadTokens: 0,
    cacheWriteTokens: 0,
  };
  assert.equal(estimateCost('openai', 'gpt-6.2-astra', oneMillionIn), 53.4254);
  assert.equal(estimateCost('anthropic', 'claude-opus-5-5', oneMillionIn), 26.7127);
  assert.equal(estimateCost('gemini', 'gemini-4-carbon', oneMillionIn), 26.7127);
  assert.equal(estimateCost('openai', 'gpt-4.1', oneMillionIn), 13.3564);
  // Relays and free gateways stay unpriced even when the model name matches.
  assert.equal(estimateCost('openrouter', 'claude-opus-5-5', oneMillionIn), null);
  assert.equal(estimateCost('open-design', 'deepseek-v4.1-flash-eco', oneMillionIn), null);
  assert.equal(estimateCost('agnes', 'agnes-3.0-flash', oneMillionIn), null);
  assert.equal(estimateCost('local', 'lfm25-1.2b-instruct', oneMillionIn), 0);
  assert.equal(priceFor('zhipu', 'GLM-5.3-Flash')?.input, 0.8);
});

test('local routes cost zero and relay routes stay unpriced', () => {
  const local = emptySession('local');
  foldUsageEvents(local, [
    header('local', 'lfm25-1.2b-instruct', NOW, 1),
    assistant({ uncachedInputTokens: 5000, outputTokens: 500 }, NOW, 2),
  ]);
  const relay = emptySession('relay');
  foldUsageEvents(relay, [
    header('open-design', 'deepseek-v4.1-flash-eco', NOW, 1),
    assistant({ uncachedInputTokens: 5000, outputTokens: 500 }, NOW, 2),
  ]);
  const agnes = emptySession('agnes');
  foldUsageEvents(agnes, [
    header('agnes', 'agnes-3.0-flash', NOW, 1),
    assistant({ uncachedInputTokens: 5000, outputTokens: 500 }, NOW, 2),
  ]);
  const scan = {
    complete: true,
    totalSessions: 3,
    scannedSessions: 3,
    pendingSessions: 0,
    refreshedSessions: 0,
    durationMs: 1,
  };
  const summary = buildUsageSummary(
    [row('local', NOW), row('relay', NOW), row('agnes', NOW)],
    { local, relay, agnes },
    scan,
    NOW,
  );
  assert.equal(summary.cost.periods.all.available, true);
  assert.equal(summary.cost.periods.all.cny, 0);
  assert.equal(summary.cost.periods.all.complete, false);
  assert.deepEqual(summary.cost.periods.all.unpricedModels, [
    'open-design/deepseek-v4.1-flash-eco',
    'agnes/agnes-3.0-flash',
  ]);
});

test('UsageBridge scans logs once and then reads only appended events', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-usage-'));
  const events = [
    header('open-design', 'model-a', NOW, 1),
    assistant({ outputTokens: 10 }, NOW, 2),
  ];
  const stats = { open: 0, reads: [] };
  const controller = {
    async list() {
      return { ok: true, value: { items: [row('s1', 1000)] } };
    },
  };
  const persistence = {
    async open(sessionId) {
      stats.open += 1;
      assert.equal(sessionId, 's1');
      return {
        header: {},
        async read(start, count) {
          stats.reads.push([start, count]);
          return { events: events.slice(start, start + count) };
        },
        async close() {},
      };
    },
  };
  const ctx = {
    reflect: {
      get(name) {
        if (name === 'sessionController') return controller;
        if (name === 'sessionPersistence') return persistence;
        return undefined;
      },
    },
  };
  const bridge = new UsageBridge(ctx, { security: { requestTimeoutMs: 5000 } }, dir);

  try {
    const first = await bridge.summary({ budgetMs: 5000 });
    assert.equal(first.periods.all.outputTokens, 10);
    assert.equal(first.scan.complete, true);
    const readsAfterFirst = stats.reads.length;

    const second = await bridge.summary({ budgetMs: 5000 });
    assert.equal(second.periods.all.outputTokens, 10);
    assert.equal(stats.open, 1);
    assert.equal(stats.reads.length, readsAfterFirst);

    events.push(assistant({ outputTokens: 5 }, NOW + 1000, 3));
    controller.list = async () => ({ ok: true, value: { items: [row('s1', 2000)] } });
    const third = await bridge.summary({ budgetMs: 5000 });
    assert.equal(third.periods.all.outputTokens, 15);
    assert.equal(stats.open, 2);
    const appendedReads = stats.reads.slice(readsAfterFirst).filter(([start]) => start >= 2);
    assert.ok(appendedReads.length > 0);
    assert.ok(appendedReads.every(([start]) => start >= 2));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('UsageBridge resets a stale cursor when the log was rewritten', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-usage-'));
  let events = [
    header('open-design', 'model-a', NOW, 1),
    assistant({ outputTokens: 10 }, NOW, 2),
  ];
  const controller = {
    async list() {
      return { ok: true, value: { items: [row('s1', 1000)] } };
    },
  };
  const persistence = {
    async open() {
      return {
        header: {},
        async read(start, count) {
          return { events: events.slice(start, start + count) };
        },
        async close() {},
      };
    },
  };
  const ctx = {
    reflect: {
      get(name) {
        if (name === 'sessionController') return controller;
        if (name === 'sessionPersistence') return persistence;
        return undefined;
      },
    },
  };
  const bridge = new UsageBridge(ctx, { security: { requestTimeoutMs: 5000 } }, dir);
  try {
    await bridge.summary({ budgetMs: 5000 });
    // Rewrite the log to a shorter revision: the stored cursor is past the end,
    // so the bridge must reset and rescan instead of reading stale offsets.
    events = [assistant({ outputTokens: 7 }, NOW, 1)];
    controller.list = async () => ({ ok: true, value: { items: [row('s1', 2000)] } });
    const result = await bridge.summary({ budgetMs: 5000 });
    assert.equal(result.periods.all.outputTokens, 7);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('deadline-truncated scans stay pending and resume from the cursor', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-usage-'));
  const total = 1200;
  const events = [header('open-design', 'model-a', NOW, 1)];
  for (let index = 0; index < total; index += 1) {
    events.push(assistant({ outputTokens: 1 }, NOW + index, index + 2));
  }
  const stats = { reads: [] };
  const controller = {
    async list() {
      return { ok: true, value: { items: [row('s1', 1000)] } };
    },
  };
  const persistence = {
    async open() {
      return {
        header: {},
        async read(start, count) {
          stats.reads.push([start, count]);
          // Only the fold reads (>1 event) are slow enough to hit the deadline.
          if (count > 1) await new Promise((resolve) => setTimeout(resolve, 150));
          return { events: events.slice(start, start + count) };
        },
        async close() {},
      };
    },
  };
  const ctx = {
    reflect: {
      get(name) {
        if (name === 'sessionController') return controller;
        if (name === 'sessionPersistence') return persistence;
        return undefined;
      },
    },
  };
  const bridge = new UsageBridge(ctx, { security: { requestTimeoutMs: 5000 } }, dir);
  try {
    const first = await bridge.summary({ budgetMs: 500 });
    assert.equal(first.scan.complete, false);
    assert.equal(first.scan.pendingSessions, 1);
    assert.ok(first.periods.all.outputTokens < total);
    const cursorAfterFirst = Math.max(...stats.reads.map(([start]) => start));

    const second = await bridge.summary({ budgetMs: 5000 });
    assert.equal(second.scan.complete, true);
    assert.equal(second.periods.all.outputTokens, total);
    assert.ok(cursorAfterFirst > 0);

    const third = await bridge.summary({ budgetMs: 5000 });
    assert.equal(third.scan.complete, true);
    assert.equal(third.periods.all.outputTokens, total);
    assert.equal(third.scan.refreshedSessions, 0);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('emptyUsage is a fresh accumulator', () => {
  const first = emptyUsage();
  first.outputTokens = 5;
  assert.equal(emptyUsage().outputTokens, 0);
});
