/** Wire envelope codec and method permission table for dsm/1. */
import type { ClientMessage, RequestMessage, Tier, WireError } from './types.js';
import { TIER_RANK } from './types.js';

export class RpcError extends Error {
  readonly code: string;
  readonly retryable: boolean;
  readonly details?: unknown;

  constructor(code: string, message: string, options: { retryable?: boolean; details?: unknown } = {}) {
    super(message);
    this.name = 'RpcError';
    this.code = code;
    this.retryable = options.retryable ?? false;
    this.details = options.details;
  }
}

export const METHOD_POLICY: Record<string, { tier: Tier }> = {
  'sys.hello': { tier: 'viewer' },
  'sys.info': { tier: 'viewer' },
  'sys.auth': { tier: 'viewer' },
  'sys.resume': { tier: 'viewer' },
  'sys.ping': { tier: 'viewer' },
  'pair.request': { tier: 'viewer' },
  'pair.status': { tier: 'viewer' },
  'device.list': { tier: 'owner' },
  'device.revoke': { tier: 'owner' },
  'session.list': { tier: 'viewer' },
  'session.page': { tier: 'viewer' },
  'session.projections': { tier: 'viewer' },
  'session.attachment': { tier: 'viewer' },
  'session.follow': { tier: 'viewer' },
  'session.unfollow': { tier: 'viewer' },
  'session.history': { tier: 'viewer' },
  'usage.headline': { tier: 'viewer' },
  'usage.summary': { tier: 'viewer' },
  'host.flush': { tier: 'owner' },
  'session.modelCatalog': { tier: 'viewer' },
  'session.permissionState': { tier: 'viewer' },
  'session.setPermission': { tier: 'operator' },
  'session.setPlanMode': { tier: 'operator' },
  'study.capabilities': { tier: 'viewer' },
  'study.state': { tier: 'viewer' },
  'study.setMode': { tier: 'operator' },
  'session.agentPresets': { tier: 'viewer' },
  'models.configure': { tier: 'operator' },
  'models.reset': { tier: 'operator' },
  'question.answer': { tier: 'operator' },
  'question.cancel': { tier: 'operator' },
  'question.pending': { tier: 'viewer' },
  'session.selectAgentPreset': { tier: 'operator' },
  'session.create': { tier: 'operator' },
  'session.fork': { tier: 'operator' },
  'session.prompt': { tier: 'operator' },
  'session.cancel': { tier: 'operator' },
  'session.rename': { tier: 'operator' },
  'session.selectModel': { tier: 'operator' },
  'workspace.list': { tier: 'viewer' },
  'workspace.pinSession': { tier: 'operator' },
  'workspace.unpinSession': { tier: 'operator' },
  'workspace.archiveSession': { tier: 'operator' },
  'workspace.unarchiveSession': { tier: 'operator' },
  'workspace.rename': { tier: 'operator' },
  'workspace.delete': { tier: 'owner' },
  'plugins.list': { tier: 'viewer' },
  'plugins.mobileContributions': { tier: 'viewer' },
  'plugins.settings': { tier: 'viewer' },
  'plugins.setSettings': { tier: 'owner' },
  'plugins.indexes': { tier: 'viewer' },
  'plugins.setIndexes': { tier: 'owner' },
  'plugins.catalog': { tier: 'viewer' },
  'plugins.detail': { tier: 'viewer' },
  'plugins.entryDetail': { tier: 'viewer' },
  'plugins.registries': { tier: 'viewer' },
  'plugins.inspect': { tier: 'owner' },
  'plugins.install': { tier: 'owner' },
  'plugins.uninstall': { tier: 'owner' },
  'plugins.update': { tier: 'owner' },
  'plugins.cancelInstall': { tier: 'owner' },
  'plugins.operation': { tier: 'owner' },
  'plugins.lastOperation': { tier: 'owner' },
  'plugins.checkUpdates': { tier: 'viewer' },
  'plugins.setBundleEnabled': { tier: 'owner' },
  'plugins.setPluginEnabled': { tier: 'owner' },
  'skills.list': { tier: 'viewer' },
  'skills.read': { tier: 'viewer' },
  'skills.validate': { tier: 'viewer' },
  'skills.export': { tier: 'operator' },
  'skills.save': { tier: 'operator' },
  'skills.delete': { tier: 'operator' },
  'skills.setEnabled': { tier: 'operator' },
  'skills.install': { tier: 'operator' },
  'codegraph.info': { tier: 'viewer' },
  'codegraph.status': { tier: 'viewer' },
  'codegraph.operation': { tier: 'viewer' },
  'codegraph.init': { tier: 'operator' },
  'codegraph.sync': { tier: 'operator' },
  'codegraph.rebuild': { tier: 'operator' },
  'codegraph.cancel': { tier: 'operator' },
  'codegraph.delete': { tier: 'operator' },
  'approval.decide': { tier: 'operator' },
  'file.list': { tier: 'viewer' },
  'file.stat': { tier: 'viewer' },
  'file.read': { tier: 'viewer' },
  'file.readBytes': { tier: 'viewer' },
  'file.download.start': { tier: 'viewer' },
  'file.download.chunk': { tier: 'viewer' },
  'file.download.cancel': { tier: 'viewer' },
  'file.upload.start': { tier: 'operator' },
  'file.upload.chunk': { tier: 'operator' },
  'file.upload.finish': { tier: 'operator' },
  'file.upload.cancel': { tier: 'operator' },
  'terminal.list': { tier: 'viewer' },
  'terminal.shells': { tier: 'viewer' },
  'terminal.environment': { tier: 'viewer' },
  'terminal.follow': { tier: 'viewer' },
  'terminal.create': { tier: 'operator' },
  'terminal.command': { tier: 'operator' },
  'terminal.resize': { tier: 'operator' },
  'terminal.close': { tier: 'operator' },
};

