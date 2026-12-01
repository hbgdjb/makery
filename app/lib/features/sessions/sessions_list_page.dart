import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/models.dart';
import '../../core/net/protocol.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../chat/chat_page.dart';

class SessionsListPage extends StatefulWidget {
  const SessionsListPage({
    super.key,
    required this.controller,
    this.initialFilter = 'all',
  });

  final AppController controller;
  final String initialFilter;

  @override
  State<SessionsListPage> createState() => _SessionsListPageState();
}

class _SessionGroup {
  _SessionGroup(this.workspace);

  final SessionWorkspace workspace;
  final List<SessionSummary> sessions = [];
}

class _SessionsListPageState extends State<SessionsListPage> {
  late String _filter = widget.initialFilter;

  AppController get _controller => widget.controller;

  bool get _archivedView => _filter == 'archived';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final sessions = _visibleSessions();
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  CircleIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconSize: 18,
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '会话',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_controller.sessions.length} 个会话 · 实时同步',
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  CircleIconButton(
                    icon: Icons.refresh_rounded,
                    iconSize: 19,
                    tooltip: '刷新',
                    onPressed: _controller.loadSessions,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                children: [
                  _chip(palette, 'all', '全部'),
                  _chip(palette, 'running', '运行中'),
                  _chip(palette, 'today', '今天'),
                  _chip(palette, 'archived', '已归档'),
                ],
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                color: palette.text,
                backgroundColor: palette.surface,
                onRefresh: _controller.loadSessions,
                child: sessions.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          SizedBox(
                            height: 420,
                            child: EmptyState(
                              title: _controller.loadingSessions
                                  ? '正在加载会话…'
                                  : _archivedView
                                  ? '没有已归档的会话'
                                  : '没有会话',
                              subtitle: _archivedView
                                  ? '归档后的会话会出现在这里，可随时恢复。'
                                  : '回到首页，在输入框里给本机 Agent 下第一个任务。',
                            ),
                          ),
                        ],
                      )
                    : ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
                        children: _buildRows(palette, sessions),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildRows(
    AppPalette palette,
    List<SessionSummary> sessions,
  ) {
    final groups = <String, _SessionGroup>{};
    for (final session in sessions) {
      final workspace = _controller.sessionWorkspace(session);
      groups
          .putIfAbsent(workspace.key, () => _SessionGroup(workspace))
          .sessions
          .add(session);
    }
    final ordered = groups.values.toList()
      ..sort((a, b) => a.workspace.order.compareTo(b.workspace.order));
    final rows = <Widget>[];
    for (final group in ordered) {
      group.sessions.sort((a, b) {
        final aPinned = _controller.isPinned(a.sessionId);
        final bPinned = _controller.isPinned(b.sessionId);
        if (aPinned != bPinned) return aPinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
      rows.add(
        SectionHeader(
          group.workspace.label,
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
          trailing: Text(
            '${group.sessions.length}',
            style: TextStyle(color: palette.faint, fontSize: 11),
          ),
        ),
      );
      for (final session in group.sessions) {
        rows.add(_sessionRow(palette, session, group.workspace));
      }
    }
    return rows;
  }

  List<SessionSummary> _visibleSessions() {
    final now = DateTime.now();
    final todayStart = DateTime(
      now.year,
      now.month,
      now.day,
    ).millisecondsSinceEpoch;
    final sessions = _controller.sessions.where((session) {
      final archived = _controller.isArchived(session.sessionId);
      if (_filter == 'archived') return archived;
      if (archived) return false;
      if (_filter == 'running') return session.running;
      if (_filter == 'today') return session.updatedAt >= todayStart;
      return true;
    }).toList();
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return sessions;
  }

  Widget _sessionRow(
    AppPalette palette,
    SessionSummary session,
    SessionWorkspace workspace,
  ) {
    final pinned = _controller.isPinned(session.sessionId);
    final archived = _controller.isArchived(session.sessionId);
    final meta = <String>[
      if (session.running) '执行中' else relativeTime(session.updatedAt),
      if (session.model != null && session.model!.isNotEmpty) session.model!,
    ];
    return InkWell(
      onTap: () => _openSession(session, workspace),
      onLongPress: () => _showSessionActions(session),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 11, 8, 11),
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: session.running ? palette.text : palette.faint,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (pinned) ...[
                        Icon(
                          Icons.push_pin_rounded,
                          size: 13,
                          color: palette.muted,
                        ),
                        const SizedBox(width: 5),
                      ],
                      if (archived) ...[
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 13,
                          color: palette.muted,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: Text(
                          session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    meta.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: session.running ? palette.text : palette.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              onPressed: () => _showSessionActions(session),
              tooltip: '会话操作',
              icon: Icon(
                Icons.more_horiz_rounded,
                size: 20,
                color: palette.muted,
              ),
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSession(
    SessionSummary session,
    SessionWorkspace workspace,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatPage(
          controller: _controller,
          sessionId: session.sessionId,
          title: session.title,
          model: session.model,
          workspaceLabel: workspace.label,
        ),
      ),
    );
    if (mounted) await _controller.loadSessions();
  }

  Future<void> _showSessionActions(SessionSummary session) async {
    final palette = context.palette;
    final pinned = _controller.isPinned(session.sessionId);
    final archived = _controller.isArchived(session.sessionId);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHandle(),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 2, 24, 8),
                child: Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SheetAction(
                icon: Icons.open_in_new_rounded,
                label: '打开会话',
                onTap: () => Navigator.of(sheetContext).pop('open'),
              ),
              if (!archived)
                SheetAction(
                  icon: pinned
                      ? Icons.push_pin_outlined
                      : Icons.push_pin_rounded,
                  label: pinned ? '取消置顶' : '置顶会话',
                  onTap: () => Navigator.of(sheetContext).pop('pin'),
                ),
              SheetAction(
                icon: Icons.drive_file_rename_outline_rounded,
                label: '重命名',
                onTap: () => Navigator.of(sheetContext).pop('rename'),
              ),
              SheetAction(
                icon: archived
                    ? Icons.unarchive_outlined
                    : Icons.inventory_2_outlined,
                label: archived ? '取消归档' : '归档会话',
                onTap: () => Navigator.of(sheetContext).pop('archive'),
              ),
              SheetAction(
                icon: Icons.call_split_rounded,
                label: '创建分叉副本',
                onTap: () => Navigator.of(sheetContext).pop('fork'),
              ),
              SheetAction(
                icon: Icons.content_copy_rounded,
                label: '复制 Session ID',
                onTap: () => Navigator.of(sheetContext).pop('copy'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        await _openSession(session, _controller.sessionWorkspace(session));
        break;
      case 'pin':
        await _togglePin(session);
        break;
      case 'rename':
        await _rename(session);
        break;
      case 'archive':
        await _toggleArchive(session);
        break;
      case 'fork':
        await _fork(session);
        break;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: session.sessionId));
        _snack('已复制 Session ID');
        break;
    }
  }

  Future<void> _togglePin(SessionSummary session) async {
    final pinned = _controller.isPinned(session.sessionId);
    try {
      await _controller.setSessionPinned(session, pinned: !pinned);
      _snack(pinned ? '已取消置顶' : '已置顶');
    } catch (exception) {
      _snack('操作失败：${_message(exception)}');
    }
  }

  Future<void> _toggleArchive(SessionSummary session) async {
    final archived = _controller.isArchived(session.sessionId);
    if (!archived && session.running) {
      final confirmed = await _confirm(
        title: '归档正在运行的会话？',
        body: '归档会停止当前任务；日志仍保留，之后可以在「已归档」里恢复。',
        confirmLabel: '归档并停止',
      );
      if (confirmed != true) return;
    }
    try {
      await _controller.setSessionArchived(
        session,
        archived: !archived,
        stopActivity: !archived && session.running,
      );
      _snack(archived ? '已取消归档' : '已归档');
    } catch (exception) {
      if (exception is RpcException && exception.code == 'SESSION_ACTIVE') {
        final stop = await _confirm(
          title: '会话正在运行',
          body: '归档前需要停止当前任务。要停止并归档吗？',
          confirmLabel: '停止并归档',
        );
        if (stop != true) return;
        try {
          await _controller.setSessionArchived(
            session,
            archived: true,
            stopActivity: true,
          );
          _snack('已归档');
        } catch (retryError) {
          _snack('归档失败：${_message(retryError)}');
        }
        return;
      }
      _snack('操作失败：${_message(exception)}');
    }
  }

  Future<void> _rename(SessionSummary session) async {
    final controller = TextEditingController(text: session.title);
    final title = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final palette = dialogContext.palette;
        return AlertDialog(
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(
            '重命名会话',
            style: TextStyle(color: palette.text, fontSize: 17),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 120,
            style: TextStyle(color: palette.text),
            decoration: const InputDecoration(
              hintText: '会话名称',
              counterText: '',
            ),
            onSubmitted: (value) {
              final trimmed = value.trim();
              if (trimmed.isNotEmpty) Navigator.of(dialogContext).pop(trimmed);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('取消', style: TextStyle(color: palette.muted)),
            ),
            TextButton(
              onPressed: () {
                final trimmed = controller.text.trim();
                if (trimmed.isNotEmpty) {
                  Navigator.of(dialogContext).pop(trimmed);
                }
              },
              child: Text('保存', style: TextStyle(color: palette.accent)),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (title == null || title == session.title) return;
    try {
      await _controller.renameSession(session, title);
      _snack('已重命名');
    } catch (exception) {
      _snack('重命名失败：${_message(exception)}');
    }
  }

  Future<void> _fork(SessionSummary session) async {
    try {
      final child = await _controller.client.forkSession(session.sessionId);
      await _controller.loadSessions();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            controller: _controller,
            sessionId: child,
            title: '${session.title} · 副本',
            model: session.model,
            workspaceLabel: _controller.sessionWorkspace(session).label,
          ),
        ),
      );
      if (mounted) await _controller.loadSessions();
    } catch (exception) {
      _snack('创建副本失败：${_message(exception)}');
    }
  }

  Future<bool?> _confirm({
    required String title,
    required String body,
    required String confirmLabel,
  }) {
    final palette = context.palette;
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          title,
          style: TextStyle(color: palette.text, fontSize: 17),
        ),
        content: Text(
          body,
          style: TextStyle(color: palette.muted, fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消', style: TextStyle(color: palette.muted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel, style: TextStyle(color: palette.danger)),
          ),
        ],
      ),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _message(Object exception) {
    if (exception is RpcException) {
      return exception.message.isEmpty ? exception.code : exception.message;
    }
    return exception.toString();
  }

  Widget _chip(AppPalette palette, String id, String label) {
    final selected = _filter == id;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _filter = id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? palette.inverse : palette.surface,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? palette.onInverse : palette.muted,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
