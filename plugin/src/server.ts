/**
 * LAN WSS server: TLS, admission, pairing/auth, request dispatch, event replay.
 */
import https from 'node:https';
import type { IncomingMessage } from 'node:http';
import type { Duplex } from 'node:stream';
import { WebSocket, WebSocketServer } from 'ws';
import type { GatewayConfig } from './config.js';
import type { TlsMaterial } from './tls.js';
import type { DeviceRecord, HostContext, Tier } from './types.js';
import { TIER_RANK } from './types.js';
import type { DeviceStore } from './devices.js';
import type { PairingManager } from './pairing.js';
import { classifyFollowFailure } from './session-bridge.js';
import type { SessionBridge, FollowHandle } from './session-bridge.js';
import { WorkspaceBridge } from './workspace-bridge.js';
import type { PluginBridge } from './plugin-bridge.js';
import type { ApprovalBridge } from './approvals.js';
import type { QuestionBridge } from './questions.js';
import type { FileBridge } from './files.js';
import type { TerminalBridge } from './terminal.js';
import type { SkillsBridge } from './skills/index.js';
import type { CodeGraphBridge } from './codegraph.js';
import type { StudyMode } from './study.js';
import type { UsageBridge } from './usage-bridge.js';
import type { AuditLog } from './audit.js';
import {
  RpcError,
  authorize,
  encodeError,
  encodeEvent,
  encodeResult,
  parseClientMessage,
  toWireError,
} from './protocol.js';
import {
  isAllowedAddress,
  isLoopback,
  normalizeAddress,
  now,
  randomId,
} from './util.js';

type AnyRecord = Record<string, any>;

const PROTOCOL = 'dsm/1';
const VERSION = '0.1.0';
/** A cold session snapshot on a slow phone can take a while; keep it bounded. */
const FOLLOW_READY_TIMEOUT_MS = 15_000;

function withTimeout<T>(promise: Promise<T>, ms: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      reject(
        new RpcError('UPSTREAM', `订阅超时：${ms}ms 内没有收到会话快照`, {
          retryable: true,
        }),
      );
    }, ms);
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      (error) => {
        clearTimeout(timer);
        reject(error);
      },
    );
  });
}

interface PendingRequest {
  resolve: (value: unknown) => void;
  reject: (error: unknown) => void;
  timer: NodeJS.Timeout;
}

interface ConnState {
  socket: WebSocket;
  remote: string;
  phase: 'hello' | 'authed';
  device?: DeviceRecord;
  tier?: Tier;
  lastSeen: number;
  alive: boolean;
  pending: Map<string, PendingRequest>;
  subscriptions: Map<string, FollowHandle>;
  terminalStreams: Map<string, () => void>;
  rate: { windowStart: number; count: number };
}

interface BufferedEvent {
  seq: number;
  event: string;
  data: unknown;
}

export interface ServerDependencies {
  ctx: HostContext;
  config: GatewayConfig;
  tls: TlsMaterial;
  devices: DeviceStore;
  pairing: PairingManager;
  bridge: SessionBridge;
  plugins: PluginBridge;
  approvals: ApprovalBridge;
  questions: QuestionBridge;
  files: FileBridge;
  terminal: TerminalBridge;
  skills: SkillsBridge;
  codegraph: CodeGraphBridge;
  study: StudyMode;
  usage: UsageBridge;
  audit: AuditLog;
  log: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

export class MobileGatewayServer {
  private readonly config: GatewayConfig;
  private readonly tls: TlsMaterial;
  private readonly devices: DeviceStore;
  private readonly pairing: PairingManager;
  private readonly bridge: SessionBridge;
  private readonly workspaces: WorkspaceBridge;
  private readonly plugins: PluginBridge;
  private readonly approvals: ApprovalBridge;
  private readonly questions: QuestionBridge;
  private readonly files: FileBridge;
  private readonly terminal: TerminalBridge;
  private readonly skills: SkillsBridge;
  private readonly codegraph: CodeGraphBridge;
  private readonly study: StudyMode;
  private readonly usage: UsageBridge;
  private readonly audit: AuditLog;
  private readonly log: ServerDependencies['log'];
  private readonly bootCode = randomId('boot');
  /** Drop high-rate PTY frames above this backlog instead of buffering forever. */
  private static readonly transientBufferLimit = 2 * 1024 * 1024;
  /** A socket this backed up is effectively gone; force reconnect + resync. */
  private static readonly socketBufferLimit = 8 * 1024 * 1024;
  private readonly connections = new Set<ConnState>();
  private readonly byDevice = new Map<string, ConnState>();
  private readonly connectRate = new Map<string, { windowStart: number; count: number }>();
  private readonly events: BufferedEvent[] = [];
  private seq = 0;
  private http: https.Server | null = null;
  private wss: WebSocketServer | null = null;
  private heartbeat: NodeJS.Timeout | null = null;

