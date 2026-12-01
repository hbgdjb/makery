/**
 * Approval bridge: listens to DSH's scoped `approval/request` waterfall ahead
 * of the desktop UI, asks paired phones, and falls back to the next answerer
 * after a timeout.
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { GatewayConfig } from './config.js';
import { RpcError } from './protocol.js';
import type { ApprovalRequestWire, HostContext } from './types.js';
import { now, randomId } from './util.js';

type ApprovalOutcome = 'allowed-once' | 'rejected' | 'cancelled' | 'unavailable';
type AnyRecord = Record<string, any>;

function debugApproval(event: string, data: AnyRecord): void {
  if (process.env.DSH_MOBILE_DEBUG !== '1') return;
  try {
    const dir = path.join(os.homedir(), '.dsh', 'mobile-gateway');
    fs.mkdirSync(dir, { recursive: true });
    fs.appendFileSync(
      path.join(dir, 'approval-debug.log'),
      `${new Date().toISOString()} ${event} ${JSON.stringify(data)}\n`,
      { mode: 0o600 },
    );
  } catch {
    // diagnostics only
  }
}

interface PendingApproval {
  approvalId: string;
  sessionId: string;
  resolve: (outcome: ApprovalOutcome) => void;
  timer: NodeJS.Timeout;
  cleanup: () => void;
}

export interface ApprovalHooks {
  hasOperator: () => boolean;
  broadcast: (event: string, data: unknown) => void;
  resolveSessionId: (agent: AnyRecord | undefined) => Promise<string | null>;
  toolInfo: (callId: string | undefined) => { name?: string; arguments?: string };
  log: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

function truncate(value: string | undefined, max = 2000): string | undefined {
  if (!value) return undefined;
  return value.length > max ? `${value.slice(0, max)}…` : value;
}

export class ApprovalBridge {
  private readonly pending = new Map<string, PendingApproval>();
  private dispose: (() => boolean) | undefined;

  constructor(
    private readonly ctx: HostContext,
    private readonly config: GatewayConfig,
    private readonly hooks: ApprovalHooks,
  ) {}

  start(): void {
    if (!this.ctx.on) {
      this.hooks.log('warn', 'approval/request 不可用：ctx.on 缺失');
      return;
    }
    this.dispose = this.ctx.on(
      'approval/request',
      async (req: AnyRecord, next: () => Promise<ApprovalOutcome>): Promise<ApprovalOutcome> => {
        try {
          return await this.handle(req, next);
        } catch (error) {
          this.hooks.log('warn', '审批桥处理失败，交给桌面端', error);
          return next();
        }
      },
      { prepend: true, global: true },
    );
  }

  stop(): void {
    this.dispose?.();
    this.dispose = undefined;
    for (const entry of this.pending.values()) {
      clearTimeout(entry.timer);
      entry.cleanup();
      entry.resolve('unavailable');
    }
    this.pending.clear();
  }

  decide(approvalId: string, outcome: unknown): boolean {
    if (outcome !== 'allowed-once' && outcome !== 'rejected') {
      throw new RpcError('BAD_REQUEST', '审批结果只能是 allowed-once 或 rejected');
    }
    const entry = this.pending.get(approvalId);
    if (!entry) {
      debugApproval('decide-missing', { approvalId, outcome });
      throw new RpcError('NOT_FOUND', '审批请求不存在或已结束');
    }
    debugApproval('decide', { approvalId, outcome });
    this.pending.delete(approvalId);
    clearTimeout(entry.timer);
    entry.cleanup();
    this.hooks.broadcast('approval.resolved', { approvalId, outcome });
    entry.resolve(outcome);
    return true;
  }

  pendingCount(): number {
    return this.pending.size;
  }

  private async handle(req: AnyRecord, next: () => Promise<ApprovalOutcome>): Promise<ApprovalOutcome> {
    debugApproval('received', {
      toolName: req?.toolName,
      callId: req?.callId,
      hasOperator: this.hooks.hasOperator(),
      agentId: req?.agent?.id,
      sessionId: req?.agent?.session?.header?.id,
    });
    if (this.config.security.approvalTimeoutMs <= 0) return next();
    if (!this.hooks.hasOperator()) {
      debugApproval('skip-no-operator', {});
      return next();
    }

    const sessionId = (await this.hooks.resolveSessionId(req?.agent)) ?? '';
    const approvalId = randomId('ap');
    const callId = typeof req?.callId === 'string' ? req.callId : undefined;
    const info = this.hooks.toolInfo(callId);
    const expiresAt = now() + this.config.security.approvalTimeoutMs;
    const wire: ApprovalRequestWire = {
      approvalId,
      sessionId,
      toolName: String(req?.toolName ?? info.name ?? 'tool'),
      callId,
      argsPreview: truncate(info.arguments),
      reason:
        req?.reason ??
        (req?.displayReason && typeof req.displayReason === 'object'
          ? String(req.displayReason.zh ?? req.displayReason['zh-CN'] ?? req.displayReason.en ?? '')
          : undefined),
      expiresAt,
    };

    const decision = new Promise<ApprovalOutcome | 'timeout' | 'cancelled'>((resolve) => {
      let entry: PendingApproval | undefined;
      let cleanup = () => undefined;
      const timer = setTimeout(() => {
        this.pending.delete(approvalId);
        cleanup();
        this.hooks.broadcast('approval.resolved', { approvalId, outcome: 'timeout' });
        resolve('timeout');
      }, this.config.security.approvalTimeoutMs);
      timer.unref?.();

      const onAbort = () => {
        this.pending.delete(approvalId);
        clearTimeout(timer);
        cleanup();
        this.hooks.broadcast('approval.resolved', { approvalId, outcome: 'cancelled' });
        resolve('cancelled');
      };
      const signal: AbortSignal | undefined = req?.signal;
      if (signal?.aborted) {
        onAbort();
      } else {
        signal?.addEventListener('abort', onAbort, { once: true });
      }

      cleanup = () => {
        signal?.removeEventListener('abort', onAbort);
      };

      entry = {
        approvalId,
        sessionId,
        resolve: (outcome) => resolve(outcome),
        timer,
        cleanup,
      };
      this.pending.set(approvalId, entry);
    });

    this.hooks.broadcast('approval.request', wire);
    if (this.config.features.notifications) {
      this.hooks.broadcast('notify', {
        kind: 'approval',
        approvalId,
        sessionId,
        toolName: wire.toolName,
      });
    }
    debugApproval('broadcast', { approvalId, sessionId, toolName: wire.toolName });

    const result = await decision;
    if (result === 'timeout') {
      this.hooks.log('info', `审批超时，交给桌面端: ${approvalId}`);
      return next();
    }
    if (result === 'cancelled') return 'cancelled';
    return result;
  }
}
