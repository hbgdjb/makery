/**
 * DSH plugin lifecycle over the local gateway.
 *
 * Route A: the Host's own `pluginManager` / `pluginMarket` services perform
 * package operations, profile writes, HMR/recomposition and rollback. The
 * gateway only validates inputs, keeps an operation snapshot, and forwards
 * progress events to the mobile client.
 */
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { GatewayConfig } from './config.js';
import { collectMobileContributions } from './mobile-contributions.js';
import { RpcError } from './protocol.js';
import type { HostContext } from './types.js';
import { getService, now, randomId } from './util.js';
import {
  GATEWAY_PACKAGE,
  bundleRefusal,
  isProtectedPackage,
  redactTarget,
} from './plugin-policy.js';

type AnyRecord = Record<string, any>;

const requireFromHere = createRequire(import.meta.url);
const moduleDir = dirname(fileURLToPath(import.meta.url));
// <profile>/node_modules/@local/dsh-mobile-gateway/lib -> <profile>/node_modules
const fallbackNodeModules = resolve(moduleDir, '../../..');

export interface PluginBridgeHooks {
  emit: (event: string, data: unknown, originDeviceId?: string) => void;
  log?: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

export type PluginOperationKind = 'install' | 'uninstall' | 'update';
export type PluginOperationState = 'running' | 'success' | 'failed' | 'cancelled';

export interface PluginSettings {
  allowAdvancedSources: boolean;
  allowKernelMutations: false;
}

export interface PluginOperationWire {
  operationId: string;
  kind: PluginOperationKind;
  target: string;
  state: PluginOperationState;
  step: string | null;
  message: string | null;
  application: string | null;
  restartRequired: boolean;
  bundle: string | null;
  version: string | null;
  errorCode: string | null;
  errorMessage: string | null;
  output: string | null;
  initiator: string | null;
  startedAt: number;
  finishedAt: number | null;
}

const MAX_OPERATIONS = 20;
const MAX_TARGET_LENGTH = 512;
const MAX_INDEXES = 10;
const MAX_UPDATE_NAMES = 50;
const MAX_MARKDOWN = 512 * 1024;
const OPERATION_TIMEOUT_MS = 15 * 60 * 1000;
const PACKAGE_NAME = /^(?:@[a-z0-9][a-z0-9._~-]*\/)?[a-z0-9][a-z0-9._~-]*$/u;
const VERSION = /^[0-9A-Za-z][0-9A-Za-z.+-]*$/u;
const REGISTRY_SPEC = /^(?:@[a-z0-9][a-z0-9._~-]*\/)?[a-z0-9][a-z0-9._~-]*(?:@[0-9A-Za-z][0-9A-Za-z.+-]*)?$/u;

function recordOf(value: unknown): AnyRecord | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? (value as AnyRecord)
    : null;
}

function textOf(value: unknown): string | null {
  return typeof value === 'string' && value.trim() !== '' ? value.trim() : null;
}

function requiredText(value: unknown, field: string): string {
  const text = textOf(value);
  if (!text) throw new RpcError('BAD_REQUEST', `缺少 ${field}`);
  if (text.length > MAX_TARGET_LENGTH) {
    throw new RpcError('BAD_REQUEST', `${field} 过长`);
  }
  return text;
}

function requiredPackageName(value: unknown): string {
  const name = requiredText(value, 'name');
  if (!PACKAGE_NAME.test(name)) {
    throw new RpcError('BAD_REQUEST', `包名无效: ${name}`);
  }
  return name;
}

function requiredVersion(value: unknown): string {
  const version = requiredText(value, 'version');
  if (!VERSION.test(version)) {
    throw new RpcError('BAD_REQUEST', `版本无效: ${version}`);
  }
  return version;
}

function optionalPackageName(value: unknown): string | null {
  const text = textOf(value);
  if (text === null) return null;
  if (!PACKAGE_NAME.test(text)) {
    throw new RpcError('BAD_REQUEST', `包名无效: ${text}`);
  }
  return text;
}

function optionalVersion(value: unknown): string | null {
  const text = textOf(value);
  if (text === null) return null;
  if (!VERSION.test(text)) {
    throw new RpcError('BAD_REQUEST', `版本无效: ${text}`);
  }
  return text;
}

