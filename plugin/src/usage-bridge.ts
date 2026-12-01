/**
 * Cross-session token usage for the settings usage panel.
 *
 * DSH exposes a per-session cumulative `tokenUsage` projection, but no
 * cross-session or per-day view. The phone needs both, so this bridge folds
 * the durable session logs once and keeps an incremental index:
 *
 * - every `assistant/message` (and `compaction/summary`) carries provider
 *   reported usage and an event timestamp;
 * - `request/header` names the provider/model that produced the following
 *   calls, so usage can be grouped by route even when a session switches
 *   models mid-way;
 * - a forked session copies its source log. `session/end-seed { inherited:
 *   true }` marks the end of that inherited prefix, so usage before the marker
 *   is skipped instead of counted twice.
 *
 * The index stores per-session day/model buckets plus a cursor. Reopening the
 * panel only reads events appended since the last scan.
 */
import fs from 'node:fs';
import path from 'node:path';

import type { GatewayConfig } from './config.js';
import { estimateCost, pricingConfigured, type UsageTokens } from './model-pricing.js';
import { RpcError } from './protocol.js';
import { countReadableEvents } from './session-bridge.js';
import type { HostContext } from './types.js';
import { getService } from './util.js';

type AnyRecord = Record<string, any>;

const CACHE_VERSION = 1;
const CACHE_FILE = 'usage-index.json';
const READ_CHUNK = 200;
const DEFAULT_BUDGET_MS = 6_000;
const MAX_BUDGET_MS = 15_000;
const DEFAULT_MAX_SESSIONS = 400;
const DAY_RETENTION_DAYS = 400;
const HOUR_RETENTION_DAYS = 3;
const ERROR_COOLDOWN_MS = 60_000;
const SESSION_ROW_LIMIT = 50;
const MODEL_KEY_SEPARATOR = '\u0000';

export type UsageNumbers = UsageTokens;

export interface CachedSession {
  sessionId: string;
  updatedAt: number;
  title: string;
  provider: string;
  model: string;
  subagent: boolean;
  fork: boolean;
  /** True once the inherited fork prefix has been consumed (or was never present). */
  inheritedDone: boolean;
  cursor: number;
  lastSeq: number;
  totals: UsageNumbers;
  byModel: Record<string, UsageNumbers>;
  day: Record<string, Record<string, UsageNumbers>>;
  hour: Record<string, Record<string, UsageNumbers>>;
  requests: number;
  error?: string;
  errorAt?: number;
  warning?: string;
}

interface UsageIndex {
  version: number;
  sessions: Record<string, CachedSession>;
}

interface DshSessionEventLike {
  type?: unknown;
  seq?: unknown;
  time?: unknown;
  data?: unknown;
}

export function emptyUsage(): UsageNumbers {
  return {
    uncachedInputTokens: 0,
    outputTokens: 0,
    cacheReadTokens: 0,
    cacheWriteTokens: 0,
  };
}

function nonNegativeNumber(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return Math.max(0, Math.round(value));
  }
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    if (Number.isFinite(parsed)) return Math.max(0, Math.round(parsed));
  }
  return null;
}

/** Provider usage records differ slightly between adapters; normalize the four counters. */
export function normalizeUsage(raw: unknown): UsageNumbers | null {
  if (!raw || typeof raw !== 'object') return null;
  const record = raw as AnyRecord;
  const cacheRead = nonNegativeNumber(record.cacheReadTokens) ?? 0;
  const cacheWrite = nonNegativeNumber(record.cacheWriteTokens) ?? 0;
  const explicitUncached = nonNegativeNumber(record.uncachedInputTokens);
  const inputTotal =
    explicitUncached ??
    nonNegativeNumber(record.inputTokens) ??
    nonNegativeNumber(record.promptTokens);
  const uncached =
    inputTotal === null
      ? 0
      : explicitUncached !== null
        ? explicitUncached
        : Math.max(0, inputTotal - cacheRead - cacheWrite);
  const output =
    nonNegativeNumber(record.outputTokens) ??
    nonNegativeNumber(record.completionTokens) ??
    0;
  const usage = {
    uncachedInputTokens: uncached,
    outputTokens: output,
    cacheReadTokens: cacheRead,
    cacheWriteTokens: cacheWrite,
  };
  const total =
    usage.uncachedInputTokens +
    usage.outputTokens +
    usage.cacheReadTokens +
    usage.cacheWriteTokens;
  return total > 0 ? usage : null;
}

