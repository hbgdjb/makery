import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { SkillsBridge } from '../lib/skills/index.js';

const b64 = (value) => Buffer.from(value, 'utf8').toString('base64');

function skillMd(name, description = 'Use this skill for tests.') {
  return `---\nname: ${name}\ndescription: ${description}\nversion: 1\n---\n\n# Steps\n\n1. Do the thing.\n`;
}

async function makeHome(t) {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'dsh-skills-'));
  t.after(async () => {
    await rm(dir, { recursive: true, force: true });
  });
  return dir;
}

function makeBridge(dshHome, builtinDir = false) {
  return new SkillsBridge({}, { dshHome, builtinDir, log: () => undefined });
}

async function installSkill(bridge, name, extra = []) {
  return bridge.install({
    entries: [
      { path: 'SKILL.md', contentBase64: b64(skillMd(name)) },
      ...extra,
    ],
  });
}

test('installs a skill with scripts and lists it as enabled user content', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  const result = await installSkill(bridge, 'hello-skill', [
    { path: 'scripts/run.sh', contentBase64: b64('echo hi\n') },
    { path: 'assets/note.txt', contentBase64: b64('note') },
  ]);
  assert.equal(result.slug, 'hello-skill');
  assert.equal(result.fileCount, 3);

  const listed = await bridge.list();
  assert.equal(listed.restartRequired, false);
  const summary = listed.skills.find((skill) => skill.slug === 'hello-skill');
  assert.ok(summary);
  assert.equal(summary.enabled, true);
  assert.equal(summary.source, 'user');
  assert.equal(summary.valid, true);
  assert.equal(summary.fileCount, 3);
  assert.match(summary.description, /Use this skill/);

  const detail = await bridge.read({ slug: 'hello-skill' });
  assert.match(detail.skillMd, /name: hello-skill/);
  const script = detail.files.find((file) => file.path === 'scripts/run.sh');
  assert.ok(script);
  assert.equal(script.text, 'echo hi\n');
});

test('strips a common top-level zip directory', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  const result = await bridge.install({
    entries: [
      { path: 'project/SKILL.md', contentBase64: b64(skillMd('wrapped-skill')) },
      { path: 'project/scripts/a.sh', contentBase64: b64('echo a\n') },
    ],
  });
  assert.equal(result.slug, 'wrapped-skill');
  assert.ok(result.warnings.some((warning) => warning.includes('project/')));
});

test('rejects path traversal, absolute paths, backslashes, and deep nesting', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  const bad = [
    '../evil.txt',
    '/etc/passwd',
    'C:/windows/system32/x',
    'scripts\\run.sh',
    'a/b/c/d/e/f/g.txt',
  ];
  for (const badPath of bad) {
    await assert.rejects(
      bridge.install({
        entries: [
          { path: 'SKILL.md', contentBase64: b64(skillMd('safe-skill')) },
          { path: badPath, contentBase64: b64('x') },
        ],
      }),
      /路径|层级|反斜杠/,
    );
  }
});

test('rejects missing SKILL.md, invalid frontmatter, and bad base64', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  await assert.rejects(
    bridge.install({ entries: [{ path: 'index.md', contentBase64: b64('x') }] }),
    /SKILL\.md/,
  );
  await assert.rejects(
    bridge.install({
      entries: [{ path: 'SKILL.md', contentBase64: b64('---\nname: Bad_Name\ndescription: x\n---\n') }],
    }),
    /不合法/,
  );
  await assert.rejects(
    bridge.install({
      entries: [{ path: 'SKILL.md', contentBase64: b64('---\nname: ok-name\n---\n') }],
    }),
    /description/,
  );
  await assert.rejects(
    bridge.install({
      entries: [{ path: 'SKILL.md', contentBase64: 'not-base64!!' }],
    }),
    /base64/,
  );
});

test('rejects oversized single files and descriptions', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  const big = Buffer.alloc(512 * 1024 + 1, 0x61).toString('base64');
  await assert.rejects(
    bridge.install({
      entries: [
        { path: 'SKILL.md', contentBase64: b64(skillMd('big-skill')) },
        { path: 'assets/big.bin', contentBase64: big },
      ],
    }),
    /上限/,
  );
  await assert.rejects(
    bridge.install({
      entries: [
        {
          path: 'SKILL.md',
          contentBase64: b64(skillMd('long-desc', 'x'.repeat(501))),
        },
      ],
    }),
    /description/,
  );
});

test('conflicts unless overwrite is explicit', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  await installSkill(bridge, 'same-skill');
  await assert.rejects(installSkill(bridge, 'same-skill'), /已存在/);

  const overwritten = await bridge.install({
    entries: [
      {
        path: 'SKILL.md',
        contentBase64: b64(skillMd('same-skill', 'Replaced description.')),
      },
    ],
    overwrite: true,
  });
  assert.equal(overwritten.slug, 'same-skill');
  const detail = await bridge.read({ slug: 'same-skill' });
  assert.equal(detail.description, 'Replaced description.');
});

