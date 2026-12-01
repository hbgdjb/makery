/**
 * Loopback pairing panel: QR code, one-time code, device list.
 * Registers same-origin routes on DSH's webServer when available; otherwise
 * starts a standalone 127.0.0.1 server guarded by a per-process token.
 */
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import type { IncomingMessage, ServerResponse } from 'node:http';
import QRCode from 'qrcode';
import type { GatewayConfig } from './config.js';
import type { TlsMaterial } from './tls.js';
import type { DeviceStore } from './devices.js';
import type { PairingManager } from './pairing.js';
import type { AuditLog } from './audit.js';
import type { HostContext, PairingCodeState } from './types.js';
import { advertiseHosts, getService, isLoopback, now, primaryLanAddress, randomToken } from './util.js';

type AnyRecord = Record<string, any>;

export interface PanelDependencies {
  ctx: HostContext;
  config: GatewayConfig;
  tls: TlsMaterial;
  devices: DeviceStore;
  pairing: PairingManager;
  audit: AuditLog;
  server: { port: number; hasOperator: () => boolean };
  log: (level: 'info' | 'warn', message: string) => void;
  onCode?: (code: PairingCodeState) => void;
}

export class PairingPanel {
  private readonly token = randomToken();
  private standalone: http.Server | null = null;
  private disposers: Array<() => void> = [];
  private url: string | null = null;

  constructor(private readonly deps: PanelDependencies) {}

  start(): void {
    const webServer = getService<AnyRecord>(this.deps.ctx as unknown as Record<string, any>, 'webServer');
    if (webServer?.register) {
      try {
        this.registerWebRoutes(webServer);
        return;
      } catch (error) {
        this.deps.log('warn', `DSH 设置面板路由注册失败，使用独立面板: ${String(error)}`);
      }
    }
    // The web server may activate after the gateway; retry once it is available.
    const inject = this.deps.ctx.inject;
    if (typeof inject === 'function') {
      try {
        inject(['webServer'], (context) => {
          const late = getService<AnyRecord>(context as unknown as Record<string, any>, 'webServer');
          if (!late?.register || this.url?.startsWith('/')) return;
          try {
            this.registerWebRoutes(late);
            this.stopStandalone();
            this.writePanelUrl();
          } catch (error) {
            this.deps.log('warn', `延迟注册设置面板失败: ${String(error)}`);
          }
        });
      } catch {
        // fall through to standalone
      }
    }
    this.startStandalone();
  }

  stop(): void {
    for (const dispose of this.disposers) {
      try {
        dispose();
      } catch {
        // ignore
      }
    }
    this.disposers = [];
    this.stopStandalone();
  }

  private stopStandalone(): void {
    try {
      this.standalone?.close();
    } catch {
      // ignore
    }
    this.standalone = null;
  }

  get urlOrNull(): string | null {
    return this.url;
  }

  private writePanelUrl(): void {
    if (!this.url) return;
    try {
      const dir = this.deps.config.dataDir?.trim() || path.join(os.homedir(), '.dsh', 'mobile-gateway');
      fs.mkdirSync(dir, { recursive: true });
      fs.writeFileSync(path.join(dir, 'panel-url.txt'), `${this.url}\n`, { mode: 0o600 });
    } catch {
      // Diagnostics only.
    }
  }

  private registerWebRoutes(webServer: AnyRecord): void {
    const prefix = '/dsh-mobile';
    const register = (routePath: string, handler: (req: IncomingMessage, res: ServerResponse) => void) => {
      const dispose = webServer.register({ kind: 'prefix', path: routePath, handler });
      if (typeof dispose === 'function') this.disposers.push(dispose);
    };
    register(prefix, (req, res) => this.handle(req, res, { requireToken: false }));
    this.url = `${prefix}/`;
    this.writePanelUrl();
  }

  private startStandalone(): void {
    const server = http.createServer((req, res) => this.handle(req, res, { requireToken: true }));
    server.on('error', (error) => this.deps.log('warn', `独立配对面板启动失败: ${String(error)}`));
    server.listen(this.deps.config.panel.port, '127.0.0.1', () => {
      const address = server.address();
      const port = typeof address === 'object' && address ? address.port : this.deps.config.panel.port;
      this.url = `http://127.0.0.1:${port}/?t=${encodeURIComponent(this.token)}`;
      this.writePanelUrl();
      this.deps.log('info', `配对面板: ${this.url}`);
    });
    server.unref?.();
    this.standalone = server;
  }

  private trusted(req: IncomingMessage, requireToken: boolean): boolean {
    if (!isLoopback(req.socket.remoteAddress ?? undefined)) return false;
    const url = new URL(req.url ?? '/', 'http://127.0.0.1');
    if (requireToken && url.searchParams.get('t') !== this.token) return false;
    const host = req.headers.host;
    const origin = req.headers.origin;
    if (origin && host) {
      try {
        if (new URL(origin).host !== host) return false;
      } catch {
        return false;
      }
    }
    return true;
  }

