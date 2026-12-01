import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../models.dart';
import 'protocol.dart';
import 'tls_pin.dart';

enum ConnectionPhase {
  disconnected,
  connecting,
  pairingRequired,
  connected,
  reconnecting,
  error,
}

enum _ConnectOutcome {
  connected,
  pairingRequired,
  authFailed,
  failed,
  superseded,
}

List<String> _mergeAddresses(String primary, Iterable<String> extra) {
  final result = <String>[];
  void add(String value) {
    final clean = value.trim();
    if (clean.isNotEmpty && !result.contains(clean)) result.add(clean);
  }

  add(primary);
  for (final value in extra) {
    add(value);
  }
  return result;
}

class MobileClient extends ChangeNotifier {
  MobileClient();

  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  bool _manualClose = false;
  int _nextId = 1;
  int _lastSeq = 0;
  int _backoffSeconds = 1;
  int _connectGeneration = 0;
  Future<void>? _connectSavedTask;
  /// Last moment any frame (event, RPC result, pong) arrived. A frozen or
  /// wedged Host leaves the TCP socket open but stops answering pings; without
  /// this timestamp the app would keep a fake "connected" state forever.
  DateTime? _lastInboundAt;
  bool _stalled = false;
  String? _bootId;

  /// A Host that stops answering pings for this long is treated as dead even
  /// if the socket still reports open. Pings run every 15s, so this tolerates
  /// two missed answers; the gateway itself drops a silent peer after 45s.
  static const Duration _stallDeadline = Duration(seconds: 45);

  final Map<String, Completer<Map<String, dynamic>>> _pending = {};

  ConnectionPhase phase = ConnectionPhase.disconnected;
  String? error;
  String? host;
  int? port;
  String? fingerprint;
  Map<String, dynamic>? hello;
  SavedDevice? device;

  Stream<Map<String, dynamic>> get events => _events.stream;

  bool get isConnected => phase == ConnectionPhase.connected;

  int get lastSeq => _lastSeq;

  /// Connect using every known address, preferring the one that worked last.
  /// A dead LAN address (campus Wi-Fi, AP isolation) fails fast and falls
  /// through to a Tailscale/WireGuard address.
  Future<void> connectSaved(SavedDevice saved) {
    // Lifecycle resume, the retry button, and the reconnect timer can all ask
    // for a connection in the same second. Reuse the in-flight attempt instead
    // of letting each caller close the socket opened by the previous one.
    final active = _connectSavedTask;
    if (active != null) return active;
    final task = _connectSaved(saved);
    _connectSavedTask = task;
    return task.whenComplete(() {
      if (identical(_connectSavedTask, task)) _connectSavedTask = null;
    });
  }

  Future<void> _connectSaved(SavedDevice saved) async {
    device = saved;
    _manualClose = false;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    await _closeSocket();
    final addresses = saved.addresses;
    for (var i = 0; i < addresses.length; i++) {
      if (_manualClose) return;
      final address = addresses[i];
      final outcome = await _connect(
        host: address,
        port: saved.port,
        fingerprint: saved.fingerprint,
        saved: saved,
        // Fail over quickly, but give the final candidate room for a slow
        // TLS handshake on low-end devices.
        connectTimeout: Duration(seconds: i == addresses.length - 1 ? 12 : 3),
        scheduleReconnectOnFailure: false,
      );
      if (outcome == _ConnectOutcome.superseded) return;
      if (outcome == _ConnectOutcome.connected ||
          outcome == _ConnectOutcome.authFailed) {
        return;
      }
    }
    if (_manualClose) return;
    _scheduleReconnect();
  }

  Future<bool> connectForPairing({
    required String host,
    required int port,
    required String fingerprint,
    List<String> hosts = const [],
  }) async {
    device = null;
    _manualClose = false;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    await _closeSocket();
    final addresses = _mergeAddresses(host, hosts);
    for (var i = 0; i < addresses.length; i++) {
      if (_manualClose) return false;
      final address = addresses[i];
      final outcome = await _connect(
        host: address,
        port: port,
        fingerprint: fingerprint,
        connectTimeout: Duration(seconds: i == addresses.length - 1 ? 12 : 3),
        scheduleReconnectOnFailure: false,
      );
      if (outcome == _ConnectOutcome.superseded) return false;
      if (outcome == _ConnectOutcome.pairingRequired ||
          outcome == _ConnectOutcome.connected) {
        return true;
      }
    }
    return false;
  }

