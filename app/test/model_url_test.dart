import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_mobile/core/models/model_url.dart';

void main() {
  test('normalizes scheme, host, default port and endpoint suffix', () {
    expect(
      normalizeModelBaseUrl('https://API.OPENAI.COM/v1'),
      'https://api.openai.com/v1',
    );
    expect(
      normalizeModelBaseUrl('HTTPS://api.openai.com:443/v1/'),
      'https://api.openai.com/v1',
    );
    expect(
      normalizeModelBaseUrl('http://API.EXAMPLE.COM:80/v1/chat/completions'),
      'http://api.example.com/v1',
    );
    expect(
      normalizeModelBaseUrl('https://api.deepseek.com/v1/chat/completions/'),
      'https://api.deepseek.com/v1',
    );
    expect(
      normalizeModelBaseUrl('https://API.OPENAI.COM/v1/models'),
      'https://api.openai.com/v1',
    );
    expect(
      normalizeModelBaseUrl('https://api.openai.com:8443/v1'),
      'https://api.openai.com:8443/v1',
    );
  });

  test('drops user info so every layer hashes the same base', () {
    expect(
      normalizeModelBaseUrl('https://user:pass@API.OPENAI.COM/v1'),
      'https://api.openai.com/v1',
    );
  });

  test('keeps IPv6 literals in bracket form', () {
    expect(
      normalizeModelBaseUrl('http://[::1]:11434/v1'),
      'http://[::1]:11434/v1',
    );
  });

  test('rejects query, fragment and non-http schemes', () {
    expect(
      () => normalizeModelBaseUrl('https://api.openai.com/v1?x=1'),
      throwsFormatException,
    );
    expect(
      () => normalizeModelBaseUrl('https://api.openai.com/v1#frag'),
      throwsFormatException,
    );
    expect(
      () => normalizeModelBaseUrl('ftp://api.openai.com/v1'),
      throwsFormatException,
    );
    expect(
      () => normalizeModelBaseUrl('https://'),
      throwsFormatException,
    );
  });

  test('treats loopback, private and link-local endpoints as local', () {
    for (final host in [
      'localhost',
      '127.0.0.1',
      '127.1.2.3',
      '10.0.0.1',
      '10.0.2.2',
      '192.168.1.10',
      '172.16.0.1',
      '172.31.255.254',
      '169.254.1.1',
      '::1',
      'fe80::1',
      'fd00::1',
      'printer.local',
    ]) {
      expect(isLocalModelHost(host), isTrue, reason: host);
    }
    for (final host in [
      'api.openai.com',
      '8.8.8.8',
      '172.32.0.1',
      '192.169.1.1',
      'fcorp.com',
    ]) {
      expect(isLocalModelHost(host), isFalse, reason: host);
    }
  });

  test('extracts a lowercase host for change detection', () {
    expect(modelBaseHost('https://API.OpenAI.COM/v1'), 'api.openai.com');
    expect(modelBaseHost('not a url'), '');
  });
}
