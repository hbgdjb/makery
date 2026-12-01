import 'dart:convert';

import 'package:flutter/services.dart';

/// Version information embedded at build time by `tools/version.py stamp`.
class VersionInfo {
  const VersionInfo({
    required this.app,
    required this.build,
    required this.gateway,
    required this.runtime,
    required this.dsh,
    required this.edition,
    required this.abi,
    required this.builtAt,
  });

  final String app;
  final int build;
  final String gateway;
  final String runtime;
  final String dsh;
  final String edition;
  final String abi;
  final String builtAt;

  /// Used when the asset is missing (for example a bare `flutter run`).
  static const fallback = VersionInfo(
    app: '1.1.0',
    build: 2026111801,
    gateway: '0.1.25',
    runtime: 'dsh-0.2.2-rc.1-android-50',
    dsh: '0.2.2-rc.1',
    edition: 'standard',
    abi: 'arm64',
    builtAt: '',
  );

  factory VersionInfo.fromJson(Map<String, dynamic> json) {
    return VersionInfo(
      app: (json['app'] as String?) ?? fallback.app,
      build: (json['build'] as num?)?.toInt() ?? fallback.build,
      gateway: (json['gateway'] as String?) ?? fallback.gateway,
      runtime: (json['runtime'] as String?) ?? fallback.runtime,
      dsh: (json['dsh'] as String?) ?? fallback.dsh,
      edition: (json['edition'] as String?) ?? fallback.edition,
      abi: (json['abi'] as String?) ?? fallback.abi,
      builtAt: (json['builtAt'] as String?) ?? '',
    );
  }

  static Future<VersionInfo> load() async {
    try {
      final raw = await rootBundle.loadString('assets/version.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return VersionInfo.fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {
      // Keep the app usable when the generated asset is absent.
    }
    return fallback;
  }

  String get display => '$app ($build)';

  String get editionLabel => edition == 'special' ? '特别版' : '标准版';

  String get abiLabel => switch (abi) {
    'x64' => 'x86_64',
    'arm64' => 'arm64',
    _ => abi,
  };

  String get builtAtLabel {
    if (builtAt.isEmpty) return '-';
    final local = builtAt.split('+').first.split('Z').first;
    return local.replaceFirst('T', ' ');
  }
}
