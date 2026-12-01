import 'package:flutter/material.dart';

import '../../app_controller.dart';

/// Opens the local 内核 Web UI in the in-app WebView (plugin config fallback).
Future<void> openDshWeb(BuildContext context, AppController controller) async {
  final connect = await controller.runtime.readConnect();
  if (!context.mounted) return;
  final url = connect?.webUrl;
  if (url == null || url.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('本机 Agent 设置尚未就绪，请稍后重试')));
    return;
  }
  try {
    await controller.runtime.openUrl(url);
  } catch (exception) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('无法打开内核设置：$exception')));
  }
}
