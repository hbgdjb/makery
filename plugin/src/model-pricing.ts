/**
 * Model pricing for the usage panel.
 *
 * Policy: only official model vendors are priced. Relay/aggregation services
 * (Open Design, OpenRouter, 302.AI, SiliconFlow, ...), subscription coding
 * plans, and free gateways (Agnes) are deliberately unpriced, so their usage
 * rows show 「未定价」 instead of a made-up number.
 *
 * Prices are CNY per 1M tokens. `pricing-catalog.ts` is generated from
 * ai-model-pricing-2026-11-26.csv (222 models / 28 vendors); USD rows were
 * converted at 6.678179 (open.er-api.com, 2026-11-25). Model keys are
 * normalized (lowercase, punctuation removed), so an upstream id such as
 * `gpt-6.2-astra`, `Claude Opus 5.5`, or `minimax-m3.1-flash` matches the
 * catalog entry for its display name.
 *
 * DeepSeek's official page (https://api-docs.deepseek.com/quick_start/pricing)
 * publishes USD and halves prices off-peak; the catalog uses the low-period
 * rates, so peak hours are roughly 2x higher. DeepSeek aliases below cover the
 * API ids that do not appear as display names in the CSV.
 *
 * Built-in local runtimes (`local`, `dsh-local`, Ollama, LM Studio, vLLM,
 * llama.cpp, Xinference) are free and priced at 0. Providers with no separate
 * cache-write fee use cacheWrite 0; catalog rows without a cache-write note
 * leave it undefined and fall back to the input price.
 */
import { VENDOR_MODELS, type CatalogPrice } from './pricing-catalog.js';

export type ModelPrice = CatalogPrice;

export const USD_CNY_RATE = 6.678179;

const ZERO_PRICE: ModelPrice = { input: 0, cacheRead: 0, cacheWrite: 0, output: 0 };

/** DSH provider ids that run a model locally at no token cost. */
const LOCAL_PROVIDERS = new Set([
  'local',
  'dsh-local',
  'ollama',
  'lmstudio',
  'vllm',
  'llamacpp',
  'xinference',
]);

/**
 * Relay, aggregation, hosting and subscription-plan providers. They either do
 * not publish a per-token price or bill through their own credits/plans.
 */
const UNPRICED_PROVIDERS = new Set([
  'open-design',
  'openrouter',
  'opencode',
  'siliconflow',
  'ppio',
  '302ai',
  'aihubmix',
  'dmxapi',
  'modelscope',
  'vercel',
  'github-models',
  'groq',
  'cerebras',
  'together',
  'fireworks',
  'deepinfra',
  'novita',
  'baseten',
  'huggingface',
  'agnes',
  'kimi-coding',
  'zhipu-coding',
  'custom',
]);

/** Provider id from the app's built-in presets -> catalog vendor key. */
const PROVIDER_VENDOR: Record<string, string> = {
  openai: 'OpenAI',
  anthropic: 'Anthropic',
  gemini: 'Google',
  google: 'Google',
  xai: 'xAI',
  mistral: 'Mistral',
  deepseek: 'DeepSeek',
  dashscope: 'Alibaba',
  moonshot: 'Moonshot',
  zhipu: 'Zhipu',
  zai: 'Zhipu',
  volcengine: 'ByteDance',
  'tencent-tokenhub': 'Tencent',
  minimax: 'MiniMax',
  qianfan: 'Baidu',
  xiaomi: 'Xiaomi',
  stepfun: 'StepFun',
  sensenova: 'SenseTime',
  spark: 'iFlytek',
  yi: '01.AI',
  baichuan: 'Baichuan',
  'ant-ling': 'AntLing',
  nvidia: 'NVIDIA',
  meta: 'Meta',
  microsoft: 'Microsoft',
  amazon: 'Amazon',
  cohere: 'Cohere',
  ai21: 'AI21',
  perplexity: 'Perplexity',
  'thinking-machines': 'ThinkingMachines',
};

const DEEPSEEK_FLASH_LOW: ModelPrice = {
  input: 1.0017,
  cacheRead: 0.02,
  cacheWrite: 0,
  output: 4.0069,
};
const DEEPSEEK_PRO_LOW: ModelPrice = {
  input: 4.4076,
  cacheRead: 0.1469,
  cacheWrite: 0,
  output: 13.2228,
};

/**
 * API ids / legacy preset names that are absent from the CSV display names.
 * `deepseek-chat` and `deepseek-reasoner` are still offered by the app's
 * DeepSeek preset; map them to the current Flash/Pro routes so the panel does
 * not leave that preset permanently unpriced. They are compatibility aliases,
 * not upstream-documented ids.
 */
const VENDOR_ALIASES: Record<string, ModelPrice> = {
  'DeepSeek|deepseekflash': DEEPSEEK_FLASH_LOW,
  // The CSV's retired V4 Flash row still lists cache 0.01 USD; the official
  // page says the alias is served by V4.1 Flash at the Flash price.
  'DeepSeek|deepseekv4flash': DEEPSEEK_FLASH_LOW,
  'DeepSeek|deepseekchat': DEEPSEEK_FLASH_LOW,
  'DeepSeek|deepseekreasoner': DEEPSEEK_PRO_LOW,
};

function normalizeModelKey(model: string): string {
  return model.toLowerCase().replace(/[^a-z0-9]/g, '');
}

export function pricingConfigured(): boolean {
  return Object.keys(VENDOR_MODELS).length > 0;
}

export function priceFor(provider: string, model: string): ModelPrice | null {
  const providerKey = provider.trim().toLowerCase();
  const modelKey = normalizeModelKey(model);
  if (!modelKey) return null;
  if (LOCAL_PROVIDERS.has(providerKey)) return ZERO_PRICE;
  if (UNPRICED_PROVIDERS.has(providerKey)) return null;
  const vendor = PROVIDER_VENDOR[providerKey];
  if (!vendor) return null;
  const alias = VENDOR_ALIASES[`${vendor}|${modelKey}`];
  if (alias) return alias;
  return VENDOR_MODELS[vendor]?.[modelKey] ?? null;
}

export interface UsageTokens {
  uncachedInputTokens: number;
  outputTokens: number;
  cacheReadTokens: number;
  cacheWriteTokens: number;
}

/** Estimated CNY cost, or null when this route has no configured price. */
export function estimateCost(
  provider: string,
  model: string,
  usage: UsageTokens,
): number | null {
  const price = priceFor(provider, model);
  if (!price) return null;
  const cacheRead = price.cacheRead ?? price.input;
  const cacheWrite = price.cacheWrite ?? price.input;
  const amount =
    usage.uncachedInputTokens * price.input +
    usage.cacheReadTokens * cacheRead +
    usage.cacheWriteTokens * cacheWrite +
    usage.outputTokens * price.output;
  return amount / 1_000_000;
}