function capMarkdown(value: unknown): unknown {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return value;
  const record = value as AnyRecord;
  const markdown = textOf(record.markdown);
  if (markdown === null || markdown.length <= MAX_MARKDOWN) return value;
  return {
    ...record,
    markdown: markdown.slice(0, MAX_MARKDOWN),
    truncated: true,
  };
}

function normalizeRegistry(value: string): string {
  return value.replace(/\/+$/u, '').toLowerCase();
}

function validateRegistryUrl(value: string, advanced: boolean): string {
  let parsed: URL;
  try {
    parsed = new URL(value);
  } catch {
    throw new RpcError('BAD_REQUEST', `registry URL 无效: ${value}`);
  }
  if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') {
    throw new RpcError('BAD_REQUEST', 'registry 必须是 HTTP(S) URL');
  }
  if (parsed.username || parsed.password || parsed.hash) {
    throw new RpcError('BAD_REQUEST', 'registry URL 不能包含凭据或 fragment');
  }
  if (!advanced && parsed.protocol !== 'https:') {
    throw new RpcError('REGISTRY_NOT_ALLOWED', '普通安装只允许 HTTPS registry');
  }
  return value;
}

function errorCodeOf(error: unknown): string {
  const record = recordOf(error);
  const nested = recordOf(record?.error);
  return String(
    record?.code ?? nested?.code ?? record?.errorCode ?? 'PLUGIN_OPERATION_FAILED',
  );
}

function errorMessageOf(error: unknown): string {
  const record = recordOf(error);
  const nested = recordOf(record?.error);
  return String(
    record?.diagnostic ??
      nested?.diagnostic ??
      record?.message ??
      nested?.message ??
      error,
  );
}

function unwrap<T = unknown>(value: unknown): T {
  const record = recordOf(value);
  if (record && 'ok' in record) {
    if (record.ok === false) {
      const error = recordOf(record.error) ?? {};
      throw new RpcError(
        String(error.code ?? 'UPSTREAM'),
        String(error.message ?? 'DSH 调用失败'),
        { retryable: error.retryable === true, details: error },
      );
    }
    return record.value as T;
  }
  return value as T;
}

function outputTail(value: unknown): string | null {
  const text = textOf(recordOf(value)?.output);
  if (!text) return null;
  return text.length <= 2000 ? text : text.slice(-2000);
}

function phaseText(phase: unknown, attempt: unknown): string {
  switch (phase) {
    case 'installing': {
      const record = recordOf(attempt);
      const index = Number(record?.index);
      const total = Number(record?.total);
      if (Number.isInteger(index) && Number.isInteger(total) && total > 1) {
        return `正在安装依赖（源 ${index}/${total}）`;
      }
      return '正在安装依赖';
    }
    case 'applying':
      return '正在应用插件';
    case 'cancelling':
      return '正在取消';
    default:
      return '处理中';
  }
}

export class PluginBridge {
  private readonly operations = new Map<string, PluginOperationWire>();
  private readonly watchers = new Map<string, Array<() => void>>();
  private readonly timeouts = new Map<string, NodeJS.Timeout>();
  private readonly operationFile: string;
  private readonly settingsFile: string;
  private settingsState: PluginSettings = {
    allowAdvancedSources: false,
    allowKernelMutations: false,
  };
  private lastId: string | null = null;
  private activeId: string | null = null;
  private mobileCache: { at: number; result: AnyRecord } | null = null;

  constructor(
    private readonly ctx: HostContext,
    private readonly config: GatewayConfig,
    private readonly dataDir: string,
    private readonly hooks: PluginBridgeHooks,
  ) {
    this.operationFile = join(dataDir, 'plugin-operation.json');
    this.settingsFile = join(dataDir, 'plugin-settings.json');
    this.loadSettings();
    this.loadLastOperation();
  }

  private manager(): AnyRecord {
    const value = getService<AnyRecord>(
      this.ctx as unknown as Record<string, any>,
      'pluginManager',
    );
    if (!value) {
      throw new RpcError('UPSTREAM', '插件管理器不可用', { retryable: true });
    }
    return value;
  }

