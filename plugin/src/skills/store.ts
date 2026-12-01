/**
 * Skill storage under `$DSH_HOME`.
 *
 * Layout mirrors DSH's own discovery:
 *   $DSH_HOME/skills/<slug>/SKILL.md      enabled skills
 *   $DSH_HOME/skills-off/<slug>/          disabled skills (outside the scan root)
 *   $DSH_HOME/skills-tmp/                 staging for atomic installs
 *   $DSH_HOME/skills-seeded.json          built-in seed bookkeeping
 *
 * The store never talks to the model or to `ctx.skills`; DSH's bundled
 * `skill-filesystem` provider picks these directories up on its own.
 */
import { createHash, randomUUID } from 'node:crypto';
import { promises as fs } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { parseSkillMarkdown, SKILL_NAME_PATTERN } from './frontmatter.js';
import {
  DEFAULT_SKILL_LIMITS,
  isContained,
  prepareExtraFiles,
  prepareSkill,
  type PreparedFile,
  type SkillsLimits,
} from './install.js';

export type SkillSource = 'builtin' | 'user';

export interface SkillSummary {
  slug: string;
  name: string;
  description: string;
  version?: string;
  enabled: boolean;
  source: SkillSource;
  fileCount: number;
  size: number;
  updatedAt: number;
  valid: boolean;
  error?: string;
}

export interface SkillFileInfo {
  path: string;
  size: number;
  text?: string;
}

export interface SkillDetail extends SkillSummary {
  skillMd: string;
  files: SkillFileInfo[];
}

export interface SkillsStoreOptions {
  /** Explicit `$DSH_HOME`; defaults to the environment or `~/.dsh`. */
  dshHome?: string;
  /** Directory containing packaged built-in skills to seed once. */
  builtinDir?: string;
  limits?: Partial<SkillsLimits>;
  log?: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

export type SkillErrorCode = 'BAD_REQUEST' | 'NOT_FOUND' | 'CONFLICT' | 'UPSTREAM';

export class SkillsError extends Error {
  constructor(
    readonly code: SkillErrorCode,
    message: string,
  ) {
    super(message);
    this.name = 'SkillsError';
  }
}

interface LocatedSkill {
  slug: string;
  dir: string;
  enabled: boolean;
}

interface SeedState {
  version: 1;
  seeded: string[];
  deleted: string[];
}

interface WalkedFile {
  path: string;
  size: number;
  mtimeMs: number;
}

const BUILTIN_MARKER = '.dsh-builtin.json';
const TEXT_PREVIEW_BUDGET = 256 * 1024;
const TEXT_PREVIEW_FILE_LIMIT = 64 * 1024;

export function resolveDshHome(explicit?: string): string {
  const configured = explicit?.trim();
  if (configured) return path.resolve(configured);
  const fromEnv = process.env.DSH_HOME?.trim();
  if (fromEnv) return path.resolve(fromEnv);
  return path.join(os.homedir(), '.dsh');
}

export class SkillsStore {
  readonly dshHome: string;
  readonly enabledRoot: string;
  readonly disabledRoot: string;
  readonly tempRoot: string;
  readonly limits: SkillsLimits;
  private readonly builtinDir: string | undefined;
  private readonly statePath: string;
  private readonly log: (level: 'info' | 'warn', message: string, error?: unknown) => void;

  constructor(options: SkillsStoreOptions = {}) {
    this.dshHome = resolveDshHome(options.dshHome);
    this.enabledRoot = path.join(this.dshHome, 'skills');
    this.disabledRoot = path.join(this.dshHome, 'skills-off');
    this.tempRoot = path.join(this.dshHome, 'skills-tmp');
    this.statePath = path.join(this.dshHome, 'skills-seeded.json');
    this.limits = { ...DEFAULT_SKILL_LIMITS, ...options.limits };
    this.builtinDir = options.builtinDir?.trim() ? path.resolve(options.builtinDir) : undefined;
    this.log = options.log ?? (() => undefined);
  }

