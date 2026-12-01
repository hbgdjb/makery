import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/core/plugins/plugin_models.dart';

void main() {
  group('pluginLocalizedText', () {
    test('reads literals and localized maps', () {
      expect(pluginLocalizedText('Hello'), 'Hello');
      expect(pluginLocalizedText({'en': 'Hello', 'zh': '你好'}), '你好');
      expect(pluginLocalizedText({'de': 'Hallo'}), 'Hallo');
      expect(pluginLocalizedText('   '), isNull);
      expect(pluginLocalizedText(null), isNull);
    });
  });

  group('PluginBundle', () {
    test('tolerates a missing payload', () {
      final bundle = PluginBundle.fromMap(const {});
      expect(bundle.name, '未命名插件');
      expect(bundle.title, '未命名插件');
      expect(bundle.availability, 'missing');
      expect(bundle.enabled, isFalse);
      expect(bundle.installed, isFalse);
      expect(bundle.canToggle, isFalse);
      expect(bundle.canUninstall, isFalse);
    });

    test('reads localized meta and install target', () {
      final bundle = PluginBundle.fromMap(const {
        'name': '@scope/plugin-x',
        'availability': 'missing',
        'optional': true,
        'listedByDefault': true,
        'installTarget': {'spec': '@scope/plugin-x@1.2.3', 'version': '1.2.3'},
        'meta': {
          'title': {'en': 'Plugin X', 'zh': '插件 X'},
          'description': {'en': 'Does things', 'zh': '做事情'},
        },
      });
      expect(bundle.title, '插件 X');
      expect(bundle.description, '做事情');
      expect(bundle.installSpec, '@scope/plugin-x@1.2.3');
      expect(bundle.installVersion, '1.2.3');
      expect(bundle.isMissing, isTrue);
      expect(bundle.canToggle, isFalse);
    });

    test(
      'keeps required shipped bundles read-only but optional ones switchable',
      () {
        final required = PluginBundle.fromMap(const {
          'name': '@deepseek-ai/dsh-base',
          'availability': 'installation',
          'enabled': true,
          'installed': true,
          'removable': false,
        });
        expect(required.isShipped, isTrue);
        expect(required.isBuiltInRequired, isTrue);
        expect(required.canToggle, isFalse);
        expect(required.canUninstall, isFalse);

        final optional = PluginBundle.fromMap(const {
          'name': '@deepseek-ai/dsh-experimental-agent-team-profile',
          'availability': 'installation',
          'enabled': true,
          'installed': true,
          'optional': true,
          'removable': false,
        });
        expect(optional.isBuiltInRequired, isFalse);
        expect(optional.canToggle, isTrue);
        expect(optional.canUninstall, isFalse);
      },
    );

    test('protects the gateway and management bundles', () {
      for (final name in [
        '@local/dsh-mobile-gateway',
        '@deepseek-ai/dsh-plugin-manager',
      ]) {
        final bundle = PluginBundle.fromMap({
          'name': name,
          'availability': 'profile',
          'enabled': true,
          'installed': true,
          'removable': true,
        });
        expect(bundle.isProtected, isTrue);
        expect(bundle.canToggle, isFalse);
        expect(bundle.canUninstall, isFalse);
      }
    });

    test('reads errors, rows and updatable state', () {
      final bundle = PluginBundle.fromMap(const {
        'name': '@scope/broken',
        'availability': 'profile',
        'enabled': false,
        'installed': true,
        'removable': true,
        'updatable': true,
        'error': {
          'code': 'incompatible-version',
          'diagnostic': 'needs dsh 0.3',
        },
        'rows': [
          {'rowId': 'row-1', 'moduleName': 'module-a', 'entryId': 'plugin:a'},
        ],
      });
      expect(bundle.hasError, isTrue);
      expect(bundle.errorCode, 'incompatible-version');
      expect(bundle.errorDiagnostic, 'needs dsh 0.3');
      expect(bundle.canUpdate, isTrue);
      expect(bundle.hasUpdate, isFalse);
      expect(bundle.canUninstall, isTrue);
      expect(bundle.rows, hasLength(1));
      expect(bundle.rows.single.rowId, 'row-1');
      expect(bundle.rows.single.label, 'plugin:a');
    });
  });

  group('PluginEntry', () {
    test('tolerates missing fields', () {
      final entry = PluginEntry.fromMap(const {});
      expect(entry.entryId, isEmpty);
      expect(entry.moduleName, isEmpty);
      expect(entry.isReadOnly, isTrue);
    });

    test('parses a live entry', () {
      final entry = PluginEntry.fromMap(const {
        'entryId': 'plugin:abc',
        'moduleName': 'tool-foo',
        'enabled': true,
        'phase': 'active',
      });
      expect(entry.label, 'tool-foo');
      expect(entry.enabled, isTrue);
      expect(entry.isReadOnly, isFalse);
    });
  });

  group('PluginInventory', () {
    PluginInventory inventory() => PluginInventory.fromMap(const {
      'bundles': [
        {
          'name': '@deepseek-ai/dsh-base',
          'availability': 'installation',
          'enabled': true,
          'installed': true,
          'official': true,
        },
        {
          'name': '@deepseek-ai/dsh-experimental-agent-team-profile',
          'availability': 'installation',
          'enabled': true,
          'installed': true,
          'optional': true,
        },
        {
          'name': '@scope/plugin-x',
          'availability': 'profile',
          'version': '1.2.3',
          'enabled': true,
          'installed': true,
          'removable': true,
          'description': 'x plugin',
        },
        {
          'name': '@deepseek-ai/dsh-official-y',
          'availability': 'missing',
          'enabled': false,
          'installed': false,
          'optional': true,
          'listedByDefault': true,
          'meta': {'title': 'Official Y'},
        },
        {
          'name': '@local/dsh-mobile-gateway',
          'availability': 'profile',
          'enabled': true,
          'installed': true,
          'removable': true,
          'readOnlyReason': 'management-required',
        },
      ],
      'plugins': [
        {'entryId': 'plugin:abc', 'moduleName': 'tool-foo', 'enabled': true},
        {
          'entryId': 'plugin:def',
          'moduleName': 'tool-bar',
          'enabled': false,
          'readOnlyReason': 'unaddressable',
        },
      ],
    });

    test('groups system, installed and optional bundles', () {
      final data = inventory();
      expect(data.bundles, hasLength(5));
      expect(data.entries, hasLength(2));
      expect(
        data.systemBundles.map((bundle) => bundle.name),
        containsAll([
          '@deepseek-ai/dsh-base',
          '@deepseek-ai/dsh-experimental-agent-team-profile',
          '@local/dsh-mobile-gateway',
        ]),
      );
      expect(data.installedBundles.map((bundle) => bundle.name), [
        '@scope/plugin-x',
      ]);
      expect(data.optionalBundles.map((bundle) => bundle.name), [
        '@deepseek-ai/dsh-official-y',
      ]);
      expect(data.visibleBundles, hasLength(5));
    });

    test('filters bundles and entries', () {
      final data = inventory();
      expect(data.filtered('plugin-x').bundles, hasLength(1));
      expect(data.filtered('plugin-x').entries, isEmpty);
      expect(data.filtered('tool-foo').bundles, isEmpty);
      expect(data.filtered('tool-foo').entries, hasLength(1));
      expect(data.filtered('official y').bundles.single.title, 'Official Y');
      expect(data.filtered('').bundles, hasLength(5));
    });

    test('sorts enabled rows before disabled rows', () {
      final data = inventory();
      expect(data.bundles.first.enabled, isTrue);
      expect(data.entries.first.enabled, isTrue);
      expect(data.entries.last.enabled, isFalse);
    });

    test('empty payload stays empty', () {
      final data = PluginInventory.fromMap(const {});
      expect(data.isEmpty, isTrue);
      expect(data.filtered('x').isEmpty, isTrue);
    });
  });

  group('PluginIndex', () {
    test('parses title, description and error with a URL fallback', () {
      final index = PluginIndex.fromMap(const {
        'url': 'https://example.com/index.json',
        'title': {'zh': '官方实验索引', 'en': 'Official'},
        'description': '42 plugins',
      });
      expect(index.title, '官方实验索引');
      expect(index.description, '42 plugins');
      expect(index.error, isNull);

      final broken = PluginIndex.fromMap(const {
        'url': 'https://example.com/broken.json',
        'error': 'HTTP 404',
      });
      expect(broken.title, 'example.com');
      expect(broken.error, 'HTTP 404');
    });
  });

  group('PluginCatalogPage', () {
    PluginCatalogPage page() => PluginCatalogPage.fromMap(const {
      'url': 'https://example.com/index.json',
      'title': {'zh': '团队插件', 'en': 'Team Plugins'},
      'description': 'internal index',
      'fetchedAt': 1700000000000,
      'total': 1,
      'nextOffset': null,
      'entries': [
        {
          'name': '@scope/plugin-x',
          'title': {'zh': '插件 X', 'en': 'Plugin X'},
          'description': {'zh': '做事情'},
          'author': 'Team',
          'homepage': 'https://example.com',
          'repository': {'url': 'https://github.com/x/y'},
          'metadata': {
            'category': 'tools',
            'keywords': ['files', 'git'],
          },
          'defaultVersion': '1.2.3',
          'versions': [
            {
              'version': '1.2.3',
              'publishTimestamp': 1700000000,
              'install': {
                'spec': '@scope/plugin-x@1.2.3',
                'registry': 'https://registry.npmjs.org/',
              },
              'compatibility': {'compatible': true},
            },
            {
              'version': '1.1.0',
              'install': {'spec': '@scope/plugin-x@1.1.0'},
              'compatibility': {
                'compatible': false,
                'runtimeVersion': '0.2.2',
                'requirements': {'engines.dsh': '>0.3'},
              },
            },
          ],
          'installation': {
            'status': 'update-available',
            'installedVersion': '1.1.0',
          },
        },
      ],
    });

    test('parses the page and localized entries', () {
      final data = page();
      expect(data.title, '团队插件');
      expect(data.description, 'internal index');
      expect(data.total, 1);
      expect(data.hasMore, isFalse);
      final entry = data.entries.single;
      expect(entry.title, '插件 X');
      expect(entry.description, '做事情');
      expect(entry.author, 'Team');
      expect(entry.repositoryUrl, 'https://github.com/x/y');
      expect(entry.category, 'tools');
      expect(entry.keywords, ['files', 'git']);
      expect(entry.hasUpdate, isTrue);
      expect(entry.isInstalled, isTrue);
      expect(entry.installSpec, '@scope/plugin-x@1.2.3');
      expect(entry.installRegistry, 'https://registry.npmjs.org/');
    });

    test('selects the default or first compatible version', () {
      final entry = page().entries.single;
      expect(entry.defaultVersionInfo?.version, '1.2.3');
      expect(entry.defaultVersionInfo?.compatible, isTrue);

      final incompatible = PluginCatalogPage.fromMap({
        'entries': [
          {
            'name': '@scope/old',
            'versions': [
              {
                'version': '0.1.0',
                'install': {'spec': '@scope/old@0.1.0'},
                'compatibility': {
                  'compatible': false,
                  'requirements': {'engines.dsh': '>=0.1 <0.2'},
                },
              },
            ],
            'installation': {'status': 'not-installed'},
          },
        ],
      });
      final old = incompatible.entries.single;
      expect(old.defaultVersionInfo?.compatible, isFalse);
      expect(old.isCompatible, isFalse);
      expect(old.isOtherVersion, isFalse);
    });

    test('tolerates missing entry fields', () {
      final data = PluginCatalogPage.fromMap(const {
        'entries': [
          {'name': 'plain-plugin'},
        ],
      });
      final entry = data.entries.single;
      expect(entry.title, 'plain-plugin');
      expect(entry.versions, isEmpty);
      expect(entry.installationStatus, 'not-installed');
      expect(entry.defaultVersionInfo, isNull);
    });
  });

  group('PluginDetailDocument', () {
    test('recognises found and empty documents', () {
      final found = PluginDetailDocument.fromMap(const {
        'status': 'found',
        'origin': 'readme',
        'path': 'README.md',
        'markdown': '# Hello',
      });
      expect(found.hasContent, isTrue);
      expect(found.origin, 'readme');

      final none = PluginDetailDocument.fromMap(const {'status': 'none'});
      expect(none.hasContent, isFalse);
    });
  });

  group('PluginUpdateInfo', () {
    test('parses newer versions and errors', () {
      final info = PluginUpdateInfo.fromMap(const {
        'name': '@scope/plugin-x',
        'result': {
          'status': 'listed',
          'installed': '1.0.0',
          'versions': [
            {'version': '1.2.0'},
            {'version': '1.1.0'},
          ],
        },
      });
      expect(info.hasUpdate, isTrue);
      expect(info.latest, '1.2.0');
      expect(info.versions, ['1.2.0', '1.1.0']);

      final failed = PluginUpdateInfo.fromMap(const {
        'name': '@scope/plugin-x',
        'error': 'network',
      });
      expect(failed.hasUpdate, isFalse);
      expect(failed.error, 'network');

      final refused = PluginUpdateInfo.fromMap(const {
        'name': '@scope/plugin-x',
        'result': {
          'status': 'refused',
          'problem': 'not-updatable',
          'reason': 'official bundle',
        },
      });
      expect(refused.hasUpdate, isFalse);
      expect(refused.error, 'official bundle');
    });
  });

  group('PluginOperation', () {
    test('parses running, success and failure snapshots', () {
      final running = PluginOperation.fromMap(const {
        'operationId': 'op_1',
        'kind': 'install',
        'target': '@scope/pkg@1.2.3',
        'state': 'running',
        'step': 'installing',
        'startedAt': 1700000000000,
      });
      expect(running.isRunning, isTrue);
      expect(running.isDone, isFalse);
      expect(running.finishedAt, isNull);

      final success = PluginOperation.fromMap(const {
        'operationId': 'op_2',
        'kind': 'install',
        'target': '@scope/pkg',
        'state': 'success',
        'application': 'restart-required',
        'restartRequired': true,
        'bundle': '@scope/pkg',
        'version': '1.2.3',
        'finishedAt': 1700000001000,
      });
      expect(success.isDone, isTrue);
      expect(success.succeeded, isTrue);
      expect(success.restartRequired, isTrue);
      expect(success.version, '1.2.3');

      final failed = PluginOperation.fromMap(const {
        'operationId': 'op_3',
        'kind': 'install',
        'target': '@scope/pkg',
        'state': 'failed',
        'errorCode': 'incompatible-version',
        'errorMessage': 'needs dsh 0.3',
        'output': 'ERR',
      });
      expect(failed.failed, isTrue);
      expect(failed.errorCode, 'incompatible-version');
      expect(failed.output, 'ERR');
    });
  });

  group('PluginBundle update state', () {
    test('hasUpdate requires a checked latest version', () {
      final eligible = PluginBundle.fromMap(const {
        'name': '@scope/plugin-x',
        'availability': 'profile',
        'version': '1.0.0',
        'installed': true,
        'updatable': true,
      });
      expect(eligible.canUpdate, isTrue);
      expect(eligible.hasUpdate, isFalse);

      final updated = eligible.copyWith(latestVersion: '1.1.0');
      expect(updated.hasUpdate, isTrue);
      expect(updated.latestVersion, '1.1.0');
    });

    test('protected and required bundles cannot update', () {
      final gateway = PluginBundle.fromMap(const {
        'name': '@local/dsh-mobile-gateway',
        'availability': 'profile',
        'version': '0.1.27',
        'installed': true,
        'updatable': true,
        'removable': true,
      });
      expect(gateway.canUpdate, isFalse);

      final required = PluginBundle.fromMap(const {
        'name': '@deepseek-ai/dsh-base',
        'availability': 'installation',
        'version': '0.2.2',
        'updatable': true,
      });
      expect(required.canUpdate, isFalse);
    });

    test('copyWith can clear a stale latest version', () {
      final bundle = PluginBundle.fromMap(const {
        'name': '@scope/plugin-x',
        'availability': 'profile',
        'version': '1.0.0',
        'installed': true,
        'updatable': true,
      }).copyWith(latestVersion: '1.1.0');
      expect(bundle.hasUpdate, isTrue);
      final cleared = bundle.copyWith(clearLatestVersion: true);
      expect(cleared.latestVersion, isNull);
      expect(cleared.hasUpdate, isFalse);
    });
  });

  group('plugin protection and grouping', () {
    test('kernel entries are read-only, third-party entries are not', () {
      final kernel = PluginEntry.fromMap(const {
        'entryId': 'include:llm',
        'moduleName': '@deepseek-ai/dsh-llm',
        'enabled': true,
      });
      expect(kernel.isKernel, isTrue);
      expect(kernel.isReadOnly, isTrue);

      final gateway = PluginEntry.fromMap(const {
        'entryId': 'include:dsh-mobile-gateway',
        'moduleName': '@local/dsh-mobile-gateway',
        'enabled': true,
      });
      expect(gateway.isGateway, isTrue);
      expect(gateway.isReadOnly, isTrue);

      final thirdParty = PluginEntry.fromMap(const {
        'entryId': 'plugin:abc',
        'moduleName': '@scope/tool-x',
        'enabled': true,
      });
      expect(thirdParty.isReadOnly, isFalse);
    });

    test('inventory separates kernel, protected and external bundles', () {
      final inventory = PluginInventory.fromMap(const {
        'bundles': [
          {
            'name': '@deepseek-ai/dsh-base',
            'availability': 'installation',
            'enabled': true,
          },
          {
            'name': '@local/dsh-mobile-gateway',
            'availability': 'profile',
            'installed': true,
            'enabled': true,
            'removable': true,
          },
          {
            'name': '@scope/plugin-x',
            'availability': 'profile',
            'installed': true,
            'enabled': true,
            'removable': true,
          },
          {
            'name': '@deepseek-ai/dsh-official-y',
            'availability': 'missing',
            'listedByDefault': true,
          },
        ],
        'plugins': [
          {
            'entryId': 'include:llm',
            'moduleName': '@deepseek-ai/dsh-llm',
            'enabled': true,
          },
          {
            'entryId': 'plugin:abc',
            'moduleName': '@scope/tool-x',
            'enabled': true,
          },
        ],
      });
      expect(inventory.kernelBundles.map((bundle) => bundle.name), [
        '@deepseek-ai/dsh-base',
      ]);
      expect(inventory.protectedBundles.map((bundle) => bundle.name), [
        '@local/dsh-mobile-gateway',
      ]);
      expect(inventory.installedBundles.map((bundle) => bundle.name), [
        '@scope/plugin-x',
      ]);
      expect(inventory.optionalBundles.map((bundle) => bundle.name), [
        '@deepseek-ai/dsh-official-y',
      ]);
      expect(inventory.unmanagedBundles, isEmpty);
      expect(inventory.manageableEntries.map((entry) => entry.entryId), [
        'plugin:abc',
      ]);
      expect(inventory.readOnlyEntries.map((entry) => entry.entryId), [
        'include:llm',
      ]);
    });

    test('default version falls back to a compatible release', () {
      final entry = PluginCatalogEntry.fromMap(const {
        'name': '@scope/plugin-x',
        'defaultVersion': '2.0.0',
        'versions': [
          {
            'version': '2.0.0',
            'compatibility': {'compatible': false},
          },
          {
            'version': '1.5.0',
            'compatibility': {'compatible': true},
          },
        ],
      });
      expect(entry.defaultVersionInfo?.version, '1.5.0');
    });
  });
}
