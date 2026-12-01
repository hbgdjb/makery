/** Shared wire and host types for the MAKERY Gateway. */

export type Tier = 'viewer' | 'operator' | 'admin' | 'owner';

export const TIER_RANK: Record<Tier, number> = {
  viewer: 1,
  operator: 2,
  admin: 3,
  owner: 4,
};

export interface DeviceRecord {
  deviceId: string;
  label: string;
  /** SHA-256 hex of the bearer token. The token itself is never persisted. */
  tokenHash: string;
  tier: Tier;
  pairedAt: number;
  lastSeen: number;
  revoked?: boolean;
}

export interface PublicDevice {
  deviceId: string;
  label: string;
  tier: Tier;
  pairedAt: number;
  lastSeen: number;
}

export interface PairingCodeState {
  code: string;
  expiresAt: number;
  attempts: number;
}

export interface WireError {
  code: string;
  message: string;
  retryable?: boolean;
  details?: unknown;
}

export interface RequestMessage {
  v: 1;
  id: string;
  method: string;
  params?: unknown;
}

export interface ResponseMessage {
  v: 1;
  id: string;
  ok: boolean;
  result?: unknown;
  error?: WireError;
}

export interface EventMessage {
  v: 1;
  event: string;
  seq: number;
  data: unknown;
}

export interface ControlMessage {
  v: 1;
  type: 'ping' | 'pong' | 'ack';
  ts?: number;
  seq?: number;
  ack?: number;
}

export type ClientMessage = RequestMessage | ControlMessage;

export interface SessionSummaryWire {
  sessionId: string;
  title: string;
  updatedAt: number;
  running: boolean;
  blank: boolean;
  cwd?: string;
  model?: string;
  agentAvailable?: boolean;
}

/** One DSH Workspace projection used by the phone's session grouping. */
export interface WorkspaceSummaryWire {
  workspaceId: string;
  path: string;
  title: string;
  sessionIds: string[];
  createdAt: string;
  updatedAt: string;
}

/** Workspace baseline plus the registry-global pin/archive membership. */
export interface WorkspaceSnapshotWire {
  items: WorkspaceSummaryWire[];
  archivedSessionIds: string[];
  pinnedSessionIds: string[];
}

/** DSH delivery mode: queue waits for the next turn, steer targets the nearest step. */
export type PromptDelivery = 'queue' | 'steer';

export interface SessionPromptAckWire {
  accepted: true;
  /** Client-minted identity persisted on the accepted DSH user message. */
  requestId: string;
  /** Delivery actually used; differs from the request when a fallback happened. */
  delivery: PromptDelivery;
  fallback?: boolean;
}

/** One durable prompt image reference; bytes are read through session.attachment. */
export interface ImageAttachmentWire {
  attachmentId: string;
  mediaType: string;
  bytes: number;
  width: number;
  height: number;
  name?: string;
}

export interface SessionMessageWire {
  id: string;
  role: 'user' | 'assistant';
  text: string;
  ts: number;
  /** Present on human prompts; matches the requestId the phone minted. */
  requestId?: string;
  /** DSH message source kind, kept for diagnostics and synthetic filtering. */
  sourceKind?: string;
  /** Prompt images, in content order; durable across replay and reconnect. */
  images?: ImageAttachmentWire[];
}

export interface SessionToolWire {
  callId: string;
  phase: 'call' | 'result';
  name?: string;
  arguments?: string;
  result?: string;
  isError?: boolean;
  error?: { name?: string; code?: string; reason?: string };
}

export interface SessionTurnWire {
  turn: number;
  phase: 'start' | 'end';
  ts?: number;
  reason?: string;
}

export interface AssistantStreamBaselineWire {
  attemptId: string | null;
  revision: number;
  text: string;
  reasoning: string;
}

export interface SessionAssistantWire {
  sessionId?: string;
  attemptId: string | null;
  revision?: number;
  index: number;
  kind: 'text' | 'reasoning' | 'tool-call';
  phase?: 'start' | 'chunk' | 'end';
  delta: string;
  toolCallId?: string;
  toolName?: string;
  outcome?: unknown;
  baseline?: AssistantStreamBaselineWire;
}

export interface SnapshotItem {
  kind: 'message' | 'tool' | 'turn';
  data: unknown;
}

export interface SessionSnapshotWire {
  sessionId: string;
  header: unknown;
  cursor: number;
  running: boolean;
  items: SnapshotItem[];
}

export interface ApprovalRequestWire {
  approvalId: string;
  sessionId: string;
  toolName: string;
  callId?: string;
  argsPreview?: string;
  reason?: string;
  expiresAt: number;
}

export interface HostLogger {
  info?: (...args: unknown[]) => void;
  warn?: (...args: unknown[]) => void;
  error?: (...args: unknown[]) => void;
  debug?: (...args: unknown[]) => void;
}

/** Minimal structural view of the Cordis host context used by this plugin. */
export interface HostContext {
  logger?: HostLogger;
  effect?: (execute: () => void | (() => void)) => () => void;
  inject?: (deps: string[], callback: (context: HostContext) => void) => void;
  on?: (name: string, listener: (...args: any[]) => any, options?: boolean | { prepend?: boolean; global?: boolean }) => () => boolean;
  [key: string]: any;
}
