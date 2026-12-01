/** Persistent paired-device registry with hashed bearer tokens. */
import fs from 'node:fs';
import path from 'node:path';
import type { DeviceRecord, PublicDevice, Tier } from './types.js';
import { now, randomId, randomToken, sha256Hex, timingSafeEqualText } from './util.js';

export interface PairResult {
  device: PublicDevice;
  token: string;
}

export class DeviceStore {
  private readonly file: string;
  private readonly records = new Map<string, DeviceRecord>();

  constructor(dataDir: string) {
    fs.mkdirSync(dataDir, { recursive: true });
    this.file = path.join(dataDir, 'devices.json');
    this.load();
  }

  private load(): void {
    try {
      if (!fs.existsSync(this.file)) return;
      const parsed = JSON.parse(fs.readFileSync(this.file, 'utf8')) as DeviceRecord[];
      for (const record of parsed) {
        if (record?.deviceId && record.tokenHash) this.records.set(record.deviceId, record);
      }
    } catch {
      // A corrupt registry must not prevent the gateway from starting.
    }
  }

  private save(): void {
    const temp = `${this.file}.tmp`;
    fs.writeFileSync(temp, JSON.stringify([...this.records.values()], null, 2), { mode: 0o600 });
    fs.renameSync(temp, this.file);
  }

  list(): PublicDevice[] {
    return [...this.records.values()]
      .filter((record) => !record.revoked)
      .map(({ tokenHash: _tokenHash, revoked: _revoked, ...rest }) => rest);
  }

  get(deviceId: string): DeviceRecord | undefined {
    return this.records.get(deviceId);
  }

  tierOf(deviceId: string): Tier | null {
    const record = this.records.get(deviceId);
    return record && !record.revoked ? record.tier : null;
  }

  pair(label: string, tier: Tier): PairResult {
    const token = randomToken();
    const record: DeviceRecord = {
      deviceId: randomId('dev'),
      label: label?.trim() || 'Android phone',
      tokenHash: sha256Hex(token),
      tier,
      pairedAt: now(),
      lastSeen: now(),
    };
    this.records.set(record.deviceId, record);
    this.save();
    return {
      device: {
        deviceId: record.deviceId,
        label: record.label,
        tier: record.tier,
        pairedAt: record.pairedAt,
        lastSeen: record.lastSeen,
      },
      token,
    };
  }

  authenticate(deviceId: string, token: string): DeviceRecord | null {
    const record = this.records.get(deviceId);
    if (!record || record.revoked) return null;
    if (!token || !timingSafeEqualText(record.tokenHash, sha256Hex(token))) return null;
    record.lastSeen = now();
    this.save();
    return record;
  }

  touch(deviceId: string): void {
    const record = this.records.get(deviceId);
    if (!record) return;
    record.lastSeen = now();
    this.save();
  }

  revoke(deviceId: string): boolean {
    const record = this.records.get(deviceId);
    if (!record) return false;
    record.revoked = true;
    this.save();
    return true;
  }

  count(): number {
    return this.list().length;
  }
}
