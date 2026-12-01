/** Append-only JSONL audit log. */
import fs from 'node:fs';
import path from 'node:path';
import { now } from './util.js';

export interface AuditEntry {
  ts: number;
  deviceId?: string;
  method: string;
  sessionId?: string;
  ok: boolean;
  code?: string;
  durationMs?: number;
  detail?: unknown;
}

export class AuditLog {
  private readonly file: string;

  constructor(
    dataDir: string,
    private readonly enabled: boolean,
    private readonly includeContent: boolean,
  ) {
    fs.mkdirSync(dataDir, { recursive: true });
    this.file = path.join(dataDir, 'audit.jsonl');
  }

  write(entry: AuditEntry, forceDetail = false): void {
    if (!this.enabled) return;
    const record = { ...entry, ts: entry.ts || now() };
    if (!this.includeContent && !forceDetail && record.detail !== undefined) {
      delete record.detail;
    }
    try {
      fs.appendFileSync(this.file, `${JSON.stringify(record)}\n`, { mode: 0o600 });
    } catch {
      // Audit must never break the request path.
    }
  }

  tail(lines = 80): string[] {
    try {
      return fs
        .readFileSync(this.file, 'utf8')
        .split(/\r?\n/)
        .filter(Boolean)
        .slice(-lines);
    } catch {
      return [];
    }
  }
}
