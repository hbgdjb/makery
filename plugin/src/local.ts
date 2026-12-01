/** Loopback-only connection info for the bundled Android runtime. */
import fs from 'node:fs';
import path from 'node:path';

export interface LocalConnectInfo {
  host: string;
  port: number;
  path: string;
  fingerprint: string;
  code: string;
  expiresAt: number;
  webUrl?: string;
  /**
   * Ownership fields (v2). The Android app only accepts a connection file
   * written by the host it just started or by a host it is deliberately
   * adopting; `pid` alone is not enough because pids are recycled.
   */
  pid?: number;
  bootId?: string;
  hostToken?: string;
  startedAt?: number;
  ready?: boolean;
}

export interface LocalConnectErrorInfo {
  code: string;
  message: string;
  port: number;
  host: string;
  pid?: number;
  bootId?: string;
}

function writeAtomic(target: string, value: unknown): void {
  const temporary = `${target}.tmp`;
  fs.writeFileSync(temporary, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o600 });
  fs.renameSync(temporary, target);
}

/**
 * Write the information the Android app needs to pair with its own Host
 * without scraping the panel. The file is private to the app UID and is
 * replaced atomically so a reader never sees a partial JSON document.
 *
 * v2 adds the ownership proof: a host that failed to bind, or that is merely
 * about to die, must never overwrite a healthy file. `ready` is only true
 * once the gateway WSS is listening.
 */
export function writeLocalConnect(dataDir: string, info: LocalConnectInfo): string {
  fs.mkdirSync(dataDir, { recursive: true });
  const target = path.join(dataDir, 'local-connect.json');
  const payload = {
    v: 2,
    ...info,
    pid: info.pid ?? process.pid,
    bootId: info.bootId ?? '',
    hostToken: info.hostToken ?? '',
    startedAt: info.startedAt ?? Date.now(),
    ready: info.ready !== false,
    ts: Date.now(),
  };
  writeAtomic(target, payload);
  return target;
}

/**
 * Explain why a host could not publish `local-connect.json`. The app reads
 * this after its child exits so the startup error can say "port occupied"
 * instead of a generic timeout.
 */
export function writeLocalConnectError(dataDir: string, info: LocalConnectErrorInfo): string {
  fs.mkdirSync(dataDir, { recursive: true });
  const target = path.join(dataDir, 'local-connect.error.json');
  writeAtomic(target, {
    v: 1,
    ...info,
    pid: info.pid ?? process.pid,
    ts: Date.now(),
  });
  return target;
}

export function clearLocalConnectError(dataDir: string): void {
  try {
    fs.rmSync(path.join(dataDir, 'local-connect.error.json'), { force: true });
  } catch {
    // Best effort: a stale error file only affects diagnostics.
  }
}
