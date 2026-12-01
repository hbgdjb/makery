from pathlib import Path

p = Path(r'G:/dsh-harness-mobile-work/app/lib/features/chat/chat_page.dart')
s = p.read_text(encoding='utf-8')

# Pending local user messages
s = s.replace(
    "  final Map<String, ChatEntry> _entries = <String, ChatEntry>{};\n",
    "  final Map<String, ChatEntry> _entries = <String, ChatEntry>{};\n  final List<String> _pendingLocalUserTexts = <String>[];\n",
)

# Snapshot: derive turn start from turn event or last user message
old = """  void _applySnapshot(Map<String, dynamic> data) {
    final items = (data['items'] as List?) ?? const [];
    final entries = <String, ChatEntry>{};
    for (final item in items.whereType<Map>()) {
      final kind = item['kind'];
      final payload = (item['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
      final entry = _entryFrom(kind, payload);
      if (entry != null) entries[entry.key] = entry;
    }
"""
new = """  void _applySnapshot(Map<String, dynamic> data) {
    final items = (data['items'] as List?) ?? const [];
    final entries = <String, ChatEntry>{};
    int? turnStartedMs;
    int? lastUserMs;
    for (final item in items.whereType<Map>()) {
      final kind = item['kind'];
      final payload = (item['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
      if (kind == 'turn' && payload['phase'] == 'start') {
        turnStartedMs = (payload['ts'] as num?)?.toInt();
      }
      if (kind == 'message' && payload['role'] == 'user') {
        lastUserMs = (payload['ts'] as num?)?.toInt() ?? lastUserMs;
      }
      final entry = _entryFrom(kind, payload);
      if (entry != null) entries[entry.key] = entry;
    }
    final snapshotStartedAt = turnStartedMs != null
        ? DateTime.fromMillisecondsSinceEpoch(turnStartedMs)
        : lastUserMs != null
        ? DateTime.fromMillisecondsSinceEpoch(lastUserMs)
        : null;
"""
assert old in s
s = s.replace(old, new)
old2 = """      _turnStartedAt = _running ? (_turnStartedAt ?? DateTime.now()) : null;
"""
new2 = """      _turnStartedAt = _running
          ? (_turnStartedAt ?? snapshotStartedAt ?? DateTime.now())
          : null;
"""
assert old2 in s
s = s.replace(old2, new2, 1)

# Apply live turn start
old3 = """  void _applyTurn(Map<String, dynamic> data) {
    if (data['phase'] == 'end' && mounted) {
"""
new3 = """  void _applyTurn(Map<String, dynamic> data) {
    if (data['phase'] == 'start' && mounted) {
      final ts = (data['ts'] as num?)?.toInt();
      setState(() {
        _running = true;
        _turnStartedAt = ts != null
            ? DateTime.fromMillisecondsSinceEpoch(ts)
            : (_turnStartedAt ?? DateTime.now());
      });
      _updateStatus();
      _scrollToBottom();
      return;
    }
    if (data['phase'] == 'end' && mounted) {
"""
assert old3 in s
s = s.replace(old3, new3)

# Local user message helper after _send or before pickUpload
marker = "  Future<void> _pickUpload() async {\n"
assert marker in s
helper = '''  MessageEntry _addLocalUserMessage(String text) {
    final entry = MessageEntry(
      id: 'local_${DateTime.now().microsecondsSinceEpoch}',
      role: 'user',
      text: text,
      ts: DateTime.now().millisecondsSinceEpoch,
    );
    _pendingLocalUserTexts.add(text);
    setState(() => _entries[entry.key] = entry);
    _scrollToBottom();
    return entry;
  }

  void _removeLocalUserMessage(MessageEntry entry) {
    _pendingLocalUserTexts.remove(entry.text);
    if (mounted) setState(() => _entries.remove(entry.key));
  }

'''
s = s.replace(marker, helper + marker)

# Send: optimistic local bubble, remove on failure
old4 = """  Future<void> _send() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _pendingUpload == null) || _sending) return;
    setState(() => _sending = true);
    try {
      await _client.prompt(widget.sessionId, text, receiptId: _pendingUpload?.receiptId);
      _followBottom = true;
      _connectionLost = false;
      _resumeAfterReconnect = false;
      _connectionLossTimer?.cancel();
      _connectionLossTimer = null;
      _input.clear();
"""
new4 = """  Future<void> _send() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _pendingUpload == null) || _sending) return;
    final local = text.isEmpty ? null : _addLocalUserMessage(text);
    setState(() => _sending = true);
    try {
      await _client.prompt(widget.sessionId, text, receiptId: _pendingUpload?.receiptId);
      _followBottom = true;
      _connectionLost = false;
      _resumeAfterReconnect = false;
      _connectionLossTimer?.cancel();
      _connectionLossTimer = null;
      _input.clear();
"""
assert old4 in s
s = s.replace(old4, new4)
old5 = """    } catch (exception) {
      if (mounted) setState(() => _error = exception.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }
"""
new5 = """    } catch (exception) {
      if (local != null) _removeLocalUserMessage(local);
      if (mounted) setState(() => _error = exception.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }
"""
assert old5 in s
s = s.replace(old5, new5, 1)

# Dedupe server user message against local optimistic entry
old6 = """  void _applyMessage(Map<String, dynamic> data) {
    final entry = _entryFrom('message', data);
    if (entry is! MessageEntry) return;
    if (!mounted) return;
    if (entry.role == 'assistant') _finalizeReasoning();
    setState(() {
      _entries[entry.key] = entry;
      if (entry.role == 'assistant') {
        _turnHasActivity = true;
        _clearLive();
      }
    });
"""
new6 = """  void _applyMessage(Map<String, dynamic> data) {
    final entry = _entryFrom('message', data);
    if (entry is! MessageEntry) return;
    if (!mounted) return;
    if (entry.role == 'assistant') _finalizeReasoning();
    String? localKey;
    if (entry.role == 'user') {
      final pendingIndex = _pendingLocalUserTexts.indexOf(entry.text);
      if (pendingIndex >= 0) {
        _pendingLocalUserTexts.removeAt(pendingIndex);
        for (final existing in _entries.values) {
          if (existing is MessageEntry &&
              existing.role == 'user' &&
              existing.id.startsWith('local_') &&
              existing.text == entry.text) {
            localKey = existing.key;
            break;
          }
        }
      }
    }
    setState(() {
      if (localKey != null) _entries.remove(localKey);
      _entries[entry.key] = entry;
      if (entry.role == 'assistant') {
        _turnHasActivity = true;
        _clearLive();
      }
    });
"""
assert old6 in s
s = s.replace(old6, new6)

p.write_text(s, encoding='utf-8')
print('timer snapshot and optimistic guidance messages patched')
