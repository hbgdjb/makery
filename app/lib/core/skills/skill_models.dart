/// Native skill manager models returned by the `skills.*` gateway RPCs.
library;

class SkillSummary {
  const SkillSummary({
    required this.slug,
    required this.name,
    required this.description,
    required this.enabled,
    required this.source,
    required this.fileCount,
    required this.size,
    required this.updatedAt,
    required this.valid,
    this.version,
    this.error,
  });

  final String slug;
  final String name;
  final String description;
  final String? version;
  final bool enabled;
  final String source;
  final int fileCount;
  final int size;
  final int updatedAt;
  final bool valid;
  final String? error;

  bool get builtin => source == 'builtin';

  factory SkillSummary.fromJson(Map<String, dynamic> json) {
    return SkillSummary(
      slug: (json['slug'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      version: json['version'] as String?,
      enabled: json['enabled'] == true,
      source: (json['source'] as String?) ?? 'user',
      fileCount: (json['fileCount'] as num?)?.toInt() ?? 0,
      size: (json['size'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      valid: json['valid'] != false,
      error: json['error'] as String?,
    );
  }
}

class SkillFileInfo {
  const SkillFileInfo({required this.path, required this.size, this.text});

  final String path;
  final int size;
  final String? text;

  factory SkillFileInfo.fromJson(Map<String, dynamic> json) {
    return SkillFileInfo(
      path: (json['path'] as String?) ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
      text: json['text'] as String?,
    );
  }
}

class SkillDetail {
  const SkillDetail({
    required this.summary,
    required this.skillMd,
    required this.files,
  });

  final SkillSummary summary;
  final String skillMd;
  final List<SkillFileInfo> files;

  factory SkillDetail.fromJson(Map<String, dynamic> json) {
    final files = (json['files'] as List?) ?? const [];
    return SkillDetail(
      summary: SkillSummary.fromJson(json),
      skillMd: (json['skillMd'] as String?) ?? '',
      files: files
          .whereType<Map>()
          .map((item) => SkillFileInfo.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    );
  }
}

class SkillPreview {
  const SkillPreview({
    required this.slug,
    required this.name,
    required this.description,
    required this.fileCount,
    required this.totalBytes,
    required this.warnings,
    required this.files,
  });

  final String slug;
  final String name;
  final String description;
  final int fileCount;
  final int totalBytes;
  final List<String> warnings;
  final List<SkillFileInfo> files;

  factory SkillPreview.fromJson(Map<String, dynamic> json) {
    final files = (json['files'] as List?) ?? const [];
    final warnings = (json['warnings'] as List?) ?? const [];
    return SkillPreview(
      slug: (json['slug'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      fileCount: (json['fileCount'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      warnings: warnings.whereType<String>().toList(),
      files: files
          .whereType<Map>()
          .map((item) => SkillFileInfo.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    );
  }
}

class SkillValidation {
  const SkillValidation({required this.ok, required this.errors, this.preview});

  final bool ok;
  final List<String> errors;
  final SkillPreview? preview;

  factory SkillValidation.fromJson(Map<String, dynamic> json) {
    final errors = (json['errors'] as List?) ?? const [];
    final preview = json['preview'];
    return SkillValidation(
      ok: json['ok'] == true,
      errors: errors.whereType<String>().toList(),
      preview:
          preview is Map ? SkillPreview.fromJson(Map<String, dynamic>.from(preview)) : null,
    );
  }
}

String formatSkillBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String formatSkillTime(int milliseconds) {
  if (milliseconds <= 0) return '未知时间';
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final now = DateTime.now();
  final sameDay =
      date.year == now.year && date.month == now.month && date.day == now.day;
  final hh = date.hour.toString().padLeft(2, '0');
  final mm = date.minute.toString().padLeft(2, '0');
  if (sameDay) return '今天 $hh:$mm';
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')} $hh:$mm';
}

/// Strip YAML frontmatter so the body can be rendered as Markdown.
String skillMarkdownBody(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n');
  if (!normalized.startsWith('---\n')) return normalized;
  final end = normalized.indexOf('\n---', 4);
  if (end < 0) return normalized;
  final after = normalized.indexOf('\n', end + 4);
  return after < 0 ? '' : normalized.substring(after + 1).trim();
}
