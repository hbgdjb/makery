import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeConfig } from '../lib/config.js';
import { TerminalBridge } from '../lib/terminal.js';

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function fakeContext() {
  const commands = [];
  let attachSignal;
  const terminal = {
    async *attach(input, limits, signal) {
      attachSignal = signal;
      yield { type: 'snapshot', screen: '', info: { state: 'running' } };
      for await (const command of input) {
        commands.push(command);
        yield { type: 'ack', sequence: command.sequence };
      }
    },
  };
  const controller = {
    config: { maxInputBytes: 65536, maxCols: 500, maxRows: 200 },
    list: () => [],
    async create() {
      return { id: 't1', state: 'running' };
    },
    terminal(_agent, id) {
      if (id !== 't1') throw new Error('terminal missing');
      return terminal;
    },
    async close() {},
  };
  return {
    commands,
    signal: () => attachSignal,
    ctx: {
      sessionController: {
        async resolveAgent(sessionId) {
          return { id: sessionId };
        },
      },
      terminalController: controller,
    },
  };
}

test('terminal bridge streams frames and enforces the command whitelist', async () => {
  const { ctx, commands, signal } = fakeContext();
  const audit = [];
  const bridge = new TerminalBridge(ctx, normalizeConfig({ terminal: { allowedCommands: 'pwd,echo' } }), {
    write: (entry, forceDetail) => audit.push({ entry, forceDetail }),
  }, () => undefined);

  const frames = [];
  const cancel = await bridge.follow('s1', 't1', 'att1', (frame) => frames.push(frame));
  await sleep(10);
  assert.equal(frames[0]?.type, 'snapshot');

  assert.deepEqual(await bridge.command('s1', 't1', 'att1', 'pwd'), { accepted: true });
  await sleep(10);
  assert.equal(commands[0]?.type, 'write');
  assert.equal(commands[0]?.sequence, 1);
  assert.equal(commands[0]?.data, 'pwd\r');
  assert.equal(audit.length, 1);
  assert.equal(audit[0].forceDetail, true);

  await assert.rejects(
    bridge.command('s1', 't1', 'att1', 'rm -rf /'),
    (error) => error.code === 'FORBIDDEN',
  );
  await assert.rejects(
    bridge.command('s1', 't1', 'att1', 'pwd; echo hacked'),
    (error) => error.code === 'FORBIDDEN',
  );
  await assert.rejects(
    bridge.command('s1', 't1', 'att1', 'pwd\npwd'),
    (error) => error.code === 'BAD_REQUEST',
  );

  await bridge.resize('s1', 't1', 'att1', 80, 24);
  await sleep(10);
  assert.deepEqual(commands[1], { type: 'resize', sequence: 2, cols: 80, rows: 24 });

  await assert.rejects(
    bridge.command('s1', 't1', 'other-attachment', 'pwd'),
    (error) => error.code === 'CONFLICT',
  );

  cancel();
  await sleep(10);
  assert.equal(signal().aborted, true);
  await assert.rejects(
    bridge.command('s1', 't1', 'att1', 'pwd'),
    (error) => error.code === 'BAD_REQUEST',
  );
});
