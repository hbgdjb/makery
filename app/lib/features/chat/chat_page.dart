import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'package:smart_latex/smart_latex.dart';

import '../../app_controller.dart';
import '../../core/models.dart';
import '../../core/net/mobile_client.dart';
import '../../core/net/protocol.dart';
import '../../ui/markdown_math.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../files/files_page.dart';
import '../files/html_preview.dart';
import '../models/model_settings_page.dart';
import '../plugins/plugin_surface.dart';
import '../terminal/terminal_page.dart';
import 'attempt_cache.dart';
import 'file_links.dart';
import 'markdown_chunks.dart';
import 'pending_prompt.dart';
import 'question_sheet.dart';
import 'study_cards.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.controller,
    required this.sessionId,
    required this.title,
    this.model,
    this.workspaceLabel,
  });

  final AppController controller;
  final String sessionId;
  final String title;
  final String? model;
  final String? workspaceLabel;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ToolFailureInfo {
  const _ToolFailureInfo({this.tool, this.reason, required this.raw});

  final String? tool;
  final String? reason;
  final String raw;
}

const _autoRepairSentinel = '[[dsh:auto-repair]]';

const _recoverableToolCodes = <String>{
  'MALFORMED_RESPONSE',
  'MULTIPLE_JSON',
  'TRUNCATED',
  'TRUNCATED_TOOL_ARGS',
  'INVALID_JSON',
  'INVALID_TOOL_ARGS',
  'TOOL_ARGUMENTS_INVALID',
  'SCHEMA',
  'SCHEMA_INVALID',
  'TOO_LARGE',
};

final _toolNamePattern = RegExp(r'Tool call\s+"([^"]+)"');
final _toolReasonPattern = RegExp(
  r'\b(MULTIPLE_JSON|TRUNCATED_TOOL_ARGS|TRUNCATED|INVALID_TOOL_ARGS|'
  r'INVALID_JSON|SCHEMA_INVALID|SCHEMA|TOO_LARGE|MALFORMED_RESPONSE)\b',
);
final _recoverableToolPattern = RegExp(
  r'(MULTIPLE_JSON|TRUNCATED|INVALID_JSON|SCHEMA|TOO_LARGE|MALFORMED|'
  r'two different JSON|not valid JSON|unexpected end of JSON)',
  caseSensitive: false,
);

_ToolFailureInfo _parseToolFailure(String? message, String? code) {
  final raw = message ?? '';
  return _ToolFailureInfo(
    tool: _toolNamePattern.firstMatch(raw)?.group(1),
    reason: _toolReasonPattern.firstMatch(raw)?.group(1) ?? code,
    raw: raw,
  );
}

bool _isRecoverableToolFailure(String? code, String? message) {
  if (code != null && _recoverableToolCodes.contains(code)) return true;
  return _recoverableToolPattern.hasMatch(message ?? '');
}

String _buildRepairPrompt(
  String? code,
  String? message, {
  required int attempt,
}) {
  final info = _parseToolFailure(message, code);
  final tool = info.tool == null ? '该工具' : '`${info.tool}`';
  final reason = info.reason ?? '参数解析失败';
  final prefix = '$_autoRepairSentinel 第 $attempt 次自动恢复：';
  return switch (reason) {
    'MULTIPLE_JSON' =>
      '$prefix 上一次 $tool 调用没有执行：参数里出现了两个不同的 JSON 值。'
          '请只重新发起一次该调用：参数必须是单个、完整、合法的 JSON 对象；'
          '不要重复输出同一个调用，不要在 JSON 后追加任何说明文字。'
          '如果需要处理多个目标，请拆成多次调用。',
    'TRUNCATED' || 'TRUNCATED_TOOL_ARGS' =>
      '$prefix 上一次 $tool 调用没有执行：参数不完整，可能被截断。'
          '请重新发起一次该调用，输出完整闭合的单个 JSON 对象；'
          '如果参数过长，请缩小范围后重试。',
    'SCHEMA' || 'SCHEMA_INVALID' =>
      '$prefix 上一次 $tool 调用没有执行：参数校验未通过。'
          '请按工具定义的字段名与类型重新发起一次调用，不要添加未定义字段。',
    'TOO_LARGE' =>
      '$prefix 上一次 $tool 调用没有执行：参数过大。'
          '请缩小范围或拆分参数后重新发起一次调用。',
    _ =>
      '$prefix 上一次 $tool 调用没有执行：参数不是合法 JSON（$reason）。'
          '请重新发起一次调用，只输出一个完整、合法的 JSON 对象；'
          '使用双引号、无尾逗号、无注释，字符串内换行写成 \\n。',
  };
}

