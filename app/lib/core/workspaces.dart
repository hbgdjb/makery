import 'dart:convert';
import 'dart:io';

/// One auto-allocated local DSH workspace.
///
/// Workspaces are app-managed directories below the runtime's default root,
/// so creating one never asks the user to browse the filesystem. Existing
/// sessions keep the `cwd` they were created with; only new sessions consume
/// the current selection.
class WorkspaceRecord {
  const WorkspaceRecord({
    required this.id,
    required this.name,
    required this.path,
    required this.createdAtMs,
    this.volumeId,
  });

  final String id;
  final String name;
  final String path;
  final int createdAtMs;

  /// Volume that hosted the workspace when it was created. Records created
  /// before multi-volume support have no volume id and are matched by path.
  final String? volumeId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'path': path,
    'createdAtMs': createdAtMs,
    if (volumeId != null && volumeId!.isNotEmpty) 'volumeId': volumeId,
  };

  static WorkspaceRecord? fromJson(Object? value) {
    if (value is! Map) return null;
    final record = value.cast<String, dynamic>();
    final id = record['id']?.toString();
    final name = record['name']?.toString();
    final path = record['path']?.toString();
    if (id == null || id.isEmpty || name == null || path == null) return null;
    final volumeId = record['volumeId']?.toString().trim();
    return WorkspaceRecord(
      id: id,
      name: name,
      path: path,
      createdAtMs: (record['createdAtMs'] as num?)?.toInt() ?? 0,
      volumeId: volumeId == null || volumeId.isEmpty ? null : volumeId,
    );
  }

  static List<WorkspaceRecord> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final value = jsonDecode(raw);
      if (value is! List) return const [];
      return value
          .map(WorkspaceRecord.fromJson)
          .whereType<WorkspaceRecord>()
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }
}

/// One mounted storage volume that can host app-managed workspaces.
///
/// The directory remains private to the app (`Android/data/<pkg>/files`), so
/// choosing a volume never grants broader storage access.
class WorkspaceVolume {
  const WorkspaceVolume({
    required this.id,
    required this.label,
    required this.rootPath,
    required this.kind,
    required this.state,
    required this.removable,
    required this.emulated,
    required this.freeBytes,
    required this.totalBytes,
  });

  final String id;
  final String label;

  /// App-managed workspace root on this volume, already ending in `workspace`.
  final String rootPath;

  /// `primary`, `removable`, or `other`.
  final String kind;

  /// `mounted`, `unmounted`, or `unknown`.
  final String state;

  final bool removable;
  final bool emulated;
  final int freeBytes;
  final int totalBytes;

  bool get isMounted => state == 'mounted';
  bool get isRemovable => kind == 'removable' || removable;

  /// Root path without trailing separators, for display matching.
  String get normalizedRootPath =>
      rootPath.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

  factory WorkspaceVolume.fromMap(Map<dynamic, dynamic> map) {
    return WorkspaceVolume(
      id: (map['id'] as String?) ?? '',
      label: (map['label'] as String?) ?? '存储位置',
      rootPath: (map['rootPath'] as String?) ?? '',
      kind: (map['kind'] as String?) ?? 'other',
      state: (map['state'] as String?) ?? 'unknown',
      removable: map['removable'] == true,
      emulated: map['emulated'] == true,
      freeBytes: (map['freeBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Display label for a workspace: volume label plus its path below the root.
///
/// Falls back to the absolute path when the volume is unknown, so old records
/// stay readable without a migration.
String workspaceDisplayPath(
  WorkspaceRecord workspace,
  WorkspaceVolume? volume,
) {
  if (volume == null) return workspace.path;
  final root = volume.normalizedRootPath;
  if (root.isEmpty) return workspace.path;
  final path = workspace.path.replaceAll('\\', '/');
  if (path == root) return volume.label;
  if (path.startsWith('$root/')) {
    return '${volume.label}/${path.substring(root.length + 1)}';
  }
  return workspace.path;
}

/// True when [path] is [volume]'s root or one of its workspace directories.
bool workspaceBelongsToVolume(String path, WorkspaceVolume volume) {
  final root = volume.normalizedRootPath;
  if (root.isEmpty) return false;
  final normalized = path.replaceAll('\\', '/');
  return normalized == root || normalized.startsWith('$root/');
}

/// Checks whether a workspace directory can currently be reached.
///
/// Older records may live outside every enumerated volume; those stay usable
/// as long as the directory still exists. A removed SD card shows up as a
/// missing path even though its volume no longer appears in the list.
Future<bool> workspaceDirectoryAvailable(
  WorkspaceRecord workspace,
  WorkspaceVolume? volume,
) async {
  if (volume != null && !volume.isMounted) return false;
  try {
    return await Directory(workspace.path).exists();
  } catch (_) {
    return false;
  }
}

/// Make a user-provided workspace name safe as one directory component.
String workspaceDirectoryName(String value) {
  var clean = value.trim().replaceAll(
    RegExp(r'[\\/:*?"<>|\u0000-\u001f]'),
    '_',
  );
  clean = clean.replaceAll(RegExp(r'[. ]+$'), '');
  if (clean.isEmpty || clean == '.' || clean == '..') clean = 'workspace';
  if (clean.length > 48) clean = clean.substring(0, 48).trim();
  return clean.isEmpty ? 'workspace' : clean;
}

String joinWorkspacePath(String root, String child) {
  final base = root.replaceAll(RegExp(r'/+$'), '');
  return '$base/$child';
}
