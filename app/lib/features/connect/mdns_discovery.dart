import 'dart:async';

import 'package:multicast_dns/multicast_dns.dart';

class DiscoveredHost {
  const DiscoveredHost({
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.name,
  });

  final String host;
  final int port;
  final String fingerprint;
  final String name;
}

class MdnsDiscovery {
  static const serviceType = '_dsh-mobile._tcp.local';

  Future<List<DiscoveredHost>> discover({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final client = MDnsClient();
    final results = <DiscoveredHost>[];
    try {
      await client.start();
      final deadline = DateTime.now().add(timeout);
      await for (final ptr in client.lookup<PtrResourceRecord>(
        ResourceRecordQuery.serverPointer(serviceType),
      ).timeout(timeout)) {
        if (DateTime.now().isAfter(deadline)) break;
        await for (final srv in client.lookup<SrvResourceRecord>(
          ResourceRecordQuery.service(ptr.domainName),
        ).timeout(const Duration(seconds: 2))) {
          var fingerprint = '';
          var name = ptr.domainName;
          await for (final txt in client.lookup<TxtResourceRecord>(
            ResourceRecordQuery.text(ptr.domainName),
          ).timeout(const Duration(seconds: 2))) {
            fingerprint = _fingerprintFromTxt(txt.text) ?? fingerprint;
            name = _nameFromTxt(txt.text) ?? name;
          }
          String? address;
          await for (final ip in client.lookup<IPAddressResourceRecord>(
            ResourceRecordQuery.addressIPv4(srv.target),
          ).timeout(const Duration(seconds: 2))) {
            address = ip.address.address;
            break;
          }
          address ??= srv.target;
          if (fingerprint.isEmpty || address.isEmpty) continue;
          if (results.any((item) => item.host == address && item.port == srv.port)) continue;
          results.add(DiscoveredHost(
            host: address,
            port: srv.port,
            fingerprint: fingerprint,
            name: name,
          ));
        }
      }
    } catch (_) {
      // mDNS is best-effort; manual IP/QR remains the fallback.
    } finally {
      client.stop();
    }
    return results;
  }

  String? _fingerprintFromTxt(String text) {
    final match = RegExp(r'fp=(SHA256:[0-9A-Fa-f:]+)').firstMatch(text);
    return match?.group(1);
  }

  String? _nameFromTxt(String text) {
    final match = RegExp(r'name=([^=]+?)(?=\w+=|$)').firstMatch(text);
    final value = match?.group(1)?.trim();
    return value == null || value.isEmpty ? null : value;
  }
}
