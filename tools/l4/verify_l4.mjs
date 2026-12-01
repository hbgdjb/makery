#!/usr/bin/env node
/**
 * L4 integration checks for the patched @deepseek-ai/dsh-agent-loop bundle.
 *
 * The script does not bundle its own dependencies: pass the directory that owns
 * the `node_modules` you want to test. That can be a scratch npm install of the
 * public rc.1 packages, or the unpacked Android runtime:
 *
 *   node tools/l4/verify_l4.mjs /tmp/dsh-l4-lab
 *   DSH_RUNTIME_ROOT=/data/work/runtime node tools/l4/verify_l4.mjs
 *
 * Exit code 0 means all checks passed. A failed assert is a real regression:
 * the malformed tool call either ended the turn or reached execution.
 */
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { existsSync } from 'node:fs'
import { join, resolve } from 'node:path'

const root = resolve(process.env.DSH_RUNTIME_ROOT ?? process.argv[2] ?? '')
if (!root || !existsSync(join(root, 'node_modules'))) {
  console.error('usage: node verify_l4.mjs <dir-with-node_modules>')
  console.error('   or: DSH_RUNTIME_ROOT=<dir> node verify_l4.mjs')
  process.exit(2)
}

// Resolve from the target runtime, then import by absolute URL. This keeps
// ESM resolution inside the runtime's node_modules instead of this file's.
const require = createRequire(join(root, 'noop.js'))
const load = (specifier) => import(pathToFileURL(require.resolve(specifier)).href)

const { Context } = await load('@deepseek-ai/cordis')
const { brandString } = await load('@deepseek-ai/dsh-brand')
const { LlmAdapter, LlmError, createUserMessage } = await load('@deepseek-ai/dsh-llm')
const SessionStore = (await load('@deepseek-ai/dsh-session')).default
const SystemPrompt = (await load('@deepseek-ai/dsh-system-prompt')).default
const LlmRuntime = (await load('@deepseek-ai/dsh-llm')).default
const ToolRuntime = (await load('@deepseek-ai/dsh-tools')).default
const { defineTool } = await load('@deepseek-ai/dsh-tools')
const NativeToolExecutor = await load('@deepseek-ai/dsh-tool-executor-native')
const AgentRegistry = (await load('@deepseek-ai/dsh-agent')).default
const AgentLoop = (await load('@deepseek-ai/dsh-agent-loop')).default
const SessionProjectionRegistry = (await load('@deepseek-ai/dsh-session-projection')).default

// The bundle under test must carry the L4 marker. Fail early with a clear
// message instead of surfacing ten confusing behaviour failures.
const loopFile = require.resolve('@deepseek-ai/dsh-agent-loop')
const loopSource = await (await import('node:fs/promises')).readFile(loopFile, 'utf8')
assert.ok(
  loopSource.includes('/* dsh-l4-tool-arg-repair */') && loopSource.includes('maybeRepairTruncatedToolCall'),
  `${loopFile} is not patched with the current L4 revision; run tools/l4/patch_dsh_agent_loop.py`,
)

const BAD = 'Tool call "read": MULTIPLE_JSON: read returned two different JSON values'
const badCall = (name = 'read', args = '{"path":"a"}{"path":"b"}', id = 'tc-bad') => [
  { type: 'block-start', index: 0, blockType: 'tool-call' },
  { type: 'tool-call-delta', index: 0, id: brandString(id), name, argumentsDelta: args },
]
const goodCall = (name = 'read', args = '{"path":"a"}', id = 'tc-good') => [
  { type: 'block-start', index: 0, blockType: 'tool-call' },
  { type: 'tool-call-delta', index: 0, id: brandString(id), name, argumentsDelta: args },
  { type: 'block-end', index: 0, block: { type: 'tool-call', id: brandString(id), name, arguments: args } },
  { type: 'usage', usage: { inputTokens: 10, outputTokens: 5 } },
  { type: 'finish', reason: { kind: 'tool-calls' } },
]
const text = (value) => [
  { type: 'block-start', index: 0, blockType: 'text' },
  { type: 'text-delta', index: 0, text: value },
  { type: 'block-end', index: 0, block: { type: 'text', text: value } },
  { type: 'usage', usage: { inputTokens: 10, outputTokens: value.length } },
  { type: 'finish', reason: { kind: 'stop' } },
]