  private market(): AnyRecord {
    const value = getService<AnyRecord>(
      this.ctx as unknown as Record<string, any>,
      'pluginMarket',
    );
    if (!value) {
      throw new RpcError('UPSTREAM', '插件市场服务不可用，请启用插件市场 Bundle', {
        retryable: true,
      });
    }
    return value;
  }

  private emit(operation: PluginOperationWire): void {
    try {
      this.hooks.emit(
        'plugin.operation',
        { ...operation },
        operation.initiator ?? undefined,
      );
    } catch (error) {
      this.hooks.log?.('warn', 'plugin operation broadcast failed', error);
    }
  }

  private persist(operation: PluginOperationWire): void {
    try {
      mkdirSync(dirname(this.operationFile), { recursive: true });
      const temporary = `${this.operationFile}.tmp`;
      writeFileSync(temporary, JSON.stringify(operation), 'utf8');
      renameSync(temporary, this.operationFile);
    } catch (error) {
      this.hooks.log?.('warn', 'plugin operation persist failed', error);
    }
  }

  private loadSettings(): void {
    try {
      const raw = JSON.parse(readFileSync(this.settingsFile, 'utf8')) as AnyRecord;
      this.settingsState = {
        allowAdvancedSources: raw.allowAdvancedSources === true,
        allowKernelMutations: false,
      };
    } catch {
      // No settings file yet.
    }
  }

  private saveSettings(): void {
    try {
      mkdirSync(dirname(this.settingsFile), { recursive: true });
      const temporary = `${this.settingsFile}.tmp`;
      writeFileSync(temporary, JSON.stringify(this.settingsState, null, 2), 'utf8');
      renameSync(temporary, this.settingsFile);
    } catch (error) {
      throw new RpcError('SETTINGS_WRITE_FAILED', '插件设置保存失败', { details: String(error) });
    }
  }

  private loadLastOperation(): void {
    try {
      const raw = JSON.parse(readFileSync(this.operationFile, 'utf8')) as AnyRecord;
      const operationId = typeof raw.operationId === 'string' ? raw.operationId : null;
      if (operationId === null) return;
      const operation: PluginOperationWire = {
        operationId,
        kind: raw.kind === 'uninstall' || raw.kind === 'update' ? raw.kind : 'install',
        target: typeof raw.target === 'string' ? raw.target : operationId,
        state: raw.state === 'success' || raw.state === 'failed' || raw.state === 'cancelled' ? raw.state : 'running',
        step: typeof raw.step === 'string' ? raw.step : null,
        message: typeof raw.message === 'string' ? raw.message : null,
        application: typeof raw.application === 'string' ? raw.application : null,
        restartRequired: raw.restartRequired === true,
        bundle: typeof raw.bundle === 'string' ? raw.bundle : null,
        version: typeof raw.version === 'string' ? raw.version : null,
        errorCode: typeof raw.errorCode === 'string' ? raw.errorCode : null,
        errorMessage: typeof raw.errorMessage === 'string' ? raw.errorMessage : null,
        output: typeof raw.output === 'string' ? raw.output : null,
        initiator: typeof raw.initiator === 'string' ? raw.initiator : null,
        startedAt: Number(raw.startedAt) || now(),
        finishedAt: typeof raw.finishedAt === 'number' ? raw.finishedAt : null,
      };
      if (operation.state === 'running') {
        operation.state = 'failed';
        operation.step = 'interrupted';
        operation.errorCode = 'OPERATION_INTERRUPTED';
        operation.errorMessage = 'Host 重启后无法确认操作结果，请检查插件列表';
        operation.message = operation.errorMessage;
        operation.finishedAt = now();
        this.persist(operation);
      }
      this.operations.set(operationId, operation);
      this.lastId = operationId;
    } catch {
      // No operation file yet.
    }
  }

  settings(): PluginSettings {
    return { ...this.settingsState };
  }

  setSettings(params: AnyRecord): PluginSettings {
    if (typeof params.allowAdvancedSources !== 'boolean') {
      throw new RpcError('BAD_REQUEST', 'allowAdvancedSources 必须是布尔值');
    }
    this.settingsState = {
      allowAdvancedSources: params.allowAdvancedSources,
      allowKernelMutations: false,
    };
    this.saveSettings();
    return this.settings();
  }

