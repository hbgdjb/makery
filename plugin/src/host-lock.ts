/**
 * Single-writer lock for one mobile-gateway data directory.
 *
 * The port bind alone is not a reliable singleton: a host that loses the bind
 * race still boots DSH, runs plugins, and can rewrite `local-connect.json`
 * before dying. The lock makes "already running" a first-class, early answer.
 *
 * Node has no flock binding, so this is an exclusive-create pidfile with a
 * liveness check. A SIGKILL leaves the file behind, which is fine: the next
 * start sees a dead pid and takes over.
 */
import fs from 'node:fs';
import path from 'node:path';

export interface HostLockInfo {
  pid: number;
  bootId: string;
  startedAt: number;
}

export type HostLockResult =
  | { ok: true; path: string; release: () => void }
  | { ok: false; holder: HostLockInfo | null };

function lockPath(dataDir: string): string {
  return path.join(dataDir, 'host.lock');
}

function isAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    // EPERM means the pid exists but belongs to another uid; for our own
    // app-private directory that still counts as alive.
    return (error as NodeJS.ErrnoException)?.code === 'EPERM';
  }
}

function readInfo(file: string): HostLockInfo | null {
  try {
    const parsed = JSON.parse(fs.readFileSync(file, 'utf8')) as Partial<HostLockInfo>;
    if (!Number.isInteger(parsed.pid) || (parsed.pid as number) <= 0) return null;
    return {
      pid: parsed.pid as number,
      bootId: typeof parsed.bootId === 'string' ? parsed.bootId : '',
      startedAt: Number.isFinite(parsed.startedAt) ? Number(parsed.startedAt) : 0,
    };
  } catch {
    return null;
  }
}

export function readHostLock(dataDir: string): HostLockInfo | null {
  return readInfo(lockPath(dataDir));
}

export function acquireHostLock(dataDir: string, info: HostLockInfo): HostLockResult {
  fs.mkdirSync(dataDir, { recursive: true });
  const target = lockPath(dataDir);
  for (let attempt = 0; attempt < 2; attempt += 1) {
    let fd: number | null = null;
    try {
      fd = fs.openSync(target, 'wx', 0o600);
    } catch (error) {
      if ((error as NodeJS.ErrnoException)?.code !== 'EEXIST') {
        return { ok: false, holder: null };
      }
      const holder = readInfo(target);
      if (holder && holder.pid !== process.pid && isAlive(holder.pid)) {
        return { ok: false, holder };
      }
      // Same process (plugin reloaded) or a dead/stale pid: take over.
      try {
        fs.rmSync(target, { force: true });
      } catch {
        return { ok: false, holder };
      }
      continue;
    }
    try {
      fs.writeFileSync(fd, `${JSON.stringify(info, null, 2)}\n`);
    } finally {
      fs.closeSync(fd);
    }
    return { ok: true, path: target, release: () => releaseHostLock(target, info) };
  }
  return { ok: false, holder: readInfo(target) };
}

function releaseHostLock(target: string, info: HostLockInfo): void {
  const current = readInfo(target);
  if (current && current.pid === info.pid && current.bootId === info.bootId) {
    try {
      fs.rmSync(target, { force: true });
    } catch {
      // A stale lock file is harmless; the next start checks pid liveness.
    }
  }
}
