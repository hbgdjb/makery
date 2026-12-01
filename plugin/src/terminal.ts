/** Session-owned terminal bridge with a command whitelist and audit trail. */
import type { GatewayConfig } from './config.js';
import { resolveAgent, service } from './dsh-services.js';
import type { AuditLog } from './audit.js';
import { RpcError } from './protocol.js';
import type { HostContext } from './types.js';
import { randomId } from './util.js';

type AnyRecord = Record<string, any>;

type InputCommand =
  | { type: 'write'; sequence: number; data: string }
  | { type: 'resize'; sequence: number; cols: number; rows: number };

/** Async command channel consumed by the Host terminal attachment. */
class InputQueue implements AsyncIterable<InputCommand> {
  private readonly items: InputCommand[] = [];
  private waiter?: (result: IteratorResult<InputCommand>) => void;
  private ended = false;

  push(item: InputCommand): void {
    if (this.ended) return;
    const waiter = this.waiter;
    if (waiter) {
      this.waiter = undefined;
      waiter({ value: item, done: false });
      return;
    }
    this.items.push(item);
  }

  end(): void {
    if (this.ended) return;
    this.ended = true;
    this.items.length = 0;
    const waiter = this.waiter;
    this.waiter = undefined;
    waiter?.({ value: undefined, done: true });
  }

  [Symbol.asyncIterator](): AsyncIterator<InputCommand> {
    return {
      next: () => {
        const item = this.items.shift();
        if (item) return Promise.resolve({ value: item, done: false });
        if (this.ended) return Promise.resolve({ value: undefined, done: true });
        return new Promise((resolve) => {
          this.waiter = resolve;
        });
      },
      return: () => {
        this.end();
        return Promise.resolve({ value: undefined, done: true });
      },
    };
  }
}

/** One live attachment: exclusive input control plus ordered frames. */
class LiveAttachment {
  readonly input = new InputQueue();
  readonly abort = new AbortController();
  private sequence = 0;

  constructor(
    readonly attachmentId: string,
    readonly key: string,
  ) {}

  write(data: string): void {
    this.input.push({ type: 'write', sequence: ++this.sequence, data });
  }

  resize(cols: number, rows: number): void {
    this.input.push({ type: 'resize', sequence: ++this.sequence, cols, rows });
  }

  cancel(): void {
    this.abort.abort();
    this.input.end();
  }
}

export class TerminalBridge {
  private readonly attachments = new Map<string, LiveAttachment>();

  constructor(
    private readonly ctx: HostContext,
    private readonly config: GatewayConfig,
    private readonly audit: AuditLog,
    private readonly log: (level: 'info' | 'warn', message: string, error?: unknown) => void,
  ) {}

  private controller(): AnyRecord {
    return service<AnyRecord>(this.ctx, 'terminalController');
  }

  private allowedCommands(): string[] {
    return this.config.terminal.allowedCommands
      .split(',')
      .map((item) => item.trim().toLowerCase())
      .filter(Boolean);
  }

  private key(sessionId: string, id: string): string {
    return `${sessionId}\u0000${id}`;
  }

  list(sessionId: string): AnyRecord[] {
    return this.controller().list(sessionId) as AnyRecord[];
  }

  async shells(sessionId: string): Promise<AnyRecord[]> {
    const agent = await resolveAgent(this.ctx, sessionId);
    return (await this.controller().shells(agent, AbortSignal.timeout(15000))) as AnyRecord[];
  }

  async environment(sessionId: string): Promise<AnyRecord> {
    const agent = await resolveAgent(this.ctx, sessionId);
    return this.controller().environment(agent, AbortSignal.timeout(15000));
  }

  async create(sessionId: string, shellPath?: string): Promise<AnyRecord> {
    const agent = await resolveAgent(this.ctx, sessionId);
    const request: AnyRecord = {
      id: randomId('term'),
      cols: 100,
      rows: 30,
    };
    if (shellPath) request.shellPath = shellPath;
    return this.controller().create(agent, request, AbortSignal.timeout(15000));
  }