export function addUsage(target: UsageNumbers, usage: UsageNumbers): void {
  target.uncachedInputTokens += usage.uncachedInputTokens;
  target.outputTokens += usage.outputTokens;
  target.cacheReadTokens += usage.cacheReadTokens;
  target.cacheWriteTokens += usage.cacheWriteTokens;
}

export function totalTokens(usage: UsageNumbers): number {
  return (
    usage.uncachedInputTokens +
    usage.outputTokens +
    usage.cacheReadTokens +
    usage.cacheWriteTokens
  );
}

export function modelKey(provider: string, model: string): string {
  return `${provider || 'unknown'}${MODEL_KEY_SEPARATOR}${model || 'unknown'}`;
}

export function splitModelKey(key: string): { provider: string; model: string } {
  const index = key.indexOf(MODEL_KEY_SEPARATOR);
  if (index < 0) return { provider: 'unknown', model: key };
  return { provider: key.slice(0, index), model: key.slice(index + 1) };
}

export function localDayKey(ms: number): string {
  const date = new Date(ms);
  const month = `${date.getMonth() + 1}`.padStart(2, '0');
  const day = `${date.getDate()}`.padStart(2, '0');
  return `${date.getFullYear()}-${month}-${day}`;
}

export function localHourKey(ms: number): string {
  return `${localDayKey(ms)}T${`${new Date(ms).getHours()}`.padStart(2, '0')}`;
}

function startDayKey(now: number, offsetDays: number): string {
  const date = new Date(now);
  date.setHours(0, 0, 0, 0);
  date.setDate(date.getDate() - offsetDays);
  return localDayKey(date.getTime());
}

function addBucket(
  buckets: Record<string, Record<string, UsageNumbers>>,
  bucketKey: string,
  key: string,
  usage: UsageNumbers,
): void {
  const bucket = (buckets[bucketKey] ??= {});
  addUsage((bucket[key] ??= emptyUsage()), usage);
}

export function emptySession(sessionId: string): CachedSession {
  return {
    sessionId,
    updatedAt: 0,
    title: '',
    provider: '',
    model: '',
    subagent: false,
    fork: false,
    inheritedDone: true,
    cursor: 0,
    lastSeq: 0,
    totals: emptyUsage(),
    byModel: {},
    day: {},
    hour: {},
    requests: 0,
  };
}

/** Fold one batch of durable events into a session accumulator. */
export function foldUsageEvents(
  entry: CachedSession,
  events: readonly DshSessionEventLike[],
): void {
  for (const event of events) {
    if (!event || typeof event !== 'object') continue;
    const type = typeof event.type === 'string' ? event.type : '';
    const seq = nonNegativeNumber(event.seq);
    if (seq !== null && seq > entry.lastSeq) entry.lastSeq = seq;
    const data = (event.data ?? {}) as AnyRecord;

    if (type === 'session/end-seed' && data.inherited === true && !entry.inheritedDone) {
      entry.inheritedDone = true;
      continue;
    }
    if (entry.fork && !entry.inheritedDone) continue;

    if (type === 'request/header') {
      const config = (data.header ?? {}) as AnyRecord;
      const route = (config.config ?? {}) as AnyRecord;
      if (typeof route.provider === 'string' && route.provider) entry.provider = route.provider;
      if (typeof route.model === 'string' && route.model) entry.model = route.model;
      continue;
    }
    if (type === 'model/selection') {
      if (typeof data.provider === 'string' && data.provider) entry.provider = data.provider;
      if (typeof data.model === 'string' && data.model) entry.model = data.model;
      continue;
    }

    let usage: UsageNumbers | null = null;
    let provider = entry.provider;
    let model = entry.model;
    if (type === 'assistant/message') {
      usage = normalizeUsage(data.usage);
    } else if (type === 'compaction/summary') {
      usage = normalizeUsage(data.usage);
      if (typeof data.provider === 'string' && data.provider) provider = data.provider;
      if (typeof data.model === 'string' && data.model) model = data.model;
    }
    if (!usage) continue;

    const time = typeof event.time === 'number' && Number.isFinite(event.time) ? event.time : null;
    if (time === null) continue;
    const key = modelKey(provider, model);
    addUsage(entry.totals, usage);
    addUsage((entry.byModel[key] ??= emptyUsage()), usage);
    addBucket(entry.day, localDayKey(time), key, usage);
    addBucket(entry.hour, localHourKey(time), key, usage);
    entry.requests += 1;
  }
}

