#!/usr/bin/env node
/**
 * Deterministic model server for the DSH model runtime E2E test.
 *
 * Usage:
 *   node tools/mock-model-server.mjs --port 18080 --throttle 1048576
 *   node tools/mock-model-server.mjs --corrupt
 *
 * The 8 MiB body is generated from a fixed xorshift seed. The catalog demo
 * entry contains its SHA-256:
 *   d521072d1cb032cc9ce2e25ba8c6fb6a03a20eb5a49c5206f21912b8fd8141a5
 *
 * `--corrupt` flips one byte so the app must report SHA_MISMATCH.
 */
import http from 'node:http';
import { createHash } from 'node:crypto';

const args = process.argv.slice(2);
const getArg = (name, fallback) => {
  const index = args.indexOf(name);
  return index >= 0 && index + 1 < args.length ? args[index + 1] : fallback;
};
const port = Number.parseInt(getArg('--port', '18080'), 10);
const size = Number.parseInt(getArg('--size', String(8 * 1024 * 1024)), 10);
const throttle = Number.parseInt(getArg('--throttle', '0'), 10);
const corrupt = args.includes('--corrupt');

const body = Buffer.alloc(size);
let state = 0x12345678;
for (let index = 0; index < size; index++) {
  state ^= state << 13;
  state >>>= 0;
  state ^= state >>> 17;
  state ^= state << 5;
  state >>>= 0;
  body[index] = state & 0xff;
}
if (corrupt) {
  body[Math.min(1024, size - 1)] ^= 0xff;
}

const sha256 = createHash('sha256').update(body).digest('hex');
const etag = `"demo-${size}-${corrupt ? 'corrupt' : 'clean'}"`;
const lastModified = new Date('2026-11-16T00:00:00Z').toUTCString();

function parseRange(header) {
  if (!header) return null;
  const match = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!match) return null;
  const startRaw = match[1];
  const endRaw = match[2];
  let start;
  let end;
  if (startRaw === '') {
    const suffix = Number.parseInt(endRaw, 10);
    start = Math.max(0, size - suffix);
    end = size - 1;
  } else {
    start = Number.parseInt(startRaw, 10);
    end = endRaw === '' ? size - 1 : Number.parseInt(endRaw, 10);
  }
  if (!Number.isFinite(start) || !Number.isFinite(end)) return null;
  end = Math.min(end, size - 1);
  if (start > end || start >= size) return null;
  return { start, end };
}

function writeChunk(res, chunk) {
  return new Promise((resolve) => {
    const ok = res.write(chunk);
    if (ok) {
      resolve();
      return;
    }
    res.once('drain', resolve);
  });
}

async function serveBody(req, res, start, end, statusCode) {
  const length = end - start + 1;
  const headers = {
    'Content-Type': 'application/octet-stream',
    'Content-Length': String(length),
    'Accept-Ranges': 'bytes',
    ETag: etag,
    'Last-Modified': lastModified,
    'Cache-Control': 'no-store',
  };
  if (statusCode === 206) {
    headers['Content-Range'] = `bytes ${start}-${end}/${size}`;
  }
  res.writeHead(statusCode, headers);
  if (req.method === 'HEAD') {
    res.end();
    return;
  }
  let offset = start;
  const chunkSize =
    throttle > 0
      ? Math.max(1024, Math.min(16 * 1024, Math.floor(throttle / 4)))
      : 256 * 1024;
  const delayMs =
    throttle > 0 ? Math.max(50, Math.ceil((chunkSize * 1000) / throttle)) : 0;
  while (offset <= end) {
    if (res.destroyed) return;
    const next = Math.min(end + 1, offset + chunkSize);
    await writeChunk(res, body.subarray(offset, next));
    offset = next;
    if (delayMs > 0) {
      await new Promise((resolve) => setTimeout(resolve, delayMs));
    }
  }
  res.end();
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url ?? '/', 'http://127.0.0.1');
  console.log(
    `${req.method} ${url.pathname}${req.headers.range ? ` ${req.headers.range}` : ''}`,
  );
  if (url.pathname === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: true, size, sha256, corrupt }));
    return;
  }
  if (url.pathname !== '/demo-tiny-llm.gguf') {
    res.writeHead(404, { 'Content-Type': 'text/plain' });
    res.end('not found');
    return;
  }
  if (req.method === 'HEAD') {
    await serveBody(req, res, 0, size - 1, 200);
    return;
  }
  if (req.method !== 'GET') {
    res.writeHead(405);
    res.end();
    return;
  }
  const range = parseRange(req.headers.range);
  if (range) {
    await serveBody(req, res, range.start, range.end, 206);
    return;
  }
  await serveBody(req, res, 0, size - 1, 200);
});

server.listen(port, '127.0.0.1', () => {
  console.log(`mock model server: http://127.0.0.1:${port}/demo-tiny-llm.gguf`);
  console.log(
    `size=${size} sha256=${sha256} throttle=${throttle || 'off'} corrupt=${corrupt}`,
  );
});
