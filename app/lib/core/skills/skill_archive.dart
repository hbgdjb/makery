/// Zip import/export for skill packages.
///
/// The phone only unzips and base64-encodes entries; the gateway re-validates
/// every path, size, and frontmatter field before writing anything.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class SkillImportException implements Exception {
  SkillImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SkillPackage {
  const SkillPackage({
    required this.entries,
    required this.totalBytes,
    required this.fileCount,
  });

  final List<Map<String, dynamic>> entries;
  final int totalBytes;
  final int fileCount;
}

const int kSkillMaxFiles = 100;
const int kSkillMaxTotalBytes = 2 * 1024 * 1024;
const int kSkillMaxFileBytes = 512 * 1024;
const int kSkillMaxDepth = 6;

const Set<String> _skipSegments = {'__MACOSX', '.git', '.svn', '.hg'};
const Set<String> _skipNames = {'.DS_Store', 'Thumbs.db', 'desktop.ini'};

/// Decode a `.zip` into installable entries, rejecting unsafe paths locally.
SkillPackage decodeSkillZip(Uint8List bytes) {
  if (bytes.isEmpty) throw SkillImportException('文件为空');
  if (bytes.length > kSkillMaxTotalBytes * 2) {
    throw SkillImportException('压缩包超过 4 MB，无法导入');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: true);
  } catch (error) {
    throw SkillImportException('压缩包无法解压：$error');
  }

  final entries = <Map<String, dynamic>>[];
  var totalBytes = 0;
  for (final file in archive.files) {
    if (!file.isFile || file.isSymbolicLink) continue;
    final rawName = file.name.replaceAll('\\', '/');
    if (rawName.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(rawName)) {
      throw SkillImportException('压缩包包含绝对路径：$rawName');
    }
    final segments = <String>[];
    var unsafe = false;
    for (final segment in rawName.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        unsafe = true;
        break;
      }
      if (_skipSegments.contains(segment)) {
        unsafe = false;
        segments.clear();
        break;
      }
      segments.add(segment);
    }
    if (unsafe) throw SkillImportException('压缩包包含不安全路径：$rawName');
    if (segments.isEmpty) continue;
    if (_skipNames.contains(segments.last)) continue;
    if (segments.length > kSkillMaxDepth) {
      throw SkillImportException('目录层级超过 $kSkillMaxDepth 层：$rawName');
    }

    final content = file.content;
    final Uint8List data;
    if (content is Uint8List) {
      data = content;
    } else if (content is List<int>) {
      data = Uint8List.fromList(content);
    } else {
      continue;
    }
    if (data.length > kSkillMaxFileBytes) {
      throw SkillImportException('${segments.join('/')} 超过单文件 512 KB');
    }
    totalBytes += data.length;
    if (totalBytes > kSkillMaxTotalBytes) {
      throw SkillImportException('技能总大小超过 2 MB');
    }
    entries.add({
      'path': segments.join('/'),
      'contentBase64': base64Encode(data),
    });
    if (entries.length > kSkillMaxFiles) {
      throw SkillImportException('文件数量超过 $kSkillMaxFiles 个');
    }
  }

  // Common zip layout: one top-level folder wrapping the actual skill. The
  // gateway also strips it, but doing it here keeps the local preview and the
  // server-side install on the same paths.
  for (var attempt = 0; attempt < 2; attempt += 1) {
    if (entries.any((entry) => entry['path'] == 'SKILL.md')) break;
    final roots = entries
        .map((entry) => (entry['path'] as String).split('/').first)
        .toSet();
    if (roots.length != 1) break;
    final prefix = roots.first;
    if (!entries.every((entry) => (entry['path'] as String).startsWith('$prefix/'))) {
      break;
    }
    for (final entry in entries) {
      entry['path'] = (entry['path'] as String).substring(prefix.length + 1);
    }
  }

  if (!entries.any((entry) => entry['path'] == 'SKILL.md')) {
    throw SkillImportException('技能包根目录必须包含 SKILL.md');
  }
  return SkillPackage(
    entries: entries,
    totalBytes: totalBytes,
    fileCount: entries.length,
  );
}

/// Build a `.zip` from `skills.export` entries.
Uint8List encodeSkillZip(List<Map<String, dynamic>> entries) {
  final archive = Archive();
  for (final entry in entries) {
    final path = entry['path'];
    final content = entry['contentBase64'];
    if (path is! String || content is! String) continue;
    final data = base64Decode(content);
    archive.addFile(ArchiveFile(path, data.length, data));
  }
  final encoded = ZipEncoder().encode(archive);
  if (encoded == null) throw SkillImportException('打包失败');
  return Uint8List.fromList(encoded);
}
