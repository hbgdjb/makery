#!/usr/bin/env node
// Deterministic OpenAI-compatible mock for verifying LaTeX/Markdown rendering
// in the chat UI. Replies with one fixed, math-heavy message (SSE streaming).
//
// Usage:
//   node tools/mock-math-server.cjs [--port 18080]
//   adb reverse tcp:18080 tcp:18080
//   App model settings: base URL http://127.0.0.1:18080/v1, model math-mock
'use strict';

const http = require('node:http');

const args = process.argv.slice(2);
function argValue(name, fallback) {
  const index = args.indexOf(name);
  return index >= 0 && args[index + 1] ? args[index + 1] : fallback;
}
const PORT = Number(argValue('--port', '18080'));
// Delay between stream slices; raise it to inspect the live-streaming renderer.
const DELAY_MS = Number(argValue('--delay', '40'));

const ANSWER = String.raw`公式渲染自检 **MATH-E2E**：

行内质能方程 $E=mc^2$，TeX 括号形式 \(a+b=c\)，都不应显示反斜杠。

单行 display：

$$E=mc^2$$

多行 display：

$$
\frac{a+b}{c-d} = \frac{\sin\alpha}{\cos\beta}
$$

方括号块：

\[
\int_0^1 x^2\,dx = \frac{1}{3},\qquad
\begin{pmatrix} a & b \\ c & d \end{pmatrix}
\]

货币与转义：价格 $20 和 $30 不应渲染；转义 \$99 也不应渲染。

代码围栏里的美元符号保持源码：

${'```'}tex
$$\frac{1}{2}$$
${'```'}

非法公式回退：$\frac{$ 应该显示为文本而不是崩溃。

超宽公式（应在卡片内横向滚动）：

\[
\sum_{k=1}^{n}\left(\frac{k^2+2k+1}{k^3+3k^2+3k+1}\right)^{2} + \prod_{j=1}^{m}\left(1+\frac{x_j}{\sqrt{1+x_j^2}}\right)
\]

结束：MATH-END。`;

function chunk(delta, finish) {
  return {
    id: 'chatcmpl-math-mock',
    object: 'chat.completion.chunk',
    created: Math.floor(Date.now() / 1000),
    model: 'math-mock',
    choices: [
      {
        index: 0,
        delta,
        finish_reason: finish === undefined ? null : finish,
      },
    ],
  };
}

function sendJson(res, status, payload) {
  res.writeHead(status, { 'content-type': 'application/json' });
  res.end(JSON.stringify(payload));
}

const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', (data) => {
    body += data;
  });
  req.on('end', () => {
    if (req.url.endsWith('/models')) {
      sendJson(res, 200, {
        object: 'list',
        data: [{ id: 'math-mock', object: 'model', owned_by: 'dshm-test' }],
      });
      return;
    }
    if (!req.url.includes('/chat/completions')) {
      res.writeHead(404);
      res.end('not found');
      return;
    }

    const stream = body.includes('"stream":true') || body.includes('"stream": true');
    if (!stream) {
      sendJson(res, 200, {
        id: 'chatcmpl-math-mock',
        object: 'chat.completion',
        created: Math.floor(Date.now() / 1000),
        model: 'math-mock',
        choices: [
          {
            index: 0,
            message: { role: 'assistant', content: ANSWER },
            finish_reason: 'stop',
          },
        ],
        usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 },
      });
      return;
    }

    res.writeHead(200, {
      'content-type': 'text/event-stream',
      'cache-control': 'no-cache',
      connection: 'keep-alive',
    });
    res.write(`data: ${JSON.stringify(chunk({ role: 'assistant', content: '' }))}\n\n`);

    // Emit in small slices so the streaming renderer can be observed too.
    const pieces = ANSWER.match(/[\s\S]{1,48}/g) ?? [ANSWER];
    let index = 0;
    const timer = setInterval(() => {
      if (index >= pieces.length) {
        clearInterval(timer);
        res.write(
          `data: ${JSON.stringify({
            ...chunk({}),
            choices: [{ index: 0, delta: {}, finish_reason: 'stop' }],
            usage: { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 },
          })}\n\n`,
        );
        res.write('data: [DONE]\n\n');
        res.end();
        return;
      }
      res.write(`data: ${JSON.stringify(chunk({ content: pieces[index] }))}\n\n`);
      index += 1;
    }, DELAY_MS);
  });
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`math mock openai on http://127.0.0.1:${PORT}/v1`);
});
