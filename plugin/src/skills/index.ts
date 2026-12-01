/** RPC facade for the mobile skill manager. */
import { fileURLToPath } from 'node:url';
import { RpcError } from '../protocol.js';
import type { HostContext } from '../types.js';
import { SkillsError, SkillsStore } from './store.js';

export interface SkillsBridgeOptions {
  dshHome?: string;
  /** Packaged built-in skill directory; `false` disables seeding. */
  builtinDir?: string | false;
  log?: (level: 'info' | 'warn', message: string, error?: unknown) => void;
}

interface AnyRecord {
  [key: string]: unknown;
}

/** `lib/skills/index.js` → `plugin/builtin-skills`. */
export function defaultBuiltinSkillDir(): string {
  return fileURLToPath(new URL('../../builtin-skills/', import.meta.url));
}

/**
 * Exposes `skills.*` methods. Files are the only interface: DSH's own
 * `skill-filesystem` provider discovers them and `tool-skill` shows them to
 * the model, so this class never touches the model or prompt pipeline.
 */
export class SkillsBridge {
  private readonly store: SkillsStore;
  private readonly ready: Promise<void>;

  constructor(_ctx: HostContext, options: SkillsBridgeOptions = {}) {
    const builtinDir =
      options.builtinDir === false
        ? undefined
        : (options.builtinDir ?? defaultBuiltinSkillDir());
    this.store = new SkillsStore({
      dshHome: options.dshHome,
      builtinDir,
      log: options.log,
    });
    this.ready = this.store
      .seedBuiltins()
      .then((result) => {
        if (result.seeded.length > 0) {
          options.log?.('info', `已播种内置技能: ${result.seeded.join(', ')}`);
        }
      })
      .catch((error) => {
        // Seeding is best-effort; skill management must still work when a
        // packaged built-in is unreadable.
        options.log?.('warn', '播种内置技能失败', error);
      });
  }

  async list(): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      const skills = await this.store.list();
      return {
        skills,
        root: '$DSH_HOME/skills',
        disabledRoot: '$DSH_HOME/skills-off',
        // DSH rescans skills on every agent step; no Host restart is needed.
        restartRequired: false,
      };
    });
  }

  async read(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      const slug = this.requireString(input, 'slug');
      return { ...(await this.store.read(slug)) };
    });
  }

  async save(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      return this.store.save({
        slug: input.slug,
        skillMd: input.skillMd,
        files: input.files,
      });
    });
  }

  async delete(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      return this.store.delete(this.requireString(input, 'slug'));
    });
  }

  async setEnabled(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      const slug = this.requireString(input, 'slug');
      if (typeof input.enabled !== 'boolean') {
        throw new RpcError('BAD_REQUEST', 'enabled 必须是布尔值');
      }
      return this.store.setEnabled(slug, input.enabled);
    });
  }

  async install(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      return this.store.install(input.entries, input.overwrite === true);
    });
  }

  async export(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      return this.store.export(this.requireString(input, 'slug'));
    });
  }

  async validate(input: AnyRecord): Promise<AnyRecord> {
    return this.guard(async () => {
      await this.ready;
      return this.store.validate(input.entries);
    });
  }

  private requireString(input: AnyRecord, field: string): string {
    const value = input[field];
    if (typeof value !== 'string' || value.trim().length === 0) {
      throw new RpcError('BAD_REQUEST', `缺少 ${field}`);
    }
    return value.trim();
  }

  private async guard<T>(run: () => Promise<T>): Promise<T> {
    try {
      return await run();
    } catch (error) {
      if (error instanceof RpcError) throw error;
      if (error instanceof SkillsError) throw new RpcError(error.code, error.message);
      throw new RpcError('UPSTREAM', error instanceof Error ? error.message : String(error));
    }
  }
}
