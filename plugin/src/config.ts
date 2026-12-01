/** Gateway configuration and a small Standard-Schema validator (no runtime deps). */
import type { Tier } from './types.js';
import { DEFAULT_ALLOWED_CIDRS } from './util.js';

export interface GatewayConfig {
  enabled: boolean;
  name: string;
  host: string;
  port: number;
  path: string;
  dataDir: string;
  panel: {
    enabled: boolean;
    port: number;
  };
  tls: {
    enabled: boolean;
    dir: string;
  };
  discovery: {
    enabled: boolean;
    serviceType: string;
    intervalMs: number;
  };
  pairing: {
    codeTtlMs: number;
    maxAttempts: number;
    defaultTier: Tier;
  };
  security: {
    allowNonLan: boolean;
    allowedCidrs: string[];
    maxConnections: number;
    maxFrameBytes: number;
    requestTimeoutMs: number;
    approvalTimeoutMs: number;
    rateLimitPerMin: number;
    connectLimitPerMin: number;
    resumeMaxEvents: number;
  };
  audit: {
    enabled: boolean;
    content: boolean;
  };
  features: {
    terminal: boolean;
    files: boolean;
    notifications: boolean;
  };
  terminal: {
    allowedCommands: string;
  };
  limits: {
    maxUploadBytes: number;
  };
}

type Node =
  | { type: 'string'; default: string }
  | { type: 'boolean'; default: boolean }
  | { type: 'integer'; default: number; minimum?: number; maximum?: number }
  | { type: 'enum'; default: string; values: readonly string[] }
  | { type: 'stringArray'; default: readonly string[] }
  | { type: 'object'; properties: Record<string, Node> };

