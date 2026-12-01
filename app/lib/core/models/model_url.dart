/// Normalize a model provider Base URL shared by discovery and saving.
///
/// The value stored in DSH is a base, not a request endpoint: trailing
/// slashes and common endpoint suffixes are removed so `/models` or
/// `/chat/completions` is not appended twice.
String normalizeModelBaseUrl(String input) {
  var value = input.trim();
  if (value.isEmpty) return '';
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw const FormatException('Base URL 必须是 http/https 地址');
  }
  if (uri.hasQuery || uri.hasFragment) {
    throw const FormatException('Base URL 不能包含 query 或 fragment');
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  for (final suffix in const [
    '/chat/completions',
    '/completions',
    '/v1/messages',
    '/messages',
    '/models',
  ]) {
    if (path.endsWith(suffix)) {
      path = path.substring(0, path.length - suffix.length);
      while (path.endsWith('/')) {
        path = path.substring(0, path.length - 1);
      }
      break;
    }
  }
  final normalized = Uri(
    scheme: uri.scheme.toLowerCase(),
    host: uri.host.toLowerCase(),
    port: uri.hasPort && !_isDefaultPort(uri.scheme, uri.port)
        ? uri.port
        : null,
    path: path,
  );
  return normalized.toString();
}

bool _isDefaultPort(String scheme, int port) {
  return (scheme == 'http' && port == 80) || (scheme == 'https' && port == 443);
}

/// Host used for endpoint-change detection and local-endpoint exemptions.
String modelBaseHost(String input) {
  final uri = Uri.tryParse(input.trim());
  return (uri?.host ?? '').toLowerCase();
}

/// Phone-local or LAN endpoints normally do not need an API key.
///
/// Keep this aligned with Kotlin's `ModelEndpoints.isLocalHost`.
bool isLocalModelHost(String rawHost) {
  final host = rawHost.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  if (host.isEmpty) return false;
  if (host == 'localhost' || host == '10.0.2.2' || host.endsWith('.local')) {
    return true;
  }
  final parts = host.split('.');
  if (parts.length == 4) {
    final numbers = parts.map(int.tryParse).toList();
    if (numbers.every((value) => value != null)) {
      final a = numbers[0]!;
      final b = numbers[1]!;
      if (a == 127 || a == 10) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 169 && b == 254) return true;
    }
  }
  if (host.contains(':')) {
    return host == '::1' ||
        host.startsWith('fe80:') ||
        host.startsWith('fc') ||
        host.startsWith('fd');
  }
  return false;
}

bool isDeepSeekBaseUrl(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  return host == 'api.deepseek.com' || host.endsWith('.deepseek.com');
}