  async follow(
    sessionId: string,
    id: string,
    attachmentId: string,
    onFrame: (frame: unknown) => void,
  ): Promise<() => void> {
    const agent = await resolveAgent(this.ctx, sessionId);
    const controller = this.controller();

    // Current Host builds attach a terminal through the terminal object itself.
    // Older builds expose controller.follow(agent, id, attachmentId, signal).
    if (typeof controller.terminal === 'function') {
      const key = this.key(sessionId, id);
      this.attachments.get(key)?.cancel();
      let terminal: AnyRecord;
      try {
        terminal = controller.terminal(agent, id);
      } catch (error) {
        throw new RpcError('NOT_FOUND', error instanceof Error ? error.message : String(error));
      }
      if (typeof terminal?.attach !== 'function') {
        throw new RpcError('INTERNAL', 'terminal.attach missing on Host terminal');
      }
      const live = new LiveAttachment(attachmentId, key);
      this.attachments.set(key, live);
      const limits = controller.config ?? {
        maxInputBytes: 65536,
        maxCols: 500,
        maxRows: 200,
      };
      void (async () => {
        try {
          const frames = terminal.attach(live.input, limits, live.abort.signal) as AsyncIterable<unknown>;
          for await (const frame of frames) {
            if (live.abort.signal.aborted) break;
            onFrame(frame);
          }
        } catch (error) {
          if (!live.abort.signal.aborted) {
            this.log('warn', `terminal attach 失败: ${sessionId}/${id}`, error);
            onFrame({ type: 'state', error: error instanceof Error ? error.message : String(error) });
          }
        } finally {
          if (this.attachments.get(key) === live) this.attachments.delete(key);
        }
      })();
      return () => {
        live.cancel();
        if (this.attachments.get(key) === live) this.attachments.delete(key);
      };
    }

    if (typeof controller.follow !== 'function') {
      const proto = Object.getOwnPropertyNames(Object.getPrototypeOf(controller) ?? {}).join(',');
      throw new RpcError('INTERNAL', `terminalController.follow missing; proto=${proto}`);
    }
    const abort = new AbortController();
    const iterator = controller.follow(agent, id, attachmentId, abort.signal) as AsyncIterable<unknown>;
    void (async () => {
      try {
        for await (const frame of iterator) {
          if (abort.signal.aborted) break;
          onFrame(frame);
        }
      } catch (error) {
        if (!abort.signal.aborted) {
          this.log('warn', `terminal follow 失败: ${sessionId}/${id}`, error);
          onFrame({ type: 'state', error: error instanceof Error ? error.message : String(error) });
        }
      }
    })();
    return () => abort.abort();
  }

  async command(sessionId: string, id: string, attachmentId: string, command: string): Promise<AnyRecord> {
    const text = String(command ?? '').trim();
    if (!text) throw new RpcError('BAD_REQUEST', '命令不能为空');
    if (/[\n\r]/.test(text)) throw new RpcError('BAD_REQUEST', '一次只能执行一条命令');
    if (/[;&|<>]/.test(text)) throw new RpcError('FORBIDDEN', '命令不允许包含管道、重定向或串联');
    const first = text.split(/\s+/)[0] ?? '';
    const base = (first.split(/[\\/]/).pop() ?? first).toLowerCase();
    const allowed = this.allowedCommands();
    if (!allowed.includes(base)) {
      throw new RpcError('FORBIDDEN', `命令不在白名单: ${base}`);
    }
    const agent = await resolveAgent(this.ctx, sessionId);
    const controller = this.controller();
    const live = this.attachments.get(this.key(sessionId, id));
    if (live) {
      if (live.attachmentId !== attachmentId) {
        throw new RpcError('CONFLICT', '终端连接已更换，请重新打开终端');
      }
      live.write(`${text}\r`);
    } else if (typeof controller.write === 'function') {
      await controller.write(agent, id, attachmentId, `${text}\r`);
    } else {
      throw new RpcError('BAD_REQUEST', '终端未连接，请先打开终端页面');
    }
    this.audit.write(
      {
        ts: Date.now(),
        method: 'terminal.command',
        sessionId,
        ok: true,
        detail: { command: text },
      },
      true,
    );
    return { accepted: true };
  }

  async resize(sessionId: string, id: string, attachmentId: string, cols: number, rows: number): Promise<void> {
    const live = this.attachments.get(this.key(sessionId, id));
    if (live) {
      if (live.attachmentId !== attachmentId) {
        throw new RpcError('CONFLICT', '终端连接已更换，请重新打开终端');
      }
      live.resize(cols, rows);
      return;
    }
    const agent = await resolveAgent(this.ctx, sessionId);
    await this.controller().resize(agent, id, attachmentId, cols, rows);
  }

  async close(sessionId: string, id: string): Promise<void> {
    const key = this.key(sessionId, id);
    this.attachments.get(key)?.cancel();
    this.attachments.delete(key);
    const agent = await resolveAgent(this.ctx, sessionId);
    await this.controller().close(agent, id);
  }
}