  /**
   * Mobile-surface entries declared by installed bundles. This is a viewer
   * read: it never executes plugin code and never mutates the profile.
   */
  async mobileContributions(): Promise<AnyRecord> {
    const cached = this.mobileCache;
    if (cached !== null && now() - cached.at < 5000) return cached.result;
    const manager = this.manager();
    let bundles: AnyRecord[] = [];
    try {
      bundles = (await manager.listBundles?.()) ?? [];
    } catch (error) {
      this.hooks.log?.('warn', 'mobile contributions: listBundles failed', error);
      bundles = [];
    }
    const parsed = collectMobileContributions(bundles, (name) => this.readPackageManifest(name));
    const result = {
      entries: parsed.entries,
      invalid: parsed.invalid,
      discovery: {
        available: false,
        generatedAt: null,
        bridgeVersion: null,
        stale: false,
      },
      generatedAt: now(),
    };
    this.mobileCache = { at: now(), result };
    return result;
  }

  /** Resolve a package's manifest without requiring its exports to expose package.json. */
  private readPackageManifest(name: string): AnyRecord | null {
    const candidates: string[] = [];
    try {
      let dir = dirname(requireFromHere.resolve(name));
      for (let depth = 0; depth < 8; depth += 1) {
        candidates.push(join(dir, 'package.json'));
        const parent = dirname(dir);
        if (parent === dir) break;
        dir = parent;
      }
    } catch {
      // Fall through to the profile-local layout.
    }
    candidates.push(join(fallbackNodeModules, name, 'package.json'));
    for (const candidate of candidates) {
      try {
        if (!existsSync(candidate)) continue;
        const pkg = JSON.parse(readFileSync(candidate, 'utf8')) as AnyRecord;
        if (pkg !== null && typeof pkg === 'object' && pkg.name === name) return pkg;
      } catch {
        // Try the next candidate.
      }
    }
    return null;
  }

  private snapshot(operationId: string): PluginOperationWire | null {
    const operation = this.operations.get(operationId);
    return operation === undefined ? null : { ...operation };
  }

  private start(
    kind: PluginOperationKind,
    target: string,
    originDeviceId: string | undefined,
    runner: (requestId: string) => unknown | Promise<unknown>,
  ): PluginOperationWire {
    if (this.activeId !== null) {
      const active = this.operations.get(this.activeId);
      if (active?.state === 'running') {
        throw new RpcError('BUSY', '已有插件操作正在进行', {
          retryable: true,
          details: { operationId: active.operationId },
        });
      }
      this.activeId = null;
    }
    this.mobileCache = null;
    const operationId = randomId('op');
    const operation: PluginOperationWire = {
      operationId,
      kind,
      target: redactTarget(target),
      state: 'running',
      step: 'queued',
      message: '已开始',
      application: null,
      restartRequired: false,
      bundle: null,
      version: null,
      errorCode: null,
      errorMessage: null,
      output: null,
      initiator: originDeviceId ?? null,
      startedAt: now(),
      finishedAt: null,
    };
    this.operations.set(operationId, operation);
    this.lastId = operationId;
    this.activeId = operationId;
    this.trimOperations();
    this.watch(operationId);
    this.persist(operation);
    this.emit(operation);
    const timeout = setTimeout(() => {
      const current = this.operations.get(operationId);
      if (current?.state !== 'running') return;
      this.finish(
        operationId,
        'failed',
        new RpcError('PLUGIN_OPERATION_TIMEOUT', '插件操作超时；请检查插件列表并重启 Host'),
      );
    }, OPERATION_TIMEOUT_MS);
    timeout.unref?.();
    this.timeouts.set(operationId, timeout);
    let promise: Promise<unknown>;
    try {
      promise = Promise.resolve(runner(operationId));
    } catch (error) {
      this.finish(operationId, 'failed', error);
      return this.snapshot(operationId) ?? operation;
    }
    promise.then(
      (result) => this.finish(operationId, undefined, undefined, result),
      (error) => this.finish(operationId, 'failed', error),
    );
    return this.snapshot(operationId) ?? operation;
  }