  constructor(deps: ServerDependencies) {
    this.config = deps.config;
    this.tls = deps.tls;
    this.devices = deps.devices;
    this.pairing = deps.pairing;
    this.bridge = deps.bridge;
    this.workspaces = new WorkspaceBridge(deps.ctx);
    this.plugins = deps.plugins;
    this.approvals = deps.approvals;
    this.questions = deps.questions;
    this.files = deps.files;
    this.terminal = deps.terminal;
    this.skills = deps.skills;
    this.codegraph = deps.codegraph;
    this.study = deps.study;
    this.usage = deps.usage;
    this.audit = deps.audit;
    this.log = deps.log;
  }

  async start(): Promise<void> {
    const server = https.createServer(
      { key: this.tls.key, cert: this.tls.cert, minVersion: 'TLSv1.3' },
      (_req, res) => {
        res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' });
        res.end('MAKERY Gateway');
      },
    );
    const wss = new WebSocketServer({ noServer: true, maxPayload: this.config.security.maxFrameBytes });
    server.on('upgrade', (req, socket, head) => this.handleUpgrade(req, socket, head, wss));
    this.http = server;
    this.wss = wss;

    await new Promise<void>((resolve, reject) => {
      const onError = (error: Error) => reject(error);
      server.once('error', onError);
      server.listen(this.config.port, this.config.host, () => {
        server.off('error', onError);
        resolve();
      });
    });

    this.heartbeat = setInterval(() => this.tickHeartbeat(), 15000);
    this.heartbeat.unref?.();
    if (this.config.security.allowNonLan) {
      this.log('warn', 'security.allowNonLan=true：所有可达来源都会被接受，建议改用 allowedCidrs');
    }
    this.log('info', `listening on wss://${this.config.host}:${this.port}${this.config.path}`);
  }

  stop(): void {
    if (this.heartbeat) clearInterval(this.heartbeat);
    this.heartbeat = null;
    for (const conn of [...this.connections]) {
      try {
        conn.socket.close(1001, 'server shutdown');
      } catch {
        // ignore
      }
    }
    this.connections.clear();
    this.byDevice.clear();
    try {
      this.wss?.close();
    } catch {
      // ignore
    }
    this.wss = null;
    try {
      this.http?.close();
    } catch {
      // ignore
    }
    this.http = null;
  }

  get port(): number {
    const address = this.http?.address();
    return typeof address === 'object' && address ? address.port : this.config.port;
  }

  /** Process-scoped id exposed through `sys.hello`; ownership proof for adopt. */
  get bootId(): string {
    return this.bootCode;
  }

  /** True only after the WSS listener is actually bound. */
  get isListening(): boolean {
    return this.http?.listening === true;
  }

  hasOperator(): boolean {
    for (const conn of this.connections) {
      if (conn.phase === 'authed' && conn.tier && TIER_RANK[conn.tier] >= TIER_RANK.operator) return true;
    }
    return false;
  }

  broadcast(event: string, data: unknown): void {
    const frame = this.record(event, data);
    for (const conn of this.connections) {
      if (conn.phase === 'authed') this.send(conn, frame);
    }
  }

  broadcastToOperators(event: string, data: unknown): void {
    const frame = this.record(event, data);
    for (const conn of this.connections) {
      if (conn.phase === 'authed' && conn.tier && TIER_RANK[conn.tier] >= TIER_RANK.operator) {
        this.send(conn, frame);
      }
    }
  }

  /** Plugin operations are owner-only, plus the device that initiated them. */
  broadcastToOwnersAnd(originDeviceId: string | undefined, event: string, data: unknown): void {
    const frame = this.record(event, data);
    for (const conn of this.connections) {
      if (conn.phase !== 'authed') continue;
      const owner = conn.tier !== undefined && TIER_RANK[conn.tier] >= TIER_RANK.owner;
      const origin =
        originDeviceId !== undefined && conn.device?.deviceId === originDeviceId;
      if (owner || origin) this.send(conn, frame);
    }
  }

