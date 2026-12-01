import '../../app_controller.dart';

/// True for a workspace document the native preview WebView can render.
///
/// Keep this in sync with HtmlPreviewActivity's MIME/extension handling; the
/// activity also rejects paths outside the session workspace.
bool isHtmlPreviewPath(String path) {
  final clean = path.split('?').first.split('#').first.toLowerCase();
  return clean.endsWith('.html') ||
      clean.endsWith('.htm') ||
      clean.endsWith('.xhtml');
}

/// Resolve [path] against the session workspace and launch the native preview.
///
/// Returns `null` when the activity was launched, otherwise a user-facing
/// error. The gateway's `file.stat` supplies both `absolutePath` and the
/// session `workspaceRoot`, so the native side never has to guess the root.
Future<String?> openWorkspaceHtmlPreview({
  required AppController controller,
  required String sessionId,
  required String path,
  required String title,
}) async {
  try {
    final stat = await controller.client.statFile(sessionId, path);
    final root = (stat['workspaceRoot'] as String?)?.trim() ?? '';
    if (root.isEmpty) return '无法解析会话工作区';
    final relative = workspaceRelativePath(
      root: root,
      absolutePath: (stat['absolutePath'] as String?)?.trim(),
      requestedPath: path,
    );
    if (relative == null) return '文件不在当前工作区内';
    await controller.runtime.openHtmlPreview(
      root: root,
      path: relative,
      title: title,
    );
    return null;
  } catch (exception) {
    return _message(exception);
  }
}

/// Normalize one file link into a workspace-relative path.
///
/// Relative links are used as-is (after `./` cleanup). Absolute links are
/// accepted only when they resolve below [root]. The native activity repeats
/// the canonical containment check, so this is a UX pre-check, not the
/// security boundary.
String? workspaceRelativePath({
  required String root,
  String? absolutePath,
  required String requestedPath,
}) {
  var requested = requestedPath.trim();
  if (requested.isEmpty) return null;
  requested = requested.replaceAll('\\', '/');
  if (requested.startsWith('./')) {
    requested = requested.substring(2);
  }
  final absolute = absolutePath?.trim().replaceAll('\\', '/') ?? '';
  final rootPath = _trimTrailingSlash(root.replaceAll('\\', '/'));
  final looksAbsolute =
      requested.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(requested);
  if (!looksAbsolute) {
    final segments = requested.split('/').where((item) => item.isNotEmpty);
    if (segments.any((item) => item == '..' || item == '.')) return null;
    return requested;
  }
  final absoluteFile = absolute.isNotEmpty
      ? absolute
      : requested;
  final rootPrefix = '$rootPath/';
  if (absoluteFile == rootPath || !absoluteFile.startsWith(rootPrefix)) {
    return null;
  }
  final relative = absoluteFile.substring(rootPrefix.length);
  final segments = relative.split('/').where((item) => item.isNotEmpty);
  if (segments.any((item) => item == '..' || item == '.')) return null;
  return relative;
}

String _trimTrailingSlash(String value) {
  var result = value;
  while (result.length > 1 && result.endsWith('/')) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

String _message(Object exception) {
  final text = exception.toString();
  return text.isEmpty ? '网页预览失败' : text;
}
