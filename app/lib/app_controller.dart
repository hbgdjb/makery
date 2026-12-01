import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/foreground.dart';
import 'core/models.dart';
import 'core/net/mobile_client.dart';
import 'core/notifications.dart';
import 'core/plugins/plugin_models.dart';
import 'core/plugins/plugin_repository.dart';
import 'core/runtime/runtime_controller.dart';
import 'core/special_edition.dart';
import 'core/storage/device_store.dart';
import 'core/study_courses.dart';
import 'core/workspaces.dart';

/// How one session is presented in the phone's workspace grouping.
class SessionWorkspace {
  const SessionWorkspace({
    required this.key,
    required this.label,
    required this.order,
    this.path,
    this.workspaceId,
  });

  final String key;
  final String label;
  final int order;
  final String? path;
  final String? workspaceId;
}

class AppController extends ChangeNotifier {
  /// Remote (desktop pairing) is intentionally paused for now. The local Host
  /// and its loopback gateway remain enabled; flip this to restore remote UI.
  static const bool remoteEnabled = false;

  AppController({
    required this.client,
    DeviceStore? store,
    RuntimeController? runtime,
  }) : store = store ?? DeviceStore(),
       runtime = runtime ?? RuntimeController() {
    client.addListener(_onClientChanged);
    this.runtime.addListener(_notify);
    _eventSub = client.events.listen(_onEvent);
    // The Host can die or be frozen while the app sits on the home, settings or
    // session list. ChatPage used to be the only supervisor; outside it the
    // client reconnected forever and the local runtime was never started
    // again. A lightweight timer makes local-mode recovery global.
    _localSupervisor = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _superviseLocalConnection(),
    );
  }

  final MobileClient client;
  final DeviceStore store;
  final RuntimeController runtime;

  SavedDevice? device;
  SavedDevice? localDevice;
  bool isLocalMode = false;
  List<SessionSummary> sessions = const [];
  List<DshWorkspace> dshWorkspaces = const [];
  Set<String> archivedSessionIds = const {};
  Set<String> pinnedSessionIds = const {};
  bool loadingSessions = false;
  String? error;
  ApprovalRequest? approval;
  ThemeMode themeMode = ThemeMode.system;
  List<WorkspaceRecord> workspaces = const [];
  List<WorkspaceVolume> workspaceVolumes = const [];
  SpecialEditionInfo? specialEdition;
  String? activeWorkspaceId;
  String? _workspaceRoot;
  PluginContributionSet pluginContributions = const PluginContributionSet();
  bool loadingPluginContributions = false;
  int _pluginContributionsRequest = 0;
  bool _wasConnected = false;
  bool studyAvailable = false;
  bool studyDefaultOnNewSession = false;
  List<StudyCourse> studyCourses = const [];

  static const _themeModeKey = 'appearance_mode';
  static const _studyDefaultKey = 'study_default_new_session';
  static const _studyCoursesKey = 'study_courses_v1';
  static const _legacyWorkspaceKey = 'local_workspace_path';
  static const _workspacesKey = 'local_workspaces_v2';
  static const _activeWorkspaceKey = 'local_workspace_active_v2';
  static const _pendingModelResetKey = 'pending_dsh_model_reset';

  /// Remember that the DSH-side model settings still need to be cleared. Called
  /// when the user resets the model while the Host is unreachable, or when the
  /// gateway rejects the reset.
  Future<void> markPendingModelReset({bool clearKeys = true}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_pendingModelResetKey, clearKeys);
  }

  /// A new model save supersedes a pending reset.
  Future<void> clearPendingModelReset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingModelResetKey);
  }

  /// Retry the DSH-side reset after the client reconnects. Keeps the flag when
  /// the gateway is still unreachable so the next connection tries again.
  Future<void> runPendingModelReset() async {
    final prefs = await SharedPreferences.getInstance();
    final clearKeys = prefs.getBool(_pendingModelResetKey);
    if (clearKeys == null || !client.isConnected) return;
    try {
      final result = await client.resetModel(clearKeys: clearKeys);
      final warnings = result['warnings'];
      if (warnings is List && warnings.isNotEmpty) return;
      await prefs.remove(_pendingModelResetKey);
    } catch (_) {
      // Keep the flag; the next connection retries.
    }
  }

  WorkspaceRecord? get activeWorkspace {
    for (final workspace in workspaces) {
      if (workspace.id == activeWorkspaceId) return workspace;
    }
    return workspaces.isEmpty ? null : workspaces.first;
  }

  String? get workspacePath => activeWorkspace?.path;

  /// Resolve one session's display group without assuming the Host has a
  /// Workspace record. Host membership wins; otherwise the app-managed
  /// workspace whose path matches `cwd` supplies the name; otherwise the
  /// session falls back to its cwd basename or 「未分组」.
  SessionWorkspace sessionWorkspace(SessionSummary session) {
    final cwd = _normalizedPath(session.cwd);
    for (var index = 0; index < dshWorkspaces.length; index++) {
      final workspace = dshWorkspaces[index];
      final bySession = workspace.sessionIds.contains(session.sessionId);
      final byPath = cwd != null && _normalizedPath(workspace.path) == cwd;
      if (!bySession && !byPath) continue;
      final title = workspace.title.trim();
      return SessionWorkspace(
        key: 'host:${workspace.workspaceId}',
        label: title.isNotEmpty ? title : _baseName(workspace.path),
        order: index,
        path: workspace.path,
        workspaceId: workspace.workspaceId,
      );
    }
    for (var index = 0; index < workspaces.length; index++) {
      final workspace = workspaces[index];
      if (cwd == null || _normalizedPath(workspace.path) != cwd) continue;
      return SessionWorkspace(
        key: 'local:${workspace.id}',
        label: workspace.name,
        order: 1000 + index,
        path: workspace.path,
      );
    }
    if (cwd != null && cwd.isNotEmpty) {
      return SessionWorkspace(
        key: 'cwd:$cwd',
        label: _baseName(cwd),
        order: 100000,
        path: cwd,
      );
    }
    return const SessionWorkspace(
      key: 'ungrouped',
      label: '未分组',
      order: 100001,
    );
  }

  bool isPinned(String sessionId) => pinnedSessionIds.contains(sessionId);

  bool isArchived(String sessionId) => archivedSessionIds.contains(sessionId);

  bool get workspaceStateAvailable => dshWorkspaces.isNotEmpty;

  String? _normalizedPath(String? value) {
    var text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    text = text.replaceAll('\\', '/');
    while (text.length > 1 && text.endsWith('/')) {
      text = text.substring(0, text.length - 1);
    }
    return text;
  }

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final clean = normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
    final index = clean.lastIndexOf('/');
    final name = index >= 0 ? clean.substring(index + 1) : clean;
    return name.isEmpty ? '未分组' : name;
  }

  bool get codeGraphEnabled => runtime.status.codeGraphEnabled;

  Future<void> setCodeGraphEnabled(bool enabled) async {
    await runtime.setCodeGraphEnabled(enabled);
    await runtime.refresh();
    notifyListeners();
  }

  List<PluginContribution> get mainPluginContributions =>
      pluginContributions.byPlacement(PluginPlacement.main);

  List<PluginContribution> get sessionPluginContributions => pluginContributions
      .byPlacement(PluginPlacement.sessionView)
      .followedBy(pluginContributions.byPlacement(PluginPlacement.rightTab))
      .toList();

  List<PluginContribution> pluginContributionsFor(String plugin) =>
      pluginContributions.forPlugin(plugin);

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  Timer? _refreshTimer;
  Timer? _localSupervisor;
  DateTime _lastLocalRecovery = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;
  bool _startingLocal = false;

  ConnectionPhase get phase => client.phase;
  bool get connected => client.isConnected;
  bool get filesEnabled => client.hello?['capabilities']?['files'] == true;
  bool get terminalEnabled =>
      client.hello?['capabilities']?['terminal'] == true;

  Future<void> init() async {
    await _loadThemeMode();
    await _loadStudyDefault();
    await _loadStudyCourses();
    await _loadSpecialEdition();
    await _loadWorkspaces();
    localDevice = await store.load(local: true);
    if (!remoteEnabled) {
      device = localDevice;
      _notify();
      if (localDevice != null) {
        unawaited(startLocalMode());
      }
      return;
    }
    device = await store.load();
    if (device != null) {
      await client.connectSaved(device!);
      if (client.isConnected) {
        await loadSessions();
        await DshForeground.start('已连接 ${client.host ?? device!.host}');
        unawaited(runPendingModelReset());
      }
    }
    _notify();
  }

  /// Restart the local runtime when the app is disconnected outside a chat.
  ///
  /// This is deliberately conservative: only local mode, only while the client
  /// is disconnected, at most once every 45 seconds, and never while a start is
  /// already in flight. It cannot fight the user's explicit "forget device"
  /// (which clears [localDevice] first).
  void _superviseLocalConnection() {
    if (_disposed || localDevice == null || remoteEnabled) return;
    if (_startingLocal || client.isConnected) return;
    final phase = client.phase;
    if (phase == ConnectionPhase.connecting ||
        phase == ConnectionPhase.pairingRequired) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastLocalRecovery) < const Duration(seconds: 45)) {
      return;
    }
    _lastLocalRecovery = now;
    unawaited(startLocalMode());
  }

  /// Start the bundled Host, then resume or pair with it.
  Future<void> startLocalMode() async {
    if (_startingLocal) return;
    if (client.isConnected && isLocalMode) return;
    _startingLocal = true;
    error = null;
    _notify();
    try {
      // A host that froze in the background still reports pid + open port.
      // Probe first so a fake RUNNING state cannot short-circuit start() and
      // leave the app reconnecting to a suspended process forever.
      var status = await runtime.restartIfUnresponsive();
      if (!status.isRunning) {
        status = await runtime.start();
      }
      if (!status.isRunning) {
        error = status.message ?? '本机 Agent 启动失败';
        _notify();
        return;
      }

      final existing = localDevice;
      if (existing != null) {
        await client.connectSaved(existing);
        if (client.isConnected) {
          device = existing;
          isLocalMode = true;
          await loadSessions();
          // The runtime's own foreground service already keeps the process
          // alive. A second generic foreground service would add a
          // "远程连接" notification plus WiFi/wake locks that a loopback-only
          // connection does not need.
          await DshForeground.stop();
          unawaited(runPendingModelReset());
          _notify();
          return;
        }
      }

      for (var attempt = 0; attempt < 2; attempt++) {
        final connect = await runtime.readConnect();
        if (connect == null) {
          error = '无法读取本机配对信息';
          _notify();
          return;
        }
        await client.connectForPairing(
          host: '127.0.0.1',
          port: connect.port,
          fingerprint: connect.fingerprint,
        );
        try {
          final saved = await client.pair(code: connect.code, label: '本机 Agent');
          localDevice = saved;
          device = saved;
          isLocalMode = true;
          await store.save(saved, local: true);
          await loadSessions();
          // The runtime's own foreground service already keeps the process
          // alive. A second generic foreground service would add a
          // "远程连接" notification plus WiFi/wake locks that a loopback-only
          // connection does not need.
          await DshForeground.stop();
          unawaited(runPendingModelReset());
          _notify();
          return;
        } catch (exception) {
          // The one-time code may expire while the runtime is starting.
          if (attempt == 0) {
            status = await runtime.restart();
            if (!status.isRunning) {
              error = status.message ?? '本机 Agent 重启失败';
              _notify();
              return;
            }
            continue;
          }
          rethrow;
        }
      }
    } catch (exception) {
      error = _message(exception);
      _notify();
    } finally {
      _startingLocal = false;
    }
  }

  /// Refresh the mobile-surface entries declared by installed plugins.
  ///
  /// The gateway only reads package manifests, so this is a cheap viewer RPC.
  /// A transient failure keeps the previous entries instead of emptying the
  /// drawer.
  Future<void> refreshPluginContributions() async {
    if (client.phase != ConnectionPhase.connected) return;
    final request = ++_pluginContributionsRequest;
    loadingPluginContributions = true;
    _notify();
    try {
      final result = await PluginRepository(MobilePluginApi(client))
          .mobileContributions();
      if (request != _pluginContributionsRequest || _disposed) return;
      pluginContributions = result;
    } catch (_) {
      // Keep the last known entries; the next resume/refresh retries.
    } finally {
      if (request == _pluginContributionsRequest && !_disposed) {
        loadingPluginContributions = false;
        _notify();
      }
    }
  }

  Future<void> _loadThemeMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      themeMode = switch (prefs.getString(_themeModeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
    } catch (_) {
      // Appearance preference is best-effort; fall back to following the system.
      themeMode = ThemeMode.system;
    }
  }

  Future<void> _loadStudyDefault() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      studyDefaultOnNewSession = prefs.getBool(_studyDefaultKey) ?? false;
    } catch (_) {
      studyDefaultOnNewSession = false;
    }
  }

  Future<void> _loadStudyCourses() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      studyCourses = StudyCourse.decodeList(prefs.getString(_studyCoursesKey));
    } catch (_) {
      studyCourses = const [];
    }
  }

  Future<void> _persistStudyCourses() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _studyCoursesKey,
        StudyCourse.encodeList(studyCourses),
      );
    } catch (_) {
      // Best-effort; the in-memory list stays usable.
    }
  }

  WorkspaceRecord? workspaceForCourse(StudyCourse course) {
    for (final workspace in workspaces) {
      if (workspace.id == course.workspaceId) return workspace;
    }
    return null;
  }

  StudyCourse createStudyCourse({
    required String name,
    required String workspaceId,
    required String rubric,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final course = StudyCourse(
      id: 'course_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      workspaceId: workspaceId,
      rubric: rubric.trim(),
      createdAt: now,
      updatedAt: now,
    );
    studyCourses = [...studyCourses, course];
    _notify();
    unawaited(_persistStudyCourses());
    return course;
  }

  StudyCourse updateStudyCourse(
    StudyCourse course, {
    required String name,
    required String workspaceId,
    required String rubric,
  }) {
    final next = StudyCourse(
      id: course.id,
      name: name.trim(),
      workspaceId: workspaceId,
      rubric: rubric.trim(),
      createdAt: course.createdAt,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    studyCourses = [
      for (final item in studyCourses)
        if (item.id == course.id) next else item,
    ];
    _notify();
    unawaited(_persistStudyCourses());
    return next;
  }

  void deleteStudyCourse(String id) {
    studyCourses = studyCourses.where((item) => item.id != id).toList();
    _notify();
    unawaited(_persistStudyCourses());
  }

  /// Write the course rubric into `<workspace>/.dsh-study/rubric.md` so the
  /// agent can read it with its file tool. Only local workspaces are writable.
  Future<bool> writeCourseRubric(StudyCourse course) async {
    if (!isLocalMode) return false;
    final workspace = workspaceForCourse(course);
    if (workspace == null) return false;
    try {
      final dir = Directory('${workspace.path}/.dsh-study');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/rubric.md');
      await file.writeAsString(course.rubric, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Create a study session in the course workspace and write its rubric.
  Future<({String sessionId, bool rubricWritten})> enterStudyCourse(
    StudyCourse course,
  ) async {
    final rubricWritten = await writeCourseRubric(course);
    final id = await createSession(
      workspaceId: course.workspaceId,
      study: true,
    );
    return (sessionId: id, rubricWritten: rubricWritten);
  }

  Future<void> setStudyDefault(bool value) async {
    studyDefaultOnNewSession = value;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_studyDefaultKey, value);
    } catch (_) {
      // Best-effort preference.
    }
  }

  Future<void> refreshStudyCapabilities() async {
    if (!connected) {
      studyAvailable = false;
      _notify();
      return;
    }
    try {
      final result = await client.studyCapabilities();
      studyAvailable = result['available'] == true;
    } catch (_) {
      studyAvailable = false;
    }
    _notify();
  }

  Future<Map<String, dynamic>> studyState(String sessionId) {
    return client.studyState(sessionId);
  }

  Future<Map<String, dynamic>> setStudyMode(String sessionId, bool active) {
    return client.setStudyMode(sessionId, active);
  }

  /// Create a session and enable the study mode before the first prompt, so the
  /// mode's policy and tools are present from the first model step.
  Future<String> enterStudy({String? workspaceId}) {
    return createSession(workspaceId: workspaceId, study: true);
  }

  /// Special-edition builds pin the provider/models and seed the bundled key
  /// before the Host starts. The standard APK has no such asset and stays
  /// completely unchanged.
  Future<void> _loadSpecialEdition() async {
    try {
      final info = await runtime.specialEditionInfo();
      if (info == null) return;
      specialEdition = info;
      try {
        final applied = await runtime.applySpecialEdition();
        if (applied != null) specialEdition = applied;
      } catch (_) {
        // Keep the read-only info so the page can show a useful warning.
      }
    } catch (_) {
      specialEdition = null;
    }
  }

  Future<void> _loadWorkspaces() async {
    String? legacyPath;
    List<WorkspaceRecord> saved = const [];
    String? savedActive;
    try {
      final prefs = await SharedPreferences.getInstance();
      legacyPath = prefs.getString(_legacyWorkspaceKey);
      saved = WorkspaceRecord.decodeList(prefs.getString(_workspacesKey));
      savedActive = prefs.getString(_activeWorkspaceKey);
    } catch (_) {
      // Workspace metadata is best-effort; the runtime default still applies.
    }
    WorkspaceInfo? info;
    try {
      info = await runtime.workspaceInfo();
    } catch (_) {
      info = null;
    }
    _workspaceRoot = info?.defaultRoot;
    workspaceVolumes = _volumesOrFallback(info?.volumes ?? const []);

    if (saved.isEmpty) {
      final initial = (legacyPath != null && legacyPath.trim().isNotEmpty)
          ? legacyPath.trim()
          : _workspaceRoot;
      if (initial != null && initial.isNotEmpty) {
        saved = [
          WorkspaceRecord(
            id: 'ws_default',
            name: '默认工作区',
            path: initial,
            createdAtMs: DateTime.now().millisecondsSinceEpoch,
            volumeId: _volumeIdForPath(initial),
          ),
        ];
        savedActive = 'ws_default';
      }
    }
    workspaces = saved;
    if (savedActive != null && saved.any((item) => item.id == savedActive)) {
      activeWorkspaceId = savedActive;
    } else {
      activeWorkspaceId = saved.isEmpty ? null : saved.first.id;
    }
    await _persistWorkspaces();
  }

  Future<void> _persistWorkspaces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _workspacesKey,
        jsonEncode(workspaces.map((item) => item.toJson()).toList()),
      );
      if (activeWorkspaceId != null) {
        await prefs.setString(_activeWorkspaceKey, activeWorkspaceId!);
      }
    } catch (_) {
      // The in-memory list still applies.
    }
  }

  /// Create an app-managed workspace directory and select it for new sessions.
  ///
  /// The caller supplies only a display name and an optional volume; MAKERY
  /// still allocates the path and resolves duplicate names.
  Future<WorkspaceRecord> createWorkspace([
    String? name,
    String? volumeId,
  ]) async {
    if (workspaceVolumes.isEmpty) {
      await refreshWorkspaceVolumes();
    }
    final WorkspaceVolume? volume;
    if (volumeId != null) {
      volume = volumeById(volumeId);
      if (volume == null) {
        throw StateError('所选存储位置不可用，请重新选择');
      }
    } else {
      volume = defaultWorkspaceVolume;
    }
    if (volume == null) {
      throw StateError('没有可用的存储位置');
    }
    if (!volume.isMounted) {
      throw StateError('所选存储位置未挂载，请重新选择');
    }
    final root = volume.rootPath;
    if (root.trim().isEmpty) {
      throw StateError('存储位置不可用');
    }

    final display = (name == null || name.trim().isEmpty)
        ? '工作区 ${workspaces.length + 1}'
        : name.trim();
    final base = workspaceDirectoryName(display);
    var path = joinWorkspacePath(root, base);
    try {
      await Directory(root).create(recursive: true);
      var suffix = 2;
      while (workspaces.any((item) => item.path == path) ||
          await Directory(path).exists()) {
        path = joinWorkspacePath(root, '$base-$suffix');
        suffix++;
      }
      await Directory(path).create(recursive: true);
    } catch (exception) {
      throw StateError('无法在「${volume.label}」创建工作区：$exception');
    }
    final record = WorkspaceRecord(
      id: 'ws_${DateTime.now().microsecondsSinceEpoch}',
      name: display,
      path: path,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      volumeId: volume.id,
    );
    workspaces = [...workspaces, record];
    activeWorkspaceId = record.id;
    await _persistWorkspaces();
    _notify();
    return record;
  }

  /// Re-read mounted volumes, for example after the user inserts an SD card.
  Future<void> refreshWorkspaceVolumes() async {
    try {
      final info = await runtime.workspaceInfo();
      if (info == null) return;
      if (info.defaultRoot.isNotEmpty) _workspaceRoot = info.defaultRoot;
      workspaceVolumes = _volumesOrFallback(info.volumes);
      _notify();
    } catch (_) {
      // Keep the last known list; the page shows mounted/unmounted state.
    }
  }

  WorkspaceVolume? volumeById(String id) {
    for (final volume in workspaceVolumes) {
      if (volume.id == id) return volume;
    }
    return null;
  }

  /// The volume containing [workspace], by recorded id or by path prefix.
  WorkspaceVolume? volumeForWorkspace(WorkspaceRecord workspace) {
    final volumeId = workspace.volumeId;
    if (volumeId != null && volumeId.isNotEmpty) {
      for (final volume in workspaceVolumes) {
        if (volume.id == volumeId) return volume;
      }
    }
    for (final volume in workspaceVolumes) {
      if (workspaceBelongsToVolume(workspace.path, volume)) return volume;
    }
    return null;
  }

  /// Volume selected by default in the create dialog.
  WorkspaceVolume? get defaultWorkspaceVolume {
    final root = _workspaceRoot
        ?.replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+$'), '');
    if (root != null && root.isNotEmpty) {
      for (final volume in workspaceVolumes) {
        if (volume.normalizedRootPath == root) return volume;
      }
    }
    for (final volume in workspaceVolumes) {
      if (volume.isMounted) return volume;
    }
    return workspaceVolumes.isEmpty ? null : workspaceVolumes.first;
  }

  List<WorkspaceVolume> _volumesOrFallback(List<WorkspaceVolume> volumes) {
    if (volumes.isNotEmpty) return volumes;
    final root = _workspaceRoot;
    if (root == null || root.isEmpty) return const [];
    return [
      WorkspaceVolume(
        id: 'default',
        label: '设备存储',
        rootPath: root,
        kind: 'primary',
        state: 'mounted',
        removable: false,
        emulated: true,
        freeBytes: 0,
        totalBytes: 0,
      ),
    ];
  }

  String? _volumeIdForPath(String path) {
    for (final volume in workspaceVolumes) {
      if (workspaceBelongsToVolume(path, volume)) return volume.id;
    }
    return null;
  }

  Future<void> selectWorkspace(String id) async {
    if (!workspaces.any((item) => item.id == id)) return;
    activeWorkspaceId = id;
    _notify();
    await _persistWorkspaces();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (themeMode == mode) return;
    themeMode = mode;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_themeModeKey, switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      });
    } catch (_) {
      // Persisting is optional; the in-memory choice still applies.
    }
  }

  Future<void> pair({
    required String host,
    required int port,
    required String fingerprint,
    required String code,
    required String label,
    List<String> hosts = const [],
  }) async {
    error = null;
    _notify();
    try {
      if (!client.isConnected || client.host != host || client.port != port) {
        final ready = await client.connectForPairing(
          host: host,
          port: port,
          fingerprint: fingerprint,
          hosts: hosts,
        );
        if (!ready) {
          // Surface the real connection error instead of the misleading
          // "NOT_CONNECTED" from a pairing request on a dead socket.
          error = client.error ?? '无法连接电脑';
          _notify();
          return;
        }
      }
      final saved = await client.pair(code: code, label: label, hosts: hosts);
      device = saved;
      await store.save(saved);
      await loadSessions();
      await DshForeground.start('已连接 ${client.host ?? saved.host}');
      unawaited(runPendingModelReset());
    } catch (exception) {
      error = _message(exception);
      _notify();
    }
  }

  Future<void> reconnect() async {
    if (device == null) return;
    error = null;
    _notify();
    await client.connectSaved(device!);
    if (client.isConnected) {
      await loadSessions();
      unawaited(runPendingModelReset());
    }
  }

  /// Replace the address list for the paired computer (keeping the token).
  Future<void> updateHosts(List<String> hosts) async {
    final current = device;
    if (current == null) return;
    final updated = SavedDevice(
      host: current.host,
      port: current.port,
      fingerprint: current.fingerprint,
      deviceId: current.deviceId,
      token: current.token,
      label: current.label,
      hosts: hosts,
      lastHost: current.lastHost,
    );
    if (_sameAddresses(updated, current)) return;
    device = updated;
    client.device = updated;
    await store.save(updated);
    _notify();
  }

  /// Forget an address that no longer works; the last one cannot be removed.
  Future<void> removeHost(String address) async {
    final current = device;
    if (current == null ||
        current.hosts.length <= 1 ||
        !current.hosts.contains(address)) {
      return;
    }
    final remaining = current.hosts.where((item) => item != address).toList();
    final nextHost = current.host == address ? remaining.first : current.host;
    final updated = SavedDevice(
      host: nextHost,
      port: current.port,
      fingerprint: current.fingerprint,
      deviceId: current.deviceId,
      token: current.token,
      label: current.label,
      hosts: remaining,
      lastHost: nextHost,
    );
    device = updated;
    client.device = updated;
    await store.save(updated);
    _notify();
  }

  bool _sameAddresses(SavedDevice left, SavedDevice right) {
    if (left.hosts.length != right.hosts.length) return false;
    for (var i = 0; i < left.hosts.length; i++) {
      if (left.hosts[i] != right.hosts[i]) return false;
    }
    return left.lastHost == right.lastHost;
  }

  Future<void> loadSessions() async {
    if (!client.isConnected) return;
    loadingSessions = true;
    _notify();
    try {
      final nextSessions = await client.listSessions();
      try {
        final snapshot = await client.workspaceSnapshot();
        dshWorkspaces = snapshot.items;
        archivedSessionIds = snapshot.archivedSessionIds;
        pinnedSessionIds = snapshot.pinnedSessionIds;
      } catch (_) {
        // Workspace grouping is additive: keep the flat session list usable
        // while an older Host does not expose workspace.list yet.
      }
      sessions = nextSessions;
      error = null;
    } catch (exception) {
      error = _message(exception);
    } finally {
      loadingSessions = false;
      _notify();
    }
  }

  Future<void> setSessionPinned(
    SessionSummary session, {
    required bool pinned,
  }) async {
    final next = await client.pinSession(session.sessionId, pinned: pinned);
    pinnedSessionIds = next;
    _notify();
  }

  Future<void> setSessionArchived(
    SessionSummary session, {
    required bool archived,
    bool stopActivity = false,
  }) async {
    final next = await client.archiveSession(
      session.sessionId,
      archived: archived,
      stopActivity: stopActivity,
    );
    archivedSessionIds = next;
    if (archived) {
      pinnedSessionIds = {...pinnedSessionIds}..remove(session.sessionId);
    }
    _notify();
  }

  Future<void> renameSession(SessionSummary session, String title) async {
    await client.renameSession(session.sessionId, title);
    await loadSessions();
  }

  Future<String> createSession({
    String? workspaceId,
    bool study = false,
  }) async {
    WorkspaceRecord? workspace;
    if (workspaceId != null) {
      for (final item in workspaces) {
        if (item.id == workspaceId) {
          workspace = item;
          break;
        }
      }
    }
    workspace ??= activeWorkspace;
    if (workspace != null && isLocalMode) {
      var exists = false;
      try {
        exists = await Directory(workspace.path).exists();
      } catch (_) {
        exists = false;
      }
      if (!exists) {
        throw StateError('工作区「${workspace.name}」所在存储未挂载或目录不存在');
      }
      activeWorkspaceId = workspace.id;
      unawaited(_persistWorkspaces());
    }
    final id = await client.createSession(
      cwd: isLocalMode ? workspace?.path : null,
    );
    if (study) {
      await client.setStudyMode(id, true);
    }
    await loadSessions();
    return id;
  }

  Future<void> decideApproval(String outcome) async {
    final current = approval;
    if (current == null) return;
    approval = null;
    _notify();
    try {
      await client.decide(current.approvalId, outcome);
    } catch (exception) {
      error = _message(exception);
      _notify();
    }
  }

  void dismissApproval() {
    approval = null;
    _notify();
  }

  Future<void> forgetDevice() async {
    final local = isLocalMode;
    if (local && client.isConnected) {
      try {
        // Durability barrier before the Host process stops; a failed flush
        // must not block the user from removing the local runtime.
        await client.flushHost();
      } catch (_) {
        // Best effort.
      }
    }
    await client.disconnect(forget: true);
    if (local) {
      await store.clear(local: true);
      localDevice = null;
      isLocalMode = false;
      await runtime.stop();
    } else {
      await store.clear();
    }
    device = null;
    sessions = const [];
    approval = null;
    await DshForeground.stop();
    _notify();
  }

  void _onClientChanged() {
    // A successful fallback switches the active address; persist it so the
    // next launch starts with the address that actually works.
    final current = client.device;
    final saved = device;
    if (current != null &&
        (saved == null ||
            current.host != saved.host ||
            current.lastHost != saved.lastHost)) {
      device = current;
      unawaited(store.save(current));
    }
    final connected = client.isConnected;
    if (connected && !_wasConnected) {
      unawaited(refreshPluginContributions());
      unawaited(refreshStudyCapabilities());
    }
    _wasConnected = connected;
    _notify();
  }

  void _onEvent(Map<String, dynamic> event) {
    final name = event['event'] as String?;
    final data =
        (event['data'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    if (name == 'session.changed') {
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(milliseconds: 500), loadSessions);
    } else if (name == 'session.status') {
      final sessionId = data['sessionId'] as String?;
      final running = data['running'] == true;
      if (sessionId != null) {
        sessions = sessions
            .map(
              (session) => session.sessionId == sessionId
                  ? session.copyWith(running: running)
                  : session,
            )
            .toList();
        _notify();
      }
    } else if (name == 'approval.request') {
      approval = ApprovalRequest.fromJson(data);
      _notify();
    } else if (name == 'approval.resolved') {
      final approvalId = data['approvalId'] as String?;
      final current = approval;
      if (current != null &&
          (approvalId == null || current.approvalId == approvalId)) {
        approval = null;
        if (approvalId != null) {
          Notifications.cancel(('approval:$approvalId').hashCode & 0x7fffffff);
        }
        _notify();
      }
    } else if (name == 'plugin.operation') {
      final state = data['state'] as String?;
      if (state != null && state != 'running') {
        unawaited(refreshPluginContributions());
      }
    } else if (name == 'notify') {
      _handleNotification(data);
    } else if (name == 'client.resync') {
      loadSessions();
    }
  }

  void _handleNotification(Map<String, dynamic> data) {
    final kind = data['kind'] as String?;
    final sessionId = data['sessionId'] as String?;
    var sessionTitle = (data['title'] as String?) ?? '';
    if (sessionTitle.isEmpty) {
      for (final session in sessions) {
        if (session.sessionId == sessionId) {
          sessionTitle = session.title;
          break;
        }
      }
    }
    if (sessionTitle.isEmpty) sessionTitle = 'MAKERY 会话';
    if (kind == 'approval') {
      final approvalId = (data['approvalId'] as String?) ?? '';
      final tool = (data['toolName'] as String?) ?? '工具';
      Notifications.show(
        id: ('approval:$approvalId').hashCode & 0x7fffffff,
        title: '待审批 · $sessionTitle',
        body: '$tool 等待你的确认',
      );
    } else if (kind == 'turn-end') {
      final reason = (data['reason'] as String?) ?? 'completed';
      Notifications.show(
        id:
            ('turn:$sessionId:${DateTime.now().millisecondsSinceEpoch}')
                .hashCode &
            0x7fffffff,
        title: sessionTitle,
        body: reason == 'completed' ? '任务已完成' : '任务结束：$reason',
      );
    }
  }

  String _message(Object exception) {
    final text = exception.toString();
    return text.replaceFirst(RegExp(r'^RpcException: '), '');
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _refreshTimer?.cancel();
    _localSupervisor?.cancel();
    _eventSub?.cancel();
    client.removeListener(_onClientChanged);
    runtime.removeListener(_notify);
    runtime.dispose();
    super.dispose();
  }
}
