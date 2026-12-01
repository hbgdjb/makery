/** dsh-mobile-gateway plugin entry. */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Config, normalizeConfig } from './config.js';
import type { GatewayConfig } from './config.js';
import { DeviceStore } from './devices.js';
import { PairingManager } from './pairing.js';
import { AuditLog } from './audit.js';
import { ensureTls } from './tls.js';
import { Discovery } from './discovery.js';
import { SessionBridge } from './session-bridge.js';
import { PluginBridge } from './plugin-bridge.js';
import { ApprovalBridge } from './approvals.js';
import { QuestionBridge } from './questions.js';
import { FileBridge } from './files.js';
import { TerminalBridge } from './terminal.js';
import { SkillsBridge } from './skills/index.js';
import { CodeGraphBridge } from './codegraph.js';
import { StudyMode } from './study.js';
import { UsageBridge } from './usage-bridge.js';
import { MobileGatewayServer } from './server.js';
import { PairingPanel } from './panel.js';
import { clearLocalConnectError, writeLocalConnect, writeLocalConnectError } from './local.js';
import { acquireHostLock } from './host-lock.js';
import type { HostLockInfo } from './host-lock.js';
import type { HostContext, PairingCodeState } from './types.js';
import { getService, primaryLanAddress } from './util.js';

export { Config };
export const name = 'dsh-mobile-gateway';

/**
 * Session-scoped events are broadcast to every authenticated device, so the
 * payload must say which session it belongs to; otherwise a client following
 * session A cannot tell A's stream from B's.
 */
export function withSessionId(data: unknown, sessionId: string | undefined): unknown {
  if (!sessionId || !data || typeof data !== 'object' || Array.isArray(data)) return data;
  const record = data as Record<string, unknown>;
  if (record.sessionId !== undefined) return data;
  return { ...record, sessionId };
}

function dataDirectory(config: GatewayConfig): string {
  return config.dataDir?.trim() || path.join(os.homedir(), '.dsh', 'mobile-gateway');
}