class ScriptedAdapter extends LlmAdapter {
  requests = []
  constructor(script) { super(); this.script = script }
  async resolveModel(provider, model) { return { provider, id: model, name: model } }
  async *stream(options) {
    this.requests.push(options)
    const entry = this.script.shift()
    if (!entry) throw new Error('ScriptedAdapter: script exhausted')
    for (const chunk of entry.chunks ?? entry) yield chunk
    if (entry.throws) throw new LlmError(entry.throws, 'MALFORMED_RESPONSE')
  }
}

async function harness(adapter) {
  const ctx = new Context()
  await ctx.plugin(LlmRuntime)
  await ctx.plugin(SessionStore)
  await ctx.plugin(SessionProjectionRegistry)
  await ctx.plugin(SystemPrompt, { personaPrefix: '' })
  await ctx.plugin(ToolRuntime)
  await ctx.plugin({
    inject: ['tools'],
    apply(owner) {
      owner.tools.setExecutor(new NativeToolExecutor.NativeToolExecutor(owner, () => 10))
    },
  })
  await ctx.plugin(AgentRegistry)
  await ctx.plugin(AgentLoop, { agents: [] })
  ctx.llm.registerAdapter(['mock'], adapter)
  const executed = []
  const contentOutput = {
    schema: { type: 'array', items: { type: 'json' } },
    render: (_args, value) => value,
  }
  ctx.tools.register(defineTool({
    name: 'read', description: 'read', parameters: { path: { type: 'string', required: true } },
    output: contentOutput,
    async execute(args) { executed.push(['read', args]); return [{ type: 'text', text: `body:${args.path}` }] },
  }))
  ctx.tools.register(defineTool({
    name: 'write', description: 'write', parameters: { path: { type: 'string', required: true } },
    output: contentOutput,
    async execute(args) { executed.push(['write', args]); return [{ type: 'text', text: 'ok' }] },
  }))
  return { ctx, executed }
}

function waitForIdle(ctx, agent) {
  return new Promise((resolve) => {
    const dispose = ctx.on('agent/status', ({ agent: subject, status }) => {
      if (subject === agent && status === 'idle') { dispose(); resolve() }
    })
  })
}

async function run(adapter) {
  const { ctx, executed } = await harness(adapter)
  const agent = await ctx.agentLoop.create(brandString('a1'), { provider: 'mock', model: 'mock' })
  agent.followup(createUserMessage({ content: [{ type: 'text', text: 'go' }], source: { kind: 'user' } }))
  await waitForIdle(ctx, agent)
  return { agent, events: agent.session.snapshotEvents(), executed }
}

const repairs = (events) => events.filter((event) => event.type === 'tool/result' && event.data.error?.name === 'ToolArgumentRepair')
const turnEnd = (events) => events.filter((event) => event.type === 'turn/end').at(-1)?.data.reason

// 1. malformed -> repair -> valid retry executes once
{
  const adapter = new ScriptedAdapter([
    { chunks: badCall(), throws: BAD },
    { chunks: goodCall() },
    { chunks: text('done') },
  ])
  const { events, executed } = await run(adapter)
  assert.equal(adapter.requests.length, 3)
  assert.deepEqual(executed, [['read', { path: 'a' }]])
  assert.equal(repairs(events).length, 1)
  assert.equal(turnEnd(events).kind, 'completed')
  const repaired = events.find((event) => event.type === 'assistant/message' && event.data.message.content[0]?.arguments === '{}')
  assert.ok(repaired, 'synthetic assistant message should carry {} arguments')
  // Provider pairing: the synthetic tool_use must be followed by its tool result.
  const paired = adapter.requests[1].messages
  const assistantIndex = paired.findIndex((message) => message.role === 'assistant' && message.content.some((block) => block.type === 'tool-call' && block.arguments === '{}'))
  assert.ok(assistantIndex >= 0, 'retry request should include the synthetic tool_use')
  const callId = paired[assistantIndex].content.find((block) => block.type === 'tool-call').id
  assert.equal(paired[assistantIndex + 1].role, 'tool')
  assert.equal(paired[assistantIndex + 1].toolCallId, callId)
  assert.equal(paired[assistantIndex + 1].isError, true)
  console.log('PASS 1: malformed -> repair -> valid retry executes once')
}

