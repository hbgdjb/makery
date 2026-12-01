/**
 * Host-side session bridge: calls DSH sessionController, normalizes its wire
 * frames into the small dsm/1 event vocabulary, and coalesces assistant deltas.
 */
import type { GatewayConfig } from './config.js';
import { RpcError } from './protocol.js';
import type {
  AssistantStreamBaselineWire,
  HostContext,
  PromptDelivery,
  SessionAssistantWire,
  SessionMessageWire,
  SessionPromptAckWire,
  SessionSummaryWire,
  SessionToolWire,
  SessionTurnWire,
  SnapshotItem,
} from './types.js';
import { getService, now, randomId, safeJson } from './util.js';
import { resolveAgent } from './dsh-services.js';
import {
  bundleRefusal,
  entryRefusal,
  projectBundle,
  projectEntry,
  toggleFailure,
} from './plugin-policy.js';

type AnyRecord = Record<string, any>;

const RECOVERABLE_TOOL_CLASSES = new Set([
  'MULTIPLE_JSON',
  'TRUNCATED',
  'TRUNCATED_TOOL_ARGS',
  'INVALID_JSON',
  'INVALID_TOOL_ARGS',
  'SCHEMA',
  'SCHEMA_INVALID',
  'TOO_LARGE',
  'MALFORMED_RESPONSE',
]);

/**
 * Only `source.kind === 'user'` messages are human prompts. Everything else
 * (time snapshots, skills catalog, model-switch notices, approvals, scheduled
 * prompts, tool registry, ...) is model-visible Host context and must stay out
 * of the phone transcript. Unknown kinds are logged so a future human-authored
 * source is diagnosable instead of silently disappearing.
 */
const HUMAN_USER_SOURCE_KIND = 'user';

/** A mode rejection proves the steer prompt was not admitted; transport errors do not. */
function isSteerUnsupported(error: unknown): boolean {
  const record = error as { code?: unknown; message?: unknown } | null;
  const code = typeof record?.code === 'string' ? record.code : '';
  const message =
    error instanceof Error ? error.message : typeof record?.message === 'string' ? record.message : String(error);
  if (code === 'session/steer-unavailable') return true;
  const text = `${code} ${message}`;
  return /steer/i.test(text) && /(unsupported|not support|unavailable|invalid)/i.test(text);
}

function classifyTurnFailure(code: string, message: string): AnyRecord {
  const fatal = /(UNKNOWN_TOOL|PERMISSION|APPROVAL|CANCELLED|AUTH|QUOTA|RATE_LIMIT)/i.test(
    `${code} ${message}`,
  );
  const matched =
    [...RECOVERABLE_TOOL_CLASSES].find(
      (item) => code === item || message.includes(item),
    ) ??
    (/two different JSON values/i.test(message) ? 'MULTIPLE_JSON' : undefined);
  const tool = /Tool call\s+"([^"]+)"/.exec(message)?.[1] ?? null;
  const recoverable = !fatal && matched !== undefined;
  return {
    recoverable,
    failure: {
      stage: 'tool_arguments',
      class: matched ?? (code || 'TURN_ERROR'),
      tool,
      retryable: recoverable,
      retryHint: recoverable ? 'resend_single_json_object' : null,
    },
  };
}

function normalizeModelBaseUrl(raw: string): string {
  const value = raw.trim();
  if (!value) return '';
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new RpcError('BAD_REQUEST', 'Base URL 格式无效');
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') {
    throw new RpcError('BAD_REQUEST', 'Base URL 只支持 http/https');
  }
  if (url.search || url.hash) {
    throw new RpcError('BAD_REQUEST', 'Base URL 不能包含 query 或 fragment');
  }
  let path = url.pathname.replace(/\/+$/, '');
  for (const suffix of ['/chat/completions', '/completions', '/v1/messages', '/messages', '/models']) {
    if (path.endsWith(suffix)) {
      path = path.slice(0, -suffix.length).replace(/\/+$/, '');
      break;
    }
  }
  return `${url.origin}${path}`;
}

/**
 * Compatibility pi-ai cannot infer from the OpenAI protocol alone. TeleAI's
 * unified gateway rejects the newer `developer` role and uses Qwen-style
 * `enable_thinking` instead of `reasoning_effort`.
 */
function providerCompat(baseURL: string): Record<string, unknown> | undefined {
  try {
    const host = new URL(baseURL).hostname.toLowerCase();
    if (host === 'api-maas.teleai.com.cn' || host.endsWith('.teleai.com.cn')) {
      return {
        supportsDeveloperRole: false,
        supportsStore: false,
        supportsReasoningEffort: false,
        thinkingFormat: 'qwen',
      };
    }
  } catch {
    // normalizeModelBaseUrl already validated the URL.
  }
  return undefined;
}

/** DSH requires a credential for every configured route, even loopback. */
const LOCAL_ENDPOINT_API_KEY = 'dsh-local';

function isLocalEndpoint(baseURL: string): boolean {
  try {
    const host = new URL(baseURL).hostname.toLowerCase().replace(/^\[|\]$/g, '');
    return host === '127.0.0.1' || host === 'localhost' || host === '::1';
  } catch {
    return false;
  }
}

interface DshSessionSummary extends AnyRecord {
  sessionId: string;
  updatedAt: number;
  running: boolean;
  blank: boolean;
  cwd?: string;
  agentAvailable?: boolean;
  projections?: {
    values?: {
      title?: string;
      modelSelection?: { next?: { model?: string }; lastUsed?: { model?: string } };
    };
  };
}

interface DshSessionEvent {
  type: string;
  seq: number;
  time: number;
  data: AnyRecord;
}

interface DshSessionRecord {
  type: 'event';
  event: DshSessionEvent;
}

interface DshFollowFrame {
  type: 'snapshot' | 'event' | 'assistant-stream';
  [key: string]: any;
}

export interface FollowHandle {
  /**
   * Resolves after the upstream iterator delivered its first frame (the
   * snapshot). Rejects after the retry budget was exhausted without a first
   * frame. Callers that only need fire-and-forget can ignore it; the promise
   * always carries a catch handler so an ignored rejection never crashes Node.
   */
  ready: Promise<void>;
  /** False once the iterator ended, failed for good, or was unsubscribed. */
  isActive: () => boolean;
  unsubscribe: () => void;
}

export interface FollowFailure {
  code: string;
  message: string;
  retryable: boolean;
}

function errorMessageOf(error: unknown): string {
  if (error instanceof Error) return error.message;
  if (typeof error === 'string') return error;
  try {
    return JSON.stringify(error);
  } catch {
    return String(error);
  }
}

/** Read a DSH typed error code through the `cause` chain. */
function errorCodeOf(error: unknown): string {
  let current = error as { code?: unknown; cause?: unknown } | null;
  for (let depth = 0; current && depth < 5; depth += 1) {
    if (typeof current.code === 'string' && current.code) return current.code;
    current = (current.cause ?? null) as typeof current;
  }
  return '';
}

/**
 * Map a DSH cold-read/resume failure onto the small vocabulary the phone can
 * act on. `stored session "..." is corrupt` is DSH's catch-all for every
 * non-live-owner restore failure, so only treat it as corrupt when DSH itself
 * classified it that way; writer contention and version failures keep their
 * own codes so the UI can retry or explain the mismatch.
 */
export function classifyFollowFailure(error: unknown): FollowFailure {
  const code = errorCodeOf(error);
  const message = errorMessageOf(error);
  const text = `${code} ${message}`;
  if (
    code === 'SESSION_QUERY_CORRUPT_SESSION' ||
    /SESSION_QUERY_CORRUPT_SESSION|stored session .+ is corrupt/i.test(text)
  ) {
    return { code: 'SESSION_CORRUPT', message, retryable: false };
  }
  if (
    code === 'SESSION_ALREADY_OWNED' ||
    /SessionAlreadyOwned|already owned|writer-held|claimWrite/i.test(text)
  ) {
    return { code: 'SESSION_BUSY', message, retryable: true };
  }
  if (/SessionPersistenceNotFound|not found|not-found|不存在|no such session/i.test(text)) {
    return { code: 'SESSION_NOT_FOUND', message, retryable: false };
  }
  if (/SessionFormatUnsupported|unsupported format|unsupported version|migration/i.test(text)) {
    return { code: 'SESSION_INCOMPATIBLE', message, retryable: false };
  }
  return { code: 'UPSTREAM', message, retryable: true };
}

