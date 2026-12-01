import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One assistant attempt that may not be present in the DSH transcript.
///
/// DSH persists finished assistant messages, but not the live reasoning stream
/// or an attempt that was interrupted before its message was committed. This
/// cache keeps the last live attempt so a process death / Host restart does not
/// silently replace the user's 37-second thinking with a new retry.
class CachedAttempt {
  const CachedAttempt({
    required this.attemptId,
    required this.reasoning,
    required this.body,
    required this.startedAtMs,
    required this.savedAtMs,
  });

  final String attemptId;
  final String reasoning;
  final String body;

  /// Turn start in milliseconds since epoch; 0 when unknown.
  final int startedAtMs;

  /// Last time this attempt was observed live.
  final int savedAtMs;

  bool get hasContent => reasoning.trim().isNotEmpty || body.trim().isNotEmpty;

  Duration get reasoningDuration {
    if (startedAtMs <= 0 || savedAtMs <= startedAtMs) return Duration.zero;
    return Duration(milliseconds: savedAtMs - startedAtMs);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'attemptId': attemptId,
        'reasoning': _cap(reasoning, _maxText),
        'body': _cap(body, _maxText),
        'startedAtMs': startedAtMs,
        'savedAtMs': savedAtMs,
      };

  static CachedAttempt? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<String, dynamic>();
    final reasoning = (map['reasoning'] as String?) ?? '';
    final body = (map['body'] as String?) ?? '';
    if (reasoning.trim().isEmpty && body.trim().isEmpty) return null;
    return CachedAttempt(
      attemptId: (map['attemptId'] as String?) ?? '',
      reasoning: _cap(reasoning, _maxText),
      body: _cap(body, _maxText),
      startedAtMs: (map['startedAtMs'] as num?)?.toInt() ?? 0,
      savedAtMs: (map['savedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  static const int _maxText = 24000;

  static String _cap(String value, int max) =>
      value.length <= max ? value : value.substring(value.length - max);
}

class AttemptCacheSnapshot {
  const AttemptCacheSnapshot({this.previous, this.current});

  final CachedAttempt? previous;

  /// A live attempt saved while streaming. After a process death the session
  /// snapshot decides whether it was already committed or should be shown as
  /// the lost previous attempt.
  final CachedAttempt? current;

  bool get isEmpty => previous == null && current == null;
}

/// SharedPreferences-backed per-session attempt cache.
///
/// Each session owns one small key, so a streaming flush never rewrites every
/// other session's cache. Writes are throttled by the chat page and only touch
/// the session that is actually streaming. Entries older than [_retentionMs]
/// are dropped on write instead of lingering until the next load.
class AttemptCacheStore {
  static const String _legacyKey = 'chat_attempt_cache_v1';
  static const String _keyPrefix = 'chat_attempt_cache_v2:';
  static const int _retentionMs = 24 * 60 * 60 * 1000;

  String _key(String sessionId) => '$_keyPrefix$sessionId';

  Future<AttemptCacheSnapshot> load(String sessionId) async {
    final prefs = await SharedPreferences.getInstance();
    final entry = await _readEntry(prefs, sessionId);
    if (entry == null) return const AttemptCacheSnapshot();
    return AttemptCacheSnapshot(
      previous: CachedAttempt.fromJson(entry['previous']),
      current: CachedAttempt.fromJson(entry['current']),
    );
  }

  Future<void> saveCurrent(String sessionId, CachedAttempt attempt) =>
      _update(sessionId, (entry) {
        entry['current'] = attempt.toJson();
      });

  Future<void> promoteCurrent(String sessionId, CachedAttempt attempt) =>
      _update(sessionId, (entry) {
        entry['previous'] = attempt.toJson();
        entry.remove('current');
      });

  Future<void> clearCurrent(String sessionId) =>
      _update(sessionId, (entry) {
        entry.remove('current');
      });

  Future<void> clearPrevious(String sessionId) =>
      _update(sessionId, (entry) {
        entry.remove('previous');
      });

  Future<void> clearAll(String sessionId) =>
      _update(sessionId, (entry) {
        entry.clear();
      });

  Future<void> _update(
    String sessionId,
    void Function(Map<String, dynamic> entry) mutate,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final entry = await _readEntry(prefs, sessionId) ?? <String, dynamic>{};
    mutate(entry);
    _pruneExpired(entry);
    if (entry.isEmpty) {
      await prefs.remove(_key(sessionId));
    } else {
      await prefs.setString(_key(sessionId), jsonEncode(entry));
    }
  }

  Future<Map<String, dynamic>?> _readEntry(
    SharedPreferences prefs,
    String sessionId,
  ) async {
    final raw = prefs.getString(_key(sessionId));
    if (raw != null) return _decode(raw);
    return _migrateLegacy(prefs, sessionId);
  }

  Map<String, dynamic>? _decode(String raw) {
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  /// Move one session out of the old single-blob format on first access.
  Future<Map<String, dynamic>?> _migrateLegacy(
    SharedPreferences prefs,
    String sessionId,
  ) async {
    final legacy = prefs.getString(_legacyKey);
    if (legacy == null || legacy.isEmpty) return null;
    try {
      final decoded = jsonDecode(legacy);
      if (decoded is! Map) {
        await prefs.remove(_legacyKey);
        return null;
      }
      final sessions = decoded.cast<String, dynamic>();
      final entry = sessions.remove(sessionId);
      if (sessions.isEmpty) {
        await prefs.remove(_legacyKey);
      } else {
        await prefs.setString(_legacyKey, jsonEncode(sessions));
      }
      if (entry is! Map) return null;
      final migrated = entry.cast<String, dynamic>();
      if (migrated.isEmpty) return null;
      await prefs.setString(_key(sessionId), jsonEncode(migrated));
      return migrated;
    } catch (_) {
      return null;
    }
  }

  void _pruneExpired(Map<String, dynamic> entry) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final slot in <String>['previous', 'current']) {
      final value = entry[slot];
      if (value is! Map) {
        if (value != null) entry.remove(slot);
        continue;
      }
      final savedAt = (value['savedAtMs'] as num?)?.toInt() ?? 0;
      if (savedAt <= 0 || now - savedAt > _retentionMs) {
        entry.remove(slot);
      }
    }
  }
}
