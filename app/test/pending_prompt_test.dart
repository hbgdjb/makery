import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/features/chat/pending_prompt.dart';

void main() {
  PendingPrompt prompt(
    String requestId, {
    String text = 'hello',
    PromptDelivery delivery = PromptDelivery.steer,
    PendingPromptStatus status = PendingPromptStatus.accepted,
  }) {
    return PendingPrompt(
      requestId: requestId,
      text: text,
      delivery: delivery,
      status: status,
      createdAt: DateTime(2026, 11, 18),
    );
  }

  test('requestId confirms the exact pending prompt for duplicate texts', () {
    final pending = [prompt('req-1'), prompt('req-2')];
    final matched = matchPendingPrompt(
      pending,
      requestId: 'req-2',
      text: 'hello',
    );
    expect(matched?.requestId, 'req-2');
  });

  test('unknown requestId never falls back to a same-text match', () {
    final pending = [prompt('req-1')];
    expect(
      matchPendingPrompt(pending, requestId: 'server-made-up', text: 'hello'),
      isNull,
    );
  });

  test('text fallback works only when exactly one pending prompt matches', () {
    expect(
      matchPendingPrompt([prompt('req-1')], text: 'hello')?.requestId,
      'req-1',
    );
    expect(
      matchPendingPrompt([prompt('req-1'), prompt('req-2')], text: 'hello'),
      isNull,
      reason: 'duplicate texts must stay pending instead of confirming the wrong one',
    );
  });

  test('status labels describe the actual delivery semantics', () {
    expect(
      prompt('req-1', status: PendingPromptStatus.sending).statusLabel,
      contains('发送中'),
    );
    expect(
      prompt('req-1', status: PendingPromptStatus.accepted).statusLabel,
      contains('已插入'),
    );
    expect(
      prompt(
        'req-1',
        delivery: PromptDelivery.queue,
        status: PendingPromptStatus.queued,
      ).statusLabel,
      contains('已排队'),
    );
    expect(
      prompt(
        'req-1',
        delivery: PromptDelivery.queue,
        status: PendingPromptStatus.sent,
      ).statusLabel,
      contains('已发送'),
    );
    expect(
      prompt(
        'req-1',
        delivery: PromptDelivery.queue,
        status: PendingPromptStatus.queued,
      ).copyWith(fallback: true).statusLabel,
      contains('改为排队'),
    );
  });

  test('retry copy keeps the receipt, clears the error, and can switch mode', () {
    final failed = prompt(
      'req-1',
      status: PendingPromptStatus.failed,
    ).copyWith(receiptId: 'receipt-1', error: 'timeout');
    final retry = failed.copyWith(
      delivery: PromptDelivery.queue,
      status: PendingPromptStatus.sending,
      clearError: true,
      fallback: false,
    );
    expect(retry.requestId, 'req-1');
    expect(retry.receiptId, 'receipt-1');
    expect(retry.error, isNull);
    expect(retry.delivery, PromptDelivery.queue);
    expect(retry.canRetry, isFalse);
    expect(retry.displayText, 'hello');
  });

  test('attachment-only pending prompts show a placeholder', () {
    expect(prompt('req-1', text: '   ').displayText, '（附件）');
  });
}
