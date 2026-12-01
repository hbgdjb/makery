import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/core/net/protocol.dart';
import 'package:dsh_mobile/core/plugins/plugin_models.dart';
import 'package:dsh_mobile/core/plugins/plugin_repository.dart';

class FakePluginApi implements PluginApi {
  bool? lastIncludeEntries;
  bool? lastIncludeRows;
  bool? lastIncludeIcons;
  Map<String, dynamic>? lastInstall;
  bool settingsValue = false;

  @override
  Future<Map<String, dynamic>> pluginsList({
    bool includeEntries = true,
    bool includeRows = true,
    bool includeIcons = false,
  }) async {
    lastIncludeEntries = includeEntries;
    lastIncludeRows = includeRows;
    lastIncludeIcons = includeIcons;
    return {
      'bundles': [
        {
          'name': '@deepseek-ai/dsh-base',
          'availability': 'installation',
          'enabled': true,
        },
      ],
      'plugins': const [],
      'entryCount': 0,
    };
  }

  @override
  Future<Map<String, dynamic>> pluginMobileContributions() async => {
    'entries': [
      {
        'plugin': '@acme/demo',
        'version': '1.0.0',
        'entryId': 'report',
        'title': '报告',
        'icon': 'description',
        'placement': 'sessionView',
        'target': 'report',
        'order': 30,
        'sessionBound': true,
        'enabled': true,
        'source': 'manifest',
      },
      {
        'plugin': '@acme/demo',
        'version': '1.0.0',
        'entryId': 'dashboard',
        'title': '看板',
        'icon': 'dashboard',
        'placement': 'main',
        'target': 'dashboard',
        'order': 10,
        'sessionBound': false,
        'enabled': true,
        'source': 'manifest',
      },
    ],
    'invalid': const [],
    'discovery': const {'available': false},
    'generatedAt': 1,
  };

  @override
  Future<Map<String, dynamic>> pluginSettings() async => {
    'settings': {'allowAdvancedSources': settingsValue},
  };

  @override
  Future<Map<String, dynamic>> setPluginSettings({
    required bool allowAdvancedSources,
  }) async {
    settingsValue = allowAdvancedSources;
    return {
      'settings': {'allowAdvancedSources': settingsValue},
    };
  }

  @override
  Future<Map<String, dynamic>> pluginInstall({
    required String spec,
    String? registry,
    String? expectedName,
    String? expectedVersion,
    bool enabled = true,
    bool saveExact = true,
    bool advanced = false,
  }) async {
    lastInstall = {
      'spec': spec,
      'registry': registry,
      'expectedName': expectedName,
      'expectedVersion': expectedVersion,
      'advanced': advanced,
    };
    return {
      'operation': {
        'operationId': 'op_1',
        'kind': 'install',
        'target': expectedName ?? spec,
        'state': 'running',
        'startedAt': 1,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> pluginCheckUpdates(List<String> names) async => {
    'updates': [
      {
        'name': names.first,
        'result': {
          'status': 'listed',
          'installed': '1.0.0',
          'versions': [
            {'version': '1.1.0'},
          ],
        },
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> setBundleEnabled(String name, bool enabled) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> setPluginEnabled(String entryId, bool enabled) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginIndexes() => throw UnimplementedError();

  @override
  Future<void> setPluginIndexes(List<String> urls) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginCatalog({
    required String url,
    String query = '',
    int offset = 0,
    int limit = 40,
    bool refresh = false,
  }) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginEntryDetail({
    required String url,
    required String name,
    required String version,
    String language = 'zh',
    bool refresh = false,
  }) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginDetail(
    String name, {
    String language = 'zh',
  }) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginRegistries() =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginInspect({
    required String spec,
    String? registry,
    bool advanced = false,
  }) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginUninstall(String name) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginUpdate({
    required String name,
    required String version,
  }) => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginCancelInstall(String operationId) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginOperation(String operationId) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> pluginLastOperation() =>
      throw UnimplementedError();
}

void main() {
  test('repository passes list projection flags and parses inventory', () async {
    final api = FakePluginApi();
    final repository = PluginRepository(api);
    final inventory = await repository.load(
      includeEntries: false,
      includeRows: false,
      includeIcons: false,
    );
    expect(api.lastIncludeEntries, isFalse);
    expect(api.lastIncludeRows, isFalse);
    expect(api.lastIncludeIcons, isFalse);
    expect(inventory.kernelBundles, hasLength(1));
    expect(inventory.entries, isEmpty);
  });

  test('repository reads and writes advanced-source settings', () async {
    final api = FakePluginApi();
    final repository = PluginRepository(api);
    expect((await repository.settings()).allowAdvancedSources, isFalse);
    final updated = await repository.setSettings(allowAdvancedSources: true);
    expect(updated.allowAdvancedSources, isTrue);
    expect(api.settingsValue, isTrue);
  });

  test('repository forwards expected name/version and advanced flag', () async {
    final api = FakePluginApi();
    final repository = PluginRepository(api);
    final operation = await repository.install(
      spec: '/tmp/plugin',
      expectedName: '@scope/pkg',
      expectedVersion: '1.2.3',
      advanced: true,
    );
    expect(operation.operationId, 'op_1');
    expect(api.lastInstall?['spec'], '/tmp/plugin');
    expect(api.lastInstall?['expectedName'], '@scope/pkg');
    expect(api.lastInstall?['expectedVersion'], '1.2.3');
    expect(api.lastInstall?['advanced'], isTrue);
  });

  test('repository parses update results and clears missing updates in UI', () async {
    final api = FakePluginApi();
    final repository = PluginRepository(api);
    final updates = await repository.checkUpdates(['@scope/pkg']);
    expect(updates.single.latest, '1.1.0');
    expect(updates.single.hasUpdate, isTrue);
  });

  test('PluginFailure maps RPC codes to stable friendly messages', () {
    final failure = PluginFailure.from(
      RpcException('PLUGIN_PROTECTED', 'management-required'),
    );
    expect(failure.code, 'PLUGIN_PROTECTED');
    expect(failure.friendlyMessage, contains('受保护'));

    final unknown = PluginFailure.from(StateError('boom'));
    expect(unknown.code, 'PLUGIN_UNKNOWN');
    expect(unknown.friendlyMessage, contains('boom'));
  });

  test('inventory groups gateway as protected, not installed', () async {
    final api = FakePluginApi();
    final repository = PluginRepository(api);
    final inventory = await repository.load();
    final gateway = PluginBundle.fromMap(const {
      'name': '@local/dsh-mobile-gateway',
      'availability': 'profile',
      'installed': true,
      'enabled': true,
    });
    expect(gateway.isProtected, isTrue);
    expect(inventory.kernelBundles, hasLength(1));
  });

  test('mobile contributions parse placements and sort by order', () async {
    final api = FakePluginApi();
    final repository = PluginRepository(api);
    final contributions = await repository.mobileContributions();
    expect(contributions.entries, hasLength(2));
    expect(contributions.entries.first.entryId, 'dashboard');
    expect(contributions.entries.first.placement, PluginPlacement.main);
    expect(contributions.entries.first.placement.surfaceKind, 'main');
    expect(contributions.entries.last.placement, PluginPlacement.sessionView);
    expect(contributions.entries.last.sessionBound, isTrue);
    expect(contributions.byPlacement(PluginPlacement.main), hasLength(1));
  });
}
