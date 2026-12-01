import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/core/models.dart';
import 'package:dsh_mobile/core/models/model_url.dart';
import 'package:dsh_mobile/core/net/host_address.dart';
import 'package:dsh_mobile/core/net/protocol.dart';
import 'package:dsh_mobile/features/connect/qr_payload.dart';
import 'package:dsh_mobile/ui/theme.dart';
import 'package:dsh_mobile/ui/widgets.dart';

void main() {
  test('normalizes and formats certificate fingerprints', () {
    const raw = 'SHA256:05:1C:a3:4c';
    expect(normalizeFingerprint(raw), '051CA34C');
    expect(formatFingerprint('051ca34c'), 'SHA256:05:1C:A3:4C');
  });

  test('parses a pairing QR payload', () {
    final payload = QrPayload.parse(
      'dsh-mobile://pair?host=192.168.1.5&port=9450&fp=SHA256%3A05%3A1C&code=123456&v=1',
    );
    expect(payload, isNotNull);
    expect(payload!.host, '192.168.1.5');
    expect(payload.port, 9450);
    expect(payload.fingerprint, 'SHA256:05:1C');
    expect(payload.code, '123456');
    expect(payload.alternates, isEmpty);
  });

  test('parses alternate addresses from a pairing QR payload', () {
    final payload = QrPayload.parse(
      'dsh-mobile://pair?host=192.168.1.5&port=9450&fp=SHA256%3A05%3A1C&code=123456'
      '&alt=100.64.0.2%2Cfd7a%3A115c%3Aa1e0%3A%3A1%2C192.168.1.5&v=1',
    );
    expect(payload, isNotNull);
    expect(payload!.alternates, ['100.64.0.2', 'fd7a:115c:a1e0::1']);
    expect(payload.hosts, ['192.168.1.5', '100.64.0.2', 'fd7a:115c:a1e0::1']);
  });

  test('rejects unrelated QR payloads', () {
    expect(QrPayload.parse('https://example.com'), isNull);
    expect(QrPayload.parse('dsh-mobile://other?host=x'), isNull);
  });

  test('migrates a legacy single-address device', () {
    final device = SavedDevice.fromJson({
      'host': '192.168.1.5',
      'port': 9450,
      'fingerprint': 'SHA256:AA',
      'deviceId': 'dev_1',
      'token': 'secret',
      'label': 'Phone',
    });
    expect(device.hosts, ['192.168.1.5']);
    expect(device.host, '192.168.1.5');
    expect(device.lastHost, '192.168.1.5');
    expect(device.addresses, ['192.168.1.5']);
  });

  test(
    'prefers the last successful address and falls back through the rest',
    () {
      final device = SavedDevice(
        host: '192.168.1.5',
        port: 9450,
        fingerprint: 'SHA256:AA',
        deviceId: 'dev_1',
        token: 'secret',
        label: 'Phone',
        hosts: ['100.64.0.2'],
        lastHost: '100.64.0.2',
      );
      expect(device.host, '100.64.0.2');
      expect(device.addresses, ['100.64.0.2', '192.168.1.5']);

      final switched = device.withHost('192.168.1.5');
      expect(switched.host, '192.168.1.5');
      expect(switched.lastHost, '192.168.1.5');
      expect(switched.hosts, ['192.168.1.5', '100.64.0.2']);
      expect(switched.addresses, ['192.168.1.5', '100.64.0.2']);

      final restored = SavedDevice.fromJson(switched.toJson());
      expect(restored.hosts, switched.hosts);
      expect(restored.lastHost, switched.lastHost);
      expect(restored.port, 9450);
    },
  );

  test('normalizes model base URLs consistently', () {
    expect(
      normalizeModelBaseUrl(' https://api.deepseek.com/v1/ '),
      'https://api.deepseek.com/v1',
    );
    expect(
      normalizeModelBaseUrl('https://api.deepseek.com/v1/chat/completions'),
      'https://api.deepseek.com/v1',
    );
    expect(
      normalizeModelBaseUrl('https://api.openai.com/v1/models'),
      'https://api.openai.com/v1',
    );
    expect(
      normalizeModelBaseUrl('https://api.anthropic.com/v1/messages'),
      'https://api.anthropic.com',
    );
    expect(
      normalizeModelBaseUrl('http://192.168.1.20:11434/v1/'),
      'http://192.168.1.20:11434/v1',
    );
    expect(() => normalizeModelBaseUrl('ftp://example.com/v1'), throwsFormatException);
    expect(
      () => normalizeModelBaseUrl('https://example.com/v1?x=1'),
      throwsFormatException,
    );
  });

  testWidgets('sheet handle stays a 36px grabber inside a stretched column', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: const [SheetHandle()],
          ),
        ),
      ),
    );
    final handle = find.descendant(
      of: find.byType(SheetHandle),
      matching: find.byType(Container),
    );
    expect(tester.getSize(handle), const Size(36, 4));
  });

  test('classifies local, LAN, overlay, and public addresses', () {
    expect(classifyHost('127.0.0.1'), HostKind.local);
    expect(classifyHost('[::1]'), HostKind.local);
    expect(classifyHost('192.168.1.5'), HostKind.lan);
    expect(classifyHost('10.0.0.7'), HostKind.lan);
    expect(classifyHost('172.20.1.1'), HostKind.lan);
    expect(classifyHost('172.40.1.1'), HostKind.public);
    expect(classifyHost('100.64.0.2'), HostKind.overlay);
    expect(classifyHost('::ffff:100.64.0.2'), HostKind.overlay);
    expect(classifyHost('100.100.1.1'), HostKind.overlay);
    expect(classifyHost('100.128.0.1'), HostKind.public);
    expect(classifyHost('fd7a:115c:a1e0::1'), HostKind.overlay);
    expect(classifyHost('2001:db8::1'), HostKind.public);
  });
}
