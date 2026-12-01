/// Parsed `usage.headline` / `usage.summary` payloads and display formatting.
///
/// The gateway owns all aggregation; these types only normalize numbers so a
/// missing field never crashes the panel.
library;

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

double _double(Object? value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map) return value.cast<String, dynamic>();
  return const <String, dynamic>{};
}

List<Map<String, dynamic>> _list(Object? value) {
  if (value is! List) return const [];
  return value.whereType<Map>().map((item) => item.cast<String, dynamic>()).toList();
}

class UsageNumbers {
  const UsageNumbers({
    this.uncachedInputTokens = 0,
    this.outputTokens = 0,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
  });

  factory UsageNumbers.fromJson(Object? value) {
    final map = _map(value);
    return UsageNumbers(
      uncachedInputTokens: _int(map['uncachedInputTokens']),
      outputTokens: _int(map['outputTokens']),
      cacheReadTokens: _int(map['cacheReadTokens']),
      cacheWriteTokens: _int(map['cacheWriteTokens']),
    );
  }

  static const zero = UsageNumbers();

  final int uncachedInputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;

  int get inputTokens =>
      uncachedInputTokens + cacheReadTokens + cacheWriteTokens;
  int get totalTokens => inputTokens + outputTokens;
  bool get isEmpty => totalTokens <= 0;

  double get cacheHitRate {
    final input = inputTokens;
    if (input <= 0) return 0;
    return cacheReadTokens / input;
  }

  UsageNumbers operator +(UsageNumbers other) {
    return UsageNumbers(
      uncachedInputTokens:
          uncachedInputTokens + other.uncachedInputTokens,
      outputTokens: outputTokens + other.outputTokens,
      cacheReadTokens: cacheReadTokens + other.cacheReadTokens,
      cacheWriteTokens: cacheWriteTokens + other.cacheWriteTokens,
    );
  }
}

class UsageModelRow {
  const UsageModelRow({
    required this.provider,
    required this.model,
    required this.usage,
    this.costCny,
    this.priced = false,
  });

  factory UsageModelRow.fromJson(Map<String, dynamic> map) {
    return UsageModelRow(
      provider: (map['provider'] as String?) ?? 'unknown',
      model: (map['model'] as String?) ?? 'unknown',
      usage: UsageNumbers.fromJson(map),
      costCny: map['costCny'] == null ? null : _double(map['costCny']),
      priced: map['priced'] == true,
    );
  }

  final String provider;
  final String model;
  final UsageNumbers usage;
  final double? costCny;
  final bool priced;

  String get providerLabel {
    if (provider.isEmpty || provider == 'unknown') return '未知来源';
    if (provider == 'local') return '本地模型';
    return provider;
  }
}

class UsageDay {
  const UsageDay({required this.key, required this.usage});

  factory UsageDay.fromJson(Map<String, dynamic> map) {
    return UsageDay(
      key: (map['date'] as String?) ?? '',
      usage: UsageNumbers.fromJson(map),
    );
  }

  final String key;
  final UsageNumbers usage;
}

class UsageHour {
  const UsageHour({required this.hour, required this.usage});

  factory UsageHour.fromJson(Map<String, dynamic> map) {
    return UsageHour(
      hour: _int(map['hour']),
      usage: UsageNumbers.fromJson(map),
    );
  }

  final int hour;
  final UsageNumbers usage;
}

class UsageSessionRow {
  const UsageSessionRow({
    required this.sessionId,
    required this.title,
    required this.provider,
    required this.model,
    required this.updatedAt,
    required this.subagent,
    required this.pending,
    required this.periods,
    this.warning,
  });

  factory UsageSessionRow.fromJson(Map<String, dynamic> map) {
    final rawPeriods = _map(map['periods']);
    return UsageSessionRow(
      sessionId: (map['sessionId'] as String?) ?? '',
      title: (map['title'] as String?) ?? '未命名会话',
      provider: (map['provider'] as String?) ?? '',
      model: (map['model'] as String?) ?? '',
      updatedAt: _int(map['updatedAt']),
      subagent: map['subagent'] == true,
      pending: map['pending'] == true,
      warning: map['warning'] as String?,
      periods: {
        for (final entry in rawPeriods.entries)
          entry.key: UsageNumbers.fromJson(entry.value),
      },
    );
  }