function resetFold(entry: CachedSession): void {
  entry.totals = emptyUsage();
  entry.byModel = {};
  entry.day = {};
  entry.hour = {};
  entry.requests = 0;
  entry.cursor = 0;
  entry.lastSeq = 0;
  entry.inheritedDone = !entry.fork;
}

function pruneBuckets(entry: CachedSession, now: number): void {
  const dayLimit = startDayKey(now, DAY_RETENTION_DAYS);
  const hourLimit = startDayKey(now, HOUR_RETENTION_DAYS);
  for (const key of Object.keys(entry.day)) {
    if (key < dayLimit) delete entry.day[key];
  }
  for (const key of Object.keys(entry.hour)) {
    if (key.slice(0, 10) < hourLimit) delete entry.hour[key];
  }
}

function rangeModelTotals(
  entry: CachedSession,
  startDay: string | null,
): Map<string, UsageNumbers> {
  const result = new Map<string, UsageNumbers>();
  if (startDay === null) {
    for (const [key, usage] of Object.entries(entry.byModel)) {
      result.set(key, { ...usage });
    }
    return result;
  }
  for (const [day, models] of Object.entries(entry.day)) {
    if (day < startDay) continue;
    for (const [key, usage] of Object.entries(models)) {
      addUsage((result.get(key) ?? result.set(key, emptyUsage()).get(key)!), usage);
    }
  }
  return result;
}

function sumModelTotals(models: Map<string, UsageNumbers>): UsageNumbers {
  const total = emptyUsage();
  for (const usage of models.values()) addUsage(total, usage);
  return total;
}

function mergeModelTotals(target: Map<string, UsageNumbers>, source: Map<string, UsageNumbers>): void {
  for (const [key, usage] of source) {
    addUsage((target.get(key) ?? target.set(key, emptyUsage()).get(key)!), usage);
  }
}

function periodModelTotals(
  entries: readonly CachedSession[],
  startDay: string | null,
): Map<string, UsageNumbers> {
  const merged = new Map<string, UsageNumbers>();
  for (const entry of entries) mergeModelTotals(merged, rangeModelTotals(entry, startDay));
  return merged;
}

function modelUsageWire(models: Map<string, UsageNumbers>): AnyRecord[] {
  return [...models.entries()]
    .filter(([, usage]) => totalTokens(usage) > 0)
    .map(([key, usage]) => {
      const route = splitModelKey(key);
      const cost = estimateCost(route.provider, route.model, usage);
      return {
        provider: route.provider,
        model: route.model,
        ...usage,
        totalTokens: totalTokens(usage),
        costCny: cost,
        priced: cost !== null,
      };
    })
    .sort((left, right) => right.totalTokens - left.totalTokens);
}

interface CostWire {
  available: boolean;
  cny: number | null;
  complete: boolean;
  unpricedModels: string[];
}

