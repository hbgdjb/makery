/**
 * CodeGraph index operations for the mobile gateway.
 *
 * The MCP server is started by DSH itself (see the runtime's
 * `codegraph-mcp.yml` overlay). This bridge only owns the slower one-shot
 * commands: status probes and init/sync/rebuild jobs. It reuses the Host's
 * Node binary (`process.execPath`, `libnode.so` on Android) so CodeGraph's
 * JS/WASM payload runs without the official platform bundle's own Node.
 */
import { spawn, type ChildProcessByStdio } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import type { Readable } from 'node:stream';
import { randomId } from './util.js';
import { RpcError } from './protocol.js';

const CODEGRAPH_VERSION = '1.6.3';
const MAX_LOG_LINES = 200;
const STATUS_TIMEOUT_MS = 20_000;
const KILL_GRACE_MS = 3_000;
const NODE_FLAGS = [
  '--liftoff-only',
  '--disable-warning=ExperimentalWarning',
  '--max-semi-space-size=16',
];
const ANSI = /\u001b\[[0-9;?]*[A-Za-z]/g;

export type CodeGraphOperationKind = 'init' | 'sync' | 'rebuild';
export type CodeGraphOperationState = 'running' | 'succeeded' | 'failed' | 'cancelled';

export interface CodeGraphOperation {
  id: string;
  workspace: string;
  kind: CodeGraphOperationKind;
  state: CodeGraphOperationState;
  phase: string;
  message: string;
  log: string[];
  startedAt: number;
  finishedAt?: number;
  exitCode?: number;
  cancelled?: boolean;
}

type Log = (level: 'info' | 'warn', message: string, error?: unknown) => void;

function stripAnsi(value: string): string {
  return value.replace(ANSI, '');
}

function directorySize(dir: string): number {
  let total = 0;
  const walk = (current: string): void => {
    let entries: fs.Dirent[];
    try {
      entries = fs.readdirSync(current, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      const full = path.join(current, entry.name);
      try {
        if (entry.isDirectory()) walk(full);
        else if (entry.isFile()) total += fs.statSync(full).size;
      } catch {
        // A concurrent index write can remove a file mid-walk.
      }
    }
  };
  walk(dir);
  return total;
}

export class CodeGraphBridge {
  private readonly enabled: boolean;
  private readonly dir: string;
  private readonly entry: string;
  private readonly home: string;
  private operation: CodeGraphOperation | null = null;
  private child: ChildProcessByStdio<null, Readable, Readable> | null = null;
  private killTimer: NodeJS.Timeout | null = null;

  constructor(private readonly log: Log) {
    const configuredDir = process.env.DSH_CODEGRAPH_DIR?.trim() || '';
    this.dir = configuredDir;
    this.entry =
      process.env.DSH_CODEGRAPH_ENTRY?.trim() ||
      (configuredDir ? path.join(configuredDir, 'lib/dist/bin/codegraph.js') : '');
    this.home =
      process.env.DSH_CODEGRAPH_HOME?.trim() ||
      (configuredDir ? path.join(path.dirname(configuredDir), 'codegraph-home') : '');
    this.enabled = process.env.DSH_CODEGRAPH_ENABLED === '1';
  }

  info(): Record<string, unknown> {
    const installed = Boolean(this.entry) && fs.existsSync(this.entry);
    return {
      enabled: this.enabled,
      installed,
      version: CODEGRAPH_VERSION,
      componentBytes: this.dir ? directorySize(this.dir) : 0,
      entry: this.entry,
      operation: this.operation,
    };
  }

  async status(workspaceValue: unknown): Promise<Record<string, unknown>> {
    const workspace = this.requireWorkspace(workspaceValue);
    this.requireInstalled();
    const codegraphDir = path.join(workspace, '.codegraph');
    if (!fs.existsSync(codegraphDir)) {
      return {
        workspace,
        initialized: false,
        version: CODEGRAPH_VERSION,
        fileCount: 0,
        nodeCount: 0,
        edgeCount: 0,
        dbSizeBytes: 0,
      };
    }
    const result = await this.runCli(['status', workspace, '--json'], STATUS_TIMEOUT_MS);
    if (result.code !== 0) {
      throw new RpcError('CODEGRAPH_STATUS_FAILED', '读取代码图谱状态失败', {
        details: { exitCode: result.code, log: result.lines.slice(-20) },
      });
    }
    const jsonLine = [...result.lines].reverse().find((line) => line.trim().startsWith('{'));
    if (!jsonLine) {
      throw new RpcError('CODEGRAPH_STATUS_FAILED', '代码图谱返回了无法解析的状态', {
        details: { log: result.lines.slice(-20) },
      });
    }
    let parsed: unknown;
    try {
      parsed = JSON.parse(jsonLine);
    } catch (error) {
      throw new RpcError('CODEGRAPH_STATUS_FAILED', '代码图谱状态 JSON 损坏', {
        details: { log: result.lines.slice(-20) },
      });
    }
    return {
      workspace,
      initialized: true,
      ...(parsed as Record<string, unknown>),
    };
  }

  start(workspaceValue: unknown, kindValue: unknown): { operation: CodeGraphOperation } {
    const workspace = this.requireWorkspace(workspaceValue);
    this.requireInstalled();
    const kind = this.requireKind(kindValue);
    if (this.operation?.state === 'running') {
      throw new RpcError('CODEGRAPH_BUSY', '已有代码图谱任务在运行', {
        details: { operationId: this.operation.id },
      });
    }
    const initialized = fs.existsSync(path.join(workspace, '.codegraph'));
    if (kind !== 'init' && !initialized) {
      throw new RpcError('CODEGRAPH_NOT_INITIALIZED', '该工作区还没有代码图谱索引');
    }
    if (kind === 'init' && initialized) {
      throw new RpcError('CODEGRAPH_ALREADY_INITIALIZED', '该工作区已有代码图谱索引');
    }
    if (!fs.existsSync(this.home)) fs.mkdirSync(this.home, { recursive: true });

    const args =
      kind === 'init'
        ? ['init', workspace, '--yes', '--local-only']
        : kind === 'sync'
          ? ['sync', workspace]
          : ['index', workspace];
    const operation: CodeGraphOperation = {
      id: randomId('cg'),
      workspace,
      kind,
      state: 'running',
      phase: 'starting',
      message: '准备代码图谱',
      log: [],
      startedAt: Date.now(),
    };
    this.operation = operation;
    const child = spawn(process.execPath, [...NODE_FLAGS, this.entry, ...args], {
      cwd: this.home,
      env: this.childEnv(),
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    this.child = child;
    let pending = '';
    const consume = (chunk: Buffer): void => {
      pending += chunk.toString('utf8');
      const lines = pending.split(/\r?\n/);
      pending = lines.pop() ?? '';
      for (const raw of lines) {
        const line = stripAnsi(raw).trimEnd();
        if (!line.trim()) continue;
        this.appendLine(operation, line);
      }
    };
    child.stdout.on('data', consume);
    child.stderr.on('data', consume);
    const finish = (state: CodeGraphOperationState, exitCode?: number): void => {
      if (this.killTimer) {
        clearTimeout(this.killTimer);
        this.killTimer = null;
      }
      if (this.child === child) this.child = null;
      operation.state = state;
      operation.exitCode = exitCode;
      operation.finishedAt = Date.now();
      if (state === 'succeeded') operation.phase = 'done';
      if (state === 'cancelled') operation.message = '已取消';
      if (state === 'failed') {
        operation.message = operation.message || `代码图谱任务失败（退出码 ${exitCode ?? '?'}）`;
      }
      this.log(state === 'failed' ? 'warn' : 'info', `codegraph ${kind} ${state}: ${workspace}`);
    };
    child.on('error', (error) => {
      operation.message = error.message;
      this.appendLine(operation, `spawn error: ${error.message}`);
      finish('failed');
    });
    child.on('close', (code) => {
      if (operation.cancelled) finish('cancelled', code ?? undefined);
      else finish(code === 0 ? 'succeeded' : 'failed', code ?? undefined);
    });
    return { operation };
  }

  getOperation(idValue?: unknown): CodeGraphOperation | null {
    if (!this.operation) return null;
    const id = typeof idValue === 'string' ? idValue.trim() : '';
    if (id && id !== this.operation.id) {
      throw new RpcError('CODEGRAPH_OPERATION_NOT_FOUND', '找不到该代码图谱任务');
    }
    return this.operation;
  }

  cancel(idValue?: unknown): { cancelled: boolean; operation: CodeGraphOperation | null } {
    const operation = this.getOperation(idValue);
    if (!operation || operation.state !== 'running' || !this.child) {
      return { cancelled: false, operation };
    }
    operation.cancelled = true;
    operation.phase = 'cancelling';
    operation.message = '正在取消';
    const child = this.child;
    try {
      child.kill('SIGTERM');
    } catch {
      // The process may have exited between the state check and the signal.
    }
    this.killTimer = setTimeout(() => {
      try {
        child.kill('SIGKILL');
      } catch {
        // Already gone.
      }
    }, KILL_GRACE_MS);
    this.killTimer.unref?.();
    return { cancelled: true, operation };
  }

  deleteIndex(workspaceValue: unknown): { deleted: boolean; workspace: string } {
    const workspace = this.requireWorkspace(workspaceValue);
    if (this.operation?.state === 'running' && this.operation.workspace === workspace) {
      throw new RpcError('CODEGRAPH_BUSY', '该工作区正在建立索引，请先取消');
    }
    const codegraphDir = path.join(workspace, '.codegraph');
    let stat: fs.Stats | null = null;
    try {
      stat = fs.lstatSync(codegraphDir);
    } catch {
      return { deleted: false, workspace };
    }
    if (stat.isSymbolicLink()) {
      fs.unlinkSync(codegraphDir);
    } else if (stat.isDirectory()) {
      fs.rmSync(codegraphDir, { recursive: true, force: true });
    } else {
      fs.unlinkSync(codegraphDir);
    }
    return { deleted: true, workspace };
  }

  dispose(): void {
    if (this.child) {
      try {
        this.child.kill('SIGTERM');
      } catch {
        // Best effort on Host shutdown.
      }
    }
  }

  private appendLine(operation: CodeGraphOperation, line: string): void {
    operation.log.push(line);
    if (operation.log.length > MAX_LOG_LINES) {
      operation.log.splice(0, operation.log.length - MAX_LOG_LINES);
    }
    const phase = this.phaseFor(line);
    if (phase) operation.phase = phase;
    if (!line.startsWith('│') && !line.startsWith('●') && !line.startsWith('◆')) {
      operation.message = line.slice(0, 160);
    }
  }

  private phaseFor(line: string): string | null {
    if (/Scanning files/i.test(line)) return 'scanning';
    if (/Parsing code/i.test(line)) return 'parsing';
    if (/Resolving refs/i.test(line)) return 'resolving';
    if (/Linking dynamic dispatch/i.test(line)) return 'linking';
    if (/Indexed \d+|Synced \d+|Modified:/i.test(line)) return 'writing';
    if (/Done/i.test(line)) return 'done';
    return null;
  }

  private requireInstalled(): void {
    if (!this.enabled) {
      throw new RpcError('CODEGRAPH_DISABLED', '代码图谱未启用');
    }
    if (!this.entry || !fs.existsSync(this.entry)) {
      throw new RpcError('CODEGRAPH_NOT_INSTALLED', '代码图谱组件尚未安装');
    }
  }

  private requireKind(value: unknown): CodeGraphOperationKind {
    if (value === 'init' || value === 'sync' || value === 'rebuild') return value;
    throw new RpcError('BAD_REQUEST', 'kind 必须是 init、sync 或 rebuild');
  }

  private requireWorkspace(value: unknown): string {
    if (typeof value !== 'string' || !value.trim()) {
      throw new RpcError('BAD_REQUEST', '缺少工作区路径');
    }
    if (value.includes('\0')) {
      throw new RpcError('CODEGRAPH_INVALID_WORKSPACE', '工作区路径不合法');
    }
    let resolved: string;
    try {
      resolved = fs.realpathSync(path.resolve(value));
      if (!fs.statSync(resolved).isDirectory()) throw new Error('not a directory');
    } catch {
      throw new RpcError('CODEGRAPH_INVALID_WORKSPACE', '工作区目录不存在或不可访问', {
        details: { workspace: value },
      });
    }
    if (path.parse(resolved).root === resolved || resolved === os.homedir()) {
      throw new RpcError('CODEGRAPH_INVALID_WORKSPACE', '不能把存储根目录或用户主目录作为工作区');
    }
    if (!this.workspaceAllowed(resolved)) {
      throw new RpcError('CODEGRAPH_INVALID_WORKSPACE', '只能为 App 工作区或共享存储子目录建立代码图谱', {
        details: { workspace: resolved },
      });
    }
    return resolved;
  }

  private workspaceAllowed(workspace: string): boolean {
    // Desktop/dev gateway tests run with ordinary temp directories.
    if (process.platform !== 'android' && !this.dir.startsWith('/data/')) return true;
    if (this.dir) {
      const filesRoot = path.resolve(this.dir, '..', '..');
      if (workspace.startsWith(filesRoot + path.sep)) return true;
    }
    const normalized = workspace.split(path.sep).filter(Boolean);
    if (normalized[0] !== 'storage') return false;
    if (normalized[1] === 'emulated') return normalized.length >= 4;
    return normalized.length >= 3;
  }

  private childEnv(): NodeJS.ProcessEnv {
    const env: NodeJS.ProcessEnv = {};
    for (const [key, value] of Object.entries(process.env)) {
      if (/(KEY|PASSWORD|SECRET|TOKEN)/i.test(key)) continue;
      env[key] = value;
    }
    if (!env.HOME && this.home) env.HOME = this.home;
    if (!env.TMPDIR) {
      const tmp = path.join(this.home, 'tmp');
      try {
        fs.mkdirSync(tmp, { recursive: true });
      } catch {
        // Status/index output is still useful without a private tmp dir.
      }
      env.TMPDIR = tmp;
    }
    env.CODEGRAPH_TELEMETRY = '0';
    env.CODEGRAPH_NO_UPDATE_CHECK = '1';
    env.DO_NOT_TRACK = '1';
    env.CODEGRAPH_KERNEL = '0';
    env.CODEGRAPH_NO_DAEMON = '1';
    env.CODEGRAPH_QUERY_POOL_SIZE = '0';
    env.CODEGRAPH_PARSE_WORKERS = '2';
    env.CODEGRAPH_PARSE_TIMEOUT_MS = '30000';
    return env;
  }

  private runCli(
    args: string[],
    timeoutMs: number,
  ): Promise<{ code: number | null; lines: string[] }> {
    return new Promise((resolve) => {
      const child = spawn(process.execPath, [...NODE_FLAGS, this.entry, ...args], {
        cwd: this.home,
        env: this.childEnv(),
        stdio: ['ignore', 'pipe', 'pipe'],
      });
      const lines: string[] = [];
      let pending = '';
      const consume = (chunk: Buffer): void => {
        pending += chunk.toString('utf8');
        const split = pending.split(/\r?\n/);
        pending = split.pop() ?? '';
        for (const raw of split) {
          const line = stripAnsi(raw).trimEnd();
          if (line.trim()) {
            lines.push(line);
            if (lines.length > MAX_LOG_LINES) lines.shift();
          }
        }
      };
      child.stdout.on('data', consume);
      child.stderr.on('data', consume);
      const timer = setTimeout(() => {
        try {
          child.kill('SIGKILL');
        } catch {
          // Already gone.
        }
        resolve({ code: null, lines: [...lines, 'timeout'] });
      }, timeoutMs);
      timer.unref?.();
      child.on('error', (error) => {
        clearTimeout(timer);
        resolve({ code: null, lines: [...lines, error.message] });
      });
      child.on('close', (code) => {
        clearTimeout(timer);
        if (pending.trim()) lines.push(stripAnsi(pending).trimEnd());
        resolve({ code, lines });
      });
    });
  }
}
