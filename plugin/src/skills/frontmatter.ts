/**
 * Focused SKILL.md frontmatter reader.
 *
 * DSH itself parses frontmatter with the full `yaml` package and skips any
 * skill whose `name`/`description` are missing. The gateway does not want a
 * runtime `yaml` dependency, so this module implements the YAML subset skills
 * actually use (top-level scalar keys, quoted values, comments, and `|`/`>`
 * block scalars) and mirrors DSH's required-field rules.
 */

/** DSH's public skill-name grammar: lowercase kebab-case. */
export const SKILL_NAME_PATTERN = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

/** Longest skill name DSH accepts through `isSkillName` boundaries. */
export const MAX_SKILL_NAME_LENGTH = 64;

/** Catalog entries are truncated at 500 characters by dsh-tool-skill. */
export const MAX_DESCRIPTION_LENGTH = 500;

const LEGACY_INVOCATION_KEYS = ['disableModelInvocation', 'modelInvocable', 'userInvocable'];

export interface SkillFrontmatter {
  name: string;
  description: string;
  whenToUse?: string;
  version?: string;
  /** Top-level scalar values as written, for diagnostics. */
  fields: Record<string, string>;
  /** Markdown body after the closing `---`. */
  body: string;
}

export type FrontmatterResult =
  | { ok: true; value: SkillFrontmatter }
  | { ok: false; error: string };

type Scalar =
  | { kind: 'string'; value: string }
  | { kind: 'other'; text: string }
  | { kind: 'block'; text: string };

/** Parse a SKILL.md document and enforce the fields DSH requires. */
export function parseSkillMarkdown(raw: string): FrontmatterResult {
  const text = raw.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  const lines = text.split('\n');
  if (lines[0] !== '---') {
    return { ok: false, error: 'SKILL.md 必须以 YAML frontmatter 开头（第一行是 ---）' };
  }
  let closing = -1;
  for (let index = 1; index < lines.length; index += 1) {
    if (lines[index] === '---') {
      closing = index;
      break;
    }
  }
  if (closing < 0) return { ok: false, error: 'frontmatter 缺少结束的 ---' };

  const parsed = parseYamlSubset(lines.slice(1, closing).join('\n'));
  if (!parsed.ok) return parsed;

  const fields: Record<string, string> = {};
  for (const [key, value] of Object.entries(parsed.values)) {
    const text = value.kind === 'other' ? value.text : scalarText(value);
    if (text !== undefined) fields[key] = text;
  }

  const legacy = LEGACY_INVOCATION_KEYS.find((key) => Object.hasOwn(parsed.values, key));
  if (legacy !== undefined) {
    const canonical =
      legacy === 'userInvocable' ? 'user-invocable' : 'disable-model-invocation';
    return { ok: false, error: `frontmatter 字段 "${legacy}" 已废弃，请改用 "${canonical}"` };
  }

  const name = scalarText(parsed.values.name);
  if (name === undefined || name.length === 0) {
    return { ok: false, error: 'frontmatter 缺少必填字段 name' };
  }
  if (!SKILL_NAME_PATTERN.test(name)) {
    return {
      ok: false,
      error: `技能名 "${name}" 不合法：只能使用小写字母、数字和连字符（如 pdf-report）`,
    };
  }
  if (name.length > MAX_SKILL_NAME_LENGTH) {
    return { ok: false, error: `技能名过长（最多 ${MAX_SKILL_NAME_LENGTH} 个字符）` };
  }

  const rawDescription = scalarText(parsed.values.description);
  if (rawDescription === undefined || rawDescription.trim().length === 0) {
    return { ok: false, error: 'frontmatter 缺少必填字段 description' };
  }
  const description = rawDescription.replace(/\s+/g, ' ').trim();
  if (description.length > MAX_DESCRIPTION_LENGTH) {
    return {
      ok: false,
      error: `description 超过 ${MAX_DESCRIPTION_LENGTH} 字符（当前 ${description.length}）`,
    };
  }

  const whenToUseText = scalarText(parsed.values.whenToUse);
  const whenToUse =
    whenToUseText !== undefined && whenToUseText.trim().length > 0
      ? whenToUseText.trim()
      : undefined;

  const versionValue = parsed.values.version;
  const version =
    versionValue === undefined
      ? undefined
      : versionValue.kind === 'other'
        ? versionValue.text
        : scalarText(versionValue);

  return {
    ok: true,
    value: {
      name,
      description,
      ...(whenToUse === undefined ? {} : { whenToUse }),
      ...(version === undefined ? {} : { version }),
      fields,
      body: lines.slice(closing + 1).join('\n').trim(),
    },
  };
}

