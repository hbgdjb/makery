import '../net/mobile_client.dart';
import '../net/protocol.dart';
import 'plugin_models.dart';

/// Community-curated index added once on a fresh install, so Discover is not
/// empty before the user configures a source. Users can remove it afterwards;
/// a persisted flag prevents re-adding it on later launches.
const String kDefaultPluginIndexUrl =
    'https://cdn.jsdelivr.net/npm/dsh-plugin-catalog/index.json';

/// Narrow adapter used by [PluginRepository].
///
/// Keeping this interface separate lets widget/model tests provide a fake
/// without opening a WebSocket or constructing the full [MobileClient].
abstract interface class PluginApi {
  Future<Map<String, dynamic>> pluginsList({
    bool includeEntries = true,
    bool includeRows = true,
    bool includeIcons = false,
  });

  Future<Map<String, dynamic>> pluginMobileContributions();

  Future<Map<String, dynamic>> setBundleEnabled(String name, bool enabled);

  Future<Map<String, dynamic>> setPluginEnabled(String entryId, bool enabled);

  Future<Map<String, dynamic>> pluginSettings();

  Future<Map<String, dynamic>> setPluginSettings({
    required bool allowAdvancedSources,
  });

  Future<Map<String, dynamic>> pluginIndexes();

  Future<void> setPluginIndexes(List<String> urls);

  Future<Map<String, dynamic>> pluginCatalog({
    required String url,
    String query = '',
    int offset = 0,
    int limit = 40,
    bool refresh = false,
  });

  Future<Map<String, dynamic>> pluginEntryDetail({
    required String url,
    required String name,
    required String version,
    String language = 'zh',
    bool refresh = false,
  });

  Future<Map<String, dynamic>> pluginDetail(
    String name, {
    String language = 'zh',
  });

  Future<Map<String, dynamic>> pluginRegistries();

  Future<Map<String, dynamic>> pluginInspect({
    required String spec,
    String? registry,
    bool advanced = false,
  });

  Future<Map<String, dynamic>> pluginInstall({
    required String spec,
    String? registry,
    String? expectedName,
    String? expectedVersion,
    bool enabled = true,
    bool saveExact = true,
    bool advanced = false,
  });

  Future<Map<String, dynamic>> pluginUninstall(String name);

  Future<Map<String, dynamic>> pluginUpdate({
    required String name,
    required String version,
  });

  Future<Map<String, dynamic>> pluginCancelInstall(String operationId);

  Future<Map<String, dynamic>> pluginOperation(String operationId);

  Future<Map<String, dynamic>> pluginLastOperation();

  Future<Map<String, dynamic>> pluginCheckUpdates(List<String> names);
}

/// [MobileClient]-backed implementation of [PluginApi].
class MobilePluginApi implements PluginApi {
  MobilePluginApi(this._client);

  final MobileClient _client;

  @override
  Future<Map<String, dynamic>> pluginsList({
    bool includeEntries = true,
    bool includeRows = true,
    bool includeIcons = false,
  }) {
    return _client.pluginsList(
      includeEntries: includeEntries,
      includeRows: includeRows,
      includeIcons: includeIcons,
    );
  }

  @override
  Future<Map<String, dynamic>> pluginMobileContributions() {
    return _client.pluginMobileContributions();
  }

  @override
  Future<Map<String, dynamic>> setBundleEnabled(String name, bool enabled) {
    return _client.setBundleEnabled(name, enabled);
  }

  @override
  Future<Map<String, dynamic>> setPluginEnabled(String entryId, bool enabled) {
    return _client.setPluginEnabled(entryId, enabled);
  }

  @override
  Future<Map<String, dynamic>> pluginSettings() => _client.pluginSettings();

  @override
  Future<Map<String, dynamic>> setPluginSettings({
    required bool allowAdvancedSources,
  }) {
    return _client.setPluginSettings(
      allowAdvancedSources: allowAdvancedSources,
    );
  }

  @override
  Future<Map<String, dynamic>> pluginIndexes() => _client.pluginIndexes();

  @override
  Future<void> setPluginIndexes(List<String> urls) {
    return _client.setPluginIndexes(urls);
  }

  @override
  Future<Map<String, dynamic>> pluginCatalog({
    required String url,
    String query = '',
    int offset = 0,
    int limit = 40,
    bool refresh = false,
  }) {
    return _client.pluginCatalog(
      url: url,
      query: query,
      offset: offset,
      limit: limit,
      refresh: refresh,
    );
  }

  @override
  Future<Map<String, dynamic>> pluginEntryDetail({
    required String url,
    required String name,
    required String version,
    String language = 'zh',
    bool refresh = false,
  }) {
    return _client.pluginEntryDetail(
      url: url,
      name: name,
      version: version,
      language: language,
      refresh: refresh,
    );
  }

  @override
  Future<Map<String, dynamic>> pluginDetail(
    String name, {
    String language = 'zh',
  }) {
    return _client.pluginDetail(name, language: language);
  }

  @override
  Future<Map<String, dynamic>> pluginRegistries() =>
      _client.pluginRegistries();

