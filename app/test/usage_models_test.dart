import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_mobile/features/usage/usage_models.dart';

void main() {
  test('parses usage numbers and derives totals', () {
    final usage = UsageNumbers.fromJson({
      'uncachedInputTokens': 100,
      'outputTokens': 50,
      'cacheReadTokens': 30,
      'cacheWriteTokens': 20,
    });
    expect(usage.inputTokens, 150);
    expect(usage.totalTokens, 200);
    expect(usage.cacheHitRate, closeTo(0.2, 1e-9));

    final sum = usage + const UsageNumbers(outputTokens: 10);
    expect(sum.totalTokens, 210);
    expect(usage.totalTokens, 200);
  });

  test('parses a full summary payload', () {
    final summary = UsageSummary.fromJson({
      'generatedAt': 1764050000000,
      'timeZone': 'Asia/Shanghai',
      'periods': {
        'today': {
          'uncachedInputTokens': 100,
          'outputTokens': 50,
          'cacheReadTokens': 10,
          'cacheWriteTokens': 5,
        },
        'last7': {'outputTokens': 200},
        'last30': {'outputTokens': 300},
        'all': {'outputTokens': 400},
      },
      'quickTotals': {
        'totals': {'outputTokens': 1000},
        'sessions': 3,
        'running': 1,
      },
      'byModel': {
        'last7': [
          {
            'provider': 'open-design',
            'model': 'deepseek-v4.1-flash-eco',
            'totalTokens': 200,
            'costCny': 0.12,
            'priced': true,
          },
        ],
      },
      'daily': [
        {
          'date': '2026-11-24',
          'outputTokens': 100,
        },
      ],
      'hourly': [
        {'hour': 9, 'outputTokens': 50},
      ],
      'sessions': [
        {
          'sessionId': 's1',
          'title': '会话',
          'provider': 'local',
          'model': 'lfm25-1.2b-instruct',
          'updatedAt': 1764050000000,
          'subagent': true,
          'pending': false,
          'periods': {
            'last7': {'outputTokens': 200},
          },
        },
      ],
      'cost': {
        'pricesConfigured': true,
        'periods': {
          'last7': {
            'available': true,
            'cny': 0.12,
            'complete': false,
            'unpricedModels': ['agnes/x'],
          },
        },
      },
      'scan': {
        'complete': false,
        'totalSessions': 4,
        'scannedSessions': 2,
        'pendingSessions': 2,
        'refreshedSessions': 1,
      },
    });

    expect(summary.period('today').totalTokens, 165);
    expect(summary.period('last7').totalTokens, 200);
    expect(summary.quickTotals.totalTokens, 1000);
    expect(summary.modelsFor('last7').single.priced, isTrue);
    expect(summary.modelsFor('last7').single.costCny, 0.12);
    expect(summary.costFor('last7').complete, isFalse);
    expect(summary.costFor('last7').unpricedModels, ['agnes/x']);
    expect(summary.sessions.single.modelLabel, '本地 · lfm25-1.2b-instruct');
    expect(summary.sessions.single.period('last7').totalTokens, 200);
    expect(summary.scan.complete, isFalse);
    expect(summary.scan.pendingSessions, 2);
  });

  test('builds hourly and daily chart bars around a fixed date', () {
    final now = DateTime(2026, 11, 25, 12);
    final summary = UsageSummary.fromJson({
      'hourly': [
        {'hour': 9, 'outputTokens': 120},
        {'hour': 13, 'outputTokens': 30},
      ],
      'daily': [
        {'date': '2026-11-25', 'outputTokens': 150},
        {'date': '2026-11-19', 'outputTokens': 40},
      ],
    });

    final hourly = buildUsageBars(summary, 'today', now: now);
    expect(hourly.length, 24);
    expect(hourly[9].value, 120);
    expect(hourly[13].value, 30);
    expect(hourly[0].value, 0);

    final weekly = buildUsageBars(summary, 'last7', now: now);
    expect(weekly.length, 7);
    expect(weekly.first.value, 40);
    expect(weekly.last.value, 150);
    expect(weekly[1].value, 0);
  });

  test('formats compact tokens, cost and time', () {
    expect(formatTokenCount(999), '999');
    expect(formatTokenCount(1200), '1.2k');
    expect(formatTokenCount(12345), '1.2万');
    expect(formatTokenCount(123456789), '1.2亿');
    expect(formatExactTokens(1234567), '1,234,567');
    expect(formatCost(null), '—');
    expect(formatCost(0), '¥0');
    expect(formatCost(0.005), '¥0.0050');
    expect(formatCost(1.234), '¥1.23');
    expect(formatPercent(0.256), '26%');
    expect(formatPercent(0.031), '3.1%');
    expect(formatPercent(0), '0%');

    final now = DateTime(2026, 11, 25, 15, 30);
    expect(
      formatUsageTime(DateTime(2026, 11, 25, 14, 5).millisecondsSinceEpoch, now: now),
      '今天 14:05',
    );
    expect(
      formatUsageTime(DateTime(2026, 11, 24, 23, 1).millisecondsSinceEpoch, now: now),
      '昨天 23:01',
    );
    expect(
      formatUsageTime(DateTime(2026, 3, 4, 8, 9).millisecondsSinceEpoch, now: now),
      '03-04 08:09',
    );
    expect(
      formatUsageTime(DateTime(2025, 12, 31, 8, 9).millisecondsSinceEpoch, now: now),
      '2025-12-31',
    );
  });
}