function costForModels(models: Map<string, UsageNumbers>): CostWire {
  if (!pricingConfigured()) {
    return { available: false, cny: null, complete: false, unpricedModels: [] };
  }
  let cny = 0;
  let priced = 0;
  const unpriced: string[] = [];
  for (const [key, usage] of models) {
    if (totalTokens(usage) <= 0) continue;
    const route = splitModelKey(key);
    const cost = estimateCost(route.provider, route.model, usage);
    if (cost === null) {
      unpriced.push(
        route.provider === 'unknown' ? route.model : `${route.provider}/${route.model}`,
      );
      continue;
    }
    cny += cost;
    priced += 1;
  }
  return {
    available: priced > 0,
    cny: priced > 0 ? cny : null,
    complete: unpriced.length === 0,
    unpricedModels: unpriced,
  };
}

function projectionTotals(rows: readonly AnyRecord[]): AnyRecord {
  const totals = emptyUsage();
  let sessions = 0;
  let running = 0;
  let lastUpdatedAt = 0;
  for (const row of rows) {
    if (!row || typeof row !== 'object') continue;
    if (row.blank === true) continue;
    const values = (row.projections?.values ?? {}) as AnyRecord;
    // A fork's projection includes the copied prefix; summing it with the
    // source session would double count. The scan below dedupes via the
    // inherited marker, so this fast path only excludes the whole child.
    if (values.forkLineage?.origin === 'fork') continue;
    const usage = normalizeUsage(values.tokenUsage);
    if (usage) {
      addUsage(totals, usage);
      sessions += 1;
    }
    if (row.running === true) running += 1;
    if (typeof row.updatedAt === 'number' && row.updatedAt > lastUpdatedAt) {
      lastUpdatedAt = row.updatedAt;
    }
  }
  return {
    totals,
    sessions,
    running,
    lastUpdatedAt,
  };
}

interface SessionMeta {
  title: string;
  provider: string;
  model: string;
  subagent: boolean;
  fork: boolean;
}

function metaOf(row: AnyRecord): SessionMeta {
  const values = (row?.projections?.values ?? {}) as AnyRecord;
  const selection = (values.modelSelection ?? {}) as AnyRecord;
  const route = (selection.next ?? selection.lastUsed ?? {}) as AnyRecord;
  const title =
    typeof values.title === 'string' && values.title.trim()
      ? values.title.trim()
      : '未命名会话';
  return {
    title,
    provider: typeof route.provider === 'string' ? route.provider : '',
    model: typeof route.model === 'string' ? route.model : '',
    subagent: row?.origin === 'subagent' || values.subagent != null,
    fork: values.forkLineage?.origin === 'fork' || values.forkLineage?.sourceSessionId != null,
  };
}

function unwrapResult<T>(value: any): T {
  if (value && typeof value === 'object' && 'ok' in value) {
    if (value.ok === false) {
      const error = value.error ?? {};
      throw new RpcError(error.code ?? 'UPSTREAM', error.message ?? 'DSH 调用失败', {
        retryable: error.retryable === true,
        details: error,
      });
    }
    return value.value as T;
  }
  return value as T;
}

function usageWire(usage: UsageNumbers): AnyRecord {
  return { ...usage, totalTokens: totalTokens(usage) };
}

export interface SessionScanResult {
  complete: boolean;
  totalSessions: number;
  scannedSessions: number;
  pendingSessions: number;
  refreshedSessions: number;
  durationMs: number;
}