  Future<_ConnectOutcome> _connect({
    required String host,
    required int port,
    required String fingerprint,
    SavedDevice? saved,
    Duration connectTimeout = const Duration(seconds: 12),
    bool scheduleReconnectOnFailure = true,
  }) async {
    _manualClose = false;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    final generation = ++_connectGeneration;
    await _closeSocket();
    if (generation != _connectGeneration || _manualClose) {
      return _ConnectOutcome.superseded;
    }
    this.host = host;
    this.port = port;
    this.fingerprint = fingerprint;
    phase = ConnectionPhase.connecting;
    error = null;
    notifyListeners();
    debugPrint(
      '[dsh] connecting $host:$port (timeout ${connectTimeout.inSeconds}s)',
    );

    WebSocket? socket;
    try {
      final client = pinnedHttpClient(
        fingerprint,
        connectionTimeout: connectTimeout,
      );
      socket = await WebSocket.connect(
        Uri(scheme: 'wss', host: host, port: port, path: '/mobile').toString(),
        customClient: client,
      ).timeout(connectTimeout);
      if (generation != _connectGeneration || _manualClose) {
        await socket.close();
        return _ConnectOutcome.superseded;
      }
      final activeSocket = socket;
      _socket = activeSocket;
      _subscription = activeSocket.listen(
        (raw) {
          if (identical(_socket, activeSocket)) _onRaw(raw);
        },
        onDone: () => _onSocketDone(activeSocket),
        onError: (Object error) => _onSocketError(activeSocket, error),
        cancelOnError: false,
      );
      hello = await request('sys.hello', {}, timeout: connectTimeout);
      if (generation != _connectGeneration || _manualClose) {
        if (identical(_socket, activeSocket)) await _closeSocket();
        return _ConnectOutcome.superseded;
      }
      // A Host restart resets the gateway's event sequence. Replaying with the
      // previous process's lastSeq can inject stale events (including an old
      // session.error) into a fresh transcript. Start a new sequence on a new
      // bootId; the per-session follow snapshot is the authoritative state.
      final bootId = hello?['bootId']?.toString();
      if (bootId != null && bootId.isNotEmpty) {
        if (_bootId != null && _bootId != bootId) {
          _lastSeq = 0;
        }
        _bootId = bootId;
      }
      if (saved != null) {
        final result = await request('sys.resume', {
          'deviceId': saved.deviceId,
          'token': saved.token,
          'lastSeq': _lastSeq,
        });
        if (generation != _connectGeneration || _manualClose) {
          if (identical(_socket, activeSocket)) await _closeSocket();
          return _ConnectOutcome.superseded;
        }
        device = saved.withHost(host);
        phase = ConnectionPhase.connected;
        _backoffSeconds = 1;
        _stalled = false;
        _lastInboundAt = DateTime.now();
        _startPing();
        notifyListeners();
        debugPrint('[dsh] connected $host:$port');
        if (result['resyncRequired'] == true) {
          _events.add({'event': 'client.resync', 'data': <String, dynamic>{}});
        }
        return _ConnectOutcome.connected;
      } else {
        phase = ConnectionPhase.pairingRequired;
        notifyListeners();
        return _ConnectOutcome.pairingRequired;
      }
    } on RpcException catch (exception) {
      if (generation != _connectGeneration) return _ConnectOutcome.superseded;
      debugPrint(
        '[dsh] connect $host:$port rpc error: ${exception.code} ${exception.message}',
      );
      if (exception.code == 'AUTH_FAILED' || exception.code == 'NOT_PAIRED') {
        device = null;
        error = '设备令牌已失效，请重新配对';
        phase = ConnectionPhase.error;
        notifyListeners();
        return _ConnectOutcome.authFailed;
      }
      error = _friendlyError(exception);
      phase = ConnectionPhase.error;
      notifyListeners();
      if (scheduleReconnectOnFailure) _scheduleReconnect();
      return _ConnectOutcome.failed;
    } catch (exception) {
      if (generation != _connectGeneration) return _ConnectOutcome.superseded;
      debugPrint('[dsh] connect $host:$port failed: $exception');
      error = _friendlyError(exception);
      phase = ConnectionPhase.error;
      notifyListeners();
      if (scheduleReconnectOnFailure) _scheduleReconnect();
      return _ConnectOutcome.failed;
    }
  }

