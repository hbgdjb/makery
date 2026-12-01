#!/usr/bin/env node
/**
 * Verify that the runtime's PROTECTED_PLUGINS patch protects the mobile gateway.
 *
 * Boots DSH from the target runtime with an isolated DSH_HOME (copied from the
 * runtime's local profile), injects a tiny inspector plugin, and asserts:
 *   - gateway entry has readOnlyReason "management-required"
 *   - gateway bundle has readOnlyReason "management-required" and removable=false
 *   - setPluginEnabled(gateway, false) is refused
 *   - setBundleEnabled(gateway, false) is refused
 *
 * Usage:
 *   node tools/verify_plugin_protection.mjs <runtime-dir>
 *   node tools/verify_plugin_protection.mjs <runtime-dir> --node <node.exe>
 */

import { spawn } from 'node:child_process';
import {
  cpSync,
  existsSync,
  mkdtempSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const GATEWAY = '@local/dsh-mobile-gateway';
const MARKER = 'PROTECTION_JSON_BEGIN';
const END = 'PROTECTION_JSON_END';

function parseArgs(argv) {
  let runtime = null;
  let node = process.execPath;
  for (let index = 0; index < argv.length; index += 1) {
    const value = argv[index];
    if (value === '--node') {
      node = argv[++index];
    } else if (!runtime) {
      runtime = value;
    } else {
      throw new Error(`unexpected argument: ${value}`);
    }
  }
  if (!runtime) throw new Error('usage: verify_plugin_protection.mjs <runtime-dir> [--node <node>]');
  return { runtime: resolve(runtime), node };
}

function fail(message) {
  console.error(`FAIL ${message}`);
  process.exitCode = 1;
}

function pass(message) {
  console.log(`PASS ${message}`);
}

function resultHasManagementRequired(result) {
  if (result?.error && String(result.error.message ?? '').includes('management-required')) return true;
  const returned = result?.returned;
  if (returned?.application === 'failed') {
    if (JSON.stringify(returned).includes('management-required')) return true;
  }
  return false;
}

function inspectorSource() {
  return `
function errorOf(error) {
  return {
    name: error && error.name ? String(error.name) : 'Error',
    code: error && error.code ? String(error.code) : null,
    message: error && error.message ? String(error.message) : String(error),
    diagnostic: error && error.diagnostic ? String(error.diagnostic) : null,
  };
}

async function capture(work) {
  try {
    return { returned: await work(), error: null };
  } catch (error) {
    return { returned: null, error: errorOf(error) };
  }
}

function resultHasManagementRequired(result) {
  if (result?.error && String(result.error.message ?? '').includes('management-required')) return true;
  const returned = result?.returned;
  if (returned?.application === 'failed') {
    const text = JSON.stringify(returned);
    if (text.includes('management-required')) return true;
  }
  return false;
}

export const name = 'plugin-protection-check';

export function apply(ctx) {
  ctx.inject(['pluginManager'], async (scope) => {
    const result = { ok: false };
    try {
      const plugins = await scope.pluginManager.listPlugins();
      const bundles = await scope.pluginManager.listBundles();
      const entry = plugins.find((item) => item.moduleName === '${GATEWAY}');
      const bundle = bundles.find((item) => item.name === '${GATEWAY}');
      result.entry = entry ? {
        entryId: entry.entryId,
        moduleName: entry.moduleName,
        enabled: entry.enabled,
        readOnlyReason: entry.readOnlyReason ?? null,
        patchId: entry.patchId ?? null,
      } : null;
      result.bundle = bundle ? {
        name: bundle.name,
        availability: bundle.availability,
        enabled: bundle.enabled,
        installed: bundle.installed,
        removable: bundle.removable,
        readOnlyReason: bundle.readOnlyReason ?? null,
      } : null;
      result.disableEntryResult = entry
        ? await capture(() => scope.pluginManager.setPluginEnabled(entry.entryId, false))
        : { returned: null, error: { message: 'gateway entry missing' } };
      result.disableBundleResult = await capture(
        () => scope.pluginManager.setBundleEnabled('${GATEWAY}', false),
      );
      result.ok = true;
    } catch (error) {
      result.error = errorOf(error);
    }
    process.stdout.write('${MARKER}' + JSON.stringify(result) + '${END}\\n');
    setTimeout(() => process.exit(0), 250);
  });
}
`;
}

function overlaySource(pluginPath) {
  const normalized = pluginPath.replaceAll('\\', '/');
  return `- insert:\n    - id: plugin-protection-check\n      name: '${normalized}'\n`;
}

async function main() {
  const { runtime, node } = parseArgs(process.argv.slice(2));
  const bin = join(runtime, 'dsh', 'node_modules', '@deepseek-ai', 'dsh', 'lib', 'bin.js');
  const profile = join(runtime, 'home', '.dsh', 'profiles', 'local');
  if (!existsSync(bin)) return fail(`missing DSH bin: ${bin}`);
  if (!existsSync(profile)) return fail(`missing local profile: ${profile}`);

  const temp = mkdtempSync(join(tmpdir(), 'dsh-plugin-protection-'));
  const home = join(temp, 'home');
  const dshHome = join(home, '.dsh');
  const profileCopy = join(dshHome, 'profiles', 'local');
  const pluginPath = join(temp, 'check.mjs');
  const overlayPath = join(temp, 'check.yml');
  const port = 13180;

  try {
    cpSync(profile, profileCopy, { recursive: true });
    writeFileSync(pluginPath, inspectorSource(), 'utf8');
    writeFileSync(overlayPath, overlaySource(pluginPath), 'utf8');

    const env = {
      ...process.env,
      DSH_HOME: dshHome,
      HOME: home,
      USERPROFILE: home,
      DSH_MODEL_API_KEY: '',
    };
    const child = spawn(
      node,
      [
        '--expose-internals',
        bin,
        '--profile',
        'local',
        '--patch',
        overlayPath,
        '--no-open',
        '--port',
        String(port),
      ],
      { cwd: temp, env, stdio: ['ignore', 'pipe', 'pipe'] },
    );

    let stdout = '';
    let stderr = '';
    child.stdout.on('data', (chunk) => {
      stdout += chunk.toString();
    });
    child.stderr.on('data', (chunk) => {
      stderr += chunk.toString();
    });

    const timeout = setTimeout(() => {
      child.kill();
    }, 120_000);
    const exitCode = await new Promise((resolveExit) => {
      child.on('exit', (code) => resolveExit(code ?? -1));
    });
    clearTimeout(timeout);

    const start = stdout.indexOf(MARKER);
    const end = stdout.indexOf(END, start);
    if (start < 0 || end < 0) {
      console.error(`FAIL inspector did not report (exit=${exitCode})`);
      if (stderr.trim()) console.error(stderr.trim());
      if (stdout.trim()) console.error(stdout.trim().slice(-4000));
      process.exitCode = 1;
      return;
    }

    const result = JSON.parse(stdout.slice(start + MARKER.length, end));
    if (result.ok !== true) {
      return fail(`inspector failed: ${JSON.stringify(result.error ?? result)}`);
    }

    let failures = 0;
    const check = (condition, message) => {
      if (condition) pass(message);
      else {
        fail(message);
        failures += 1;
      }
    };

    check(result.entry?.readOnlyReason === 'management-required', 'gateway entry is management-required');
    check(result.bundle?.readOnlyReason === 'management-required', 'gateway bundle is management-required');
    check(result.bundle?.removable === false, 'gateway bundle is not removable');
    check(
      resultHasManagementRequired(result.disableEntryResult),
      'setPluginEnabled(gateway, false) is refused',
    );
    check(
      resultHasManagementRequired(result.disableBundleResult),
      'setBundleEnabled(gateway, false) is refused',
    );

    if (failures > 0) {
      console.error(JSON.stringify(result, null, 2));
      process.exitCode = 1;
    } else {
      console.log('All plugin protection checks passed.');
    }
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}

main().catch((error) => {
  console.error(error instanceof Error ? error.stack ?? error.message : String(error));
  process.exitCode = 1;
});