// 2. budget exhaustion (2 repairs, third failure ends the turn)
{
  const adapter = new ScriptedAdapter([
    { chunks: badCall(), throws: BAD },
    { chunks: badCall('read', '{"path":', 'tc-bad-2'), throws: BAD },
    { chunks: badCall('read', '{"path": }', 'tc-bad-3'), throws: BAD },
  ])
  const { events, executed } = await run(adapter)
  assert.equal(adapter.requests.length, 3)
  assert.equal(repairs(events).length, 2)
  assert.equal(executed.length, 0)
  assert.equal(turnEnd(events).kind, 'error')
  assert.equal(turnEnd(events).error.code, 'MALFORMED_RESPONSE')
  console.log('PASS 2: budget exhaustion keeps the original turn error after 2 repairs')
}

// 3. kill switch
{
  process.env.DSH_TOOL_ARG_REPAIR = '0'
  const adapter = new ScriptedAdapter([{ chunks: badCall(), throws: BAD }])
  const { events } = await run(adapter)
  delete process.env.DSH_TOOL_ARG_REPAIR
  assert.equal(adapter.requests.length, 1)
  assert.equal(repairs(events).length, 0)
  assert.equal(turnEnd(events).kind, 'error')
  console.log('PASS 3: DSH_TOOL_ARG_REPAIR=0 disables the repair')
}

// 4. a non-tool MALFORMED_RESPONSE is not repaired
{
  const adapter = new ScriptedAdapter([
    { chunks: [{ type: 'block-start', index: 0, blockType: 'text' }, { type: 'text-delta', index: 0, text: 'partial' }], throws: 'upstream SSE was not valid JSON' },
  ])
  const { events } = await run(adapter)
  assert.equal(adapter.requests.length, 1)
  assert.equal(repairs(events).length, 0)
  assert.equal(turnEnd(events).kind, 'error')
  console.log('PASS 4: non-tool MALFORMED_RESPONSE is not repaired')
}

// 5. in-band finish(error) path
{
  const adapter = new ScriptedAdapter([
    { chunks: [
      ...badCall(),
      { type: 'usage', usage: { inputTokens: 1, outputTokens: 1 } },
      { type: 'finish', reason: { kind: 'error', failure: { code: 'MALFORMED_RESPONSE', message: BAD } } },
    ] },
    { chunks: goodCall('read', '{"path":"b"}', 'tc-good-2') },
    { chunks: text('ok') },
  ])
  const { events } = await run(adapter)
  assert.equal(adapter.requests.length, 3)
  assert.equal(repairs(events).length, 1)
  assert.equal(turnEnd(events).kind, 'completed')
  console.log('PASS 5: in-band finish(error) is repaired too')
}

// 6. a valid sibling is not executed either; both calls get an error result
{
  const twoCalls = [
    { type: 'block-start', index: 0, blockType: 'tool-call' },
    { type: 'tool-call-delta', index: 0, id: brandString('tc-read'), name: 'read', argumentsDelta: '{"path":"a"}' },
    { type: 'block-end', index: 0, block: { type: 'tool-call', id: brandString('tc-read'), name: 'read', arguments: '{"path":"a"}' } },
    { type: 'block-start', index: 1, blockType: 'tool-call' },
    { type: 'tool-call-delta', index: 1, id: brandString('tc-write'), name: 'write', argumentsDelta: '{"path":"a"}{"path":"b"}' },
  ]
  const adapter = new ScriptedAdapter([
    { chunks: twoCalls, throws: BAD },
    { chunks: text('stopped') },
  ])
  const { events, executed } = await run(adapter)
  assert.equal(executed.length, 0)
  assert.equal(repairs(events).length, 2)
  assert.equal(turnEnd(events).kind, 'completed')
  console.log('PASS 6: a mixed valid/invalid batch is not partially executed')
}

// 7. budget resets on a new user turn
{
  const adapter = new ScriptedAdapter([
    { chunks: badCall(), throws: BAD },
    { chunks: goodCall() },
    { chunks: text('first') },
    { chunks: badCall('read', '{"path":', 'tc-bad-4'), throws: BAD },
    { chunks: goodCall('read', '{"path":"c"}', 'tc-good-3') },
    { chunks: text('second') },
  ])
  const { ctx, executed } = await harness(adapter)
  const agent = await ctx.agentLoop.create(brandString('a1'), { provider: 'mock', model: 'mock' })
  agent.followup(createUserMessage({ content: [{ type: 'text', text: 'one' }], source: { kind: 'user' } }))
  await waitForIdle(ctx, agent)
  agent.followup(createUserMessage({ content: [{ type: 'text', text: 'two' }], source: { kind: 'user' } }))
  await waitForIdle(ctx, agent)
  assert.equal(adapter.requests.length, 6)
  assert.equal(executed.length, 2)
  assert.equal(repairs(agent.session.snapshotEvents()).length, 2)
  console.log('PASS 7: repair budget resets on each new user turn')
}