export function buildUsageSummary(
  rows: readonly AnyRecord[],
  entries: Readonly<Record<string, CachedSession>>,
  scan: SessionScanResult,
  now: number,
): AnyRecord {
  const activeRows = rows.filter((row) => row && typeof row.sessionId === 'string' && !row.blank);
  const activeEntries: CachedSession[] = [];
  const rowById = new Map<string, AnyRecord>();
  for (const row of activeRows) {
    rowById.set(row.sessionId, row);
    const entry = entries[row.sessionId];
    if (entry) activeEntries.push(entry);
  }

  const todayStart = startDayKey(now, 0);
  const weekStart = startDayKey(now, 6);
  const monthStart = startDayKey(now, 29);
  const ranges: Record<string, string | null> = {
    today: todayStart,
    last7: weekStart,
    last30: monthStart,
    all: null,
  };

  const periods: AnyRecord = {};
  const byModel: AnyRecord = {};
  const costs: AnyRecord = {};
  for (const [name, start] of Object.entries(ranges)) {
    const models = periodModelTotals(activeEntries, start);
    const totals = start === null
      ? activeEntries.reduce((sum, entry) => {
          addUsage(sum, entry.totals);
          return sum;
        }, emptyUsage())
      : sumModelTotals(models);
    periods[name] = usageWire(totals);
    byModel[name] = modelUsageWire(models);
    costs[name] = costForModels(models);
  }

  const daily = new Map<string, UsageNumbers>();
  for (const entry of activeEntries) {
    for (const [day, models] of Object.entries(entry.day)) {
      const target = (daily.get(day) ?? daily.set(day, emptyUsage()).get(day)!);
      for (const usage of Object.values(models)) addUsage(target, usage);
    }
  }
  const dailyWire = [...daily.entries()]
    .sort(([left], [right]) => (left < right ? -1 : 1))
    .map(([date, usage]) => ({ date, ...usageWire(usage) }));

  const hourly = Array.from({ length: 24 }, (_, hour) => ({
    hour,
    ...usageWire(emptyUsage()),
  }));
  for (const entry of activeEntries) {
    for (const [key, models] of Object.entries(entry.hour)) {
      if (!key.startsWith(`${todayStart}T`)) continue;
      const hour = Number(key.slice(11, 13));
      if (!Number.isInteger(hour) || hour < 0 || hour > 23) continue;
      const target = hourly[hour] as AnyRecord;
      for (const usage of Object.values(models)) {
        target.uncachedInputTokens += usage.uncachedInputTokens;
        target.outputTokens += usage.outputTokens;
        target.cacheReadTokens += usage.cacheReadTokens;
        target.cacheWriteTokens += usage.cacheWriteTokens;
        target.totalTokens += totalTokens(usage);
      }
    }
  }

  const sessions = [...activeRows]
    .sort((left, right) => (Number(right.updatedAt) || 0) - (Number(left.updatedAt) || 0))
    .slice(0, SESSION_ROW_LIMIT)
    .map((row) => {
      const entry = entries[row.sessionId];
      const meta = metaOf(row);
      const sessionPeriods: AnyRecord = {};
      if (entry) {
        for (const [name, start] of Object.entries(ranges)) {
          sessionPeriods[name] = usageWire(sumModelTotals(rangeModelTotals(entry, start)));
        }
      } else {
        for (const name of Object.keys(ranges)) {
          sessionPeriods[name] = usageWire(emptyUsage());
        }
      }
      return {
        sessionId: row.sessionId,
        title: entry?.title || meta.title,
        provider: entry?.provider || meta.provider,
        model: entry?.model || meta.model,
        updatedAt: Number(row.updatedAt) || 0,
        subagent: meta.subagent || entry?.subagent === true,
        periods: sessionPeriods,
        pending: entry === undefined,
        warning: entry?.warning,
      };
    });

  return {
    generatedAt: now,
    timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone || 'local',
    periods,
    quickTotals: projectionTotals(rows),
    byModel,
    daily: dailyWire,
    hourly,
    sessions,
    cost: { pricesConfigured: pricingConfigured(), periods: costs },
    scan,
  };
}

export interface UsageBridgeHooks {
  log?: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

export class UsageBridge {
  private index: UsageIndex | null = null;
  private scanQueue: Promise<unknown> = Promise.resolve();

  constructor(
    private readonly ctx: HostContext,
    private readonly config: GatewayConfig,
    private readonly dataDir: string,
    private readonly hooks: UsageBridgeHooks = {},
  ) {}