  private record(event: string, data: unknown): string {
    this.seq += 1;
    const frame = encodeEvent(event, this.seq, data);
    // Assistant deltas and snapshots are reconstructible from a fresh follow
    // baseline. Plugin operations carry install targets/output and are
    // owner-scoped; neither belongs in a shared replay ring that any authed
    // connection can request after reconnect.
    const replayable =
      event !== 'session.assistant' &&
      event !== 'session.snapshot' &&
      event !== 'plugin.operation';
    if (replayable) {
      this.events.push({ seq: this.seq, event, data });
      const limit = Math.max(this.config.security.resumeMaxEvents, 0);
      while (this.events.length > limit) this.events.shift();
    }
    return frame;
  }

  private handleUpgrade(req: IncomingMessage, socket: Duplex, head: Buffer, wss: WebSocketServer): void {
    const remote = normalizeAddress(req.socket.remoteAddress ?? undefined) ?? '';
    if (!this.config.security.allowNonLan && !isAllowedAddress(remote, this.config.security.allowedCidrs)) {
      this.log('warn', `拒绝非白名单来源 ${remote || 'unknown'}`);
      socket.destroy();
      return;
    }
    if (!this.allowNewConnection(remote)) {
      socket.destroy();
      return;
    }
    if (this.connections.size >= this.config.security.maxConnections) {
      socket.destroy();
      return;
    }
    const url = new URL(req.url ?? '/', 'https://localhost');
    if (url.pathname !== this.config.path) {
      socket.destroy();
      return;
    }
    wss.handleUpgrade(req, socket, head, (ws) => {
      this.accept(ws, remote);
    });
  }

  private allowNewConnection(remote: string): boolean {
    const current = now();
    const entry = this.connectRate.get(remote);
    if (!entry || current - entry.windowStart > 60000) {
      this.connectRate.set(remote, { windowStart: current, count: 1 });
      if (this.connectRate.size > 512) {
        for (const [key, value] of this.connectRate) {
          if (current - value.windowStart > 60000) this.connectRate.delete(key);
        }
      }
      return true;
    }
    entry.count += 1;
    return entry.count <= this.config.security.connectLimitPerMin;
  }

  private accept(socket: WebSocket, remote: string): void {
    const conn: ConnState = {
      socket,
      remote,
      phase: 'hello',
      lastSeen: now(),
      alive: true,
      pending: new Map(),
      subscriptions: new Map(),
      terminalStreams: new Map(),
      rate: { windowStart: now(), count: 0 },
    };
    this.connections.add(conn);
    socket.on('pong', () => {
      conn.alive = true;
      conn.lastSeen = now();
    });
    socket.on('message', (data) => this.onMessage(conn, data.toString()));
    socket.on('close', () => this.closeConnection(conn));
    socket.on('error', () => this.closeConnection(conn));
  }

  private closeConnection(conn: ConnState): void {
    for (const handle of conn.subscriptions.values()) {
      try {
        handle.unsubscribe();
      } catch {
        // ignore
      }
    }
    conn.subscriptions.clear();
    for (const cancel of conn.terminalStreams.values()) {
      try {
        cancel();
      } catch {
        // ignore
      }
    }
    conn.terminalStreams.clear();
    for (const pending of conn.pending.values()) {
      clearTimeout(pending.timer);
      pending.reject(new RpcError('DISCONNECTED', '连接已断开'));
    }
    conn.pending.clear();
    this.connections.delete(conn);
    if (conn.device && this.byDevice.get(conn.device.deviceId) === conn) {
      this.byDevice.delete(conn.device.deviceId);
    }
  }

  private onMessage(conn: ConnState, text: string): void {
    conn.lastSeen = now();
    let message: ReturnType<typeof parseClientMessage>;
    try {
      message = parseClientMessage(text);
    } catch (error) {
      this.send(conn, encodeError('0', toWireError(error)));
      return;
    }

    if ('type' in message) {
      if (message.type === 'ping') {
        this.send(conn, JSON.stringify({ v: 1, type: 'pong', ts: now(), seq: this.seq }));
      }
      return;
    }

    if (!this.allowRequest(conn, message.method)) {
      this.send(conn, encodeError(message.id, { code: 'RATE_LIMITED', message: '请求过于频繁', retryable: true }));
      return;
    }

    void this.dispatch(conn, message.id, message.method, message.params).then(
      (result) => this.send(conn, encodeResult(message.id, result)),
      (error) => this.send(conn, encodeError(message.id, toWireError(error))),
    );
  }

