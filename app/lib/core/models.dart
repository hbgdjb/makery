class SavedDevice {
  SavedDevice({
    required String host,
    required this.port,
    required this.fingerprint,
    required this.deviceId,
    required this.token,
    required this.label,
    List<String>? hosts,
    String? lastHost,
  }) : hosts = _mergeHosts(host, hosts),
       lastHost = lastHost ?? host;

  /// Every address that has worked for this computer (LAN, overlay, local).
  final List<String> hosts;

  /// Address the last successful connection used, tried first on reconnect.
  final String? lastHost;

  final int port;
  final String fingerprint;
  final String deviceId;
  final String token;
  final String label;

  /// Currently preferred address; kept as `host` so older call sites and
  /// stored payloads keep working.
  String get host {
    final preferred = lastHost;
    if (preferred != null && hosts.contains(preferred)) return preferred;
    return hosts.isNotEmpty ? hosts.first : '';
  }

  /// Preferred address first, then the remaining addresses in stored order.
  List<String> get addresses => [
    if (hosts.contains(host)) host,
    ...hosts.where((address) => address != host),
  ];

  SavedDevice withHost(String address) => SavedDevice(
    host: address,
    port: port,
    fingerprint: fingerprint,
    deviceId: deviceId,
    token: token,
    label: label,
    hosts: [address, ...hosts],
    lastHost: address,
  );

  static List<String> _mergeHosts(String host, List<String>? hosts) {
    final result = <String>[];
    void add(String value) {
      final clean = value.trim();
      if (clean.isNotEmpty && !result.contains(clean)) result.add(clean);
    }

    add(host);
    for (final value in hosts ?? const <String>[]) {
      add(value);
    }
    return result;
  }

  Map<String, dynamic> toJson() => {
    'host': host,
    'hosts': hosts,
    'lastHost': lastHost,
    'port': port,
    'fingerprint': fingerprint,
    'deviceId': deviceId,
    'token': token,
    'label': label,
  };

  factory SavedDevice.fromJson(Map<String, dynamic> json) {
    final hosts = ((json['hosts'] as List?) ?? const [])
        .whereType<String>()
        .toList();
    final storedHost = json['host'] as String? ?? '';
    final host = storedHost.isNotEmpty
        ? storedHost
        : (hosts.isNotEmpty ? hosts.first : '');
    return SavedDevice(
      host: host,
      port: (json['port'] as num).toInt(),
      fingerprint: json['fingerprint'] as String,
      deviceId: json['deviceId'] as String,
      token: json['token'] as String,
      label: (json['label'] as String?) ?? 'Android phone',
      hosts: hosts,
      lastHost: json['lastHost'] as String?,
    );
  }
}

class SessionSummary {
  const SessionSummary({
    required this.sessionId,
    required this.title,
    required this.updatedAt,
    required this.running,
    this.cwd,
    this.model,
  });

  final String sessionId;
  final String title;
  final int updatedAt;
  final bool running;
  final String? cwd;
  final String? model;

  factory SessionSummary.fromJson(Map<String, dynamic> json) => SessionSummary(
    sessionId: json['sessionId'] as String,
    title: (json['title'] as String?)?.trim().isNotEmpty == true
        ? json['title'] as String
        : '未命名会话',
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    running: json['running'] == true,
    cwd: json['cwd'] as String?,
    model: json['model'] as String?,
  );

  SessionSummary copyWith({bool? running}) => SessionSummary(
    sessionId: sessionId,
    title: title,
    updatedAt: updatedAt,
    running: running ?? this.running,
    cwd: cwd,
    model: model,
  );
}

/// One DSH Workspace projection from the Host registry.
///
/// The phone also has its own [WorkspaceRecord] (an app-managed directory).
/// A Host Workspace is the grouping/auth account used by the desktop client:
/// it carries the title, membership and the pin/archive sets.
class DshWorkspace {
  const DshWorkspace({
    required this.workspaceId,
    required this.path,
    required this.title,
    required this.sessionIds,
    this.createdAt = '',
    this.updatedAt = '',
  });

  final String workspaceId;
  final String path;
  final String title;
  final List<String> sessionIds;
  final String createdAt;
  final String updatedAt;

