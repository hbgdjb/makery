#!/usr/bin/env node
/**
 * P0 probe for the DSH plugin-surface bridge.
 *
 * Launches headless Chrome, opens the authenticated DSH Web URL with an
 * activation fragment, and reads window.__dshMobile plus the debug DOM
 * markers. The URL contains a launch token; this tool never prints it.
 *
 * Usage:
 *   node tools/probe-surface.mjs --url "http://127.0.0.1:3082/?token=..." \
 *     --fragment "dshMobile=1&kind=main&id=plugins"
 */
import { spawn, execFileSync } from 'node:child_process';
import { createRequire } from 'node:module';

const require = createRequire('G:/dsh-harness-mobile-work/plugin/package.json');
const WebSocket = require('ws');

const args = process.argv.slice(2);
const getArg = (name, fallback = '') => {
  const index = args.indexOf(`--${name}`);
  return index >= 0 && args[index + 1] !== undefined ? args[index + 1] : fallback;
};

const url = getArg('url');
const fragment = getArg('fragment', 'dshMobile=1&kind=main&id=plugins');
const port = Number(getArg('port', '9233'));
const timeoutMs = Number(getArg('timeout', '20000'));
if (!url) {
  console.error('missing --url');
  process.exit(2);
}

const chromePath = getArg(
  'chrome',
  'C:/Users/29316/AppData/Local/chrome-for-testing/chrome.exe',
);
const userDataDir = getArg(
  'profile',
  `C:/Users/29316/AppData/Local/Temp/chrome-dsh-cdp-${process.pid}`,
);

const chrome = spawn(
  chromePath,
  [
    '--headless=new',
    '--disable-gpu',
    '--no-sandbox',
    '--no-first-run',
    '--no-default-browser-check',
    `--remote-debugging-port=${port}`,
    `--user-data-dir=${userDataDir}`,
    'about:blank',
  ],
  { stdio: 'ignore' },
);

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function fetchJson(path) {
  const response = await fetch(`http://127.0.0.1:${port}${path}`);
  if (!response.ok) throw new Error(`CDP HTTP ${response.status}`);
  return response.json();
}

async function waitForTarget() {
  for (let attempt = 0; attempt < 60; attempt += 1) {
    try {
      const list = await fetchJson('/json/list');
      const page = list.find((item) => item.type === 'page');
      if (page?.webSocketDebuggerUrl) return page;
    } catch {
      // Chrome is still starting.
    }
    await sleep(250);
  }
  throw new Error('Chrome DevTools target did not appear');
}

function connect(wsUrl) {
  return new Promise((resolve, reject) => {
    const socket = new WebSocket(wsUrl);
    const pending = new Map();
    let nextId = 0;
    socket.on('open', () => {
      resolve({
        socket,
        send(method, params = {}) {
          return new Promise((res, rej) => {
            const id = ++nextId;
            pending.set(id, { res, rej });
            socket.send(JSON.stringify({ id, method, params }));
          });
        },
        close() {
          try {
            socket.close();
          } catch {
            // ignore
          }
        },
        pending,
      });
    });
    socket.on('message', (raw) => {
      let message;
      try {
        message = JSON.parse(String(raw));
      } catch {
        return;
      }
      if (message.id !== undefined && pending.has(message.id)) {
        const entry = pending.get(message.id);
        pending.delete(message.id);
        if (message.error) entry.rej(new Error(message.error.message || 'CDP error'));
        else entry.res(message.result);
      }
    });
    socket.on('error', reject);
  });
}

async function evaluate(client, expression) {
  const result = await client.send('Runtime.evaluate', {
    expression,
    returnByValue: true,
    awaitPromise: true,
  });
  if (result.exceptionDetails) {
    return { error: result.exceptionDetails.text || 'evaluation failed' };
  }
  return result.result?.value;
}

async function main() {
  const target = await waitForTarget();
  const client = await connect(target.webSocketDebuggerUrl);
  try {
    await client.send('Page.enable');
    await client.send('Runtime.enable');
    await client.send('Page.navigate', { url: `${url}#${fragment}` });

    const deadline = Date.now() + timeoutMs;
    let last = null;
    while (Date.now() < deadline) {
      await sleep(500);
      const value = await evaluate(
        client,
        `JSON.stringify({
          status: window.__dshMobile ? window.__dshMobile.status : null,
          ready: window.__dshMobile ? window.__dshMobile.ready : null,
          bridgeVersion: window.__dshMobile ? window.__dshMobile.bridgeVersion : null,
          kind: window.__dshMobile ? window.__dshMobile.kind : null,
          target: window.__dshMobile ? window.__dshMobile.target : null,
          diagnostics: window.__dshMobile ? window.__dshMobile.diagnostics : null,
          hash: location.hash,
          datasetStatus: document.documentElement.dataset.dshMobileStatus || null,
          datasetSurface: document.documentElement.dataset.dshMobileSurface || null,
          openerCount: document.querySelectorAll('[data-sidebar-opener]').length,
          openerDisplay: (() => {
            const el = document.querySelector('[data-sidebar-opener]');
            return el ? getComputedStyle(el).display : null;
          })(),
          tabs: Array.from(document.querySelectorAll('[data-conversation-tabs] button[role="tab"]')).map((tab) => (tab.textContent || '').trim()).slice(0, 8),
          text: (document.body && document.body.innerText ? document.body.innerText : '').slice(0, 240)
        })`,
      );
      if (typeof value === 'string') last = JSON.parse(value);
      if (
        last &&
        (last.ready === true ||
          ['ok', 'not-found', 'unsupported', 'too-narrow'].includes(last.status))
      ) {
        // Let the React tree paint the selected panel/view before the final read.
        await sleep(1500);
        const settled = await evaluate(
          client,
          `JSON.stringify({
            status: window.__dshMobile ? window.__dshMobile.status : null,
            ready: window.__dshMobile ? window.__dshMobile.ready : null,
            hash: location.hash,
            datasetStatus: document.documentElement.dataset.dshMobileStatus || null,
            openerDisplay: (() => {
              const el = document.querySelector('[data-sidebar-opener]');
              return el ? getComputedStyle(el).display : null;
            })(),
            tabs: Array.from(document.querySelectorAll('[data-conversation-tabs] button[role="tab"]')).map((tab) => (tab.textContent || '').trim()).slice(0, 8),
            text: (document.body && document.body.innerText ? document.body.innerText : '').slice(0, 320)
          })`,
        );
        if (typeof settled === 'string') last = { ...last, ...JSON.parse(settled) };
        break;
      }
    }
    console.log(JSON.stringify(last, null, 2));
  } finally {
    client.close();
  }
}

main()
  .catch((error) => {
    console.error(String(error?.stack || error));
    process.exitCode = 1;
  })
  .finally(async () => {
    await sleep(200);
    try {
      execFileSync('taskkill', ['/PID', String(chrome.pid), '/T', '/F'], { stdio: 'ignore' });
    } catch {
      try {
        chrome.kill('SIGKILL');
      } catch {
        // ignore
      }
    }
  });
