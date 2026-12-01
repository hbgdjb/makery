/**
 * Mobile-surface contributions declared by installed bundles.
 *
 * The format lives in a plugin's `package.json` under `dsh.mobile` and is
 * intentionally app-private: DSH itself ignores unknown `dsh` members. This
 * module only reads and validates; it never executes plugin code.
 */

export type MobilePlacement = 'main' | 'sessionView' | 'rightTab';

export interface MobileContribution {
  plugin: string;
  version: string;
  entryId: string;
  title: string;
  icon: string;
  placement: MobilePlacement;
  target: string;
  order: number;
  mode: 'page' | 'pane' | null;
  minWidth: number | null;
  sessionBound: boolean;
  source: 'manifest';
  enabled: boolean;
  bridgeUnavailable: boolean;
}

export interface MobileContributionInvalid {
  plugin: string;
  entryId: string | null;
  reason: string;
}

export interface MobileContributionParseResult {
  entries: MobileContribution[];
  invalid: MobileContributionInvalid[];
}

type AnyRecord = Record<string, any>;

const MAX_ENTRIES_PER_PLUGIN = 8;
const MAX_TITLE = 40;
const MAX_ORDER = 999;
const MAX_MIN_WIDTH = 2000;

const ICONS = new Set([
  'dashboard',
  'terminal',
  'description',
  'insights',
  'folder',
  'extension',
  'chat',
  'list',
  'play',
  'settings',
]);

const RESERVED_IDS = new Set([
  'new-task',
  'sessions',
  'settings',
  'plugins',
  'discover',
  'indexes',
]);

const RESERVED_MAIN_TARGETS = new Set(['conversation', 'plugins', 'schedule', 'settings']);

const ID_RE = /^[a-z0-9][a-z0-9-]{0,31}$/u;
const MAIN_TARGET_RE = /^[a-z0-9][a-z0-9.-]{0,63}$/u;
const RIGHT_TARGET_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/u;
const FORBIDDEN_KEYS = ['url', 'path', 'href', 'html'];

function recordOf(value: unknown): AnyRecord | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? (value as AnyRecord)
    : null;
}

function textOf(value: unknown): string | null {
  return typeof value === 'string' && value.trim() !== '' ? value.trim() : null;
}

function integerOf(value: unknown, min: number, max: number): number | null {
  return typeof value === 'number' && Number.isInteger(value) && value >= min && value <= max
    ? value
    : null;
}

/** A client half is required for a mobile entry to have anything to show. */
function clientAvailable(pkg: AnyRecord): boolean {
  const dsh = recordOf(pkg.dsh);
  const client = dsh && recordOf(dsh.client);
  if (!client || client.platform !== 'web') return false;
  const exportsField = recordOf(pkg.exports);
  const clientExport = exportsField && exportsField['./client'];
  if (typeof clientExport === 'string') return true;
  return Boolean(clientExport && typeof clientExport === 'object' && typeof clientExport.default === 'string');
}

function titleReason(value: unknown): string | null {
  const title = textOf(value);
  if (title === null) return 'title is empty';
  if (title.length > MAX_TITLE) return 'title is too long';
  if (/[\u0000-\u001f<>]/u.test(title)) return 'title contains control characters or HTML';
  return null;
}