  /** Create the scan and disabled roots if they do not exist. */
  async ensureRoots(): Promise<void> {
    await fs.mkdir(this.enabledRoot, { recursive: true });
    await fs.mkdir(this.disabledRoot, { recursive: true });
  }

  /** List enabled and disabled skills, newest first inside each group. */
  async list(): Promise<SkillSummary[]> {
    await this.ensureRoots();
    const skills: SkillSummary[] = [];
    for (const [root, enabled] of [
      [this.enabledRoot, true],
      [this.disabledRoot, false],
    ] as const) {
      for (const name of await this.listDirectories(root)) {
        const dir = path.join(root, name);
        try {
          skills.push(await this.inspect(dir, name, enabled));
        } catch (error) {
          this.log('warn', `读取技能 ${name} 失败`, error);
          skills.push({
            slug: name,
            name,
            description: '',
            enabled,
            source: await this.isBuiltinDir(dir).then((builtin) => (builtin ? 'builtin' : 'user')),
            fileCount: 0,
            size: 0,
            updatedAt: 0,
            valid: false,
            error: error instanceof Error ? error.message : String(error),
          });
        }
      }
    }
    skills.sort((left, right) => {
      if (left.enabled !== right.enabled) return left.enabled ? -1 : 1;
      return right.updatedAt - left.updatedAt;
    });
    return skills;
  }

  /** Read a skill and a bounded text preview of its files. */
  async read(slug: string): Promise<SkillDetail> {
    const found = await this.locate(this.assertSlug(slug));
    if (found === undefined) throw new SkillsError('NOT_FOUND', `技能 ${slug} 不存在`);
    const summary = await this.inspect(found.dir, found.slug, found.enabled);
    const walked = await this.walk(found.dir);
    const files: SkillFileInfo[] = [];
    let budget = TEXT_PREVIEW_BUDGET;
    for (const file of walked) {
      const info: SkillFileInfo = { path: file.path, size: file.size };
      if (budget > 0 && file.size <= TEXT_PREVIEW_FILE_LIMIT) {
        try {
          const absolute = path.join(found.dir, ...file.path.split('/'));
          const text = await fs.readFile(absolute, 'utf8');
          if (!text.includes('\0')) {
            info.text = text;
            budget -= text.length;
          }
        } catch {
          // Unreadable files still appear in the listing.
        }
      }
      files.push(info);
    }
    const skillMd = await fs.readFile(path.join(found.dir, 'SKILL.md'), 'utf8').catch(() => '');
    return { ...summary, skillMd, files };
  }