  factory DshWorkspace.fromJson(Map<String, dynamic> json) => DshWorkspace(
    workspaceId: (json['workspaceId'] as String?) ?? '',
    path: (json['path'] as String?) ?? '',
    title: (json['title'] as String?) ?? '',
    sessionIds: ((json['sessionIds'] as List?) ?? const [])
        .whereType<String>()
        .toList(growable: false),
    createdAt: (json['createdAt'] as String?) ?? '',
    updatedAt: (json['updatedAt'] as String?) ?? '',
  );
}

/// Workspace baseline plus the registry-global pin/archive membership.
class WorkspaceSnapshot {
  const WorkspaceSnapshot({
    this.items = const [],
    this.archivedSessionIds = const {},
    this.pinnedSessionIds = const {},
  });

  final List<DshWorkspace> items;
  final Set<String> archivedSessionIds;
  final Set<String> pinnedSessionIds;

  factory WorkspaceSnapshot.fromJson(Map<String, dynamic> json) =>
      WorkspaceSnapshot(
        items: ((json['items'] as List?) ?? const [])
            .whereType<Map>()
            .map(
              (item) => DshWorkspace.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList(growable: false),
        archivedSessionIds: ((json['archivedSessionIds'] as List?) ?? const [])
            .whereType<String>()
            .toSet(),
        pinnedSessionIds: ((json['pinnedSessionIds'] as List?) ?? const [])
            .whereType<String>()
            .toSet(),
      );
}

sealed class ChatEntry {
  const ChatEntry();

  String get key;
}

/// One durable prompt image reference. The bytes are fetched from the Host
/// through `session.attachment`; the reference survives replay and reconnect.
class MessageImage {
  const MessageImage({
    required this.attachmentId,
    required this.mediaType,
    this.name,
    this.bytes = 0,
    this.width = 0,
    this.height = 0,
  });

  final String attachmentId;
  final String mediaType;
  final String? name;
  final int bytes;
  final int width;
  final int height;

  Map<String, dynamic> toJson() => {
    'attachmentId': attachmentId,
    'mediaType': mediaType,
    'bytes': bytes,
    'width': width,
    'height': height,
    if (name != null && name!.isNotEmpty) 'name': name,
  };

  static MessageImage? fromJson(Object? value) {
    if (value is! Map) return null;
    final attachmentId = value['attachmentId']?.toString() ?? '';
    final mediaType = value['mediaType']?.toString() ?? '';
    if (attachmentId.isEmpty || mediaType.isEmpty) return null;
    return MessageImage(
      attachmentId: attachmentId,
      mediaType: mediaType,
      name: value['name']?.toString(),
      bytes: (value['bytes'] as num?)?.toInt() ?? 0,
      width: (value['width'] as num?)?.toInt() ?? 0,
      height: (value['height'] as num?)?.toInt() ?? 0,
    );
  }
}

class MessageEntry extends ChatEntry {
  MessageEntry({
    required this.id,
    required this.role,
    required this.text,
    required this.ts,
    this.streaming = false,
    this.images = const [],
  });

  final String id;
  final String role;
  final String text;
  final int ts;
  final bool streaming;
  final List<MessageImage> images;

  @override
  String get key => 'm:$id';

  MessageEntry copyWith({String? text, bool? streaming}) => MessageEntry(
    id: id,
    role: role,
    text: text ?? this.text,
    ts: ts,
    streaming: streaming ?? this.streaming,
    images: images,
  );
}

class ReasoningEntry extends ChatEntry {
  ReasoningEntry({
    required this.id,
    required this.text,
    this.durationMs,
  });

  final String id;
  final String text;
  final int? durationMs;

  @override
  String get key => 'r:$id';
}

class ToolEntry extends ChatEntry {  ToolEntry({
    required this.callId,
    required this.phase,
    this.name,
    this.argumentsText,
    this.result,
    this.isError = false,
    this.errorReason,
    this.startedAtMs,
    this.elapsedMs,
  });

  final String callId;
  final String phase;
  final String? name;
  final String? argumentsText;
  final String? result;
  final bool isError;
  final String? errorReason;
  final int? startedAtMs;
  final int? elapsedMs;

  @override
  String get key => 't:$callId';