  private allowRequest(conn: ConnState, method: string): boolean {
    if (method === 'sys.ping') return true;
    const current = now();
    if (current - conn.rate.windowStart > 60000) {
      conn.rate.windowStart = current;
      conn.rate.count = 0;
    }
    conn.rate.count += 1;
    return conn.rate.count <= this.config.security.rateLimitPerMin;
  }

  private async dispatch(conn: ConnState, id: string, method: string, params: unknown): Promise<unknown> {
    const started = now();
    try {
      const result = await this.dispatchInner(conn, method, params, id);
      this.audit.write({
        ts: started,
        deviceId: conn.device?.deviceId,
        method,
        sessionId: this.sessionIdOf(params),
        ok: true,
        durationMs: now() - started,
      });
      return result;
    } catch (error) {
      const wire = toWireError(error);
      this.audit.write({
        ts: started,
        deviceId: conn.device?.deviceId,
        method,
        sessionId: this.sessionIdOf(params),
        ok: false,
        code: wire.code,
        durationMs: now() - started,
      });
      throw error;
    }
  }

  private sessionIdOf(params: unknown): string | undefined {
    if (!params || typeof params !== 'object') return undefined;
    const value = (params as AnyRecord).sessionId;
    return typeof value === 'string' ? value : undefined;
  }