/**
 * Find how many contiguous events a read handle exposes. The persistence seam
 * has no event-count call, so probe the tail exponentially and then bisect;
 * the backend memoizes the parsed log per revision, so these are cheap reads.
 */
export async function countReadableEvents(
  handle: AnyRecord,
  signal: AbortSignal,
): Promise<number> {
  const has = async (index: number): Promise<boolean> => {
    const slice = await handle.read(index, 1, { signal });
    return Array.isArray(slice?.events) && slice.events.length > 0;
  };
  if (!(await has(0))) return 0;
  let low = 0;
  const ceiling = 1_000_000;
  let high = 1;
  while (high < ceiling && (await has(high))) {
    low = high;
    high *= 2;
  }
  high = Math.min(high, ceiling);
  while (low + 1 < high) {
    const mid = Math.floor((low + high) / 2);
    if (await has(mid)) low = mid;
    else high = mid;
  }
  return low + 1;
}

function delay(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise<void>((resolve) => {
    const timer = setTimeout(() => {
      signal.removeEventListener('abort', onAbort);
      resolve();
    }, ms);
    const onAbort = () => {
      clearTimeout(timer);
      resolve();
    };
    signal.addEventListener('abort', onAbort, { once: true });
  });
}

export interface SessionBridgeHooks {
  emit: (event: string, data: unknown, sessionId?: string) => void;
  log?: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

function unwrap<T>(value: any): T {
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

function textOfContent(content: unknown): string {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  const parts: string[] = [];
  for (const block of content) {
    if (!block || typeof block !== 'object') continue;
    const record = block as AnyRecord;
    if (record.type === 'text' && typeof record.text === 'string') {
      parts.push(record.text);
      continue;
    }
    if (record.type === 'tool-result' && record.content) {
      parts.push(textOfContent(record.content));
    }
  }
  return parts.join('');
}

/** Extract durable prompt image references without dropping the rest of the content. */
function imagesOfContent(content: unknown): NonNullable<SessionMessageWire['images']> {
  if (!Array.isArray(content)) return [];
  const images: NonNullable<SessionMessageWire['images']> = [];
  for (const block of content) {
    if (!block || typeof block !== 'object') continue;
    const record = block as AnyRecord;
    if (record.type !== 'image' || !record.attachment || typeof record.attachment !== 'object') continue;
    const attachment = record.attachment as AnyRecord;
    const attachmentId = typeof attachment.attachmentId === 'string' ? attachment.attachmentId : '';
    const mediaType = typeof attachment.mediaType === 'string' ? attachment.mediaType : '';
    if (!attachmentId || !mediaType) continue;
    images.push({
      attachmentId,
      mediaType,
      bytes: Math.max(0, Number(attachment.bytes) || 0),
      width: Math.max(0, Number(attachment.width) || 0),
      height: Math.max(0, Number(attachment.height) || 0),
      ...(typeof attachment.name === 'string' && attachment.name.trim()
        ? { name: attachment.name.trim() }
        : {}),
    });
  }
  return images;
}

function summaryOf(row: DshSessionSummary): SessionSummaryWire {
  const values = row.projections?.values ?? {};
  const model = values.modelSelection?.next?.model ?? values.modelSelection?.lastUsed?.model;
  return {
    sessionId: row.sessionId,
    title: values.title?.trim() || '未命名会话',
    updatedAt: row.updatedAt ?? 0,
    running: row.running === true,
    blank: row.blank === true,
    cwd: row.cwd,
    model,
    agentAvailable: row.agentAvailable,
  };
}

const CONNECTOR_KEY = Symbol.for('dsh-mobile-gateway.connectors');

function connector(ctx: HostContext): Record<string, unknown> {
  const holder = ctx as unknown as Record<symbol, Record<string, unknown>>;
  holder[CONNECTOR_KEY] ??= {};
  return holder[CONNECTOR_KEY]!;
}

/**
 * DSH's reconnect baseline is a compact stream snapshot, not plain text.
 * Flatten it once so the phone can seed the live prefix without understanding
 * the upstream record format.
 */
function assistantStreamBaseline(
  stream: AnyRecord | undefined,
): AssistantStreamBaselineWire | null {
  const active = stream?.activeAttempt as AnyRecord | undefined;
  if (!active || typeof active !== 'object') return null;
  let text = '';
  let reasoning = '';
  const records = Array.isArray(active.stream) ? active.stream : [];
  for (const record of records) {
    if (!record || typeof record !== 'object') continue;
    if (record.type === 'text-chunks' && Array.isArray(record.texts)) {
      text += record.texts.join('');
      continue;
    }
    if (record.type === 'reasoning-chunks' && Array.isArray(record.texts)) {
      reasoning += record.texts.join('');
      continue;
    }
    if (record.type === 'chunk' && record.chunk && typeof record.chunk === 'object') {
      const chunk = record.chunk as AnyRecord;
      if (chunk.type === 'text-delta' && typeof chunk.text === 'string') {
        text += chunk.text;
      } else if (chunk.type === 'reasoning-delta' && typeof chunk.text === 'string') {
        reasoning += chunk.text;
      }
    }
  }
  return {
    attemptId: typeof active.attemptId === 'string' ? active.attemptId : null,
    revision: Number(stream?.revision) || 0,
    text,
    reasoning,
  };
}

export class SessionBridge {
  private readonly running = new Map<string, boolean>();
  private readonly titles = new Map<string, string>();
  private readonly toolCalls = new Map<string, { name?: string; arguments?: string; sessionId?: string }>();
  private readonly coalescer = new DeltaCoalescer((item) => this.hooks.emit('session.assistant', item, item.sessionId));
  /** Per-session serialization for cold read/resume and preset selection. */
  private readonly sessionLocks = new Map<string, Promise<void>>();
  /** Bumped whenever the provider catalog is replaced; invalidates model checks. */
  private modelEpoch = 0;
  /** Last epoch in which a session's recorded model was proven available. */
  private readonly modelCheckedEpoch = new Map<string, number>();

  constructor(
    private readonly ctx: HostContext,
    private readonly config: GatewayConfig,
    private readonly hooks: SessionBridgeHooks,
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

  markRunning(sessionId: string, running: boolean): void {
    this.running.set(sessionId, running);
    this.hooks.emit('session.status', { sessionId, running }, sessionId);
  }

  isRunning(sessionId: string): boolean {
    return this.running.get(sessionId) === true;
  }

  /**
   * Acquire the per-session cold-read lock. Resolves with an idempotent
   * release function; a failed predecessor never blocks the queue.
   */
  private async acquireSessionLock(sessionId: string): Promise<() => void> {
    const previous = this.sessionLocks.get(sessionId) ?? Promise.resolve();
    let resolveCurrent!: () => void;
    const current = new Promise<void>((resolve) => {
      resolveCurrent = resolve;
    });
    const chained = previous.catch(() => {}).then(() => current);
    this.sessionLocks.set(sessionId, chained);
    await previous.catch(() => {});
    let released = false;
    return () => {
      if (released) return;
      released = true;
      resolveCurrent();
      void chained.finally(() => {
        if (this.sessionLocks.get(sessionId) === chained) {
          this.sessionLocks.delete(sessionId);
        }
      });
    };
  }

  private async withSessionLock<T>(sessionId: string, task: () => Promise<T>): Promise<T> {
    const release = await this.acquireSessionLock(sessionId);
    try {
      return await task();
    } finally {
      release();
    }
  }

  async list(params: { cursor?: string } = {}): Promise<{ items: SessionSummaryWire[] }> {
    const result = unwrap<{ items?: DshSessionSummary[] }>(
      await this.controller().list(params ?? {}, AbortSignal.timeout(this.config.security.requestTimeoutMs)),
    );
    const items = (result?.items ?? []).map((row) => {
      const summary = summaryOf(row);
      this.running.set(summary.sessionId, summary.running);
      this.titles.set(summary.sessionId, summary.title);
      return summary;
    });
    return { items };
  }

  async page(params: AnyRecord): Promise<AnyRecord> {    const sessionId = String(params.sessionId ?? '');
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    let throughSeq = Number.isSafeInteger(params.throughSeq) ? Number(params.throughSeq) : undefined;
    if (throughSeq === undefined) {
      const projections = await this.controller()
        .projections({ sessionId }, AbortSignal.timeout(this.config.security.requestTimeoutMs))
        .catch(() => null);
      throughSeq = projections?.asOfSeq ?? -1;
    }
    const result = unwrap<AnyRecord>(
      await this.controller().page(
        {
          address: { kind: 'session', sessionId },
          throughSeq,
          ...(Number.isSafeInteger(params.beforeSeq) ? { beforeSeq: Number(params.beforeSeq) } : {}),
          maxMessages: Math.min(Number(params.maxMessages) || 200, 500),
        },
        AbortSignal.timeout(this.config.security.requestTimeoutMs),
      ),
    );
    return { records: result?.records ?? [], hasMore: result?.hasMore === true };
  }

  /**
   * Read a stored session directly through the persistence backend. Used only
   * after the live follow stream failed: it bypasses controller/projection
   * warm-up and reuses the backend's torn-tail recovery, so the phone can at
   * least show history in a read-only degraded state.
   */
  async history(sessionId: string, maxMessages = 200): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const persistence = this.service<AnyRecord>('sessionPersistence');
    if (typeof persistence.open !== 'function') {
      throw new RpcError('UPSTREAM', '会话持久化服务不支持直接读取', { retryable: false });
    }
    const signal = AbortSignal.timeout(this.config.security.requestTimeoutMs);
    const handle = await persistence.open(sessionId, 'read', { signal });
    try {
      const limit = Math.min(Math.max(Number(maxMessages) || 200, 1), 500);
      const total = await countReadableEvents(handle, signal);
      const start = Math.max(0, total - limit);
      const slice = total === 0 ? { events: [] } : await handle.read(start, limit, { signal });
      const events: DshSessionEvent[] = Array.isArray(slice?.events) ? slice.events : [];
      const items: SnapshotItem[] = [];
      for (const event of events) {
        const normalized = this.normalizeEvent(sessionId, event, true);
        if (normalized) items.push(normalized);
      }
      return {
        sessionId,
        header: handle.header ?? null,
        cursor: start + events.length,
        items,
        degraded: true,
        totalEvents: total,
      };
    } finally {
      try {
        await handle.close?.();
      } catch {
        // Closing a read handle is best-effort; the data is already returned.
      }
    }
  }

  /** Flush every active session write handle (durability barrier). */
  async flushHost(): Promise<AnyRecord> {
    const persistence = this.service<AnyRecord>('sessionPersistence');
    if (typeof persistence.flush !== 'function') {
      return { flushed: false, reason: 'unsupported' };
    }
    await persistence.flush();
    return { flushed: true };
  }

  follow(sessionId: string): FollowHandle {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const controller = new AbortController();
    let active = true;
    let settled = false;
    let resolveReady!: () => void;
    let rejectReady!: (error: unknown) => void;
    const ready = new Promise<void>((resolve, reject) => {
      resolveReady = resolve;
      rejectReady = reject;
    });
    // Callers may treat follow as fire-and-forget (reuse path, tests); keep an
    // ignored rejection from becoming an unhandled rejection.
    void ready.catch(() => {});

    const settleReady = (error?: unknown) => {
      if (settled) return;
      settled = true;
      if (error === undefined) resolveReady();
      else rejectReady(error);
    };

    void (async () => {
      // Cold read and resume both call sessions.prepare. Serialize the first
      // observation with agent-preset selection so they cannot race on the
      // stored log; release as soon as the snapshot is delivered.
      const release = await this.acquireSessionLock(sessionId);
      try {
        for (let attempt = 0; attempt < 3 && !controller.signal.aborted; attempt += 1) {
          let framesThisAttempt = 0;
          try {
            const iterator = this.controller().follow(
              { address: { kind: 'session', sessionId }, assistantStream: true, maxMessages: 200 },
              controller.signal,
            ) as AsyncIterable<DshFollowFrame>;
            for await (const frame of iterator) {
              if (controller.signal.aborted) return;
              this.handleFrame(sessionId, frame);
              framesThisAttempt += 1;
              if (!settled) {
                // The first frame is the snapshot: the subscription is now
                // usable, so the RPC may return success.
                settleReady();
                release();
              }
            }
            if (framesThisAttempt === 0) {
              throw new Error('follow ended before the first frame');
            }
            return;
          } catch (error) {
            if (controller.signal.aborted) return;
            const failure = classifyFollowFailure(error);
            if (!failure.retryable || attempt >= 2) {
              this.hooks.log?.('warn', `session follow 失败: ${sessionId}`, error);
              settleReady(error);
              this.hooks.emit(
                'session.error',
                {
                  sessionId,
                  code: failure.code,
                  message: failure.message,
                  retryable: failure.retryable,
                  followLost: true,
                },
                sessionId,
              );
              // A live WebSocket can still have a dead upstream iterator. Tell the
              // phone to surface a retry instead of keeping a fake "generating"
              // status forever.
              this.hooks.emit(
                'session.status',
                { sessionId, running: this.isRunning(sessionId), followLost: true },
                sessionId,
              );
              return;
            }
            this.hooks.log?.('warn', `session follow 重试 ${attempt + 1}: ${sessionId}`, error);
            await delay(100 * 3 ** attempt, controller.signal);
          }
        }
      } finally {
        release();
        active = false;
        this.coalescer.flushSession(sessionId);
      }
    })();

    return {
      ready,
      isActive: () => active && !controller.signal.aborted,
      unsubscribe: () => {
        active = false;
        try {
          controller.abort();
        } catch {
          // ignore
        }
        if (!settled) settleReady(new Error('follow unsubscribed'));
        this.coalescer.flushSession(sessionId);
      },
    };
  }

  /** Read one durable prompt image by reference; the bytes are base64 in `data`. */
  async attachment(sessionId: string, attachment: AnyRecord): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const attachmentId =
      typeof attachment?.attachmentId === 'string' ? attachment.attachmentId : '';
    const mediaType =
      typeof attachment?.mediaType === 'string' ? attachment.mediaType : '';
    if (!attachmentId || !mediaType) {
      throw new RpcError('BAD_REQUEST', '附件引用不完整');
    }
    const controller = this.controller();
    if (typeof controller.attachment !== 'function') {
      throw new RpcError('UPSTREAM', '附件读取不可用', { retryable: true });
    }
    return await controller.attachment({
      sessionId,
      attachment: {
        attachmentId,
        mediaType,
        bytes: Math.max(0, Number(attachment.bytes) || 0),
        width: Math.max(0, Number(attachment.width) || 0),
        height: Math.max(0, Number(attachment.height) || 0),
        ...(typeof attachment.name === 'string' && attachment.name.trim()
          ? { name: attachment.name.trim() }
          : {}),
      },
    });
  }

  async projections(sessionId: string): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    return unwrap<AnyRecord>(
      await this.controller().projections({ sessionId }, AbortSignal.timeout(this.config.security.requestTimeoutMs)),
    );
  }