export function apply(ctx: HostContext, rawConfig?: unknown): (() => void) | void {
  // The bundled Android host writes its console into a pipe owned by the app
  // process. When Android kills the app during a turn, that pipe closes; an
  // unhandled EPIPE on stdout would take the Host down with the app instead of
  // leaving a healthy orphan the next app process can adopt.
  for (const stream of [process.stdout, process.stderr]) {
    stream.on('error', () => {});
  }
  const config = normalizeConfig(rawConfig);
  if (!config.enabled) {
    ctx.logger?.info?.('[dsh-mobile-gateway] disabled');
    return;
  }

  const dataDir = dataDirectory(config);
  const tlsDir = config.tls.dir?.trim() || path.join(dataDir, 'tls');
  const tls = ensureTls(tlsDir);
  const devices = new DeviceStore(dataDir);
  const pairing = new PairingManager(config, () => tls.fingerprint, dataDir);
  const audit = new AuditLog(dataDir, config.audit.enabled, config.audit.content);
  // The Android runtime marks itself so that ownership failures (lock held,
  // port occupied) are fatal: a host that cannot serve must die instead of
  // lingering as a half-alive process the app then adopts by mistake.
  const mobileRuntime = process.env.DSH_MOBILE_RUNTIME === '1';
  if (mobileRuntime) {
    // App death must not take the Host down: the next app process adopts it.
    process.on('SIGHUP', () => {});
  }
  const hostToken = process.env.DSH_MOBILE_HOST_TOKEN?.trim() || '';
  const hostStartedAt = Date.now();
  const log = (level: 'info' | 'warn', message: string, error?: unknown) => {
    const suffix = error instanceof Error ? `: ${error.message}` : error ? `: ${String(error)}` : '';
    if (level === 'warn') ctx.logger?.warn?.(`[dsh-mobile-gateway] ${message}${suffix}`);
    else ctx.logger?.info?.(`[dsh-mobile-gateway] ${message}${suffix}`);
  };

  // The Android app owns the local model route and hands its key to the Host
  // through the launch environment. DSH's managed credentials file outranks
  // that environment, so a value written by an earlier hot switch would
  // shadow the key the app selected. Native marks which refs this launch
  // supplies (or deliberately supplies none); drop the managed duplicates
  // once at startup, before the first prompt can resolve them.
  let credentialsReconciled = false;
  const reconcileManagedCredentials = async (credentials: any) => {
    if (!mobileRuntime || credentialsReconciled) return;
    if (typeof credentials?.resolve !== 'function' || typeof credentials?.unset !== 'function') {
      return;
    }
    credentialsReconciled = true;
    const modelState = process.env.DSH_MOBILE_MODEL_KEY_STATE ?? '';
    const refs: Array<[string, boolean]> = [
      ['DSH_MODEL_API_KEY', modelState === 'env' || modelState === 'none'],
      ['DEEPSEEK_API_KEY', process.env.DSH_MOBILE_SEARCH_KEY_STATE === 'env'],
    ];
    for (const [ref, owned] of refs) {
      if (!owned) continue;
      try {
        const stored = await credentials.resolve(ref);
        if (!stored || stored.source !== 'file') continue;
        await credentials.unset(ref);
        log('info', `启动对账：${ref} 的托管值已让位于本机配置`);
      } catch (error) {
        log('warn', `启动对账失败：${ref}`, error);
      }
    }
  };
  if (mobileRuntime && typeof ctx.inject === 'function') {
    try {
      ctx.inject(['credentials'], (credentialCtx: any) => {
        const credentials = credentialCtx.credentials ?? credentialCtx.get?.('credentials');
        void reconcileManagedCredentials(credentials);
      });
    } catch (error) {
      log('warn', '启动对账未注册', error);
    }
  }

  let server: MobileGatewayServer | null = null;
  const bridge = new SessionBridge(ctx, config, {
    emit: (event, data, sessionId) => server?.broadcast(event, withSessionId(data, sessionId)),
    log,
  });
  const plugins = new PluginBridge(ctx, config, dataDir, {
    emit: (event, data, originDeviceId) =>
      server?.broadcastToOwnersAnd(originDeviceId, event, data),
    log,
  });
  const questions = new QuestionBridge(ctx, {
    emit: (event, data, sessionId) => server?.broadcast(event, withSessionId(data, sessionId)),
    resolveSessionIdForAgent: (agent) => bridge.resolveSessionIdForAgent(agent),
    log,
  });
  const approvals = new ApprovalBridge(ctx, config, {
    hasOperator: () => server?.hasOperator() ?? false,
    broadcast: (event, data) => server?.broadcastToOperators(event, data),
    resolveSessionId: (agent) => bridge.resolveSessionIdForAgent(agent),
    toolInfo: (callId) => bridge.toolInfo(callId),
    log,
  });
  const files = new FileBridge(ctx, config, log);
  const terminal = new TerminalBridge(ctx, config, audit, log);
  const skills = new SkillsBridge(ctx, { log });
  const codegraph = new CodeGraphBridge(log);
  const study = new StudyMode(ctx);
  const usage = new UsageBridge(ctx, config, dataDir, { log });
  server = new MobileGatewayServer({
    ctx,
    config,
    tls,
    devices,
    pairing,
    bridge,
    plugins,
    approvals,
    questions,
    files,
    terminal,
    skills,
    codegraph,
    study,
    usage,
    audit,
    log,
  });

  const discovery = new Discovery(config);
  let lastWebUrl: string | undefined;
  const localWebUrl = (): string | undefined => {
    try {
      const connection = getService<{ authenticatedUrl?: (base: string) => string }>(
        ctx as unknown as Record<string, any>,
        'connection',
      );
      const webServer = getService<{ port?: number }>(ctx as unknown as Record<string, any>, 'webServer');
      if (!connection?.authenticatedUrl || !webServer?.port) return undefined;
      return connection.authenticatedUrl(`http://127.0.0.1:${webServer.port}/`);
    } catch {
      return undefined;
    }
  };
  const publishLocalConnect = (code: PairingCodeState, webUrl?: string) => {
    // Never publish from a host that has not bound its listener: a doomed
    // second host used to overwrite the healthy file with a pairing code only
    // it knew, leaving the app unable to pair with the host still running.
    if (!server?.isListening) return;
    lastWebUrl = webUrl ?? lastWebUrl;
    try {
      writeLocalConnect(dataDir, {
        host: '127.0.0.1',
        port: server?.port ?? config.port,
        path: config.path,
        fingerprint: tls.fingerprint,
        code: code.code,
        expiresAt: code.expiresAt,
        webUrl: lastWebUrl ?? localWebUrl(),
        pid: process.pid,
        bootId: server?.bootId ?? '',
        hostToken,
        startedAt: hostStartedAt,
        ready: true,
      });
      clearLocalConnectError(dataDir);
    } catch (error) {
      log('warn', '写入 local-connect.json 失败', error);
    }
  };
  const panel = new PairingPanel({
    ctx,
    config,
    tls,
    devices,
    pairing,
    audit,
    server: { get port() { return server?.port ?? config.port; }, hasOperator: () => server?.hasOperator() ?? false },
    log: (level, message) => log(level, message),
    onCode: publishLocalConnect,
  });

  const detachHost = bridge.attachHostEvents();

  // The authenticated web URL contains a per-process token and is only
  // available after the connection service is up; refresh local-connect.json
  // then, so the Android app can open the DSH web UI without scraping stdout.
  if (typeof ctx.inject === 'function') {
    try {
      ctx.inject(['connection'], (connectionCtx: any) => {
        try {
          const connection = connectionCtx.connection ?? connectionCtx.get?.('connection');
          const url = connection?.authenticatedUrl?.('http://127.0.0.1:3080/');
          publishLocalConnect(pairing.currentCode() ?? pairing.issueCode(), url);
        } catch {
          // Keep the startup/panel publish as the fallback.
        }
      });
    } catch {
      // Older hosts without inject still get the startup/panel publish.
    }
  }

  const start = () => {
    // One writer per data directory. The Android app starts a host on every
    // cold start; without this check a second host boots DSH, logs EADDRINUSE
    // and can still rewrite state before dying.
    const lock = acquireHostLock(dataDir, {
      pid: process.pid,
      bootId: server!.bootId,
      startedAt: hostStartedAt,
    });
    if (!lock.ok) {
      const holder: HostLockInfo | null = lock.holder;
      log(
        'warn',
        `HOST_ALREADY_RUNNING pid=${holder?.pid ?? '?'} bootId=${holder?.bootId || '?'}`,
      );
      if (mobileRuntime) {
        // Let the app take over (adopt the live host or kill it and retry).
        process.exitCode = 75;
        setTimeout(() => process.exit(75), 100);
      }
      return;
    }
    const releaseLock = lock.release;

    pairing.start();
    approvals.start();
    void server!
      .start()
      .then(() => {
        discovery.start({
          id: tls.fingerprint,
          name: config.name,
          port: server!.port,
          fingerprint: tls.fingerprint,
          path: config.path,
        });
        panel.start();
        publishLocalConnect(pairing.currentCode() ?? pairing.issueCode());
        log(
          'info',
          `ready wss://${primaryLanAddress() ?? config.host}:${server!.port}${config.path} fp=${tls.fingerprint}`,
        );
      })
      .catch((error) => {
        const code = (error as NodeJS.ErrnoException)?.code;
        const kind = code === 'EADDRINUSE' ? 'PORT_IN_USE' : 'BIND_FAILED';
        const message = error instanceof Error ? error.message : String(error);
        try {
          writeLocalConnectError(dataDir, {
            code: kind,
            message,
            host: config.host,
            port: config.port,
            pid: process.pid,
            bootId: server!.bootId,
          });
        } catch {
          // Diagnostics only.
        }
        log('warn', `WSS 服务启动失败（${kind}）：${message}`);
        // A host that never bound the gateway is useless to the app. Exiting
        // lets the app see the failure immediately instead of adopting a
        // process that holds no subscription.
        if (mobileRuntime) {
          process.exitCode = 70;
          setTimeout(() => process.exit(70), 100);
        }
      });
    stopLock = () => {
      releaseLock();
    };
  };
  let stopLock: (() => void) | null = null;

  const stop = () => {
    codegraph.dispose();
    questions.close();
    approvals.stop();
    panel.stop();
    discovery.stop();
    server?.stop();
    detachHost();
    stopLock?.();
    stopLock = null;
    // The listener is gone; a stale ready file would invite the app to adopt
    // a dead pid. (Crash paths keep the file on purpose.)
    try {
      if (server?.isListening === false) {
        fs.rmSync(path.join(dataDir, 'local-connect.json'), { force: true });
      }
    } catch {
      // Ignore.
    }
  };

  if (ctx.effect) {
    return ctx.effect(() => {
      start();
      return stop;
    });
  }

  start();
  return stop;
}