  /**
   * Create or update a skill. `slug` selects an existing directory; when the
   * frontmatter name changes the directory is renamed to the new skill name.
   */
  async save(input: {
    slug?: unknown;
    skillMd?: unknown;
    files?: unknown;
  }): Promise<{ slug: string; name: string; warnings: string[] }> {
    const requestedSlug =
      typeof input.slug === 'string' && input.slug.trim().length > 0
        ? this.assertSlug(input.slug.trim())
        : undefined;
    if (typeof input.skillMd !== 'string') throw new SkillsError('BAD_REQUEST', '缺少 skillMd');
    const bytes = Buffer.byteLength(input.skillMd, 'utf8');
    if (bytes > this.limits.maxSkillMdBytes) {
      throw new SkillsError(
        'BAD_REQUEST',
        `SKILL.md 超过 ${Math.round(this.limits.maxSkillMdBytes / 1024)} KB`,
      );
    }
    const parsed = parseSkillMarkdown(input.skillMd);
    if (!parsed.ok) throw new SkillsError('BAD_REQUEST', parsed.error);
    const name = parsed.value.name;
    const extra = prepareExtraFiles(input.files, this.limits);
    if (!extra.ok) throw new SkillsError('BAD_REQUEST', extra.errors.join('；'));
    const extraBytes = extra.files.reduce((sum, file) => sum + file.data.byteLength, 0);
    if (extraBytes > this.limits.maxTotalBytes) {
      throw new SkillsError('BAD_REQUEST', '追加文件总大小超过限制');
    }

    let existing: LocatedSkill | undefined;
    if (requestedSlug !== undefined) {
      existing = await this.locate(requestedSlug);
      if (existing === undefined) {
        if (requestedSlug !== name) {
          throw new SkillsError('NOT_FOUND', `技能 ${requestedSlug} 不存在；新建时 slug 需与 name 一致`);
        }
      }
    }

    const target = await this.locate(name);
    if (existing !== undefined) {
      if (name !== existing.slug) {
        if (target !== undefined) {
          throw new SkillsError('CONFLICT', `技能名 ${name} 已存在，无法改名`);
        }
        const parent = path.dirname(existing.dir);
        const renamed = path.join(parent, name);
        await fs.rename(existing.dir, renamed);
        existing = { slug: name, dir: renamed, enabled: existing.enabled };
      }
    } else {
      if (target !== undefined) {
        throw new SkillsError(
          'CONFLICT',
          target.enabled ? `技能 ${name} 已存在` : `技能 ${name} 已存在但处于停用状态`,
        );
      }
      const root = this.enabledRoot;
      await fs.mkdir(root, { recursive: true });
      existing = { slug: name, dir: path.join(root, name), enabled: true };
      await fs.mkdir(existing.dir, { recursive: true });
    }

    await this.writeSkillMd(existing.dir, input.skillMd);

    for (const file of extra.files) {
      await this.writeFile(existing.dir, file);
    }

    // A user-edited built-in is no longer "pristine"; keep the marker only
    // when the file still matches what was seeded.
    if (await this.isBuiltinDir(existing.dir)) {
      const marker = await this.readBuiltinMarker(existing.dir);
      if (marker !== undefined) {
        const digest = await this.hashSkillMd(existing.dir);
        if (digest !== marker.digest) {
          await fs.rm(path.join(existing.dir, BUILTIN_MARKER), { force: true });
        }
      }
    }

    return { slug: name, name, warnings: extra.warnings };
  }

  /** Delete a skill. Built-ins are tombstoned so they are not re-seeded. */
  async delete(slug: string): Promise<{ deleted: true }> {
    const found = await this.locate(this.assertSlug(slug));
    if (found === undefined) throw new SkillsError('NOT_FOUND', `技能 ${slug} 不存在`);
    if (await this.isBuiltinDir(found.dir)) await this.recordBuiltinDeletion(found.slug);
    await fs.rm(found.dir, { recursive: true, force: true });
    return { deleted: true };
  }

  /** Move a skill between the enabled and disabled roots. */
  async setEnabled(slug: string, enabled: boolean): Promise<{ slug: string; enabled: boolean }> {
    const found = await this.locate(this.assertSlug(slug));
    if (found === undefined) throw new SkillsError('NOT_FOUND', `技能 ${slug} 不存在`);
    if (found.enabled === enabled) return { slug: found.slug, enabled };
    const targetRoot = enabled ? this.enabledRoot : this.disabledRoot;
    await fs.mkdir(targetRoot, { recursive: true });
    const targetDir = path.join(targetRoot, found.slug);
    if (await this.exists(targetDir)) {
      throw new SkillsError('CONFLICT', `${enabled ? '启用区' : '停用区'}已存在同名技能`);
    }
    await moveDirectory(found.dir, targetDir);
    return { slug: found.slug, enabled };
  }

  /** Export one skill as installable entries. */
  async export(slug: string): Promise<{ slug: string; name: string; entries: Array<{ path: string; contentBase64: string }> }> {
    const found = await this.locate(this.assertSlug(slug));
    if (found === undefined) throw new SkillsError('NOT_FOUND', `技能 ${slug} 不存在`);
    const summary = await this.inspect(found.dir, found.slug, found.enabled);
    const walked = await this.walk(found.dir);
    const entries: Array<{ path: string; contentBase64: string }> = [];
    for (const file of walked) {
      const data = await fs.readFile(path.join(found.dir, ...file.path.split('/')));
      entries.push({ path: file.path, contentBase64: data.toString('base64') });
    }
    return { slug: found.slug, name: summary.name, entries };
  }

