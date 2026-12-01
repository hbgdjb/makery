import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/workspaces.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'workspace_create_dialog.dart';

/// Result of the new-session picker: which workspace, and whether the session
/// should start in study mode.
class WorkspacePickerResult {
  const WorkspacePickerResult({required this.workspace, this.study = false});

  final WorkspaceRecord workspace;
  final bool study;
}

/// Bottom sheet used by "new session": pick an existing workspace or create a
/// new app-managed one. Returns the selection, or null on dismissal.
Future<WorkspacePickerResult?> showWorkspacePicker(
  BuildContext context,
  AppController controller, {
  String title = '选择工作区',
  bool studyOnly = false,
}) {
  return showModalBottomSheet<WorkspacePickerResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.palette.bg,
    builder: (_) => _WorkspacePickerSheet(
      controller: controller,
      title: title,
      studyOnly: studyOnly,
    ),
  );
}

class _WorkspacePickerSheet extends StatefulWidget {
  const _WorkspacePickerSheet({
    required this.controller,
    required this.title,
    this.studyOnly = false,
  });

  final AppController controller;
  final String title;
  final bool studyOnly;

  @override
  State<_WorkspacePickerSheet> createState() => _WorkspacePickerSheetState();
}

class _WorkspacePickerSheetState extends State<_WorkspacePickerSheet> {
  String? _selectedId;
  bool _busy = false;
  bool _study = false;
  final Map<String, bool> _available = {};
  bool _checkingAvailability = false;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _selectedId = _controller.activeWorkspace?.id;
    _study = widget.studyOnly ||
        (_controller.studyDefaultOnNewSession && _controller.studyAvailable);
    unawaited(_refreshAll());
  }

  Future<void> _refreshAll() async {
    await _controller.refreshWorkspaceVolumes();
    await _checkAvailability();
  }

  Future<void> _checkAvailability() async {
    if (_checkingAvailability) return;
    _checkingAvailability = true;
    try {
      final result = <String, bool>{};
      for (final workspace in _controller.workspaces) {
        result[workspace.id] = await workspaceDirectoryAvailable(
          workspace,
          _controller.volumeForWorkspace(workspace),
        );
      }
      if (!mounted) return;
      setState(() {
        _available
          ..clear()
          ..addAll(result);
      });
    } finally {
      _checkingAvailability = false;
    }
  }

  Future<void> _create() async {
    await _refreshAll();
    if (!mounted) return;
    final draft = await showWorkspaceCreateDialog(
      context,
      volumes: _controller.workspaceVolumes,
      defaultVolumeId: _controller.defaultWorkspaceVolume?.id,
    );
    if (draft == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final workspace = await _controller.createWorkspace(
        draft.name,
        draft.volume.id,
      );
      if (!mounted) return;
      setState(() {
        _selectedId = workspace.id;
        _available[workspace.id] = true;
      });
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('新建工作区失败：$exception')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    await _refreshAll();
    if (!mounted) return;
    WorkspaceRecord? selected;
    for (final item in _controller.workspaces) {
      if (item.id == _selectedId) {
        selected = item;
        break;
      }
    }
    if (selected == null && _controller.workspaces.isEmpty) {
      setState(() => _busy = true);
      try {
        selected = await _controller.createWorkspace();
      } catch (exception) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('创建工作区失败：$exception')));
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    selected ??= _controller.activeWorkspace;
    if (selected == null) return;
    final available =
        _available[selected.id] ??
        await workspaceDirectoryAvailable(
          selected,
          _controller.volumeForWorkspace(selected),
        );
    if (!mounted) return;
    if (!available) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该工作区所在存储未挂载，请重新插入存储设备后重试')));
      return;
    }
    await _controller.selectWorkspace(selected.id);
    if (mounted) {
      Navigator.of(context).pop(
        WorkspacePickerResult(
          workspace: selected,
          study: widget.studyOnly || _study,
        ),
      );
    }
  }

  Widget _modePill(
    AppPalette palette,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? palette.inverse : palette.surfaceMuted,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? palette.onInverse : palette.muted,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final workspaces = _controller.workspaces;
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.72,
        child: Column(
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 24, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '目录自动分配',
                    style: TextStyle(color: palette.faint, fontSize: 12),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 24, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '每个工作区是独立目录，可选择设备存储、SD 卡或 U 盘；已有会话保留创建时的目录。',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
              ),
            ),
            Expanded(
              child: workspaces.isEmpty
                  ? Center(
                      child: Text(
                        '还没有工作区',
                        style: TextStyle(color: palette.faint, fontSize: 13),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      itemCount: workspaces.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        color: palette.hairline,
                        indent: 54,
                      ),
                      itemBuilder: (context, index) {
                        final workspace = workspaces[index];
                        final selected = workspace.id == _selectedId;
                        final volume = _controller.volumeForWorkspace(
                          workspace,
                        );
                        final available =
                            _available[workspace.id] ??
                            (volume?.isMounted ?? true);
                        return Opacity(
                          opacity: available ? 1 : 0.55,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: available
                                ? () =>
                                      setState(() => _selectedId = workspace.id)
                                : () => ScaffoldMessenger.of(context)
                                      .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            '该工作区所在存储未挂载，请重新插入存储设备后重试',
                                          ),
                                        ),
                                      ),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(6, 12, 6, 12),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.folder_outlined,
                                    size: 22,
                                    color: selected
                                        ? palette.text
                                        : palette.muted,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          workspace.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.text,
                                            fontSize: 15,
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          workspaceDisplayPath(
                                            workspace,
                                            volume,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.faint,
                                            fontSize: 11,
                                          ),
                                        ),
                                        if (!available) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            '存储未挂载',
                                            style: TextStyle(
                                              color: palette.danger,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Icon(
                                    selected
                                        ? Icons.check_circle_rounded
                                        : Icons.circle_outlined,
                                    size: 20,
                                    color: selected
                                        ? palette.text
                                        : palette.faint,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                children: [
                  if (!widget.studyOnly && _controller.studyAvailable) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                      child: Row(
                        children: [
                          Text(
                            '模式',
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          _modePill(palette, '标准', !_study, () {
                            setState(() => _study = false);
                          }),
                          const SizedBox(width: 6),
                          _modePill(palette, '学习', _study, () {
                            setState(() => _study = true);
                          }),
                        ],
                      ),
                    ),
                  ],
                  Material(
                    color: palette.surfaceMuted,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _busy ? null : _create,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 13,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.create_new_folder_outlined,
                              size: 20,
                              color: palette.text,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                '新建工作区',
                                style: TextStyle(
                                  color: palette.text,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: palette.muted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _busy ? null : _confirm,
                      child: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onInverse,
                              ),
                            )
                          : Text(
                              widget.studyOnly || _study ? '开始学习' : '开始会话',
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