  private watch(operationId: string): void {
    let manager: AnyRecord;
    try {
      manager = this.manager();
    } catch {
      return;
    }
    const owner = recordOf(manager.ownerContext);
    const on = owner?.on;
    if (!owner || typeof on !== 'function') return;
    const disposers: Array<() => void> = [];
    const update = (step: string) => {
      const operation = this.operations.get(operationId);
      if (operation === undefined || operation.state !== 'running') return;
      operation.step = step;
      operation.message = step;
      this.emit(operation);
    };
    try {
      disposers.push(
        on.call(owner, 'plugin-manager/install-state', (payload: unknown) => {
          const record = recordOf(payload);
          if (record?.requestId !== operationId) return;
          update(phaseText(record.phase, record.attempt));
        }) as () => boolean,
      );
      disposers.push(
        on.call(owner, 'plugin-manager/update-state', (payload: unknown) => {
          const record = recordOf(payload);
          if (record?.requestId !== operationId) return;
          const step = textOf(record.step);
          update(step === null ? '正在更新插件' : `更新：${step}`);
        }) as () => boolean,
      );
    } catch (error) {
      this.hooks.log?.('warn', 'plugin operation watcher failed', error);
      for (const dispose of disposers) {
        try {
          dispose();
        } catch {
          // best-effort
        }
      }
      return;
    }
    this.watchers.set(operationId, disposers);
  }

  private disposeWatchers(operationId: string): void {
    for (const dispose of this.watchers.get(operationId) ?? []) {
      try {
        dispose();
      } catch {
        // best-effort
      }
    }
    this.watchers.delete(operationId);
  }

  private trimOperations(): void {
    if (this.operations.size <= MAX_OPERATIONS) return;
    for (const [id, operation] of this.operations) {
      if (operation.state === 'running') continue;
      this.operations.delete(id);
      if (this.operations.size <= MAX_OPERATIONS) break;
    }
  }

  private finish(
    operationId: string,
    forcedState?: PluginOperationState,
    error?: unknown,
    result?: unknown,
  ): void {
    const operation = this.operations.get(operationId);
    if (operation === undefined || operation.state !== 'running') return;
    operation.finishedAt = now();
    if (error !== undefined) {
      operation.state = forcedState ?? 'failed';
      operation.step = 'failed';
      operation.errorCode = errorCodeOf(error);
      operation.errorMessage = errorMessageOf(error);
      operation.message = operation.errorMessage;
    } else {
      const outer = recordOf(result);
      const inner = recordOf(outer?.result) ?? outer;
      const application =
        textOf(inner?.application) ?? textOf(outer?.application);
      const failure = recordOf(inner?.error);
      operation.application = application;
      operation.restartRequired = application === 'restart-required';
      operation.bundle =
        textOf(inner?.bundle) ?? textOf(outer?.bundle) ?? operation.bundle;
      operation.version =
        textOf(inner?.version) ?? textOf(outer?.version) ?? operation.version;
      operation.step =
        textOf(outer?.step) ?? textOf(inner?.stage) ?? operation.step;
      operation.output =
        outputTail(inner?.packageResult) ?? outputTail(outer?.packageResult);
      if (application === 'failed' || application === 'overridden' || failure !== null) {
        operation.state = 'failed';
        operation.errorCode =
          application === 'overridden'
            ? 'PLUGIN_OPERATION_OVERRIDDEN'
            : (textOf(failure?.code) ?? 'PLUGIN_OPERATION_FAILED');
        operation.errorMessage =
          textOf(failure?.diagnostic) ??
          textOf(failure?.message) ??
          (application === 'overridden' ? '插件操作被更高优先级的配置覆盖' : '插件操作失败');
        operation.message = operation.errorMessage;
      } else if (application === 'cancelled') {
        operation.state = 'cancelled';
        operation.message = '操作已取消';
      } else if (forcedState !== undefined) {
        operation.state = forcedState;
      } else {
        operation.state = 'success';
        operation.message = operation.restartRequired
          ? '已保存，重启本机 DSH 后生效'
          : '操作完成';
      }
    }
    this.disposeWatchers(operationId);
    const timeout = this.timeouts.get(operationId);
    if (timeout !== undefined) {
      clearTimeout(timeout);
      this.timeouts.delete(operationId);
    }
    if (this.activeId === operationId) this.activeId = null;
    this.persist(operation);
    this.emit(operation);
  }