interface YamlSubset {
  values: Record<string, Scalar>;
}

type YamlResult = { ok: true; values: Record<string, Scalar> } | { ok: false; error: string };

/** Parse top-level `key: value` pairs, tolerating nested blocks we do not use. */
function parseYamlSubset(text: string): YamlResult {
  const values: Record<string, Scalar> = {};
  const lines = text.split('\n');
  let index = 0;
  while (index < lines.length) {
    const line = lines[index] ?? '';
    const trimmed = line.trim();
    if (trimmed.length === 0 || trimmed.startsWith('#')) {
      index += 1;
      continue;
    }
    const indent = line.length - line.trimStart().length;
    if (indent > 0) {
      return { ok: false, error: `frontmatter 第 ${index + 2} 行缩进无效` };
    }
    const match = /^([A-Za-z0-9_.-]+)\s*:\s*(.*)$/.exec(line);
    if (match === null) {
      return { ok: false, error: `frontmatter 第 ${index + 2} 行不是 key: value` };
    }
    const key = match[1] ?? '';
    if (Object.hasOwn(values, key)) {
      return { ok: false, error: `frontmatter 字段 "${key}" 重复` };
    }
    const rest = (match[2] ?? '').trim();
    index += 1;

    const blockMatch = /^([|>])([+-]?)$/.exec(rest);
    if (blockMatch !== null) {
      const folded = blockMatch[1] === '>';
      const collected: string[] = [];
      let commonIndent = Number.POSITIVE_INFINITY;
      while (index < lines.length) {
        const next = lines[index] ?? '';
        if (next.trim().length === 0) {
          collected.push('');
          index += 1;
          continue;
        }
        const nextIndent = next.length - next.trimStart().length;
        if (nextIndent === 0) break;
        commonIndent = Math.min(commonIndent, nextIndent);
        collected.push(next);
        index += 1;
      }
      const stripped = collected
        .map((entry) => (entry.length === 0 ? '' : entry.slice(commonIndent)))
        .join('\n')
        .replace(/\n+$/, '');
      values[key] = {
        kind: 'block',
        text: folded ? stripped.replace(/\n(?!\n)/g, ' ') : stripped,
      };
      continue;
    }

    if (rest.length === 0) {
      // Nested mapping/sequence. We only need to know it exists; consume the
      // indented block so it cannot be mistaken for a top-level key.
      let sawIndented = false;
      while (index < lines.length) {
        const next = lines[index] ?? '';
        if (next.trim().length === 0) {
          index += 1;
          continue;
        }
        if (next.length - next.trimStart().length === 0) break;
        sawIndented = true;
        index += 1;
      }
      values[key] = { kind: 'other', text: sawIndented ? '[nested]' : '' };
      continue;
    }

    values[key] = parseScalar(rest);
  }
  return { ok: true, values };
}

function parseScalar(raw: string): Scalar {
  const value = stripInlineComment(raw).trim();
  if (value.length === 0) return { kind: 'string', value: '' };
  if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
    try {
      const decoded: unknown = JSON.parse(value);
      if (typeof decoded === 'string') return { kind: 'string', value: decoded };
    } catch {
      // Fall through to a conservative unquote.
    }
    return { kind: 'string', value: value.slice(1, -1) };
  }
  if (value.startsWith("'") && value.endsWith("'") && value.length >= 2) {
    return { kind: 'string', value: value.slice(1, -1).replaceAll("''", "'") };
  }
  if (/^(true|false|null|~|-?\d+(?:\.\d+)?|0x[0-9a-fA-F]+)$/.test(value)) {
    return { kind: 'other', text: value };
  }
  return { kind: 'string', value };
}

function scalarText(value: Scalar | undefined): string | undefined {
  if (value === undefined) return undefined;
  if (value.kind === 'string') return value.value;
  if (value.kind === 'block') return value.text;
  return undefined;
}

/** Remove a YAML comment that starts outside quotes and after whitespace. */
function stripInlineComment(value: string): string {
  let quote: '"' | "'" | undefined;
  for (let index = 0; index < value.length; index += 1) {
    const char = value[index];
    if (quote !== undefined) {
      if (quote === '"' && char === '\\') index += 1;
      else if (char === quote) quote = undefined;
      continue;
    }
    if (char === '"' || char === "'") {
      quote = char;
      continue;
    }
    if (char === '#' && (index === 0 || /\s/.test(value[index - 1] ?? ''))) {
      return value.slice(0, index);
    }
  }
  return value;
}