  private async dispatchInner(conn: ConnState, method: string, params: unknown, requestId: string): Promise<unknown> {
    const input = (params && typeof params === 'object' ? params : {}) as AnyRecord;

    if (method === 'sys.hello') {
      return this.helloPayload(conn);
    }

    if (method === 'pair.request') {
      if (conn.phase === 'authed') throw new RpcError('ALREADY_PAIRED', '设备已认证');
      const verified = this.pairing.verifyCode(String(input.code ?? ''));
      if (!verified.ok) throw new RpcError(verified.code ?? 'PAIR_CODE_INVALID', verified.message ?? '配对失败');
      const tier: Tier = isLoopback(conn.remote)
        ? 'owner'
        : this.config.pairing.defaultTier;
      const paired = this.devices.pair(String(input.label ?? 'Android phone'), tier);
      conn.phase = 'authed';
      conn.device = this.devices.get(paired.device.deviceId);
      conn.tier = tier;
      this.byDevice.set(paired.device.deviceId, conn);
      this.pairing.issueCode();
      return {
        deviceId: paired.device.deviceId,
        token: paired.token,
        tier,
        server: this.serverInfo(),
      };
    }

    if (method === 'sys.auth') {
      const device = this.devices.authenticate(String(input.deviceId ?? ''), String(input.token ?? ''));
      if (!device) throw new RpcError('AUTH_FAILED', '设备令牌无效或已解绑');
      this.authenticateConnection(conn, device);
      return {
        tier: conn.tier ?? device.tier,
        device: this.publicDevice(device),
        server: this.serverInfo(),
      };
    }

    if (method === 'sys.resume') {
      const device = this.devices.authenticate(String(input.deviceId ?? ''), String(input.token ?? ''));
      if (!device) throw new RpcError('AUTH_FAILED', '设备令牌无效或已解绑');
      this.authenticateConnection(conn, device);
      const lastSeq = Number.isSafeInteger(input.lastSeq) ? Number(input.lastSeq) : 0;
      const buffer = this.events;
      let resyncRequired = false;
      let replayed = 0;
      if (lastSeq > 0) {
        if (buffer.length === 0 || lastSeq < buffer[0]!.seq - 1) {
          resyncRequired = true;
        } else {
          const pending = buffer.filter((entry) => entry.seq > lastSeq);
          for (const entry of pending) {
            this.send(conn, encodeEvent(entry.event, entry.seq, entry.data));
            replayed += 1;
          }
        }
      }
      return {
        tier: conn.tier ?? device.tier,
        device: this.publicDevice(device),
        resyncRequired,
        replayed,
        server: this.serverInfo(),
      };
    }

    if (conn.phase !== 'authed' || !conn.device || !conn.tier) {
      throw new RpcError('AUTH_REQUIRED', '请先配对或认证');
    }
    authorize(conn.tier, method);

    switch (method) {
      case 'sys.info':
        return this.serverInfo();
      case 'pair.status':
        return { paired: true, device: this.publicDevice(conn.device), server: this.serverInfo() };
      case 'device.list':
        return { devices: this.devices.list() };
      case 'device.revoke': {
        const deviceId = String(input.deviceId ?? '');
        if (!deviceId) throw new RpcError('BAD_REQUEST', '缺少 deviceId');
        const revoked = this.devices.revoke(deviceId);
        if (revoked) {
          const target = this.byDevice.get(deviceId);
          if (target) {
            try {
              target.socket.close(4001, 'device revoked');
            } catch {
              // ignore
            }
          }
        }
        return { revoked };
      }
      case 'session.list':
        return this.bridge.list({ cursor: typeof input.cursor === 'string' ? input.cursor : undefined });
      case 'usage.headline':
        return this.usage.headline();
      case 'usage.summary':
        return this.usage.summary(input);
      case 'session.page':
        return this.bridge.page(input);
      case 'session.projections':
        return this.bridge.projections(String(input.sessionId ?? ''));
      case 'session.attachment':
        return this.bridge.attachment(
          String(input.sessionId ?? ''),
          input.attachment && typeof input.attachment === 'object'
            ? (input.attachment as AnyRecord)
            : {},
        );
      case 'session.follow': {
        const sessionId = String(input.sessionId ?? '');
        if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
        // Automatic reconnect/resync calls reuse the existing iterator;
        // re-following used to abort the upstream stream. An explicit refresh
        // (`force`) still replaces it so the user can request a new baseline.
        // A dead iterator (follow lost) is never reused: that is what made the
        // old "重新订阅" button a no-op.
        const force = input.force === true;
        let existing = conn.subscriptions.get(sessionId);
        if (existing && !existing.isActive()) {
          conn.subscriptions.delete(sessionId);
          existing = undefined;
        }
        if (force) existing?.unsubscribe();
        let handle = force ? undefined : existing;
        const created = handle === undefined;
        if (!handle) {
          handle = this.bridge.follow(sessionId);
          conn.subscriptions.set(sessionId, handle);
        }
        if (created) {
          try {
            await withTimeout(handle.ready, FOLLOW_READY_TIMEOUT_MS);
          } catch (error) {
            if (conn.subscriptions.get(sessionId) === handle) {
              conn.subscriptions.delete(sessionId);
            }
            handle.unsubscribe();
            const failure = classifyFollowFailure(error);
            throw new RpcError(failure.code, failure.message, {
              retryable: failure.retryable,
            });
          }
        }
        return { subscribed: true, sessionId, reused: !created };
      }
      case 'session.history':
        return this.bridge.history(
          String(input.sessionId ?? ''),
          Number(input.maxMessages) || 200,
        );
      case 'session.fork': {
        // Rescue path for a session whose live subscription cannot be
        // restored: DSH's fork only READS the stored log (no agent resume) and
        // creates a new session seeded with events up to the last completed
        // turn. The original log stays untouched.
        const sessionId = String(input.sessionId ?? '');
        if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
        const atSeq = Number.isSafeInteger(input.atSeq) ? Number(input.atSeq) : undefined;
        return this.bridge.fork({
          sessionId,
          ...(atSeq === undefined ? {} : { atSeq }),
        });
      }
      case 'host.flush':
        return this.bridge.flushHost();
      case 'session.unfollow': {
        const sessionId = String(input.sessionId ?? '');
        const handle = conn.subscriptions.get(sessionId);
        handle?.unsubscribe();
        conn.subscriptions.delete(sessionId);
        return { unsubscribed: !!handle };
      }
      case 'session.create':
        return this.bridge.create(input);
      case 'session.prompt':
        return this.bridge.prompt({
          sessionId: String(input.sessionId ?? ''),
          text: String(input.text ?? ''),
          requestId: typeof input.requestId === 'string' ? input.requestId : undefined,
          receiptId: typeof input.receiptId === 'string' ? input.receiptId : undefined,
          attachments: Array.isArray(input.attachments)
            ? input.attachments
                .filter((item): item is Record<string, unknown> => !!item && typeof item === 'object')
                .map((item) => ({
                  receiptId: typeof item.receiptId === 'string' ? item.receiptId : undefined,
                  kind: typeof item.kind === 'string' ? item.kind : undefined,
                }))
            : undefined,
          delivery:
            input.delivery === 'steer' || input.delivery === 'queue'
              ? input.delivery
              : undefined,
        });
      case 'session.cancel':
        return this.bridge.cancel(String(input.sessionId ?? ''));
      case 'session.rename':
        return this.bridge.rename(String(input.sessionId ?? ''), String(input.title ?? ''));
      case 'workspace.list':
        return this.workspaces.list();
      case 'workspace.pinSession':
        return this.workspaces.pinSession(input.sessionId);
      case 'workspace.unpinSession':
        return this.workspaces.unpinSession(input.sessionId);
      case 'workspace.archiveSession':
        return this.workspaces.archiveSession(input.sessionId, input.stopActivity);
      case 'workspace.unarchiveSession':
        return this.workspaces.unarchiveSession(input.sessionId);
      case 'workspace.rename':
        return this.workspaces.rename(input.workspaceId, input.title);
      case 'workspace.delete':
        return this.workspaces.delete(input.workspaceId);
      case 'session.selectModel':
        return this.bridge.selectModel(input);
      case 'session.modelCatalog':
        return this.bridge.modelCatalog();
      case 'session.permissionState':
        return this.bridge.permissionState(String(input.sessionId ?? ''));
      case 'session.setPermission':
        return this.bridge.setPermission(
          String(input.sessionId ?? ''),
          typeof input.preset === 'string' ? input.preset : undefined,
          typeof input.planMode === 'boolean' ? input.planMode : undefined,
        );
      case 'session.setPlanMode':
        return this.bridge.setPlanMode(
          String(input.sessionId ?? ''),
          input.active === true,
        );
      case 'study.capabilities':
        return this.study.capabilities();
      case 'study.state':
        return this.study.state(String(input.sessionId ?? ''));
      case 'study.setMode':
        return this.study.setMode(
          String(input.sessionId ?? ''),
          input.active === true,
        );
      case 'models.configure':
        return this.bridge.configureModel(input);
      case 'models.reset':
        return this.bridge.resetModel(input);
      case 'session.agentPresets':
        return this.bridge.agentPresets(String(input.sessionId ?? ''));
      case 'session.selectAgentPreset':
        return this.bridge.selectAgentPreset(
          String(input.sessionId ?? ''),
          String(input.agentPreset ?? ''),
        );
      case 'plugins.list':
        return this.bridge.pluginsList(input);
      case 'plugins.mobileContributions':
        return this.plugins.mobileContributions();
      case 'plugins.settings':
        return { settings: this.plugins.settings() };
      case 'plugins.setSettings':
        return {
          settings: this.plugins.setSettings(input),
        };
      case 'plugins.setBundleEnabled':
        return this.bridge.setBundleEnabled(
          String(input.name ?? ''),
          input.enabled === true,
        );
      case 'plugins.setPluginEnabled':
        return this.bridge.setPluginEnabled(
          String(input.entryId ?? ''),
          input.enabled === true,
        );
      case 'plugins.indexes':
        return { indexes: await this.plugins.indexes() };
      case 'plugins.setIndexes':
        if (!Array.isArray(input.urls)) {
          throw new RpcError('BAD_REQUEST', 'urls 必须是数组');
        }
        await this.plugins.setIndexes({ urls: input.urls });
        return { saved: true };
      case 'plugins.catalog':
        return this.plugins.catalog(input);
      case 'plugins.detail':
        return this.plugins.detail(input);
      case 'plugins.entryDetail':
        return this.plugins.entryDetail(input);
      case 'plugins.registries':
        return this.plugins.registries();
      case 'plugins.inspect':
        return this.plugins.inspect(input);
      case 'plugins.install':
        return this.plugins.install(input, conn.device?.deviceId);
      case 'plugins.uninstall':
        return this.plugins.uninstall(input, conn.device?.deviceId);
      case 'plugins.update':
        return this.plugins.update(input, conn.device?.deviceId);
      case 'plugins.cancelInstall':
        return this.plugins.cancel(input);
      case 'plugins.operation':
        return {
          operation: this.plugins.operation(String(input.operationId ?? '')),
        };
      case 'plugins.lastOperation':
        return { operation: this.plugins.lastOperation() };
      case 'plugins.checkUpdates':
        return this.plugins.checkUpdates({
          names: Array.isArray(input.names) ? input.names : [],
        });
      case 'skills.list':
        return this.skills.list();
      case 'skills.read':
        return this.skills.read(input);
      case 'skills.save':
        return this.skills.save(input);
      case 'skills.delete':
        return this.skills.delete(input);
      case 'skills.setEnabled':
        return this.skills.setEnabled(input);
      case 'skills.install':
        return this.skills.install(input);
      case 'skills.export':
        return this.skills.export(input);
      case 'skills.validate':
        return this.skills.validate(input);
      case 'codegraph.info':
        return this.codegraph.info();
      case 'codegraph.status':
        return await this.codegraph.status(input.workspace);
      case 'codegraph.init':
        return this.codegraph.start(input.workspace, 'init');
      case 'codegraph.sync':
        return this.codegraph.start(input.workspace, 'sync');
      case 'codegraph.rebuild':
        return this.codegraph.start(input.workspace, 'rebuild');
      case 'codegraph.operation':
        return { operation: this.codegraph.getOperation(input.operationId) };
      case 'codegraph.cancel':
        return this.codegraph.cancel(input.operationId);
      case 'codegraph.delete':
        return this.codegraph.deleteIndex(input.workspace);
      case 'approval.decide':
        return { decided: this.approvals.decide(String(input.approvalId ?? ''), input.outcome) };
      case 'question.answer':
        return {
          answered: this.questions.answer(
            String(input.requestId ?? ''),
            Array.isArray(input.answers) ? input.answers : [],
          ),
        };
      case 'question.cancel':
        return { cancelled: this.questions.cancel(String(input.requestId ?? '')) };
      case 'question.pending':
        return { items: this.questions.pendingFor(String(input.sessionId ?? '')) };
      case 'file.list':
        this.assertFiles();
        return this.files.list(String(input.sessionId ?? ''), typeof input.path === 'string' ? input.path : undefined);
      case 'file.stat':
        this.assertFiles();
        return this.files.stat(String(input.sessionId ?? ''), String(input.path ?? ''));
      case 'file.read':
        this.assertFiles();
        return this.files.read(
          String(input.sessionId ?? ''),
          String(input.path ?? ''),
          Number(input.offset) || 1,
          Number(input.limit) || 200,
        );
      case 'file.readBytes':
        this.assertFiles();
        return this.files.readBytes(
          String(input.sessionId ?? ''),
          String(input.path ?? ''),
          Number(input.offset) || 0,
          Number(input.length) || 262144,
        ).then((result) => ({
          ...result,
          data: Buffer.from((result as AnyRecord).data ?? new Uint8Array()).toString('base64'),
        }));
      case 'file.download.start':
        this.assertFiles();
        return this.files.startDownload(String(input.sessionId ?? ''), String(input.path ?? ''));
      case 'file.download.chunk':
        this.assertFiles();
        return this.files.downloadChunk(
          String(input.downloadId ?? ''),
          Number(input.offset) || 0,
          Number(input.length) || 262144,
        );
      case 'file.download.cancel':
        this.assertFiles();
        return { cancelled: this.files.cancelDownload(String(input.downloadId ?? '')) };
      case 'file.upload.start':
        this.assertFiles();
        return this.files.startUpload(
          String(input.sessionId ?? ''),
          String(input.name ?? 'upload.bin'),
          Number(input.size) || 0,
          typeof input.mediaType === 'string' ? input.mediaType : undefined,
        );
      case 'file.upload.chunk':
        this.assertFiles();
        return this.files.appendUpload(String(input.uploadId ?? ''), String(input.data ?? ''));
      case 'file.upload.finish':
        this.assertFiles();
        return this.files.finishUpload(String(input.uploadId ?? ''));
      case 'file.upload.cancel':
        this.assertFiles();
        return { cancelled: this.files.cancelUpload(String(input.uploadId ?? '')) };
      case 'terminal.list':
        this.assertTerminal();
        return { terminals: this.terminal.list(String(input.sessionId ?? '')) };
      case 'terminal.shells':
        this.assertTerminal();
        return { shells: await this.terminal.shells(String(input.sessionId ?? '')) };
      case 'terminal.environment':
        this.assertTerminal();
        return this.terminal.environment(String(input.sessionId ?? ''));
      case 'terminal.create':
        this.assertTerminal();
        return this.terminal.create(
          String(input.sessionId ?? ''),
          typeof input.shellPath === 'string' ? input.shellPath : undefined,
        );
      case 'terminal.follow': {
        this.assertTerminal();
        const sessionId = String(input.sessionId ?? '');
        const id = String(input.id ?? '');
        const attachmentId = String(input.attachmentId ?? randomId('att'));
        const streamId = randomId('ts');
        const cancel = await this.terminal.follow(sessionId, id, attachmentId, (frame) => {
          this.sendTransient(conn, 'terminal.frame', { streamId, frame });
        });
        conn.terminalStreams.set(streamId, cancel);
        return { streamId, attachmentId, id };
      }
      case 'terminal.command':
        this.assertTerminal();
        return this.terminal.command(
          String(input.sessionId ?? ''),
          String(input.id ?? ''),
          String(input.attachmentId ?? ''),
          String(input.command ?? ''),
        );
      case 'terminal.resize':
        this.assertTerminal();
        await this.terminal.resize(
          String(input.sessionId ?? ''),
          String(input.id ?? ''),
          String(input.attachmentId ?? ''),
          Number(input.cols) || 100,
          Number(input.rows) || 30,
        );
        return { resized: true };
      case 'terminal.close':
        this.assertTerminal();
        await this.terminal.close(String(input.sessionId ?? ''), String(input.id ?? ''));
        return { closed: true };
      default:
        throw new RpcError('UNKNOWN_METHOD', `未知方法: ${method} (${requestId})`);
    }
  }