  /** The provider catalog changed: every session must re-check its model. */
  private invalidateModelChecks(): void {
    this.modelEpoch += 1;
    this.modelCheckedEpoch.clear();
  }

  private modelGroupsOf(catalog: AnyRecord | null | undefined): AnyRecord[] {
    return Array.isArray(catalog?.groups)
      ? catalog.groups.filter((group: unknown): group is AnyRecord => !!group && typeof group === 'object')
      : [];
  }

  private selectionOf(values: AnyRecord | null | undefined): AnyRecord | null {
    const selection = values?.modelSelection?.next ?? values?.modelSelection?.lastUsed;
    return selection && typeof selection === 'object' ? (selection as AnyRecord) : null;
  }

  /**
   * Ensure a session's recorded model still exists in the current catalog.
   *
   * DSH persists an explicit `modelSelection` per session. Replacing the
   * provider config (the special edition switches provider + endpoint + key in
   * one save, and the normal model page may replace the model list) leaves old
   * sessions pointing at a model that no longer exists. Every later turn then
   * ends with `UNKNOWN_MODEL`, which looks like a dead session and is not
   * recoverable by reconnecting. The default model is the only sane fallback:
   * select it before the prompt starts so DSH records a valid selection.
   *
   * Checks are cached per model epoch, so a normal prompt after the first one
   * costs nothing extra.
   */
  private async ensureSessionModel(sessionId: string): Promise<void> {
    if (this.modelCheckedEpoch.get(sessionId) === this.modelEpoch) return;
    let catalog: AnyRecord | null = null;
    try {
      catalog = await this.modelCatalog();
    } catch {
      return;
    }
    const groups = this.modelGroupsOf(catalog);
    if (groups.length === 0) return;
    let values: AnyRecord = {};
    try {
      values = (((await this.projections(sessionId)) as AnyRecord | null)?.values as AnyRecord | undefined) ?? {};
    } catch {
      // A cold session that cannot be projected will fail the prompt anyway;
      // do not mask that error with a model lookup failure.
      return;
    }
    const selection = this.selectionOf(values);
    const group = selection
      ? groups.find((item) => item.id === selection.provider)
      : undefined;
    const models = Array.isArray(group?.models) ? group.models : [];
    const available =
      selection === null ||
      (group !== undefined && models.some((item: AnyRecord) => item?.id === selection.model));
    if (available) {
      this.modelCheckedEpoch.set(sessionId, this.modelEpoch);
      return;
    }
    const fallback = catalog?.default as AnyRecord | undefined;
    if (!fallback || typeof fallback.provider !== 'string' || typeof fallback.model !== 'string') {
      return;
    }
    const before = `${String(selection?.provider)}/${String(selection?.model)}`;
    try {
      await this.controller().selectModel({
        sessionId,
        provider: fallback.provider,
        model: fallback.model,
        ...(typeof fallback.reasoningEffort === 'string'
          ? { reasoningEffort: fallback.reasoningEffort }
          : {}),
      });
      this.modelCheckedEpoch.set(sessionId, this.modelEpoch);
      this.hooks.log?.(
        'info',
        `会话 ${sessionId} 的模型 ${before} 已不可用，自动切换到 ${fallback.provider}/${fallback.model}`,
      );
    } catch (error) {
      this.hooks.log?.('warn', `会话 ${sessionId} 模型自动迁移失败`, error);
    }
  }