  /** Validate entries without writing anything (import preview). */
  validate(entries: unknown): {
    ok: boolean;
    errors: string[];
    preview?: {
      slug: string;
      name: string;
      description: string;
      fileCount: number;
      totalBytes: number;
      warnings: string[];
      files: Array<{ path: string; size: number }>;
    };
  } {
    const prepared = prepareSkill(entries, this.limits);
    if (!prepared.ok) return { ok: false, errors: prepared.errors };
    return {
      ok: true,
      errors: [],
      preview: {
        slug: prepared.skill.slug,
        name: prepared.skill.name,
        description: prepared.skill.description,
        fileCount: prepared.skill.files.length,
        totalBytes: prepared.skill.totalBytes,
        warnings: prepared.skill.warnings,
        files: prepared.skill.files
          .map((file) => ({ path: file.path, size: file.data.byteLength }))
          .sort((left, right) => left.path.localeCompare(right.path)),
      },
    };
  }

  /** Install a prepared entry list atomically into the enabled root. */
  async install(
    entries: unknown,
    overwrite: boolean,
  ): Promise<{ slug: string; name: string; fileCount: number; warnings: string[] }> {
    const prepared = prepareSkill(entries, this.limits);
    if (!prepared.ok) throw new SkillsError('BAD_REQUEST', prepared.errors.join('；'));
    const skill = prepared.skill;
    await this.ensureRoots();

    const enabledTarget = await this.exists(path.join(this.enabledRoot, skill.slug));
    const disabledTarget = await this.exists(path.join(this.disabledRoot, skill.slug));
    if ((enabledTarget || disabledTarget) && !overwrite) {
      throw new SkillsError(
        'CONFLICT',
        disabledTarget && !enabledTarget
          ? `技能 ${skill.slug} 已存在（停用中），如需覆盖请确认`
          : `技能 ${skill.slug} 已存在，如需覆盖请确认`,
      );
    }
    const targetRoot = disabledTarget && !enabledTarget ? this.disabledRoot : this.enabledRoot;
    const targetDir = path.join(targetRoot, skill.slug);

    await fs.mkdir(this.tempRoot, { recursive: true });
    const staging = path.join(this.tempRoot, randomUUID());
    await fs.mkdir(staging, { recursive: true });
    let backup: string | undefined;
    try {
      for (const file of skill.files) {
        await this.writeFile(staging, file);
      }
      if (await this.exists(targetDir)) {
        backup = path.join(this.tempRoot, `${randomUUID()}.bak`);
        await fs.rename(targetDir, backup);
      }
      await fs.rename(staging, targetDir);
      if (backup !== undefined) await fs.rm(backup, { recursive: true, force: true });
    } catch (error) {
      await fs.rm(staging, { recursive: true, force: true }).catch(() => undefined);
      if (backup !== undefined) {
        await fs.rename(backup, targetDir).catch(() => undefined);
      }
      throw error instanceof SkillsError
        ? error
        : new SkillsError('UPSTREAM', error instanceof Error ? error.message : String(error));
    }

    return {
      slug: skill.slug,
      name: skill.name,
      fileCount: skill.files.length,
      warnings: skill.warnings,
    };
  }

  /** Seed packaged built-in skills once; user edits and deletions win. */
  async seedBuiltins(): Promise<{ seeded: string[] }> {
    if (this.builtinDir === undefined) return { seeded: [] };
    let entries;
    try {
      entries = await fs.readdir(this.builtinDir, { withFileTypes: true });
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return { seeded: [] };
      throw error;
    }
    await this.ensureRoots();
    const state = await this.readSeedState();
    const seeded: string[] = [];
    for (const entry of entries.sort((left, right) => left.name.localeCompare(right.name))) {
      if (!entry.isDirectory() || entry.name.startsWith('.')) continue;
      const slug = entry.name;
      if (!SKILL_NAME_PATTERN.test(slug)) continue;
      if (state.seeded.includes(slug) || state.deleted.includes(slug)) continue;
      if (await this.exists(path.join(this.enabledRoot, slug))) {
        state.seeded.push(slug);
        continue;
      }
      if (await this.exists(path.join(this.disabledRoot, slug))) {
        state.seeded.push(slug);
        continue;
      }
      const sourceDir = path.join(this.builtinDir, slug);
      if (!(await this.exists(path.join(sourceDir, 'SKILL.md')))) continue;
      const staging = path.join(this.tempRoot, randomUUID());
      try {
        await fs.mkdir(staging, { recursive: true });
        await copyDirectory(sourceDir, staging);
        const digest = await this.hashSkillMd(staging);
        await fs.writeFile(
          path.join(staging, BUILTIN_MARKER),
          `${JSON.stringify({ version: 1, seededAt: Date.now(), digest }, null, 2)}\n`,
          'utf8',
        );
        await fs.rename(staging, path.join(this.enabledRoot, slug));
        state.seeded.push(slug);
        seeded.push(slug);
      } catch (error) {
        await fs.rm(staging, { recursive: true, force: true }).catch(() => undefined);
        this.log('warn', `播种内置技能 ${slug} 失败`, error);
      }
    }
    if (state.seeded.length > 0 || state.deleted.length > 0) {
      await this.writeSeedState(state);
    }
    return { seeded };
  }