  operation(operationId: string): PluginOperationWire | null {
    return this.snapshot(operationId);
  }

  lastOperation(): PluginOperationWire | null {
    return this.lastId === null ? null : this.snapshot(this.lastId);
  }

  private async preflight(
    manager: AnyRecord,
    spec: string,
    registry: string | null,
    expectedName: string | null,
    expectedVersion: string | null,
  ): Promise<{ name: string | null; version: string | null }> {
    if (typeof manager.inspect !== 'function') {
      return { name: expectedName, version: expectedVersion };
    }
    let raw: unknown;
    try {
      raw = await manager.inspect(
        spec,
        registry === null ? undefined : { registry },
      );
    } catch (error) {
      throw new RpcError('INSTALL_PREFLIGHT_FAILED', errorMessageOf(error), {
        retryable: true,
        details: error,
      });
    }
    const outer = recordOf(raw);
    const value = recordOf(outer?.value) ?? outer;
    const refused = recordOf(value?.refused);
    if (refused !== null) {
      throw new RpcError(
        'INSTALL_PREFLIGHT_FAILED',
        textOf(refused.reason) ?? textOf(refused.problem) ?? '插件检查未通过',
        { details: value },
      );
    }
    const accepted = recordOf(value?.accepted) ?? value;
    if (accepted?.bundle === false) {
      throw new RpcError('INSTALL_PREFLIGHT_FAILED', '该包没有声明 dsh.bundle，不能作为插件安装', {
        details: value,
      });
    }
    const name = textOf(accepted?.name);
    const version = textOf(accepted?.version);
    if (name === null) {
      throw new RpcError('INSTALL_PREFLIGHT_FAILED', '插件检查未返回包名', {
        details: value,
      });
    }
    if (isProtectedPackage(name) || name === GATEWAY_PACKAGE) {
      throw new RpcError('PLUGIN_PROTECTED', `不能安装受保护组件: ${name}`);
    }
    if (expectedName !== null && name !== expectedName) {
      throw new RpcError(
        'INSTALL_TARGET_MISMATCH',
        `安装目标不一致：索引显示 ${expectedName}，实际为 ${name}`,
      );
    }
    if (expectedVersion !== null && version !== expectedVersion) {
      throw new RpcError(
        'INSTALL_VERSION_MISMATCH',
        `安装版本不一致：索引显示 ${expectedVersion}，实际为 ${version ?? '未知'}`,
      );
    }
    return { name, version };
  }

  private async assertRegistryAllowed(
    manager: AnyRecord,
    registry: string,
    advanced: boolean,
  ): Promise<void> {
    validateRegistryUrl(registry, advanced);
    if (advanced) return;
    let raw: unknown;
    try {
      raw = await manager.registries?.();
    } catch {
      raw = null;
    }
    const record = recordOf(raw);
    const allowed = new Set<string>();
    for (const value of [
      record?.registry,
      record?.resolved,
      ...(Array.isArray(record?.fallbackRegistries) ? record.fallbackRegistries : []),
    ]) {
      if (typeof value === 'string' && value.trim() !== '') {
        allowed.add(normalizeRegistry(value));
      }
    }
    if (!allowed.has(normalizeRegistry(registry))) {
      throw new RpcError(
        'REGISTRY_NOT_ALLOWED',
        '该 registry 不在 DSH 已配置的 registry 列表中',
        { details: { registry } },
      );
    }
  }

  private async assertBundleAction(
    manager: AnyRecord,
    name: string,
    action: 'toggle' | 'uninstall' | 'update',
    enabled?: boolean,
  ): Promise<AnyRecord | undefined> {
    let bundles: AnyRecord[] = [];
    try {
      bundles = (await manager.listBundles?.()) ?? [];
    } catch {
      bundles = [];
    }
    const bundle = bundles.find((item) => String(item.name ?? '') === name);
    const reason = bundleRefusal(bundle, { action, enabled });
    if (reason === null) return bundle;
    const code =
      reason === 'not-removable'
        ? 'PLUGIN_NOT_REMOVABLE'
        : reason === 'not-updatable'
          ? 'PLUGIN_NOT_UPDATABLE'
          : reason === 'required-bundle'
            ? 'PLUGIN_REQUIRED_BUNDLE'
            : 'PLUGIN_PROTECTED';
    throw new RpcError(code, `不能修改 ${name}：${reason}`, {
      details: { bundle: name, reason, action },
    });
  }