test('disable moves the directory out of the scan root and enable restores it', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  await installSkill(bridge, 'toggle-skill');

  assert.deepEqual(await bridge.setEnabled({ slug: 'toggle-skill', enabled: false }), {
    slug: 'toggle-skill',
    enabled: false,
  });
  assert.equal(await readFile(path.join(home, 'skills', 'toggle-skill', 'SKILL.md')).then(() => true, () => false), false);
  assert.equal(
    await readFile(path.join(home, 'skills-off', 'toggle-skill', 'SKILL.md')).then(() => true, () => false),
    true,
  );
  const disabled = (await bridge.list()).skills.find((skill) => skill.slug === 'toggle-skill');
  assert.equal(disabled.enabled, false);

  await bridge.setEnabled({ slug: 'toggle-skill', enabled: true });
  const enabled = (await bridge.list()).skills.find((skill) => skill.slug === 'toggle-skill');
  assert.equal(enabled.enabled, true);
});

test('save creates, renames, and deletes skills', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);

  const created = await bridge.save({ skillMd: skillMd('draft-skill') });
  assert.equal(created.slug, 'draft-skill');

  const renamed = await bridge.save({
    slug: 'draft-skill',
    skillMd: skillMd('final-skill'),
  });
  assert.equal(renamed.slug, 'final-skill');
  await assert.rejects(bridge.read({ slug: 'draft-skill' }), /不存在/);

  await bridge.delete({ slug: 'final-skill' });
  await assert.rejects(bridge.read({ slug: 'final-skill' }), /不存在/);
});

test('export round-trips entries and validate previews them', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  await installSkill(bridge, 'export-skill', [
    { path: 'scripts/a.sh', contentBase64: b64('echo a\n') },
  ]);

  const exported = await bridge.export({ slug: 'export-skill' });
  assert.equal(exported.name, 'export-skill');
  const paths = exported.entries.map((entry) => entry.path).sort();
  assert.deepEqual(paths, ['SKILL.md', 'scripts/a.sh']);

  const preview = await bridge.validate({ entries: exported.entries });
  assert.equal(preview.ok, true);
  assert.equal(preview.preview.name, 'export-skill');
  assert.equal(preview.preview.fileCount, 2);

  const invalid = await bridge.validate({ entries: [{ path: '../x', contentBase64: b64('x') }] });
  assert.equal(invalid.ok, false);
  assert.ok(invalid.errors.length > 0);
});

test('seeds packaged built-ins once and does not overwrite edits', async (t) => {
  const home = await makeHome(t);
  const builtinDir = path.join(home, 'builtin-source');
  await mkdir(path.join(builtinDir, 'seed-skill'), { recursive: true });
  await writeFile(
    path.join(builtinDir, 'seed-skill', 'SKILL.md'),
    skillMd('seed-skill', 'Packaged built-in.'),
    'utf8',
  );

  const first = makeBridge(home, builtinDir);
  const seeded = (await first.list()).skills.find((skill) => skill.slug === 'seed-skill');
  assert.ok(seeded);
  assert.equal(seeded.source, 'builtin');

  // User edits survive a new gateway instance.
  const target = path.join(home, 'skills', 'seed-skill', 'SKILL.md');
  await writeFile(target, skillMd('seed-skill', 'User edited text.'), 'utf8');
  const second = makeBridge(home, builtinDir);
  const after = (await second.list()).skills.find((skill) => skill.slug === 'seed-skill');
  assert.match(after.description, /User edited/);

  // Deleting a built-in tombstones it so it is not resurrected.
  await second.delete({ slug: 'seed-skill' });
  const third = makeBridge(home, builtinDir);
  assert.equal((await third.list()).skills.some((skill) => skill.slug === 'seed-skill'), false);
});

test('accepts block scalar descriptions used by upstream skills', async (t) => {
  const home = await makeHome(t);
  const bridge = makeBridge(home);
  const md = '---\nname: block-desc\ndescription: |\n  第一行说明。\n  第二行说明。\n---\n\n# Body\n';
  const result = await bridge.install({
    entries: [{ path: 'SKILL.md', contentBase64: b64(md) }],
  });
  assert.equal(result.slug, 'block-desc');
  const detail = await bridge.read({ slug: 'block-desc' });
  assert.match(detail.description, /第一行说明/);
});

test('invalid skills remain listed with an error so they can be removed', async (t) => {
  const home = await makeHome(t);
  await mkdir(path.join(home, 'skills', 'broken-skill'), { recursive: true });
  await writeFile(path.join(home, 'skills', 'broken-skill', 'SKILL.md'), 'no frontmatter\n', 'utf8');
  const bridge = makeBridge(home);
  const summary = (await bridge.list()).skills.find((skill) => skill.slug === 'broken-skill');
  assert.ok(summary);
  assert.equal(summary.valid, false);
  assert.match(summary.error, /frontmatter/);
});
