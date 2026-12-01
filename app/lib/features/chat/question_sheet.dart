import 'package:flutter/material.dart';

import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Native presentation for DSH `ask_user_question`.
///
/// One request may contain several questions. Options are single-select by
/// default; `multiSelect` questions allow several labels. A free-text field is
/// always available, and submitting an empty question is an explicit skip.
class QuestionSheet extends StatefulWidget {
  const QuestionSheet({
    super.key,
    required this.request,
    required this.onAnswer,
    required this.onCancel,
  });

  final Map<String, dynamic> request;
  final Future<bool> Function(List<Map<String, dynamic>> answers) onAnswer;
  final Future<void> Function() onCancel;

  @override
  State<QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends State<QuestionSheet> {
  final Map<String, Set<String>> _selected = {};
  final Map<String, TextEditingController> _custom = {};
  bool _busy = false;
  String? _error;

  List<Map<String, dynamic>> get _questions {
    final raw = widget.request['questions'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  @override
  void initState() {
    super.initState();
    for (final question in _questions) {
      final id = question['id']?.toString() ?? '';
      _selected[id] = <String>{};
      _custom[id] = TextEditingController();
    }
  }

  @override
  void dispose() {
    for (final controller in _custom.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final answers = <Map<String, dynamic>>[];
    for (final question in _questions) {
      final id = question['id']?.toString() ?? '';
      final custom = _custom[id]?.text.trim() ?? '';
      answers.add({
        'id': id,
        'selected': (_selected[id] ?? const <String>{}).toList(),
        if (custom.isNotEmpty) 'custom': custom,
      });
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final accepted = await widget.onAnswer(answers);
      if (!mounted) return;
      if (accepted) {
        Navigator.of(context).pop();
      } else {
        setState(() => _busy = false);
      }
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '提交失败：$exception';
      });
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onCancel();
      if (mounted) Navigator.of(context).pop();
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '取消失败：$exception';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final questions = _questions;
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.82,
        child: Column(
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 18, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.request['intent'] == 'plan-review'
                          ? '计划确认'
                          : 'Agent 需要你的回答',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (widget.request['wait'] == 'timed')
                    Text(
                      '有时限',
                      style: TextStyle(color: palette.faint, fontSize: 11),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                children: [
                  for (var index = 0; index < questions.length; index++)
                    _questionCard(
                      palette,
                      questions[index],
                      index,
                      questions.length,
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error!,
                        style: TextStyle(color: palette.danger, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _cancel,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: palette.hairline),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: Text(
                        '取消',
                        style: TextStyle(color: palette.muted),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onInverse,
                              ),
                            )
                          : const Text('提交回答'),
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

  Widget _questionCard(
    AppPalette palette,
    Map<String, dynamic> question,
    int index,
    int total,
  ) {
    final id = question['id']?.toString() ?? '';
    final options = (question['options'] as List?)
            ?.whereType<Map>()
            .map((item) => item.cast<String, dynamic>())
            .toList() ??
        const <Map<String, dynamic>>[];
    final multi = question['multiSelect'] == true;
    final header = question['header']?.toString() ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (header.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(
                header,
                style: TextStyle(color: palette.faint, fontSize: 11),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (total > 1)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    '${index + 1}.',
                    style: TextStyle(
                      color: palette.faint,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Expanded(
                child: Text(
                  question['question']?.toString() ?? '',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    height: 1.4,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          if (options.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final option in options)
              _optionRow(palette, id, option, multi: multi),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _custom[id],
            minLines: 1,
            maxLines: 3,
            style: TextStyle(color: palette.text, fontSize: 13),
            decoration: InputDecoration(
              hintText: options.isEmpty ? '输入回答（可留空跳过）' : '其他回答（可选）',
              hintStyle: TextStyle(color: palette.faint, fontSize: 12),
              filled: true,
              fillColor: palette.surfaceMuted,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: palette.hairline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: palette.hairline),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: palette.text),
              ),
            ),
          ),
          if (multi)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '可多选',
                style: TextStyle(color: palette.faint, fontSize: 10),
              ),
            ),
        ],
      ),
    );
  }

  Widget _optionRow(
    AppPalette palette,
    String questionId,
    Map<String, dynamic> option, {
    required bool multi,
  }) {
    final label = option['label']?.toString() ?? '';
    final description = option['description']?.toString() ?? '';
    final selected = _selected[questionId]?.contains(label) == true;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        setState(() {
          final set = _selected.putIfAbsent(questionId, () => <String>{});
          if (multi) {
            if (!set.add(label)) set.remove(label);
          } else {
            set
              ..clear()
              ..add(label);
          }
        });
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              multi
                  ? selected
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded
                  : selected
                  ? Icons.check_circle_rounded
                  : Icons.circle_outlined,
              size: 20,
              color: selected ? palette.text : palette.faint,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 14,
                      height: 1.35,
                    ),
                  ),
                  if (description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        description,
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
          ],
        ),
      ),
    );
  }
}