  @override
  Future<Map<String, dynamic>> pluginInspect({
    required String spec,
    String? registry,
    bool advanced = false,
  }) {
    return _client.pluginInspect(
      spec: spec,
      registry: registry,
      advanced: advanced,
    );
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
  }) {
    return _client.pluginInstall(
      spec: spec,
      registry: registry,
      expectedName: expectedName,
      expectedVersion: expectedVersion,
      enabled: enabled,
      saveExact: saveExact,
      advanced: advanced,
    );
  }

  @override
  Future<Map<String, dynamic>> pluginUninstall(String name) {
    return _client.pluginUninstall(name);
  }

  @override
  Future<Map<String, dynamic>> pluginUpdate({
    required String name,
    required String version,
  }) {
    return _client.pluginUpdate(name: name, version: version);
  }

  @override
  Future<Map<String, dynamic>> pluginCancelInstall(String operationId) {
    return _client.pluginCancelInstall(operationId);
  }

  @override
  Future<Map<String, dynamic>> pluginOperation(String operationId) {
    return _client.pluginOperation(operationId);
  }

  @override
  Future<Map<String, dynamic>> pluginLastOperation() {
    return _client.pluginLastOperation();
  }

  @override
  Future<Map<String, dynamic>> pluginCheckUpdates(List<String> names) {
    return _client.pluginCheckUpdates(names);
  }
}

/// A plugin failure with a stable gateway/DSH code and a user-facing message.
class PluginFailure implements Exception {
  const PluginFailure(
    this.code,
    this.message, {
    this.details,
    this.retryable = false,
  });

  final String code;
  final String message;
  final Object? details;
  final bool retryable;

  factory PluginFailure.from(Object error) {
    if (error is PluginFailure) return error;
    if (error is RpcException) {
      return PluginFailure(
        error.code,
        error.message,
        details: error.details,
        retryable: error.retryable,
      );
    }
    return PluginFailure('PLUGIN_UNKNOWN', error.toString());
  }

  String get friendlyMessage {
    return switch (code) {
      'PLUGIN_PROTECTED' => '该组件受保护，不能停用或卸载。',
      'PLUGIN_KERNEL_READ_ONLY' => '内核插件条目只读，请在插件中心管理 Bundle。',
      'PLUGIN_NOT_REMOVABLE' => '该 Bundle 不能卸载。',
      'PLUGIN_NOT_UPDATABLE' => '该 Bundle 没有可用的更新目标。',
      'PLUGIN_REQUIRED_BUNDLE' => '该 Bundle 是运行必需组件，不能停用。',
      'PLUGIN_TOGGLE_FAILED' => '切换没有生效，Host 保留了原状态。',
      'PLUGIN_TOGGLE_OVERRIDDEN' => '切换被更高优先级的配置覆盖。',
      'BUSY' => '已有插件操作正在进行，请等待完成。',
      'ADVANCED_INSTALL_DISABLED' => '高级安装来源未开启。',
      'INSTALL_SOURCE_NOT_ALLOWED' => '普通安装只允许 registry 包名或包名@版本。',
      'INSTALL_PREFLIGHT_FAILED' => '安装前检查未通过。',
      'INSTALL_TARGET_MISMATCH' => '索引名称与实际包名不一致，已阻止安装。',
      'INSTALL_VERSION_MISMATCH' => '索引版本与实际版本不一致，已阻止安装。',
      'REGISTRY_NOT_ALLOWED' => '该 registry 不在内核已配置的列表中。',
      'PLUGIN_OPERATION_TIMEOUT' => '插件操作超时，请检查插件列表并重启 Host。',
      'PLUGIN_OPERATION_OVERRIDDEN' => '插件操作被更高优先级的配置覆盖。',
      'MARKET_FETCH_FAILED' => '插件索引拉取失败，请检查网络或索引地址。',
      'MARKET_INVALID_INDEX' => '索引格式无效。',
      'MARKET_UNKNOWN_INDEX' => '该索引未配置。',
      'MARKET_UNKNOWN_PLUGIN' => '索引中没有这个插件。',
      'FORBIDDEN' => '当前连接没有执行该操作的权限。',
      _ => message,
    };
  }

  @override
  String toString() => friendlyMessage;
}

class PluginSettings {
  const PluginSettings({this.allowAdvancedSources = false});

  final bool allowAdvancedSources;

  factory PluginSettings.fromMap(Map<dynamic, dynamic> map) {
    final raw = map['settings'];
    final record = raw is Map ? raw : map;
    return PluginSettings(
      allowAdvancedSources: record['allowAdvancedSources'] == true,
    );
  }
}

/// Read/write plugin operations against the local DSH gateway.
///
/// The gateway talks to DSH's own `pluginManager` / `pluginMarket`; this class
/// only decodes payloads and never writes the profile directly.
class PluginRepository {
  PluginRepository(this._api);

  final PluginApi _api;

  Future<T> _guard<T>(Future<T> Function() work) async {
    try {
      return await work();
    } catch (error) {
      throw PluginFailure.from(error);
    }
  }

