class QrPayload {
  const QrPayload({
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.code,
    this.alternates = const [],
  });

  final String host;
  final int port;
  final String fingerprint;
  final String code;

  /// Additional addresses for the same computer (overlay, other interface).
  final List<String> alternates;

  /// Primary address first, then alternates, de-duplicated.
  List<String> get hosts => [host, ...alternates.where((item) => item != host)];

  static QrPayload? parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'dsh-mobile' || uri.host != 'pair') {
      return null;
    }
    final host = uri.queryParameters['host'];
    final port = int.tryParse(uri.queryParameters['port'] ?? '');
    final fingerprint = uri.queryParameters['fp'];
    final code = uri.queryParameters['code'] ?? '';
    if (host == null || host.isEmpty || port == null || fingerprint == null) {
      return null;
    }
    final alternates = (uri.queryParameters['alt'] ?? '')
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty && item != host)
        .toList();
    return QrPayload(
      host: host,
      port: port,
      fingerprint: fingerprint,
      code: code,
      alternates: alternates,
    );
  }
}
