/** One-time numeric pairing codes and QR payloads. */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import type { GatewayConfig } from './config.js';
import type { PairingCodeState } from './types.js';
import { now, timingSafeEqualText } from './util.js';

export interface PairVerifyResult {
  ok: boolean;
  code?: string;
  message?: string;
}

export class PairingManager {
  private state: PairingCodeState | null = null;

  constructor(
    private readonly config: GatewayConfig,
    private readonly fingerprint: () => string,
    private readonly dataDir?: string,
  ) {}

  start(): void {
    this.restore();
    if (!this.state) this.issueCode();
  }

  stop(): void {
    // Keep the code on disk: a host restart (or an adopted orphan) must not
    // invalidate the code already published in local-connect.json.
    this.state = null;
  }

  private newCode(): string {
    return crypto.randomInt(0, 1_000_000).toString().padStart(6, '0');
  }

  private pairingFile(): string | null {
    return this.dataDir ? path.join(this.dataDir, 'pairing.json') : null;
  }

  private restore(): void {
    const file = this.pairingFile();
    if (!file) return;
    try {
      const parsed = JSON.parse(fs.readFileSync(file, 'utf8')) as Partial<PairingCodeState>;
      if (typeof parsed.code !== 'string' || !/^\d{6}$/.test(parsed.code)) return;
      if (!Number.isFinite(parsed.expiresAt) || now() > Number(parsed.expiresAt)) return;
      this.state = {
        code: parsed.code,
        expiresAt: Number(parsed.expiresAt),
        attempts: 0,
      };
    } catch {
      // Missing or unreadable: issue a fresh code.
    }
  }

  private persist(): void {
    const file = this.pairingFile();
    if (!file || !this.state) return;
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      const temporary = `${file}.tmp`;
      fs.writeFileSync(
        temporary,
        `${JSON.stringify({ ...this.state, rotatedAt: now() }, null, 2)}\n`,
        { mode: 0o600 },
      );
      fs.renameSync(temporary, file);
    } catch {
      // Persistence is best effort; pairing still works within this process.
    }
  }

  /** An expired/exhausted/consumed code must not come back after a restart. */
  private clearPersisted(): void {
    const file = this.pairingFile();
    if (!file) return;
    try {
      fs.rmSync(file, { force: true });
    } catch {
      // Ignore.
    }
  }

  issueCode(): PairingCodeState {
    this.state = {
      code: this.newCode(),
      expiresAt: now() + this.config.pairing.codeTtlMs,
      attempts: 0,
    };
    this.persist();
    return { ...this.state };
  }

  currentCode(): PairingCodeState | null {
    if (!this.state) return null;
    if (now() > this.state.expiresAt) {
      this.state = null;
      this.clearPersisted();
      return null;
    }
    return { ...this.state };
  }

  verifyCode(input: string): PairVerifyResult {
    const state = this.currentCode();
    if (!state) return { ok: false, code: 'PAIR_CODE_EXPIRED', message: '配对码已过期，请在电脑端刷新' };
    if (!timingSafeEqualText(state.code, String(input ?? '').trim())) {
      this.state!.attempts += 1;
      if (this.state!.attempts >= this.config.pairing.maxAttempts) {
        this.state = null;
        this.clearPersisted();
        return { ok: false, code: 'PAIR_CODE_EXHAUSTED', message: '尝试次数过多，配对码已作废' };
      }
      return {
        ok: false,
        code: 'PAIR_CODE_INVALID',
        message: `配对码错误（剩余 ${this.config.pairing.maxAttempts - this.state!.attempts} 次）`,
      };
    }
    this.state = null;
    this.clearPersisted();
    return { ok: true };
  }

  qrPayload(input: { host: string; port: number; code: string; alt?: string[] }): string {
    const url = new URL('dsh-mobile://pair');
    url.searchParams.set('host', input.host);
    url.searchParams.set('port', String(input.port));
    url.searchParams.set('fp', this.fingerprint());
    url.searchParams.set('code', input.code);
    const alt = (input.alt ?? []).map((host) => host.trim()).filter(Boolean);
    if (alt.length) url.searchParams.set('alt', alt.join(','));
    url.searchParams.set('v', '1');
    return url.toString();
  }
}
