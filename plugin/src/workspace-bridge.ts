/**
 * Host-side Workspace bridge for the phone's session grouping.
 *
 * Reads the authoritative `workspaceRegistry` (workspace order, membership,
 * and the registry-global pin/archive sets) and writes through
 * `workspaceController` so archive/pin keep the same validation and
 * stop-activity behavior as the desktop client.
 */
import type { HostContext, WorkspaceSnapshotWire, WorkspaceSummaryWire } from './types.js';
import { RpcError } from './protocol.js';
import { getService } from './util.js';

type AnyRecord = Record<string, any>;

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

function asStringArray(value: unknown): string[] {
  return Array.isArray(value) ? value.map((item) => String(item)) : [];
}

function mapWorkspaceError(error: unknown): never {
  const record = error as AnyRecord | null;
  const code = typeof record?.code === 'string' ? record.code : '';
  const message = error instanceof Error ? error.message : String(error);
  const details = record?.details ?? {};
  const activity = record?.activity ?? (details as AnyRecord).activity;
  if (code === 'workspace/session-active' || /session-active/.test(code)) {
    throw new RpcError('SESSION_ACTIVE', message || '会话正在运行，归档前需要先停止任务', {
      details: { ...(details as AnyRecord), activity },
    });
  }
  if (code === 'session/not-found' || /^session\/not-found$/.test(code)) {
    throw new RpcError('NOT_FOUND', message || '会话不存在', { details });
  }
  if (code === 'workspace/name-conflict') {
    throw new RpcError('WORKSPACE_NAME_CONFLICT', message || '已有同名工作区', { details });
  }
  if (code === 'gateway/bad-request' || code === 'workspace/not-found') {
    throw new RpcError(code === 'workspace/not-found' ? 'NOT_FOUND' : 'BAD_REQUEST', message, { details });
  }
  throw new RpcError(code || 'UPSTREAM', message || '工作区操作失败', {
    retryable: record?.retryable === true,
    details,
  });
}

export class WorkspaceBridge {
  constructor(private readonly ctx: HostContext) {}

  private registry(): AnyRecord {
    const value = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'workspaceRegistry');
    if (!value) throw new RpcError('UPSTREAM', 'DSH 服务不可用: workspaceRegistry', { retryable: true });
    return value;
  }

  private controller(): AnyRecord {
    const value = getService<AnyRecord>(this.ctx as unknown as Record<string, any>, 'workspaceController');
    if (!value) throw new RpcError('UPSTREAM', 'DSH 服务不可用: workspaceController', { retryable: true });
    return value;
  }

  list(): WorkspaceSnapshotWire {
    const registry = this.registry();
    const items: WorkspaceSummaryWire[] = [];
    for (const entity of registry.list() ?? []) {
      const value = entity as AnyRecord;
      items.push({
        workspaceId: String(value.id),
        path: String(value.path ?? ''),
        title: String(value.title ?? ''),
        sessionIds: asStringArray(value.sessionIds),
        createdAt: String(value.createdAt ?? ''),
        updatedAt: String(value.updatedAt ?? ''),
      });
    }
    return {
      items,
      archivedSessionIds: asStringArray(registry.archivedSessionIds),
      pinnedSessionIds: asStringArray(registry.pinnedSessionIds),
    };
  }

  private requireSessionId(value: unknown): string {
    const sessionId = typeof value === 'string' ? value.trim() : '';
    if (!sessionId) throw new RpcError('BAD_REQUEST', '缺少 sessionId');
    return sessionId;
  }

  async pinSession(sessionIdValue: unknown): Promise<{ pinnedSessionIds: string[] }> {
    const sessionId = this.requireSessionId(sessionIdValue);
    try {
      const result = await unwrap<AnyRecord>(this.controller().pinSession({ sessionId }));
      return { pinnedSessionIds: asStringArray(result?.pinnedSessionIds ?? this.registry().pinnedSessionIds) };
    } catch (error) {
      mapWorkspaceError(error);
    }
  }

  async unpinSession(sessionIdValue: unknown): Promise<{ pinnedSessionIds: string[] }> {
    const sessionId = this.requireSessionId(sessionIdValue);
    try {
      const result = await unwrap<AnyRecord>(this.controller().unpinSession({ sessionId }));
      return { pinnedSessionIds: asStringArray(result?.pinnedSessionIds ?? this.registry().pinnedSessionIds) };
    } catch (error) {
      mapWorkspaceError(error);
    }
  }

  async archiveSession(
    sessionIdValue: unknown,
    stopActivity: unknown,
  ): Promise<{ archivedSessionIds: string[] }> {
    const sessionId = this.requireSessionId(sessionIdValue);
    try {
      const result = await unwrap<AnyRecord>(
        this.controller().archiveSession({
          sessionId,
          ...(stopActivity === true ? { stopActivity: true } : {}),
        }),
      );
      return { archivedSessionIds: asStringArray(result?.archivedSessionIds ?? this.registry().archivedSessionIds) };
    } catch (error) {
      mapWorkspaceError(error);
    }
  }

  async unarchiveSession(sessionIdValue: unknown): Promise<{ archivedSessionIds: string[] }> {
    const sessionId = this.requireSessionId(sessionIdValue);
    try {
      const result = await unwrap<AnyRecord>(this.controller().unarchiveSession({ sessionId }));
      return { archivedSessionIds: asStringArray(result?.archivedSessionIds ?? this.registry().archivedSessionIds) };
    } catch (error) {
      mapWorkspaceError(error);
    }
  }

  async rename(workspaceIdValue: unknown, titleValue: unknown): Promise<AnyRecord> {
    const workspaceId = typeof workspaceIdValue === 'string' ? workspaceIdValue.trim() : '';
    const title = typeof titleValue === 'string' ? titleValue.trim() : '';
    if (!workspaceId) throw new RpcError('BAD_REQUEST', '缺少 workspaceId');
    if (!title) throw new RpcError('BAD_REQUEST', '工作区名称不能为空');
    try {
      return unwrap<AnyRecord>(await this.controller().rename({ workspaceId, title }));
    } catch (error) {
      mapWorkspaceError(error);
    }
  }

  async delete(workspaceIdValue: unknown): Promise<{ deleted: true }> {
    const workspaceId = typeof workspaceIdValue === 'string' ? workspaceIdValue.trim() : '';
    if (!workspaceId) throw new RpcError('BAD_REQUEST', '缺少 workspaceId');
    try {
      const result = await unwrap<AnyRecord>(await this.controller().delete({ workspaceId }));
      if (result?.deleted === false) throw new RpcError('NOT_FOUND', '工作区不存在');
      return { deleted: true };
    } catch (error) {
      if (error instanceof RpcError) throw error;
      mapWorkspaceError(error);
    }
  }
}
