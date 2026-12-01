import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/workspaces.dart';
import '../../ui/theme.dart';
import '../codegraph/codegraph_settings_page.dart';
import 'workspace_create_dialog.dart';

/// Native workspace manager.
///
/// MAKERY allocates one directory per workspace below an app-specific
/// storage volume; the user only names it and picks the volume. New sessions
/// choose one of these workspaces from the composer's new-session sheet.
class WorkspacePage extends StatefulWidget {
  const WorkspacePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends State<WorkspacePage>
    with WidgetsBindingObserver {
  bool _changed = false;
  bool _busy = false;
  final Map<String, bool> _available = {};
  bool _checkingAvailability = false;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshAll());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshAll());
    }
  }

  Future<void> _refresh() => _refreshAll();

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
      final record = await _controller.createWorkspace(
        draft.name,
        draft.volume.id,
      );
      if (!mounted) return;
      setState(() {
        _changed = true;
        _available[record.id] = true;
      });
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('新建工作区失败：$exception')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openCodeGraph() async {
    if (!_controller.codeGraphEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在 设置 → 代码图谱 启用该功能')),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CodeGraphSettingsPage(controller: _controller),
      ),
    );
  }

  Future<void> _select(WorkspaceRecord workspace) async {
    final available =
        _available[workspace.id] ??
        await workspaceDirectoryAvailable(
          workspace,
          _controller.volumeForWorkspace(workspace),
        );
    if (!mounted) return;
    if (!available) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该工作区所在存储未挂载，请重新插入存储设备后重试')));
      return;
    }
    await _controller.selectWorkspace(workspace.id);
    if (!mounted) return;
    setState(() => _changed = true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final workspaces = _controller.workspaces;
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(_changed),
        ),
        title: const Text('工作区'),
        actions: [
          IconButton(
            onPressed: _refresh,
            tooltip: '刷新存储',
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            onPressed: _busy ? null : _create,
            tooltip: '新建工作区',
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '工作区自动分配',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '每个工作区是一个独立目录；可选择设备存储、SD 卡或 U 盘，目录仍自动分配。'
                    '点选后，新会话自动使用该工作区；已有会话保留原来的目录。',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: workspaces.isEmpty
                  ? Center(
                      child: Text(
                        '还没有工作区，点右上角 + 新建',
                        style: TextStyle(color: palette.faint, fontSize: 13),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: workspaces.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final workspace = workspaces[index];
                        final selected =
                            workspace.id == _controller.activeWorkspace?.id;
                        final volume = _controller.volumeForWorkspace(
                          workspace,
                        );
                        final available =
                            _available[workspace.id] ??
                            (volume?.isMounted ?? true);
                        return Material(
                          color: selected
                              ? palette.surfaceMuted
                              : palette.surface,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _select(workspace),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                14,
                                14,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? palette.inverse
                                          : palette.surfaceMuted,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.folder_outlined,
                                      size: 19,
                                      color: selected
                                          ? palette.onInverse
                                          : palette.muted,
                                    ),
                                  ),
                                  const SizedBox(width: 13),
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
                                            color: available
                                                ? palette.text
                                                : palette.muted,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          workspaceDisplayPath(
                                            workspace,
                                            volume,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.faint,
                                            fontSize: 11,
                                            height: 1.35,
                                          ),
                                        ),
                                        if (!available) ...[
                                          const SizedBox(height: 3),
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
                                  if (_controller.codeGraphEnabled) ...[
                                    const SizedBox(width: 4),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip: '代码图谱',
                                      onPressed: _openCodeGraph,
                                      icon: Icon(
                                        Icons.account_tree_outlined,
                                        size: 18,
                                        color: palette.muted,
                                      ),
                                    ),
                                  ],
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
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inverse,
                    foregroundColor: palette.onInverse,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _busy ? null : _create,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 19),
                  label: const Text('新建工作区'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
