/// CodeGraph state shared by the settings and workspace surfaces.
library;

class CodeGraphInfo {
  const CodeGraphInfo({
    this.enabled = false,
    this.installed = false,
    this.version = '',
    this.componentBytes = 0,
    this.entry,
  });

  final bool enabled;
  final bool installed;
  final String version;
  final int componentBytes;
  final String? entry;

  factory CodeGraphInfo.fromMap(Map<dynamic, dynamic> map) {
    return CodeGraphInfo(
      enabled: map['enabled'] == true,
      installed: map['installed'] == true,
      version: (map['version'] as String?) ?? '',
      componentBytes: (map['componentBytes'] as num?)?.toInt() ?? 0,
      entry: map['entry'] as String?,
    );
  }
}

class CodeGraphStatus {
  const CodeGraphStatus({
    required this.workspace,
    this.initialized = false,
    this.version,
    this.fileCount = 0,
    this.nodeCount = 0,
    this.edgeCount = 0,
    this.dbSizeBytes = 0,
    this.lastIndexed,
    this.indexState,
    this.pendingAdded = 0,
    this.pendingModified = 0,
    this.pendingRemoved = 0,
  });

  final String workspace;
  final bool initialized;
  final String? version;
  final int fileCount;
  final int nodeCount;
  final int edgeCount;
  final int dbSizeBytes;
  final String? lastIndexed;
  final String? indexState;
  final int pendingAdded;
  final int pendingModified;
  final int pendingRemoved;

  bool get pending => pendingAdded + pendingModified + pendingRemoved > 0;

  factory CodeGraphStatus.fromMap(Map<dynamic, dynamic> map) {
    final pending = map['pendingChanges'];
    final pendingMap = pending is Map ? pending : const {};
    return CodeGraphStatus(
      workspace: (map['workspace'] as String?) ?? '',
      initialized: map['initialized'] == true,
      version: map['version'] as String?,
      fileCount: (map['fileCount'] as num?)?.toInt() ?? 0,
      nodeCount: (map['nodeCount'] as num?)?.toInt() ?? 0,
      edgeCount: (map['edgeCount'] as num?)?.toInt() ?? 0,
      dbSizeBytes: (map['dbSizeBytes'] as num?)?.toInt() ?? 0,
      lastIndexed: map['lastIndexed'] as String?,
      indexState: map['indexState'] as String?,
      pendingAdded: (pendingMap['added'] as num?)?.toInt() ?? 0,
      pendingModified: (pendingMap['modified'] as num?)?.toInt() ?? 0,
      pendingRemoved: (pendingMap['removed'] as num?)?.toInt() ?? 0,
    );
  }
}

class CodeGraphOperation {
  const CodeGraphOperation({
    required this.id,
    required this.workspace,
    required this.kind,
    required this.state,
    required this.phase,
    required this.message,
    this.log = const [],
    this.startedAt = 0,
    this.finishedAt,
    this.exitCode,
  });

  final String id;
  final String workspace;
  final String kind;
  final String state;
  final String phase;
  final String message;
  final List<String> log;
  final int startedAt;
  final int? finishedAt;
  final int? exitCode;

  bool get running => state == 'running';

  factory CodeGraphOperation.fromMap(Map<dynamic, dynamic> map) {
    final rawLog = map['log'];
    return CodeGraphOperation(
      id: (map['id'] as String?) ?? '',
      workspace: (map['workspace'] as String?) ?? '',
      kind: (map['kind'] as String?) ?? '',
      state: (map['state'] as String?) ?? 'idle',
      phase: (map['phase'] as String?) ?? '',
      message: (map['message'] as String?) ?? '',
      log: rawLog is List
          ? rawLog.whereType<String>().toList(growable: false)
          : const [],
      startedAt: (map['startedAt'] as num?)?.toInt() ?? 0,
      finishedAt: (map['finishedAt'] as num?)?.toInt(),
      exitCode: (map['exitCode'] as num?)?.toInt(),
    );
  }
}
