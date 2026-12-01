/**
 * Skill package validation and normalization.
 *
 * The phone unzips a `.zip` and calls `skills.install` with plain entries.
 * Nothing on the wire is trusted: paths, counts, sizes, and frontmatter are
 * re-checked here before any file is written.
 */
import path from 'node:path';
import { parseSkillMarkdown, SKILL_NAME_PATTERN } from './frontmatter.js';

export interface SkillsLimits {
  maxFiles: number;
  maxTotalBytes: number;
  maxFileBytes: number;
  maxSkillMdBytes: number;
  maxDepth: number;
}

export const DEFAULT_SKILL_LIMITS: SkillsLimits = {
  maxFiles: 100,
  maxTotalBytes: 2 * 1024 * 1024,
  maxFileBytes: 512 * 1024,
  maxSkillMdBytes: 200 * 1024,
  maxDepth: 6,
};

export interface InstallEntryInput {
  path?: unknown;
  contentBase64?: unknown;
}

export interface PreparedFile {
  path: string;
  data: Buffer;
}

export interface PreparedSkill {
  slug: string;
  name: string;
  description: string;
  files: PreparedFile[];
  totalBytes: number;
  warnings: string[];
}

export type PrepareResult =
  | { ok: true; skill: PreparedSkill }
  | { ok: false; errors: string[] };

type PathOutcome =
  | { kind: 'ok'; path: string }
  | { kind: 'skip'; reason: string }
  | { kind: 'error'; error: string };

const SKIP_SEGMENTS = new Set(['__MACOSX', '.git', '.svn', '.hg']);
const SKIP_BASENAMES = new Set(['.DS_Store', 'Thumbs.db', 'desktop.ini']);

/** Normalize one archive path into a safe POSIX-relative path. */
export function normalizeEntryPath(input: string, limits: SkillsLimits = DEFAULT_SKILL_LIMITS): PathOutcome {
  const raw = input.trim();
  if (raw.length === 0) return { kind: 'error', error: '文件路径不能为空' };
  if (raw.includes('\\')) return { kind: 'error', error: `路径不能包含反斜杠: ${raw}` };
  if (raw.includes('\0')) return { kind: 'error', error: '路径包含非法字符' };
  if (raw.startsWith('/') || /^[A-Za-z]:/.test(raw)) {
    return { kind: 'error', error: `不允许绝对路径: ${raw}` };
  }

  const segments: string[] = [];
  for (const segment of raw.split('/')) {
    if (segment.length === 0 || segment === '.') continue;
    if (segment === '..') return { kind: 'error', error: `路径不允许包含 ..: ${raw}` };
    if (segment.length > 128) return { kind: 'error', error: `路径片段过长: ${segment}` };
    if (SKIP_SEGMENTS.has(segment)) return { kind: 'skip', reason: raw };
    segments.push(segment);
  }
  if (segments.length === 0) return { kind: 'error', error: `路径为空: ${raw}` };
  if (segments.length > limits.maxDepth) {
    return { kind: 'error', error: `目录层级超过 ${limits.maxDepth} 层: ${raw}` };
  }
  const basename = segments[segments.length - 1] ?? '';
  if (SKIP_BASENAMES.has(basename)) return { kind: 'skip', reason: raw };
  return { kind: 'ok', path: segments.join('/') };
}

/** Strict base64 decoder: rejects malformed padding and non-canonical input. */
export function decodeBase64Strict(value: string): Buffer | undefined {
  const clean = value.replace(/\s+/g, '');
  if (clean.length === 0) return Buffer.alloc(0);
  if (clean.length % 4 !== 0) return undefined;
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(clean)) return undefined;
  const buffer = Buffer.from(clean, 'base64');
  if (buffer.toString('base64').replace(/=+$/, '') !== clean.replace(/=+$/, '')) return undefined;
  return buffer;
}