  final String sessionId;
  final String title;
  final String provider;
  final String model;
  final int updatedAt;
  final bool subagent;
  final bool pending;
  final Map<String, UsageNumbers> periods;
  final String? warning;

  UsageNumbers period(String key) => periods[key] ?? UsageNumbers.zero;

  String get modelLabel {
    if (model.isEmpty) return '模型未知';
    if (provider == 'local') return '本地 · $model';
    return model;
  }
}

class UsageCost {
  const UsageCost({
    this.available = false,
    this.cny,
    this.complete = false,
    this.unpricedModels = const [],
  });

  factory UsageCost.fromJson(Object? value) {
    final map = _map(value);
    return UsageCost(
      available: map['available'] == true,
      cny: map['cny'] == null ? null : _double(map['cny']),
      complete: map['complete'] == true,
      unpricedModels: (map['unpricedModels'] as List?)
              ?.whereType<String>()
              .toList() ??
          const [],
    );
  }

  final bool available;
  final double? cny;
  final bool complete;
  final List<String> unpricedModels;
}

class UsageScan {
  const UsageScan({
    this.complete = true,
    this.totalSessions = 0,
    this.scannedSessions = 0,
    this.pendingSessions = 0,
    this.refreshedSessions = 0,
  });

  factory UsageScan.fromJson(Object? value) {
    final map = _map(value);
    return UsageScan(
      complete: map['complete'] == true,
      totalSessions: _int(map['totalSessions']),
      scannedSessions: _int(map['scannedSessions']),
      pendingSessions: _int(map['pendingSessions']),
      refreshedSessions: _int(map['refreshedSessions']),
    );
  }

  final bool complete;
  final int totalSessions;
  final int scannedSessions;
  final int pendingSessions;
  final int refreshedSessions;
}

class UsageHeadline {
  const UsageHeadline({
    this.totals = UsageNumbers.zero,
    this.sessions = 0,
    this.running = 0,
    this.lastUpdatedAt = 0,
  });

  factory UsageHeadline.fromJson(Map<String, dynamic> map) {
    return UsageHeadline(
      totals: UsageNumbers.fromJson(map['totals']),
      sessions: _int(map['sessions']),
      running: _int(map['running']),
      lastUpdatedAt: _int(map['lastUpdatedAt']),
    );
  }

  final UsageNumbers totals;
  final int sessions;
  final int running;
  final int lastUpdatedAt;
}

class UsageSummary {
  const UsageSummary({
    required this.generatedAt,
    required this.timeZone,
    required this.periods,
    required this.quickTotals,
    required this.byModel,
    required this.daily,
    required this.hourly,
    required this.sessions,
    required this.costs,
    required this.pricesConfigured,
    required this.scan,
  });

  factory UsageSummary.fromJson(Map<String, dynamic> map) {
    final rawPeriods = _map(map['periods']);
    final rawModels = _map(map['byModel']);
    final rawCost = _map(map['cost']);
    final rawCostPeriods = _map(rawCost['periods']);
    return UsageSummary(
      generatedAt: _int(map['generatedAt']),
      timeZone: (map['timeZone'] as String?) ?? 'local',
      periods: {
        for (final key in const ['today', 'last7', 'last30', 'all'])
          key: UsageNumbers.fromJson(rawPeriods[key]),
      },
      quickTotals: UsageNumbers.fromJson(
        _map(map['quickTotals'])['totals'] ?? map['quickTotals'],
      ),
      byModel: {
        for (final entry in rawModels.entries)
          entry.key: _list(entry.value)
              .map(UsageModelRow.fromJson)
              .toList(growable: false),
      },
      daily: _list(map['daily']).map(UsageDay.fromJson).toList(growable: false),
      hourly:
          _list(map['hourly']).map(UsageHour.fromJson).toList(growable: false),
      sessions: _list(map['sessions'])
          .map(UsageSessionRow.fromJson)
          .toList(growable: false),
      costs: {
        for (final entry in rawCostPeriods.entries)
          entry.key: UsageCost.fromJson(entry.value),
      },
      pricesConfigured: rawCost['pricesConfigured'] == true,
      scan: UsageScan.fromJson(map['scan']),
    );
  }