  private assertSlug(slug: string): string {
    if (!SKILL_NAME_PATTERN.test(slug) || slug.length > 64) {
      throw new SkillsError('BAD_REQUEST', `技能标识 ${slug} 不合法`);
    }
    return slug;
  }

  private async locate(slug: string): Promise<LocatedSkill | undefined> {
    for (const [root, enabled] of [
      [this.enabledRoot, true],
      [this.disabledRoot, false],
    ] as const) {
      const dir = path.join(root, slug);
      try {
        const info = await fs.lstat(dir);
        if (info.isDirectory() && !info.isSymbolicLink()) return { slug, dir, enabled };
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
      }
    }
    return undefined;
  }

  private async listDirectories(root: string): Promise<string[]> {
    let entries;
    try {
      entries = await fs.readdir(root, { withFileTypes: true });
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return [];
      throw error;
    }
    return entries
      .filter((entry) => entry.isDirectory() && !entry.name.startsWith('.'))
      .map((entry) => entry.name);
  }

  private async inspect(dir: string, slug: string, enabled: boolean): Promise<SkillSummary> {
    const source: SkillSource = (await this.isBuiltinDir(dir)) ? 'builtin' : 'user';
    const skillMdPath = path.join(dir, 'SKILL.md');
    let skillMd: string;
    try {
      skillMd = await fs.readFile(skillMdPath, 'utf8');
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
      return {
        slug,
        name: slug,
        description: '',
        enabled,
        source,
        fileCount: 0,
        size: 0,
        updatedAt: 0,
        valid: false,
        error: '缺少 SKILL.md',
      };
    }
    const walked = await this.walk(dir);
    const size = walked.reduce((sum, file) => sum + file.size, 0);
    const updatedAt = walked.reduce((latest, file) => Math.max(latest, file.mtimeMs), 0);
    const parsed = parseSkillMarkdown(skillMd);
    if (!parsed.ok) {
      return {
        slug,
        name: slug,
        description: '',
        enabled,
        source,
        fileCount: walked.length,
        size,
        updatedAt,
        valid: false,
        error: parsed.error,
      };
    }
    return {
      slug,
      name: parsed.value.name,
      description: parsed.value.description,
      ...(parsed.value.version === undefined ? {} : { version: parsed.value.version }),
      enabled,
      source,
      fileCount: walked.length,
      size,
      updatedAt,
      valid: true,
    };
  }

  private async walk(root: string): Promise<WalkedFile[]> {
    const files: WalkedFile[] = [];
    const visit = async (dir: string, prefix: string, depth: number): Promise<void> => {
      if (depth > this.limits.maxDepth) return;
      let entries;
      try {
        entries = await fs.readdir(dir, { withFileTypes: true });
      } catch {
        return;
      }
      for (const entry of entries.sort((left, right) => left.name.localeCompare(right.name))) {
        if (entry.name === BUILTIN_MARKER) continue;
        const relative = prefix.length === 0 ? entry.name : `${prefix}/${entry.name}`;
        const absolute = path.join(dir, entry.name);
        if (entry.isDirectory()) {
          await visit(absolute, relative, depth + 1);
          continue;
        }
        if (!entry.isFile()) continue;
        try {
          const stat = await fs.stat(absolute);
          files.push({ path: relative, size: stat.size, mtimeMs: stat.mtimeMs });
        } catch {
          // Skip files that vanish between readdir and stat.
        }
      }
    };
    await visit(root, '', 1);
    return files;
  }

