#!/usr/bin/env node
/**
 * Unit test for the P1 deferred-tool plugin against mocked services.
 * Usage (Node >= 24, from the repo):
 *   node tools/p1/test_deferred.mjs
 */
import { apply } from "../../../dsh-runtime-build/runtime/dsh/node_modules/@deepseek-ai/dsh-tools/lib/deferred.js";

const definitions = [
  { name: "workflow", description: "Run a JavaScript subagent orchestration", parameters: { type: "object", additionalProperties: true }, deferLoading: true },
  { name: "schedule_create", description: "Create a scheduled task", parameters: { type: "object", additionalProperties: true }, deferLoading: true },
  { name: "read", description: "Read a text file", parameters: { type: "object", additionalProperties: true }, deferLoading: false }
];

const registered = [];
const executed = [];
let capturedSection;
const ctx = {
  tools: {
    register(definition) {
      registered.push(definition);
      return () => undefined;
    },
    definitions() {
      return definitions;
    },
    async execute(input) {
      executed.push(input);
      const call = input.calls[0];
      return {
        results: [{ callId: call.id, result: { content: [{ type: "text", text: `${call.name.toUpperCase()}_OK` }], isError: false } }],
        additionalContexts: [],
        concluded: false
      };
    }
  },
  systemPrompt: {
    section(section) {
      capturedSection = section;
    }
  }
};

apply(ctx);

const search = registered.find((tool) => tool.name === "tool_search");
const call = registered.find((tool) => tool.name === "tool_call");
if (!search || !call) throw new Error("plugin did not register tool_search/tool_call");

const exec = { callId: "c1", agent: {}, signal: new AbortController().signal };

const selected = await search.execute({ query: "select:workflow" }, exec);
if (selected.count !== 1 || selected.names[0] !== "workflow") throw new Error(`bad select result: ${JSON.stringify(selected)}`);
if (!selected.text.includes("Run a JavaScript subagent orchestration")) throw new Error("schema text missing description");

const keyword = await search.execute({ query: "schedule" }, exec);
if (keyword.count !== 1 || keyword.names[0] !== "schedule_create") throw new Error("keyword search failed");

const empty = await search.execute({ query: "" }, exec);
if (empty.count !== 2 || empty.names.length !== 2) throw new Error("default result should list every deferred tool");

const nested = await call.execute({ name: "workflow", input: {} }, exec);
if (nested.text !== "WORKFLOW_OK") throw new Error(`nested call result: ${JSON.stringify(nested)}`);
if (executed.length !== 1 || executed[0].calls[0].name !== "workflow") throw new Error("nested execute did not target workflow");

let rejected = false;
try {
  await call.execute({ name: "read", input: {} }, exec);
} catch (error) {
  rejected = String(error.message).includes("not a deferred tool");
}
if (!rejected) throw new Error("resident tool should be rejected by tool_call");

const sectionText = capturedSection.text({ scope: {} });
if (!sectionText.includes("tool_search") || !sectionText.includes("workflow") || !sectionText.includes("schedule_create")) throw new Error(`bad section: ${sectionText}`);
if (sectionText.includes("read")) throw new Error("resident tool leaked into deferred listing");

console.log("P1 deferred-tool plugin unit test OK");
