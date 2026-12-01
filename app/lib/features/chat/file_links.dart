/// Resolve a Markdown destination to a workspace file path.
///
/// DSH emits three shapes: `dsh-resource://file/session/<sid>/<path>`,
/// `sandbox:/path` / `file:///path`, and plain (possibly relative) paths.
/// HTTP(S) and other schemes are not files and stay untouched.
String? linkedFilePath(String? href) {
  var value = href?.trim() ?? '';
  if (value.isEmpty) return null;
  value = stripLineSuffix(value);
  if (value.startsWith('dsh-resource://file/')) {
    final rest = value.substring('dsh-resource://file/'.length);
    final parts = rest.split('/');
    if (parts.length < 3 || parts.first != 'session') return null;
    final decoded = parts.sublist(2).map((segment) {
      try {
        return Uri.decodeComponent(segment);
      } catch (_) {
        return segment;
      }
    }).join('/');
    return stripLineSuffix(decoded);
  }
  if (value.startsWith('sandbox:')) {
    value = value.substring('sandbox:'.length);
  } else if (value.startsWith('file:')) {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.path.isEmpty) return null;
    value = uri.path;
  } else if (RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:').hasMatch(value)) {
    return null;
  }
  try {
    value = Uri.decodeFull(value);
  } catch (_) {}
  if (value.isEmpty) return null;
  final looksLikeFile = value.contains('/') ||
      value.contains('\\') ||
      RegExp(r'\.[A-Za-z0-9]{1,10}$').hasMatch(value);
  return looksLikeFile ? value : null;
}

String stripLineSuffix(String path) {
  var value = path.replaceFirst(RegExp(r'#L\d+(?:-L\d+)?$'), '');
  if (!RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value)) {
    value = value.replaceFirst(RegExp(r':\d+(?:-\d+)?$'), '');
  }
  return value;
}
