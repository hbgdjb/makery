/**
 * Mobile answerer for DSH `ask_user_question`.
 *
 * DSH asks through the Agent-scoped `user-questions/request` waterfall. The
 * gateway claims that request, forwards a structured frame to the phone, and
 * resolves the waterfall when the phone submits (or dismisses) the answer.
 */
import { RpcError } from './protocol.js';
import type { HostContext } from './types.js';
import { randomId } from './util.js';

type AnyRecord = Record<string, any>;

export interface QuestionBridgeHooks {
  emit: (event: string, data: unknown, sessionId?: string) => void;
  resolveSessionIdForAgent: (agent: AnyRecord | undefined) => Promise<string | null>;
  log?: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

interface PendingQuestion {
  requestId: string;
  sessionId: string;
  callId?: string;
  questions: AnyRecord[];
  resolve: (value: AnyRecord) => void;
  reject: (error: Error) => void;
  detach: () => void;
}

function cancelledError(): Error {
  const error = new Error('用户取消了问题');
  (error as AnyRecord).code = 'ASK_CANCELLED';
  return error;
}

function questionIds(questions: AnyRecord[]): string[] {
  return questions.map((item) => String(item.id ?? '')).filter(Boolean);
}

export class QuestionBridge {
  private readonly pending = new Map<string, PendingQuestion>();
  private readonly detach: () => void;

  constructor(
    private readonly ctx: HostContext,
    private readonly hooks: QuestionBridgeHooks,
  ) {
    const on = this.ctx.on;
    this.detach = on
      ? on('user-questions/request', async (request: AnyRecord, next: () => Promise<AnyRecord>) => {
          const agent = request?.agent as AnyRecord | undefined;
          if (!agent) return next();
          const sessionId = await this.hooks.resolveSessionIdForAgent(agent);
          if (!sessionId) return next();
          return this.ask(request, sessionId);
        })
      : () => undefined;
  }

  private ask(request: AnyRecord, sessionId: string): Promise<AnyRecord> {
    const requestId = randomId('question');
    const questions = Array.isArray(request.questions) ? request.questions : [];
    if (questions.length === 0) {
      return Promise.reject(new RpcError('BAD_REQUEST', 'DSH 发起了空问题'));
    }
    const wait = (request.wait ?? {}) as AnyRecord;
    const signal = request.signal as AbortSignal | undefined;
    return new Promise<AnyRecord>((resolve, reject) => {
      const finish = () => {
        signal?.removeEventListener('abort', onAbort);
        this.pending.delete(requestId);
      };
      const onAbort = () => {
        finish();
        reject(cancelledError());
        this.hooks.emit('question.cancelled', { requestId, sessionId }, sessionId);
      };
      const entry: PendingQuestion = {
        requestId,
        sessionId,
        callId: typeof wait.callId === 'string' ? wait.callId : undefined,
        questions,
        resolve: (value) => {
          finish();
          resolve(value);
        },
        reject: (error) => {
          finish();
          reject(error);
        },
        detach: () => signal?.removeEventListener('abort', onAbort),
      };
      this.pending.set(requestId, entry);
      if (signal?.aborted) {
        onAbort();
        return;
      }
      signal?.addEventListener('abort', onAbort, { once: true });
      this.hooks.emit(
        'question.request',
        {
          requestId,
          sessionId,
          callId: entry.callId,
          questions,
          intent: request.intent ?? null,
          wait: wait.timed === true ? 'timed' : 'blocking',
        },
        sessionId,
      );
    });
  }

  pendingFor(sessionId: string): AnyRecord[] {
    const result: AnyRecord[] = [];
    for (const item of this.pending.values()) {
      if (item.sessionId !== sessionId) continue;
      result.push({
        requestId: item.requestId,
        sessionId: item.sessionId,
        callId: item.callId,
        questions: item.questions,
      });
    }
    return result;
  }

  answer(requestId: string, answers: AnyRecord[]): boolean {
    const entry = this.pending.get(requestId);
    if (!entry) throw new RpcError('NOT_FOUND', '该问题已回答或已取消');
    const expected = questionIds(entry.questions);
    const seen = new Set<string>();
    const normalized: AnyRecord[] = [];
    for (const answer of answers ?? []) {
      const id = String(answer?.id ?? '');
      if (!id || seen.has(id) || !expected.includes(id)) {
        throw new RpcError('BAD_ANSWER', '回答必须逐一对应问题 id');
      }
      seen.add(id);
      const selected = Array.isArray(answer.selected)
        ? answer.selected.map((item: unknown) => String(item)).filter(Boolean)
        : [];
      const custom = typeof answer.custom === 'string' ? answer.custom.trim() : '';
      normalized.push({ id, selected, ...(custom ? { custom } : {}) });
    }
    if (normalized.length !== expected.length) {
      throw new RpcError('BAD_ANSWER', '每个问题都必须有一个回答（跳过请留空）');
    }
    entry.resolve({ answers: normalized });
    this.hooks.emit('question.resolved', { requestId, sessionId: entry.sessionId }, entry.sessionId);
    return true;
  }

  cancel(requestId: string): boolean {
    const entry = this.pending.get(requestId);
    if (!entry) return false;
    entry.reject(cancelledError());
    this.hooks.emit('question.resolved', { requestId, sessionId: entry.sessionId }, entry.sessionId);
    return true;
  }

  close(): void {
    this.detach();
    for (const entry of [...this.pending.values()]) {
      entry.reject(cancelledError());
    }
    this.pending.clear();
  }
}