const SCHEMA: Record<string, Node> = {
  enabled: { type: 'boolean', default: true },
  name: { type: 'string', default: 'MAKERY Gateway' },
  host: { type: 'string', default: '0.0.0.0' },
  port: { type: 'integer', default: 9450, minimum: 1, maximum: 65535 },
  path: { type: 'string', default: '/mobile' },
  dataDir: { type: 'string', default: '' },
  panel: {
    type: 'object',
    properties: {
      enabled: { type: 'boolean', default: true },
      port: { type: 'integer', default: 9451, minimum: 1, maximum: 65535 },
    },
  },
  tls: {
    type: 'object',
    properties: {
      enabled: { type: 'boolean', default: true },
      dir: { type: 'string', default: '' },
    },
  },
  discovery: {
    type: 'object',
    properties: {
      enabled: { type: 'boolean', default: true },
      serviceType: { type: 'string', default: 'dsh-mobile' },
      intervalMs: { type: 'integer', default: 3000, minimum: 500 },
    },
  },
  pairing: {
    type: 'object',
    properties: {
      codeTtlMs: { type: 'integer', default: 600000, minimum: 1000 },
      maxAttempts: { type: 'integer', default: 3, minimum: 1 },
      defaultTier: { type: 'enum', default: 'operator', values: ['viewer', 'operator', 'admin', 'owner'] },
    },
  },
  security: {
    type: 'object',
    properties: {
      allowNonLan: { type: 'boolean', default: false },
      allowedCidrs: { type: 'stringArray', default: DEFAULT_ALLOWED_CIDRS },
      maxConnections: { type: 'integer', default: 8, minimum: 1 },
      // Skill import accepts a 2 MB package; base64 plus JSON envelope needs
      // roughly 3 MB, so the previous 1 MB frame cap rejected valid installs.
      maxFrameBytes: { type: 'integer', default: 4194304, minimum: 1024 },
      requestTimeoutMs: { type: 'integer', default: 30000, minimum: 1000 },
       // web_fetch has a 30s tool budget; resolve the phone approval first so
      // timeout becomes a clean rejection instead of a tool-call timeout.
      approvalTimeoutMs: { type: 'integer', default: 25000, minimum: 1000 },
      rateLimitPerMin: { type: 'integer', default: 600, minimum: 1 },
      connectLimitPerMin: { type: 'integer', default: 30, minimum: 1 },
      resumeMaxEvents: { type: 'integer', default: 500, minimum: 0 },
    },
  },
  audit: {
    type: 'object',
    properties: {
      enabled: { type: 'boolean', default: true },
      content: { type: 'boolean', default: false },
    },
  },
  features: {
    type: 'object',
    properties: {
      terminal: { type: 'boolean', default: false },
      files: { type: 'boolean', default: true },
      notifications: { type: 'boolean', default: true },
    },
  },
  terminal: {
    type: 'object',
    properties: {
      allowedCommands: {
        type: 'string',
        default: 'ls,dir,pwd,cd,cat,type,more,head,tail,echo,git,node,npm,pnpm,python,python3,whoami,Get-ChildItem,Get-Content',
      },
    },
  },
  limits: {
    type: 'object',
    properties: {
      maxUploadBytes: { type: 'integer', default: 33554432, minimum: 1024 },
    },
  },
};

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function validateNode(properties: Record<string, Node>, value: unknown, path: string[], issues: string[], out: Record<string, unknown>): void {
  const source = isObject(value) ? value : {};
  for (const [key, node] of Object.entries(properties)) {
    const current = source[key];
    const keyPath = [...path, key];
    if (node.type === 'object') {
      const child: Record<string, unknown> = {};
      validateNode(node.properties, current, keyPath, issues, child);
      out[key] = child;
      continue;
    }
    if (current === undefined) {
      out[key] = node.type === 'stringArray' ? [...node.default] : node.default;
      continue;
    }
    if (node.type === 'stringArray') {
      if (!Array.isArray(current) || current.some((item) => typeof item !== 'string')) {
        issues.push(`${keyPath.join('.')}: expected an array of strings`);
        continue;
      }
      out[key] = current.map((item) => item.trim()).filter(Boolean);
      continue;
    }
    if (node.type === 'enum') {
      if (typeof current !== 'string' || !node.values.includes(current)) {
        issues.push(`${keyPath.join('.')}: expected one of ${node.values.join(' | ')}`);
        continue;
      }
      out[key] = current;
      continue;
    }
    if (node.type === 'string') {
      if (typeof current !== 'string') {
        issues.push(`${keyPath.join('.')}: expected string`);
        continue;
      }
      out[key] = current;
      continue;
    }
    if (node.type === 'boolean') {
      if (typeof current !== 'boolean') {
        issues.push(`${keyPath.join('.')}: expected boolean`);
        continue;
      }
      out[key] = current;
      continue;
    }
    if (typeof current !== 'number' || !Number.isInteger(current)) {
      issues.push(`${keyPath.join('.')}: expected integer`);
      continue;
    }
    if (node.minimum !== undefined && current < node.minimum) {
      issues.push(`${keyPath.join('.')}: must be >= ${node.minimum}`);
      continue;
    }
    if (node.maximum !== undefined && current > node.maximum) {
      issues.push(`${keyPath.join('.')}: must be <= ${node.maximum}`);
      continue;
    }
    out[key] = current;
  }
}

/** Standard Schema v1 object exported as `Config` from the plugin entry. */
export const Config = {
  '~standard': {
    version: 1 as const,
    vendor: 'dsh-mobile-gateway',
    validate(raw: unknown) {
      const issues: string[] = [];
      const value: Record<string, unknown> = {};
      validateNode(SCHEMA, raw ?? {}, [], issues, value);
      if (issues.length) return { issues: issues.map((message) => ({ message })) };
      return { value: value as unknown as GatewayConfig };
    },
  },
  schema: SCHEMA,
};

/** Fill defaults for callers that construct configs directly (tests, tools). */
export function normalizeConfig(raw: unknown): GatewayConfig {
  const result = Config['~standard'].validate(raw);
  if ('issues' in result && result.issues) {
    const message = result.issues.map((issue) => issue.message).join('; ');
    throw new Error(`Invalid dsh-mobile-gateway config: ${message}`);
  }
  return result.value as GatewayConfig;
}
