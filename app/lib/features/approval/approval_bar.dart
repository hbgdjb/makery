import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../ui/theme.dart';

class ApprovalBar extends StatefulWidget {
  const ApprovalBar({
    super.key,
    required this.approval,
    required this.onDecision,
    required this.onDismiss,
    this.pendingCount = 1,
  });

  final ApprovalRequest approval;
  final Future<void> Function(String outcome) onDecision;
  final VoidCallback onDismiss;

  /// Total queued approvals including the one being shown.
  final int pendingCount;

  @override
  State<ApprovalBar> createState() => _ApprovalBarState();
}

class _ApprovalBarState extends State<ApprovalBar> {
  Timer? _timer;
  int _left = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final left =
        ((widget.approval.expiresAt - DateTime.now().millisecondsSinceEpoch) /
                1000)
            .ceil();
    if (!mounted) return;
    setState(() => _left = left < 0 ? 0 : left);
  }

  Future<void> _decide(String outcome) async {
    if (_busy) return;
    setState(() => _busy = true);
    _timer?.cancel();
    await widget.onDecision(outcome);
    if (mounted) setState(() => _busy = false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final approval = widget.approval;
    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: palette.shadow,
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: palette.warning.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.gpp_maybe_outlined,
                    color: palette.warning,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '电脑端请求审批',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.pendingCount > 1)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      '还有 ${widget.pendingCount - 1} 个',
                      style: TextStyle(color: palette.muted, fontSize: 11),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: palette.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${_left}s',
                    style: TextStyle(
                      color: palette.warning,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onDismiss,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: palette.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              approval.toolName,
              style: TextStyle(
                color: palette.text,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (approval.reason != null && approval.reason!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                approval.reason!,
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ],
            if (approval.argsPreview != null &&
                approval.argsPreview!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 90),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    approval.argsPreview!,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 11,
                      fontFamily: AppFonts.mono,
                      fontFamilyFallback: AppFonts.monoFallback,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: Material(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(21),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(21),
                        onTap: _busy ? null : () => _decide('rejected'),
                        child: Center(
                          child: Text(
                            '拒绝',
                            style: TextStyle(
                              color: palette.text,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: Material(
                      color: palette.inverse,
                      borderRadius: BorderRadius.circular(21),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(21),
                        onTap: _busy ? null : () => _decide('allowed-once'),
                        child: Center(
                          child: Text(
                            '允许一次',
                            style: TextStyle(
                              color: palette.onInverse,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
