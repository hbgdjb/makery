import 'dart:io';

import 'package:crypto/crypto.dart';

import 'protocol.dart';

/// Returns an HttpClient that accepts the DSH self-signed certificate only when
/// its DER SHA-256 matches the fingerprint pinned during pairing.
HttpClient pinnedHttpClient(
  String fingerprint, {
  Duration connectionTimeout = const Duration(seconds: 10),
}) {
  final expected = normalizeFingerprint(fingerprint);
  final client = HttpClient();
  client.connectionTimeout = connectionTimeout;
  client.badCertificateCallback = (cert, host, port) {
    final actual = sha256.convert(cert.der).toString().toUpperCase();
    return actual == expected;
  };
  return client;
}