function parseEntry(
  plugin: string,
  version: string,
  raw: unknown,
  bridgeUnavailable: boolean,
  seenIds: Set<string>,
  seenTargets: Set<string>,
): { entry?: MobileContribution; invalid?: MobileContributionInvalid } {
  const record = recordOf(raw);
  if (!record) {
    return { invalid: { plugin, entryId: null, reason: 'entry is not an object' } };
  }
  const id = textOf(record.id);
  const entryId = id ?? null;
  if (id === null || !ID_RE.test(id)) {
    return { invalid: { plugin, entryId, reason: 'id is missing or invalid' } };
  }
  if (RESERVED_IDS.has(id)) {
    return { invalid: { plugin, entryId, reason: `id "${id}" is reserved` } };
  }
  if (seenIds.has(id)) {
    return { invalid: { plugin, entryId, reason: `duplicate id "${id}"` } };
  }
  for (const key of FORBIDDEN_KEYS) {
    if (Object.prototype.hasOwnProperty.call(record, key)) {
      return { invalid: { plugin, entryId, reason: `field "${key}" is not allowed` } };
    }
  }
  const titleProblem = titleReason(record.title);
  if (titleProblem !== null) {
    return { invalid: { plugin, entryId, reason: titleProblem } };
  }
  const placement = record.placement;
  if (placement !== 'main' && placement !== 'sessionView' && placement !== 'rightTab') {
    return { invalid: { plugin, entryId, reason: 'placement is invalid' } };
  }
  const target = textOf(record.target);
  if (target === null) {
    return { invalid: { plugin, entryId, reason: 'target is missing' } };
  }
  if (placement === 'rightTab') {
    if (!RIGHT_TARGET_RE.test(target)) {
      return { invalid: { plugin, entryId, reason: 'target is not a valid tab kind' } };
    }
  } else {
    if (!MAIN_TARGET_RE.test(target)) {
      return { invalid: { plugin, entryId, reason: 'target is not a valid panel id' } };
    }
    if (placement === 'main' && RESERVED_MAIN_TARGETS.has(target)) {
      return { invalid: { plugin, entryId, reason: `target "${target}" is reserved` } };
    }
  }
  if (seenTargets.has(`${placement}:${target}`)) {
    return { invalid: { plugin, entryId, reason: `duplicate target "${target}"` } };
  }
  const order = record.order === undefined ? 0 : integerOf(record.order, 0, MAX_ORDER);
  if (order === null) {
    return { invalid: { plugin, entryId, reason: 'order must be an integer in 0..999' } };
  }
  const minWidth =
    record.minWidth === undefined ? null : integerOf(record.minWidth, 0, MAX_MIN_WIDTH);
  if (record.minWidth !== undefined && minWidth === null) {
    return { invalid: { plugin, entryId, reason: 'minWidth must be an integer in 0..2000' } };
  }
  let mode: 'page' | 'pane' | null = null;
  if (placement === 'rightTab') {
    mode = record.mode === undefined ? 'pane' : record.mode;
    if (mode !== 'page' && mode !== 'pane') {
      return { invalid: { plugin, entryId, reason: 'mode must be page or pane' } };
    }
  }
  const icon = textOf(record.icon);
  seenIds.add(id);
  seenTargets.add(`${placement}:${target}`);
  return {
    entry: {
      plugin,
      version,
      entryId: id,
      title: String(record.title).trim(),
      icon: icon !== null && ICONS.has(icon) ? icon : 'extension',
      placement,
      target,
      order,
      mode,
      minWidth,
      sessionBound: placement !== 'main',
      source: 'manifest',
      enabled: true,
      bridgeUnavailable,
    },
  };
}

/**
 * Validate one bundle's `dsh.mobile` declaration.
 *
 * The top-level format is versioned. A malformed top-level object yields one
 * invalid row and no entries; a malformed entry never drops its siblings.
 */
export function parseMobileManifest(
  plugin: string,
  version: string,
  raw: unknown,
  bridgeUnavailable: boolean,
): MobileContributionParseResult {
  const entries: MobileContribution[] = [];
  const invalid: MobileContributionInvalid[] = [];
  const mobile = recordOf(raw);
  if (!mobile) {
    return { entries, invalid: [{ plugin, entryId: null, reason: 'dsh.mobile must be an object' }] };
  }
  if (mobile.schemaVersion !== 2) {
    return {
      entries,
      invalid: [{ plugin, entryId: null, reason: 'dsh.mobile.schemaVersion must be 2' }],
    };
  }
  if (!Array.isArray(mobile.entries)) {
    return { entries, invalid: [{ plugin, entryId: null, reason: 'dsh.mobile.entries must be an array' }] };
  }
  if (mobile.entries.length > MAX_ENTRIES_PER_PLUGIN) {
    invalid.push({
      plugin,
      entryId: null,
      reason: `at most ${MAX_ENTRIES_PER_PLUGIN} entries are allowed`,
    });
  }
  const seenIds = new Set<string>();
  const seenTargets = new Set<string>();
  for (const rawEntry of mobile.entries.slice(0, MAX_ENTRIES_PER_PLUGIN)) {
    const parsed = parseEntry(plugin, version, rawEntry, bridgeUnavailable, seenIds, seenTargets);
    if (parsed.entry) entries.push(parsed.entry);
    if (parsed.invalid) invalid.push(parsed.invalid);
  }
  return { entries, invalid };
}

export interface BundleLike {
  name?: unknown;
  version?: unknown;
  enabled?: unknown;
  installed?: unknown;
}

/**
 * Collect contributions from installed, enabled bundles. `readManifest`
 * returns the parsed package.json or null; this module never resolves paths.
 */
export function collectMobileContributions(
  bundles: BundleLike[],
  readManifest: (name: string) => AnyRecord | null,
): MobileContributionParseResult {
  const entries: MobileContribution[] = [];
  const invalid: MobileContributionInvalid[] = [];
  for (const bundle of bundles) {
    const name = textOf(bundle.name);
    if (name === null) continue;
    if (bundle.installed === false || bundle.enabled === false) continue;
    let pkg: AnyRecord | null = null;
    try {
      pkg = readManifest(name);
    } catch {
      pkg = null;
    }
    if (!pkg) continue;
    const dsh = recordOf(pkg.dsh);
    const mobile = dsh && dsh.mobile;
    if (!mobile) continue;
    const version = textOf(pkg.version) ?? textOf(bundle.version) ?? '';
    const parsed = parseMobileManifest(name, version, mobile, !clientAvailable(pkg));
    entries.push(...parsed.entries);
    invalid.push(...parsed.invalid);
  }
  return { entries, invalid };
}