  private assertFiles(): void {
    if (!this.config.features.files) throw new RpcError('UNSUPPORTED', '文件功能未启用');
  }

  private assertTerminal(): void {
    if (!this.config.features.terminal) throw new RpcError('UNSUPPORTED', '终端功能未启用');
  }

  private sendTransient(conn: ConnState, event: string, data: unknown): void {
    // Terminal frames are the only high-rate transient stream. Dropping while
    // the socket is backed up bounds Host memory; the page already caps its
    // scrollback and a re-follow redraws the screen.
    if (conn.socket.bufferedAmount > MobileGatewayServer.transientBufferLimit) {
      return;
    }
    this.seq += 1;
    this.send(conn, encodeEvent(event, this.seq, data));
  }

  private authenticateConnection(conn: ConnState, device: DeviceRecord): void {
    conn.phase = 'authed';
    conn.device = device;
    // The bundled app controls its own loopback Host; LAN devices keep their
    // configured tier. This also upgrades existing local tokens after the
    // plugin lifecycle RPCs became owner-only.
    conn.tier = isLoopback(conn.remote) ? 'owner' : device.tier;
    this.byDevice.set(device.deviceId, conn);
  }

  private helloPayload(conn: ConnState): AnyRecord {
    return {
      proto: PROTOCOL,
      version: VERSION,
      serverId: this.tls.fingerprint,
      bootId: this.bootCode,
      name: this.config.name,
      fingerprint: this.tls.fingerprint,
      pairingRequired: conn.phase !== 'authed',
      serverTime: now(),
      capabilities: {
        sessions: true,
        approvals: true,
        files: this.config.features.files,
        terminal: this.config.features.terminal,
        notifications: this.config.features.notifications,
      },
    };
  }

