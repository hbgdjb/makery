import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeConfig } from '../lib/config.js';
import { PairingManager } from '../lib/pairing.js';
import {
  DEFAULT_ALLOWED_CIDRS,
  isAllowedAddress,
  isPrivateAddress,
  normalizeAddress,
} from '../lib/util.js';

test('peer addresses are normalized before matching', () => {
  assert.equal(normalizeAddress('192.168.1.20'), '192.168.1.20');
  assert.equal(normalizeAddress('[fd7a:115c:a1e0::1]'), 'fd7a:115c:a1e0::1');
  assert.equal(normalizeAddress('fe80::1%wlan0'), 'fe80::1');
  assert.equal(normalizeAddress('::ffff:100.64.0.9'), '100.64.0.9');
  assert.equal(normalizeAddress(undefined), null);
  assert.equal(normalizeAddress(''), null);
});

test('default policy accepts LAN, CGNAT/Tailscale, and ULA peers', () => {
  // Loopback and RFC1918.
  for (const address of ['127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.254', '192.168.0.10']) {
    assert.equal(isAllowedAddress(address), true, address);
  }
  // 100.64.0.0/10 is both Tailscale and campus CGNAT.
  for (const address of ['100.64.0.1', '100.100.100.100', '100.127.255.254']) {
    assert.equal(isAllowedAddress(address), true, address);
  }
  // Link-local and IPv6 loopback/ULA/link-local.
  for (const address of ['169.254.5.5', '::1', 'fe80::1', 'fd7a:115c:a1e0::1', 'fc00::42']) {
    assert.equal(isAllowedAddress(address), true, address);
  }
});

test('default policy rejects public addresses and neighbors of 100.64/10', () => {
  for (const address of ['8.8.8.8', '100.63.255.255', '100.128.0.1', '172.32.0.1', '1.1.1.1', '2001:db8::1']) {
    assert.equal(isAllowedAddress(address), false, address);
  }
  assert.equal(isAllowedAddress(undefined), false);
  assert.equal(isAllowedAddress(''), false);
  assert.equal(isAllowedAddress('not-an-ip'), false);
});

test('custom CIDRs replace the default allowlist', () => {
  assert.equal(isAllowedAddress('8.8.8.8', ['8.8.8.0/24']), true);
  assert.equal(isAllowedAddress('192.168.1.4', ['8.8.8.0/24']), false);
  assert.equal(isAllowedAddress('192.168.1.4', []), false);
  assert.equal(isAllowedAddress('192.168.1.4', ['garbage', '192.168.0.0/16']), true);
  assert.equal(isAllowedAddress('10.9.9.9', ['10.0.0.0/8', '10.0.0.0/8']), true);
});

test('isPrivateAddress keeps working as an alias of the new policy', () => {
  assert.equal(isPrivateAddress('100.64.0.7'), true);
  assert.equal(isPrivateAddress('8.8.8.8'), false);
});

test('config exposes a cloned default allowlist and validates overrides', () => {
  const first = normalizeConfig({});
  assert.deepEqual(first.security.allowedCidrs, [...DEFAULT_ALLOWED_CIDRS]);

  first.security.allowedCidrs.push('203.0.113.0/24');
  const second = normalizeConfig({});
  assert.deepEqual(second.security.allowedCidrs, [...DEFAULT_ALLOWED_CIDRS], 'default must not leak between configs');

  const custom = normalizeConfig({ security: { allowedCidrs: [' 10.0.0.0/8 ', '', 'fd00::/8'] } });
  assert.deepEqual(custom.security.allowedCidrs, ['10.0.0.0/8', 'fd00::/8']);

  // Mixed arrays and non-array values are rejected, not silently accepted.
  assert.throws(
    () => normalizeConfig({ security: { allowedCidrs: ['10.0.0.0/8', 42] } }),
    /security\.allowedCidrs: expected an array of strings/,
  );
  assert.throws(
    () => normalizeConfig({ security: { allowedCidrs: '10.0.0.0/8' } }),
    /security\.allowedCidrs: expected an array of strings/,
  );
});

test('QR payload carries a primary host and comma-separated alternates', () => {
  const config = normalizeConfig({});
  const pairing = new PairingManager(config, () => 'SHA256:AA:BB');
  const uri = pairing.qrPayload({
    host: '192.168.1.20',
    port: 9450,
    code: '123456',
    alt: ['100.101.102.103', 'fd7a:115c:a1e0::1', '  '],
  });
  const url = new URL(uri);
  assert.equal(url.protocol, 'dsh-mobile:');
  assert.equal(url.host, 'pair');
  assert.equal(url.searchParams.get('host'), '192.168.1.20');
  assert.equal(url.searchParams.get('port'), '9450');
  assert.equal(url.searchParams.get('fp'), 'SHA256:AA:BB');
  assert.equal(url.searchParams.get('code'), '123456');
  assert.equal(url.searchParams.get('alt'), '100.101.102.103,fd7a:115c:a1e0::1');
  assert.equal(url.searchParams.get('v'), '1');

  const plain = new URL(pairing.qrPayload({ host: '192.168.1.20', port: 9450, code: '654321' }));
  assert.equal(plain.searchParams.has('alt'), false);
});
