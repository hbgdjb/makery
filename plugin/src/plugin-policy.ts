/**
 * Pure policy helpers shared by the gateway's plugin bridge and session bridge.
 *
 * Keep these decisions in one place: the Flutter app has its own mirror for
 * display, but the gateway must enforce the same boundaries for every owner
 * client (including direct WebSocket callers).
 */

export type AnyRecord = Record<string, any>;

export const GATEWAY_PACKAGE = '@local/dsh-mobile-gateway';
export const PLUGIN_MANAGER_PACKAGE = '@deepseek-ai/dsh-plugin-manager';
export const KERNEL_PREFIX = '@deepseek-ai/';

const PROTECTED_PACKAGES = new Set([GATEWAY_PACKAGE, PLUGIN_MANAGER_PACKAGE]);

export function isProtectedPackage(name: string): boolean {
  return PROTECTED_PACKAGES.has(name);
}

export function isKernelModule(name: string): boolean {
  return name.startsWith(KERNEL_PREFIX);
}

export function isKernelBundle(name: string): boolean {
  return name.startsWith(KERNEL_PREFIX);
}

/**
 * Why a bundle change is refused, or null when the caller may proceed.
 * The upstream manager remains the final authority; this is a fast, stable
 * refusal for the mobile gateway's own boundary.
 */
export function bundleRefusal(
  bundle: AnyRecord | undefined,
  options: { enabled?: boolean; action?: 'toggle' | 'uninstall' | 'update' } = {},
): string | null {
  if (!bundle) return null;
  const name = String(bundle.name ?? '');
  if (isProtectedPackage(name)) return 'management-required';
  if (bundle.readOnlyReason !== undefined && bundle.readOnlyReason !== null) {
    return String(bundle.readOnlyReason);
  }
  if (options.action === 'uninstall') {
    if (bundle.removable !== true) return 'not-removable';
    return null;
  }
  if (options.action === 'update') {
    if (bundle.updatable !== true) return 'not-updatable';
    return null;
  }
  if (options.enabled === false) {
    if (bundle.availability === 'installation' && bundle.optional !== true) {
      return 'required-bundle';
    }
  }
  return null;
}

/** Why an individual loader entry change is refused, or null. */
export function entryRefusal(entry: AnyRecord | undefined): string | null {
  if (!entry) return null;
  const moduleName = String(entry.moduleName ?? '');
  if (isProtectedPackage(moduleName)) return 'management-required';
  if (entry.readOnlyReason !== undefined && entry.readOnlyReason !== null) {
    return String(entry.readOnlyReason);
  }
  if (isKernelModule(moduleName)) return 'kernel-read-only';
  return null;
}

/**
 * Turn a manager change result into a refusal. The manager reports failures as
 * `{application:'failed', error:{...}}` rather than throwing, so returning the
 * raw object as `ok:true` makes the app show a false success.
 */
export function toggleFailure(result: unknown): AnyRecord | null {
  if (result === null || typeof result !== 'object') return null;
  const record = result as AnyRecord;
  const application = typeof record.application === 'string' ? record.application : null;
  if (application === 'failed' || application === 'overridden') {
    return {
      code: application === 'overridden' ? 'PLUGIN_TOGGLE_OVERRIDDEN' : 'PLUGIN_TOGGLE_FAILED',
      message:
        String(record.error?.diagnostic ?? record.error?.message ?? record.error?.code ?? '插件切换未生效'),
      details: record,
    };
  }
  if (record.error !== undefined && record.error !== null && application !== 'applied' && application !== 'restart-required') {
    return {
      code: 'PLUGIN_TOGGLE_FAILED',
      message: String(record.error?.diagnostic ?? record.error?.message ?? record.error?.code ?? '插件切换失败'),
      details: record,
    };
  }
  return null;
}

/** Remove base64 icons from one meta object without mutating the source. */
export function stripIcon(meta: unknown): unknown {
  if (meta === null || typeof meta !== 'object' || Array.isArray(meta)) return meta;
  const { icon: _icon, ...rest } = meta as AnyRecord;
  return rest;
}

/** Project a bundle row for the mobile list payload. */
export function projectBundle(
  bundle: AnyRecord,
  options: { includeRows?: boolean; includeIcons?: boolean } = {},
): AnyRecord {
  const copy: AnyRecord = { ...bundle };
  if (!options.includeIcons) {
    copy.meta = stripIcon(copy.meta);
    if ('icon' in copy) delete copy.icon;
  }
  if (options.includeRows === false) {
    delete copy.rows;
    delete copy.overrides;
  } else if (!options.includeIcons && Array.isArray(copy.rows)) {
    copy.rows = copy.rows.map((row: AnyRecord) => ({
      ...row,
      ...(row.meta === undefined ? {} : { meta: stripIcon(row.meta) }),
    }));
  }
  return copy;
}

/** Project a loader entry for the mobile list payload. */
export function projectEntry(entry: AnyRecord, options: { includeIcons?: boolean } = {}): AnyRecord {
  const copy: AnyRecord = { ...entry };
  if (!options.includeIcons) {
    copy.meta = stripIcon(copy.meta);
    if ('icon' in copy) delete copy.icon;
  }
  return copy;
}

/** Redact credentials from a spec before it is emitted or persisted. */
export function redactTarget(value: string): string {
  return value
    .replace(/\/\/[^/@\s]+@/gu, '//***@')
    .replace(/([?&](?:token|key|password|secret)=)[^&\s]+/giu, '$1***');
}