class _ChatPageState extends State<ChatPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final Map<String, ChatEntry> _entries = <String, ChatEntry>{};
  final Map<String, Future<Uint8List>> _attachmentBytes = {};

  /// Prompts already handed to the network but not yet confirmed by a server
  /// `user/message`. Kept out of `_entries` so a snapshot can never erase them
  /// and so they cannot split the live process panel.
  final Map<String, PendingPrompt> _pendingPrompts = <String, PendingPrompt>{};
  PromptDelivery _deliveryChoice = PromptDelivery.steer;
  bool _awaitingQueuedTurn = false;
  final Set<String> _expandedTools = <String>{};
  final Set<String> _expandedReasoning = <String>{};
  final Map<String, bool> _processOverrides = <String, bool>{};
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  StreamSubscription<Map<String, dynamic>>? _sub;
  late final Ticker _liveTicker;
  Duration _lastLiveFrame = Duration.zero;

  bool _loading = true;
  bool _snapshotReceived = false;
  bool _readOnly = false;
  bool _errorExpanded = false;
  bool _historyFallbackBusy = false;
  int _followAttempt = 0;
  Timer? _followWatchdog;
  Timer? _followRecoveryTimer;
  Timer? _connectFollowTimer;
  bool _followInFlight = false;
  DateTime? _lastFollowAttemptAt;
  static const Duration _followTimeout = Duration(seconds: 20);
  static const Duration _maxFollowBackoff = Duration(seconds: 8);
  static const Duration _followCooldownReset = Duration(minutes: 2);
  bool _running = false;
  bool _sending = false;
  bool _uploading = false;
  bool _voiceBusy = false;
  List<UploadReceipt> _pendingUploads = const [];
  String? _error;
  String? _errorCode;
  String _liveText = '';
  String _visibleLiveText = '';
  String _liveReasoning = '';
  String? _liveAttempt;
  DateTime? _reasoningStartedAt;
  bool _reasoningFinalized = false;
  int _reasoningSeq = 0;
  bool _bodyStarted = false;
  final AttemptCacheStore _attemptCache = AttemptCacheStore();
  CachedAttempt? _previousAttempt;
  CachedAttempt? _pendingCachedCurrent;
  Timer? _attemptCacheTimer;
  static const Duration _attemptCacheFreshness = Duration(hours: 24);
  /// Above this size the live block renders plain text even if it contains
  /// math; re-parsing tens of KB every tick costs more than the visual gain.
  static const int _liveLatexMaxChars = 12000;
  final ValueNotifier<String> _liveTextNotifier = ValueNotifier<String>('');
  final ValueNotifier<String> _liveReasoningNotifier = ValueNotifier<String>(
    '',
  );
  final ValueNotifier<String> _statusNotifier = ValueNotifier<String>('');
  bool _waitingForAssistant = false;
  bool _followBottom = true;
  bool _scrollScheduled = false;
  DateTime? _lastScrollAt;
  bool _followLost = false;

  /// The last server-reported follow failure, kept visible so a degraded
  /// transcript explains *why* instead of only saying "retrying".
  String? _lastFollowFailure;
  bool _forkBusy = false;
  bool _runtimeRestartBusy = false;

  /// Only a server-classified corrupt session suppresses the automatic retry
  /// loop; the manual "重新订阅" button stays available.
  bool _followRetrySuppressed = false;
  DateTime? _turnStartedAt;
  DateTime? _pausedAt;
  Duration? _frozenFor;
  bool _turnHasActivity = false;
  String? _modelId;
  String? _modelLabel;
  String? _modelEffort;
  Map<String, dynamic>? _permissionData;
  Map<String, dynamic>? _usageData;
  Map<String, dynamic>? _agentPresetData;
  bool _permissionBusy = false;
  bool _agentPresetBusy = false;
  Map<String, dynamic>? _studyState;
  bool _studyBusy = false;
  Map<String, dynamic>? _question;
  bool _questionSheetVisible = false;
  bool _connectionLost = false;

  /// Tracks the client's connected edge. A stall-reconnect replaces the
  /// WebSocket without setting `_connectionLost`, but every server-side
  /// subscription died with the old socket, so the chat must re-subscribe on
  /// every fresh connection.
  bool _clientWasConnected = false;

  /// One automatic "restart the Host" attempt per disconnect episode.
  bool _autoRestartTried = false;
  Timer? _runtimeRestartTimer;
  bool _resumeAfterReconnect = false;
  Timer? _connectionLossTimer;
  int _autoRecoverAttempts = 0;
  final Set<String> _autoRecoverSeen = <String>{};
  bool _autoRecovering = false;
  bool _userStopped = false;
  bool _turnEndedWithError = false;
  bool _pendingAutoRecover = false;
  bool _serverRecoverable = false;
  String? _lastErrorMessage;
  String? _recoverNotice;

  MobileClient get _client => widget.controller.client;

  @override
  void initState() {
    super.initState();
    _modelId = widget.model;
    _modelLabel = widget.model;
    WidgetsBinding.instance.addObserver(this);
    _input.addListener(_onInputChanged);
    _liveTicker = createTicker(_onLiveTick);
    _sub = _client.events.listen(_onEvent);
    _clientWasConnected = _client.isConnected;
    _client.addListener(_onClientChanged);
    // Follow first, then load agent presets: the gateway follow RPC now
    // returns only after the first snapshot, and agentPresets no longer
    // resumes cold sessions, so the two cannot race on the stored log.
    unawaited(_bootstrap());
    unawaited(_restoreAttemptCache());
    unawaited(_refreshPermission());
    unawaited(_refreshUsage());
    unawaited(_refreshQuestion());
    unawaited(_refreshStudyState());
  }

  @override
  void didUpdateWidget(covariant ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.model != oldWidget.model && widget.model != _modelId) {
      setState(() {
        _modelId = widget.model;
        _modelLabel = widget.model;
      });
    }
  }

  Future<void> _bootstrap() async {
    await _follow(fallbackOnFailure: true);
    if (!mounted) return;
    unawaited(_refreshAgentPresets());
  }

  // -------------------------------------------------------------------------
  // Interrupted-attempt cache
  //
  // DSH persists finished assistant messages but not live reasoning or an
  // attempt that was replaced by a retry. Keep the last live attempt locally so
  // returning from a freeze/Host restart can still show the user's earlier
  // thinking and partial body.
  // -------------------------------------------------------------------------

  Future<void> _restoreAttemptCache() async {
    final snapshot = await _attemptCache.load(widget.sessionId);
    if (!mounted) return;
    final previous = snapshot.previous;
    final current = snapshot.current;
    if (previous != null && _attemptIsFresh(previous)) {
      setState(() => _previousAttempt = previous);
      // A superseded attempt is more valuable than the retry that replaced it;
      // the retry is normally in the transcript already.
      if (current != null) {
        unawaited(_attemptCache.clearCurrent(widget.sessionId));
      }
      return;
    }
    if (previous != null) {
      unawaited(_attemptCache.clearPrevious(widget.sessionId));
    }
    if (current == null || !_attemptIsFresh(current)) {
      if (current != null) {
        unawaited(_attemptCache.clearCurrent(widget.sessionId));
      }
      return;
    }
    // A live attempt saved before process death may simply be the same turn
    // that later completed and is now in the snapshot. Wait for the snapshot
    // before deciding: if the committed assistant text starts with this partial
    // body, it was the same attempt and the card would be a duplicate.
    _pendingCachedCurrent = current;
    _resolvePendingCachedCurrent();
  }

  void _resolvePendingCachedCurrent() {
    final pending = _pendingCachedCurrent;
    if (pending == null || !_snapshotReceived) return;
    _pendingCachedCurrent = null;
    final body = pending.body.trim();
    final newest = _entries.values
        .whereType<MessageEntry>()
        .where(
          (entry) => entry.role == 'assistant' && entry.text.trim().isNotEmpty,
        )
        .fold<MessageEntry?>(
          null,
          (best, entry) => best == null || entry.ts >= best.ts ? entry : best,
        );
    if (body.length >= 24 &&
        newest != null &&
        newest.text.trim().startsWith(body)) {
      unawaited(_attemptCache.clearCurrent(widget.sessionId));
      return;
    }
    if (_attemptIsFresh(pending)) {
      _promoteToPrevious(pending);
    } else {
      unawaited(_attemptCache.clearCurrent(widget.sessionId));
    }
  }

  bool _attemptIsFresh(CachedAttempt attempt) {
    if (attempt.savedAtMs <= 0) return false;
    final age = DateTime.now().millisecondsSinceEpoch - attempt.savedAtMs;
    return age >= 0 && age <= _attemptCacheFreshness.inMilliseconds;
  }

  CachedAttempt? _snapshotLiveAttempt() {
    if (_liveText.trim().isEmpty && _liveReasoning.trim().isEmpty) return null;
    return CachedAttempt(
      attemptId: _liveAttempt ?? '',
      reasoning: _liveReasoning,
      body: _liveText,
      startedAtMs:
          _turnStartedAt?.millisecondsSinceEpoch ??
          _reasoningStartedAt?.millisecondsSinceEpoch ??
          0,
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Throttle (not debounce): a continuous stream still persists twice per
  /// second, which bounds what a freezer kill can discard if the process dies
  /// before the pause handler gets to flush.
  void _scheduleAttemptCacheSave() {
    if (_attemptCacheTimer != null) return;
    _attemptCacheTimer = Timer(const Duration(milliseconds: 500), () {
      _attemptCacheTimer = null;
      unawaited(_flushAttemptCache());
    });
  }

  Future<void> _flushAttemptCache() async {
    final attempt = _snapshotLiveAttempt();
    if (attempt == null || !attempt.hasContent) return;
    await _attemptCache.saveCurrent(widget.sessionId, attempt);
  }

  void _promoteToPrevious(CachedAttempt attempt) {
    if (!attempt.hasContent) return;
    _attemptCacheTimer?.cancel();
    _attemptCacheTimer = null;
    if (mounted) {
      setState(() => _previousAttempt = attempt);
    }
    unawaited(_attemptCache.promoteCurrent(widget.sessionId, attempt));
  }

  /// Returns true when the old live attempt was promoted (so its reasoning row
  /// must not also be finalized into the transcript).
  bool _promoteLiveAttemptBeforeReset(String? nextAttemptId) {
    final liveId = _liveAttempt;
    if (nextAttemptId != null && liveId != null && liveId == nextAttemptId) {
      return false;
    }
    if (_liveText.trim().isEmpty && _liveReasoning.trim().isEmpty) return false;
    final attempt = _snapshotLiveAttempt();
    if (attempt == null) return false;
    _promoteToPrevious(attempt);
    return true;
  }

  bool _promoteLiveAttemptIfAny() {
    final attempt = _snapshotLiveAttempt();
    if (attempt == null) return false;
    _promoteToPrevious(attempt);
    return true;
  }

  void _clearCurrentAttemptCache() {
    _attemptCacheTimer?.cancel();
    _attemptCacheTimer = null;
    unawaited(_attemptCache.clearCurrent(widget.sessionId));
  }

  void _dismissPreviousAttempt() {
    setState(() => _previousAttempt = null);
    unawaited(_attemptCache.clearPrevious(widget.sessionId));
  }

  Future<void> _refreshQuestion() async {
    try {
      final items = await _client.pendingQuestions(widget.sessionId);
      if (!mounted || items.isEmpty) return;
      setState(() => _question = items.first);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openQuestionSheet();
      });
    } catch (_) {
      // Older gateways do not expose pending questions.
    }
  }

  Future<void> _openQuestionSheet() async {
    final request = _question;
    if (request == null || _questionSheetVisible || !mounted) return;
    _questionSheetVisible = true;
    final requestId = request['requestId']?.toString() ?? '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: context.palette.bg,
      builder: (_) => QuestionSheet(
        request: request,
        onAnswer: (answers) async {
          await _client.answerQuestion(requestId, answers);
          if (mounted) {
            setState(() => _question = null);
            _updateStatus();
          }
          return true;
        },
        onCancel: () async {
          await _client.cancelQuestion(requestId);
          if (mounted) {
            setState(() => _question = null);
            _updateStatus();
          }
        },
      ),
    );
    _questionSheetVisible = false;
  }

  void _onQuestionRequest(Map<String, dynamic> data) {
    final requestId = data['requestId']?.toString() ?? '';
    if (requestId.isEmpty) return;
    setState(() => _question = data);
    _updateStatus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openQuestionSheet();
    });
  }

  void _onClientChanged() {
    if (!mounted) return;
    final phase = _client.phase;
    final wasConnected = _clientWasConnected;
    _clientWasConnected = phase == ConnectionPhase.connected;
    if (phase == ConnectionPhase.connected) {
      // A follow subscription dies with its WebSocket. Every transition into
      // `connected` is either the first socket or a reconnect; force a fresh
      // follow even when a snapshot was already loaded, otherwise turn/
      // assistant events on this socket never arrive.
      _connectionLossTimer?.cancel();
      _connectionLossTimer = null;
      _runtimeRestartTimer?.cancel();
      _runtimeRestartTimer = null;
      _autoRestartTried = false;
      if (_errorCode == 'CONNECTION_LOST') {
        setState(() {
          _error = null;
          _errorCode = null;
        });
      }
      if (_connectionLost) {
        setState(() {
          _connectionLost = false;
          _resumeAfterReconnect = true;
        });
      }
      // A new WebSocket is a new chance to subscribe. This must not depend on
      // `client.resync`: the first connection of a cold start has lastSeq=0,
      // and a reconnect that missed no events has no resync either.
      if (!wasConnected ||
          _followLost ||
          _readOnly ||
          !_snapshotReceived ||
          _isFollowFailureCode(_errorCode)) {
        _scheduleFollowAfterConnect(force: true);
      }
      return;
    }
    if (phase == ConnectionPhase.reconnecting ||
        phase == ConnectionPhase.error) {
      // The Host may have been killed by the OS while this app process kept
      // running. Give the normal reconnect a moment, then restart the runtime
      // once per disconnect episode.
      if (widget.controller.localDevice != null && !_autoRestartTried) {
        _runtimeRestartTimer ??= Timer(
          const Duration(seconds: 20),
          () => unawaited(_recoverConnection()),
        );
      }
      if ((_running || _sending) && !_connectionLost) {
        setState(() => _connectionLost = true);
        _updateStatus();
        _scrollToBottom();
        _connectionLossTimer?.cancel();
        _connectionLossTimer = Timer(
          const Duration(seconds: 45),
          _giveUpWaiting,
        );
      }
    }
  }

  void _scheduleFollowAfterConnect({bool force = false}) {
    _connectFollowTimer?.cancel();
    _connectFollowTimer = Timer(const Duration(milliseconds: 300), () {
      _connectFollowTimer = null;
      if (!mounted || !_client.isConnected) return;
      if (_followInFlight) {
        // A bootstrap/follow is already running; check again shortly instead
        // of racing it with a second subscription.
        _scheduleFollowAfterConnect(force: force);
        return;
      }
      if (!force && _snapshotReceived && !_readOnly && !_followLost) return;
      _followAttempt = 0;
      unawaited(_follow(force: force, fallbackOnFailure: true));
    });
  }

  void _giveUpWaiting() {
    if (!mounted || !_connectionLost || _client.isConnected) return;
    _connectionLossTimer = null;
    unawaited(_recoverConnection());
  }

  /// Restart the bundled Host after the connection died and the normal
  /// reconnect loop could not bring it back. `runtime.start()` adopts a live
  /// orphan or spawns a fresh Host, then `startLocalMode()` reconnects.
  Future<void> _recoverConnection() async {
    _runtimeRestartTimer?.cancel();
    _runtimeRestartTimer = null;
    if (!mounted || _client.isConnected) return;
    final controller = widget.controller;
    if (controller.localDevice != null && !_autoRestartTried) {
      _autoRestartTried = true;
      await controller.startLocalMode();
      if (!mounted) return;
      if (_client.isConnected) {
        if (_connectionLost) {
          setState(() {
            _connectionLost = false;
            _running = false;
            _waitingForAssistant = false;
            _turnStartedAt = null;
            _error = null;
            _errorCode = null;
          });
        }
        _scheduleFollowAfterConnect();
        _updateStatus();
        return;
      }
    }
    await _client.disconnect();
    if (!mounted) return;
    setState(() {
      _connectionLost = false;
      _running = false;
      _waitingForAssistant = false;
      _turnStartedAt = null;
      _error = '与本机 Agent 的连接已中断，任务已停止等待。点击“重新连接”恢复会话。';
      _errorCode = 'CONNECTION_LOST';
    });
    _updateStatus();
    _scrollToBottom();
  }

  bool _hasAssistantReply(Iterable<ChatEntry> entries) {
    var sawUser = false;
    for (final entry in entries) {
      if (entry is MessageEntry && entry.role == 'user') sawUser = true;
      if (entry is MessageEntry &&
          entry.role == 'assistant' &&
          entry.text.trim().isNotEmpty &&
          sawUser) {
        return true;
      }
    }
    return false;
  }

  Future<void> _reconnectNow() async {
    setState(() {
      _error = null;
      _errorCode = null;
    });
    await widget.controller.startLocalMode();
    if (!mounted) return;
    if (_client.isConnected) {
      setState(() {
        _connectionLost = false;
        _resumeAfterReconnect = true;
      });
      await _follow();
    } else {
      setState(() {
        _error = '仍无法连接本机 Agent，请确认本机运行时已启动。';
        _errorCode = 'CONNECTION_LOST';
      });
    }
  }

  Future<void> _refreshPermission() async {
    try {
      final state = await _client.permissionState(widget.sessionId);
      if (mounted) {
        setState(() => _permissionData = state);
        _scrollToBottom();
      }
    } catch (_) {
      // Older gateways may not expose permission presets yet.
    }
  }

  Future<void> _refreshUsage() async {
    try {
      final projections = await _client.projections(widget.sessionId);
      final values = _mapOf(projections['values']) ?? projections;
      if (!mounted) return;
      // Follow server truth for the model chip: a provider switch can migrate
      // this session to the new default before the next turn, and the summary
      // passed in from the list would otherwise keep showing the old model.
      final selection =
          _mapOf(_mapOf(values['modelSelection'])?['next']) ??
          _mapOf(_mapOf(values['modelSelection'])?['lastUsed']);
      final model = selection?['model']?.toString();
      final effort = selection?['reasoningEffort']?.toString();
      setState(() {
        _usageData = values;
        if (model != null && model.isNotEmpty && model != _modelId) {
          _modelId = model;
          _modelLabel = model;
          _modelEffort = effort;
        }
      });
      _scrollToBottom();
    } catch (_) {
      // Usage is optional; keep the last known projection.
    }
  }

  Future<void> _refreshAgentPresets() async {
    try {
      final data = await _client.agentPresets(widget.sessionId);
      if (mounted) {
        setState(() => _agentPresetData = data);
        _scrollToBottom();
      }
    } catch (_) {
      // Older gateways do not expose the preset roster.
    }
  }

  bool get _studyActive => _studyState?['active'] == true;

  bool get _studyPending =>
      _studyState?['phase'] == 'awaiting_answer' &&
      _mapOf(_studyState?['pendingQuestion']) != null;

  Future<void> _refreshStudyState() async {
    try {
      final state = await _client.studyState(widget.sessionId);
      if (mounted) setState(() => _studyState = state);
    } catch (_) {
      // Older gateways do not expose study mode; hide the chip.
      if (mounted) setState(() => _studyState = null);
    }
  }

  Future<void> _setStudyMode(bool active) async {
    if (_studyBusy) return;
    setState(() => _studyBusy = true);
    try {
      await _client.setStudyMode(widget.sessionId, active);
      await _refreshStudyState();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('学习模式切换失败：$exception')));
    } finally {
      if (mounted) setState(() => _studyBusy = false);
    }
  }

  String get _agentPresetId {
    final current = _agentPresetData?['current']?.toString();
    if (current != null && current.isNotEmpty) return current;
    for (final row in _agentPresetRows) {
      if (row['isDefault'] == true) return row['id']?.toString() ?? 'standard';
    }
    return 'standard';
  }

  bool get _agentPresetLocked => _agentPresetData?['locked'] == true;

  String _presetLabel(String id, [Map<String, dynamic>? row]) {
    final published = row?['name']?.toString();
    if (published != null && published.trim().isNotEmpty) return published;
    return switch (id) {
      'standard' => '标准',
      'minimal' => '极简',
      'ptc' => 'PTC',
      'cordis' => 'Cordis',
      _ => id,
    };
  }

  String _presetDescription(String id, [Map<String, dynamic>? row]) {
    final published = row?['description']?.toString();
    if (published != null && published.trim().isNotEmpty) return published;
    return switch (id) {
      'standard' => '完整工具、技能与子 Agent',
      'minimal' => '只读优先，轻量工具',
      'ptc' => '并行工具调用与工作流',
      'cordis' => '插件、技能与运行时编排',
      _ => 'Agent 预设',
    };
  }

  IconData _presetIcon(String id) => switch (id) {
    'standard' => Icons.widgets_outlined,
    'minimal' => Icons.filter_none_rounded,
    'ptc' => Icons.account_tree_outlined,
    'cordis' => Icons.hub_outlined,
    _ => Icons.tune_rounded,
  };

  List<Map<String, dynamic>> get _agentPresetRows {
    final raw = _agentPresetData?['presets'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  Map<String, dynamic>? _presetRow(String id) {
    for (final row in _agentPresetRows) {
      if (row['id']?.toString() == id) return row;
    }
    return null;
  }

  Map<String, dynamic>? _mapOf(Object? value) {
    if (value is Map) return value.cast<String, dynamic>();
    return null;
  }

  Map<String, dynamic>? get _permissions =>
      _mapOf(_permissionData?['permissions']);

  Map<String, dynamic>? get _planProjection => _mapOf(_permissionData?['plan']);

  String get _currentPermissionPreset {
    final permissions = _permissions;
    final value = permissions?['currentValue'] ?? permissions?['preset'];
    return value?.toString() ?? 'workspace-write';
  }

  bool get _planModeActive {
    final plan = _planProjection;
    return plan?['active'] == true || plan?['pending'] == true;
  }

  String get _permissionMode {
    // Plan mode is a separate switch, not a permission level. Mapping
    // read-only to a distinct mode keeps an old plan-mode session honest
    // instead of silently labelling it "计划模式".
    return switch (_currentPermissionPreset) {
      'danger-full-access' => 'full',
      'auto' => 'auto',
      'read-only' => 'readonly',
      _ => 'confirm',
    };
  }

  String get _permissionLabel => switch (_permissionMode) {
    'auto' => '自主模式',
    'full' => '完全访问',
    'readonly' => '只读',
    _ => '工作区可写',
  };

  String get _modeChipLabel =>
      _planModeActive ? '$_permissionLabel · 计划' : _permissionLabel;

  IconData get _permissionIcon => switch (_permissionMode) {
    'auto' => Icons.auto_awesome_outlined,
    'full' => Icons.lock_open_rounded,
    'readonly' => Icons.lock_outline,
    _ => Icons.verified_user_outlined,
  };

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  bool _onScrollNotification(ScrollNotification notification) {
    // Content growth and programmatic jumps also emit scroll metrics. Only a
    // real drag/wheel gesture may turn auto-follow off.
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _followBottom = notification.metrics.extentAfter < 160;
    } else if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.reverse) {
        _followBottom = false;
      } else if (notification.direction == ScrollDirection.forward) {
        _followBottom = notification.metrics.extentAfter < 160;
      }
    }
    return false;
  }

  Future<void> _follow({
    bool force = false,
    bool fallbackOnFailure = false,
  }) async {
    _followWatchdog?.cancel();
    _followWatchdog = Timer(_followTimeout, _onFollowTimeout);
    _followInFlight = true;
    try {
      await _client.follow(widget.sessionId, force: force);
      _followWatchdog?.cancel();
      _followWatchdog = null;
    } catch (exception) {
      _followWatchdog?.cancel();
      _followWatchdog = null;
      if (!mounted) return;
      final code = _followFailureCode(exception);
      _lastFollowFailure = '$code：$exception';
      setState(() {
        _followLost = true;
        _followRetrySuppressed = code == 'SESSION_CORRUPT';
        // Never leave the full-page spinner running after the subscription
        // failed: a snapshot that will never arrive must not mean "loading".
        _loading = false;
        _error = '实时更新订阅失败：$exception';
        _errorCode = code;
      });
      _updateStatus();
      if (fallbackOnFailure) {
        unawaited(_loadHistoryFallback());
      } else {
        _scheduleFollowRetry();
      }
      return;
    } finally {
      _followInFlight = false;
    }
    // The gateway answers after the first frame, but the snapshot frame may
    // land a moment later. Arm the fallback retry only if no snapshot arrives;
    // the normal path clears it in _applySnapshot.
    _scheduleFollowRetryIfStillLost();
  }

  /// Re-validate the live subscription after an accepted prompt.
  ///
  /// A follow created while the session was cold can stay "active" on a
  /// disposed observation: it never yields the next turn's frames, and a
  /// non-force follow would reuse it. Forcing a new subscription after the
  /// prompt starts the turn rebinds to the live session and restores events.
  Future<void> _ensureLiveFollowAfterPrompt() async {
    if (!mounted || !_client.isConnected || _followInFlight) return;
    await _follow(force: true, fallbackOnFailure: true);
  }

  void _onFollowTimeout() {
    _followWatchdog = null;
    _followInFlight = false;
    if (!mounted || _snapshotReceived) return;
    setState(() {
      _loading = false;
      _followLost = true;
      _errorCode = 'FOLLOW_TIMEOUT';
      _error = '会话加载超时：本机 Agent 没有返回会话快照，正在自动重试…';
    });
    _updateStatus();
    unawaited(_loadHistoryFallback());
    _scheduleFollowRetry();
  }

  String _followFailureCode(Object exception) {
    if (exception is RpcException) {
      switch (exception.code) {
        case 'SESSION_CORRUPT':
        case 'SESSION_BUSY':
        case 'SESSION_NOT_FOUND':
        case 'SESSION_INCOMPATIBLE':
        case 'UPSTREAM':
          return exception.code;
      }
    }
    return 'UPSTREAM';
  }

  bool _isFollowFailureCode(String? code) =>
      code == 'FOLLOW_TIMEOUT' ||
      code == 'FOLLOW_FAILED' ||
      code == 'SESSION_CORRUPT' ||
      code == 'SESSION_BUSY' ||
      code == 'SESSION_NOT_FOUND' ||
      code == 'SESSION_INCOMPATIBLE' ||
      code == 'DEGRADED';

  Duration _followBackoff(int attempt) {
    final exponent = (attempt - 1).clamp(0, 5).toInt();
    final milliseconds = (300 * (1 << exponent))
        .clamp(300, _maxFollowBackoff.inMilliseconds)
        .toInt();
    return Duration(milliseconds: milliseconds);
  }

  /// Keep trying to re-establish the live stream while the page is open.
  /// A failed follow is a temporary state, never a permanent one.
  void _scheduleFollowRetry() {
    if (!mounted || _followRetrySuppressed) return;
    if (_followRecoveryTimer != null) return;
    if (!_followLost && !_readOnly) return;
    final attempt = _followAttempt == 0 ? 1 : _followAttempt;
    _followRecoveryTimer = Timer(_followBackoff(attempt), () {
      _followRecoveryTimer = null;
      if (!mounted || (!_followLost && !_readOnly)) return;
      if (!_client.isConnected) {
        // Reconnect handling will trigger a follow as soon as the socket is up.
        return;
      }
      unawaited(_retryFollow(automatic: true));
    });
  }

  void _scheduleFollowRetryIfStillLost() {
    // The RPC ack can precede the snapshot frame; give it a beat before
    // deciding the subscription is still missing.
    Future<void>.delayed(const Duration(seconds: 1), () {
      if (!mounted || _snapshotReceived) return;
      if (_followLost || _readOnly) {
        _scheduleFollowRetry();
        return;
      }
      // The follow RPC returned success but no snapshot frame followed: never
      // leave the page on an endless spinner. Treat it as a lost stream and go
      // through the same history fallback + retry path.
      setState(() {
        _loading = false;
        _followLost = true;
        _errorCode = 'FOLLOW_TIMEOUT';
        _error = '会话快照未到达，正在自动重试…';
      });
      _updateStatus();
      unawaited(_loadHistoryFallback());
      _scheduleFollowRetry();
    });
  }

  Future<void> _retryFollow({bool automatic = false}) async {
    if (!mounted || _followInFlight) return;
    if (automatic && _followRetrySuppressed) return;
    // A manual retry is always allowed, even after a server-reported corrupt
    // session: the user may have repaired the log or restarted the host.
    _followRetrySuppressed = false;
    final now = DateTime.now();
    final last = _lastFollowAttemptAt;
    if (last != null && now.difference(last) > _followCooldownReset) {
      // The failure was long ago; start the backoff ladder from the bottom.
      _followAttempt = 0;
    }
    _lastFollowAttemptAt = now;
    // The attempt counter is a backoff exponent, not a budget: manual retries
    // are always allowed and the counter never disables the button.
    _followAttempt = (_followAttempt + 1).clamp(1, 7).toInt();
    _followRecoveryTimer?.cancel();
    _followRecoveryTimer = null;
    if (automatic) {
      final wait = _followBackoff(_followAttempt);
      await Future<void>.delayed(wait);
      if (!mounted) return;
    }
    setState(() {
      _followLost = false;
      _error = null;
      _errorCode = null;
      _errorExpanded = false;
      // Keep the history already on screen: clearing entries made every retry
      // flash an empty transcript. A snapshot merges by key.
      if (_entries.isEmpty) _loading = true;
    });
    // force:true is required even though the gateway prunes dead handles:
    // it makes "重新订阅" an explicit fresh baseline after a lost stream.
    await _follow(force: true, fallbackOnFailure: true);
  }

  /// Used by the composer: a degraded transcript must be able to go back to
  /// live before a message is sent, without losing what the user typed.
  Future<bool> _ensureLiveSubscription() async {
    if (_snapshotReceived && !_readOnly && !_followLost) return true;
    if (!_client.isConnected) return false;
    await _follow(force: true, fallbackOnFailure: false);
    if (_snapshotReceived && !_readOnly && !_followLost) return true;
    // The snapshot frame can arrive just after the RPC ack.
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (DateTime.now().isBefore(deadline) && mounted) {
      if (_snapshotReceived && !_readOnly && !_followLost) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return _snapshotReceived && !_readOnly && !_followLost;
  }

  /// Rescue a session whose live subscription cannot be restored: DSH forks
  /// the stored log (read-only) into a new writable session up to the latest
  /// completed turn. The original log is left untouched.
  Future<void> _forkSession() async {
    if (_forkBusy) return;
    final palette = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.bg,
        title: const Text('修复会话'),
        content: const Text(
          '将读取当前会话已保存的历史，创建一个可继续对话的新会话（到最后一个完整回合为止）。'
          '原会话保持不动，可随时回来看历史。\n\n'
          '如果原会话恢复成功，可以继续使用原会话，不必创建副本。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消', style: TextStyle(color: palette.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('创建副本'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _forkBusy = true);
    try {
      final child = await _client.forkSession(widget.sessionId);
      if (!mounted) return;
      final title = widget.title.endsWith('（副本）')
          ? widget.title
          : '${widget.title}（副本）';
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            controller: widget.controller,
            sessionId: child,
            title: title,
            model: widget.model,
            workspaceLabel: widget.workspaceLabel,
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _error = '创建修复副本失败：$exception';
        _errorCode = 'FORK_FAILED';
        _errorExpanded = true;
      });
      _updateStatus();
    } finally {
      if (mounted) setState(() => _forkBusy = false);
    }
  }

  /// Restart the bundled Host and re-subscribe this session.
  ///
  /// `SESSION_BUSY` means another live write handle owns the session. On a
  /// phone the only other writer is our own Host (a stuck resume/agent), so a
  /// Host restart is the real repair; forking was only a workaround.
  Future<void> _restartLocalRuntime() async {
    if (_runtimeRestartBusy) return;
    final palette = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.bg,
        title: const Text('重启本机 Agent'),
        content: const Text(
          '会重启手机内的 Agent 运行时并重新订阅当前会话。'
          '正在执行的任务会被中断，已保存的对话不会丢失。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消', style: TextStyle(color: palette.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('重启并重试'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _runtimeRestartBusy = true;
      _error = null;
      _errorCode = null;
      _followLost = false;
      _followRetrySuppressed = false;
      _readOnly = false;
      _snapshotReceived = false;
      _loading = true;
    });
    _updateStatus();
    try {
      // Stop the client first so the old socket cannot race the restart, then
      // start the runtime and let startLocalMode reconnect + re-pair in place.
      await _client.disconnect();
      await widget.controller.runtime.restart();
      await widget.controller.startLocalMode();
      if (!mounted) return;
      // The reconnect edge already schedules a forced follow. Avoid racing it
      // with a second force=true RPC, which would unsubscribe the first
      // iterator and can surface a spurious follow failure.
      _connectFollowTimer?.cancel();
      _connectFollowTimer = null;
      if (!_followInFlight) {
        await _follow(force: true, fallbackOnFailure: true);
      }
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _error = '重启本机 Agent 失败：$exception';
        _errorCode = 'CONNECTION_LOST';
        _loading = false;
      });
      _updateStatus();
    } finally {
      if (mounted) setState(() => _runtimeRestartBusy = false);
    }
  }

  /// Best-effort read-only history when the live event stream cannot start.
  Future<void> _loadHistoryFallback() async {
    if (_historyFallbackBusy || !mounted) return;
    _historyFallbackBusy = true;
    try {
      final data = await _client.history(widget.sessionId, maxMessages: 200);
      if (!mounted) return;
      final items = (data['items'] as List?) ?? const [];
      if (items.isEmpty) return;
      _applySnapshot({
        'items': items,
        'header': data['header'],
        'cursor': data['cursor'],
        'running': false,
      });
      if (!mounted) return;
      setState(() {
        // History is not a live subscription: keep the follow state failed so
        // the retry action stays available and automatic recovery keeps going.
        _snapshotReceived = false;
        _loading = false;
        _readOnly = true;
        _followLost = true;
        _error = _lastFollowFailure == null
            ? '实时连接中断，正在自动恢复…（当前仅显示历史记录）'
            : '实时连接中断，正在自动恢复…（当前仅显示历史记录）\n${_lastFollowFailure!}';
        _errorCode = 'DEGRADED';
      });
      _updateStatus();
      _scrollToBottom(force: true);
      _scheduleFollowRetry();
    } catch (_) {
      // Keep the original follow error; the fallback is best effort.
    } finally {
      _historyFallbackBusy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      // Persist the live attempt before a freeze/kill can discard the isolate's
      // reasoning and partial body.
      unawaited(_flushAttemptCache());
      // Record every pause, not only while a turn runs: a background freeze can
      // wedge the Host even when the session looked idle.
      _pausedAt ??= DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final pausedAt = _pausedAt;
    _pausedAt = null;
    final pausedFor = pausedAt == null
        ? Duration.zero
        : DateTime.now().difference(pausedAt);
    if (pausedAt != null &&
        _running &&
        pausedFor > const Duration(seconds: 20)) {
      setState(() => _frozenFor = pausedFor);
      _scrollToBottom();
    }
    if (!_client.isConnected) {
      // Do not wait for the 30s reconnect backoff after returning from the
      // background; the vivo freezer can drop the socket while paused.
      unawaited(widget.controller.startLocalMode());
    } else if (pausedAt != null && pausedFor > const Duration(seconds: 5)) {
      // A socket can outlive the Host's ability to answer. Probe before the
      // next send instead of discovering the wedge through a 20s RPC timeout.
      unawaited(_recoverAfterPause());
    }
    if (_pendingAutoRecover && _client.isConnected) {
      _pendingAutoRecover = false;
      unawaited(_maybeAutoRecover());
    }
  }

  /// Return from a pause/freeze without trusting a socket that only looks open.
  Future<void> _recoverAfterPause() async {
    final alive = await _client.checkLiveness();
    if (!mounted) return;
    if (!alive) {
      // The probe already moved the client to reconnecting; ask the runtime to
      // replace a frozen Host instead of waiting for the normal backoff.
      unawaited(widget.controller.startLocalMode());
      return;
    }
    if (_frozenFor == null &&
        !_running &&
        !_followLost &&
        _snapshotReceived &&
        !_readOnly) {
      return;
    }
    // Events emitted while paused were never queued client-side. A forced
    // re-subscribe returns a fresh snapshot instead of reusing the old cursor.
    unawaited(_follow(force: true, fallbackOnFailure: true));
  }

  Future<void> _stopFrozenTask() async {
    await _stop();
    if (!mounted) return;
    setState(() {
      _frozenFor = null;
      _running = false;
      _waitingForAssistant = false;
      _turnStartedAt = null;
      _error = '应用在后台被冻结，本轮任务已停止；发送消息可让 Agent 接着做。';
      _errorCode = null;
    });
    _updateStatus();
    _scrollToBottom();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _followWatchdog?.cancel();
    _followRecoveryTimer?.cancel();
    _connectFollowTimer?.cancel();
    _runtimeRestartTimer?.cancel();
    _connectionLossTimer?.cancel();
    _attemptCacheTimer?.cancel();
    unawaited(_flushAttemptCache());
    _sub?.cancel();
    _client.removeListener(_onClientChanged);
    // Keep the follow alive while a turn is still running. The gateway only
    // emits turn-end -> notify from an active follow, and AppController turns
    // that into the "任务已完成" notification after the user leaves chat. The
    // connection-level handle is dropped when the socket closes; a later
    // ChatPage reuses/replaces it as usual.
    if (!_running) {
      _client.unfollow(widget.sessionId).catchError((_) {});
    }
    _input.dispose();
    _liveTicker.dispose();
    _scroll.dispose();
    _liveTextNotifier.dispose();
    _liveReasoningNotifier.dispose();
    _statusNotifier.dispose();
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> event) {
    final name = event['event'] as String?;
    final data =
        (event['data'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    if (name == 'client.resync') {
      // The gateway event cursor moved while disconnected; a new subscription
      // is required even when this socket is the same connection generation.
      unawaited(_follow(force: true, fallbackOnFailure: true));
      return;
    }
    if (data['sessionId'] != null && data['sessionId'] != widget.sessionId)
      return;
    if (kDebugMode) {
      final delta = data['delta'];
      debugPrint(
        'DSH-EVT ${DateTime.now().toIso8601String()} $name '
        'phase=${data['phase']} kind=${data['kind']} '
        'attempt=${data['attemptId']} index=${data['index']} '
        'len=${delta is String ? delta.length : 0} '
        'running=${data['running']}',
      );
    }

    switch (name) {
      case 'session.snapshot':
        _applySnapshot(data);
      case 'session.message':
        _applyMessage(data);
      case 'session.assistant':
        _applyAssistant(data);
      case 'session.tool':
        _applyTool(data);
        if ((data['name'] as String?)?.startsWith('study_') == true) {
          unawaited(_refreshStudyState());
        }
      case 'session.turn':
        _applyTurn(data);
        if (data['phase'] == 'end') {
          unawaited(_refreshStudyState());
        }
      case 'session.status':
        if (mounted) {
          final followLost = data['followLost'] == true;
          final hasQueuedPending = _pendingPrompts.values.any(
            (item) =>
                item.delivery == PromptDelivery.queue &&
                item.status == PendingPromptStatus.queued,
          );
          setState(() {
            if (followLost) {
              _followLost = true;
              _waitingForAssistant = false;
              if (!_snapshotReceived) _loading = false;
              if (data['running'] == false) _running = false;
            } else {
              _running = data['running'] == true;
              if (_running) {
                _followLost = false;
                _awaitingQueuedTurn = false;
              } else if (hasQueuedPending) {
                // The current turn ended but a queued prompt is about to open
                // the next one; keep an explicit waiting state instead of
                // flashing the idle UI and a "turn finished" error.
                _awaitingQueuedTurn = true;
              }
            }
            _turnStartedAt = _running
                ? (_turnStartedAt ?? DateTime.now())
                : null;
          });
          _updateStatus();
          if (followLost) _scheduleFollowRetry();
          if (_running) _scrollToBottom();
        }
      case 'session.error':
        if (mounted) {
          final followLost = data['followLost'] == true;
          final message = data['message']?.toString();
          final code = data['code']?.toString();
          setState(() {
            _error = message;
            _errorCode = code;
            _lastErrorMessage = message;
            _serverRecoverable = data['recoverable'] == true;
            if (followLost || _isFollowFailureCode(code)) {
              _followLost = true;
              _followRetrySuppressed = code == 'SESSION_CORRUPT';
              _lastFollowFailure = message == null ? code : '$code：$message';
              _waitingForAssistant = false;
              // A failed cold read never produces a snapshot. Clearing the
              // spinner here is the difference between an error the user can
              // act on and an endless "loading" state.
              if (!_snapshotReceived) _loading = false;
            }
          });
          _updateStatus();
          if (followLost && code != 'SESSION_CORRUPT') _scheduleFollowRetry();
        }
      case 'question.request':
        _onQuestionRequest(data);
      case 'question.resolved':
      case 'question.cancelled':
        if (mounted && data['requestId'] == _question?['requestId']) {
          setState(() => _question = null);
          _updateStatus();
        }
    }
  }

  void _resetLiveText() {
    _liveText = '';
    _visibleLiveText = '';
    if (_liveTicker.isActive) _liveTicker.stop();
    _liveTextNotifier.value = '';
    _updateStatus();
  }

  void _appendLiveText(String delta) {
    if (delta.isEmpty) return;
    if (!_bodyStarted) {
      setState(() => _bodyStarted = true);
    }
    _liveText += delta;
    _scheduleAttemptCacheSave();
    _updateStatus();
    if (!_liveTicker.isActive) {
      _lastLiveFrame = Duration.zero;
      _liveTicker.start();
    }
  }

  /// Reveals queued text at display rate instead of in network-sized jumps.
  /// DSH/Open Design often delivers several words per 100–200ms chunk; showing
  /// each chunk verbatim reads as stutter even when frames are cheap.
  void _onLiveTick(Duration elapsed) {
    final previous = _lastLiveFrame;
    final delta = elapsed - previous;
    if (previous != Duration.zero && delta < const Duration(milliseconds: 33)) {
      return;
    }
    _lastLiveFrame = elapsed;
    final target = _liveText;
    if (_visibleLiveText.length >= target.length) {
      if (_liveTicker.isActive) _liveTicker.stop();
      return;
    }
    final backlog = target.length - _visibleLiveText.length;
    // Reveal as a continuous first-order follower instead of fixed 1/2/6/40+
    // char buckets. The old buckets oscillated around 80 chars and then
    // jumped tens of characters once the backlog crossed 400.
    final dt = previous == Duration.zero
        ? 0.033
        : math.max(delta.inMicroseconds / 1000000.0, 0.033);
    final tau = backlog > 240 ? 0.10 : 0.22;
    var step = (backlog * dt / tau).ceil();
    if (step < 1) step = 1;
    step = math.min(step, math.max(1, (backlog / 2).ceil()));
    var next = _visibleLiveText.length + step;
    if (next > target.length) next = target.length;
    // Do not split a surrogate pair or CRLF.
    if (next > 0 &&
        next < target.length &&
        _isHighSurrogate(target.codeUnitAt(next - 1))) {
      next++;
    }
    if (next > 0 &&
        next < target.length &&
        target.codeUnitAt(next - 1) == 0x0D &&
        target.codeUnitAt(next) == 0x0A) {
      next++;
    }
    _visibleLiveText = target.substring(0, next);
    _liveTextNotifier.value = _visibleLiveText;
    _scrollToBottom();
  }

  bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

  void _setLiveReasoning(String value) {
    _liveReasoning = value;
    _liveReasoningNotifier.value = value;
    _scheduleAttemptCacheSave();
    _updateStatus();
  }

  void _updateStatus() {
    if (!_running) {
      _statusNotifier.value = _awaitingQueuedTurn ? '排队消息等待执行' : '';
      return;
    }
    String label = '';
    if (_question != null) {
      _statusNotifier.value = '等待你的回答';
      return;
    }
    if (_connectionLost) {
      _statusNotifier.value = '连接已断开，正在重连';
      return;
    }
    if (_followLost) {
      _statusNotifier.value = '实时更新已中断';
      return;
    }
    final pendingTool = _entries.values.whereType<ToolEntry>().any(
      (entry) => entry.phase != 'result',
    );
    if (pendingTool) {
      label = '正在使用工具';
    } else if (_liveText.isNotEmpty) {
      label = '正在生成';
    } else if (_liveReasoning.isNotEmpty) {
      label = '正在思考';
    } else if (_waitingForAssistant) {
      label = _turnHasActivity ? '正在思考' : '正在连接模型服务';
    }
    _statusNotifier.value = label;
  }

  void _clearLive() {
    _liveAttempt = null;
    _waitingForAssistant = false;
    _reasoningStartedAt = null;
    _reasoningFinalized = false;
    _resetLiveText();
    _setLiveReasoning('');
  }

  String _latestReasoningLine(String value) {
    final lines = value
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';
    final line = lines.last;
    return line.length <= 240 ? line : line.substring(line.length - 240);
  }

  /// Start a fresh reasoning segment. A turn may contain several: one before
  /// each tool call, then more reasoning after the tool result.
  void _beginReasoningSegment() {
    _reasoningFinalized = false;
    _reasoningStartedAt ??= DateTime.now();
  }

  /// Collapses the streamed reasoning into one persistent, expandable row.
  void _finalizeReasoning() {
    if (_reasoningFinalized) return;
    _reasoningFinalized = true;
    final text = _liveReasoning.trim();
    if (text.isEmpty) {
      _liveReasoning = '';
      _liveReasoningNotifier.value = '';
      _reasoningStartedAt = null;
      return;
    }
    final started = _reasoningStartedAt;
    final duration = started == null
        ? null
        : DateTime.now().difference(started).inMilliseconds;
    final id = '${_liveAttempt ?? 'attempt'}_${++_reasoningSeq}';
    final entry = ReasoningEntry(id: id, text: text, durationMs: duration);
    setState(() {
      _entries[entry.key] = entry;
      _liveReasoning = '';
      _liveReasoningNotifier.value = '';
      _reasoningStartedAt = null;
    });
    _updateStatus();
    _scrollToBottom();
  }

  void _applySnapshot(Map<String, dynamic> data) {
    // A snapshot is the proof that the subscription works; stop the watchdog
    // and any automatic re-subscribe loop.
    _followWatchdog?.cancel();
    _followWatchdog = null;
    _followRecoveryTimer?.cancel();
    _followRecoveryTimer = null;
    _connectFollowTimer?.cancel();
    _connectFollowTimer = null;
    final items = (data['items'] as List?) ?? const [];
    final incoming = <String, ChatEntry>{};
    int? turnStartedMs;
    int? lastUserMs;
    bool turnActivity = false;
    bool turnBody = false;
    final confirmedRequestIds = <String>[];
    for (final item in items.whereType<Map>()) {
      final kind = item['kind'];
      final payload =
          (item['data'] as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      if (kind == 'turn' && payload['phase'] == 'start') {
        turnStartedMs = (payload['ts'] as num?)?.toInt();
        // Only the newest turn boundary describes the current turn; older
        // assistant/tool rows in the reconnect window must not make an idle
        // or not-yet-started turn look active.
        turnActivity = false;
        turnBody = false;
      }
      if (kind == 'message' && payload['role'] == 'user') {
        lastUserMs = (payload['ts'] as num?)?.toInt() ?? lastUserMs;
        final requestId = payload['requestId'] as String?;
        final text = (payload['text'] as String?) ?? '';
        // requestId is authoritative; the text-only path keeps reconnects
        // working against an older gateway that does not echo it.
        final confirmed = matchPendingPrompt(
          _pendingPrompts.values,
          requestId: requestId,
          text: text,
        );
        if (confirmed != null) confirmedRequestIds.add(confirmed.requestId);
      }
      if (kind == 'message' &&
          payload['role'] == 'assistant' &&
          ((payload['text'] as String?) ?? '').trim().isNotEmpty) {
        turnActivity = true;
        turnBody = true;
      }
      if (kind == 'tool') turnActivity = true;
      final entry = _entryFrom(kind, payload);
      if (entry != null) incoming[entry.key] = entry;
    }
    final snapshotStartedAt = turnStartedMs != null
        ? DateTime.fromMillisecondsSinceEpoch(turnStartedMs)
        : lastUserMs != null
        ? DateTime.fromMillisecondsSinceEpoch(lastUserMs)
        : null;
    final wasRunning = data['running'] == true;
    final hasTurnBoundary = turnStartedMs != null;
    if (!mounted) return;
    setState(() {
      // Merge instead of replacing: a reconnect snapshot is a recent window,
      // not the whole local transcript. Existing entries keep their order;
      // snapshot entries replace the same key or append newly seen history.
      for (final entry in incoming.values) {
        _entries[entry.key] = entry;
      }
      // A snapshot proves which pending prompts already reached the
      // transcript. Unconfirmed ones stay in the composer strip: they are
      // never erased by a reconnect, and duplicate texts stay distinct
      // because confirmation is matched by requestId.
      for (final requestId in confirmedRequestIds) {
        _pendingPrompts.remove(requestId);
      }
      final hasQueuedPending = _pendingPrompts.values.any(
        (item) =>
            item.delivery == PromptDelivery.queue &&
            item.status == PendingPromptStatus.queued,
      );
      _running = wasRunning;
      _turnStartedAt = _running
          ? (snapshotStartedAt ?? _turnStartedAt ?? DateTime.now())
          : null;
      _turnHasActivity =
          _running &&
          (hasTurnBoundary
              ? turnActivity
              : (_liveText.isNotEmpty || _liveReasoning.isNotEmpty));
      _bodyStarted = _liveText.isNotEmpty || (hasTurnBoundary && turnBody);
      _awaitingQueuedTurn = !_running && hasQueuedPending;
      _loading = false;
      _followLost = false;
      _followRetrySuppressed = false;
      _snapshotReceived = true;
      _followAttempt = 0;
      _readOnly = false;
      if (!_running) {
        _waitingForAssistant = false;
        _clearLive();
      } else {
        _waitingForAssistant = _liveText.isEmpty;
      }
      // A snapshot must not erase a real turn error. Connection-level and
      // subscription-level errors are resolved by a fresh snapshot.
      if (_errorCode == 'CONNECTION_LOST' ||
          _errorCode == 'UPSTREAM' ||
          _isFollowFailureCode(_errorCode)) {
        _error = null;
        _errorCode = null;
      }
    });
    _updateStatus();
    _scrollToBottom(force: true);
    _resolvePendingCachedCurrent();
    if (_resumeAfterReconnect) {
      _resumeAfterReconnect = false;
      if (!_running &&
          _pendingPrompts.isEmpty &&
          !_hasAssistantReply(_entries.values)) {
        setState(() {
          _error = '连接中断后任务已结束，未收到完整回复；可以点击“继续”让 Agent 接着做。';
          _errorCode = null;
        });
      }
    }
  }

  ChatEntry? _entryFrom(Object? kind, Map<String, dynamic> data) {
    if (kind == 'message') {
      final id = data['id'] as String? ?? 'msg_${data.hashCode}';
      final rawImages = data['images'];
      final images = <MessageImage>[];
      if (rawImages is List) {
        for (final item in rawImages) {
          final image = MessageImage.fromJson(item);
          if (image != null) images.add(image);
        }
      }
      return MessageEntry(
        id: id,
        role: (data['role'] as String?) ?? 'assistant',
        text: (data['text'] as String?) ?? '',
        ts: (data['ts'] as num?)?.toInt() ?? 0,
        images: images,
      );
    }
    if (kind == 'tool') {
      final callId = data['callId'] as String? ?? 'tool_${data.hashCode}';
      return ToolEntry(
        callId: callId,
        phase: (data['phase'] as String?) ?? 'call',
        name: data['name'] as String?,
        argumentsText: data['arguments'] as String?,
        result: data['result'] as String?,
        isError: data['isError'] == true,
        errorReason: (data['error'] as Map?)?['reason'] as String?,
        startedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    return null;
  }

  void _applyMessage(Map<String, dynamic> data) {
    final entry = _entryFrom('message', data);
    if (entry is! MessageEntry) return;
    if (entry.role == 'assistant' && entry.text.trim().isEmpty) return;
    if (!mounted) return;
    if (entry.role == 'assistant') {
      _finalizeReasoning();
      // The committed assistant message is now in the transcript; the live
      // attempt cache is no longer needed. A previously superseded attempt
      // (_previousAttempt) stays until the user dismisses it.
      _clearCurrentAttemptCache();
    }
    final requestId = data['requestId'] as String?;
    final confirmed = entry.role == 'user'
        ? matchPendingPrompt(
            _pendingPrompts.values,
            requestId: requestId,
            text: entry.text,
          )
        : null;
    setState(() {
      if (confirmed != null) {
        _pendingPrompts.remove(confirmed.requestId);
        if (confirmed.delivery == PromptDelivery.queue) {
          _awaitingQueuedTurn = false;
        }
      }
      _entries[entry.key] = entry;
      if (entry.role == 'assistant') {
        _turnHasActivity = true;
        _clearLive();
      }
    });
    _updateStatus();
    _scrollToBottom(force: true);
  }

  void _applyAssistant(Map<String, dynamic> data) {
    final phase = data['phase'] as String?;
    final kind = data['kind'] as String?;
    final delta = (data['delta'] as String?) ?? '';
    final rawAttempt = data['attemptId']?.toString();
    // Older gateways used the literal 'baseline' as a fake attempt id. Treat
    // it as "not assigned yet" and adopt the first real attempt.
    final attemptId =
        rawAttempt == null || rawAttempt.isEmpty || rawAttempt == 'baseline'
        ? null
        : rawAttempt;
    final baseline = (data['baseline'] as Map?)?.cast<String, dynamic>();
    if (kind == 'tool-call') return;
    if (!mounted) return;
    if (phase == 'start') {
      final promoted = _promoteLiveAttemptBeforeReset(attemptId);
      if (baseline == null && !promoted) _finalizeReasoning();
      final baselineText = (baseline?['text'] as String?) ?? '';
      final baselineReasoning = (baseline?['reasoning'] as String?) ?? '';
      setState(() {
        _liveAttempt = attemptId;
        _waitingForAssistant = baselineText.isEmpty;
        _turnHasActivity = true;
        _turnStartedAt ??= DateTime.now();
        _reasoningStartedAt = baselineReasoning.isNotEmpty
            ? (_reasoningStartedAt ?? DateTime.now())
            : null;
        _reasoningFinalized = false;
        _bodyStarted = baselineText.isNotEmpty;
        _resetLiveText();
        _setLiveReasoning('');
        if (baselineText.isNotEmpty) {
          _liveText = baselineText;
          _visibleLiveText = baselineText;
          _liveTextNotifier.value = baselineText;
          _waitingForAssistant = false;
        }
        if (baselineReasoning.isNotEmpty) {
          _liveReasoning = baselineReasoning;
          _liveReasoningNotifier.value = baselineReasoning;
        }
      });
      _updateStatus();
      return;
    }
    // Retries can overlap: ignore chunks from an older attempt once a newer
    // attempt has started, otherwise two reasoning streams interleave.
    if (attemptId != null) {
      if (_liveAttempt == null || _liveAttempt == 'baseline') {
        _liveAttempt = attemptId;
      } else if (attemptId != _liveAttempt) {
        return;
      }
    }
    _turnHasActivity = true;
    if (phase == 'end') return;
    if (kind == 'text') {
      _finalizeReasoning();
      _waitingForAssistant = false;
      _appendLiveText(delta);
      _scrollToBottom();
    } else if (kind == 'reasoning') {
      _waitingForAssistant = false;
      if (_liveReasoning.isEmpty || _reasoningFinalized)
        _beginReasoningSegment();
      _setLiveReasoning(_liveReasoning + delta);
    }
  }

  void _applyTool(Map<String, dynamic> data) {
    final callId = data['callId'] as String?;
    if (callId == null) return;
    final existing = _entries['t:$callId'];
    final entry = existing is ToolEntry
        ? existing.merge(data)
        : ToolEntry(
            callId: callId,
            phase: (data['phase'] as String?) ?? 'call',
            name: data['name'] as String?,
            argumentsText: data['arguments'] as String?,
            result: data['result'] as String?,
            isError: data['isError'] == true,
            errorReason: (data['error'] as Map?)?['reason'] as String?,
            startedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
    if (!mounted) return;
    if (entry.phase == 'call') _finalizeReasoning();
    setState(() => _entries[entry.key] = entry);
    _turnHasActivity = true;
    _updateStatus();
    _scrollToBottom();
  }

  void _applyTurn(Map<String, dynamic> data) {
    if (data['phase'] == 'start' && mounted) {
      final ts = (data['ts'] as num?)?.toInt();
      setState(() {
        _running = true;
        _awaitingQueuedTurn = false;
        _turnStartedAt = ts != null
            ? DateTime.fromMillisecondsSinceEpoch(ts)
            : (_turnStartedAt ?? DateTime.now());
        _turnHasActivity = false;
        _bodyStarted = false;
      });
      _updateStatus();
      _scrollToBottom(force: true);
      return;
    }
    if (data['phase'] == 'end' && mounted) {
      final endedWithError = _error != null && _error!.isNotEmpty;
      // An errored turn may have live thinking/body that never made it into the
      // transcript. Promote it to the previous-attempt card instead of silently
      // dropping it; skip the duplicate reasoning row in that case.
      final promoted = endedWithError && _promoteLiveAttemptIfAny();
      if (!promoted) _finalizeReasoning();
      final awaitingQueued = _pendingPrompts.values.any(
        (item) =>
            item.delivery == PromptDelivery.queue &&
            item.status == PendingPromptStatus.queued,
      );
      final staleSteers = _pendingPrompts.values
          .where(
            (item) =>
                item.delivery == PromptDelivery.steer &&
                item.status == PendingPromptStatus.accepted,
          )
          .toList();
      setState(() {
        // A turn that ended before consuming a steer never inserted it. DSH
        // may still deliver it with its best-effort fallback, so keep the
        // receipt and show "unknown" instead of pretending it took effect.
        for (final pending in staleSteers) {
          _pendingPrompts[pending.requestId] = pending.copyWith(
            status: PendingPromptStatus.unknown,
          );
        }
        _running = false;
        _waitingForAssistant = false;
        _turnStartedAt = null;
        _turnHasActivity = false;
        _followLost = false;
        _awaitingQueuedTurn = awaitingQueued;
        _turnEndedWithError = endedWithError;
        if (!endedWithError) {
          _recoverNotice = null;
          _serverRecoverable = false;
          _pendingAutoRecover = false;
        }
      });
      _updateStatus();
      _frozenFor = null;
      _scrollToBottom(force: true);
      unawaited(_refreshUsage());
      if (endedWithError && !awaitingQueued) unawaited(_maybeAutoRecover());
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _pendingUploads.isEmpty) || _sending) return;
    // A degraded (history-only) transcript can still send: try to restore the
    // live subscription first. Never discard what the user typed.
    if (!_snapshotReceived || _readOnly || _followLost) {
      final recovered = await _ensureLiveSubscription();
      if (!recovered) {
        if (!mounted) return;
        setState(() {
          _error = '实时连接尚未恢复，消息未发送；内容已保留，恢复后可再次发送。';
          _errorCode = 'DEGRADED';
          _followLost = true;
          _readOnly = true;
        });
        _scheduleFollowRetry();
        return;
      }
    }
    _resetAutoRecover();
    final midTurn = _running;
    final delivery = midTurn ? _deliveryChoice : PromptDelivery.queue;
    final requestId = 'pr_${DateTime.now().microsecondsSinceEpoch}';
    final attachments = _pendingUploads
        .map((item) => item.toPromptAttachment())
        .toList();
    final pending = text.isEmpty
        ? null
        : PendingPrompt(
            requestId: requestId,
            text: text,
            attachments: attachments,
            delivery: delivery,
            status: PendingPromptStatus.sending,
            createdAt: DateTime.now(),
          );
    setState(() {
      _sending = true;
      if (pending != null) _pendingPrompts[pending.requestId] = pending;
    });
    _scrollToBottom();
    await _deliver(
      pending: pending,
      text: text,
      receiptId: null,
      attachments: attachments,
      midTurn: midTurn,
      delivery: delivery,
    );
  }

  /// Send one prompt and fold the gateway acknowledgement back into the
  /// pending receipt. [midTurn] is sampled before the RPC: a steer/queue
  /// decision made while a turn is running must never reset that turn's UI
  /// state when the response arrives.
  Future<void> _deliver({
    required PendingPrompt? pending,
    required String text,
    required String? receiptId,
    List<Map<String, String>> attachments = const [],
    required bool midTurn,
    required PromptDelivery delivery,
    bool clearInput = true,
  }) async {
    try {
      final ack = await _client.prompt(
        widget.sessionId,
        text,
        receiptId: receiptId,
        attachments: attachments,
        requestId:
            pending?.requestId ?? 'pr_${DateTime.now().microsecondsSinceEpoch}',
        delivery: delivery.name,
      );
      _followBottom = true;
      _connectionLost = false;
      _resumeAfterReconnect = false;
      _connectionLossTimer?.cancel();
      _connectionLossTimer = null;
      if (clearInput) _input.clear();
      unawaited(_refreshAgentPresets());
      if (!mounted) return;
      final actual = ack.delivery == 'steer'
          ? PromptDelivery.steer
          : PromptDelivery.queue;
      setState(() {
        if (pending != null) {
          final current = _pendingPrompts[pending.requestId];
          if (current != null) {
            _pendingPrompts[pending.requestId] = current.copyWith(
              delivery: actual,
              status: actual == PromptDelivery.steer
                  ? PendingPromptStatus.accepted
                  : midTurn
                  ? PendingPromptStatus.queued
                  : PendingPromptStatus.sent,
              fallback: ack.fallback,
              clearError: true,
            );
          }
        }
        if (!midTurn && !_running) {
          // Idle send: the old behavior still owns the pre-turn state. When a
          // turn/start already arrived while the RPC was in flight, keep the
          // state that event established instead of rewinding it.
          _running = true;
          _awaitingQueuedTurn = false;
          _waitingForAssistant = true;
          _turnStartedAt ??= DateTime.now();
          _turnHasActivity = false;
          _bodyStarted = false;
        } else if (midTurn &&
            actual == PromptDelivery.queue &&
            _pendingPrompts.containsKey(pending?.requestId)) {
          _awaitingQueuedTurn = true;
        }
        _error = null;
        _errorCode = null;
        _frozenFor = null;
        _pendingUploads = const [];
      });
      _updateStatus();
      _scrollToBottom(force: true);
      // A prompt on a cold session can start a turn after the previous follow
      // handle ended. Re-validate the subscription now: the gateway reuses a
      // live handle and replaces a dead one, so this is cheap when already
      // subscribed and restores live events for the new turn otherwise.
      unawaited(_ensureLiveFollowAfterPrompt());
    } catch (exception) {
      if (!mounted) return;
      final ambiguous =
          exception is RpcException &&
          (exception.code == 'TIMEOUT' || exception.code == 'NOT_CONNECTED');
      setState(() {
        if (pending != null) {
          final current = _pendingPrompts[pending.requestId];
          if (current != null) {
            _pendingPrompts[pending.requestId] = current.copyWith(
              // A timeout may mean the Host already accepted the prompt. The
              // receipt is kept and retried with the same requestId, which DSH
              // de-duplicates on admission.
              status: ambiguous
                  ? PendingPromptStatus.unknown
                  : PendingPromptStatus.failed,
              error: exception.toString(),
            );
          }
        }
        _error = exception.toString();
      });
      _updateStatus();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _retryPending(PendingPrompt pending) async {
    if (_sending) return;
    final midTurn = _running;
    final delivery = midTurn ? pending.delivery : PromptDelivery.queue;
    final retry = pending.copyWith(
      delivery: delivery,
      status: PendingPromptStatus.sending,
      createdAt: DateTime.now(),
      fallback: false,
      clearError: true,
    );
    setState(() {
      _pendingPrompts[pending.requestId] = retry;
      _sending = true;
    });
    await _deliver(
      pending: retry,
      text: pending.text,
      receiptId: pending.receiptId,
      attachments: pending.attachments,
      midTurn: midTurn,
      delivery: delivery,
      clearInput: false,
    );
  }

  void _removePending(PendingPrompt pending) {
    if (!pending.canRetry) return;
    setState(() {
      _pendingPrompts.remove(pending.requestId);
      if (!_pendingPrompts.values.any(
        (item) =>
            item.delivery == PromptDelivery.queue &&
            item.status == PendingPromptStatus.queued,
      )) {
        _awaitingQueuedTurn = false;
      }
    });
    _updateStatus();
  }

  String? _mediaTypeForName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.gif')) return 'image/gif';
    return null;
  }

  Future<void> _pickUpload() async {
    if (_uploading) return;
    const maxAttachments = 6;
    final remaining = maxAttachments - _pendingUploads.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('最多添加 6 个附件')));
      return;
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: true,
    );
    if (result == null) return;
    final files = result.files
        .where((file) => file.bytes != null)
        .take(remaining)
        .toList();
    if (files.isEmpty) return;
    setState(() => _uploading = true);
    try {
      final uploaded = <UploadReceipt>[];
      for (final file in files) {
        final bytes = file.bytes!;
        final mediaType = _mediaTypeForName(file.name);
        final kind = mediaType != null && mediaType.startsWith('image/')
            ? 'image'
            : 'file';
        final receiptId = await _client.uploadFile(
          widget.sessionId,
          file.name,
          bytes,
          mediaType: mediaType,
        );
        uploaded.add(
          UploadReceipt(
            receiptId: receiptId,
            name: file.name,
            size: bytes.length,
            mediaType: mediaType,
            kind: kind,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _pendingUploads = [..._pendingUploads, ...uploaded];
      });
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('上传失败：$exception')));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _resetAutoRecover() {
    _autoRecoverAttempts = 0;
    _autoRecoverSeen.clear();
    _autoRecovering = false;
    _userStopped = false;
    _turnEndedWithError = false;
    _pendingAutoRecover = false;
    _serverRecoverable = false;
    _lastErrorMessage = null;
    _recoverNotice = null;
  }

  Future<void> _maybeAutoRecover() async {
    if (!mounted ||
        !_turnEndedWithError ||
        _autoRecovering ||
        _userStopped ||
        _pendingAutoRecover ||
        _awaitingQueuedTurn) {
      return;
    }
    if (!_client.isConnected || _question != null) return;
    if (_frozenFor != null) {
      _pendingAutoRecover = true;
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _pendingAutoRecover = true;
      return;
    }
    if (_autoRecoverAttempts >= 2) return;
    final message = _lastErrorMessage ?? _error;
    final recoverable =
        _serverRecoverable || _isRecoverableToolFailure(_errorCode, message);
    if (!recoverable) return;
    final info = _parseToolFailure(message, _errorCode);
    final signature = '${info.reason}|${info.tool}|${_errorCode ?? ''}';
    if (!_autoRecoverSeen.add(signature)) return;
    _autoRecoverAttempts += 1;
    final originalError = message;
    final originalCode = _errorCode;
    final notice = '工具参数异常，已自动重试 $_autoRecoverAttempts/2…';

    setState(() {
      _autoRecovering = true;
      _pendingAutoRecover = false;
      _recoverNotice = '工具参数异常，正在自动重试 $_autoRecoverAttempts/2…';
      _error = null;
      _errorCode = null;
    });
    _updateStatus();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted || _userStopped) {
      if (mounted) {
        setState(() {
          _autoRecovering = false;
          _recoverNotice = null;
          _error = originalError;
          _errorCode = originalCode;
        });
      }
      return;
    }
    try {
      await _client.prompt(
        widget.sessionId,
        _buildRepairPrompt(
          originalCode,
          originalError,
          attempt: _autoRecoverAttempts,
        ),
      );
      if (!mounted) return;
      setState(() {
        _autoRecovering = false;
        _turnEndedWithError = false;
        _running = true;
        _waitingForAssistant = true;
        _turnStartedAt = DateTime.now();
        _turnHasActivity = false;
        _bodyStarted = false;
        _recoverNotice = notice;
      });
      _updateStatus();
      _scrollToBottom(force: true);
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _autoRecovering = false;
        _recoverNotice = null;
        _error = originalError ?? exception.toString();
        _errorCode = originalCode;
      });
      _updateStatus();
    }
  }

  Future<void> _stop() async {
    _userStopped = true;
    _pendingAutoRecover = false;
    if (mounted) {
      setState(() {
        _autoRecovering = false;
        _recoverNotice = null;
      });
    }
    try {
      await _client.cancel(widget.sessionId);
    } catch (exception) {
      if (mounted) setState(() => _error = exception.toString());
    }
  }

  bool _looksLikeAuthError(String text) {
    final lower = text.toLowerCase();
    return lower.contains('authentication fails') ||
        lower.contains('authentication_error') ||
        lower.contains('invalid api key') ||
        lower.contains('invalid api_key') ||
        (lower.contains('api key') && lower.contains('invalid'));
  }

  bool get _isAuthError =>
      _looksLikeAuthError('${_lastErrorMessage ?? ''} ${_error ?? ''}');

  bool get _isModelConfigError {
    final code = _errorCode?.toUpperCase() ?? '';
    const modelCodes = {
      'MODEL_NOT_FOUND',
      'MODEL_UNAVAILABLE',
      'UNKNOWN_MODEL',
      'INVALID_CREDENTIAL',
      'MODEL_AUTH_FAILED',
      'AUTH_INVALID',
    };
    if (modelCodes.contains(code)) return true;
    final text = _lastErrorMessage ?? _error ?? '';
    // Provider auth failures (401 / Authentication Fails) are a model-key
    // problem even when the turn carries its own error code.
    if (_looksLikeAuthError(text)) return true;
    if (code.isNotEmpty) return false;
    return RegExp(
      r'(model not found|invalid api key|invalid credential|model auth)',
      caseSensitive: false,
    ).hasMatch(text);
  }

  Future<void> _openModelSettings() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => ModelSettingsPage(controller: widget.controller),
      ),
    );
    if (!mounted || result == null) return;
    final applied = result == 'applied';
    final pendingReset = result == 'pendingReset';
    final clearedRestartFailed = result == 'clearedRestartFailed';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          applied
              ? '模型配置已应用，无需重启'
              : pendingReset
              ? '本机配置已清除并重启；内核侧将在下次连接 Host 时清理'
              : clearedRestartFailed
              ? '模型配置已清除，但本机 Agent 重启失败，请稍后手动重启'
              : result == 'restarted'
              ? '模型配置已保存，本机 Agent 已重启'
              : '模型配置已保存并重启（动态应用失败：${result.substring(10)}）',
        ),
      ),
    );
  }

  Future<void> _retryAfterError() async {
    final message = _lastErrorMessage ?? _error;
    final recoverable = _isRecoverableToolFailure(_errorCode, message);
    final text = recoverable
        ? _buildRepairPrompt(
            _errorCode,
            message,
            attempt: _autoRecoverAttempts + 1,
          )
        : '上一步执行被中断了，请从中断处继续。';
    _userStopped = false;
    _autoRecovering = false;
    _pendingAutoRecover = false;
    try {
      await _client.prompt(widget.sessionId, text);
      _followBottom = true;
      if (!mounted) return;
      setState(() {
        _error = null;
        _errorCode = null;
        _turnEndedWithError = false;
        _running = true;
        _waitingForAssistant = true;
        _turnStartedAt = DateTime.now();
        _turnHasActivity = false;
        _bodyStarted = false;
        _recoverNotice = recoverable ? '已发送修复指令，等待模型重试…' : null;
      });
      _scrollToBottom();
    } catch (exception) {
      if (!mounted) return;
      setState(() => _error = exception.toString());
    }
  }

  Future<void> _startVoiceInput() async {
    if (_voiceBusy) return;
    setState(() => _voiceBusy = true);
    try {
      final text = await widget.controller.runtime.startVoiceInput();
      if (!mounted) return;
      if (text != null && text.isNotEmpty) {
        _input.text = text;
        _input.selection = TextSelection.collapsed(offset: text.length);
      }
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('语音输入失败：$exception')));
    } finally {
      if (mounted) setState(() => _voiceBusy = false);
    }
  }

  void _scrollToBottom({bool force = false}) {
    if (!_followBottom || _scrollScheduled) return;
    if (!force) {
      final last = _lastScrollAt;
      if (last != null &&
          DateTime.now().difference(last) < const Duration(milliseconds: 80)) {
        return;
      }
    }
    _lastScrollAt = DateTime.now();
    _scrollScheduled = true;
    var passes = 0;
    void settle(Duration _) {
      if (!mounted || !_scroll.hasClients || !_followBottom) {
        _scrollScheduled = false;
        return;
      }
      final target = _scroll.position.maxScrollExtent;
      if ((target - _scroll.position.pixels).abs() < 1) {
        _scrollScheduled = false;
        return;
      }
      _scroll.jumpTo(target);
      passes += 1;
      // Two passes cover the lazy process-panel extent change without
      // starting an eight-frame jump chain on every typewriter tick.
      if (passes < 2) {
        WidgetsBinding.instance.addPostFrameCallback(settle);
      } else {
        _scrollScheduled = false;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback(settle);
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已复制')));
  }

  static const int _messageChunkThreshold = 6000;
  static const int _messageChunkTarget = 3500;

  /// Long assistant replies become several list rows so off-screen Markdown is
  /// never parsed or laid out. Boundaries are Markdown-safe (see
  /// [splitMarkdownChunks]); short replies stay one row.
  void _addMessageRows(List<_ChatRow> rows, MessageEntry entry) {
    if (entry.role == 'assistant' && entry.text.length > _messageChunkThreshold) {
      final chunks = splitMarkdownChunks(
        entry.text,
        target: _messageChunkTarget,
      );
      if (chunks.length > 1) {
        for (var i = 0; i < chunks.length; i += 1) {
          rows.add(_ChatRow.messageChunk(entry, i, chunks.length, chunks[i]));
        }
        return;
      }
    }
    rows.add(_ChatRow.message(entry));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final entries = _entries.values.toList();
    String? lastAssistantKey;
    for (final entry in entries) {
      if (entry is MessageEntry &&
          entry.role == 'assistant' &&
          entry.text.trim().isNotEmpty) {
        lastAssistantKey = entry.key;
      }
    }
    final showLive = _liveText.isNotEmpty;
    final rows = <_ChatRow>[];
    final process = <ChatEntry>[];
    void flushProcess() {
      if (process.isEmpty) return;
      rows.add(_ChatRow.process(List<ChatEntry>.of(process)));
      process.clear();
    }

    for (final entry in entries) {
      if (entry is MessageEntry) {
        flushProcess();
        _addMessageRows(rows, entry);
      } else if (entry is ToolEntry && _isStudyTool(entry)) {
        flushProcess();
        rows.add(_ChatRow.study(entry));
      } else if (entry is ToolEntry || entry is ReasoningEntry) {
        process.add(entry);
      }
    }
    flushProcess();
    if (_running && !_bodyStarted && (rows.isEmpty || !rows.last.isProcess)) {
      rows.add(
        _ChatRow.process(
          const <ChatEntry>[],
          key:
              'live:${_liveAttempt ?? _turnStartedAt?.millisecondsSinceEpoch ?? 'turn'}',
        ),
      );
    }

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(palette),
            if (_frozenFor != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 12, 6),
                child: Row(
                  children: [
                    Icon(Icons.ac_unit_rounded, size: 16, color: palette.muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '应用在后台被系统冻结 ${_frozenFor!.inMinutes >= 1 ? '${_frozenFor!.inMinutes} 分钟' : '${_frozenFor!.inSeconds} 秒'}，任务可能已中断。',
                        style: TextStyle(color: palette.muted, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() => _frozenFor = null);
                        if (_pendingAutoRecover) {
                          _pendingAutoRecover = false;
                          unawaited(_maybeAutoRecover());
                        }
                      },
                      child: Text(
                        '继续等待',
                        style: TextStyle(color: palette.muted, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: _stopFrozenTask,
                      child: Text(
                        '停止本轮',
                        style: TextStyle(color: palette.danger, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            if (_connectionLost)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 12, 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.wifi_off_rounded,
                      size: 16,
                      color: palette.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '与本机 Agent 的连接已断开，正在重连…',
                        style: TextStyle(color: palette.muted, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: _reconnectNow,
                      child: Text(
                        '立即重连',
                        style: TextStyle(color: palette.text, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            if (_recoverNotice != null && _recoverNotice!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
                child: Row(
                  children: [
                    if (_autoRecovering)
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: palette.muted,
                        ),
                      )
                    else
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 14,
                        color: palette.muted,
                      ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _recoverNotice!,
                        style: TextStyle(color: palette.muted, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),
            if (_error != null && _error!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Expanded(
                      child: InkWell(
                        onTap: () =>
                            setState(() => _errorExpanded = !_errorExpanded),
                        child: Text(
                          _error!,
                          maxLines: _errorExpanded ? null : 2,
                          overflow: _errorExpanded
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                          style: TextStyle(color: palette.danger, fontSize: 12),
                        ),
                      ),
                    ),
                    if (_errorExpanded)
                      TextButton(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _error!));
                          setState(() => _errorExpanded = false);
                        },
                        child: Text(
                          '复制',
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                      ),
                    if (_followLost && _errorCode == 'DEGRADED')
                      TextButton(
                        onPressed: _forkBusy ? null : _forkSession,
                        child: Text(
                          _forkBusy ? '创建中…' : '修复副本',
                          style: TextStyle(color: palette.text, fontSize: 12),
                        ),
                      ),
                    if (_followLost &&
                        widget.controller.localDevice != null &&
                        (_errorCode == 'SESSION_BUSY' ||
                            _errorCode == 'SESSION_CORRUPT' ||
                            _followAttempt >= 3))
                      TextButton(
                        onPressed: _runtimeRestartBusy
                            ? null
                            : _restartLocalRuntime,
                        child: Text(
                          _runtimeRestartBusy ? '重启中…' : '重启本机',
                          style: TextStyle(color: palette.text, fontSize: 12),
                        ),
                      ),
                    if (_isModelConfigError) ...[
                      TextButton(
                        onPressed: _retryAfterError,
                        child: Text(
                          '继续',
                          style: TextStyle(color: palette.text, fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: _openModelSettings,
                        child: Text(
                          '模型服务',
                          style: TextStyle(color: palette.text, fontSize: 12),
                        ),
                      ),
                    ] else if (!_running || _followLost)
                      TextButton(
                        onPressed:
                            (_followLost || _isFollowFailureCode(_errorCode))
                            ? _retryFollow
                            : _errorCode == 'CONNECTION_LOST'
                            ? _reconnectNow
                            : _retryAfterError,
                        child: Text(
                          (_followLost || _isFollowFailureCode(_errorCode))
                              ? '重新订阅'
                              : _errorCode == 'CONNECTION_LOST'
                              ? '重新连接'
                              : '继续',
                          style: TextStyle(color: palette.text, fontSize: 12),
                        ),
                      ),
                  ],
                ),
                    if (_isAuthError)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, right: 8),
                        child: Text(
                          'API Key 无效或与当前供应商不匹配，请到「模型服务」重新选择/填写 Key，再点“继续”重试。',
                          style: TextStyle(color: palette.muted, fontSize: 11),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? Center(
                      child: CircularProgressIndicator(color: palette.accent),
                    )
                  : rows.isEmpty && !showLive
                  ? EmptyState(title: '新会话', subtitle: '在下面给电脑上的 Agent 发第一条消息。')
                  : NotificationListener<ScrollNotification>(
                      onNotification: _onScrollNotification,
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                        itemCount: rows.length + (showLive ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index >= rows.length) return _liveBlock(palette);
                          final row = rows[index];
                          final study = row.study;
                          if (study != null) {
                            return _studyCard(palette, study);
                          }
                          final message = row.entry;
                          if (message != null) {
                            final chunkIndex = row.chunkIndex;
                            final lastChunk =
                                chunkIndex == null ||
                                chunkIndex == row.chunkCount! - 1;
                            return _message(
                              palette,
                              message,
                              showActions:
                                  message.key == lastAssistantKey &&
                                  _liveText.isEmpty &&
                                  !_running &&
                                  lastChunk,
                              chunkText: row.chunkText,
                              firstChunk: chunkIndex == null || chunkIndex == 0,
                              lastChunk: lastChunk,
                            );
                          }
                          return _processPanel(
                            palette,
                            row.process ?? const <ChatEntry>[],
                            active: _running && index == rows.length - 1,
                            groupKey: row.key,
                          );
                        },
                      ),
                    ),
            ),
            if (_question != null) _questionBar(palette),
            if (_previousAttempt != null) _previousAttemptBar(palette),
            if (_running || _awaitingQueuedTurn) _statusBadge(palette),
            _composer(palette),
          ],
        ),
      ),
    );
  }

  Widget _header(AppPalette palette) {
    final subtitle = _running
        ? '正在执行…'
        : _awaitingQueuedTurn
        ? '等待排队消息执行…'
        : ((_modelLabel?.isNotEmpty ?? false)
              ? _modelLabel!
              : ((widget.model?.isNotEmpty ?? false) ? widget.model! : '已连接'));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          CircleIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            iconSize: 18,
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.workspaceLabel?.isNotEmpty ?? false) ...[
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 11,
                        color: palette.faint,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          widget.workspaceLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.faint, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 2),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: _chipTapTarget(
                        label: '切换模型',
                        onTap: _showModelPicker,
                        radius: 8,
                        minHeight: 32,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 1),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _running
                                        ? palette.accent
                                        : palette.muted,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 3),
                              Icon(
                                Icons.expand_more_rounded,
                                size: 14,
                                color: palette.faint,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_contextPercent != null) ...[
                      const SizedBox(width: 8),
                      _usageChip(palette),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          CircleIconButton(
            icon: Icons.more_horiz_rounded,
            tooltip: '更多',
            onPressed: () => _showMenu(palette),
          ),
        ],
      ),
    );
  }

  Widget _message(
    AppPalette palette,
    MessageEntry entry, {
    required bool showActions,
    String? chunkText,
    bool firstChunk = true,
    bool lastChunk = true,
  }) {
    final text = (chunkText ?? entry.text).trim();
    final images = entry.images;
    if (text.isEmpty && images.isEmpty) return const SizedBox.shrink();
    if (entry.role == 'user') {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.78,
          ),
          decoration: BoxDecoration(
            color: palette.bubbleUser,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (images.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  children: [
                    for (final image in images) _promptImage(palette, image),
                  ],
                ),
              if (images.isNotEmpty && text.isNotEmpty)
                const SizedBox(height: 8),
              if (text.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(images.isEmpty ? 4 : 0, 0, 0, 0),
                  child: SelectableText(
                    text,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 16,
                      height: 1.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(
        top: firstChunk ? 0 : 2,
        bottom: lastChunk ? 18 : 6,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MemoMarkdownBody(
            data: text,
            selectable: true,
            styleSheet: _markdownStyle(palette),
            onTapLink: (text, href, title) => _onTapLink(href),
          ),
          if (showActions && lastChunk)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  _chipTapTarget(
                    label: '复制消息',
                    onTap: () => _copy(entry.text),
                    radius: 8,
                    minHeight: 32,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.copy_rounded,
                            size: 15,
                            color: palette.muted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '复制',
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    '内容由 AI 生成',
                    style: TextStyle(color: palette.faint, fontSize: 11),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<Uint8List> _imageBytes(MessageImage image) {
    return _attachmentBytes.putIfAbsent(
      image.attachmentId,
      () => _client.readAttachment(widget.sessionId, image),
    );
  }

  Widget _promptImage(AppPalette palette, MessageImage image) {
    return FutureBuilder<Uint8List>(
      future: _imageBytes(image),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: palette.bg.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              snapshot.hasError
                  ? Icons.broken_image_outlined
                  : Icons.image_outlined,
              size: 20,
              color: palette.faint,
            ),
          );
        }
        return GestureDetector(
          onTap: () => _previewImage(palette, bytes, image.name ?? '附件'),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              bytes,
              width: 84,
              height: 84,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
        );
      },
    );
  }

  void _previewImage(AppPalette palette, Uint8List bytes, String title) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: palette.bg,
        insetPadding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 6, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.text, fontSize: 14),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    icon: Icon(Icons.close_rounded, color: palette.muted),
                  ),
                ],
              ),
            ),
            Flexible(
              child: InteractiveViewer(
                maxScale: 5,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  MarkdownStyleSheet _markdownStyle(AppPalette palette) {
    return MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: TextStyle(color: palette.text, fontSize: 16, height: 1.65).appSans,
      h1: TextStyle(
        color: palette.text,
        fontSize: 22,
        height: 1.4,
        fontWeight: FontWeight.w700,
      ).appSans,
      h2: TextStyle(
        color: palette.text,
        fontSize: 20,
        height: 1.4,
        fontWeight: FontWeight.w700,
      ).appSans,
      h3: TextStyle(
        color: palette.text,
        fontSize: 18,
        height: 1.4,
        fontWeight: FontWeight.w600,
      ).appSans,
      em: TextStyle(color: palette.text, fontStyle: FontStyle.italic).appSans,
      strong: TextStyle(
        color: palette.text,
        fontWeight: FontWeight.w700,
      ).appSans,
      code: TextStyle(
        color: palette.text,
        backgroundColor: palette.surfaceMuted,
        fontSize: 13,
      ).appMono,
      codeblockPadding: const EdgeInsets.all(12),
      codeblockDecoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      blockquoteDecoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: palette.accent, width: 3)),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      listBullet: TextStyle(
        color: palette.text,
        fontSize: 16,
        height: 1.65,
      ).appSans,
      a: TextStyle(
        color: palette.text,
        decoration: TextDecoration.underline,
        decorationColor: palette.faint,
      ).appSans,
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      tableBorder: TableBorder.all(color: palette.hairline, width: 1),
      tableCellsPadding: const EdgeInsets.all(8),
    );
  }

  void _onTapLink(String? href) {
    final value = href?.trim() ?? '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      unawaited(_openExternalLink(value));
      return;
    }
    final path = linkedFilePath(href);
    if (path == null) return;
    unawaited(_showLinkedFile(path));
  }

  Future<void> _openExternalLink(String url) async {
    try {
      await widget.controller.runtime.openExternalUrl(url);
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开链接：$exception')));
    }
  }

  Future<void> _showLinkedFile(String path) async {
    if (!mounted) return;
    final parts = path
        .split(RegExp(r'[\\/]'))
        .where((part) => part.isNotEmpty)
        .toList();
    final name = parts.isEmpty ? path : parts.last;
    if (isHtmlPreviewPath(path)) {
      final error = await openWorkspaceHtmlPreview(
        controller: widget.controller,
        sessionId: widget.sessionId,
        path: path,
        title: name,
      );
      if (error == null || !mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('网页预览失败：$error')));
      // Fall through to the text preview so the user still sees the source.
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _LinkedFileSheet(
        controller: widget.controller,
        sessionId: widget.sessionId,
        path: path,
        name: name,
      ),
    );
  }

  Widget _previousAttemptBar(AppPalette palette) {
    final attempt = _previousAttempt!;
    final reasoningSeconds = attempt.reasoning.trim().isEmpty
        ? 0
        : attempt.reasoningDuration.inSeconds;
    final bodyChars = attempt.body.trim().length;
    final detail = <String>[
      if (reasoningSeconds > 0) '思考 $reasoningSeconds 秒',
      if (bodyChars > 0) '正文 $bodyChars 字',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _showPreviousAttemptSheet(palette, attempt),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(
              children: [
                Icon(Icons.history_rounded, size: 18, color: palette.text),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '上次尝试未完成',
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (detail.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            detail,
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 11,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Text('查看', style: TextStyle(color: palette.text, fontSize: 12)),
                IconButton(
                  tooltip: '关闭',
                  iconSize: 18,
                  color: palette.muted,
                  onPressed: _dismissPreviousAttempt,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showPreviousAttemptSheet(
    AppPalette palette,
    CachedAttempt attempt,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: palette.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        Widget section(String title, String text) {
          if (text.trim().isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  text,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 14,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          );
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            12,
            18,
            18 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.faint,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '上次尝试',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      '关闭',
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.62,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      section('思考', attempt.reasoning),
                      section('正文', attempt.body),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _liveBlock(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: ValueListenableBuilder<String>(
        valueListenable: _liveTextNotifier,
        builder: (context, text, _) {
          if (text.isEmpty) return const SizedBox.shrink();
          final style = TextStyle(
            color: palette.text,
            fontSize: 16,
            height: 1.65,
          );
          // The LaTeX parser walks the whole reply on every tick. Plain text
          // (the common case) and very long replies skip it; the committed
          // message still renders math exactly.
          if (text.length > _liveLatexMaxChars || !_looksLikeMath(text)) {
            return Text('$text▍', style: style);
          }
          return SmartLatexText(
            '$text▍',
            style: style,
            textScaler: MediaQuery.textScalerOf(context),
            detectCurrency: true,
            hideTrailingIncompleteMath: false,
          );
        },
      ),
    );
  }

  bool _looksLikeMath(String text) =>
      text.contains(r'$') ||
      text.contains(r'\(') ||
      text.contains(r'\[') ||
      text.contains(r'\begin{');

  Widget _questionBar(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _openQuestionSheet,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
            child: Row(
              children: [
                Icon(Icons.help_outline_rounded, size: 18, color: palette.text),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Agent 需要你的回答',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  '回答',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 17,
                  color: palette.faint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusBadge(AppPalette palette) {
    return ValueListenableBuilder<String>(
      valueListenable: _statusNotifier,
      builder: (context, label, _) {
        if (label.isEmpty) return const SizedBox.shrink();
        final queuedAt = _pendingPrompts.values
            .where((item) => item.delivery == PromptDelivery.queue)
            .map((item) => item.createdAt)
            .fold<DateTime?>(null, (earliest, value) {
              if (earliest == null || value.isBefore(earliest)) return value;
              return earliest;
            });
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _RuntimeStatusBadge(
              label: label,
              startedAt: _turnStartedAt ?? queuedAt ?? DateTime.now(),
            ),
          ),
        );
      },
    );
  }

  Widget _processPanel(
    AppPalette palette,
    List<ChatEntry> entries, {
    required bool active,
    required String groupKey,
  }) {
    final tools = entries.whereType<ToolEntry>().toList();
    final reasoningEntries = entries.whereType<ReasoningEntry>().toList();
    final reasoningMs = reasoningEntries.fold<int>(
      0,
      (sum, item) => sum + (item.durationMs ?? 0),
    );
    final summary = <String>[
      if (tools.isNotEmpty) '${tools.length} 个工具',
      if (reasoningMs >= 100) '思考 ${(reasoningMs / 1000).toStringAsFixed(1)}s',
      if (active && tools.isEmpty && reasoningMs == 0) '进行中',
    ].join(' · ');
    final expanded = _processOverrides[groupKey] ?? (active && !_bodyStarted);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: palette.surfaceMuted.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() {
              _processOverrides[groupKey] = !expanded;
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  if (active)
                    _ActivityBars(color: palette.text)
                  else
                    Icon(
                      Icons.account_tree_outlined,
                      size: 16,
                      color: palette.muted,
                    ),
                  const SizedBox(width: 8),
                  Text(
                    '执行过程',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (summary.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.muted, fontSize: 11.5),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.chevron_right_rounded,
                    size: 17,
                    color: palette.faint,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in entries)
                    if (entry is ReasoningEntry)
                      _reasoningRow(palette, entry)
                    else if (entry is ToolEntry)
                      _toolRow(palette, entry),
                  if (active)
                    ValueListenableBuilder<String>(
                      valueListenable: _liveReasoningNotifier,
                      builder: (context, reasoning, _) {
                        final line = _latestReasoningLine(reasoning);
                        if (line.isEmpty && !_waitingForAssistant) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 2, bottom: 8),
                          child: Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 15,
                                color: palette.muted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  line.isEmpty ? '正在思考…' : line,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: palette.muted,
                                    fontSize: 12.5,
                                    height: 1.3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  if (entries.isEmpty && !active)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        '没有执行记录',
                        style: TextStyle(color: palette.faint, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _reasoningRow(AppPalette palette, ReasoningEntry entry) {
    final expanded = _expandedReasoning.contains(entry.id);
    final duration = entry.durationMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() {
            if (!_expandedReasoning.add(entry.id)) {
              _expandedReasoning.remove(entry.id);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
            child: Row(
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 17,
                  color: palette.muted,
                ),
                const SizedBox(width: 8),
                Text(
                  '已完成思考',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (duration != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${(duration / 1000).toStringAsFixed(1)}s',
                    style: TextStyle(color: palette.faint, fontSize: 11),
                  ),
                ],
                const Spacer(),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.chevron_right_rounded,
                  size: 16,
                  color: palette.faint,
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(25, 0, 2, 8),
            child: _codeBlock(palette, '思考内容', entry.text),
          )
        else
          const SizedBox(height: 2),
      ],
    );
  }

  Widget _toolRow(AppPalette palette, ToolEntry entry) {
    final expanded = _expandedTools.contains(entry.callId);
    final isResult = entry.phase == 'result';
    final hasError = entry.isError;
    final summary = _toolSummary(entry);
    final duration = entry.elapsedMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() {
            if (!_expandedTools.add(entry.callId)) {
              _expandedTools.remove(entry.callId);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
            child: Row(
              children: [
                Icon(
                  _toolIcon(entry.name),
                  size: 17,
                  color: hasError ? palette.danger : palette.muted,
                ),
                const SizedBox(width: 8),
                Text(
                  _toolLabel(entry.name),
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (summary.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.muted, fontSize: 12.5),
                    ),
                  ),
                ] else
                  const Spacer(),
                const SizedBox(width: 8),
                if (!isResult)
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.4,
                      color: palette.muted,
                    ),
                  )
                else if (duration != null)
                  Text(
                    '${(duration / 1000).toStringAsFixed(1)}s',
                    style: TextStyle(color: palette.faint, fontSize: 11),
                  ),
                const SizedBox(width: 4),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.chevron_right_rounded,
                  size: 16,
                  color: palette.faint,
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(25, 0, 2, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (entry.argumentsText != null &&
                    entry.argumentsText!.isNotEmpty)
                  _codeBlock(palette, '参数', entry.argumentsText!),
                if (entry.result != null && entry.result!.isNotEmpty)
                  _codeBlock(palette, '结果', entry.result!),
                if (entry.errorReason != null && entry.errorReason!.isNotEmpty)
                  _codeBlock(palette, '错误', entry.errorReason!),
              ],
            ),
          )
        else
          const SizedBox(height: 2),
      ],
    );
  }

  IconData _toolIcon(String? name) {
    final value = (name ?? '').toLowerCase();
    if (value.contains('codegraph')) return Icons.account_tree_outlined;
    if (value.contains('web') ||
        value.contains('search') ||
        value.contains('grep')) {
      return Icons.travel_explore_rounded;
    }
    if (value.contains('write') || value.contains('edit')) {
      return Icons.edit_outlined;
    }
    if (value.contains('read')) {
      return Icons.description_outlined;
    }
    if (value.contains('bash') ||
        value.contains('shell') ||
        value.contains('terminal')) {
      return Icons.terminal_rounded;
    }
    if (value.contains('ask') || value.contains('question')) {
      return Icons.help_outline_rounded;
    }
    return Icons.build_outlined;
  }

  String _toolLabel(String? name) {
    final value = (name ?? '').toLowerCase();
    if (value.contains('codegraph')) return '代码图谱';
    if (value.contains('web')) return '网页搜索';
    if (value.contains('search') || value.contains('grep')) return '搜索';
    if (value.contains('write') || value.contains('edit')) return '编辑文件';
    if (value.contains('read')) return '读取文件';
    if (value.contains('bash') ||
        value.contains('shell') ||
        value.contains('terminal'))
      return '终端';
    if (value.contains('ask') || value.contains('question')) return '提问';
    return name ?? '工具';
  }

  String _toolSummary(ToolEntry entry) {
    final raw = entry.argumentsText?.trim();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final key in const [
            'command',
            'query',
            'path',
            'file_path',
            'pattern',
            'url',
            'question',
            'prompt',
            'text',
          ]) {
            final value = decoded[key];
            if (value is String && value.trim().isNotEmpty) {
              return value.trim().replaceAll('\n', ' ');
            }
          }
        }
      } catch (_) {
        // Fall back to the raw argument text.
      }
      return raw.replaceAll('\n', ' ');
    }
    final result = entry.result?.trim();
    if (result != null && result.isNotEmpty) return result.split('\n').first;
    return '';
  }

  Widget _codeBlock(AppPalette palette, String label, String text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: palette.muted, fontSize: 11)),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxHeight: 220),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: TextStyle(
                color: palette.muted,
                fontSize: 11.5,
                height: 1.45,
                fontFamily: AppFonts.mono,
                fontFamilyFallback: AppFonts.monoFallback,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _deliveryChip(AppPalette palette) {
    final steering = _deliveryChoice == PromptDelivery.steer;
    return Material(
      color: Colors.transparent,
      child: _chipTapTarget(
        label: '切换插话或排队',
        onTap: () => setState(() {
          _deliveryChoice = steering
              ? PromptDelivery.queue
              : PromptDelivery.steer;
        }),
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 5, 9, 5),
          decoration: BoxDecoration(
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                steering ? Icons.bolt_rounded : Icons.schedule_rounded,
                size: 14,
                color: palette.muted,
              ),
              const SizedBox(width: 5),
              Text(
                steering ? '插话' : '排队',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pendingPromptStrip(AppPalette palette) {
    final items = _pendingPrompts.values.toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.fromLTRB(12, 7, 4, 7),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    item.status == PendingPromptStatus.failed
                        ? Icons.error_outline_rounded
                        : item.delivery == PromptDelivery.steer
                        ? Icons.bolt_rounded
                        : Icons.schedule_rounded,
                    size: 15,
                    color: palette.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          item.displayText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.text, fontSize: 12.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.statusLabel,
                          style: TextStyle(color: palette.muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (item.canRetry)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '重试',
                      onPressed: _sending ? null : () => _retryPending(item),
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 16,
                        color: palette.muted,
                      ),
                    ),
                  if (item.canRetry)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '移除',
                      onPressed: () => _removePending(item),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: palette.muted,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  bool get _composerBlocked => _loading;

  Widget _composer(AppPalette palette) {
    final inputEmpty = _input.text.trim().isEmpty && _pendingUploads.isEmpty;
    final showStop = _running && inputEmpty;
    return Container(
      color: palette.bg,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_studyPending) _studyBanner(palette),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
              // Keep one compact line. If the labels exceed a narrow screen
              // (or a large font scale), the row scrolls sideways rather than
              // adding a second line above the composer. Context usage moves
              // up to the model row in the header.
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: Row(
                  children: [
                    _modeChip(palette),
                    if (_running) ...[
                      const SizedBox(width: 6),
                      _deliveryChip(palette),
                    ],
                    const SizedBox(width: 6),
                    _agentPresetChip(palette),
                    if (_studyState != null) ...[
                      const SizedBox(width: 6),
                      _studyChip(palette),
                    ],
                  ],
                ),
              ),
            ),
            if (_pendingPrompts.isNotEmpty) _pendingPromptStrip(palette),
            if (_pendingUploads.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final upload in _pendingUploads)
                      Container(
                        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                        decoration: BoxDecoration(
                          color: palette.surfaceMuted,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              upload.isImage
                                  ? Icons.image_outlined
                                  : Icons.attach_file_rounded,
                              size: 15,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 5),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 150),
                              child: Text(
                                upload.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.text,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => setState(() {
                                _pendingUploads = _pendingUploads
                                    .where(
                                      (item) =>
                                          item.receiptId != upload.receiptId,
                                    )
                                    .toList();
                              }),
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                    color: palette.shadow,
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: IconButton(
                      onPressed: _uploading ? null : _pickUpload,
                      tooltip: '发送文件到电脑',
                      padding: EdgeInsets.zero,
                      icon: _uploading
                          ? SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.accent,
                              ),
                            )
                          : Icon(
                              Icons.add_rounded,
                              size: 23,
                              color: palette.muted,
                            ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 16,
                        height: 1.4,
                      ),
                      decoration: InputDecoration(
                        hintText: !_running
                            ? '给 Agent 发消息…'
                            : _deliveryChoice == PromptDelivery.steer
                            ? '插话：在下一步生效…'
                            : '排队：当前任务结束后执行…',
                        hintStyle: TextStyle(
                          color: palette.faint,
                          fontSize: 15,
                        ),
                        filled: false,
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: IconButton(
                      onPressed: _voiceBusy ? null : _startVoiceInput,
                      tooltip: '语音输入',
                      padding: EdgeInsets.zero,
                      icon: _voiceBusy
                          ? SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.muted,
                              ),
                            )
                          : Icon(
                              Icons.mic_none_rounded,
                              size: 21,
                              color: palette.muted,
                            ),
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Material(
                      color: palette.inverse,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: showStop
                            ? _stop
                            : (_sending || _composerBlocked ? null : _send),
                        child: Center(
                          child: _sending
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: palette.onInverse,
                                  ),
                                )
                              : Icon(
                                  showStop
                                      ? Icons.stop_rounded
                                      : Icons.arrow_upward_rounded,
                                  size: 20,
                                  color: palette.onInverse,
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  double? get _contextPercent {
    final pressure = _mapOf(_usageData?['contextPressure']);
    final used =
        (pressure?['projectedTokens'] as num?)?.toDouble() ??
        (pressure?['pressureTokens'] as num?)?.toDouble();
    final window = (pressure?['contextWindow'] as num?)?.toDouble();
    if (used == null || window == null || window <= 0) return null;
    return (used / window * 100).clamp(0, 100).toDouble();
  }

  /// Wraps a compact visual chip in a larger tap target plus a button label.
  /// The border stays the same; only the hit area and semantics grow.
  Widget _chipTapTarget({
    required String label,
    required VoidCallback? onTap,
    required Widget child,
    double minHeight = 36,
    double radius = 14,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight, minWidth: 36),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap,
          child: Center(child: child),
        ),
      ),
    );
  }

  Widget _modeChip(AppPalette palette) {
    return Material(
      color: Colors.transparent,
      child: _chipTapTarget(
        label: '切换权限模式',
        onTap: _permissionBusy ? null : _showPermissionSheet,
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
          decoration: BoxDecoration(
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_permissionIcon, size: 14, color: palette.muted),
              const SizedBox(width: 5),
              Text(
                _modeChipLabel,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 14, color: palette.faint),
            ],
          ),
        ),
      ),
    );
  }

  Widget _agentPresetChip(AppPalette palette) {
    final id = _agentPresetId;
    return Material(
      color: Colors.transparent,
      child: _chipTapTarget(
        label: '切换 Agent 预设',
        onTap: _agentPresetBusy ? null : _showAgentPresetSheet,
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
          decoration: BoxDecoration(
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_presetIcon(id), size: 14, color: palette.muted),
              const SizedBox(width: 5),
              Text(
                _presetLabel(id, _presetRow(id)),
                style: TextStyle(
                  color: palette.text,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 14, color: palette.faint),
            ],
          ),
        ),
      ),
    );
  }

  Widget _studyChip(AppPalette palette) {
    final active = _studyActive;
    return Material(
      color: Colors.transparent,
      child: _chipTapTarget(
        label: '学习模式设置',
        onTap: _studyBusy ? null : () => _showStudySheet(palette),
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
          decoration: BoxDecoration(
            border: Border.all(color: active ? palette.text : palette.hairline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.school_outlined,
                size: 14,
                color: active ? palette.text : palette.muted,
              ),
              const SizedBox(width: 5),
              Text(
                active ? '学习' : '学习模式',
                style: TextStyle(
                  color: active ? palette.text : palette.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _studyBanner(AppPalette palette) {
    final question = _mapOf(_studyState?['pendingQuestion']);
    if (question == null) return const SizedBox.shrink();
    final ref = question['ref']?.toString() ?? '';
    final prompt = question['prompt']?.toString() ?? '';
    return Container(
      margin: const EdgeInsets.fromLTRB(2, 0, 2, 7),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.school_outlined, size: 16, color: palette.text),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ref.isEmpty ? '待作答' : '待作答 · $ref',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showStudySheet(AppPalette palette) {
    final question = _mapOf(_studyState?['pendingQuestion']);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 6),
              child: Text(
                '学习模式',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                _studyActive
                    ? '当前会话处于学习模式：诊断式评分与追问，需要检验时会追问。'
                    : '进入后，Agent 会先诊断错在哪一步，再让你自己补上缺失的推理。',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12.5,
                  height: 1.6,
                ),
              ),
            ),
            if (question != null)
              Container(
                margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '待作答 · ${question['ref'] ?? ''}',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      question['prompt']?.toString() ?? '',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              child: SizedBox(
                height: 48,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inverse,
                    foregroundColor: palette.onInverse,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _studyBusy
                      ? null
                      : () {
                          Navigator.of(sheetContext).pop();
                          _setStudyMode(!_studyActive);
                        },
                  child: Text(_studyActive ? '退出学习模式' : '进入学习模式'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isStudyTool(ToolEntry entry) {
    final name = entry.name ?? '';
    return name == 'study_report' ||
        name == 'study_ask' ||
        name == 'study_judge';
  }

  Map<String, dynamic>? _studyPayload(ToolEntry entry) {
    final text = entry.result;
    if (text == null || text.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {
      // Tool errors are plain text, not JSON.
    }
    return {'kind': 'error', 'message': text};
  }

  Widget _studyCard(AppPalette palette, ToolEntry entry) {
    final payload = _studyPayload(entry);
    if (payload == null) {
      // The call is in flight; the result event will replace this row.
      return const SizedBox.shrink();
    }
    return switch (payload['kind']) {
      'report' => StudyReportCard(payload: payload),
      'question' => StudyQuestionCard(question: payload, active: _studyPending),
      'verdict' => StudyVerdictCard(verdict: payload),
      _ => StudyErrorCard(
        message: payload['message']?.toString() ?? '学习模式工具执行失败',
      ),
    };
  }

  Widget _usageChip(AppPalette palette) {
    final percent = _contextPercent ?? 0;
    return Material(
      color: Colors.transparent,
      child: _chipTapTarget(
        label: '上下文用量',
        onTap: _showUsageCard,
        child: Container(
          padding: const EdgeInsets.fromLTRB(9, 5, 9, 5),
          decoration: BoxDecoration(
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  value: percent / 100,
                  strokeWidth: 1.6,
                  color: palette.text,
                  backgroundColor: palette.hairline,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${percent.toStringAsFixed(percent >= 10 ? 0 : 1)}%',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _autoPresetAvailable {
    final catalog = _mapOf(_permissionData?['catalog']);
    final options = catalog?['options'];
    return options is List &&
        options.any((item) => item is Map && item['value'] == 'auto');
  }

  Future<void> _showAgentPresetSheet() async {
    await _refreshAgentPresets();
    if (!mounted) return;
    final rows = _agentPresetRows;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前运行时没有可用的 Agent 预设')));
      return;
    }
    final current = _agentPresetId;
    final locked = _agentPresetLocked;
    final selection = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        final palette = sheetContext.palette;
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Agent 预设',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (locked)
                        Text(
                          '会话已开始',
                          style: TextStyle(color: palette.faint, fontSize: 11),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    locked
                        ? 'Agent 只允许在首轮开始前切换 Agent 预设；新建会话后可重新选择。'
                        : '选择这个会话使用的 Agent 组合。',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
                for (final row in rows)
                  _agentPresetRow(
                    palette,
                    row,
                    selected: row['id']?.toString() == current,
                    locked: locked,
                    onTap: () =>
                        Navigator.of(sheetContext).pop(row['id']?.toString()),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
    if (selection == null || !mounted) return;
    if (locked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('会话已开始，无法切换 Agent 预设；请新建会话')),
      );
      return;
    }
    await _applyAgentPreset(selection);
  }

  Widget _agentPresetRow(
    AppPalette palette,
    Map<String, dynamic> row, {
    required bool selected,
    required bool locked,
    required VoidCallback onTap,
  }) {
    final id = row['id']?.toString() ?? 'standard';
    final broken = row['broken'] != null;
    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: broken ? 0.45 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 11, 22, 11),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: selected ? palette.inverse : palette.surfaceMuted,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _presetIcon(id),
                  size: 20,
                  color: selected ? palette.onInverse : palette.muted,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          _presetLabel(id, row),
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (row['isDefault'] == true) ...[
                          const SizedBox(width: 7),
                          Text(
                            '默认',
                            style: TextStyle(
                              color: palette.faint,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      broken ? '该预设当前不可用' : _presetDescription(id, row),
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : locked
                    ? Icons.lock_outline_rounded
                    : Icons.circle_outlined,
                size: 20,
                color: selected ? palette.text : palette.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _applyAgentPreset(String id) async {
    if (_agentPresetBusy) return;
    setState(() => _agentPresetBusy = true);
    try {
      await _client.selectAgentPreset(widget.sessionId, id);
      await _refreshAgentPresets();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已切换 Agent 预设：${_presetLabel(id, _presetRow(id))}'),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      final message = exception.toString();
      final locked =
          message.contains('locked') ||
          message.contains('already started') ||
          message.contains('会话已开始');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            locked ? '会话已开始，无法切换 Agent 预设；请新建会话' : '切换 Agent 预设失败：$exception',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _agentPresetBusy = false);
    }
  }

  Future<void> _showPermissionSheet() async {
    await _refreshPermission();
    if (!mounted) return;
    final current = _permissionMode;
    final options = _permissionOptionsFor(current);
    final planAvailable = _permissionData?['planAvailable'] != false;
    var planActive = _planModeActive;
    var planBusy = false;
    final selection = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        final palette = sheetContext.palette;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 6),
                    child: Text(
                      '权限模式',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                    child: Text(
                      '控制 Agent 编辑文件与执行命令前的确认方式。',
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 17,
                          color: palette.muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Android 没有 shell 沙箱：只读、工作区可写和自主模式下 bash 会被拒绝。需要执行命令时请选择完全访问。',
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 11.5,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final option in options)
                    _permissionOptionRow(
                      palette: palette,
                      option: option,
                      selected: option.id == current,
                      onTap: () => Navigator.of(sheetContext).pop(option.id),
                    ),
                  Divider(height: 24, color: palette.hairline),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                    child: Text(
                      '计划模式',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                    child: Text(
                      planAvailable
                          ? '独立开关：开启后先给出计划，确认后再执行，不影响上面的权限级别。'
                          : '当前运行时未提供计划模式。',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 14, 10),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: planActive
                                ? palette.inverse
                                : palette.surfaceMuted,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.map_outlined,
                            size: 20,
                            color: planActive
                                ? palette.onInverse
                                : palette.muted,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '编辑前先出计划',
                                style: TextStyle(
                                  color: palette.text,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                planActive ? '已开启' : '未开启',
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: planActive,
                          onChanged: !planAvailable || planBusy
                              ? null
                              : (value) async {
                                  setSheetState(() => planBusy = true);
                                  final ok = await _setPlanMode(value);
                                  if (!mounted) return;
                                  setSheetState(() {
                                    planBusy = false;
                                    if (ok) planActive = value;
                                  });
                                },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            );
          },
        );
      },
    );
    if (selection == null || !mounted) return;
    await _applyPermissionMode(selection);
  }

  Widget _permissionOptionRow({
    required AppPalette palette,
    required _PermissionOption option,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: selected ? palette.inverse : palette.surfaceMuted,
                shape: BoxShape.circle,
              ),
              child: Icon(
                option.icon,
                size: 20,
                color: selected ? palette.onInverse : palette.muted,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    option.label,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    option.description,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 20,
              color: selected ? palette.text : palette.faint,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyPermissionMode(String mode) async {
    if (_permissionBusy) return;
    setState(() => _permissionBusy = true);
    var fallback = false;
    try {
      // Plan mode is deliberately not touched here: it is an independent
      // switch in the sheet and must survive permission-level changes.
      switch (mode) {
        case 'readonly':
          await _client.setPermission(widget.sessionId, preset: 'read-only');
        case 'confirm':
          await _client.setPermission(
            widget.sessionId,
            preset: 'workspace-write',
          );
        case 'auto':
          if (_autoPresetAvailable) {
            await _client.setPermission(widget.sessionId, preset: 'auto');
          } else {
            await _client.setPermission(
              widget.sessionId,
              preset: 'workspace-write',
            );
            fallback = true;
          }
        case 'full':
          await _client.setPermission(
            widget.sessionId,
            preset: 'danger-full-access',
          );
      }
      await _refreshPermission();
      await _refreshUsage();
      if (!mounted) return;
      final label = _permissionOptionsFor(mode)
          .firstWhere((item) => item.id == mode)
          .label;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fallback
                ? '当前运行时未提供自动风险审查，已切换到工作区可写；Android 上 bash 已禁用'
                : mode == 'full'
                ? '已切换为「$label」'
                : '已切换为「$label」；Android 上 bash 已禁用',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换权限模式失败：$exception')));
    } finally {
      if (mounted) setState(() => _permissionBusy = false);
    }
  }

  Future<bool> _setPlanMode(bool active) async {
    if (_permissionBusy) return false;
    setState(() => _permissionBusy = true);
    try {
      await _client.setPlanMode(widget.sessionId, active);
      await _refreshPermission();
      await _refreshUsage();
      return true;
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('切换计划模式失败：$exception')));
      }
      return false;
    } finally {
      if (mounted) setState(() => _permissionBusy = false);
    }
  }

  List<_PermissionOption> _permissionOptionsFor(String current) {
    final options = [..._permissionOptions];
    if (current == 'readonly') {
      options.insert(
        0,
        const _PermissionOption(
          id: 'readonly',
          label: '只读',
          description: '文件只读；命令不执行',
          icon: Icons.lock_outline,
        ),
      );
    }
    return options;
  }

  List<_PermissionOption> get _permissionOptions => const [
    _PermissionOption(
      id: 'confirm',
      label: '工作区可写',
      description: '工作区内直接改，越界或提权才询问',
      icon: Icons.verified_user_outlined,
    ),
    _PermissionOption(
      id: 'auto',
      label: '自主模式',
      description: '风险审查后执行；命令不执行',
      icon: Icons.auto_awesome_outlined,
    ),
    _PermissionOption(
      id: 'full',
      label: '完全访问',
      description: '不做沙箱限制，命令可执行',
      icon: Icons.lock_open_rounded,
    ),
  ];

  Future<void> _showUsageCard() async {
    Map<String, dynamic>? values;
    try {
      final raw = await _client.projections(widget.sessionId);
      values = _mapOf(raw['values']) ?? raw;
      if (mounted) {
        setState(() => _usageData = values);
        _scrollToBottom();
      }
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('读取用量失败：$exception')));
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _UsageCardSheet(values: values!),
    );
  }

  Future<void> _showModelPicker() async {
    Map<String, dynamic> catalog;
    try {
      catalog = await _client.modelCatalog();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('读取模型列表失败：$exception')));
      return;
    }
    if (!mounted) return;
    final selection = await showModalBottomSheet<Map<String, String?>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _ModelPickerSheet(
        catalog: catalog,
        currentModelId: _modelId,
        currentEffort: _modelEffort,
      ),
    );
    if (selection == null || !mounted) return;
    final provider = selection['provider'];
    final model = selection['model'];
    if (provider == null || model == null) return;
    try {
      final result = await _client.selectModel(
        widget.sessionId,
        provider: provider,
        model: model,
        reasoningEffort: selection['effort'],
      );
      final selected = (result['selected'] as Map?)?.cast<String, dynamic>();
      final selectedModel = (selected?['model'] as String?) ?? model;
      if (!mounted) return;
      setState(() {
        _modelId = selectedModel;
        _modelEffort = selected?['reasoningEffort'] as String?;
        _modelLabel = _modelDisplayName(catalog, provider, selectedModel);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已切换到 ${_modelLabel ?? selectedModel}')),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换模型失败：$exception')));
    }
  }

  String? _modelDisplayName(
    Map<String, dynamic> catalog,
    String provider,
    String model,
  ) {
    final groups = (catalog['groups'] as List?) ?? const [];
    for (final group in groups.whereType<Map>()) {
      if (group['id'] != provider) continue;
      final models = (group['models'] as List?) ?? const [];
      for (final item in models.whereType<Map>()) {
        if (item['id'] == model) return item['name']?.toString();
      }
    }
    return model;
  }

  Future<void> _showSessionStatus() async {
    try {
      final raw = await _client.projections(widget.sessionId);
      final values = (raw['values'] as Map?)?.cast<String, dynamic>();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: context.palette.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => _SessionStatusSheet(values: values ?? raw),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('读取会话状态失败：$exception')));
    }
  }

  void _showMenu(AppPalette palette) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        final pluginEntries = widget.controller.sessionPluginContributions
            .where(
              (entry) => pluginSurfaceSupported(
                entry,
                MediaQuery.sizeOf(context).width,
              ),
            )
            .toList();
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 6),
                  child: Text(
                    '会话操作',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.controller.filesEnabled)
                  SheetAction(
                    icon: Icons.folder_outlined,
                    label: '工作区文件',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => FilesPage(
                            controller: widget.controller,
                            sessionId: widget.sessionId,
                            title: widget.title,
                          ),
                        ),
                      );
                    },
                  ),
                if (widget.controller.terminalEnabled)
                  SheetAction(
                    icon: Icons.terminal_rounded,
                    label: '远程终端',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => TerminalPage(
                            controller: widget.controller,
                            sessionId: widget.sessionId,
                            title: widget.title,
                          ),
                        ),
                      );
                    },
                  ),
                SheetAction(
                  icon: Icons.hub_outlined,
                  label: 'Agent 预设',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _showAgentPresetSheet();
                  },
                ),
                if (_studyState != null)
                  SheetAction(
                    icon: Icons.school_outlined,
                    label: _studyActive ? '退出学习模式' : '进入学习模式',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _setStudyMode(!_studyActive);
                    },
                  ),
                SheetAction(
                  icon: Icons.tune_rounded,
                  label: '模型与推理强度',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _showModelPicker();
                  },
                ),
                SheetAction(
                  icon: Icons.donut_large_outlined,
                  label: '上下文用量',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _showUsageCard();
                  },
                ),
                SheetAction(
                  icon: Icons.monitor_heart_outlined,
                  label: '会话状态',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _showSessionStatus();
                  },
                ),
                if (_running)
                  SheetAction(
                    icon: Icons.stop_circle_outlined,
                    label: '停止执行',
                    danger: true,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _stop();
                    },
                  ),
                SheetAction(
                  icon: Icons.refresh_rounded,
                  label: '刷新会话',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    // A refresh is a manual, unconditional resubscribe: reset the
                    // backoff ladder and the corrupt-session suppression too.
                    _followAttempt = 0;
                    _lastFollowAttemptAt = null;
                    _followRetrySuppressed = false;
                    setState(() => _readOnly = false);
                    unawaited(_follow(force: true, fallbackOnFailure: true));
                  },
                ),
                SheetAction(
                  icon: Icons.healing_rounded,
                  label: _forkBusy ? '正在创建修复副本…' : '修复会话（派生副本）',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_forkSession());
                  },
                ),
                if (pluginEntries.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                    child: Text(
                      '插件',
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                  ),
                  ...pluginEntries.map(
                    (entry) => SheetAction(
                      icon: pluginIcon(entry.icon),
                      label: entry.title,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        openPluginSurface(
                          context,
                          widget.controller,
                          entry,
                          sessionId: widget.sessionId,
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 10),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ChatRow {
  _ChatRow.message(MessageEntry message)
    : entry = message,
      process = null,
      study = null,
      key = message.key,
      chunkIndex = null,
      chunkCount = null,
      chunkText = null;

  _ChatRow.messageChunk(
    MessageEntry message,
    int index,
    int count,
    String text,
  ) : entry = message,
      process = null,
      study = null,
      key = '${message.key}#chunk$index',
      chunkIndex = index,
      chunkCount = count,
      chunkText = text;

  _ChatRow.process(List<ChatEntry> entries, {String? key})
    : entry = null,
      process = entries,
      study = null,
      key = key ?? entries.map((item) => item.key).join('|'),
      chunkIndex = null,
      chunkCount = null,
      chunkText = null;

  _ChatRow.study(ToolEntry tool)
    : entry = null,
      process = null,
      study = tool,
      key = tool.key,
      chunkIndex = null,
      chunkCount = null,
      chunkText = null;

  final MessageEntry? entry;
  final List<ChatEntry>? process;
  final ToolEntry? study;
  final String key;

  /// Non-null only for a segment of a long assistant message.
  final int? chunkIndex;
  final int? chunkCount;
  final String? chunkText;

  bool get isProcess => process != null;
}

/// Small monochrome status pill above the composer. The bars animate while
/// the turn is active, while the elapsed time comes from a local timer.
class _RuntimeStatusBadge extends StatefulWidget {
  const _RuntimeStatusBadge({required this.label, required this.startedAt});

  final String label;
  final DateTime startedAt;

  @override
  State<_RuntimeStatusBadge> createState() => _RuntimeStatusBadgeState();
}

class _RuntimeStatusBadgeState extends State<_RuntimeStatusBadge> {
  Timer? _timer;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  @override
  void didUpdateWidget(covariant _RuntimeStatusBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startedAt != widget.startedAt) _tick();
  }

  void _tick() {
    if (!mounted) return;
    final elapsed = DateTime.now().difference(widget.startedAt);
    if (elapsed.inMilliseconds ~/ 100 == _elapsed.inMilliseconds ~/ 100) return;
    setState(() => _elapsed = elapsed);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.surfaceMuted.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ActivityBars(color: palette.text),
          const SizedBox(width: 7),
          Text(
            widget.label,
            style: TextStyle(color: palette.text, fontSize: 12, height: 1.2),
          ),
          const SizedBox(width: 6),
          Text(
            '${(_elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒',
            style: TextStyle(color: palette.faint, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _ActivityBars extends StatefulWidget {
  const _ActivityBars({required this.color});

  final Color color;

  @override
  State<_ActivityBars> createState() => _ActivityBarsState();
}

class _ActivityBarsState extends State<_ActivityBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return SizedBox(
          width: 16,
          height: 14,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(3, (index) {
              final phase = (_controller.value + index * 0.22) % 1.0;
              final wave = 0.5 - 0.5 * math.cos(phase * 2 * math.pi);
              return Container(
                width: 3,
                height: 4 + 9 * wave,
                margin: EdgeInsets.only(right: index == 2 ? 0 : 2),
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({
    required this.catalog,
    required this.currentModelId,
    required this.currentEffort,
  });

  final Map<String, dynamic> catalog;
  final String? currentModelId;
  final String? currentEffort;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  late final List<Map> _groups;
  String? _provider;
  String? _model;
  String? _effort;

  @override
  void initState() {
    super.initState();
    _groups = ((widget.catalog['groups'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    final defaultSelection = (widget.catalog['default'] as Map?) ?? const {};
    _provider = defaultSelection['provider']?.toString();
    _model = defaultSelection['model']?.toString();
    _effort = defaultSelection['reasoningEffort']?.toString();

    var currentFound = false;
    if (widget.currentModelId != null) {
      for (final group in _groups) {
        final models = (group['models'] as List?) ?? const [];
        for (final item in models.whereType<Map>()) {
          if (item['id'] == widget.currentModelId) {
            _provider = group['id']?.toString();
            _model = item['id']?.toString();
            _effort = widget.currentEffort ?? _defaultEffort(item);
            currentFound = true;
            break;
          }
        }
      }
      if (!currentFound) {
        // The session's model disappeared from the catalog. Do not preselect a
        // different provider's model; make the user choose explicitly.
        _provider = null;
        _model = null;
        _effort = null;
      }
    }
    if (_model == null && widget.currentModelId == null && _groups.isNotEmpty) {
      final group = _groups.first;
      final models = (group['models'] as List?) ?? const [];
      if (models.isNotEmpty && models.first is Map) {
        final item = models.first as Map;
        _provider = group['id']?.toString();
        _model = item['id']?.toString();
        _effort = _defaultEffort(item);
      }
    }
  }

  String? _defaultEffort(Map model) {
    final reasoning = (model['reasoning'] as Map?) ?? const {};
    final value = reasoning['defaultEffort']?.toString();
    if (value != null && value.isNotEmpty) return value;
    final efforts = (reasoning['efforts'] as List?) ?? const [];
    for (final effort in efforts.whereType<Map>()) {
      final id = effort['id']?.toString();
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  List<Map> _effortsOf(Map model) {
    final reasoning = (model['reasoning'] as Map?) ?? const {};
    return ((reasoning['efforts'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
  }

  Map? _modelData(String? provider, String? model) {
    if (provider == null || model == null) return null;
    for (final group in _groups) {
      if (group['id']?.toString() != provider) continue;
      final models = (group['models'] as List?) ?? const [];
      for (final item in models.whereType<Map>()) {
        if (item['id']?.toString() == model) return item;
      }
    }
    return null;
  }

  void _select(Map group, Map model) {
    setState(() {
      _provider = group['id']?.toString();
      _model = model['id']?.toString();
      final efforts = _effortsOf(model);
      final ids = efforts.map((e) => e['id']?.toString()).toSet();
      if (_effort == null || !ids.contains(_effort)) {
        _effort = _defaultEffort(model);
      }
      if (_effort == null && efforts.isNotEmpty) {
        _effort = efforts.first['id']?.toString();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final selectedModel = _modelData(_provider, _model);
    final efforts = selectedModel == null
        ? const <Map>[]
        : _effortsOf(selectedModel);
    final failures = ((widget.catalog['failures'] as List?) ?? const [])
        .whereType<Map>()
        .toList();
    return FractionallySizedBox(
      heightFactor: 0.86,
      child: Column(
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '模型与推理强度',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '切换后立即作用于当前会话',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              children: [
                for (final group in _groups) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                    child: Text(
                      group['name']?.toString() ??
                          group['id']?.toString() ??
                          'Provider',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  for (final item
                      in ((group['models'] as List?) ?? const [])
                          .whereType<Map>())
                    _modelRow(palette, group, item),
                ],
                if (failures.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                    child: Text(
                      failures
                          .map(
                            (failure) =>
                                '${failure['name'] ?? failure['id']}: ${failure['message'] ?? ''}',
                          )
                          .join('\n'),
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 11,
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (efforts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final effort in efforts)
                      _effortChip(
                        palette,
                        effort['id']?.toString() ?? '',
                        effort['name']?.toString() ??
                            effort['id']?.toString() ??
                            '',
                        _effort == effort['id']?.toString(),
                      ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _provider == null || _model == null
                    ? null
                    : () => Navigator.of(context).pop(<String, String?>{
                        'provider': _provider,
                        'model': _model,
                        'effort': _effort,
                      }),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.inverse,
                  foregroundColor: palette.onInverse,
                  minimumSize: const Size.fromHeight(46),
                ),
                child: const Text('应用'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modelRow(AppPalette palette, Map group, Map model) {
    final selected =
        group['id']?.toString() == _provider &&
        model['id']?.toString() == _model;
    final description = model['description']?.toString() ?? '';
    final badge = model['badge']?.toString() ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? palette.surfaceMuted : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _select(group, model),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              model['name']?.toString() ??
                                  model['id']?.toString() ??
                                  'Model',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (badge.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Text(
                              badge,
                              style: TextStyle(
                                color: palette.faint,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: selected ? palette.text : palette.faint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _effortChip(
    AppPalette palette,
    String id,
    String label,
    bool selected,
  ) {
    return Material(
      color: selected ? palette.inverse : palette.surfaceMuted,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _effort = id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? palette.onInverse : palette.text,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }
}

class _SessionStatusSheet extends StatelessWidget {
  const _SessionStatusSheet({required this.values});

  final Map<String, dynamic> values;

  Map<String, dynamic>? _map(String key) =>
      (values[key] as Map?)?.cast<String, dynamic>();

  List<Map<String, dynamic>> _list(String key) {
    final raw = values[key];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    if (raw is Map) {
      return raw.values
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    return const [];
  }

  String _num(Object? value) {
    if (value is num) {
      if (value == value.roundToDouble()) return value.toInt().toString();
      return value.toStringAsFixed(1);
    }
    return value?.toString() ?? '—';
  }

  String _duration(Object? ms) {
    final value = ms is num ? ms.toDouble() : 0.0;
    if (value <= 0) return '—';
    if (value < 1000) return '${value.toStringAsFixed(0)} ms';
    return '${(value / 1000).toStringAsFixed(1)} s';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final usage = _map('tokenUsage');
    final totals = (usage?['totals'] as Map?)?.cast<String, dynamic>();
    final measurement = _map('tokenMeasurement');
    final anchor = (measurement?['anchor'] as Map?)?.cast<String, dynamic>();
    final measured = (anchor?['usage'] as Map?)?.cast<String, dynamic>();
    final stats = _map('sessionStats');
    final pressure = _map('contextPressure');
    final model = _map('modelSelection');
    final goal = _map('goal');
    final plan = _map('plan');
    final subagents = _list('subagentCatalog');
    final jobs = _list('jobs');

    return FractionallySizedBox(
      heightFactor: 0.88,
      child: Column(
        children: [
          const SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '会话状态 / 用量',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  values['title']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                if (model != null)
                  _card(palette, '模型', [
                    if (model['lastUsed'] is Map)
                      '当前：${_modelText((model['lastUsed'] as Map).cast<String, dynamic>())}',
                    if (model['pending'] is Map)
                      '待应用：${_modelText((model['pending'] as Map).cast<String, dynamic>())}',
                  ]),
                if (totals != null)
                  _card(palette, 'Token 用量', [
                    '输入（未缓存）：${_num(totals['uncachedInputTokens'])}',
                    '输出：${_num(totals['outputTokens'])}',
                    '缓存读取：${_num(totals['cacheReadTokens'])}',
                    if (totals['cacheWriteTokens'] != null)
                      '缓存写入：${_num(totals['cacheWriteTokens'])}',
                  ])
                else if (measured != null)
                  _card(palette, 'Token 用量', [
                    '输入：${_num(measured['inputTokens'])}',
                    '输出：${_num(measured['outputTokens'])}',
                    '总计：${_num(measured['totalTokens'])}',
                    if (measured['cacheReadTokens'] != null)
                      '缓存读取：${_num(measured['cacheReadTokens'])}',
                  ]),
                if (pressure != null)
                  _card(palette, '上下文', [
                    '压力：${_num(pressure['pressureTokens'])} tokens',
                    '窗口：${_num(pressure['contextWindow'])} tokens',
                    if (pressure['surfaceTokens'] != null)
                      '当前表面：${_num(pressure['surfaceTokens'])} tokens',
                  ]),
                if (stats != null)
                  _card(palette, '运行统计', [
                    '轮次：${_num(stats['turns'])} · 步骤：${_num(stats['steps'])}',
                    '模型耗时：${_duration(stats['llmMs'])}',
                    '工具耗时：${_duration(stats['toolMs'])}',
                    '首 token：${_duration(stats['ttftMs'])}',
                    '解码：${_duration(stats['decodeMs'])}'
                        '${stats['decodeTokens'] != null ? ' · ${_num(stats['decodeTokens'])} tokens' : ''}',
                  ]),
                if (goal != null && goal['current'] is Map)
                  _card(
                    palette,
                    '目标',
                    _scalarLines(
                      (goal['current'] as Map).cast<String, dynamic>(),
                      keys: const [
                        'title',
                        'objective',
                        'text',
                        'status',
                        'round',
                        'turns',
                      ],
                    ),
                  ),
                if (plan != null && plan.isNotEmpty)
                  _card(palette, '计划', _planLines(plan)),
                if (subagents.isNotEmpty)
                  _card(palette, '子 Agent', [
                    for (final item in subagents)
                      '${item['label'] ?? item['name'] ?? item['id'] ?? 'Agent'}'
                          '${item['mode'] != null ? ' · ${item['mode']}' : ''}'
                          '${item['status'] != null ? ' · ${item['status']}' : ''}',
                  ]),
                if (jobs.isNotEmpty)
                  _card(palette, '后台任务', [
                    for (final item in jobs)
                      '${item['title'] ?? item['name'] ?? item['id'] ?? '任务'}'
                          '${item['status'] != null ? ' · ${item['status']}' : ''}',
                  ]),
                if (values['agentPreset'] != null)
                  _card(palette, 'Agent 预设', [
                    values['agentPreset'].toString(),
                  ]),
                if (model == null &&
                    totals == null &&
                    pressure == null &&
                    stats == null &&
                    goal == null &&
                    plan == null &&
                    subagents.isEmpty &&
                    jobs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Text(
                      '暂无会话状态数据',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.faint, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _modelText(Map<String, dynamic> model) {
    final provider = model['provider']?.toString() ?? '';
    final name = model['model']?.toString() ?? '';
    final effort = model['reasoningEffort']?.toString();
    return [
      if (provider.isNotEmpty) provider,
      if (name.isNotEmpty) name,
      if (effort != null && effort.isNotEmpty) 'effort=$effort',
    ].join(' · ');
  }

  List<String> _planLines(Map<String, dynamic> plan) {
    final lines = <String>[];
    if (plan['active'] != null) lines.add('active: ${plan['active']}');
    if (plan['pending'] != null) {
      final pending = plan['pending'];
      if (pending is Map) {
        lines.addAll(
          _scalarLines(
            pending.cast<String, dynamic>(),
            keys: const ['title', 'text', 'markdown', 'status', 'summary'],
          ),
        );
      } else {
        lines.add('pending: $pending');
      }
    }
    if (lines.isEmpty) lines.add(_pretty(plan));
    return lines;
  }

  List<String> _scalarLines(
    Map<String, dynamic> value, {
    required List<String> keys,
  }) {
    final lines = <String>[];
    for (final key in keys) {
      final item = value[key];
      if (item == null) continue;
      if (item is String && item.trim().isNotEmpty) {
        lines.add(item.trim());
      } else if (item is num || item is bool) {
        lines.add('$key: $item');
      }
    }
    return lines.isEmpty ? [_pretty(value)] : lines;
  }

  String _pretty(Object? value) {
    final text = const JsonEncoder.withIndent('  ').convert(value);
    return text.length <= 2000 ? text : '${text.substring(0, 2000)}…';
  }

  Widget _card(AppPalette palette, String title, List<String> lines) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: palette.text,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: SelectableText(
                line,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12,
                  height: 1.45,
                  fontFamily: line.contains('\n') ? AppFonts.mono : null,
                  fontFamilyFallback: AppFonts.monoFallback,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PermissionOption {
  const _PermissionOption({
    required this.id,
    required this.label,
    required this.description,
    required this.icon,
  });

  final String id;
  final String label;
  final String description;
  final IconData icon;
}

/// ZCode-style context capacity card: occupancy, composition, cache hit rate.
class _UsageCardSheet extends StatelessWidget {
  const _UsageCardSheet({required this.values});

  final Map<String, dynamic> values;

  Map<String, dynamic>? _map(String key) {
    final value = values[key];
    return value is Map ? value.cast<String, dynamic>() : null;
  }

  double _number(Object? value) => value is num ? value.toDouble() : 0;

  String _compact(double value) {
    if (value >= 100000000) {
      final yi = value / 100000000;
      return '${yi.toStringAsFixed(yi >= 10 ? 0 : 1)}亿';
    }
    if (value >= 10000) {
      final wan = value / 10000;
      return '${wan.toStringAsFixed(wan >= 100 ? 0 : 1)}万';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(1)}k';
    }
    return value.round().toString();
  }

  String _percent(double value) {
    if (!value.isFinite) return '0%';
    return '${value.toStringAsFixed(value >= 10 ? 0 : 1)}%';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pressure = _map('contextPressure');
    final breakdown = _map('contextBreakdown');
    final tokenUsage = _map('tokenUsage');
    final measurement = _map('tokenMeasurement');
    final anchor = measurement == null ? null : _mapFrom(measurement['anchor']);
    final measured = anchor == null ? null : _mapFrom(anchor['usage']);

    final pressureTokens = pressure == null
        ? null
        : _number(pressure['pressureTokens']);
    final projectedTokens = pressure == null
        ? null
        : _number(pressure['projectedTokens']);
    final used = projectedTokens ?? pressureTokens;
    final window = pressure == null ? null : _number(pressure['contextWindow']);
    final percent = (used != null && window != null && window > 0)
        ? (used / window * 100).clamp(0, 100).toDouble()
        : null;

    final systemTokens = breakdown == null
        ? 0.0
        : _number(breakdown['systemTokens']);
    final toolsTokens = breakdown == null
        ? 0.0
        : _number(breakdown['toolsTokens']);
    final messageTokens = breakdown == null
        ? 0.0
        : _number(breakdown['messageTokens']);
    final breakdownTotal = systemTokens + toolsTokens + messageTokens;
    final otherTokens = (used != null && used > breakdownTotal)
        ? used - breakdownTotal
        : 0.0;

    final legacyTotals = tokenUsage == null
        ? null
        : _mapFrom(tokenUsage['totals']);
    final totals = legacyTotals ?? tokenUsage;
    final cacheRead = totals == null ? 0.0 : _number(totals['cacheReadTokens']);
    final cacheWrite = totals == null
        ? 0.0
        : _number(totals['cacheWriteTokens']);
    final uncached = totals == null
        ? (measured == null ? 0.0 : _number(measured['inputTokens']))
        : _number(totals['uncachedInputTokens']);
    final output = totals == null
        ? (measured == null ? 0.0 : _number(measured['outputTokens']))
        : _number(totals['outputTokens']);
    final inputTotal = uncached + cacheRead + cacheWrite;
    final cacheHit = inputTotal > 0 ? cacheRead / inputTotal * 100 : null;

    final stats = _map('sessionStats');
    final turns = stats == null ? 0.0 : _number(stats['turns']);
    final steps = stats == null ? 0.0 : _number(stats['steps']);
    final llmMs = stats == null ? 0.0 : _number(stats['llmMs']);
    final toolMs = stats == null ? 0.0 : _number(stats['toolMs']);
    final ttftMs = stats == null ? 0.0 : _number(stats['ttftMs']);
    final ttftSteps = stats == null ? 0.0 : _number(stats['ttftSteps']);
    final decodeMs = stats == null ? 0.0 : _number(stats['decodeMs']);
    final decodeTokens = stats == null ? 0.0 : _number(stats['decodeTokens']);
    final averageTtftMs = ttftSteps > 0 ? ttftMs / ttftSteps : null;
    final outputSpeed = decodeMs > 0 && decodeTokens > 0
        ? decodeTokens / (decodeMs / 1000)
        : null;

    final model = _map('modelSelection');
    final modelLabel = _modelLabel(model);

    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.7,
        child: Column(
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 18, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '上下文用量',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          modelLabel ?? '本机 Agent 会话',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.faint, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '关闭',
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '上下文容量',
                              style: TextStyle(
                                color: palette.muted,
                                fontSize: 12,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              used == null || window == null
                                  ? '等待用量'
                                  : '${_compact(used)} / ${_compact(window)}',
                              style: TextStyle(
                                color: palette.text,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 9),
                        Row(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: Container(
                                  height: 6,
                                  color: palette.hairline,
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: (percent ?? 0) / 100,
                                    child: Container(color: palette.text),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Text(
                              percent == null ? '—' : _percent(percent),
                              style: TextStyle(
                                color: palette.text,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (breakdownTotal > 0) ...[
                          _breakdownBar(
                            palette,
                            messageTokens: messageTokens,
                            toolsTokens: toolsTokens,
                            systemTokens: systemTokens,
                            otherTokens: otherTokens,
                          ),
                          const SizedBox(height: 10),
                          _legendRow(
                            palette,
                            '消息',
                            messageTokens,
                            breakdownTotal,
                            1,
                          ),
                          _legendRow(
                            palette,
                            '系统工具',
                            toolsTokens,
                            breakdownTotal,
                            .62,
                          ),
                          _legendRow(
                            palette,
                            '系统提示词',
                            systemTokens,
                            breakdownTotal,
                            .34,
                          ),
                          if (otherTokens > 0)
                            _legendRow(
                              palette,
                              '其他',
                              otherTokens,
                              breakdownTotal,
                              .16,
                            ),
                        ] else
                          Text(
                            '模型返回用量后，这里会显示消息、工具与系统提示词的占比。',
                            style: TextStyle(
                              color: palette.faint,
                              fontSize: 12,
                              height: 1.45,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '平均缓存命中率',
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                cacheHit == null
                                    ? '—'
                                    : '${cacheHit.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  color: palette.text,
                                  fontSize: 24,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                cacheHit == null
                                    ? '等待下一次模型调用'
                                    : '缓存读取 ${_compact(cacheRead)} · 未缓存 ${_compact(uncached)}',
                                style: TextStyle(
                                  color: palette.faint,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.bolt_outlined,
                          size: 26,
                          color: palette.faint,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '本次会话 Token',
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _tokenStat(palette, '输入', uncached),
                            _tokenStat(palette, '输出', output),
                            _tokenStat(palette, '缓存读', cacheRead),
                            _tokenStat(palette, '缓存写', cacheWrite),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (stats != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                      decoration: BoxDecoration(
                        color: palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '会话性能',
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '全会话累计，来自 sessionStats',
                            style: TextStyle(
                              color: palette.faint,
                              fontSize: 10.5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              _performanceStat(
                                palette,
                                '首 token 平均',
                                _duration(averageTtftMs),
                                averageTtftMs == null
                                    ? '暂无数据'
                                    : '首字延迟 · ${ttftSteps.round()} 步',
                              ),
                              const SizedBox(width: 16),
                              _performanceStat(
                                palette,
                                '输出速度',
                                outputSpeed == null
                                    ? '—'
                                    : '${outputSpeed.toStringAsFixed(1)} tok/s',
                                outputSpeed == null
                                    ? '暂无数据'
                                    : '解码阶段 · ${_compact(decodeTokens)} tokens',
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              _performanceStat(
                                palette,
                                '模型耗时',
                                _duration(llmMs),
                                'LLM 墙钟',
                              ),
                              const SizedBox(width: 16),
                              _performanceStat(
                                palette,
                                '工具耗时',
                                _duration(toolMs),
                                'tool call → result',
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              _performanceStat(
                                palette,
                                '解码耗时',
                                _duration(decodeMs),
                                '首 token 之后',
                              ),
                              const SizedBox(width: 16),
                              _performanceStat(
                                palette,
                                '轮次 / 步骤',
                                '${turns.round()} / ${steps.round()}',
                                '全会话',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, dynamic>? _mapFrom(Object? value) {
    return value is Map ? value.cast<String, dynamic>() : null;
  }

  String _duration(double? ms) {
    if (ms == null || !ms.isFinite || ms <= 0) return '—';
    if (ms < 1000) return '${ms.round()} ms';
    return '${(ms / 1000).toStringAsFixed(1)} s';
  }

  Widget _performanceStat(
    AppPalette palette,
    String label,
    String value,
    String note,
  ) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: palette.faint, fontSize: 10.5)),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.text,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.faint, fontSize: 10),
          ),
        ],
      ),
    );
  }

  String? _modelLabel(Map<String, dynamic>? model) {
    if (model == null) return null;
    final used = _mapFrom(model['lastUsed']) ?? _mapFrom(model['pending']);
    if (used == null) return null;
    final provider = used['provider']?.toString() ?? '';
    final name = used['model']?.toString() ?? '';
    final effort = used['reasoningEffort']?.toString();
    return [
      if (provider.isNotEmpty) provider,
      if (name.isNotEmpty) name,
      if (effort != null && effort.isNotEmpty) effort,
    ].join(' · ');
  }

  Widget _breakdownBar(
    AppPalette palette, {
    required double messageTokens,
    required double toolsTokens,
    required double systemTokens,
    required double otherTokens,
  }) {
    final parts = <(double, double)>[
      (messageTokens, 1),
      (toolsTokens, .62),
      (systemTokens, .34),
      if (otherTokens > 0) (otherTokens, .16),
    ];
    final total = parts.fold<double>(0, (sum, part) => sum + part.$1);
    if (total <= 0) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                for (final part in parts)
                  if (part.$1 > 0)
                    SizedBox(
                      width: (constraints.maxWidth * part.$1 / total).clamp(
                        2.0,
                        constraints.maxWidth,
                      ),
                      child: ColoredBox(
                        color: palette.text.withValues(alpha: part.$2),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _legendRow(
    AppPalette palette,
    String label,
    double value,
    double total,
    double alpha,
  ) {
    final pct = total > 0 ? value / total * 100 : 0.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: palette.text.withValues(alpha: alpha),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
          ),
          Text(
            '${_percent(pct)} · ${_compact(value)}',
            style: TextStyle(
              color: palette.text,
              fontSize: 12,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tokenStat(AppPalette palette, String label, double value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: palette.faint, fontSize: 10)),
          const SizedBox(height: 3),
          Text(
            _compact(value),
            style: TextStyle(
              color: palette.text,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom-sheet preview for a file referenced from assistant Markdown.
class _LinkedFileSheet extends StatefulWidget {
  const _LinkedFileSheet({
    required this.controller,
    required this.sessionId,
    required this.path,
    required this.name,
  });

  final AppController controller;
  final String sessionId;
  final String path;
  final String name;

  @override
  State<_LinkedFileSheet> createState() => _LinkedFileSheetState();
}

class _LinkedFileSheetState extends State<_LinkedFileSheet> {
  bool _loading = true;
  String? _error;
  Uint8List? _bytes;
  String? _text;

  bool get _isImage => RegExp(
    r'\.(png|jpe?g|webp|gif|bmp)$',
    caseSensitive: false,
  ).hasMatch(widget.path);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      if (_isImage) {
        final bytes = await _readAllBytes();
        if (!mounted) return;
        setState(() {
          _bytes = bytes;
          _loading = false;
        });
      } else {
        final result = await widget.controller.client.readFile(
          widget.sessionId,
          widget.path,
          limit: 2000,
        );
        final text = (result['text'] as String?) ?? '';
        if (!mounted) return;
        setState(() {
          _text = text;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<Uint8List> _readAllBytes() async {
    const chunkSize = 262144;
    const maxBytes = 16 * 1024 * 1024;
    final builder = BytesBuilder(copy: false);
    var offset = 0;
    while (offset < maxBytes) {
      final chunk = await widget.controller.client.readFileBytes(
        widget.sessionId,
        widget.path,
        offset: offset,
        length: chunkSize,
      );
      if (chunk.isEmpty) break;
      builder.add(chunk);
      offset += chunk.length;
      if (chunk.length < chunkSize) break;
    }
    return builder.takeBytes();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: MediaQuery.of(context).size.height * 0.82,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: palette.faint,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: palette.muted,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                widget.path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.faint, fontSize: 11),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: _content(palette)),
        ],
      ),
    );
  }

  Widget _content(AppPalette palette) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: palette.text),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SelectableText(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.muted, fontSize: 13, height: 1.5),
          ),
        ),
      );
    }
    if (_bytes != null) {
      return InteractiveViewer(
        minScale: 0.5,
        maxScale: 4,
        child: Center(child: Image.memory(_bytes!, fit: BoxFit.contain)),
      );
    }
    final text = _text ?? '';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: SelectableText(
        text.isEmpty ? '（空文件）' : text,
        style: TextStyle(
          color: palette.text,
          fontSize: 12,
          height: 1.5,
          fontFamily: AppFonts.mono,
          fontFamilyFallback: AppFonts.monoFallback,
        ),
      ),
    );
  }
}

/// Caches the parsed Markdown widget for one committed message.
///
/// `MarkdownBody` parses its whole document in `build()`. A long assistant
/// message used to be re-parsed whenever an unrelated chat row (tool, status,
/// streaming text) triggered a page rebuild. Reusing the same child widget lets
/// Flutter skip that subtree until the data or theme actually changes.
class _MemoMarkdownBody extends StatefulWidget {
  const _MemoMarkdownBody({
    required this.data,
    required this.styleSheet,
    required this.onTapLink,
    this.selectable = true,
  });

  final String data;
  final MarkdownStyleSheet styleSheet;
  final MarkdownTapLinkCallback onTapLink;
  final bool selectable;

  @override
  State<_MemoMarkdownBody> createState() => _MemoMarkdownBodyState();
}

class _MemoMarkdownBodyState extends State<_MemoMarkdownBody> {
  Widget? _child;
  String? _data;
  ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_child == null || _data != widget.data || !identical(_theme, theme)) {
      _data = widget.data;
      _theme = theme;
      _child = DshMarkdownBody(
        data: widget.data,
        selectable: widget.selectable,
        styleSheet: widget.styleSheet,
        onTapLink: widget.onTapLink,
      );
    }
    return _child!;
  }
}
