import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../special_edition.dart';
import '../workspaces.dart';

enum RuntimeState { idle, installing, starting, running, error }

class RuntimeStatus {
  const RuntimeStatus({
    this.state = RuntimeState.idle,
    this.message,
    this.port = 0,
    this.version,
    this.installed = false,
    this.codeGraphEnabled = false,
    this.codeGraphInstalled = false,
  });

  final RuntimeState state;
  final String? message;
  final int port;
  final String? version;
  final bool installed;
  final bool codeGraphEnabled;
  final bool codeGraphInstalled;

  bool get isRunning => state == RuntimeState.running;

  factory RuntimeStatus.fromMap(Map<dynamic, dynamic> map) {
    final raw = (map['state'] as String?) ?? 'idle';
    final state = RuntimeState.values.firstWhere(
      (value) => value.name == raw,
      orElse: () => RuntimeState.idle,
    );
    return RuntimeStatus(
      state: state,
      message: map['message'] as String?,
      port: (map['port'] as num?)?.toInt() ?? 0,
      version: map['version'] as String?,
      installed: map['installed'] == true,
      codeGraphEnabled: map['codeGraphEnabled'] == true,
      codeGraphInstalled: map['codeGraphInstalled'] == true,
    );
  }
}

class LocalConnect {
  const LocalConnect({
    required this.host,
    required this.port,
    required this.path,
    required this.fingerprint,
    required this.code,
    required this.expiresAt,
    this.webUrl,
  });

  final String host;
  final int port;
  final String path;
  final String fingerprint;
  final String code;
  final int expiresAt;
  final String? webUrl;

  factory LocalConnect.fromMap(Map<dynamic, dynamic> map) => LocalConnect(
    host: (map['host'] as String?) ?? '127.0.0.1',
    port: (map['port'] as num?)?.toInt() ?? 9450,
    path: (map['path'] as String?) ?? '/mobile',
    fingerprint: map['fingerprint'] as String,
    code: map['code'] as String,
    expiresAt: (map['expiresAt'] as num?)?.toInt() ?? 0,
    webUrl: map['webUrl'] as String?,
  );
}

class WorkspaceInfo {
  const WorkspaceInfo({
    required this.defaultRoot,
    this.sharedRoot,
    this.hasAllFilesAccess = false,
    this.volumes = const [],
  });

  final String defaultRoot;
  final String? sharedRoot;
  final bool hasAllFilesAccess;

  /// Mounted app-specific volumes; always contains [defaultRoot] on native.
  final List<WorkspaceVolume> volumes;

  factory WorkspaceInfo.fromMap(Map<dynamic, dynamic> map) {
    final defaultRoot = (map['defaultRoot'] as String?) ?? '';
    final parsed = <WorkspaceVolume>[];
    final seenRoots = <String>{};
    final raw = map['volumes'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final volume = WorkspaceVolume.fromMap(item);
        if (volume.rootPath.trim().isEmpty) continue;
        if (!seenRoots.add(volume.normalizedRootPath)) continue;
        parsed.add(volume);
      }
    }
    final volumes = parsed.isEmpty && defaultRoot.isNotEmpty
        ? [
            WorkspaceVolume(
              id: 'default',
              label: '设备存储',
              rootPath: defaultRoot,
              kind: 'primary',
              state: 'mounted',
              removable: false,
              emulated: true,
              freeBytes: 0,
              totalBytes: 0,
            ),
          ]
        : parsed;
    return WorkspaceInfo(
      defaultRoot: defaultRoot,
      sharedRoot: map['sharedRoot'] as String?,
      hasAllFilesAccess: map['hasAllFilesAccess'] == true,
      volumes: volumes,
    );
  }
}

