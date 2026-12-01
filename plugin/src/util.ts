/** Small shared helpers: ids, hashing, LAN checks, timestamps, safe JSON. */
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import { BlockList } from 'node:net';

export function randomId(prefix: string): string {
  return `${prefix}_${crypto.randomBytes(12).toString('base64url')}`;
}

export function randomToken(): string {
  return crypto.randomBytes(32).toString('base64url');
}

export function sha256Hex(value: string | Buffer): string {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function timingSafeEqualText(a: string, b: string): boolean {
  const left = Buffer.from(a);
  const right = Buffer.from(b);
  if (left.length !== right.length) return false;
  return crypto.timingSafeEqual(left, right);
}

export function now(): number {
  return Date.now();
}

export function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export function safeJson(value: unknown): string {
  try {
    return JSON.stringify(value) ?? 'null';
  } catch {
    return 'null';
  }
}

/** Parse an IPv4/IPv6 address, including IPv4-mapped IPv6 forms and zones. */
export function normalizeAddress(address: string | undefined): string | null {
  if (!address) return null;
  const clean = address.replace(/^\[|\]$/g, '').split('%')[0]?.toLowerCase() ?? '';
  if (clean.startsWith('::ffff:')) return clean.slice('::ffff:'.length);
  return clean;
}

export function isLoopback(address: string | undefined): boolean {
  const clean = normalizeAddress(address);
  if (!clean) return false;
  return clean === '::1' || clean === 'localhost' || clean.startsWith('127.');
}

/**
 * Networks the gateway accepts by default. 100.64.0.0/10 covers both
 * Tailscale's 100.x addresses and campus/CGNAT ranges; fc00::/7 covers
 * Tailscale's IPv6 ULA and other overlay networks.
 */
export const DEFAULT_ALLOWED_CIDRS = [
  '127.0.0.0/8',
  '10.0.0.0/8',
  '172.16.0.0/12',
  '192.168.0.0/16',
  '169.254.0.0/16',
  '100.64.0.0/10',
  '::1/128',
  'fe80::/10',
  'fc00::/7',
] as const;

const blockListCache = new Map<string, BlockList>();

function buildBlockList(cidrs: readonly string[]): BlockList {
  const key = cidrs.join('|');
  const cached = blockListCache.get(key);
  if (cached) return cached;
  const list = new BlockList();
  for (const cidr of cidrs) {
    const [network, prefixText] = cidr.trim().split('/');
    if (!network) continue;
    const family: 'ipv4' | 'ipv6' = network.includes(':') ? 'ipv6' : 'ipv4';
    const max = family === 'ipv6' ? 128 : 32;
    const prefix = prefixText === undefined ? max : Number(prefixText);
    if (!Number.isInteger(prefix) || prefix < 0 || prefix > max) continue;
    try {
      list.addSubnet(network, prefix, family);
    } catch {
      // Ignore malformed CIDRs; the rest of the list still applies.
    }
  }
  blockListCache.set(key, list);
  return list;
}

/** True when the peer address falls inside one of the allowed CIDRs. */
export function isAllowedAddress(
  address: string | undefined,
  cidrs: readonly string[] = DEFAULT_ALLOWED_CIDRS,
): boolean {
  const clean = normalizeAddress(address);
  if (!clean) return false;
  const family: 'ipv4' | 'ipv6' = clean.includes(':') ? 'ipv6' : 'ipv4';
  try {
    return buildBlockList(cidrs).check(clean, family);
  } catch {
    return false;
  }
}

/** Backwards-compatible alias; now includes 100.64.0.0/10 (CGNAT/Tailscale). */
export function isPrivateAddress(address: string | undefined): boolean {
  return isAllowedAddress(address);
}

function isCgnatV4(address: string): boolean {
  const parts = address.split('.').map((part) => Number(part));
  return parts.length === 4 && parts[0] === 100 && (parts[1] ?? 0) >= 64 && (parts[1] ?? 0) <= 127;
}

function isLanV4(address: string): boolean {
  const parts = address.split('.').map((part) => Number(part));
  if (parts.length !== 4 || parts.some((part) => !Number.isInteger(part))) return false;
  const [a, b] = parts as [number, number, number, number];
  return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 169 && b === 254);
}