  private service<T = AnyRecord>(name: string): T {
    const value = getService<T>(this.ctx as unknown as Record<string, any>, name);
    if (!value) {
      throw new RpcError('UPSTREAM', `DSH 服务不可用: ${name}`, { retryable: true });
    }
    return value;
  }

  private controller(): AnyRecord {
    return this.service<AnyRecord>('sessionController');
  }

  private persistence(): AnyRecord | null {
    try {
      return this.service<AnyRecord>('sessionPersistence');
    } catch {
      return null;
    }
  }

  private log(level: 'info' | 'warn', message: string, error?: unknown): void {
    this.hooks.log?.(level, message, error);
  }

  private async listRows(signal: AbortSignal): Promise<AnyRecord[]> {
    const result = unwrapResult<{ items?: AnyRecord[] }>(
      await this.controller().list({}, signal),
    );
    return Array.isArray(result?.items) ? result.items : [];
  }

  private cachePath(): string {
    return path.join(this.dataDir, CACHE_FILE);
  }

  private async loadIndex(): Promise<UsageIndex> {
    if (this.index) return this.index;
    try {
      const raw = JSON.parse(await fs.promises.readFile(this.cachePath(), 'utf8'));
      if (raw?.version === CACHE_VERSION && raw.sessions && typeof raw.sessions === 'object') {
        this.index = raw as UsageIndex;
        return this.index;
      }
    } catch {
      // A missing or unreadable index is expected on first run.
    }
    this.index = { version: CACHE_VERSION, sessions: {} };
    return this.index;
  }

  private async saveIndex(): Promise<void> {
    const index = this.index;
    if (!index) return;
    try {
      await fs.promises.mkdir(this.dataDir, { recursive: true });
      const target = this.cachePath();
      const temp = `${target}.tmp`;
      await fs.promises.writeFile(temp, JSON.stringify(index), 'utf8');
      await fs.promises.rename(temp, target);
    } catch (error) {
      this.log('warn', '用量索引写入失败', error);
    }
  }

  async headline(): Promise<AnyRecord> {
    const signal = AbortSignal.timeout(this.config.security.requestTimeoutMs);
    const rows = await this.listRows(signal);
    const summary = projectionTotals(rows);
    return {
      generatedAt: Date.now(),
      ...summary,
    };
  }

  async summary(params: AnyRecord = {}): Promise<AnyRecord> {
    const budgetMs = Math.min(
      Math.max(Number(params.budgetMs) || DEFAULT_BUDGET_MS, 500),
      MAX_BUDGET_MS,
    );
    const maxSessions = Math.min(
      Math.max(Number(params.maxSessions) || DEFAULT_MAX_SESSIONS, 1),
      500,
    );
    const signal = AbortSignal.timeout(this.config.security.requestTimeoutMs);
    const rows = await this.listRows(signal);
    const run = this.scanQueue.then(() => this.scanRows(rows, budgetMs, maxSessions));
    this.scanQueue = run.catch(() => {});
    const scan = await run;
    const index = await this.loadIndex();
    return buildUsageSummary(rows, index.sessions, scan, Date.now());
  }