  private handle(req: IncomingMessage, res: ServerResponse, options: { requireToken: boolean }): void {
    if (!this.trusted(req, options.requireToken)) {
      res.writeHead(403, { 'content-type': 'text/plain; charset=utf-8' });
      res.end('forbidden');
      return;
    }
    const url = new URL(req.url ?? '/', 'http://127.0.0.1');
    if (url.pathname === '/' || url.pathname.endsWith('/') || url.pathname === '/dsh-mobile') {
      void this.serveHtml(res, options.requireToken);
      return;
    }
    if (url.pathname.endsWith('/status')) {
      void this.serveStatus(res, url.searchParams.get('host') ?? undefined);
      return;
    }
    if (url.pathname.endsWith('/pairing/refresh') && req.method === 'POST') {
      this.deps.pairing.issueCode();
      void this.serveStatus(res, url.searchParams.get('host') ?? undefined);
      return;
    }
    if (url.pathname.endsWith('/devices/revoke') && req.method === 'POST') {
      void this.readBody(req).then((body) => {
        const deviceId = String((body as AnyRecord)?.deviceId ?? '');
        if (deviceId) this.deps.devices.revoke(deviceId);
        void this.serveStatus(res, url.searchParams.get('host') ?? undefined);
      });
      return;
    }
    if (url.pathname.endsWith('/log')) {
      this.json(res, 200, { lines: this.deps.audit.tail(80) });
      return;
    }
    res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' });
    res.end('not found');
  }

  private async serveStatus(res: ServerResponse, host?: string): Promise<void> {
    this.json(res, 200, await this.statusPayload(host));
  }

  private async statusPayload(hostOverride?: string): Promise<AnyRecord> {
    let code = this.deps.pairing.currentCode();
    if (!code) code = this.deps.pairing.issueCode();
    this.deps.onCode?.(code);
    const hosts = advertiseHosts();
    const configured = this.deps.config.host;
    if (configured && configured !== '0.0.0.0' && configured !== '::' && !hosts.some((host) => host.address === configured)) {
      hosts.push({ address: configured, kind: 'overlay' });
    }
    const preferred =
      (hostOverride && hosts.some((host) => host.address === hostOverride) ? hostOverride : null) ??
      primaryLanAddress() ??
      hosts[0]?.address ??
      '127.0.0.1';
    let qr: { uri: string; svg: string } | null = null;
    try {
      const alt = hosts.map((host) => host.address).filter((address) => address !== preferred);
      const uri = this.deps.pairing.qrPayload({ host: preferred, port: this.deps.server.port, code: code.code, alt });
      const svg = await QRCode.toString(uri, { type: 'svg', margin: 1, width: 320, errorCorrectionLevel: 'M' });
      qr = { uri, svg };
    } catch {
      qr = null;
    }
    return {
      server: {
        name: this.deps.config.name,
        host: preferred,
        hosts,
        port: this.deps.server.port,
        path: this.deps.config.path,
        fingerprint: this.deps.tls.fingerprint,
        panelUrl: this.url,
        onlineDevices: this.deps.server.hasOperator(),
      },
      pairing: { code: code.code, expiresAt: code.expiresAt, ttlMs: this.deps.config.pairing.codeTtlMs },
      qr,
      devices: this.deps.devices.list(),
      audit: this.deps.audit.tail(20),
      ts: now(),
    };
  }

  private async readBody(req: IncomingMessage): Promise<unknown> {
    return new Promise((resolve) => {
      let size = 0;
      const chunks: Buffer[] = [];
      req.on('data', (chunk: Buffer) => {
        size += chunk.length;
        if (size > 65536) {
          resolve(null);
          req.destroy();
          return;
        }
        chunks.push(chunk);
      });
      req.on('end', () => {
        try {
          resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'));
        } catch {
          resolve(null);
        }
      });
      req.on('error', () => resolve(null));
    });
  }

  private json(res: ServerResponse, status: number, body: unknown): void {
    res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' });
    res.end(JSON.stringify(body));
  }

  private async serveHtml(res: ServerResponse, includeToken: boolean): Promise<void> {
    const payload = await this.statusPayload();
    const tokenQuery = includeToken ? `?t=${encodeURIComponent(this.token)}` : '';
    const html = renderPanelHtml(payload, tokenQuery);
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    res.end(html);
  }
}

