import 'package:flutter/material.dart';

import '../../core/workspaces.dart';
import '../../ui/theme.dart';

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : (value >= 10 ? 1 : 2);
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// Name plus the storage volume chosen for a new workspace.
class WorkspaceDraft {
  const WorkspaceDraft({required this.name, required this.volume});

  final String name;
  final WorkspaceVolume volume;
}

/// Shared "new workspace" dialog used by the workspace page and the
/// new-session picker. Returns null when dismissed.
Future<WorkspaceDraft?> showWorkspaceCreateDialog(
  BuildContext context, {
  required List<WorkspaceVolume> volumes,
  required String? defaultVolumeId,
}) {
  return showDialog<WorkspaceDraft>(
    context: context,
    builder: (_) => _WorkspaceCreateDialog(
      volumes: volumes,
      defaultVolumeId: defaultVolumeId,
    ),
  );
}

class _WorkspaceCreateDialog extends StatefulWidget {
  const _WorkspaceCreateDialog({
    required this.volumes,
    required this.defaultVolumeId,
  });

  final List<WorkspaceVolume> volumes;
  final String? defaultVolumeId;

  @override
  State<_WorkspaceCreateDialog> createState() => _WorkspaceCreateDialogState();
}

class _WorkspaceCreateDialogState extends State<_WorkspaceCreateDialog> {
  final _name = TextEditingController();
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    _selectedId = _initialVolumeId();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _initialVolumeId() {
    final wanted = widget.defaultVolumeId;
    if (wanted != null) {
      for (final volume in widget.volumes) {
        if (volume.id == wanted && volume.isMounted) return volume.id;
      }
    }
    for (final volume in widget.volumes) {
      if (volume.isMounted) return volume.id;
    }
    return null;
  }

  WorkspaceVolume? get _selectedVolume {
    for (final volume in widget.volumes) {
      if (volume.id == _selectedId) return volume;
    }
    return null;
  }

  bool get _canCreate {
    final volume = _selectedVolume;
    return volume != null && volume.isMounted;
  }

  void _submit() {
    final volume = _selectedVolume;
    if (volume == null || !volume.isMounted) return;
    Navigator.of(context).pop(WorkspaceDraft(name: _name.text, volume: volume));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final selected = _selectedVolume;
    final hasMounted = widget.volumes.any((volume) => volume.isMounted);
    return AlertDialog(
      backgroundColor: palette.bg,
      surfaceTintColor: Colors.transparent,
      title: Text('新建工作区', style: TextStyle(color: palette.text)),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                maxLength: 40,
                textInputAction: TextInputAction.done,
                style: TextStyle(color: palette.text),
                decoration: InputDecoration(
                  hintText: '例如：旅行计划',
                  hintStyle: TextStyle(color: palette.faint),
                  counterStyle: TextStyle(color: palette.faint),
                  labelText: '工作区名称',
                  labelStyle: TextStyle(color: palette.muted),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: palette.hairline),
                  ),
                ),
                onSubmitted: (_) {
                  if (_canCreate) _submit();
                },
              ),
              const SizedBox(height: 6),
              Text(
                '存储位置',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              if (!hasMounted)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '没有可用的存储位置',
                    style: TextStyle(color: palette.danger, fontSize: 12),
                  ),
                ),
              for (final volume in widget.volumes)
                _VolumeOption(
                  volume: volume,
                  selected: volume.id == _selectedId,
                  onTap: volume.isMounted
                      ? () => setState(() => _selectedId = volume.id)
                      : null,
                ),
              const SizedBox(height: 10),
              Text(
                '目录仍由 MAKERY 自动分配，无需选择文件夹。',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
              if (selected != null && selected.isRemovable)
                Text(
                  '移除存储设备后，该工作区将不可用。',
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 11,
                    height: 1.5,
                  ),
                ),
              Text(
                '卸载 App 会删除应用专属目录中的数据。',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: palette.muted)),
        ),
        TextButton(
          onPressed: _canCreate ? _submit : null,
          child: const Text('创建'),
        ),
      ],
    );
  }
}

class _VolumeOption extends StatelessWidget {
  const _VolumeOption({
    required this.volume,
    required this.selected,
    required this.onTap,
  });

  final WorkspaceVolume volume;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onTap != null;
    final space = volume.totalBytes > 0
        ? '可用 ${formatBytes(volume.freeBytes)}'
        : '空间未知';
    final hint = volume.isRemovable ? ' · 移除存储设备后不可用' : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? palette.surfaceMuted : palette.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                Icon(
                  volume.isRemovable
                      ? Icons.sd_card_outlined
                      : Icons.phone_android_rounded,
                  size: 19,
                  color: enabled ? palette.text : palette.faint,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        volume.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: enabled ? palette.text : palette.faint,
                          fontSize: 14,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        enabled ? '$space$hint' : '存储未挂载',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: enabled ? palette.muted : palette.danger,
                          fontSize: 11,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                  size: 19,
                  color: selected
                      ? palette.text
                      : (enabled ? palette.faint : palette.hairline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
