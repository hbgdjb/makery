/** Self-signed TLS material generation and loading. */
import fs from 'node:fs';
import path from 'node:path';
import selfsigned from 'selfsigned';
import { allAddresses, certificateFingerprint } from './util.js';

export interface TlsMaterial {
  key: string;
  cert: string;
  fingerprint: string;
  dir: string;
}

function altNames(): Array<{ type: number; value?: string; ip?: string }> {
  const names: Array<{ type: number; value?: string; ip?: string }> = [
    { type: 2, value: 'localhost' },
    { type: 7, ip: '127.0.0.1' },
    { type: 7, ip: '::1' },
  ];
  for (const address of allAddresses()) names.push({ type: 7, ip: address });
  return names;
}

export function ensureTls(dir: string, rotate = false): TlsMaterial {
  fs.mkdirSync(dir, { recursive: true });
  const keyFile = path.join(dir, 'server-key.pem');
  const certFile = path.join(dir, 'server-cert.pem');

  if (!rotate && fs.existsSync(keyFile) && fs.existsSync(certFile)) {
    const key = fs.readFileSync(keyFile, 'utf8');
    const cert = fs.readFileSync(certFile, 'utf8');
    return { key, cert, fingerprint: certificateFingerprint(cert), dir };
  }

  const generated = selfsigned.generate(
    [{ name: 'commonName', value: 'MAKERY Gateway' }],
    {
      days: 3650,
      keySize: 2048,
      algorithm: 'sha256',
      extensions: [{ name: 'subjectAltName', altNames: altNames() }],
    },
  );

  fs.writeFileSync(keyFile, generated.private, { mode: 0o600 });
  fs.writeFileSync(certFile, generated.cert, { mode: 0o644 });
  return {
    key: generated.private,
    cert: generated.cert,
    fingerprint: certificateFingerprint(generated.cert),
    dir,
  };
}
