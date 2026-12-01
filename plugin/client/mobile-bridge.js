// DSH Mobile plugin-surface bridge.
//
// This is the gateway's browser half for the native plugin surface. It is
// intentionally separate from `client/panel.js` (the 手机远控 settings panel),
// which is not wired up yet: the mobile-surface work and the remote-control
// settings panel are separate tasks.
//
// The bridge reads an activation fragment from the DSH Web URL, waits for the
// client services it needs, activates one of the three real DSH placements,
// and publishes a JSON-safe status object for the native WebView to poll.
window.__ModuleLoader__.load({
  id: '@local/dsh-mobile-gateway',
  factory() {
    const BRIDGE_VERSION = 1;
    const params = new URLSearchParams(location.hash.replace(/^#/, ''));
    const active = params.get('dshMobile') === '1';
    const kind = params.get('kind') || '';
    const target = params.get('id') || '';
    const session = params.get('session') || '';

    const state = {
      ready: false,
      status: 'idle',
      bridgeVersion: BRIDGE_VERSION,
      kind,
      target,
      activatedAt: 0,
    };

    const publish = (patch) => {
      Object.assign(state, patch || {});
      window.__dshMobile = state;
      // Debug/inspection marker: headless probes and the native WebView can
      // read the outcome without parsing the status object.
      try {
        document.documentElement.dataset.dshMobileStatus = String(state.status);
        document.documentElement.dataset.dshMobileKind = String(state.kind || '');
      } catch {
        // The document element is always present by apply time; ignore anyway.
      }
    };

    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

    /** Resolve a slot label the same way the sidebar/conversation UI does. */
    function resolveLabel(raw, fallback) {
      try {
        const value = typeof raw === 'function' ? raw() : raw;
        if (typeof value === 'string' && value.trim() !== '') return value;
      } catch {
        // A locale function can fail before the locale service settles.
      }
      return fallback;
    }

    /**
     * Activate a `conversation.view` tab. There is no public "select view" API
     * in 0.2.2-rc.1: the visible tab lives in the Conversation store, so the
     * only supported path is selecting the session and clicking its tab.
     */
    async function clickViewTab(ctx, viewId) {
      let label = viewId;
      try {
        const entry = (ctx.slots.entriesOfSlot('conversation.view') || []).find(
          (item) => item.options && item.options.id === viewId,
        );
        if (entry && entry.options) label = resolveLabel(entry.options.label, viewId);
      } catch {
        // Fall back to the raw id; the click below may still match.
      }
      for (let attempt = 0; attempt < 20; attempt += 1) {
        const tabs = Array.from(
          document.querySelectorAll('[data-conversation-tabs] button[role="tab"]'),
        );
        const wanted = String(label).trim();
        const exact = tabs.find((tab) => (tab.textContent || '').trim() === wanted);
        const partial = exact || tabs.find((tab) => (tab.textContent || '').includes(wanted));
        if (partial) {
          partial.click();
          return true;
        }
        await sleep(250);
      }
      return false;
    }

    /** Wait for the Session controller to know the target before retaining it. */
    async function waitForSession(workspace, sessionId) {
      for (let attempt = 0; attempt < 40; attempt += 1) {
        try {
          const list = workspace.sessions && workspace.sessions.list
            ? workspace.sessions.list.getSnapshot()
            : null;
          if (list && list.phase === 'ready' && list.byId && list.byId[sessionId]) return true;
        } catch {
          // The controller may still be constructing its stores.
        }
        await sleep(250);
      }
      return false;
    }

    /** Wait for a main panel registration, then select it. */
    async function selectMainPanel(layout, panelId) {
      for (let attempt = 0; attempt < 20; attempt += 1) {
        try {
          layout.selectPanel(panelId);
          return true;
        } catch (error) {
          if (attempt === 19) throw error;
          await sleep(250);
        }
      }
      return false;
    }

    async function activate(ctx) {
      if (!active) {
        publish({ ready: true, status: 'idle' });
        return;
      }
      if (!kind || !target) {
        publish({ ready: true, status: 'unsupported' });
        return;
      }

      const layout = ctx.get('layout');
      const workspace = ctx.get('uiWorkspace');
      const right = ctx.get('sidebarRight');

      let currentSession = null;
      try {
        const sessionService = ctx.get('uiSession');
        const current = sessionService && sessionService.adapter && sessionService.adapter.current;
        const snapshot = current && typeof current.getSnapshot === 'function' ? current.getSnapshot() : null;
        currentSession = snapshot ? (snapshot.key || snapshot.sessionId || null) : null;
      } catch {
        // Diagnostics only.
      }
      state.diagnostics = {
        services: { layout: !!layout, workspace: !!workspace, right: !!right },
        currentSession,
      };
      publish({ diagnostics: state.diagnostics });

      try {
        if (kind === 'main') {
          if (!layout) {
            publish({ ready: true, status: 'unsupported' });
            return;
          }
          await selectMainPanel(layout, target);
        } else if (kind === 'view') {
          if (session && workspace) {
            if (!(await waitForSession(workspace, session))) {
              publish({ ready: true, status: 'not-found' });
              return;
            }
            workspace.openSession(session);
            await sleep(300);
          }
          const clicked = await clickViewTab(ctx, target);
          if (!clicked) {
            publish({ ready: true, status: 'unsupported' });
            return;
          }
        } else if (kind === 'right') {
          if (session && workspace) {
            if (!(await waitForSession(workspace, session))) {
              publish({ ready: true, status: 'not-found' });
              return;
            }
            workspace.openSession(session);
            await sleep(300);
          }
          if (!right) {
            publish({ ready: true, status: 'unsupported' });
            return;
          }
          right.openTab(target, { params: session ? { sessionId: session } : {} });
          await sleep(800);
          if (!document.querySelector('[data-sidebar-right-open]')) {
            publish({ ready: true, status: 'too-narrow' });
            return;
          }
        } else {
          publish({ ready: true, status: 'unsupported' });
          return;
        }
        publish({ ready: true, status: 'ok', activatedAt: Date.now() });
      } catch (error) {
        publish({
          ready: true,
          status: 'not-found',
          message: String((error && error.message) || error),
        });
      }
    }

    return {
      inject: ['slots'],
      apply(ctx) {
        // The normal DSH Web UI must be untouched; only a mobile surface
        // changes the page and hides the sidebar opener.
        if (!active) {
          publish({ ready: true, status: 'idle' });
          return;
        }

        try {
          document.documentElement.dataset.dshMobileSurface = '1';
        } catch {
          // Non-fatal inspection marker.
        }

        try {
          const style = document.createElement('style');
          style.dataset.dshMobile = '1';
          style.textContent = '[data-sidebar-opener]{display:none!important}';
          document.head.appendChild(style);
          ctx.effect(() => () => style.remove(), 'dsh-mobile-surface-style');
        } catch {
          // A missing <head> is not fatal; the surface still activates.
        }

        // Debug-only inspection for P0: the native side can evaluate this via
        // chrome://inspect / evaluateJavascript. JSON.stringify ignores the
        // function-valued members, so the status object stays wire-safe.
        state.debug = {
          snapshot: (slot) => ctx.slots.snapshot(slot),
          entries: (slot) =>
            (ctx.slots.entriesOfSlot(slot) || []).map((entry) => ({ ...entry.options })),
        };

        const start = () => {
          void activate(ctx);
        };
        const required =
          kind === 'main'
            ? ['layout']
            : kind === 'view'
              ? ['uiWorkspace']
              : kind === 'right'
                ? ['uiWorkspace', 'sidebarRight']
                : [];
        const missing = required.filter((name) => !ctx.get(name));
        if (missing.length === 0) start();
        else ctx.inject(missing, start);
      },
    };
  },
});