// 8. DSH_TOOL_ARG_REPAIR_MAX=1 allows exactly one repair
{
  process.env.DSH_TOOL_ARG_REPAIR_MAX = '1'
  const adapter = new ScriptedAdapter([
    { chunks: badCall(), throws: BAD },
    { chunks: badCall('read', '{"path":', 'tc-bad-5'), throws: BAD },
  ])
  const { events } = await run(adapter)
  delete process.env.DSH_TOOL_ARG_REPAIR_MAX
  assert.equal(adapter.requests.length, 2)
  assert.equal(repairs(events).length, 1)
  assert.equal(turnEnd(events).kind, 'error')
  console.log('PASS 8: DSH_TOOL_ARG_REPAIR_MAX overrides the per-turn budget')
}

// 9. max-tokens truncation leaves an unfinished call; it is repaired, not executed
{
  const truncated = [
    { type: 'block-start', index: 0, blockType: 'tool-call' },
    { type: 'tool-call-delta', index: 0, id: brandString('tc-trunc'), name: 'read', argumentsDelta: '{"path":"a' },
    { type: 'usage', usage: { inputTokens: 10, outputTokens: 5 } },
    { type: 'finish', reason: { kind: 'max-tokens' } },
  ]
  const adapter = new ScriptedAdapter([
    { chunks: truncated },
    { chunks: goodCall('read', '{"path":"d"}', 'tc-good-4') },
    { chunks: text('done') },
  ])
  const { events, executed } = await run(adapter)
  assert.equal(adapter.requests.length, 3)
  assert.deepEqual(executed, [['read', { path: 'd' }]])
  const repair = repairs(events)
  assert.equal(repair.length, 1)
  assert.equal(repair[0].data.error.code, 'TRUNCATED')
  assert.equal(turnEnd(events).kind, 'completed')
  const synthetic = events.find((event) => event.type === 'assistant/message' && event.data.message.content.some((block) => block.type === 'tool-call' && block.arguments === '{}'))
  assert.ok(synthetic, 'truncated call should be committed with {} arguments')
  const paired = adapter.requests[1].messages
  const assistantIndex = paired.findIndex((message) => message.role === 'assistant' && message.content.some((block) => block.type === 'tool-call' && block.arguments === '{}'))
  assert.ok(assistantIndex >= 0, 'retry request should include the reconstructed tool_use')
  const callId = paired[assistantIndex].content.find((block) => block.type === 'tool-call').id
  assert.equal(paired[assistantIndex + 1].role, 'tool')
  assert.equal(paired[assistantIndex + 1].toolCallId, callId)
  console.log('PASS 9: max-tokens truncation is repaired and the call is not executed')
}

// 10. max-tokens without a tool call keeps the original turn outcome
{
  const truncatedText = [
    { type: 'block-start', index: 0, blockType: 'text' },
    { type: 'text-delta', index: 0, text: 'partial answer' },
    { type: 'usage', usage: { inputTokens: 10, outputTokens: 5 } },
    { type: 'finish', reason: { kind: 'max-tokens' } },
  ]
  const adapter = new ScriptedAdapter([{ chunks: truncatedText }])
  const { events } = await run(adapter)
  assert.equal(adapter.requests.length, 1)
  assert.equal(repairs(events).length, 0)
  assert.equal(turnEnd(events).kind, 'max-tokens')
  console.log('PASS 10: text-only max-tokens is not turned into a repair')
}

// 11. the repair budget also bounds max-tokens retries
{
  const truncated = (id) => [
    { type: 'block-start', index: 0, blockType: 'tool-call' },
    { type: 'tool-call-delta', index: 0, id: brandString(id), name: 'read', argumentsDelta: '{"path":"a' },
    { type: 'usage', usage: { inputTokens: 10, outputTokens: 5 } },
    { type: 'finish', reason: { kind: 'max-tokens' } },
  ]
  const adapter = new ScriptedAdapter([
    { chunks: truncated('tc-t1') },
    { chunks: truncated('tc-t2') },
    { chunks: truncated('tc-t3') },
  ])
  const { events, executed } = await run(adapter)
  assert.equal(adapter.requests.length, 3)
  assert.equal(repairs(events).length, 2)
  assert.equal(executed.length, 0)
  assert.equal(turnEnd(events).kind, 'max-tokens')
  console.log('PASS 11: max-tokens repairs share the per-turn budget')
}

console.log('\nAll L4 checks passed.')