  private async writeSkillMd(dir: string, content: string): Promise<void> {
    const temp = path.join(dir, `.SKILL.md.${randomUUID()}.tmp`);
    await fs.writeFile(temp, content, 'utf8');
    await fs.rename(temp, path.join(dir, 'SKILL.md'));
  }

  private async writeFile(dir: string, file: PreparedFile): Promise<void> {
    const target = path.join(dir, ...file.path.split('/'));
    if (!isContained(dir, target)) {
      throw new SkillsError('BAD_REQUEST', `文件路径越界: ${file.path}`);
    }
    await fs.mkdir(path.dirname(target), { recursive: true });
    const temp = `${target}.${randomUUID()}.tmp`;
    await fs.writeFile(temp, file.data);
    await fs.rename(temp, target);
  }

  private async exists(target: string): Promise<boolean> {
    try {
      await fs.lstat(target);
      return true;
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT') return false;
      throw error;
    }
  }

  private async isBuiltinDir(dir: string): Promise<boolean> {
    return this.exists(path.join(dir, BUILTIN_MARKER));
  }

  private async readBuiltinMarker(
    dir: string,
  ): Promise<{ version?: number; seededAt?: number; digest?: string } | undefined> {
    try {
      const text = await fs.readFile(path.join(dir, BUILTIN_MARKER), 'utf8');
      const parsed: unknown = JSON.parse(text);
      return parsed !== null && typeof parsed === 'object' ? (parsed as Record<string, unknown>) : undefined;
    } catch {
      return undefined;
    }
  }

  private async hashSkillMd(dir: string): Promise<string> {
    try {
      const content = await fs.readFile(path.join(dir, 'SKILL.md'));
      return createHash('sha256').update(content).digest('hex');
    } catch {
      return '';
    }
  }

  private async readSeedState(): Promise<SeedState> {
    try {
      const text = await fs.readFile(this.statePath, 'utf8');
      const parsed: unknown = JSON.parse(text);
      if (parsed !== null && typeof parsed === 'object') {
        const record = parsed as Record<string, unknown>;
        return {
          version: 1,
          seeded: Array.isArray(record.seeded)
            ? record.seeded.filter((item): item is string => typeof item === 'string')
            : [],
          deleted: Array.isArray(record.deleted)
            ? record.deleted.filter((item): item is string => typeof item === 'string')
            : [],
        };
      }
    } catch {
      // Missing or corrupt bookkeeping simply re-runs the seed checks.
    }
    return { version: 1, seeded: [], deleted: [] };
  }

  private async writeSeedState(state: SeedState): Promise<void> {
    const temp = `${this.statePath}.${randomUUID()}.tmp`;
    await fs.writeFile(temp, `${JSON.stringify(state, null, 2)}\n`, 'utf8');
    await fs.rename(temp, this.statePath);
  }

  private async recordBuiltinDeletion(slug: string): Promise<void> {
    const state = await this.readSeedState();
    if (!state.deleted.includes(slug)) state.deleted.push(slug);
    await this.writeSeedState(state);
  }
}

async function moveDirectory(source: string, target: string): Promise<void> {
  try {
    await fs.rename(source, target);
    return;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'EXDEV') throw error;
  }
  await copyDirectory(source, target);
  await fs.rm(source, { recursive: true, force: true });
}

async function copyDirectory(source: string, target: string): Promise<void> {
  await fs.mkdir(target, { recursive: true });
  for (const entry of await fs.readdir(source, { withFileTypes: true })) {
    const from = path.join(source, entry.name);
    const to = path.join(target, entry.name);
    if (entry.isDirectory()) {
      await copyDirectory(from, to);
    } else if (entry.isFile()) {
      await fs.copyFile(from, to);
    }
  }
}