  async install(params: AnyRecord, originDeviceId?: string): Promise<{ operation: PluginOperationWire }> {
    const rawSpec = requiredText(params.spec, 'spec');
    if (rawSpec.startsWith('-')) {
      throw new RpcError('BAD_REQUEST', '插件 spec 不能以 - 开头');
    }
    const advanced = params.advanced === true;
    if (advanced && !this.settingsState.allowAdvancedSources) {
      throw new RpcError(
        'ADVANCED_INSTALL_DISABLED',
        '高级安装来源未开启；请先在插件中心开启并确认风险',
      );
    }
    if (!advanced && !REGISTRY_SPEC.test(rawSpec)) {
      throw new RpcError(
        'INSTALL_SOURCE_NOT_ALLOWED',
        '普通安装只允许 registry 包名或包名@版本；本地路径/Git/tarball 需要开启高级来源',
      );
    }
    const enabled = params.enabled !== false;
    const saveExact = params.saveExact !== false;
    const registry = textOf(params.registry);
    const expectedName = optionalPackageName(params.expectedName);
    const expectedVersion = optionalVersion(params.expectedVersion);
    const manager = this.manager();
    if (registry !== null) {
      await this.assertRegistryAllowed(manager, registry, advanced);
    }
    const accepted = await this.preflight(
      manager,
      rawSpec,
      registry,
      expectedName,
      expectedVersion,
    );
    const target =
      accepted.name === null
        ? rawSpec
        : `${accepted.name}${accepted.version === null ? '' : `@${accepted.version}`}`;
    const operation = this.start('install', target, originDeviceId, async (requestId) => {
      const raw = await manager.installBundle(rawSpec, {
        requestId,
        enabled,
        saveExact,
        ...(registry === null ? {} : { registry }),
      });
      return unwrap(raw);
    });
    return { operation };
  }

  async uninstall(
    params: AnyRecord,
    originDeviceId?: string,
  ): Promise<{ operation: PluginOperationWire }> {
    const name = requiredPackageName(params.name);
    const manager = this.manager();
    await this.assertBundleAction(manager, name, 'uninstall');
    const operation = this.start('uninstall', name, originDeviceId, async () => {
      return unwrap(await manager.removeBundle(name));
    });
    return { operation };
  }

  async update(
    params: AnyRecord,
    originDeviceId?: string,
  ): Promise<{ operation: PluginOperationWire }> {
    const name = requiredPackageName(params.name);
    const version = requiredVersion(params.version);
    const manager = this.manager();
    await this.assertBundleAction(manager, name, 'update');
    const operation = this.start('update', `${name}@${version}`, originDeviceId, async (requestId) => {
      return unwrap(await manager.updateBundle(name, version, { requestId }));
    });
    return { operation };
  }

  async cancel(params: AnyRecord): Promise<{ status: string }> {
    const operationId = requiredText(params.operationId, 'operationId');
    const manager = this.manager();
    const result = unwrap<AnyRecord>(await manager.cancelInstall(operationId));
    return { status: textOf(result?.status) ?? 'unknown' };
  }

  async inspect(params: AnyRecord): Promise<unknown> {
    const spec = requiredText(params.spec, 'spec');
    const advanced = params.advanced === true;
    if (advanced && !this.settingsState.allowAdvancedSources) {
      throw new RpcError('ADVANCED_INSTALL_DISABLED', '高级安装来源未开启');
    }
    if (!advanced && !REGISTRY_SPEC.test(spec)) {
      throw new RpcError(
        'INSTALL_SOURCE_NOT_ALLOWED',
        '普通检查只允许 registry 包名或包名@版本',
      );
    }
    const registry = textOf(params.registry);
    const manager = this.manager();
    if (registry !== null) {
      await this.assertRegistryAllowed(manager, registry, advanced);
    }
    const raw = await manager.inspect(
      spec,
      registry === null ? undefined : { registry },
    );
    return unwrap(raw);
  }