export function isRequest(value: unknown): value is RequestMessage {
  if (typeof value !== 'object' || value === null) return false;
  const record = value as Record<string, unknown>;
  return record.v === 1 && typeof record.id === 'string' && typeof record.method === 'string';
}

export function parseClientMessage(text: string): ClientMessage {
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw new RpcError('BAD_ENVELOPE', '信封不是合法 JSON');
  }
  if (typeof parsed !== 'object' || parsed === null) throw new RpcError('BAD_ENVELOPE', '信封必须是对象');
  const record = parsed as Record<string, unknown>;
  if (record.v !== 1) throw new RpcError('BAD_ENVELOPE', '不支持的协议版本');
  if (record.type === 'ping') return { v: 1, type: 'ping', ts: typeof record.ts === 'number' ? record.ts : undefined };
  if (record.type === 'ack') return { v: 1, type: 'ack', seq: typeof record.seq === 'number' ? record.seq : undefined };
  if (!isRequest(record)) throw new RpcError('BAD_ENVELOPE', '请求缺少 id/method');
  return record;
}

export function encodeResult(id: string, result: unknown): string {
  return JSON.stringify({ v: 1, id, ok: true, result });
}

export function encodeError(id: string, error: WireError): string {
  return JSON.stringify({ v: 1, id, ok: false, error });
}

export function encodeEvent(event: string, seq: number, data: unknown): string {
  return JSON.stringify({ v: 1, event, seq, data });
}

export function toWireError(error: unknown): WireError {
  if (error instanceof RpcError) {
    return { code: error.code, message: error.message, retryable: error.retryable, details: error.details };
  }
  const record =
    error !== null && typeof error === 'object'
      ? (error as Record<string, unknown>)
      : null;
  const nested =
    record?.error !== null && typeof record?.error === 'object'
      ? (record.error as Record<string, unknown>)
      : null;
  const message = error instanceof Error ? error.message : String(error);
  const rawCode =
    typeof record?.code === 'string'
      ? record.code
      : typeof nested?.code === 'string'
        ? nested.code
        : null;
  return {
    code: wireCode(rawCode, message),
    message,
    retryable: record?.retryable === true || nested?.retryable === true,
    details:
      record?.details ??
      nested?.details ??
      record?.diagnostic ??
      nested?.diagnostic ??
      (rawCode === null ? undefined : { upstreamCode: rawCode }),
  };
}

function wireCode(rawCode: string | null, message: string): string {
  const haystack = `${rawCode ?? ''} ${message}`.toLowerCase();
  if (haystack.includes('management-required')) return 'PLUGIN_PROTECTED';
  if (haystack.includes('not-removable')) return 'PLUGIN_NOT_REMOVABLE';
  if (haystack.includes('unknown-bundle')) return 'PLUGIN_UNKNOWN_BUNDLE';
  if (haystack.includes('unknown-plugin')) return 'PLUGIN_UNKNOWN_ENTRY';
  if (haystack.includes('incompatible-version')) return 'PLUGIN_INCOMPATIBLE';
  if (haystack.includes('already-installed')) return 'PLUGIN_ALREADY_INSTALLED';
  if (haystack.includes('not-bundle')) return 'PLUGIN_NOT_BUNDLE';
  if (haystack.includes('plugin-market/fetch-failed')) return 'MARKET_FETCH_FAILED';
  if (haystack.includes('plugin-market/invalid-index')) return 'MARKET_INVALID_INDEX';
  if (haystack.includes('plugin-market/unknown-index')) return 'MARKET_UNKNOWN_INDEX';
  if (haystack.includes('plugin-market/unknown-plugin')) return 'MARKET_UNKNOWN_PLUGIN';
  if (haystack.includes('plugin-market/detail-unavailable')) return 'MARKET_DETAIL_UNAVAILABLE';
  if (rawCode !== null && rawCode.startsWith('plugin-')) return rawCode;
  return 'INTERNAL';
}

export function authorize(tier: Tier | null, method: string): void {
  const policy = METHOD_POLICY[method];
  if (!policy) throw new RpcError('UNKNOWN_METHOD', `未知方法: ${method}`);
  if (!tier) throw new RpcError('AUTH_REQUIRED', '设备未认证');
  if (TIER_RANK[tier] < TIER_RANK[policy.tier]) {
    throw new RpcError('FORBIDDEN', `需要 ${policy.tier} 权限（当前 ${tier}）`);
  }
}