/// Controls the bundled DSH Host running inside the Android app.
class RuntimeController extends ChangeNotifier {
  RuntimeController({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('dsh_mobile/runtime');

  final MethodChannel _channel;
  RuntimeStatus status = const RuntimeStatus();
  String? lastError;

  Future<RuntimeStatus> refresh() async {
    try {
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>('status');
      if (map != null) {
        status = RuntimeStatus.fromMap(map);
        notifyListeners();
      }
    } catch (_) {
      // Status polling is best-effort.
    }
    return status;
  }

  Future<RuntimeStatus> install() async {
    return _run('install');
  }

  Future<RuntimeStatus> start() async {
    return _run('start');
  }

  Future<RuntimeStatus> restart() async {
    return _run('restart');
  }

  /// Restart only when the host is alive on paper (pid + port) but cannot
  /// answer a TLS handshake. Used before a normal start so a frozen host does
  /// not masquerade as RUNNING forever.
  Future<RuntimeStatus> restartIfUnresponsive() async {
    return _run('restartIfUnresponsive');
  }

  Future<RuntimeStatus> stop() async {
    return _run('stop');
  }

  Future<LocalConnect?> readConnect() async {
    final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'readConnect',
    );
    return map == null ? null : LocalConnect.fromMap(map);
  }

  Future<String> logs({int lines = 200}) async {
    return await _channel.invokeMethod<String>('logs', {'lines': lines}) ?? '';
  }

  Future<void> openUrl(String url) async {
    await _channel.invokeMethod<void>('openUrl', {'url': url});
  }

  /// Render one local workspace HTML file in the isolated preview WebView.
  ///
  /// [root] is the session workspace directory; [path] must stay below it.
  Future<void> openHtmlPreview({
    required String root,
    required String path,
    required String title,
  }) async {
    await _channel.invokeMethod<void>('openHtmlPreview', {
      'root': root,
      'path': path,
      'title': title,
    });
  }

  /// Open an http(s) URL in the system browser.
  Future<void> openExternalUrl(String url) async {
    await _channel.invokeMethod<void>('openExternalUrl', {'url': url});
  }

  /// Open one plugin surface in the in-app WebView.
  ///
  /// The URL already carries the authenticated DSH web address and the
  /// `#dshMobile=…` activation fragment; the native side only adds chrome.
  Future<void> openPluginSurface({
    required String url,
    required String title,
    String badge = '插件',
  }) async {
    await _channel.invokeMethod<void>('openPluginSurface', {
      'url': url,
      'title': title,
      'badge': badge,
    });
  }

  Future<String> requestBatteryExemption() async {
    return await _channel.invokeMethod<String>('requestBatteryExemption') ?? '';
  }

  Future<Map<String, dynamic>> modelConfig() async {
    final raw = await _channel.invokeMethod<String>('getModelConfig') ?? '{}';
    final value = jsonDecode(raw);
    return value is Map ? value.cast<String, dynamic>() : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> modelKeyState({
    required String preset,
    required String baseURL,
    required String api,
    bool reuseModelKeyForSearch = false,
  }) async {
    final value = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getModelKeyState',
      {
        'preset': preset,
        'baseURL': baseURL,
        'api': api,
        'reuseModelKeyForSearch': reuseModelKeyForSearch,
      },
    );
    return value?.map((key, value) => MapEntry('$key', value)) ??
        <String, dynamic>{};
  }

  Future<Map<String, dynamic>> discoverModels({
    required String preset,
    required String baseURL,
    required String api,
    String apiKey = '',
    bool useSavedKey = true,
    bool showAll = false,
  }) async {
    final value = await _channel.invokeMethod<Map<Object?, Object?>>(
      'discoverModels',
      {
        'preset': preset,
        'baseURL': baseURL,
        'api': api,
        'apiKey': apiKey,
        'useSavedKey': useSavedKey,
        'showAll': showAll,
      },
    );
    return value?.map((key, value) => MapEntry('$key', value)) ??
        <String, dynamic>{};
  }

  Future<void> setModelConfig({
    required String preset,
    required String name,
    required String baseURL,
    required String api,
    required String model,
    required List<String> models,
    String apiKey = '',
    String searchApiKey = '',
    bool useSavedKey = false,
    bool useSavedSearchKey = false,
    bool clearModelKey = false,
    bool clearSearchKey = false,
    bool reuseModelKeyForSearch = false,
    bool vision = true,
    String modelsSource = '',
    int? discoveredAt,
  }) async {
    await _channel.invokeMethod<void>('setModelConfig', {
      'preset': preset,
      'name': name,
      'baseURL': baseURL,
      'api': api,
      'model': model,
      'models': models,
      'apiKey': apiKey,
      'searchApiKey': searchApiKey,
      'useSavedKey': useSavedKey,
      'useSavedSearchKey': useSavedSearchKey,
      'clearModelKey': clearModelKey,
      'clearSearchKey': clearSearchKey,
      'reuseModelKeyForSearch': reuseModelKeyForSearch,
      'vision': vision,
      'modelsSource': modelsSource,
      'discoveredAt': ?discoveredAt,
    });
  }

  /// Record that the running Host now owns this slot's credentials. Called
  /// after a successful hot apply so a later save can skip the restart.
  Future<void> markModelKeyActive({
    required String preset,
    required String baseURL,
    required String api,
    bool reuseModelKeyForSearch = false,
  }) async {
    await _channel.invokeMethod<void>('markModelKeyActive', {
      'preset': preset,
      'baseURL': baseURL,
      'api': api,
      'reuseModelKeyForSearch': reuseModelKeyForSearch,
    });
  }

  Future<void> clearModelConfig({bool clearKeys = true}) async {
    await _channel.invokeMethod<void>('clearModelConfig', {
      'clearKeys': clearKeys,
    });
  }

  Future<Map<String, dynamic>> clearUnusedModelKeys() async {
    final value = await _channel.invokeMethod<Map<Object?, Object?>>(
      'clearUnusedModelKeys',
    );
    return value?.map((key, value) => MapEntry('$key', value)) ??
        <String, dynamic>{};
  }

  Future<String> openVendorBatterySettings() async {
    return await _channel.invokeMethod<String>('openVendorBatterySettings') ??
        '';
  }

  Future<String> openVendorAutostartSettings() async {
    return await _channel.invokeMethod<String>('openVendorAutostartSettings') ??
        '';
  }

  Future<String> openDeveloperOptions() async {
    return await _channel.invokeMethod<String>('openDeveloperOptions') ?? '';
  }

  Future<Map<String, dynamic>> codeGraphInfo() async {
    final value = await _channel.invokeMethod<Map<Object?, Object?>>(
      'codeGraphInfo',
    );
    return value?.map((key, value) => MapEntry('$key', value)) ??
        <String, dynamic>{};
  }

  Future<Map<String, dynamic>> setCodeGraphEnabled(bool enabled) async {
    final value = await _channel.invokeMethod<Map<Object?, Object?>>(
      'setCodeGraphEnabled',
      {'enabled': enabled},
    );
    return value?.map((key, value) => MapEntry('$key', value)) ??
        <String, dynamic>{};
  }

  Future<Map<String, dynamic>> deleteCodeGraphComponent() async {
    final value = await _channel.invokeMethod<Map<Object?, Object?>>(
      'deleteCodeGraphComponent',
    );
    return value?.map((key, value) => MapEntry('$key', value)) ??
        <String, dynamic>{};
  }

  Future<WorkspaceInfo?> workspaceInfo() async {
    final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'workspaceInfo',
    );
    return map == null ? null : WorkspaceInfo.fromMap(map);
  }