  async detail(params: AnyRecord): Promise<unknown> {
    const name = requiredPackageName(params.name);
    const language = textOf(params.language) ?? 'zh';
    const manager = this.manager();
    return capMarkdown(unwrap(await manager.readBundleDetail(name, language)));
  }

  async registries(): Promise<unknown> {
    const manager = this.manager();
    return unwrap(await manager.registries());
  }

  async indexes(): Promise<unknown> {
    const market = this.market();
    return unwrap(await market.listIndexes());
  }

  async setIndexes(params: AnyRecord): Promise<unknown> {
    const urls = params.urls;
    if (!Array.isArray(urls) || urls.length > MAX_INDEXES) {
      throw new RpcError('BAD_REQUEST', `索引列表无效（最多 ${MAX_INDEXES} 个）`);
    }
    const normalized: string[] = [];
    for (const item of urls) {
      const url = textOf(item);
      if (url === null) {
        throw new RpcError('BAD_REQUEST', '索引 URL 不能为空');
      }
      if (url.length > MAX_TARGET_LENGTH) {
        throw new RpcError('BAD_REQUEST', '索引 URL 过长');
      }
      let parsed: URL;
      try {
        parsed = new URL(url);
      } catch {
        throw new RpcError('BAD_REQUEST', `索引 URL 无效: ${url}`);
      }
      const loopback = parsed.hostname === '127.0.0.1' || parsed.hostname === '10.0.2.2';
      if (parsed.protocol !== 'https:' && !(parsed.protocol === 'http:' && loopback)) {
        throw new RpcError('BAD_REQUEST', '索引必须使用 HTTPS');
      }
      if (parsed.username || parsed.password || parsed.hash) {
        throw new RpcError('BAD_REQUEST', '索引 URL 不能包含凭据或 fragment');
      }
      if (!normalized.includes(url)) normalized.push(url);
    }
    const market = this.market();
    return unwrap(await market.setIndexes(normalized));
  }

  async catalog(params: AnyRecord): Promise<unknown> {
    const url = requiredText(params.url, 'url');
    const query: AnyRecord = {};
    const text = textOf(params.query);
    if (text !== null) query.text = text;
    const offset = Number.isInteger(params.offset)
      ? Number(params.offset)
      : 0;
    query.offset = Math.max(0, offset);
    const limit = Number.isInteger(params.limit) ? Number(params.limit) : 40;
    query.limit = Math.max(1, Math.min(100, limit));
    query.sort = { kind: 'index' };
    if (params.refresh === true) query.refresh = true;
    if (Number.isInteger(params.fetchedAt)) {
      query.fetchedAt = Number(params.fetchedAt);
    }
    const market = this.market();
    return unwrap(await market.search(url, query));
  }

  async entryDetail(params: AnyRecord): Promise<unknown> {
    const url = requiredText(params.url, 'url');
    const name = requiredPackageName(params.name);
    const version = requiredVersion(params.version);
    const language = textOf(params.language) ?? 'zh';
    const options = params.refresh === true ? { refresh: true } : undefined;
    const market = this.market();
    return capMarkdown(
      unwrap(
        await market.readEntryDetail(url, name, version, language, options),
      ),
    );
  }

  async checkUpdates(params: AnyRecord): Promise<{ updates: AnyRecord[] }> {
    const names = Array.isArray(params.names) ? params.names : [];
    const targets: string[] = [];
    for (const name of names) {
      const text = textOf(name);
      if (text === null || !PACKAGE_NAME.test(text)) continue;
      if (!targets.includes(text)) targets.push(text);
      if (targets.length >= MAX_UPDATE_NAMES) break;
    }
    const manager = this.manager();
    const updates: AnyRecord[] = [];
    const queue = [...targets];
    const workers = Array.from(
      { length: Math.min(3, queue.length) },
      async () => {
        for (;;) {
          const name = queue.shift();
          if (name === undefined) return;
          try {
            updates.push({ name, result: unwrap(await manager.listVersions(name)) });
          } catch (error) {
            updates.push({ name, error: errorMessageOf(error) });
          }
        }
      },
    );
    await Promise.all(workers);
    updates.sort((left, right) => String(left.name).localeCompare(String(right.name)));
    return { updates };
  }
}
