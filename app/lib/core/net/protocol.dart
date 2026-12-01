import 'dart:convert';

class RpcException implements Exception {
  RpcException(
    this.code,
    this.message, {
    this.retryable = false,
    this.details,
  });

  final String code;
  final String message;
  final bool retryable;
  final Object? details;

  @override
  String toString() => '$code: $message';
}

String normalizeFingerprint(String value) {
  var text = value.trim().toUpperCase();
  if (text.startsWith('SHA256:')) text = text.substring(7);
  return text.replaceAll(':', '').replaceAll(' ', '');
}

String formatFingerprint(String value) {
  final normalized = normalizeFingerprint(value);
  final pairs = <String>[];
  for (var i = 0; i + 2 <= normalized.length; i += 2) {
    pairs.add(normalized.substring(i, i + 2));
  }
  return 'SHA256:${pairs.join(':')}';
}

String prettyJson(Object? value) {
  try {
    return const JsonEncoder.withIndent('  ').convert(value);
  } catch (_) {
    return value?.toString() ?? '';
  }
}
