import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'usage_models.dart';

/// Settings → 用量统计.
///
/// A read-only aggregation panel: token totals, a day/hour trend, per-model
/// breakdown, and the most recent sessions. Session rows intentionally do not
/// navigate anywhere.
class UsagePage extends StatefulWidget {
  const UsagePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> {
  static const _periods = ['today', 'last7', 'last30', 'all'];

  AppController get controller => widget.controller;

  UsageSummary? _summary;
  String? _error;
  bool _loading = true;
  bool _requesting = false;
  String _period = 'last7';
  Timer? _continueTimer;
  int _autoRefreshes = 0;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _continueTimer?.cancel();
    controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    if (controller.connected && _error != null && _summary == null) {
      unawaited(_load());
    }
  }

  Future<void> _refresh() async {
    _autoRefreshes = 0;
    _continueTimer?.cancel();
    await _load();
  }

  Future<void> _load() async {
    if (_requesting) return;
    if (!controller.connected) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '本机 Agent 尚未连接';
      });
      return;
    }
    _requesting = true;
    if (_summary == null && mounted) {
      setState(() => _loading = true);
    }
    try {
      final values = await controller.client.usageSummary();
      if (!mounted) return;
      final summary = UsageSummary.fromJson(values);
      setState(() {
        _summary = summary;
        _error = null;
        _loading = false;
      });
      _scheduleContinue(summary);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _message(error);
        _loading = false;
      });
    } finally {
      _requesting = false;
    }
  }

  void _scheduleContinue(UsageSummary summary) {
    _continueTimer?.cancel();
    if (summary.scan.complete || _autoRefreshes >= 8) return;
    _continueTimer = Timer(const Duration(milliseconds: 900), () {
      _autoRefreshes += 1;
      unawaited(_load());
    });
  }

  String _message(Object error) {
    final text = error.toString();
    final marker = text.indexOf(': ');
    if (marker >= 0 && marker < 80) return text.substring(marker + 2);
    return text;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('用量统计'),
        actions: [
          IconButton(
            onPressed: _requesting ? null : _refresh,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading && _summary == null
            ? const Center(child: CircularProgressIndicator())
            : _summary == null
            ? _errorView(palette)
            : RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                  children: [
                    _periodRow(palette),
                    const SizedBox(height: 12),
                    _overviewCard(palette),
                    if (!_summary!.scan.complete) _scanBanner(palette),
                    if (_error != null) _inlineError(palette),
                    const SizedBox(height: 16),
                    _trendCard(palette),
                    ..._modelSection(palette),
                    ..._sessionSection(palette),
                    const SizedBox(height: 18),
                    _notes(palette),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _errorView(AppPalette palette) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insights_outlined, size: 34, color: palette.faint),
            const SizedBox(height: 12),
            Text(
              _error ?? '暂时无法读取用量',
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 10),
            TextButton(onPressed: _refresh, child: const Text('重试')),
          ],
        ),
      ),
    );
  }

  Widget _periodRow(AppPalette palette) {
    return Row(
      children: [
        for (final key in _periods) ...[
          _chip(palette, key),
          if (key != _periods.last) const SizedBox(width: 8),
        ],
      ],
    );
  }

  Widget _chip(AppPalette palette, String key) {
    final selected = key == _period;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() => _period = key),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? palette.text : palette.surfaceMuted,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          usagePeriodLabel(key),
          style: TextStyle(
            color: selected ? palette.bg : palette.muted,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  Widget _overviewCard(AppPalette palette) {
    final summary = _summary!;
    final usingQuick =
        _period == 'all' &&
        !summary.scan.complete &&
        !summary.quickTotals.isEmpty;
    final usage = usingQuick ? summary.quickTotals : summary.period(_period);
    final cost = summary.costFor(_period);
    final showCost =
        summary.pricesConfigured && !usage.isEmpty && !usingQuick;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Token 用量',
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
              const Spacer(),
              Text(
                usingQuick ? '全部 · 统计中' : usagePeriodLabel(_period),
                style: TextStyle(color: palette.faint, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            formatTokenCount(usage.totalTokens),
            style: TextStyle(
              color: palette.text,
              fontSize: 34,
              fontWeight: FontWeight.w600,
              height: 1.1,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${formatExactTokens(usage.totalTokens)} tokens',
            style: TextStyle(
              color: palette.faint,
              fontSize: 11,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _metric(palette, '输入', formatTokenCount(usage.inputTokens)),
              const SizedBox(width: 22),
              _metric(palette, '输出', formatTokenCount(usage.outputTokens)),
              const SizedBox(width: 22),
              _metric(palette, '缓存命中', formatPercent(usage.cacheHitRate)),
            ],
          ),
          if (usage.cacheReadTokens > 0) ...[
            const SizedBox(height: 10),
            Text(
              '缓存读 ${formatTokenCount(usage.cacheReadTokens)} · 缓存写 ${formatTokenCount(usage.cacheWriteTokens)} · 未缓存 ${formatTokenCount(usage.uncachedInputTokens)}',
              style: TextStyle(color: palette.faint, fontSize: 10.5),
            ),
          ],
          if (showCost) ...[
            const SizedBox(height: 12),
            Divider(height: 0.6, thickness: 0.6, color: palette.hairline),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '估算成本',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
                const Spacer(),
                Text(
                  formatCost(cost.cny),
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            if (!cost.complete) ...[
              const SizedBox(height: 4),
              Text(
                '${cost.unpricedModels.join('、')} 未配置价格，未计入',
                style: TextStyle(color: palette.faint, fontSize: 10.5),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _metric(AppPalette palette, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: palette.faint, fontSize: 10.5)),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            color: palette.text,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _scanBanner(AppPalette palette) {
    final scan = _summary!.scan;
    final total = scan.totalSessions;
    final progress = total <= 0
        ? null
        : (scan.scannedSessions / total).clamp(0.0, 1.0).toDouble();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(
          color: palette.surfaceMuted,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '正在统计 ${scan.scannedSessions}/$total 个会话，稍后自动更新',
              style: TextStyle(color: palette.muted, fontSize: 11.5),
            ),
            if (progress != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 3,
                  backgroundColor: palette.hairline,
                  valueColor: AlwaysStoppedAnimation<Color>(palette.muted),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _inlineError(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        _error!,
        style: TextStyle(color: palette.danger, fontSize: 11.5),
      ),
    );
  }

  Widget _trendCard(AppPalette palette) {
    final bars = buildUsageBars(_summary!, _period);
    final maxValue = bars.fold<int>(0, (value, bar) => bar.value > value ? bar.value : value);
    final labels = _trendLabels();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '趋势',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                _period == 'today' ? '按小时' : '按天',
                style: TextStyle(color: palette.faint, fontSize: 10.5),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 104,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final bar in bars)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: maxValue <= 0
                                ? 2
                                : (bar.value / maxValue * 96)
                                      .clamp(2.0, 96.0)
                                      .toDouble(),
                            decoration: BoxDecoration(
                              color: bar.value > 0
                                  ? palette.text.withValues(alpha: 0.78)
                                  : palette.hairline,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(labels.$1, style: TextStyle(color: palette.faint, fontSize: 10)),
              const Spacer(),
              Text(labels.$2, style: TextStyle(color: palette.faint, fontSize: 10)),
              const Spacer(),
              Text(labels.$3, style: TextStyle(color: palette.faint, fontSize: 10)),
            ],
          ),
          if (maxValue > 0) ...[
            const SizedBox(height: 6),
            Text(
              '峰值 ${formatTokenCount(maxValue)} tokens',
              style: TextStyle(color: palette.faint, fontSize: 10),
            ),
          ],
        ],
      ),
    );
  }

  (String, String, String) _trendLabels() {
    if (_period == 'today') return ('00', '12', '23');
    final now = DateTime.now();
    final days = _period == 'last7' ? 7 : 30;
    final start = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: days - 1));
    final middle = start.add(Duration(days: days ~/ 2));
    String label(DateTime date) =>
        '${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return (label(start), label(middle), label(now));
  }

  List<Widget> _modelSection(AppPalette palette) {
    final models = _summary!.modelsFor(_period);
    if (models.isEmpty) return const [];
    final total = models.fold<int>(0, (sum, row) => sum + row.usage.totalTokens);
    final cost = _summary!.costFor(_period);
    return [
      const SectionHeader('按模型', padding: EdgeInsets.fromLTRB(4, 20, 4, 8)),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            for (var i = 0; i < models.length; i++) ...[
              if (i > 0)
                Divider(height: 0.6, thickness: 0.6, color: palette.hairline),
              _modelRow(palette, models[i], total, cost),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _modelRow(
    AppPalette palette,
    UsageModelRow row,
    int total,
    UsageCost cost,
  ) {
    final share = total <= 0 ? 0.0 : row.usage.totalTokens / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.model,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.text, fontSize: 12.5),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                formatTokenCount(row.usage.totalTokens),
                style: TextStyle(
                  color: palette.text,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${row.providerLabel} · ${formatPercent(share)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.faint, fontSize: 10.5),
                ),
              ),
              if (cost.available)
                Text(
                  row.priced ? formatCost(row.costCny) : '未定价',
                  style: TextStyle(color: palette.faint, fontSize: 10.5),
                ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 3,
              color: palette.hairline,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: share.clamp(0.0, 1.0),
                child: Container(color: palette.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _sessionSection(AppPalette palette) {
    final sessions = _summary!.sessions;
    if (sessions.isEmpty) {
      return [
        const SizedBox(height: 30),
        Center(
          child: Text(
            '还没有会话',
            style: TextStyle(color: palette.muted, fontSize: 14),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text(
            '开始对话后，这里会显示每个会话的 token 用量',
            style: TextStyle(color: palette.faint, fontSize: 11.5),
          ),
        ),
      ];
    }
    final visible = sessions
        .where((session) => session.period(_period).totalTokens > 0)
        .toList(growable: false);
    final rows = visible.isEmpty ? sessions.take(8).toList() : visible.take(12).toList();
    return [
      const SectionHeader('最近会话', padding: EdgeInsets.fromLTRB(4, 20, 4, 8)),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(height: 0.6, thickness: 0.6, color: palette.hairline),
              _sessionRow(palette, rows[i]),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _sessionRow(AppPalette palette, UsageSessionRow session) {
    final usage = session.period(_period);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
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
                        session.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.text, fontSize: 12.5),
                      ),
                    ),
                    if (session.subagent) ...[
                      const SizedBox(width: 6),
                      _tag(palette, '子代理'),
                    ],
                    if (session.pending) ...[
                      const SizedBox(width: 6),
                      _tag(palette, '统计中'),
                    ],
                    if (session.warning != null) ...[
                      const SizedBox(width: 6),
                      _tag(palette, '统计失败'),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${session.modelLabel} · ${formatUsageTime(session.updatedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.faint, fontSize: 10.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                usage.isEmpty ? '—' : formatTokenCount(usage.totalTokens),
                style: TextStyle(
                  color: usage.isEmpty ? palette.faint : palette.text,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'tokens',
                style: TextStyle(color: palette.faint, fontSize: 9.5),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tag(AppPalette palette, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(color: palette.muted, fontSize: 9),
      ),
    );
  }

  Widget _notes(AppPalette palette) {
    final summary = _summary!;
    final scan = summary.scan;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '仅统计提供商上报的 token；无 usage 的会话或模型显示为 0。',
          style: TextStyle(color: palette.faint, fontSize: 10.5, height: 1.5),
        ),
        const SizedBox(height: 3),
        if (!summary.pricesConfigured)
          Text(
            '价格表尚未配置，暂不显示成本估算。',
            style: TextStyle(color: palette.faint, fontSize: 10.5, height: 1.5),
          )
        else
          Text(
            '成本按官方供应商刊例价估算，未含套餐折扣或赠送额度；DeepSeek 按谷价，高峰约翻倍；中转站与免费网关不计价。',
            style: TextStyle(color: palette.faint, fontSize: 10.5, height: 1.5),
          ),
        const SizedBox(height: 3),
        Text(
          scan.complete
              ? '已统计 ${scan.totalSessions} 个会话 · 更新于 ${formatUsageTime(summary.generatedAt)}'
              : '已统计 ${scan.scannedSessions}/${scan.totalSessions} 个会话，继续统计中',
          style: TextStyle(color: palette.faint, fontSize: 10.5, height: 1.5),
        ),
      ],
    );
  }
}
