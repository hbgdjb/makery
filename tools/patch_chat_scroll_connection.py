from pathlib import Path

p = Path(r'G:/dsh-harness-mobile-work/app/lib/features/chat/chat_page.dart')
s = p.read_text(encoding='utf-8')

# Connection-lost state
s = s.replace(
    "  bool _permissionBusy = false;\n  bool _agentPresetBusy = false;\n",
    "  bool _permissionBusy = false;\n  bool _agentPresetBusy = false;\n  bool _connectionLost = false;\n  bool _resumeAfterReconnect = false;\n",
)
s = s.replace(
    "    _sub = _client.events.listen(_onEvent);\n    _follow();\n",
    "    _sub = _client.events.listen(_onEvent);\n    _client.addListener(_onClientChanged);\n    _follow();\n",
)
s = s.replace(
    "    _sub?.cancel();\n    _client.unfollow(widget.sessionId).catchError((_) {});\n",
    "    _sub?.cancel();\n    _client.removeListener(_onClientChanged);\n    _client.unfollow(widget.sessionId).catchError((_) {});\n",
)

# Client phase listener after initState block
marker = "  Future<void> _refreshPermission() async {\n"
assert marker in s
methods = '''  void _onClientChanged() {
    if (!mounted) return;
    final phase = _client.phase;
    if (phase == ConnectionPhase.connected) {
      if (_connectionLost) {
        setState(() {
          _connectionLost = false;
          _resumeAfterReconnect = true;
        });
        unawaited(_follow());
      }
      return;
    }
    if ((phase == ConnectionPhase.reconnecting ||
            phase == ConnectionPhase.error) &&
        (_running || _sending) &&
        !_connectionLost) {
      setState(() => _connectionLost = true);
      _updateStatus();
      _scrollToBottom();
    }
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
    await widget.controller.startLocalMode();
    if (!mounted) return;
    if (_client.isConnected) {
      setState(() => _connectionLost = false);
      await _follow();
    }
  }

'''
s = s.replace(marker, methods + marker)

# Refresh methods: scroll after chip visibility changes
s = s.replace(
    "      if (mounted) setState(() => _permissionData = state);\n",
    "      if (mounted) {\n        setState(() => _permissionData = state);\n        _scrollToBottom();\n      }\n",
)
s = s.replace(
    "      if (mounted) setState(() => _usageData = values);\n",
    "      if (mounted) {\n        setState(() => _usageData = values);\n        _scrollToBottom();\n      }\n",
)
s = s.replace(
    "      if (mounted) setState(() => _agentPresetData = data);\n",
    "      if (mounted) {\n        setState(() => _agentPresetData = data);\n        _scrollToBottom();\n      }\n",
)

# Status label
old_status = """    String label = '';
    final pendingTool = _entries.values
        .whereType<ToolEntry>()
        .any((entry) => entry.phase != 'result');
    if (pendingTool) {
"""
new_status = """    String label = '';
    if (_connectionLost) {
      _statusNotifier.value = '连接已断开，正在重连';
      return;
    }
    final pendingTool = _entries.values
        .whereType<ToolEntry>()
        .any((entry) => entry.phase != 'result');
    if (pendingTool) {
"""
assert old_status in s
s = s.replace(old_status, new_status)

# Snapshot: handle resume-after-reconnect and scroll
old_snapshot = """    _updateStatus();
    _scrollToBottom();
  }

  ChatEntry? _entryFrom(Object? kind, Map<String, dynamic> data) {
"""
new_snapshot = """    _updateStatus();
    _scrollToBottom();
    if (_resumeAfterReconnect) {
      _resumeAfterReconnect = false;
      if (!_running && !_hasAssistantReply(entries.values)) {
        setState(() {
          _error = '连接中断后任务已结束，未收到完整回复；可以点击“继续”让 Agent 接着做。';
          _errorCode = null;
        });
      }
    }
  }

  ChatEntry? _entryFrom(Object? kind, Map<String, dynamic> data) {
"""
assert old_snapshot in s
s = s.replace(old_snapshot, new_snapshot)

# Reset loss state on send
s = s.replace(
    "      await _client.prompt(widget.sessionId, text, receiptId: _pendingUpload?.receiptId);\n      _followBottom = true;\n",
    "      await _client.prompt(widget.sessionId, text, receiptId: _pendingUpload?.receiptId);\n      _followBottom = true;\n      _connectionLost = false;\n      _resumeAfterReconnect = false;\n",
)

# Connection banner after error bar
old_error = """            if (_error != null && _error!.isNotEmpty)
              Padding(
"""
new_error = """            if (_connectionLost)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 12, 6),
                child: Row(
                  children: [
                    Icon(Icons.wifi_off_rounded, size: 16, color: palette.muted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '与本机 DSH 的连接已断开，正在重连…',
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
            if (_error != null && _error!.isNotEmpty)
              Padding(
"""
assert old_error in s
s = s.replace(old_error, new_error)

# Live reasoning row moves below entries
old_live = """                  if (active)
                    ValueListenableBuilder<String>(
                      valueListenable: _liveReasoningNotifier,
                      builder: (context, reasoning, _) {
                        final line = _latestReasoningLine(reasoning);
                        if (line.isEmpty && !_waitingForAssistant) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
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
                  for (final entry in entries)
                    if (entry is ReasoningEntry)
                      _reasoningRow(palette, entry)
                    else if (entry is ToolEntry)
                      _toolRow(palette, entry),
"""
new_live = """                  for (final entry in entries)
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
"""
assert old_live in s
s = s.replace(old_live, new_live)

# Post-frame follow on every build while running
old_build = """  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
"""
new_build = """  @override
  Widget build(BuildContext context) {
    if (_running && _followBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToBottom();
      });
    }
    final palette = context.palette;
"""
assert old_build in s
s = s.replace(old_build, new_build)

p.write_text(s, encoding='utf-8')
print('chat bottom/live-reasoning/connection changes applied')