  ToolEntry merge(Map<String, dynamic> data) {
    final nextPhase = (data['phase'] as String?) ?? phase;
    final now = DateTime.now().millisecondsSinceEpoch;
    return ToolEntry(
      callId: callId,
      phase: nextPhase,
      name: (data['name'] as String?) ?? name,
      argumentsText: (data['arguments'] as String?) ?? argumentsText,
      result: (data['result'] as String?) ?? result,
      isError: data['isError'] == true || isError,
      errorReason: (data['error'] as Map?)?['reason'] as String? ?? errorReason,
      startedAtMs: startedAtMs ?? now,
      elapsedMs: elapsedMs ??
          (nextPhase == 'result' && startedAtMs != null ? now - startedAtMs! : null),
    );
  }
}

class ApprovalRequest {
  const ApprovalRequest({
    required this.approvalId,
    required this.sessionId,
    required this.toolName,
    required this.expiresAt,
    this.callId,
    this.argsPreview,
    this.reason,
  });

  final String approvalId;
  final String sessionId;
  final String toolName;
  final int expiresAt;
  final String? callId;
  final String? argsPreview;
  final String? reason;

  factory ApprovalRequest.fromJson(Map<String, dynamic> json) =>
      ApprovalRequest(
        approvalId: json['approvalId'] as String,
        sessionId: (json['sessionId'] as String?) ?? '',
        toolName: (json['toolName'] as String?) ?? 'tool',
        expiresAt: (json['expiresAt'] as num?)?.toInt() ?? 0,
        callId: json['callId'] as String?,
        argsPreview: json['argsPreview'] as String?,
        reason: json['reason'] as String?,
      );
}

class WorkspaceEntry {
  const WorkspaceEntry({
    required this.name,
    required this.path,
    required this.type,
    this.size,
  });

  final String name;
  final String path;
  final String type;
  final int? size;

  bool get isDirectory => type == 'directory';

  factory WorkspaceEntry.fromJson(
    Map<String, dynamic> json,
    String parentPath,
  ) {
    final name = (json['name'] as String?) ?? '';
    final path = parentPath.isEmpty || parentPath == '.'
        ? name
        : '$parentPath/$name';
    return WorkspaceEntry(
      name: name,
      path: path,
      type: (json['type'] as String?) ?? 'other',
      size: (json['size'] as num?)?.toInt(),
    );
  }
}

class WorkspaceListing {
  const WorkspaceListing({
    required this.path,
    required this.entries,
    required this.truncated,
  });

  final String path;
  final List<WorkspaceEntry> entries;
  final bool truncated;

  factory WorkspaceListing.fromJson(Map<String, dynamic> json) {
    final path = (json['path'] as String?) ?? '';
    final entries = ((json['entries'] as List?) ?? const [])
        .whereType<Map>()
        .map(
          (item) =>
              WorkspaceEntry.fromJson(Map<String, dynamic>.from(item), path),
        )
        .toList();
    return WorkspaceListing(
      path: path,
      entries: entries,
      truncated: json['truncated'] == true,
    );
  }
}

class TerminalInfo {
  const TerminalInfo({
    required this.id,
    required this.title,
    required this.cwd,
    required this.state,
    this.exitCode,
  });

  final String id;
  final String title;
  final String cwd;
  final String state;
  final int? exitCode;

  factory TerminalInfo.fromJson(Map<String, dynamic> json) => TerminalInfo(
    id: (json['id'] as String?) ?? '',
    title: (json['title'] as String?) ?? 'Terminal',
    cwd: (json['cwd'] as String?) ?? '',
    state: (json['state'] as String?) ?? 'running',
    exitCode: (json['exitCode'] as num?)?.toInt(),
  );
}

class UploadReceipt {
  const UploadReceipt({
    required this.receiptId,
    required this.name,
    required this.size,
    this.mediaType,
    this.kind = 'file',
  });

  final String receiptId;
  final String name;
  final int size;
  final String? mediaType;
  final String kind;

  bool get isImage => kind == 'image';

  Map<String, String> toPromptAttachment() => {
    'receiptId': receiptId,
    'kind': kind,
  };
}

/// Server acknowledgement for `session.prompt`.
///
/// `delivery` is the mode the gateway actually used, which differs from the
/// requested mode when the upstream rejected steering and fell back to queue.
class PromptAck {
  const PromptAck({
    required this.requestId,
    required this.delivery,
    this.fallback = false,
  });

  final String requestId;
  final String delivery;
  final bool fallback;

  bool get steered => delivery == 'steer';
}
