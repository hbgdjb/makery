#!/usr/bin/env node
/**
 * OpenAI-compatible mock that reports which API key the Host actually used.
 *
 * Every chat completion is answered with `AUTH-TAIL=<last 6 chars>` and the
 * presented Authorization header is appended to a log file, so a protocol test
 * can prove a saved-key switch really selected the expected credential.
 *
 * Usage:
 *   node tools/model-auth-mock.cjs [port] [logPath]
 */
const http = require('node:http');
const fs = require('node:fs');

const port = Number(process.argv[2] || 18080);
const logPath = process.argv[3] || '.tmp/auth-mock.log';

function tail(header) {
  if (!header) return 'none';
  const value = String(header).replace(/^Bearer\s+/i, '').trim();
  return value ? value.slice(-6) : 'none';
}

const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (chunk) => {
    body += chunk;
  });
  req.on('end', () => {
    if (req.method === 'GET' && req.url.includes('/models')) {
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(
        JSON.stringify({
          object: 'list',
          data: [{ id: 'model-a' }, { id: 'model-b' }],
        }),
      );
      return;
    }
    if (!req.url.includes('/chat/completions')) {
      res.writeHead(404);
      res.end();
      return;
    }
    let model = '?';
    try {
      model = JSON.parse(body).model || '?';
    } catch {
      // Keep the diagnostic marker.
    }
    const auth = tail(req.headers.authorization);
    fs.appendFileSync(logPath, `${new Date().toISOString()} model=${model} auth=${auth}\n`);
    const text = `AUTH-TAIL=${auth}`;
    res.writeHead(200, {
      'content-type': 'text/event-stream',
      'cache-control': 'no-cache',
      connection: 'keep-alive',
    });
    res.write(
      `data: ${JSON.stringify({
        id: 'mock',
        object: 'chat.completion.chunk',
        model,
        choices: [{ index: 0, delta: { role: 'assistant', content: text }, finish_reason: null }],
      })}\n\n`,
    );
    res.write(
      `data: ${JSON.stringify({
        id: 'mock',
        object: 'chat.completion.chunk',
        model,
        choices: [{ index: 0, delta: {}, finish_reason: 'stop' }],
        usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 },
      })}\n\n`,
    );
    res.write('data: [DONE]\n\n');
    res.end();
  });
});

server.listen(port, '0.0.0.0', () => {
  console.log(`model-auth-mock listening on ${port}, log ${logPath}`);
});
