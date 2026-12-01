/// Pending-prompt bookkeeping for messages that have left the composer but
/// have not yet appeared in the server transcript.
///
/// A prompt is identified by the client-minted requestId. The DSH Host stores
/// that id as `source.rpcId` on the accepted user message, so confirmation can
/// be matched exactly instead of by text. Text matching survives only as a
/// fallback for older gateways, and only when the text is unambiguous.
library;

enum PromptDelivery { steer, queue }

enum PendingPromptStatus { sending, accepted, queued, sent, failed, unknown }

class PendingPrompt {
  const PendingPrompt({
    required this.requestId,
    required this.text,
    required this.delivery,
    required this.status,
    required this.createdAt,
    this.receiptId,
    this.attachments = const [],
    this.fallback = false,
    this.error,
  });

  final String requestId;
  final String text;
  final String? receiptId;
  final List<Map<String, String>> attachments;
  final PromptDelivery delivery;
  final PendingPromptStatus status;
  final DateTime createdAt;

  /// True when the gateway asked for steer but the upstream fell back to queue.
  final bool fallback;
  final String? error;

  bool get canRetry =>
      status == PendingPromptStatus.failed ||
      status == PendingPromptStatus.unknown;

  String get displayText => text.trim().isEmpty ? '（附件）' : text;

  String get statusLabel {
    switch (status) {
      case PendingPromptStatus.sending:
        return '发送中…';
      case PendingPromptStatus.accepted:
        return '已插入，等待下一步生效';
      case PendingPromptStatus.queued:
        return fallback ? '插话不可用，已改为排队，当前任务结束后执行' : '已排队，当前任务结束后执行';
      case PendingPromptStatus.sent:
        return '已发送，等待开始';
      case PendingPromptStatus.failed:
        return '发送失败，可重试';
      case PendingPromptStatus.unknown:
        return '投递状态未知，重试不会重复投递';
    }
  }

  PendingPrompt copyWith({
    String? text,
    String? receiptId,
    List<Map<String, String>>? attachments,
    PromptDelivery? delivery,
    PendingPromptStatus? status,
    DateTime? createdAt,
    bool? fallback,
    String? error,
    bool clearReceipt = false,
    bool clearAttachments = false,
    bool clearError = false,
  }) {
    return PendingPrompt(
      requestId: requestId,
      text: text ?? this.text,
      receiptId: clearReceipt ? null : (receiptId ?? this.receiptId),
      attachments: clearAttachments
          ? const []
          : (attachments ?? this.attachments),
      delivery: delivery ?? this.delivery,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      fallback: fallback ?? this.fallback,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Resolve the pending prompt confirmed by a server user message.
///
/// A requestId match is authoritative. Without one (older gateway), the text
/// is used only when exactly one pending prompt has that text; duplicate texts
/// therefore stay pending instead of confirming the wrong bubble.
PendingPrompt? matchPendingPrompt(
  Iterable<PendingPrompt> pending, {
  String? requestId,
  required String text,
}) {
  if (requestId != null && requestId.isNotEmpty) {
    for (final item in pending) {
      if (item.requestId == requestId) return item;
    }
    return null;
  }
  final sameText = pending.where((item) => item.text == text).toList();
  return sameText.length == 1 ? sameText.single : null;
}