  private serverInfo(): AnyRecord {
    return {
      name: this.config.name,
      version: VERSION,
      proto: PROTOCOL,
      bootId: this.bootCode,
      fingerprint: this.tls.fingerprint,
      host: this.config.host,
      port: this.port,
      pairedDevices: this.devices.count(),
      onlineDevices: this.byDevice.size,
    };
  }

  private publicDevice(device: DeviceRecord): AnyRecord {
    return {
      deviceId: device.deviceId,
      label: device.label,
      tier: device.tier,
      pairedAt: device.pairedAt,
      lastSeen: device.lastSeen,
    };
  }

  private send(conn: ConnState, text: string): void {
    if (conn.socket.readyState !== WebSocket.OPEN) return;
    if (conn.socket.bufferedAmount > MobileGatewayServer.socketBufferLimit) {
      // The peer stopped draining (frozen app / dead network). Closing makes
      // the client reconnect and resync instead of growing Host memory
      // without bound.
      try {
        conn.socket.close(1013, 'backpressure');
      } catch {
        // ignore
      }
      return;
    }
    try {
      conn.socket.send(text);
    } catch {
      // ignore
    }
  }

  private tickHeartbeat(): void {
    const current = now();
    for (const conn of [...this.connections]) {
      if (!conn.alive && current - conn.lastSeen > 45000) {
        try {
          conn.socket.terminate();
        } catch {
          // ignore
        }
        this.closeConnection(conn);
        continue;
      }
      conn.alive = false;
      try {
        conn.socket.ping();
      } catch {
        // ignore
      }
    }
  }
}
