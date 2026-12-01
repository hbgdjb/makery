import 'package:flutter/material.dart';

import '../../ui/theme.dart';

/// Native cards for the three study-mode tools. The payload is the JSON text the
/// tool returned in `tool/result`, so the cards survive replay and reconnect.
class StudyReportCard extends StatelessWidget {
  const StudyReportCard({super.key, required this.payload});

  final Map<String, dynamic> payload;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final items = _maps(payload['items']);
    final sections = _maps(payload['sections']);
    final dimensions = _maps(payload['dimensions']);
    final strengths = _strings(payload['strengths']);
    final itemEarned = items.fold<double>(0, (sum, item) => sum + _number(item, 'score'));
    final itemMax = items.fold<double>(0, (sum, item) => sum + _number(item, 'max'));
    final sectionEarned = sections.fold<double>(0, (sum, item) => sum + _number(item, 'score'));
    final sectionMax = sections.fold<double>(0, (sum, item) => sum + _number(item, 'max'));
    final earned = items.isNotEmpty
        ? itemEarned
        : sections.isNotEmpty
        ? sectionEarned
        : _number(payload, 'total');
    final max = items.isNotEmpty
        ? itemMax
        : sections.isNotEmpty
        ? sectionMax
        : _number(payload, 'max');
    final progress = max > 0 ? (earned / max).clamp(0.0, 1.0) : 0.0;
    final grade = _string(payload, 'grade');
    final elapsed = _number(payload, 'elapsed');
    final limit = _number(payload, 'limit');

    return _Card(
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.school_outlined, size: 19, color: palette.text),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '评分报告',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (grade.isNotEmpty) _Pill(palette: palette, text: grade),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _compact(earned),
                style: TextStyle(
                  color: palette.text,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 3),
                child: Text(
                  '/ ${_compact(max)} 分',
                  style: TextStyle(color: palette.muted, fontSize: 13),
                ),
              ),
              const Spacer(),
              if (limit > 0)
                Text(
                  '用时 ${_compact(elapsed)} / ${_compact(limit)} 分钟',
                  style: TextStyle(color: palette.muted, fontSize: 11.5),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              color: palette.text,
              backgroundColor: palette.hairline,
            ),
          ),
          if (sections.isNotEmpty) ...[
            const SizedBox(height: 18),
            _SectionTitle(palette: palette, text: '题型'),
            const SizedBox(height: 8),
            for (final section in sections)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        _string(section, 'name'),
                        style: TextStyle(color: palette.text, fontSize: 13),
                      ),
                    ),
                    if (_string(section, 'range').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Text(
                          _string(section, 'range'),
                          style: TextStyle(color: palette.faint, fontSize: 11),
                        ),
                      ),
                    Text(
                      '${_compact(_number(section, 'score'))} / ${_compact(_number(section, 'max'))}',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (_string(section, 'note').isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          _string(section, 'note'),
                          style: TextStyle(color: palette.muted, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
          if (items.isNotEmpty) ...[
            const SizedBox(height: 16),
            _SectionTitle(palette: palette, text: '失分题'),
            const SizedBox(height: 8),
            for (final item in items) _StudyItemCard(palette: palette, item: item),
          ],
          if (dimensions.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SectionTitle(palette: palette, text: '水平维度'),
            const SizedBox(height: 8),
            for (final dimension in dimensions)
              _DimensionRow(palette: palette, item: dimension),
          ],
          if (strengths.isNotEmpty) ...[
            const SizedBox(height: 14),
            _SectionTitle(palette: palette, text: '值得认可'),
            const SizedBox(height: 8),
            for (var i = 0; i < strengths.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${i + 1}.',
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        strengths[i],
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 12.5,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (_string(payload, 'next').isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '下一步',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _string(payload, 'next'),
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 12.5,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class StudyQuestionCard extends StatelessWidget {
  const StudyQuestionCard({
    super.key,
    required this.question,
    required this.active,
  });

  final Map<String, dynamic> question;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ref = _string(question, 'ref');
    final hint = _string(question, 'hint');
    return _Card(
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.help_outline_rounded, size: 18, color: palette.text),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  active ? '待作答' : '学习问题',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (ref.isNotEmpty)
                Text(
                  ref,
                  style: TextStyle(color: palette.muted, fontSize: 11.5),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _string(question, 'prompt'),
            style: TextStyle(color: palette.text, fontSize: 14, height: 1.6),
          ),
          if (hint.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '提示',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hint,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class StudyVerdictCard extends StatelessWidget {
  const StudyVerdictCard({super.key, required this.verdict});

  final Map<String, dynamic> verdict;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final correct = verdict['correct'] == true;
    final gap = _string(verdict, 'gap');
    final feedback = _string(verdict, 'feedback');
    final attempts = _number(verdict, 'attempts');
    return _Card(
      palette: palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                correct
                    ? Icons.check_circle_outline_rounded
                    : Icons.pending_outlined,
                size: 18,
                color: palette.text,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  correct ? '判定 · 通过' : '判定 · 还差一步',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (attempts > 0)
                Text(
                  '第 ${attempts.toInt() + 1} 次尝试',
                  style: TextStyle(color: palette.muted, fontSize: 11),
                ),
            ],
          ),
          if (gap.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              gap,
              style: TextStyle(color: palette.text, fontSize: 12.5, height: 1.55),
            ),
          ],
          if (feedback.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              feedback,
              style: TextStyle(color: palette.muted, fontSize: 12.5, height: 1.55),
            ),
          ],
        ],
      ),
    );
  }
}

class StudyErrorCard extends StatelessWidget {
  const StudyErrorCard({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _Card(
      palette: palette,
      child: Text(
        message,
        style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.palette, required this.child});

  final AppPalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.palette, required this.text});

  final AppPalette palette;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: palette.inverse,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: palette.onInverse,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.palette, required this.text});

  final AppPalette palette;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: palette.muted,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.3,
      ),
    );
  }
}

