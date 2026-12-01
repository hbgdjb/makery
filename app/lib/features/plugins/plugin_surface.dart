import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/plugins/plugin_models.dart';

/// Build the authenticated 内核 Web URL for one plugin surface.
///
/// Activation travels in the fragment, not the query: the launch-token auth
/// flow answers `303 Location: ./`, which drops query parameters. The fragment
/// is preserved by browsers and read by the gateway's client-side bridge.
Uri buildPluginSurfaceUrl(
  String webUrl, {
  required PluginPlacement placement,
  required String target,
  String? sessionId,
  String? plugin,
}) {
  final base = Uri.parse(webUrl);
  final query = Uri(
    queryParameters: <String, String>{
      'dshMobile': '1',
      'v': '1',
      'kind': placement.surfaceKind,
      'id': target,
      if (sessionId != null && sessionId.isNotEmpty) 'session': sessionId,
      if (plugin != null && plugin.isNotEmpty) 'plugin': plugin,
    },
  ).query;
  return base.replace(fragment: query);
}

/// Whether this surface has a usable native entry at the current width.
///
/// The DSH right sidebar protects a 400dp center column; a 360dp phone cannot
/// keep it open. Keep right-sidebar entries off phone layouts instead of
/// opening a surface that immediately closes.
bool pluginSurfaceSupported(PluginContribution contribution, double width) {
  if (contribution.placement != PluginPlacement.rightTab) return true;
  final minWidth = contribution.minWidth;
  return width >= (minWidth == null || minWidth < 600 ? 900 : minWidth);
}

IconData pluginIcon(String name) {
  switch (name) {
    case 'dashboard':
      return Icons.dashboard_outlined;
    case 'terminal':
      return Icons.terminal_rounded;
    case 'description':
      return Icons.description_outlined;
    case 'insights':
      return Icons.insights_outlined;
    case 'folder':
      return Icons.folder_outlined;
    case 'chat':
      return Icons.chat_bubble_outline_rounded;
    case 'list':
      return Icons.list_alt_rounded;
    case 'play':
      return Icons.play_arrow_rounded;
    case 'settings':
      return Icons.tune_rounded;
    default:
      return Icons.extension_outlined;
  }
}

/// Open one contribution in the native plugin surface.
Future<void> openPluginSurface(
  BuildContext context,
  AppController controller,
  PluginContribution contribution, {
  String? sessionId,
}) async {
  final connect = await controller.runtime.readConnect();
  if (!context.mounted) return;
  final webUrl = connect?.webUrl;
  if (webUrl == null || webUrl.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('本机 Agent 尚未就绪，请稍后重试')),
    );
    return;
  }
  if (contribution.isSessionBound &&
      (sessionId == null || sessionId.isEmpty)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('请在会话中打开这个插件页面')),
    );
    return;
  }
  final url = buildPluginSurfaceUrl(
    webUrl,
    placement: contribution.placement,
    target: contribution.target,
    sessionId: sessionId,
    plugin: contribution.plugin,
  );
  try {
    await controller.runtime.openPluginSurface(
      url: url.toString(),
      title: contribution.title,
    );
  } catch (exception) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('无法打开插件页面：$exception')),
    );
  }
}