  Future<PluginInventory> load({
    bool includeEntries = true,
    bool includeRows = true,
    bool includeIcons = false,
  }) {
    return _guard(() async {
      final result = await _api.pluginsList(
        includeEntries: includeEntries,
        includeRows: includeRows,
        includeIcons: includeIcons,
      );
      return PluginInventory.fromMap(result);
    });
  }

  Future<PluginContributionSet> mobileContributions() {
    return _guard(() async {
      return PluginContributionSet.fromMap(
        await _api.pluginMobileContributions(),
      );
    });
  }

  Future<PluginSettings> settings() {
    return _guard(() async {
      return PluginSettings.fromMap(await _api.pluginSettings());
    });
  }

  Future<PluginSettings> setSettings({
    required bool allowAdvancedSources,
  }) {
    return _guard(() async {
      return PluginSettings.fromMap(
        await _api.setPluginSettings(
          allowAdvancedSources: allowAdvancedSources,
        ),
      );
    });
  }

  Future<Map<String, dynamic>> setBundleEnabled(String name, bool enabled) {
    return _guard(() => _api.setBundleEnabled(name, enabled));
  }

  Future<Map<String, dynamic>> setPluginEnabled(String entryId, bool enabled) {
    return _guard(() => _api.setPluginEnabled(entryId, enabled));
  }

  Future<List<PluginIndex>> loadIndexes() {
    return _guard(() async {
      final result = await _api.pluginIndexes();
      final raw = result['indexes'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(PluginIndex.fromMap)
          .where((index) => index.url.isNotEmpty)
          .toList();
    });
  }

  Future<void> setIndexes(List<String> urls) {
    return _guard(() => _api.setPluginIndexes(urls));
  }

  Future<PluginCatalogPage> catalog({
    required String url,
    String query = '',
    int offset = 0,
    int limit = 40,
    bool refresh = false,
  }) {
    return _guard(() async {
      final result = await _api.pluginCatalog(
        url: url,
        query: query,
        offset: offset,
        limit: limit,
        refresh: refresh,
      );
      return PluginCatalogPage.fromMap(result);
    });
  }

  Future<PluginDetailDocument> entryDetail({
    required String url,
    required String name,
    required String version,
    String language = 'zh',
    bool refresh = false,
  }) {
    return _guard(() async {
      final result = await _api.pluginEntryDetail(
        url: url,
        name: name,
        version: version,
        language: language,
        refresh: refresh,
      );
      return PluginDetailDocument.fromMap(result);
    });
  }

  Future<PluginDetailDocument> bundleDetail(
    String name, {
    String language = 'zh',
  }) {
    return _guard(() async {
      final result = await _api.pluginDetail(name, language: language);
      return PluginDetailDocument.fromMap(result);
    });
  }

  Future<Map<String, dynamic>> inspect({
    required String spec,
    String? registry,
    bool advanced = false,
  }) {
    return _guard(
      () => _api.pluginInspect(
        spec: spec,
        registry: registry,
        advanced: advanced,
      ),
    );
  }

  Future<PluginOperation> install({
    required String spec,
    String? registry,
    String? expectedName,
    String? expectedVersion,
    bool enabled = true,
    bool saveExact = true,
    bool advanced = false,
  }) {
    return _guard(() async {
      final result = await _api.pluginInstall(
        spec: spec,
        registry: registry,
        expectedName: expectedName,
        expectedVersion: expectedVersion,
        enabled: enabled,
        saveExact: saveExact,
        advanced: advanced,
      );
      return _operation(result);
    });
  }

  Future<PluginOperation> uninstall(String name) {
    return _guard(() async => _operation(await _api.pluginUninstall(name)));
  }

  Future<PluginOperation> update({
    required String name,
    required String version,
  }) {
    return _guard(
      () async => _operation(
        await _api.pluginUpdate(name: name, version: version),
      ),
    );
  }

  Future<String> cancel(String operationId) {
    return _guard(() async {
      final result = await _api.pluginCancelInstall(operationId);
      return result['status']?.toString() ?? 'unknown';
    });
  }

  Future<PluginOperation?> operation(String operationId) {
    return _guard(() async {
      if (operationId.isEmpty) return null;
      final result = await _api.pluginOperation(operationId);
      final raw = result['operation'];
      if (raw is! Map) return null;
      return PluginOperation.fromMap(raw);
    });
  }

  Future<PluginOperation?> lastOperation() {
    return _guard(() async {
      final result = await _api.pluginLastOperation();
      final raw = result['operation'];
      if (raw is! Map) return null;
      return PluginOperation.fromMap(raw);
    });
  }

  Future<List<PluginUpdateInfo>> checkUpdates(List<String> names) {
    return _guard(() async {
      final result = await _api.pluginCheckUpdates(names);
      final raw = result['updates'];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(PluginUpdateInfo.fromMap)
          .where((update) => update.name.isNotEmpty)
          .toList();
    });
  }

  PluginOperation _operation(Map<String, dynamic> result) {
    final raw = result['operation'];
    final map = raw is Map ? Map<String, dynamic>.from(raw) : result;
    return PluginOperation.fromMap(map);
  }
}