  Future<SavedDevice> pair({
    required String code,
    required String label,
    List<String> hosts = const [],
  }) async {
    if (host == null || port == null || fingerprint == null) {
      throw RpcException('NOT_CONNECTED', '请先连接电脑');
    }
    final result = await request('pair.request', {
      'code': code,
      'label': label,
    });
    final connectedHost = host!;
    final saved = SavedDevice(
      host: connectedHost,
      port: port!,
      fingerprint: fingerprint!,
      deviceId: result['deviceId'] as String,
      token: result['token'] as String,
      label: label,
      hosts: _mergeAddresses(connectedHost, hosts),
      lastHost: connectedHost,
    );
    device = saved;
    phase = ConnectionPhase.connected;
    _backoffSeconds = 1;
    _stalled = false;
    _lastInboundAt = DateTime.now();
    _startPing();
    notifyListeners();
    return saved;
  }

  Future<Map<String, dynamic>> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 20),
  }) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) {
      throw RpcException('NOT_CONNECTED', '连接已断开');
    }
    final id = 'c${_nextId++}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    socket.add(
      jsonEncode({'v': 1, 'id': id, 'method': method, 'params': params}),
    );
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw RpcException('TIMEOUT', '请求超时: $method', retryable: true);
      },
    );
  }

  Future<List<SessionSummary>> listSessions() async {
    final result = await request('session.list', {});
    final items = (result['items'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((item) => SessionSummary.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<String> createSession({String? cwd, String? agentPreset}) async {
    final result = await request('session.create', {
      if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
      if (agentPreset != null && agentPreset.isNotEmpty)
        'agentPreset': agentPreset,
    });
    return result['sessionId'] as String;
  }

  Future<WorkspaceSnapshot> workspaceSnapshot() async {
    final result = await request('workspace.list', const {});
    return WorkspaceSnapshot.fromJson(result);
  }

  Future<Set<String>> pinSession(String sessionId, {bool pinned = true}) async {
    final result = await request(
      pinned ? 'workspace.pinSession' : 'workspace.unpinSession',
      {'sessionId': sessionId},
    );
    return ((result['pinnedSessionIds'] as List?) ?? const [])
        .whereType<String>()
        .toSet();
  }

  Future<Set<String>> archiveSession(
    String sessionId, {
    bool archived = true,
    bool stopActivity = false,
  }) async {
    final result = await request(
      archived ? 'workspace.archiveSession' : 'workspace.unarchiveSession',
      {
        'sessionId': sessionId,
        if (archived && stopActivity) 'stopActivity': true,
      },
    );
    return ((result['archivedSessionIds'] as List?) ?? const [])
        .whereType<String>()
        .toSet();
  }

  Future<void> renameSession(String sessionId, String title) async {
    await request('session.rename', {'sessionId': sessionId, 'title': title});
  }

  Future<void> follow(String sessionId, {bool force = false}) async {
    // The gateway now waits for the first snapshot (up to 15s) before it
    // answers, so the default 20s RPC deadline is too tight.
    await request('session.follow', {
      'sessionId': sessionId,
      if (force) 'force': true,
    }, timeout: const Duration(seconds: 30));
  }

  /// Read stored history directly from the persistence backend.
  ///
  /// Used only when the live follow stream cannot be established; the result
  /// is a read-only, possibly truncated transcript.
  Future<Map<String, dynamic>> history(
    String sessionId, {
    int maxMessages = 200,
  }) async {
    return await request('session.history', {
      'sessionId': sessionId,
      'maxMessages': maxMessages,
    }, timeout: const Duration(seconds: 30));
  }

  /// Create a new session from the readable prefix of [sessionId].
  ///
  /// This is the repair path for a session whose live subscription cannot be
  /// restored: the Host forks the stored log without resuming the old agent.
  Future<String> forkSession(String sessionId, {int? atSeq}) async {
    final result = await request('session.fork', {
      'sessionId': sessionId,
      'atSeq': ?atSeq,
    }, timeout: const Duration(seconds: 90));
    final child = result['sessionId'];
    if (child is! String || child.isEmpty) {
      throw RpcException('UPSTREAM', '派生会话失败：未返回新会话 ID');
    }
    return child;
  }

  /// Force the Host to flush all active session write handles.
  Future<void> flushHost() async {
    await request('host.flush', const {}, timeout: const Duration(seconds: 5));
  }

  Future<Map<String, dynamic>> modelCatalog() async {
    return await request('session.modelCatalog', const {});
  }

  Future<Map<String, dynamic>> projections(String sessionId) async {
    return await request('session.projections', {'sessionId': sessionId});
  }

  /// Fast all-time token totals from the Host's session summaries.
  Future<Map<String, dynamic>> usageHeadline() async {
    return await request(
      'usage.headline',
      const {},
      timeout: const Duration(seconds: 20),
    );
  }

  /// Cross-session usage with day/model buckets. The first warm-up scan may
  /// take several seconds; the gateway returns `complete: false` and the
  /// caller can poll again to continue from its persisted cursor.
  Future<Map<String, dynamic>> usageSummary({int? budgetMs}) async {
    return await request(
      'usage.summary',
      {'budgetMs': ?budgetMs},
      timeout: const Duration(seconds: 35),
    );
  }

  Future<Uint8List> readAttachment(
    String sessionId,
    MessageImage image,
  ) async {
    final result = await request(
      'session.attachment',
      {'sessionId': sessionId, 'attachment': image.toJson()},
      timeout: const Duration(seconds: 30),
    );
    return base64Decode((result['data'] as String?) ?? '');
  }

  Future<Map<String, dynamic>> permissionState(String sessionId) async {
    return await request('session.permissionState', {'sessionId': sessionId});
  }

  Future<Map<String, dynamic>> setPermission(
    String sessionId, {
    String? preset,
    bool? planMode,
  }) async {
    return await request('session.setPermission', {
      'sessionId': sessionId,
      'preset': ?preset,
      'planMode': ?planMode,
    });
  }

  Future<Map<String, dynamic>> setPlanMode(
    String sessionId,
    bool active,
  ) async {
    return await request('session.setPlanMode', {
      'sessionId': sessionId,
      'active': active,
    });
  }

  Future<Map<String, dynamic>> studyCapabilities() async {
    return await request('study.capabilities', const {});
  }

  Future<Map<String, dynamic>> studyState(String sessionId) async {
    return await request('study.state', {'sessionId': sessionId});
  }

  Future<Map<String, dynamic>> setStudyMode(
    String sessionId,
    bool active,
  ) async {
    return await request('study.setMode', {
      'sessionId': sessionId,
      'active': active,
    });
  }

  Future<Map<String, dynamic>> configureModel({
    required String name,
    required String baseURL,
    required String api,
    required String model,
    required List<String> models,
    String preset = '',
    String apiKey = '',
    String searchApiKey = '',
    bool useSavedKey = false,
    bool useSavedSearchKey = false,
    bool savedKeyActive = false,
    bool savedSearchKeyActive = false,
    bool clearModelKey = false,
    bool clearSearchKey = false,
    bool revokeModelKey = false,
    bool revokeSearchKey = false,
    bool reuseModelKeyForSearch = false,
    bool vision = true,
    String modelsSource = '',
    int? discoveredAt,
  }) async {
    return await request('models.configure', {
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
      'savedKeyActive': savedKeyActive,
      'savedSearchKeyActive': savedSearchKeyActive,
      'clearModelKey': clearModelKey,
      'clearSearchKey': clearSearchKey,
      'revokeModelKey': revokeModelKey,
      'revokeSearchKey': revokeSearchKey,
      'reuseModelKeyForSearch': reuseModelKeyForSearch,
      'vision': vision,
      'modelsSource': modelsSource,
      'discoveredAt': ?discoveredAt,
    });
  }

  Future<Map<String, dynamic>> resetModel({bool clearKeys = true}) async {
    return await request('models.reset', {'clearKeys': clearKeys});
  }

  Future<Map<String, dynamic>> agentPresets(String sessionId) async {
    return await request('session.agentPresets', {'sessionId': sessionId});
  }

  Future<Map<String, dynamic>> selectAgentPreset(
    String sessionId,
    String agentPreset,
  ) async {
    return await request('session.selectAgentPreset', {
      'sessionId': sessionId,
      'agentPreset': agentPreset,
    });
  }

  Future<Map<String, dynamic>> pluginsList({
    bool includeEntries = true,
    bool includeRows = true,
    bool includeIcons = false,
  }) async {
    return await request('plugins.list', {
      'includeEntries': includeEntries,
      'includeRows': includeRows,
      'includeIcons': includeIcons,
    });
  }

  Future<Map<String, dynamic>> pluginMobileContributions() async {
    return await request('plugins.mobileContributions', const {});
  }

  Future<Map<String, dynamic>> pluginSettings() async {
    return await request('plugins.settings', const {});
  }

  Future<Map<String, dynamic>> setPluginSettings({
    required bool allowAdvancedSources,
  }) async {
    return await request('plugins.setSettings', {
      'allowAdvancedSources': allowAdvancedSources,
    });
  }

  Future<Map<String, dynamic>> setBundleEnabled(
    String name,
    bool enabled,
  ) async {
    return await request('plugins.setBundleEnabled', {
      'name': name,
      'enabled': enabled,
    });
  }

  Future<Map<String, dynamic>> setPluginEnabled(
    String entryId,
    bool enabled,
  ) async {
    return await request('plugins.setPluginEnabled', {
      'entryId': entryId,
      'enabled': enabled,
    });
  }

  Future<Map<String, dynamic>> pluginIndexes() async {
    return await request('plugins.indexes', const {});
  }

  Future<void> setPluginIndexes(List<String> urls) async {
    await request('plugins.setIndexes', {'urls': urls});
  }

  Future<Map<String, dynamic>> pluginCatalog({
    required String url,
    String query = '',
    int offset = 0,
    int limit = 40,
    bool refresh = false,
  }) async {
    return await request('plugins.catalog', {
      'url': url,
      if (query.trim().isNotEmpty) 'query': query.trim(),
      'offset': offset,
      'limit': limit,
      if (refresh) 'refresh': true,
    }, timeout: const Duration(seconds: 30));
  }

  Future<Map<String, dynamic>> pluginEntryDetail({
    required String url,
    required String name,
    required String version,
    String language = 'zh',
    bool refresh = false,
  }) async {
    return await request('plugins.entryDetail', {
      'url': url,
      'name': name,
      'version': version,
      'language': language,
      if (refresh) 'refresh': true,
    }, timeout: const Duration(seconds: 60));
  }

  Future<Map<String, dynamic>> pluginDetail(
    String name, {
    String language = 'zh',
  }) async {
    return await request('plugins.detail', {
      'name': name,
      'language': language,
    });
  }

  Future<Map<String, dynamic>> pluginRegistries() async {
    return await request('plugins.registries', const {});
  }

  Future<Map<String, dynamic>> pluginInspect({
    required String spec,
    String? registry,
    bool advanced = false,
  }) async {
    return await request('plugins.inspect', {
      'spec': spec,
      'registry': ?registry,
      'advanced': advanced,
    }, timeout: const Duration(seconds: 40));
  }

  Future<Map<String, dynamic>> pluginInstall({
    required String spec,
    String? registry,
    String? expectedName,
    String? expectedVersion,
    bool enabled = true,
    bool saveExact = true,
    bool advanced = false,
  }) async {
    return await request('plugins.install', {
      'spec': spec,
      'registry': ?registry,
      'expectedName': ?expectedName,
      'expectedVersion': ?expectedVersion,
      'enabled': enabled,
      'saveExact': saveExact,
      'advanced': advanced,
    }, timeout: const Duration(seconds: 45));
  }

  Future<Map<String, dynamic>> pluginUninstall(String name) async {
    return await request('plugins.uninstall', {'name': name});
  }

  Future<Map<String, dynamic>> pluginUpdate({
    required String name,
    required String version,
  }) async {
    return await request('plugins.update', {'name': name, 'version': version});
  }

  Future<Map<String, dynamic>> pluginCancelInstall(String operationId) async {
    return await request('plugins.cancelInstall', {'operationId': operationId});
  }

  Future<Map<String, dynamic>> pluginOperation(String operationId) async {
    return await request('plugins.operation', {'operationId': operationId});
  }

  Future<Map<String, dynamic>> pluginLastOperation() async {
    return await request('plugins.lastOperation', const {});
  }

  Future<Map<String, dynamic>> pluginCheckUpdates(List<String> names) async {
    return await request('plugins.checkUpdates', {
      'names': names,
    }, timeout: const Duration(seconds: 180));
  }

  Future<Map<String, dynamic>> skillsList() async {
    return await request('skills.list', const {});
  }

  Future<Map<String, dynamic>> skillRead(String slug) async {
    return await request('skills.read', {
      'slug': slug,
    }, timeout: const Duration(seconds: 30));
  }

  Future<Map<String, dynamic>> skillSave({
    String? slug,
    required String skillMd,
  }) async {
    return await request('skills.save', {
      'slug': ?slug,
      'skillMd': skillMd,
    }, timeout: const Duration(seconds: 30));
  }

  Future<Map<String, dynamic>> skillDelete(String slug) async {
    return await request('skills.delete', {'slug': slug});
  }

  Future<Map<String, dynamic>> skillSetEnabled(
    String slug,
    bool enabled,
  ) async {
    return await request('skills.setEnabled', {
      'slug': slug,
      'enabled': enabled,
    });
  }

  Future<Map<String, dynamic>> skillValidate(
    List<Map<String, dynamic>> entries,
  ) async {
    return await request('skills.validate', {
      'entries': entries,
    }, timeout: const Duration(seconds: 30));
  }

  Future<Map<String, dynamic>> skillInstall(
    List<Map<String, dynamic>> entries, {
    bool overwrite = false,
  }) async {
    return await request('skills.install', {
      'entries': entries,
      'overwrite': overwrite,
    }, timeout: const Duration(seconds: 60));
  }

  Future<Map<String, dynamic>> skillExport(String slug) async {
    return await request('skills.export', {
      'slug': slug,
    }, timeout: const Duration(seconds: 30));
  }

  Future<Map<String, dynamic>> codeGraphInfo() async {
    return await request('codegraph.info', const {});
  }

  Future<Map<String, dynamic>> codeGraphStatus(String workspace) async {
    return await request('codegraph.status', {
      'workspace': workspace,
    }, timeout: const Duration(seconds: 30));
  }

  Future<Map<String, dynamic>> codeGraphStart(
    String workspace, {
    required String kind,
  }) async {
    return await request('codegraph.$kind', {'workspace': workspace});
  }

  Future<Map<String, dynamic>> codeGraphOperation(String operationId) async {
    return await request('codegraph.operation', {'operationId': operationId});
  }

  Future<Map<String, dynamic>> codeGraphCancel(String operationId) async {
    return await request('codegraph.cancel', {'operationId': operationId});
  }

  Future<Map<String, dynamic>> codeGraphDelete(String workspace) async {
    return await request('codegraph.delete', {'workspace': workspace});
  }

  Future<Map<String, dynamic>> selectModel(
    String sessionId, {
    required String provider,
    required String model,
    String? reasoningEffort,
  }) async {
    final params = <String, dynamic>{
      'sessionId': sessionId,
      'provider': provider,
      'model': model,
    };
    if (reasoningEffort != null) params['reasoningEffort'] = reasoningEffort;
    return await request('session.selectModel', params);
  }

  Future<void> unfollow(String sessionId) async {
    await request('session.unfollow', {'sessionId': sessionId});
  }

  Future<PromptAck> prompt(
    String sessionId,
    String text, {
    String? receiptId,
    List<Map<String, String>>? attachments,
    String? requestId,
    String? delivery,
  }) async {
    final result = await request('session.prompt', {
      'sessionId': sessionId,
      'text': text,
      'receiptId': ?receiptId,
      if (attachments != null && attachments.isNotEmpty)
        'attachments': attachments,
      'requestId': ?requestId,
      'delivery': ?delivery,
    });
    return PromptAck(
      requestId: (result['requestId'] as String?) ?? requestId ?? '',
      delivery: (result['delivery'] as String?) ?? delivery ?? 'queue',
      fallback: result['fallback'] == true,
    );
  }

  Future<void> cancel(String sessionId) async {
    await request('session.cancel', {'sessionId': sessionId});
  }

  Future<void> decide(String approvalId, String outcome) async {
    await request('approval.decide', {
      'approvalId': approvalId,
      'outcome': outcome,
    });
  }

  Future<void> answerQuestion(
    String requestId,
    List<Map<String, dynamic>> answers,
  ) async {
    await request('question.answer', {
      'requestId': requestId,
      'answers': answers,
    });
  }

  Future<void> cancelQuestion(String requestId) async {
    await request('question.cancel', {'requestId': requestId});
  }

  Future<List<Map<String, dynamic>>> pendingQuestions(String sessionId) async {
    final result = await request('question.pending', {'sessionId': sessionId});
    final items = result['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  Future<Map<String, dynamic>> page(String sessionId) async {
    return request('session.page', {'sessionId': sessionId});
  }

  Future<WorkspaceListing> listFiles(String sessionId, String path) async {
    final result = await request('file.list', {
      'sessionId': sessionId,
      'path': path,
    });
    return WorkspaceListing.fromJson(result);
  }

  Future<Map<String, dynamic>> statFile(
    String sessionId,
    String path,
  ) {
    return request('file.stat', {'sessionId': sessionId, 'path': path});
  }

  Future<Map<String, dynamic>> readFile(
    String sessionId,
    String path, {
    int offset = 1,
    int limit = 400,
  }) {
    return request('file.read', {
      'sessionId': sessionId,
      'path': path,
      'offset': offset,
      'limit': limit,
    });
  }

  Future<Uint8List> readFileBytes(
    String sessionId,
    String path, {
    int offset = 0,
    int length = 262144,
  }) async {
    final result = await request('file.readBytes', {
      'sessionId': sessionId,
      'path': path,
      'offset': offset,
      'length': length,
    });
    return base64Decode((result['data'] as String?) ?? '');
  }

  Future<String> uploadFile(
    String sessionId,
    String name,
    Uint8List bytes, {
    String? mediaType,
  }) async {
    final start = await request('file.upload.start', {
      'sessionId': sessionId,
      'name': name,
      'size': bytes.length,
      'mediaType': ?mediaType,
    });
    final uploadId = start['uploadId'] as String;
    const chunkSize = 192 * 1024;
    try {
      for (var offset = 0; offset < bytes.length; offset += chunkSize) {
        final end = (offset + chunkSize < bytes.length)
            ? offset + chunkSize
            : bytes.length;
        await request('file.upload.chunk', {
          'uploadId': uploadId,
          'data': base64Encode(bytes.sublist(offset, end)),
        });
      }
      final finish = await request('file.upload.finish', {
        'uploadId': uploadId,
      });
      return finish['receiptId'] as String;
    } catch (_) {
      await request('file.upload.cancel', {
        'uploadId': uploadId,
      }).catchError((_) => <String, dynamic>{});
      rethrow;
    }
  }

  Future<Uint8List> downloadFile(
    String sessionId,
    String path, {
    void Function(int received, int total)? onProgress,
  }) async {
    final start = await request('file.download.start', {
      'sessionId': sessionId,
      'path': path,
    });
    final downloadId = start['downloadId'] as String;
    final total = (start['size'] as num?)?.toInt() ?? 0;
    final builder = BytesBuilder(copy: false);
    var offset = 0;
    try {
      while (true) {
        final chunk = await request('file.download.chunk', {
          'downloadId': downloadId,
          'offset': offset,
          'length': 262144,
        });
        final data = base64Decode((chunk['data'] as String?) ?? '');
        builder.add(data);
        offset += data.length;
        onProgress?.call(offset, total);
        if (chunk['eof'] == true || data.isEmpty) break;
      }
      return builder.takeBytes();
    } catch (_) {
      await request('file.download.cancel', {
        'downloadId': downloadId,
      }).catchError((_) => <String, dynamic>{});
      rethrow;
    }
  }

  Future<List<TerminalInfo>> terminalList(String sessionId) async {
    final result = await request('terminal.list', {'sessionId': sessionId});
    final items = (result['terminals'] as List?) ?? const [];
    return items
        .whereType<Map>()
        .map((item) => TerminalInfo.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<TerminalInfo> terminalCreate(
    String sessionId, {
    String? shellPath,
  }) async {
    final result = await request('terminal.create', {
      'sessionId': sessionId,
      'shellPath': ?shellPath,
    });
    return TerminalInfo.fromJson(result);
  }

  Future<String> terminalFollow(
    String sessionId,
    String terminalId,
    String attachmentId,
  ) async {
    final result = await request('terminal.follow', {
      'sessionId': sessionId,
      'id': terminalId,
      'attachmentId': attachmentId,
    });
    return result['streamId'] as String;
  }

  Future<void> terminalCommand(
    String sessionId,
    String terminalId,
    String attachmentId,
    String command,
  ) async {
    await request('terminal.command', {
      'sessionId': sessionId,
      'id': terminalId,
      'attachmentId': attachmentId,
      'command': command,
    });
  }

  Future<void> terminalResize(
    String sessionId,
    String terminalId,
    String attachmentId,
    int cols,
    int rows,
  ) async {
    await request('terminal.resize', {
      'sessionId': sessionId,
      'id': terminalId,
      'attachmentId': attachmentId,
      'cols': cols,
      'rows': rows,
    });
  }

  Future<void> terminalClose(String sessionId, String terminalId) async {
    await request('terminal.close', {'sessionId': sessionId, 'id': terminalId});
  }

  void _onRaw(dynamic raw) {
    if (raw is! String) return;
    _lastInboundAt = DateTime.now();
    Map<String, dynamic> message;
    try {
      message = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (message['event'] != null) {
      final seq = (message['seq'] as num?)?.toInt() ?? 0;
      if (seq > _lastSeq) _lastSeq = seq;
      _events.add(message);
      return;
    }
    final id = message['id'] as String?;
    if (id == null) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    if (message['ok'] == true) {
      completer.complete(
        Map<String, dynamic>.from(message['result'] as Map? ?? const {}),
      );
    } else {
      final wire = (message['error'] as Map?) ?? const {};
      completer.completeError(
        RpcException(
          (wire['code'] as String?) ?? 'INTERNAL',
          (wire['message'] as String?) ?? '请求失败',
          retryable: wire['retryable'] == true,
          details: wire['details'],
        ),
      );
    }
  }

  void _onSocketDone(WebSocket socket) {
    if (!identical(_socket, socket) || _manualClose) return;
    _failPending(RpcException('DISCONNECTED', '连接已断开', retryable: true));
    phase = ConnectionPhase.reconnecting;
    notifyListeners();
    _scheduleReconnect();
  }

  void _onSocketError(WebSocket socket, Object error) {
    if (!identical(_socket, socket) || _manualClose) return;
    _failPending(
      RpcException('DISCONNECTED', _friendlyError(error), retryable: true),
    );
    phase = ConnectionPhase.reconnecting;
    notifyListeners();
    _scheduleReconnect();
  }

  void _failPending(RpcException error) {
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
  }

  void _scheduleReconnect() {
    if (_manualClose || device == null) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: _backoffSeconds), () {
      final saved = device;
      if (saved == null || _manualClose) return;
      _backoffSeconds = (_backoffSeconds * 2).clamp(1, 30);
      connectSaved(saved);
    });
  }

  void _startPing() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      final socket = _socket;
      if (socket == null || socket.readyState != WebSocket.open) return;
      final last = _lastInboundAt;
      if (last != null &&
          DateTime.now().difference(last) > _stallDeadline &&
          !_stalled) {
        // The socket still looks open, but the Host (or the path to it) has
        // stopped answering. Dropping it is the only way back to a live
        // subscription; keeping it makes every later send look like a dead
        // session.
        _forceReconnect('本机 Agent 无响应，正在重新连接');
        return;
      }
      socket.add(
        jsonEncode({
          'v': 1,
          'type': 'ping',
          'ts': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    });
  }

  /// Verify the peer is actually answering, not merely holding a socket open.
  ///
  /// Used when the app returns to the foreground: a frozen Host can leave the
  /// WebSocket in `open` while no frame has moved for minutes. A failed probe
  /// tears the socket down so the normal reconnect (and, in local mode, the
  /// runtime restart supervisor) can take over.
  Future<bool> checkLiveness({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (!isConnected) return false;
    try {
      await request('sys.ping', const {}, timeout: timeout);
      _lastInboundAt = DateTime.now();
      return true;
    } catch (_) {
      _forceReconnect('本机 Agent 无响应，正在重新连接');
      return false;
    }
  }

  void _forceReconnect(String reason) {
    if (_manualClose || device == null) return;
    if (_stalled) return;
    _stalled = true;
    _failPending(RpcException('DISCONNECTED', reason, retryable: true));
    phase = ConnectionPhase.reconnecting;
    error = reason;
    notifyListeners();
    unawaited(_closeSocket());
    _scheduleReconnect();
  }

  Future<void> disconnect({bool forget = false}) async {
    _manualClose = true;
    _connectGeneration++;
    _connectSavedTask = null;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    await _closeSocket();
    _failPending(RpcException('DISCONNECTED', '连接已关闭'));
    if (forget) device = null;
    phase = ConnectionPhase.disconnected;
    notifyListeners();
  }

  Future<void> _closeSocket() async {
    final socket = _socket;
    _socket = null;
    await _subscription?.cancel();
    _subscription = null;
    try {
      await socket?.close();
    } catch (_) {
      // ignore
    }
  }

  String _friendlyError(Object error) {
    if (error is RpcException) return error.message;
    if (error is TimeoutException) return '连接超时';
    if (error is HandshakeException) return 'TLS 证书校验失败';
    if (error is SocketException) return '无法连接电脑（网络或端口不可达）';
    return error.toString();
  }

  @override
  void dispose() {
    _manualClose = true;
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _subscription?.cancel();
    _socket?.close();
    _events.close();
    super.dispose();
  }
}