function escapeHtml(value: unknown): string {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function renderPanelHtml(payload: AnyRecord, tokenQuery: string): string {
  const server = payload.server ?? {};
  const pairing = payload.pairing ?? {};
  const devices = Array.isArray(payload.devices) ? payload.devices : [];
  const hosts = Array.isArray(server.hosts) ? server.hosts : [];
  const qrSvg = payload.qr?.svg ?? '';
  const tokenParam = tokenQuery ? `&${tokenQuery.slice(1)}` : '';
  const hostLabel = (kind: unknown) =>
    kind === 'lan' ? '局域网' : kind === 'overlay' ? '组网 / 100.64' : 'IPv6';
  const hostsHtml = hosts.length
    ? `<div class="hosts">${hosts
        .map(
          (host: AnyRecord) =>
            `<a class="host${host.address === server.host ? ' on' : ''}" href="?host=${encodeURIComponent(
              host.address,
            )}${tokenParam}"><span>${escapeHtml(hostLabel(host.kind))}</span><code>${escapeHtml(
              host.address,
            )}</code></a>`,
        )
        .join('')}</div>`
    : '';
  const devicesHtml = devices.length
    ? devices
        .map(
          (device: AnyRecord) =>
            `<div class="device"><div><strong>${escapeHtml(device.label)}</strong><span>${escapeHtml(
              device.tier,
            )} · ${new Date(device.lastSeen || 0).toLocaleString()}</span></div><code>${escapeHtml(
              device.deviceId,
            )}</code></div>`,
        )
        .join('')
    : '<p class="muted">还没有配对设备。</p>';
  return `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>DSH 手机远控 · 配对</title>
<style>
:root{color-scheme:dark;--bg:#0d1117;--panel:#161b22;--line:#30363d;--text:#e6edf3;--muted:#8b949e;--brand:#4d6bfe}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:14px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;display:flex;justify-content:center;padding:32px 16px}
.wrap{width:min(760px,100%)}h1{font-size:20px;margin:0 0 6px}.sub{color:var(--muted);margin:0 0 20px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:14px;padding:18px;margin-bottom:14px}
.row{display:flex;gap:16px;flex-wrap:wrap;align-items:center}.qr{background:#fff;border-radius:10px;padding:8px;width:300px;height:300px;display:flex;align-items:center;justify-content:center}.qr svg{width:100%;height:100%}
.code{font:700 40px/1.2 ui-monospace,Consolas,monospace;letter-spacing:.28em;color:#fff;margin:8px 0}.muted{color:var(--muted)}.kv{display:grid;grid-template-columns:110px 1fr;gap:6px 12px;font-size:13px}
button{background:var(--brand);border:0;color:#fff;border-radius:8px;padding:8px 14px;font:inherit;cursor:pointer}
.device{display:flex;justify-content:space-between;gap:12px;border-top:1px solid var(--line);padding:10px 0}.device:first-child{border-top:0}.device span{display:block;color:var(--muted);font-size:12px}.device code{color:var(--muted);font-size:12px}
.hosts{display:flex;flex-direction:column;gap:6px;margin-top:12px}.host{display:flex;justify-content:space-between;gap:12px;border:1px solid var(--line);border-radius:8px;padding:7px 10px;color:var(--text);text-decoration:none}.host.on{border-color:var(--brand)}.host span{color:var(--muted);font-size:12px}.host code{font-size:12px}
</style></head><body><div class="wrap">
<h1>DSH 手机远控 · 配对</h1><p class="sub">手机与电脑在同一局域网，或两端都接入同一组网（Tailscale / WireGuard）。扫码后由手机校验证书指纹并自动填入配对码。</p>
<div class="card"><div class="row">
<div class="qr">${qrSvg || '<span class="muted">二维码生成失败，请手动输入</span>'}</div>
<div><div class="muted">一次性配对码</div><div class="code">${escapeHtml(pairing.code ?? '------')}</div>
<div class="muted">${pairing.expiresAt ? `有效期至 ${new Date(pairing.expiresAt).toLocaleTimeString()}` : ''}</div>
<p><button onclick="refresh()">刷新配对码</button></p></div>
</div>
<div class="muted" style="margin-top:12px">连接地址（选择后二维码会更新；手机端会同时保存为备用地址）</div>
${hostsHtml}
</div>
<div class="card"><div class="kv">
<div class="muted">监听</div><div>wss://${escapeHtml(server.host)}:${escapeHtml(server.port)}${escapeHtml(server.path)}</div>
<div class="muted">证书指纹</div><div><code>${escapeHtml(server.fingerprint)}</code></div>
<div class="muted">在线设备</div><div>${escapeHtml(server.onlineDevices ? '有' : '无')}</div>
<div class="muted">设备数</div><div>${devices.length}</div>
</div></div>
<div class="card"><h1 style="font-size:16px">已配对设备</h1>${devicesHtml}</div>
<p class="muted">局域网直连 · 组网覆盖（Tailscale / WireGuard）· TLS 1.3 · 证书指纹固定 · 不开放公网端口</p>
</div>
<script>
const q = new URLSearchParams(location.search); const t = q.get('t') || '';
async function refresh(){ const r = await fetch('pairing/refresh'+location.search,{method:'POST'}); if(r.ok) location.reload(); }
setTimeout(()=>{ if(location.search.includes('t=')) location.reload(); }, 30000);
</script></body></html>`;
}
