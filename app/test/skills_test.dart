import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dsh_mobile/core/skills/skill_archive.dart';
import 'package:dsh_mobile/core/skills/skill_models.dart';
import 'package:flutter_test/flutter_test.dart';

String _md(String name) =>
    '---\nname: $name\ndescription: Test skill.\n---\n\n# Steps\n\n1. Do it.\n';

Map<String, dynamic> _entry(String path, String text) => {
  'path': path,
  'contentBase64': base64Encode(utf8.encode(text)),
};

void main() {
  test('parses skill summaries from gateway JSON', () {
    final skill = SkillSummary.fromJson({
      'slug': 'docx-report',
      'name': 'docx-report',
      'description': 'Word 报告',
      'version': '1',
      'enabled': true,
      'source': 'builtin',
      'fileCount': 3,
      'size': 2048,
      'updatedAt': 1760000000000,
      'valid': true,
    });
    expect(skill.slug, 'docx-report');
    expect(skill.builtin, isTrue);
    expect(skill.enabled, isTrue);
    expect(skill.fileCount, 3);
    expect(skill.valid, isTrue);
    expect(formatSkillBytes(2048), '2 KB');
  });

  test('strips frontmatter before Markdown rendering', () {
    expect(skillMarkdownBody(_md('demo')), '# Steps\n\n1. Do it.');
    expect(skillMarkdownBody('no frontmatter'), 'no frontmatter');
  });

  test('zip round-trips entries and preserves content', () {
    final bytes = encodeSkillZip([
      _entry('SKILL.md', _md('round-trip')),
      _entry('scripts/a.sh', 'echo a\n'),
    ]);
    final package = decodeSkillZip(Uint8List.fromList(bytes));
    expect(package.fileCount, 2);
    final skillMd = package.entries.firstWhere(
      (entry) => entry['path'] == 'SKILL.md',
    );
    expect(utf8.decode(base64Decode(skillMd['contentBase64'] as String)),
        contains('round-trip'));
  });

  test('strips one wrapping top-level folder', () {
    final bytes = encodeSkillZip([
      _entry('package/SKILL.md', _md('wrapped-import')),
      _entry('package/scripts/a.sh', 'echo a\n'),
    ]);
    final package = decodeSkillZip(Uint8List.fromList(bytes));
    final paths = package.entries.map((entry) => entry['path']).toList();
    expect(paths, contains('SKILL.md'));
    expect(paths, contains('scripts/a.sh'));
  });

  test('skips system files and rejects packages without SKILL.md', () {
    final bytes = encodeSkillZip([
      _entry('SKILL.md', _md('with-junk')),
      _entry('__MACOSX/._SKILL.md', 'junk'),
    ]);
    final package = decodeSkillZip(Uint8List.fromList(bytes));
    expect(package.fileCount, 1);

    final missing = encodeSkillZip([_entry('README.md', 'no skill')]);
    expect(
      () => decodeSkillZip(Uint8List.fromList(missing)),
      throwsA(isA<SkillImportException>()),
    );
  });

  test('rejects path traversal inside a zip', () {
    final archive = Archive();
    final data = Uint8List.fromList(utf8.encode(_md('evil')));
    archive.addFile(ArchiveFile('SKILL.md', data.length, data));
    final evil = Uint8List.fromList(utf8.encode('x'));
    archive.addFile(ArchiveFile('../evil.txt', evil.length, evil));
    final encoded = ZipEncoder().encode(archive);
    expect(
      () => decodeSkillZip(Uint8List.fromList(encoded!)),
      throwsA(isA<SkillImportException>()),
    );
  });
}
