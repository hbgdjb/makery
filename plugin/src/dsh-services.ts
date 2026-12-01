/** Shared access to DSH Host services without hard Cordis injections. */
import { RpcError } from './protocol.js';
import type { HostContext } from './types.js';
import { getService } from './util.js';

type AnyRecord = Record<string, any>;

export function service<T = AnyRecord>(ctx: HostContext, name: string): T {
  const value = getService<T>(ctx as unknown as Record<string, any>, name);
  if (!value) throw new RpcError('UPSTREAM', `DSH 服务不可用: ${name}`, { retryable: true });
  return value;
}

export function optionalService<T = AnyRecord>(ctx: HostContext, name: string): T | undefined {
  return getService<T>(ctx as unknown as Record<string, any>, name);
}

export async function resolveAgent(ctx: HostContext, sessionId: string): Promise<AnyRecord> {
  if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
  const controller = service<AnyRecord>(ctx, 'sessionController');
  const result = await controller.resolveAgent?.(sessionId);
  if (!result) throw new RpcError('NOT_FOUND', `会话不存在: ${sessionId}`);
  if (result.ok === false) {
    throw new RpcError(result.error?.code ?? 'NOT_FOUND', result.error?.message ?? `会话不存在: ${sessionId}`);
  }
  const agent = result.agent ?? result;
  if (!agent) throw new RpcError('NOT_FOUND', `会话不存在: ${sessionId}`);
  return agent;
}

export async function resolveFileScope(ctx: HostContext, sessionId: string): Promise<{ sessionId: string; workspaceRoot: string }> {
  let root: string | undefined;
  const sessions = optionalService<AnyRecord>(ctx, 'sessions');
  const live = sessionId ? sessions?.get?.(sessionId)?.header : undefined;
  if (live?.cwd) {
    root = live.cwd;
  } else if (sessionId) {
    const persistence = optionalService<AnyRecord>(ctx, 'sessionPersistence');
    if (persistence?.stat) {
      try {
        const stored = await persistence.stat(sessionId);
        root = stored?.header?.cwd;
      } catch {
        // fall back to the sandbox workspace root
      }
    }
  }
  if (!root) root = optionalService<AnyRecord>(ctx, 'sandboxPolicy')?.workspaceRoot;
  if (!root) throw new RpcError('UPSTREAM', '无法解析工作区根目录', { retryable: true });
  return { sessionId, workspaceRoot: root };
}

export function workspacePath(path: string | undefined): string {
  return !path || path === '' ? '.' : path;
}
