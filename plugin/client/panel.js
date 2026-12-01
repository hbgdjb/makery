// DSH settings panel: 手机远控 (Mobile Gateway).
// Loaded by the DSH web client module loader; data comes from the same-origin
// /dsh-mobile/* routes registered by the gateway plugin.
window.__ModuleLoader__.load({
  id: '@local/dsh-mobile-gateway',
  factory(require) {
    const React = require('react');
    const h = React.createElement;
    const API = '/dsh-mobile';

    const card = {
      background: 'var(--dsw-alias-bg-layer-1, #161b22)',
      border: '1px solid var(--dsw-alias-border-l1, #30363d)',
      borderRadius: 10,
      padding: '16px',
    };
    const muted = { color: 'var(--dsw-alias-label-secondary, #8b949e)', fontSize: 12, lineHeight: '18px' };
    const title = { color: 'var(--dsw-alias-label-primary, #e6edf3)', fontSize: 13, fontWeight: 600, margin: '0 0 8px' };
    const button = {
      borderRadius: 6,
      padding: '6px 12px',
      fontSize: 13,
      cursor: 'pointer',
      fontFamily: 'inherit',
      border: '1px solid var(--dsw-alias-border-l2, #30363d)',
      background: 'transparent',
      color: 'var(--dsw-alias-label-primary, #e6edf3)',
    };

    async function api(path, options) {
      const response = await fetch(API + path, {
        method: options?.method || 'GET',
        headers: options?.body ? { 'content-type': 'application/json' } : undefined,
        body: options?.body ? JSON.stringify(options.body) : undefined,
      });
      const payload = await response.json().catch(() => null);
      if (!response.ok) throw new Error(payload?.error?.message || `HTTP ${response.status}`);
      return payload;
    }

    function Panel() {
      const [data, setData] = React.useState(null);
      const [error, setError] = React.useState(null);
      const [now, setNow] = React.useState(Date.now());

      const load = React.useCallback(async () => {
        try {
          setData(await api('/status'));
          setError(null);
        } catch (e) {
          setError(String(e?.message || e));
        }
      }, []);

      React.useEffect(() => {
        load();
        const timer = setInterval(load, 4000);
        const tick = setInterval(() => setNow(Date.now()), 1000);
        return () => {
          clearInterval(timer);
          clearInterval(tick);
        };
      }, [load]);

      const refresh = async () => {
        try {
          setData(await api('/pairing/refresh', { method: 'POST' }));
        } catch (e) {
          setError(String(e?.message || e));
        }
      };

      const revoke = async (deviceId) => {
        if (!confirm(`解绑设备 ${deviceId}？`)) return;
        try {
          setData(await api('/devices/revoke', { method: 'POST', body: { deviceId } }));
        } catch (e) {
          setError(String(e?.message || e));
        }
      };

      if (error && !data) {
        return h('section', { style: { ...card, color: 'var(--dsw-alias-state-error-primary, #f85149)' } }, `手机远控面板不可用：${error}`);
      }
      if (!data) return h('section', { style: card }, h('div', { style: muted }, '加载中…'));

      const pairing = data.pairing || {};
      const server = data.server || {};
      const devices = data.devices || [];
      const seconds = Math.max(0, Math.round(((pairing.expiresAt || 0) - now) / 1000));

      return h('div', null,
        h('section', { style: card },
          h('h3', { style: title }, '手机远控'),
          h('div', { style: { display: 'flex', gap: 24, flexWrap: 'wrap', alignItems: 'center' } },
            data.qr?.svg
              ? h('div', {
                  style: { background: '#fff', borderRadius: 10, padding: 8, width: 220, height: 220 },
                  dangerouslySetInnerHTML: { __html: data.qr.svg },
                })
              : h('div', { style: muted }, '二维码不可用，请手动输入下方配对码'),
            h('div', null,
              h('div', { style: muted }, '一次性配对码'),
              h('div', {
                style: {
                  fontFamily: 'ui-monospace, Consolas, monospace',
                  fontSize: 34,
                  fontWeight: 700,
                  letterSpacing: '0.3em',
                  margin: '6px 0',
                  color: 'var(--dsw-alias-label-primary, #e6edf3)',
                },
              }, pairing.code || '------'),
              h('div', { style: muted }, seconds > 0 ? `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')} 后过期` : '已过期'),
              h('div', { style: { marginTop: 10 } },
                h('button', { style: button, onClick: refresh }, '刷新配对码'))),
          ),
          h('div', { style: { ...muted, marginTop: 12 } },
            `wss://${server.host}:${server.port}${server.path || ''} · TLS 1.3 · 指纹 ${server.fingerprint || ''}`),
        ),
        h('section', { style: { ...card, marginTop: 14 } },
          h('h3', { style: title }, `已配对设备（${devices.length}）`),
          devices.length === 0
            ? h('div', { style: muted }, '还没有配对设备。')
            : devices.map((device) =>
                h('div', {
                  key: device.deviceId,
                  style: {
                    display: 'flex',
                    justifyContent: 'space-between',
                    gap: 12,
                    borderTop: '1px solid var(--dsw-alias-border-l1, #30363d)',
                    padding: '8px 0',
                  },
                },
                  h('div', null,
                    h('div', { style: { fontSize: 13 } }, device.label),
                    h('div', { style: muted }, `${device.tier} · ${new Date(device.lastSeen || 0).toLocaleString()}`)),
                  h('button', { style: button, onClick: () => revoke(device.deviceId) }, '解绑'),
                ),
              ),
        ),
      );
    }

    class ErrorBoundary extends React.Component {
      constructor(props) {
        super(props);
        this.state = { error: null };
      }
      static getDerivedStateFromError(error) {
        return { error };
      }
      render() {
        if (this.state.error) {
          return h('section', { style: { ...card, color: 'var(--dsw-alias-state-error-primary, #f85149)' } },
            `手机远控面板渲染出错：${String(this.state.error?.message || this.state.error)}`);
        }
        return this.props.children;
      }
    }

    return {
      inject: ['slots'],
      apply(ctx) {
        ctx.slots.inject('settings.section', () =>
          ctx.slots.register(
            { name: 'settings.section', id: 'dsh-mobile-gateway', order: 81, label: () => '手机远控' },
            () => h(ErrorBoundary, null, h(Panel)),
          ),
        );
      },
    };
  },
});