  /**
   * Migrate live sessions off a model the replaced provider config no longer
   * serves. Best effort: a session that cannot be migrated is still repaired
   * lazily by {@link ensureSessionModel} before its next prompt.
   */
  private async migrateLiveSessions(models: string[]): Promise<void> {
    let sessions: AnyRecord[] = [];
    try {
      const registry = this.ctx.sessions;
      sessions = typeof registry?.list === 'function' ? registry.list() : [];
    } catch {
      return;
    }
    for (const session of sessions) {
      const sessionId = typeof session?.id === 'string' ? session.id : '';
      if (!sessionId) continue;
      try {
        const values =
          (((await this.projections(sessionId)) as AnyRecord | null)?.values as AnyRecord | undefined) ?? {};
        const selection = this.selectionOf(values);
        if (!selection || typeof selection.model !== 'string' || selection.provider !== 'local') continue;
        if (models.includes(selection.model)) continue;
        await this.ensureSessionModel(sessionId);
      } catch (error) {
        this.hooks.log?.('warn', `会话 ${sessionId} 模型迁移跳过`, error);
      }
    }
  }

  async prompt(params: {
    sessionId: string;
    text: string;
    requestId?: string;
    receiptId?: string;
    attachments?: Array<{ receiptId?: string; kind?: string }>;
    delivery?: PromptDelivery;
  }): Promise<SessionPromptAckWire> {
    const sessionId = String(params.sessionId ?? '');
    const text = String(params.text ?? '');
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const rawReceiptIds: string[] = [];
    if (params.receiptId) rawReceiptIds.push(params.receiptId);
    if (Array.isArray(params.attachments)) {
      for (const attachment of params.attachments) {
        if (attachment && typeof attachment.receiptId === 'string') {
          rawReceiptIds.push(attachment.receiptId);
        }
      }
    }
    const receiptIds = Array.from(
      new Set(rawReceiptIds.map((id) => id.trim()).filter(Boolean)),
    );
    if (receiptIds.some((id) => id.length > 256)) {
      throw new RpcError('BAD_REQUEST', '附件凭据过长');
    }
    if (!text.trim() && receiptIds.length === 0) {
      throw new RpcError('BAD_REQUEST', '消息不能为空');
    }
    if (receiptIds.length > 6) {
      throw new RpcError('BAD_REQUEST', '单条消息最多 6 个附件');
    }
    const requestId = params.requestId?.trim() || randomId('pr');
    if (requestId.length > 128) throw new RpcError('BAD_REQUEST', 'requestId 过长');
    // A provider switch can invalidate the model this session recorded. Repair
    // the selection before admission so the turn does not start and
    // immediately fail with UNKNOWN_MODEL.
    await this.ensureSessionModel(sessionId);
    const content: AnyRecord[] = [];
    if (text.trim()) content.push({ type: 'text', text });
    // Image uploads stage their receipt as an image; prompt admission resolves
    // that receipt into the image block. Every attachment part stays a file
    // receipt here.
    for (const receiptId of receiptIds) {
      content.push({ type: 'file', receiptId });
    }
    // A running turn adopts the message at its nearest step boundary; an idle
    // session has no current step, so queue is the only sensible default.
    const requested: PromptDelivery =
      params.delivery === 'steer' || params.delivery === 'queue'
        ? params.delivery
        : this.isRunning(sessionId)
          ? 'steer'
          : 'queue';
    const send = (mode: PromptDelivery): Promise<unknown> =>
      this.controller().prompt(
        {
          requestId,
          sessionId,
          mode,
          content,
          clientTimeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
        },
        AbortSignal.timeout(this.config.security.requestTimeoutMs),
      );
    let delivery = requested;
    let fallback = false;
    try {
      unwrap<AnyRecord>(await send(delivery));
    } catch (error) {
      // Only a rejection that proves the steer prompt was not admitted may be
      // retried. Retrying an ambiguous timeout could duplicate the delivery;
      // DSH also keys prompt admission by requestId, but we keep the retry
      // strictly to the mode-unsupported case here.
      if (delivery !== 'steer' || !isSteerUnsupported(error)) throw error;
      delivery = 'queue';
      fallback = true;
      unwrap<AnyRecord>(await send(delivery));
    }
    this.running.set(sessionId, true);
    return {
      accepted: true,
      requestId,
      delivery,
      ...(fallback ? { fallback: true } : {}),
    };
  }

  async cancel(sessionId: string): Promise<{ accepted: true }> {
    await this.controller().cancel({ sessionId });
    return { accepted: true };
  }

  async create(params: AnyRecord = {}): Promise<AnyRecord> {
    const result = unwrap<AnyRecord>(await this.controller().create(params));
    return { ...result, sessionId: result?.sessionId };
  }

  /**
   * Create a new session from a read-only prefix of an existing one.
   *
   * DSH's controller fork reads the stored log through the query service and
   * never resumes an agent, so it still works when `session.follow` cannot
   * restore the original session. Used as the app's "repair" action for logs
   * that are readable but no longer writable.
   */
  async fork(params: AnyRecord = {}): Promise<AnyRecord> {
    const sessionId = String(params.sessionId ?? '');
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const request: AnyRecord = { sessionId };
    if (params.atSeq !== undefined) request.atSeq = Number(params.atSeq);
    let result: AnyRecord;
    try {
      result = unwrap<AnyRecord>(await this.controller().fork(request));
    } catch (error) {
      if (error instanceof RpcError) throw error;
      const dshCode = typeof (error as AnyRecord)?.code === 'string' ? String((error as AnyRecord).code) : '';
      const message = error instanceof Error ? error.message : String(error);
      throw new RpcError('FORK_UNAVAILABLE', message || '派生会话失败', {
        retryable: false,
        details: { code: dshCode },
      });
    }
    if (!result?.sessionId) throw new RpcError('UPSTREAM', '派生会话失败：未返回新会话 ID');
    return { sessionId: String(result.sessionId) };
  }