  /// Returns the fixed provider/models of a special-edition build, if any.
  Future<SpecialEditionInfo?> specialEditionInfo() async {
    final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'specialEditionInfo',
    );
    if (map == null) return null;
    final info = SpecialEditionInfo.fromMap(map);
    return info.enabled ? info : null;
  }

  /// Seeds the bundled key and fixed model config into local prefs/overlay.
  Future<SpecialEditionInfo?> applySpecialEdition() async {
    final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'applySpecialEdition',
    );
    if (map == null) return null;
    final info = SpecialEditionInfo.fromMap(map);
    return info.enabled ? info : null;
  }

  /// Switches the fixed model, selecting its provider and bundled key.
  Future<SpecialEditionInfo?> applySpecialEditionModel(String model) async {
    final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'applySpecialEditionModel',
      {'model': model},
    );
    if (map == null) return null;
    final info = SpecialEditionInfo.fromMap(map);
    return info.enabled ? info : null;
  }

  Future<String> requestAllFilesAccess() async {
    return await _channel.invokeMethod<String>('requestAllFilesAccess') ?? '';
  }

  static const _voiceChannel = MethodChannel('dsh_mobile/voice');

  Future<String?> startVoiceInput() async {
    return await _voiceChannel.invokeMethod<String>('start');
  }

  Future<RuntimeStatus> _run(String method) async {
    lastError = null;
    final poll = Timer.periodic(const Duration(milliseconds: 600), (_) {
      unawaited(refresh());
    });
    try {
      final map = await _channel.invokeMethod<Map<dynamic, dynamic>>(method);
      status = map == null ? status : RuntimeStatus.fromMap(map);
      if (status.state == RuntimeState.error) lastError = status.message;
      notifyListeners();
      return status;
    } on PlatformException catch (error) {
      lastError = error.message ?? error.code;
      status = RuntimeStatus(state: RuntimeState.error, message: lastError);
      notifyListeners();
      return status;
    } finally {
      poll.cancel();
      unawaited(refresh());
    }
  }
}
