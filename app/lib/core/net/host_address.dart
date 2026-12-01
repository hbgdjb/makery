/// Classification of a computer address so the UI can say where a connection
/// is going (same device, LAN, overlay network, or the public internet).
enum HostKind { local, lan, overlay, public }

HostKind classifyHost(String host) {
  var clean = host
      .trim()
      .replaceAll(RegExp(r'^\[|\]$'), '')
      .split('%')
      .first
      .toLowerCase();
  if (clean.startsWith('::ffff:')) clean = clean.substring('::ffff:'.length);
  if (clean.isEmpty) return HostKind.public;
  if (clean == 'localhost' || clean == '::1' || clean.startsWith('127.')) {
    return HostKind.local;
  }
  final parts = clean.split('.');
  if (parts.length == 4 && parts.every((part) => int.tryParse(part) != null)) {
    final a = int.parse(parts[0]);
    final b = int.parse(parts[1]);
    if (a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254)) {
      return HostKind.lan;
    }
    // Tailscale and campus CGNAT both use 100.64.0.0/10.
    if (a == 100 && b >= 64 && b <= 127) return HostKind.overlay;
    return HostKind.public;
  }
  if (clean.startsWith('fc') || clean.startsWith('fd')) return HostKind.overlay;
  if (clean.startsWith('fe80:')) return HostKind.lan;
  return HostKind.public;
}

String hostKindLabel(HostKind kind) => switch (kind) {
  HostKind.local => '本机',
  HostKind.lan => '局域网',
  HostKind.overlay => '组网',
  HostKind.public => '公网',
};

String hostKindStatusLabel(HostKind kind) => switch (kind) {
  HostKind.local => '本机 Agent',
  HostKind.lan => '局域网',
  HostKind.overlay => '组网',
  HostKind.public => '已连接',
};