  async rename(sessionId: string, title: string): Promise<AnyRecord> {
    return unwrap<AnyRecord>(await this.controller().rename({ sessionId, title }));
  }

  async selectModel(params: AnyRecord): Promise<AnyRecord> {
    const result = unwrap<AnyRecord>(await this.controller().selectModel(params));
    const sessionId = typeof params?.sessionId === 'string' ? params.sessionId : '';
    if (sessionId) this.modelCheckedEpoch.set(sessionId, this.modelEpoch);
    return result;
  }

  async modelCatalog(): Promise<AnyRecord> {
    return unwrap<AnyRecord>(await this.controller().modelCatalog());
  }

  async permissionState(sessionId: string): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const projections = await this.projections(sessionId).catch(() => null);
    const values =
      ((projections as AnyRecord | null)?.values as AnyRecord | undefined) ??
      (projections as AnyRecord | null) ??
      {};
    let catalog: AnyRecord | null = null;
    try {
      const presets = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'permissionPresets');
      catalog = presets?.catalog?.() ?? null;
    } catch {
      catalog = null;
    }
    const permissions = values.permissions ?? null;
    const plan = values.plan ?? null;
    const planMode = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'planMode');
    // Plan mode is normally mounted inside the Agent preset's isolated group,
    // so the root context may not expose `ctx.planMode` at all. The registry is
    // the supported accessor (`serviceFor(agent, 'planMode')`), and its
    // presence is the best cold-session availability signal without resuming.
    const agentPresets = getService<AnyRecord>(
      this.ctx as unknown as Record<string, any>,
      'agentPresets',
    );
    return {
      sessionId,
      catalog,
      permissions,
      plan,
      planAvailable: !!planMode || !!agentPresets,
    };
  }

  async setPermission(sessionId: string, preset?: string, planMode?: boolean): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const agent = await resolveAgent(this.ctx, sessionId);
    const applied: AnyRecord = {};
    if (preset) {
      const presets = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'permissionPresets');
      if (!presets) throw new RpcError('UPSTREAM', '权限预设服务不可用', { retryable: true });
      presets.set(agent.session, preset);
      applied.preset = preset;
    }
    if (planMode !== undefined) {
      // Plan mode lives inside the Agent's isolated preset group. The preset
      // registry owns the only supported accessor for isolated services.
      const registry = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'agentPresets');
      const service =
        registry?.serviceFor?.(agent, 'planMode') ??
        getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'planMode');
      if (!service) {
        if (planMode === true) {
          throw new RpcError('UPSTREAM', '计划模式服务不可用', { retryable: true });
        }
      } else {
        applied.planMode = await service.set(agent, planMode === true);
      }
    }
    return { ...applied, state: await this.permissionState(sessionId) };
  }

  async setPlanMode(sessionId: string, active: boolean): Promise<AnyRecord> {
    return this.setPermission(sessionId, undefined, active);
  }

  /** The credential value the app injected into this Host's launch environment. */
  private launchCredential(ref: string): string {
    const value = process.env[ref];
    return typeof value === 'string' ? value.trim() : '';
  }

  /**
   * Drop a managed credential that shadows a different key in the launch
   * environment. `credentials-local` ranks its file above the environment, so
   * a value written by an earlier hot apply would otherwise keep serving the
   * previous provider even after the app switched to a saved key.
   */
  private async releaseShadowedCredential(
    credentials: AnyRecord,
    ref: string,
  ): Promise<void> {
    const launched = this.launchCredential(ref);
    if (!launched || typeof credentials.resolve !== 'function') return;
    try {
      const stored = await credentials.resolve(ref);
      if (!stored || stored.source !== 'file') return;
      if (String(stored.value ?? '') === launched) return;
      await credentials.unset(ref);
      this.hooks.log?.('warn', `${ref} 的托管值已被启动环境取代`);
    } catch (error) {
      this.hooks.log?.('warn', `${ref} 的托管值检查失败`, error);
    }
  }

  async configureModel(params: AnyRecord): Promise<AnyRecord> {
    const baseURL = normalizeModelBaseUrl(String(params.baseURL ?? ''));
    const api = String(params.api ?? 'openai-completions').trim();
    const model = String(params.model ?? '').trim();
    const name = String(params.name ?? 'DSH Model').trim() || 'DSH Model';
    const preset = String(params.preset ?? '').trim();
    const models = Array.isArray(params.models)
      ? params.models.map((item: unknown) => String(item).trim()).filter(Boolean)
      : [];
    if (!baseURL) throw new RpcError('BAD_REQUEST', '缺少 Base URL');
    if (!model) throw new RpcError('BAD_REQUEST', '缺少模型');
    if (api !== 'openai-completions' && api !== 'anthropic-messages') {
      throw new RpcError('BAD_REQUEST', '不支持的模型接口协议');
    }
    if (baseURL.length > 2048 || model.length > 256 || name.length > 128) {
      throw new RpcError('BAD_REQUEST', '模型配置字段过长');
    }
    const apiKey = typeof params.apiKey === 'string' ? params.apiKey.trim() : '';
    const searchApiKey =
      typeof params.searchApiKey === 'string' ? params.searchApiKey.trim() : '';
    if (apiKey.length > 8192 || searchApiKey.length > 8192) {
      throw new RpcError('BAD_REQUEST', 'API Key 过长');
    }
    const useSavedKey = params.useSavedKey === true;
    const useSavedSearchKey = params.useSavedSearchKey === true;
    const savedKeyActive = params.savedKeyActive === true;
    const savedSearchKeyActive = params.savedSearchKeyActive === true;
    const clearModelKey = params.clearModelKey === true;
    const clearSearchKey = params.clearSearchKey === true;
    const revokeModelKey = params.revokeModelKey === true;
    const revokeSearchKey = params.revokeSearchKey === true;
    const reuseModelKeyForSearch = params.reuseModelKeyForSearch === true;
    // Image input defaults on; only an explicit false opts a route out.
    const vision = params.vision !== false;
    const settings = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'settings');
    if (!settings?.update) throw new RpcError('UPSTREAM', 'DSH 设置服务不可用', { retryable: true });

    const needsCredentials =
      apiKey.length > 0 ||
      searchApiKey.length > 0 ||
      useSavedKey ||
      useSavedSearchKey ||
      clearModelKey ||
      clearSearchKey ||
      revokeModelKey ||
      revokeSearchKey ||
      reuseModelKeyForSearch;
    let credentialsApplied = true;
    let requiresRestart = false;
    if (needsCredentials) {
      const credentials = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'credentials');
      if (!credentials?.set || !credentials?.unset) {
        throw new RpcError('UPSTREAM', 'DSH 凭据服务不可用，无法应用 API Key', { retryable: true });
      }
      // The gateway cannot read the Native per-provider key slots. If the
      // client asks to reuse a saved key that the running Host does not already
      // own, persist the selection and let the Host restart with the correct
      // slot instead.
      requiresRestart =
        (useSavedKey && !savedKeyActive) ||
        (useSavedSearchKey && !savedSearchKeyActive) ||
        (reuseModelKeyForSearch && apiKey.length === 0 && !savedSearchKeyActive);
      // The launch environment is an immutable snapshot. If this save removes
      // a credential, unsetting the managed copy would only reveal the old
      // launch value; restart instead so the next Host launches without it.
      if (
        !requiresRestart &&
        (clearModelKey || revokeModelKey) &&
        !isLocalEndpoint(baseURL) &&
        this.launchCredential('DSH_MODEL_API_KEY')
      ) {
        requiresRestart = true;
      }
      if (
        !requiresRestart &&
        (clearSearchKey || revokeSearchKey) &&
        this.launchCredential('DEEPSEEK_API_KEY')
      ) {
        requiresRestart = true;
      }
      if (requiresRestart) {
        // The next Host start rebuilds both refs from Native prefs
        // (DSH_MODEL_API_KEY / DEEPSEEK_API_KEY). A managed duplicate left in
        // .credentials.yaml would shadow that launch env, because
        // credentials-local ranks its file above the environment.
        await credentials.unset('DSH_MODEL_API_KEY');
        await credentials.unset('DEEPSEEK_API_KEY');
      } else {
        // A Host poisoned by an older build can report the saved key as active
        // while the managed file serves a different one. Drop the shadowing
        // copy so the key Native calls active is the one requests use.
        if (useSavedKey && savedKeyActive) {
          await this.releaseShadowedCredential(credentials, 'DSH_MODEL_API_KEY');
        }
        if (
          (useSavedSearchKey && savedSearchKeyActive) ||
          (reuseModelKeyForSearch && apiKey.length === 0 && savedSearchKeyActive)
        ) {
          await this.releaseShadowedCredential(credentials, 'DEEPSEEK_API_KEY');
        }
        if (clearModelKey && !isLocalEndpoint(baseURL)) {
          await credentials.unset('DSH_MODEL_API_KEY');
        } else if (apiKey) {
          await credentials.set('DSH_MODEL_API_KEY', apiKey);
        } else if (useSavedKey) {
          // The running Host already owns this endpoint's saved key.
        } else if (isLocalEndpoint(baseURL)) {
          // llm-pi-ai rejects a route whose apiKeyEnv is unset, even when the
          // endpoint is the on-device OpenAI-compatible server. A dummy value
          // satisfies credential resolution; loopback servers ignore it.
          await credentials.set('DSH_MODEL_API_KEY', LOCAL_ENDPOINT_API_KEY);
        } else {
          // No new key and nothing saved for this endpoint: revoke the
          // previous provider's credential instead of reusing it.
          await credentials.unset('DSH_MODEL_API_KEY');
        }
        const effectiveSearch =
          searchApiKey || (reuseModelKeyForSearch ? apiKey : '');
        if (clearSearchKey) {
          await credentials.unset('DEEPSEEK_API_KEY');
        } else if (effectiveSearch) {
          await credentials.set('DEEPSEEK_API_KEY', effectiveSearch);
        } else if (
          (useSavedSearchKey || reuseModelKeyForSearch) &&
          savedSearchKeyActive
        ) {
          // The running Host already has this search credential.
        } else {
          // Switching away from a provider that used DeepSeek search must not
          // leave the previous provider's search credential active.
          await credentials.unset('DEEPSEEK_API_KEY');
        }
      }
      credentialsApplied = true;
    }

    const ids = [...new Set([model, ...models])]
      .filter((id) => id.length > 0 && id.length <= 256)
      .slice(0, 500);
    const modelsSource = String(params.modelsSource ?? '').trim();
    if (
      modelsSource === 'provider' &&
      !models.filter((id) => id.length <= 256).includes(model)
    ) {
      throw new RpcError('MODEL_NOT_FOUND', `模型不在供应商列表中: ${model}`);
    }
    const compat = providerCompat(baseURL);
    await settings.update('llm-pi-ai', {
      providers: {
        local: {
          displayName: name,
          apiKeyEnv: 'DSH_MODEL_API_KEY',
          api,
          baseURL,
          models: ids.map((id) => ({
            id,
            name: id,
            ...(vision && id === model ? { input: ['text', 'image'] } : {}),
            reasoningEfforts: { off: null, low: 'low', medium: 'medium', high: 'high' },
            ...(compat ? { compat } : {}),
          })),
        },
      },
    });
    await settings.update('agent-default-model', { provider: 'local', model });
    // Old sessions still record the previous model id. Move live ones to the
    // new default now; cold ones are repaired lazily before their next prompt.
    this.invalidateModelChecks();
    void this.migrateLiveSessions(ids);
    return {
      applied: true,
      credentialsApplied,
      keyApplied: apiKey.length > 0,
      settingsApplied: true,
      requiresRestart,
      provider: 'local',
      preset,
      model,
      modelsSource,
      vision,
      models: ids,
    };
  }

  async resetModel(params: AnyRecord): Promise<AnyRecord> {
    const clearKeys = params.clearKeys !== false;
    const credentials = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'credentials');
    if (clearKeys) {
      if (!credentials?.unset) {
        throw new RpcError('UPSTREAM', 'DSH 凭据服务不可用，无法清除 API Key', { retryable: true });
      }
      await credentials.unset('DSH_MODEL_API_KEY');
      await credentials.unset('DEEPSEEK_API_KEY');
    }
    const settings = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'settings');
    const warnings: string[] = [];
    if (settings?.update) {
      for (const [key, value] of [
        ['llm-pi-ai', { providers: {} }],
        ['agent-default-model', {}],
      ] as const) {
        try {
          await settings.update(key, value);
        } catch (error) {
          warnings.push(`${key}: ${error instanceof Error ? error.message : String(error)}`);
        }
      }
    } else {
      warnings.push('DSH 设置服务不可用；重启后将使用内置默认配置');
    }
    this.invalidateModelChecks();
    return { reset: true, keysCleared: clearKeys, warnings };
  }
  async agentPresets(sessionId: string): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    const registry = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'agentPresets');
    if (!registry) throw new RpcError('UPSTREAM', 'Agent 预设服务不可用', { retryable: true });
    const roster = (await registry.remoteExportList?.()) ?? { presets: (await registry.list?.()) ?? [] };
    const projections = await this.projections(sessionId).catch(() => null);
    const values =
      ((projections as AnyRecord | null)?.values as AnyRecord | undefined) ??
      (projections as AnyRecord | null) ??
      {};
    let locked = false;
    // Never call resolveAgent here just to compute `locked`: it resumes a cold
    // session, which races the follow cold read and can rewrite/truncate the
    // same stored log. Only a live session has a turn boundary; for a cold
    // historical session, use projections when they carry it, otherwise stay
    // unlocked so selecting a preset before the first new turn remains legal.
    const sessions = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'sessions');
    const live = sessions?.get?.(sessionId);
    if (live) {
      try {
        const agents = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'agents');
        const boundary = agents?.turnBoundaryOf?.(live);
        locked = boundary?.openTurnStartSeq != null || (Number(boundary?.lastTurn) || 0) > 0;
      } catch {
        locked = false;
      }
    } else {
      locked = values.lastTurn != null || values.openTurnStartSeq != null;
    }
    return {
      sessionId,
      presets: roster?.presets ?? [],
      current: values.agentPreset ?? null,
      locked,
    };
  }

  async selectAgentPreset(sessionId: string, agentPreset: string): Promise<AnyRecord> {
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    if (!agentPreset) throw new RpcError('BAD_REQUEST', '缺少 agentPreset');
    const registry = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'agentPresets');
    if (!registry) throw new RpcError('UPSTREAM', 'Agent 预设服务不可用', { retryable: true });
    return this.withSessionLock(sessionId, async () => {
      const agent = await resolveAgent(this.ctx, sessionId);
      const selected = await registry.select(agent, agentPreset);
      return { ...(await this.agentPresets(sessionId)), selected };
    });
  }

  private pluginManager(): AnyRecord {
    const manager = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'pluginManager');
    if (!manager) throw new RpcError('UPSTREAM', '插件管理器不可用', { retryable: true });
    return manager;
  }

  async pluginsList(params: AnyRecord = {}): Promise<AnyRecord> {
    const manager = this.pluginManager();
    const includeEntries = params.includeEntries !== false;
    const includeRows = params.includeRows !== false;
    const includeIcons = params.includeIcons === true;
    const [bundlesRaw, pluginsRaw] = await Promise.all([
      manager.listBundles?.(),
      manager.listPlugins?.(),
    ]);
    const bundles = Array.isArray(bundlesRaw)
      ? bundlesRaw.map((bundle) =>
          projectBundle(bundle as AnyRecord, { includeRows, includeIcons }),
        )
      : [];
    const entries = Array.isArray(pluginsRaw) ? pluginsRaw : [];
    return {
      bundles,
      plugins: includeEntries
        ? entries.map((entry) =>
            projectEntry(entry as AnyRecord, { includeIcons }),
          )
        : [],
      entryCount: entries.length,
    };
  }

  async setBundleEnabled(name: string, enabled: boolean): Promise<AnyRecord> {
    if (!name) throw new RpcError('BAD_REQUEST', '缺少 bundle 名称');
    const manager = this.pluginManager();
    let bundle: AnyRecord | undefined;
    try {
      const bundles = (await manager.listBundles?.()) ?? [];
      bundle = bundles.find((item: AnyRecord) => item.name === name);
    } catch {
      bundle = undefined;
    }
    const reason = bundleRefusal(bundle, { action: 'toggle', enabled });
    if (reason !== null) {
      const code =
        reason === 'required-bundle' ? 'PLUGIN_REQUIRED_BUNDLE' : 'PLUGIN_PROTECTED';
      throw new RpcError(code, `不能修改 ${name}：${reason}`, {
        details: { bundle: name, reason },
      });
    }
    const result = unwrap<AnyRecord>(
      await manager.setBundleEnabled(name, enabled === true),
    );
    const failure = toggleFailure(result);
    if (failure !== null) {
      throw new RpcError(failure.code, failure.message, {
        details: failure.details,
      });
    }
    return result;
  }

  async setPluginEnabled(id: string, enabled: boolean): Promise<AnyRecord> {
    if (!id) throw new RpcError('BAD_REQUEST', '缺少插件 entryId');
    const manager = this.pluginManager();
    let entry: AnyRecord | undefined;
    try {
      const entries = (await manager.listPlugins?.()) ?? [];
      entry = entries.find((item: AnyRecord) => item.entryId === id);
    } catch {
      entry = undefined;
    }
    const reason = entryRefusal(entry);
    if (reason !== null) {
      throw new RpcError(
        reason === 'kernel-read-only' ? 'PLUGIN_KERNEL_READ_ONLY' : 'PLUGIN_PROTECTED',
        `不能修改插件条目 ${id}：${reason}`,
        { details: { entryId: id, reason } },
      );
    }
    const result = unwrap<AnyRecord>(
      await manager.setPluginEnabled(id, enabled === true),
    );
    const failure = toggleFailure(result);
    if (failure !== null) {
      throw new RpcError(failure.code, failure.message, {
        details: failure.details,
      });
    }
    return result;
  }

  async resolveSessionIdForAgent(agent: AnyRecord | undefined): Promise<string | null> {
    if (!agent) return null;
    const direct = agent.session?.header?.id ?? agent.session?.id ?? agent.sessionId ?? agent.id;
    if (typeof direct === 'string' && direct.length > 0) return direct;
    return null;
  }

  toolInfo(callId: string | undefined): { name?: string; arguments?: string } {
    if (!callId) return {};
    const item = this.toolCalls.get(callId);
    return item ? { name: item.name, arguments: item.arguments } : {};
  }

  attachHostEvents(): () => void {
    const holder = connector(this.ctx);
    const disposers: Array<() => boolean> = [];
    const on = this.ctx.on;
    if (!on) return () => undefined;

    disposers.push(
      on('api-session/added', (summary: DshSessionSummary) => {
        if (!summary?.sessionId) return;
        this.running.set(summary.sessionId, summary.running === true);
        this.titles.set(summary.sessionId, summaryOf(summary).title);
        this.hooks.emit('session.changed', { kind: 'added', session: summaryOf(summary) });
      }),
      on('api-session/removed', (sessionId: string) => {
        this.running.delete(sessionId);
        this.titles.delete(sessionId);
        this.modelCheckedEpoch.delete(sessionId);
        this.hooks.emit('session.changed', { kind: 'removed', sessionId });
      }),
      on('api-session/status', (sessionId: string, running: boolean) => {
        this.running.set(sessionId, running === true);
        this.hooks.emit('session.status', { sessionId, running: running === true }, sessionId);
      }),
      on('api-session/activity', (sessionId: string, updatedAt: number) => {
        this.hooks.emit('session.changed', { kind: 'activity', sessionId, updatedAt });
      }),
    );

    holder.disposers = disposers;
    return () => {
      for (const dispose of disposers) {
        try {
          dispose();
        } catch {
          // ignore
        }
      }
    };
  }

  private handleFrame(sessionId: string, frame: DshFollowFrame): void {
    if (!frame || typeof frame !== 'object') return;
    if (frame.type === 'snapshot') {
      this.coalescer.flushSession(sessionId);
      const items: SnapshotItem[] = [];
      for (const record of (frame.records ?? []) as DshSessionRecord[]) {
        const event = record?.event;
        if (!event) continue;
        const normalized = this.normalizeEvent(sessionId, event, true);
        if (normalized) items.push(normalized);
      }
      this.hooks.emit(
        'session.snapshot',
        {
          sessionId,
          header: frame.header ?? null,
          cursor: frame.cursor ?? 0,
          running: this.isRunning(sessionId),
          items,
        },
        sessionId,
      );
      const baseline = assistantStreamBaseline(frame.assistantStream);
      if (baseline) {
        this.hooks.emit(
          'session.assistant',
          {
            sessionId,
            attemptId: baseline.attemptId,
            revision: baseline.revision,
            index: -1,
            kind: 'text',
            phase: 'start',
            delta: '',
            baseline,
          } satisfies SessionAssistantWire,
          sessionId,
        );
      }
      return;
    }

    if (frame.type === 'event' && frame.event) {
      const normalized = this.normalizeEvent(sessionId, frame.event as DshSessionEvent, false);
      if (normalized) this.emitItem(sessionId, normalized);
      return;
    }

    if (frame.type === 'assistant-stream' && frame.frame) {
      this.normalizeAssistantFrame(sessionId, frame.frame);
    }
  }

  private emitItem(sessionId: string, item: SnapshotItem): void {
    if (item.kind === 'message') this.hooks.emit('session.message', item.data, sessionId);
    else if (item.kind === 'tool') this.hooks.emit('session.tool', item.data, sessionId);
    else if (item.kind === 'turn') this.hooks.emit('session.turn', item.data, sessionId);
  }

  private normalizeEvent(sessionId: string, event: DshSessionEvent, fromSnapshot: boolean): SnapshotItem | null {
    const data = event.data ?? {};
    switch (event.type) {
      case 'user/message': {
        const message = data as AnyRecord;
        const sourceKind =
          typeof message.source?.kind === 'string' ? message.source.kind : undefined;
        // Human prompts are the only user-role messages that belong in the
        // phone transcript. Host-generated context (time snapshot, model-switch
        // notice, skills catalog, approvals, ...) is model-visible but not a
        // human prompt; log it so a future human source kind is diagnosable.
        if (sourceKind !== HUMAN_USER_SOURCE_KIND) {
          this.hooks.log?.(
            'info',
            `过滤非用户来源消息 source.kind=${sourceKind ?? 'undefined'}`,
          );
          return null;
        }
        const text = textOfContent(message.content);
        const images = imagesOfContent(message.content);
        if ((!text && images.length === 0) || text.trim().startsWith('<system-reminder>')) {
          return null;
        }
        // Internal auto-repair prompts are model-visible but must not appear as
        // user messages in the phone transcript or its snapshots.
        if (text.trimStart().startsWith('[[dsh:auto-repair]]')) return null;
        const requestId =
          typeof message.source?.rpcId === 'string' && message.source.rpcId.length > 0
            ? message.source.rpcId
            : undefined;
        const wire: SessionMessageWire = {
          id: message.id ?? `ev_${event.seq}`,
          role: 'user',
          text,
          ts: event.time,
          ...(requestId ? { requestId } : {}),
          ...(sourceKind ? { sourceKind } : {}),
          ...(images.length > 0 ? { images } : {}),
        };
        if (!fromSnapshot) this.coalescer.flushSession(sessionId);
        return { kind: 'message', data: wire };
      }
      case 'assistant/message': {
        const message = data.message ?? {};
        const wire: SessionMessageWire = {
          id: message.id ?? `ev_${event.seq}`,
          role: 'assistant',
          text: textOfContent(message.content),
          ts: event.time,
        };
        this.coalescer.flushSession(sessionId);
        if (!wire.text) return null;
        return { kind: 'message', data: wire };
      }
      case 'tool/call': {
        const callId = String(data.callId ?? '');
        if (!callId) return null;
        // Only the matching tool/result reads this entry; keep the map bounded
        // so a long-lived Host does not retain every tool argument forever.
        if (this.toolCalls.size >= 2048) {
          const oldest = this.toolCalls.keys().next().value;
          if (oldest !== undefined) this.toolCalls.delete(oldest);
        }
        this.toolCalls.set(callId, {
          name: data.name,
          arguments: data.arguments,
          sessionId,
        });
        const wire: SessionToolWire = {
          callId,
          phase: 'call',
          name: data.name,
          arguments: data.arguments,
        };
        this.coalescer.flushSession(sessionId);
        return { kind: 'tool', data: wire };
      }
      case 'tool/result': {
        const message = data.message ?? {};
        const callId = String(message.toolCallId ?? message.source?.callId ?? '');
        const info = callId ? this.toolCalls.get(callId) : undefined;
        const wire: SessionToolWire = {
          callId,
          phase: 'result',
          name: info?.name,
          arguments: info?.arguments,
          result: textOfContent(message.content),
          isError: message.isError === true,
          error: data.error,
        };
        if (callId) this.toolCalls.delete(callId);
        this.coalescer.flushSession(sessionId);
        return { kind: 'tool', data: wire };
      }
      case 'turn/start': {
        this.coalescer.flushSession(sessionId);
        this.running.set(sessionId, true);
        this.hooks.emit('session.status', { sessionId, running: true }, sessionId);
        const wire: SessionTurnWire = { turn: Number(data.turn) || 0, phase: 'start', ts: event.time };
        return { kind: 'turn', data: wire };
      }
      case 'turn/end': {
        this.coalescer.flushSession(sessionId);
        this.running.set(sessionId, false);
        this.hooks.emit('session.status', { sessionId, running: false }, sessionId);
        const reason = data.reason;
        if (reason && typeof reason === 'object' && reason.kind === 'error') {
          const failure = (reason as AnyRecord).error ?? {};
          const failureCode =
            typeof failure.code === 'string' ? failure.code : 'TURN_ERROR';
          const failureMessage =
            typeof failure.message === 'string'
              ? failure.message
              : '本轮执行被中断';
          const classified = classifyTurnFailure(failureCode, failureMessage);
          this.hooks.emit(
            'session.error',
            {
              sessionId,
              code: failureCode,
              message: failureMessage,
              recoverable: classified.recoverable,
              failure: classified.failure,
            },
            sessionId,
          );
        }
        const reasonText = typeof data.reason === 'string' ? data.reason : (data.reason?.kind ?? 'completed');
        if (this.config.features.notifications) {
          this.hooks.emit(
            'notify',
            {
              kind: 'turn-end',
              sessionId,
              title: this.titles.get(sessionId) ?? 'DSH 会话',
              reason: String(reasonText),
            },
            sessionId,
          );
        }
        const wire: SessionTurnWire = {
          turn: Number(data.turn) || 0,
          phase: 'end',
          ts: event.time,
          reason: typeof data.reason === 'string' ? data.reason : safeJson(data.reason),
        };
        return { kind: 'turn', data: wire };
      }
      default:
        return null;
    }
  }

  private normalizeAssistantFrame(sessionId: string, frame: AnyRecord): void {
    const attemptId = String(frame.attemptId ?? 'attempt');
    const revision = Number(frame.revision) || 0;
    if (frame.type === 'start') {
      this.coalescer.flushSession(sessionId);
      this.hooks.emit(
        'session.assistant',
        {
          sessionId,
          attemptId,
          revision,
          index: -1,
          kind: 'text',
          phase: 'start',
          delta: '',
        } satisfies SessionAssistantWire,
        sessionId,
      );
      return;
    }
    if (frame.type === 'end') {
      this.coalescer.flushSession(sessionId);
      this.hooks.emit(
        'session.assistant',
        {
          sessionId,
          attemptId,
          revision,
          index: Number(frame.index) || 0,
          kind: 'text',
          phase: 'end',
          delta: '',
          outcome: frame.outcome,
        } satisfies SessionAssistantWire,
        sessionId,
      );
      return;
    }
    if (frame.type !== 'chunk') return;
    const chunk = frame.chunk;
    if (!chunk || typeof chunk !== 'object') return;
    const frameIndex = Number(frame.index);
    const chunkIndex = Number(chunk.index);
    // `frame.index === 0` is a valid content-block index; do not fall through
    // to chunk.index via `||`, or a per-token chunk index becomes the
    // coalescing key and defeats batching.
    const index = Number.isFinite(frameIndex)
      ? frameIndex
      : Number.isFinite(chunkIndex)
        ? chunkIndex
        : 0;
    if (chunk.type === 'text-delta' && typeof chunk.text === 'string') {
      this.coalescer.push(sessionId, `${attemptId}:text`, {
        sessionId,
        attemptId,
        revision,
        index,
        kind: 'text',
        phase: 'chunk',
        delta: chunk.text,
      });
      return;
    }
    if (chunk.type === 'reasoning-delta' && typeof chunk.text === 'string') {
      this.coalescer.push(sessionId, `${attemptId}:reasoning`, {
        sessionId,
        attemptId,
        revision,
        index,
        kind: 'reasoning',
        phase: 'chunk',
        delta: chunk.text,
      });
      return;
    }
    if (chunk.type === 'tool-call-delta' && typeof chunk.argumentsDelta === 'string') {
      // Tool-call arguments are model-token streams too. Coalesce them with
      // text/reasoning; emitting each delta (and flushing the other kinds on
      // every delta) floods the WebSocket and blocks the phone UI.
      this.coalescer.push(sessionId, `${attemptId}:tool:${chunk.id ?? index}`, {
        sessionId,
        attemptId,
        revision,
        index,
        kind: 'tool-call',
        phase: 'chunk',
        delta: chunk.argumentsDelta,
        toolCallId: chunk.id,
        toolName: chunk.name,
      });
    }
  }
}