class _StudyItemCard extends StatelessWidget {
  const _StudyItemCard({required this.palette, required this.item});

  final AppPalette palette;
  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final q = _string(item, 'q');
    final verdict = _string(item, 'verdict');
    final mechanism = _string(item, 'mechanism');
    final evidence = _string(item, 'evidence');
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: palette.bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                Text(
                  q.isEmpty ? '题' : q,
                  style: TextStyle(color: palette.muted, fontSize: 10),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_compact(_number(item, 'score'))}/${_compact(_number(item, 'max'))}',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (verdict.isNotEmpty)
                  Text(
                    verdict,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                if (mechanism.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    mechanism,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 12,
                      height: 1.55,
                    ),
                  ),
                ],
                if (evidence.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    evidence,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 11.5,
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DimensionRow extends StatelessWidget {
  const _DimensionRow({required this.palette, required this.item});

  final AppPalette palette;
  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final max = _number(item, 'max');
    final score = _number(item, 'score');
    final value = max > 0 ? (score / max).clamp(0.0, 1.0) : 0.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _string(item, 'name'),
                  style: TextStyle(color: palette.text, fontSize: 12.5),
                ),
              ),
              Text(
                '${_compact(score)} / ${_compact(max)}',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 4,
              color: palette.text,
              backgroundColor: palette.hairline,
            ),
          ),
          if (_string(item, 'note').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              _string(item, 'note'),
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

double _number(Map<String, dynamic> map, String key, [double fallback = 0]) {
  final value = map[key];
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

String _string(Map<String, dynamic> map, String key) {
  final value = map[key];
  return value is String ? value : '';
}

String _compact(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(1);
}

List<Map<String, dynamic>> _maps(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();
}

List<String> _strings(Object? value) {
  if (value is! List) return const [];
  return value.whereType<String>().toList();
}