  final int generatedAt;
  final String timeZone;
  final Map<String, UsageNumbers> periods;
  final UsageNumbers quickTotals;
  final Map<String, List<UsageModelRow>> byModel;
  final List<UsageDay> daily;
  final List<UsageHour> hourly;
  final List<UsageSessionRow> sessions;
  final Map<String, UsageCost> costs;
  final bool pricesConfigured;
  final UsageScan scan;

  UsageNumbers period(String key) => periods[key] ?? UsageNumbers.zero;
  List<UsageModelRow> modelsFor(String key) => byModel[key] ?? const [];
  UsageCost costFor(String key) => costs[key] ?? const UsageCost();
}

// ---------------------------------------------------------------------------
// Display formatting
// ---------------------------------------------------------------------------

String formatTokenCount(num value) {
  final number = value.isFinite ? value : 0;
  if (number >= 100000000) {
    final yi = number / 100000000;
    return '${yi.toStringAsFixed(yi >= 10 ? 0 : 1)}亿';
  }
  if (number >= 10000) {
    final wan = number / 10000;
    return '${wan.toStringAsFixed(wan >= 100 ? 0 : 1)}万';
  }
  if (number >= 1000) {
    return '${(number / 1000).toStringAsFixed(1)}k';
  }
  return number.round().toString();
}

String formatExactTokens(int value) {
  final text = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
    buffer.write(text[i]);
  }
  return value < 0 ? '-$buffer' : buffer.toString();
}

String formatCost(double? value) {
  if (value == null || !value.isFinite) return '—';
  if (value <= 0) return '¥0';
  if (value >= 0.01) return '¥${value.toStringAsFixed(2)}';
  if (value >= 0.0001) return '¥${value.toStringAsFixed(4)}';
  return '<¥0.0001';
}

String formatPercent(double ratio) {
  if (!ratio.isFinite || ratio <= 0) return '0%';
  final percent = ratio * 100;
  return '${percent.toStringAsFixed(percent >= 10 ? 0 : 1)}%';
}

String formatUsageTime(int milliseconds, {DateTime? now}) {
  if (milliseconds <= 0) return '—';
  final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final reference = now ?? DateTime.now();
  final today = DateTime(reference.year, reference.month, reference.day);
  final day = DateTime(date.year, date.month, date.day);
  final diff = today.difference(day).inDays;
  final hh = date.hour.toString().padLeft(2, '0');
  final mm = date.minute.toString().padLeft(2, '0');
  if (diff == 0) return '今天 $hh:$mm';
  if (diff == 1) return '昨天 $hh:$mm';
  if (date.year == reference.year) {
    return '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} $hh:$mm';
  }
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

String usagePeriodLabel(String key) => switch (key) {
  'today' => '今天',
  'last7' => '7 天',
  'last30' => '30 天',
  'all' => '全部',
  _ => key,
};

String formatDayLabel(String dateKey) {
  if (dateKey.length < 10) return dateKey;
  return '${dateKey.substring(5, 7)}-${dateKey.substring(8, 10)}';
}

/// Bar values for the trend chart. Today uses hourly buckets; other periods
/// fill the requested calendar range and leave missing days at zero.
List<UsageBar> buildUsageBars(
  UsageSummary summary,
  String period, {
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  if (period == 'today') {
    final hours = List<UsageNumbers>.filled(24, UsageNumbers.zero);
    for (final item in summary.hourly) {
      if (item.hour >= 0 && item.hour < 24) hours[item.hour] = item.usage;
    }
    return [
      for (var i = 0; i < 24; i++)
        UsageBar(
          label: i % 6 == 0 ? '$i' : '',
          value: hours[i].totalTokens,
        ),
    ];
  }

  final days = switch (period) {
    'last7' => 7,
    'last30' => 30,
    _ => 30,
  };
  final byDate = {
    for (final item in summary.daily)
      if (item.key.length >= 10) item.key: item.usage.totalTokens,
  };
  final start = DateTime(reference.year, reference.month, reference.day)
      .subtract(Duration(days: days - 1));
  return [
    for (var i = 0; i < days; i++)
      () {
        final date = start.add(Duration(days: i));
        final key =
            '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
        return UsageBar(
          label: i == 0 || i == days - 1 || (days >= 30 && i == days ~/ 2)
              ? formatDayLabel(key)
              : '',
          value: byDate[key] ?? 0,
        );
      }(),
  ];
}

class UsageBar {
  const UsageBar({required this.label, required this.value});

  final String label;
  final int value;
}