interface CoalescedItem {
  sessionId: string;
  attemptId: string;
  revision?: number;
  index: number;
  kind: SessionAssistantWire['kind'];
  phase: 'chunk';
  delta: string;
  toolCallId?: string;
  toolName?: string;
}

/** One flush per session keeps text, reasoning, and tool arguments in order. */
const COALESCE_MS = 40;

class DeltaCoalescer {
  private readonly pending = new Map<string, CoalescedItem>();
  private readonly timers = new Map<string, NodeJS.Timeout>();

  constructor(private readonly flush: (item: CoalescedItem) => void) {}

  push(sessionId: string, key: string, item: CoalescedItem): void {
    const existing = this.pending.get(key);
    if (existing) {
      existing.delta += item.delta;
      return;
    }
    this.pending.set(key, { ...item });
    if (this.timers.has(sessionId)) return;
    const timer = setTimeout(() => this.flushSession(sessionId), COALESCE_MS);
    timer.unref?.();
    this.timers.set(sessionId, timer);
  }

  flushSession(sessionId: string): void {
    const timer = this.timers.get(sessionId);
    if (timer) {
      clearTimeout(timer);
      this.timers.delete(sessionId);
    }
    for (const [key, item] of [...this.pending]) {
      if (item.sessionId !== sessionId) continue;
      this.pending.delete(key);
      if (item.delta) this.flush(item);
    }
  }

  flushAll(): void {
    for (const sessionId of [...this.timers.keys()]) this.flushSession(sessionId);
    for (const [key, item] of [...this.pending]) {
      this.pending.delete(key);
      if (item.delta) this.flush(item);
    }
  }
}
