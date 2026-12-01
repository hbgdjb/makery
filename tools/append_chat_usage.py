from pathlib import Path

p = Path(r'G:/dsh-harness-mobile-work/app/lib/features/chat/chat_page.dart')
s = p.read_text(encoding='utf-8')
addition = r'''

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
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(value >= 10000000 ? 1 : 2)}M';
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

    final systemTokens = breakdown == null ? 0.0 : _number(breakdown['systemTokens']);
    final toolsTokens = breakdown == null ? 0.0 : _number(breakdown['toolsTokens']);
    final messageTokens = breakdown == null ? 0.0 : _number(breakdown['messageTokens']);
    final breakdownTotal = systemTokens + toolsTokens + messageTokens;
    final otherTokens = (used != null && used > breakdownTotal)
        ? used - breakdownTotal
        : 0.0;

    final legacyTotals = tokenUsage == null ? null : _mapFrom(tokenUsage['totals']);
    final totals = legacyTotals ?? tokenUsage;
    final cacheRead = totals == null ? 0.0 : _number(totals['cacheReadTokens']);
    final cacheWrite = totals == null ? 0.0 : _number(totals['cacheWriteTokens']);
    final uncached = totals == null
        ? (measured == null ? 0.0 : _number(measured['inputTokens']))
        : _number(totals['uncachedInputTokens']);
    final output = totals == null
        ? (measured == null ? 0.0 : _number(measured['outputTokens']))
        : _number(totals['outputTokens']);
    final inputTotal = uncached + cacheRead + cacheWrite;
    final cacheHit = inputTotal > 0 ? cacheRead / inputTotal * 100 : null;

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
                          modelLabel ?? '本机 DSH 会话',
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
                    icon: Icon(Icons.close_rounded, size: 20, color: palette.muted),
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
                          _legendRow(palette, '消息', messageTokens, breakdownTotal, 1),
                          _legendRow(palette, '系统工具', toolsTokens, breakdownTotal, .62),
                          _legendRow(palette, '系统提示词', systemTokens, breakdownTotal, .34),
                          if (otherTokens > 0)
                            _legendRow(palette, '其他', otherTokens, breakdownTotal, .16),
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
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 12,
                          ),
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
                      width: (constraints.maxWidth * part.$1 / total)
                          .clamp(2.0, constraints.maxWidth),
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
          Text(
            label,
            style: TextStyle(color: palette.faint, fontSize: 10),
          ),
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
'''
s = s.rstrip() + addition + '\n'
p.write_text(s, encoding='utf-8')
print('appended usage classes')
