import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dsh_mobile/features/chat/attempt_cache.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('stores current and promotes it to previous', () async {
    final store = AttemptCacheStore();
    final now = DateTime.now().millisecondsSinceEpoch;
    final attempt = CachedAttempt(
      attemptId: 'a1',
      reasoning: '先想一下',
      body: '正文片段',
      startedAtMs: now - 37000,
      savedAtMs: now,
    );
    await store.saveCurrent('s1', attempt);
    var snapshot = await store.load('s1');
    expect(snapshot.current?.attemptId, 'a1');
    expect(snapshot.previous, isNull);

    await store.promoteCurrent('s1', attempt);
    snapshot = await store.load('s1');
    expect(snapshot.current, isNull);
    expect(snapshot.previous?.body, '正文片段');
    expect(snapshot.previous?.reasoningDuration, const Duration(seconds: 37));
  });

  test('keeps sessions isolated and clears slots', () async {
    final store = AttemptCacheStore();
    final now = DateTime.now().millisecondsSinceEpoch;
    await store.saveCurrent(
      's1',
      CachedAttempt(
        attemptId: 'a1',
        reasoning: 'r1',
        body: '',
        startedAtMs: 0,
        savedAtMs: now,
      ),
    );
    await store.saveCurrent(
      's2',
      CachedAttempt(
        attemptId: 'a2',
        reasoning: '',
        body: 'b2',
        startedAtMs: 0,
        savedAtMs: now,
      ),
    );
    await store.clearCurrent('s1');
    final first = await store.load('s1');
    final second = await store.load('s2');
    expect(first.current, isNull);
    expect(second.current?.attemptId, 'a2');
  });

  test('empty attempts and corrupt json are ignored', () async {
    final store = AttemptCacheStore();
    expect(CachedAttempt.fromJson({'reasoning': '', 'body': ''}), isNull);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'chat_attempt_cache_v1': '{bad json',
    });
    final snapshot = await store.load('s1');
    expect(snapshot.isEmpty, isTrue);
  });

  test('caps oversized attempt text', () async {
    final store = AttemptCacheStore();
    final now = DateTime.now().millisecondsSinceEpoch;
    final long = 'x' * 30000;
    final attempt = CachedAttempt(
      attemptId: 'a1',
      reasoning: long,
      body: long,
      startedAtMs: 0,
      savedAtMs: now,
    );
    expect(attempt.toJson()['reasoning'], hasLength(24000));
    expect(attempt.toJson()['body'], hasLength(24000));
    await store.saveCurrent('s1', attempt);
    final loaded = await store.load('s1');
    expect(loaded.current?.reasoning.length, 24000);
  });
}