/** Approximate decoded size from a base64 string without allocating the buffer. */
function base64DecodedSize(value: string): number {
  const clean = value.replace(/\s+/g, '');
  if (!clean.endsWith('=')) return Math.ceil((clean.length * 3) / 4);
  const padding = clean.endsWith('==') ? 2 : 1;
  return Math.floor((clean.length * 3) / 4) - padding;
}

/**
 * Validate an entry list and produce the exact file set that will be written.
 * @param entries - `[{ path, contentBase64 }]` from the phone.
 * @param limits - hard limits; the default matches the published 2 MB budget.
 */
export function prepareSkill(
  entries: unknown,
  limits: SkillsLimits = DEFAULT_SKILL_LIMITS,
): PrepareResult {
  if (!Array.isArray(entries)) return { ok: false, errors: ['entries 必须是数组'] };
  if (entries.length === 0) return { ok: false, errors: ['技能包为空'] };
  if (entries.length > limits.maxFiles * 2) {
    return { ok: false, errors: [`文件数量过多（最多 ${limits.maxFiles} 个）`] };
  }

  const errors: string[] = [];
  const warnings: string[] = [];
  const files: PreparedFile[] = [];
  const seen = new Set<string>();
  let totalBytes = 0;

  entries.forEach((entry, index) => {
    if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
      errors.push(`第 ${index + 1} 个条目不是对象`);
      return;
    }
    const record = entry as InstallEntryInput;
    if (typeof record.path !== 'string') {
      errors.push(`第 ${index + 1} 个条目缺少 path`);
      return;
    }
    if (typeof record.contentBase64 !== 'string') {
      errors.push(`条目 ${record.path} 缺少 contentBase64`);
      return;
    }
    const normalized = normalizeEntryPath(record.path, limits);
    if (normalized.kind === 'error') {
      errors.push(normalized.error);
      return;
    }
    if (normalized.kind === 'skip') {
      warnings.push(`已跳过系统文件 ${normalized.reason}`);
      return;
    }
    if (seen.has(normalized.path)) {
      errors.push(`技能包内路径重复: ${normalized.path}`);
      return;
    }
    const estimated = base64DecodedSize(record.contentBase64);
    if (estimated > limits.maxFileBytes) {
      errors.push(`${normalized.path} 超过单文件上限 ${formatBytes(limits.maxFileBytes)}`);
      return;
    }
    const data = decodeBase64Strict(record.contentBase64);
    if (data === undefined) {
      errors.push(`${normalized.path} 不是合法的 base64`);
      return;
    }
    if (data.byteLength > limits.maxFileBytes) {
      errors.push(`${normalized.path} 超过单文件上限 ${formatBytes(limits.maxFileBytes)}`);
      return;
    }
    seen.add(normalized.path);
    totalBytes += data.byteLength;
    if (totalBytes > limits.maxTotalBytes) {
      errors.push(`技能总大小超过 ${formatBytes(limits.maxTotalBytes)}`);
      return;
    }
    files.push({ path: normalized.path, data });
  });

  if (errors.length > 0) return { ok: false, errors };

  // Common zip layout: one top-level folder wrapping the actual skill.
  for (let attempt = 0; attempt < 2; attempt += 1) {
    if (files.some((file) => file.path === 'SKILL.md')) break;
    const roots = new Set(files.map((file) => file.path.split('/')[0] ?? ''));
    if (roots.size !== 1) break;
    const prefix = [...roots][0] ?? '';
    if (prefix.length === 0 || !files.every((file) => file.path.startsWith(`${prefix}/`))) break;
    for (const file of files) file.path = file.path.slice(prefix.length + 1);
    warnings.push(`已去掉压缩包顶层目录 ${prefix}/`);
  }

  if (!files.some((file) => file.path === 'SKILL.md')) {
    return { ok: false, errors: ['技能根目录必须包含 SKILL.md'] };
  }
  if (files.length > limits.maxFiles) {
    return { ok: false, errors: [`文件数量过多（最多 ${limits.maxFiles} 个）`] };
  }

  const duplicates = new Set<string>();
  for (const file of files) {
    if (duplicates.has(file.path)) return { ok: false, errors: [`技能包内路径重复: ${file.path}`] };
    duplicates.add(file.path);
  }

  const skillMd = files.find((file) => file.path === 'SKILL.md');
  if (skillMd === undefined) return { ok: false, errors: ['技能根目录必须包含 SKILL.md'] };
  if (skillMd.data.byteLength > limits.maxSkillMdBytes) {
    return { ok: false, errors: [`SKILL.md 超过 ${formatBytes(limits.maxSkillMdBytes)}`] };
  }

  const text = skillMd.data.toString('utf8');
  if (text.includes('\0')) return { ok: false, errors: ['SKILL.md 不是文本文件'] };
  const parsed = parseSkillMarkdown(text);
  if (!parsed.ok) return { ok: false, errors: [parsed.error] };
  if (!SKILL_NAME_PATTERN.test(parsed.value.name)) {
    return { ok: false, errors: [`技能名 "${parsed.value.name}" 不合法`] };
  }

  const recomputedTotal = files.reduce((sum, file) => sum + file.data.byteLength, 0);
  if (recomputedTotal > limits.maxTotalBytes) {
    return { ok: false, errors: [`技能总大小超过 ${formatBytes(limits.maxTotalBytes)}`] };
  }

  return {
    ok: true,
    skill: {
      slug: parsed.value.name,
      name: parsed.value.name,
      description: parsed.value.description,
      files,
      totalBytes: recomputedTotal,
      warnings,
    },
  };
}