  private async scanRows(
    rows: readonly AnyRecord[],
    budgetMs: number,
    maxSessions: number,
  ): Promise<SessionScanResult> {
    const started = Date.now();
    const deadline = started + budgetMs;
    const index = await this.loadIndex();
    const persistence = this.persistence();
    if (!persistence || typeof persistence.open !== 'function') {
      throw new RpcError('UPSTREAM', '会话持久化服务不支持直接读取', { retryable: false });
    }
    const signal = AbortSignal.timeout(
      Math.min(Math.max(this.config.security.requestTimeoutMs, 5_000), 30_000),
    );

    const activeRows = rows.filter(
      (row) => row && typeof row.sessionId === 'string' && row.blank !== true,
    );
    const activeIds = new Set(activeRows.map((row) => row.sessionId as string));

    let scanned = 0;
    let pending = 0;
    let refreshed = 0;
    let changed = false;

    for (const row of activeRows) {
      const sessionId = row.sessionId as string;
      const meta = metaOf(row);
      const existing = index.sessions[sessionId];
      const updatedAt = Number(row.updatedAt) || 0;

      if (existing && existing.updatedAt === updatedAt && !existing.error) {
        scanned += 1;
        continue;
      }
      if (existing?.errorAt && Date.now() - existing.errorAt < ERROR_COOLDOWN_MS) {
        // A failed log stays cached with its last good totals; do not keep the
        // whole panel in "统计中" while the cooldown runs.
        scanned += 1;
        continue;
      }
      if (refreshed >= maxSessions || Date.now() >= deadline) {
        pending += 1;
        continue;
      }

      const entry = existing ?? emptySession(sessionId);
      entry.title = meta.title;
      entry.subagent = meta.subagent;
      if (meta.provider && !entry.provider) entry.provider = meta.provider;
      if (meta.model && !entry.model) entry.model = meta.model;
      if (!meta.fork) {
        entry.fork = false;
        entry.inheritedDone = true;
      } else if (!entry.fork) {
        entry.fork = true;
        entry.inheritedDone = false;
      }

      try {
        const complete = await this.refreshSession(entry, persistence, deadline, signal);
        if (!complete) {
          // The deadline cut the fold short. Keep the advanced cursor for the
          // next request, but do not record updatedAt: recording it would make
          // the next scan skip this session and leave the total permanently
          // short (the App stops auto-refreshing once `complete` is true).
          pending += 1;
          pruneBuckets(entry, started);
          index.sessions[sessionId] = entry;
          changed = true;
          scanned += 1;
          continue;
        }
        entry.updatedAt = updatedAt;
        entry.error = undefined;
        entry.errorAt = undefined;
        entry.warning = undefined;
        refreshed += 1;
      } catch (error) {
        entry.error = error instanceof Error ? error.message : String(error);
        entry.errorAt = Date.now();
        entry.warning = '统计失败';
        this.log('warn', `用量统计失败: ${sessionId}`, error);
      }
      pruneBuckets(entry, started);
      index.sessions[sessionId] = entry;
      changed = true;
      scanned += 1;
    }

    for (const sessionId of Object.keys(index.sessions)) {
      if (!activeIds.has(sessionId)) {
        delete index.sessions[sessionId];
        changed = true;
      }
    }
    if (changed) await this.saveIndex();

    return {
      complete: pending === 0,
      totalSessions: activeRows.length,
      scannedSessions: scanned,
      pendingSessions: pending,
      refreshedSessions: refreshed,
      durationMs: Date.now() - started,
    };
  }

  private async refreshSession(
    entry: CachedSession,
    persistence: AnyRecord,
    deadline: number,
    signal: AbortSignal,
  ): Promise<boolean> {
    const handle = await persistence.open(entry.sessionId, 'read', { signal });
    try {
      const total = await countReadableEvents(handle, signal);
      if (!Number.isSafeInteger(entry.cursor) || entry.cursor < 0 || entry.cursor > total) {
        resetFold(entry);
      }

      if (entry.cursor > 0 && entry.cursor < total) {
        const probe = await handle.read(entry.cursor, 1, { signal });
        const first = Array.isArray(probe?.events) ? probe.events[0] : null;
        const seq = typeof first?.seq === 'number' ? first.seq : null;
        if (seq === null || seq <= entry.lastSeq) resetFold(entry);
      }

      let start = entry.cursor;
      while (start < total) {
        if (Date.now() >= deadline) return false;
        const slice = await handle.read(start, Math.min(READ_CHUNK, total - start), { signal });
        const events = Array.isArray(slice?.events) ? (slice.events as DshSessionEventLike[]) : [];
        if (events.length === 0) break;
        foldUsageEvents(entry, events);
        start += events.length;
        entry.cursor = start;
        if (Date.now() >= deadline) return false;
      }
      return start >= total;
    } finally {
      try {
        await handle.close?.();
      } catch {
        // The read already produced its data; closing is best-effort.
      }
    }
  }
}
