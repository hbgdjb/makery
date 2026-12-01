import 'package:flutter/services.dart';

class Notifications {
  static const MethodChannel _channel = MethodChannel('dsh_mobile/notifications');

  static Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {
    try {
      await _channel.invokeMethod('show', {
        'id': id,
        'title': title,
        'body': body,
      });
    } catch (_) {
      // Notifications are best-effort; connection remains usable.
    }
  }

  static Future<void> cancel(int id) async {
    try {
      await _channel.invokeMethod('cancel', {'id': id});
    } catch (_) {
      // ignore
    }
  }
}