function isIpv4(item: os.NetworkInterfaceInfo): boolean {
  const family = String(item.family);
  return family === 'IPv4' || family === '4';
}

export function lanAddresses(): string[] {
  const result: string[] = [];
  try {
    for (const list of Object.values(os.networkInterfaces())) {
      for (const item of list ?? []) {
        if (isIpv4(item) && !item.internal) result.push(item.address);
      }
    }
  } catch {
    // ignore
  }
  return result;
}

export type AdvertisedHostKind = 'lan' | 'overlay' | 'ipv6';

export interface AdvertisedHost {
  address: string;
  kind: AdvertisedHostKind;
}

/**
 * Addresses worth offering to the phone. Public addresses are deliberately not
 * advertised: remote access should go through a private overlay, not open ports.
 */
export function advertiseHosts(): AdvertisedHost[] {
  const hosts: AdvertisedHost[] = [];
  const seen = new Set<string>();
  const push = (address: string, kind: AdvertisedHostKind) => {
    const clean = normalizeAddress(address);
    if (!clean || seen.has(clean)) return;
    seen.add(clean);
    hosts.push({ address: clean, kind });
  };
  try {
    for (const list of Object.values(os.networkInterfaces())) {
      for (const item of list ?? []) {
        if (item.internal) continue;
        const address = normalizeAddress(item.address);
        if (!address) continue;
        if (isIpv4(item)) {
          if (isLanV4(address)) push(address, 'lan');
          else if (isCgnatV4(address)) push(address, 'overlay');
        } else {
          if (address.startsWith('fe80:')) continue;
          if (address.startsWith('fc') || address.startsWith('fd')) push(address, 'overlay');
        }
      }
    }
  } catch {
    // ignore
  }
  const order: Record<AdvertisedHostKind, number> = { lan: 0, overlay: 1, ipv6: 2 };
  hosts.sort((a, b) => order[a.kind] - order[b.kind]);
  return hosts;
}

/** Every non-internal address, used for certificate SANs. */
export function allAddresses(): string[] {
  const result: string[] = [];
  const seen = new Set<string>();
  try {
    for (const list of Object.values(os.networkInterfaces())) {
      for (const item of list ?? []) {
        if (item.internal) continue;
        const address = normalizeAddress(item.address);
        if (!address || seen.has(address)) continue;
        seen.add(address);
        result.push(address);
      }
    }
  } catch {
    // ignore
  }
  return result;
}

export function primaryLanAddress(): string | null {
  const hosts = advertiseHosts();
  return hosts.find((host) => host.kind === 'lan')?.address ?? hosts[0]?.address ?? lanAddresses()[0] ?? null;
}

/** SHA-256 fingerprint of a PEM certificate, formatted like SHA256:AA:BB:... */
export function certificateFingerprint(pem: string): string {
  const certificate = new crypto.X509Certificate(pem);
  const digest = crypto.createHash('sha256').update(certificate.raw).digest('hex').toUpperCase();
  return `SHA256:${digest.match(/.{2}/g)?.join(':') ?? digest}`;
}

export function tailFile(file: string, maxLines = 80): string[] {
  try {
    const raw = fs.readFileSync(file, 'utf8');
    return raw.split(/\r?\n/).filter(Boolean).slice(-maxLines);
  } catch {
    return [];
  }
}

/**
 * Read a Cordis service without a hard `inject` declaration.
 * Direct property access is not enough for services the plugin did not inject;
 * `ctx.reflect.get` is the documented injection-free read path.
 */
export function getService<T = unknown>(ctx: Record<string, any>, name: string): T | undefined {
  try {
    const reflected = ctx.reflect?.get?.(name);
    if (reflected !== undefined) return reflected as T;
  } catch {
    // fall through
  }
  try {
    return ctx[name] as T | undefined;
  } catch {
    return undefined;
  }
}