/** Validate the optional `files` argument of `skills.save` (merge into a skill). */
export function prepareExtraFiles(
  entries: unknown,
  limits: SkillsLimits = DEFAULT_SKILL_LIMITS,
): { ok: true; files: PreparedFile[]; warnings: string[] } | { ok: false; errors: string[] } {
  if (entries === undefined) return { ok: true, files: [], warnings: [] };
  if (!Array.isArray(entries)) return { ok: false, errors: ['files 必须是数组'] };
  const errors: string[] = [];
  const warnings: string[] = [];
  const files: PreparedFile[] = [];
  const seen = new Set<string>();
  for (const [index, entry] of entries.entries()) {
    if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) {
      errors.push(`第 ${index + 1} 个文件不是对象`);
      continue;
    }
    const record = entry as InstallEntryInput;
    if (typeof record.path !== 'string' || typeof record.contentBase64 !== 'string') {
      errors.push(`第 ${index + 1} 个文件缺少 path/contentBase64`);
      continue;
    }
    const normalized = normalizeEntryPath(record.path, limits);
    if (normalized.kind === 'error') {
      errors.push(normalized.error);
      continue;
    }
    if (normalized.kind === 'skip') continue;
    if (normalized.path === 'SKILL.md') {
      errors.push('追加文件不能是 SKILL.md，请使用 skillMd 字段');
      continue;
    }
    if (seen.has(normalized.path)) {
      errors.push(`追加文件路径重复: ${normalized.path}`);
      continue;
    }
    const data = decodeBase64Strict(record.contentBase64);
    if (data === undefined) {
      errors.push(`${normalized.path} 不是合法的 base64`);
      continue;
    }
    if (data.byteLength > limits.maxFileBytes) {
      errors.push(`${normalized.path} 超过单文件上限 ${formatBytes(limits.maxFileBytes)}`);
      continue;
    }
    seen.add(normalized.path);
    files.push({ path: normalized.path, data });
  }
  if (errors.length > 0) return { ok: false, errors };
  return { ok: true, files, warnings };
}

/** Ensure a normalized relative path cannot escape its root. */
export function isContained(root: string, target: string): boolean {
  const relative = path.relative(root, target);
  return relative.length > 0 && !relative.startsWith('..') && !path.isAbsolute(relative);
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}
