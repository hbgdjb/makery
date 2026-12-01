import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/core/version_info.dart';

void main() {
  test('parses the build-time version asset', () {
    final info = VersionInfo.fromJson({
      'app': '1.1.0',
      'build': 2026111801,
      'gateway': '0.1.25',
      'runtime': 'dsh-0.2.2-rc.1-android-50',
      'dsh': '0.2.2-rc.1',
      'edition': 'special',
      'abi': 'x64',
      'builtAt': '2026-11-18T18:30:00+08:00',
    });
    expect(info.display, '1.1.0 (2026111801)');
    expect(info.editionLabel, '特别版');
    expect(info.abiLabel, 'x86_64');
    expect(info.builtAtLabel, '2026-11-18 18:30:00');
    expect(info.runtime, 'dsh-0.2.2-rc.1-android-50');
  });

  test('falls back for missing fields', () {
    final info = VersionInfo.fromJson(const {});
    expect(info.app, VersionInfo.fallback.app);
    expect(info.build, VersionInfo.fallback.build);
    expect(info.editionLabel, '标准版');
  });

  test('build numbers fit in Android versionCode', () {
    final info = VersionInfo.fromJson(const {'build': 2026111801});
    expect(info.build, lessThan(2147483647));
  });
}
