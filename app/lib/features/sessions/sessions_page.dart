import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/models.dart';
import '../../core/net/host_address.dart';
import '../../core/net/mobile_client.dart';
import '../../core/version_info.dart';
import '../../ui/particle_wordmark.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../chat/chat_page.dart';
import '../plugins/plugin_center_page.dart';
import '../plugins/plugin_page_hub.dart';
import '../plugins/plugin_surface.dart';
import '../workspace/workspace_picker.dart';
import 'settings_page.dart';
import 'sessions_list_page.dart';

class SessionsPage extends StatefulWidget {
  const SessionsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _composer = TextEditingController();

  bool _sending = false;
  VersionInfo? _version;

  AppController get _controller => widget.controller;

  int get _runningCount =>
      _controller.sessions.where((session) => session.running).length;

  bool get _isLocalHost => _hostKind == HostKind.local;

  HostKind get _hostKind =>
      classifyHost(_controller.client.host ?? _controller.device?.host ?? '');

  String get _statusLabel =>
      _isLocalHost ? '本机 Agent' : hostKindStatusLabel(_hostKind);

  @override
  void initState() {
    super.initState();
    _composer.addListener(_onInputChanged);
    unawaited(_controller.refreshPluginContributions());
    VersionInfo.load().then((value) {
      if (mounted) setState(() => _version = value);
    });
  }

  @override
  void dispose() {
    _composer.removeListener(_onInputChanged);
    _composer.dispose();
    super.dispose();
  }

  void _onInputChanged() => setState(() {});

  Future<void> _newSession() async {
    final selection = await showWorkspacePicker(context, _controller);
    if (selection == null || !mounted) return;
    final workspace = selection.workspace;
    try {
      final id = await _controller.createSession(
        workspaceId: workspace.id,
        study: selection.study,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            controller: _controller,
            sessionId: id,
            title: '新会话',
            workspaceLabel: workspace.name,
          ),
        ),
      );
      if (mounted) await _controller.loadSessions();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('新建会话失败：$exception')));
    }
  }

  Future<void> _quickSend() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _sending) return;
    final selection = await showWorkspacePicker(
      context,
      _controller,
      title: '选择发送到哪个工作区',
    );
    if (selection == null || !mounted) return;
    final workspace = selection.workspace;
    setState(() => _sending = true);
    try {
      final id = await _controller.createSession(
        workspaceId: workspace.id,
        study: selection.study,
      );
      await _controller.client.prompt(id, text);
      _composer.clear();
      if (!mounted) return;
      final title = text.length <= 20 ? text : '${text.substring(0, 20)}…';
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChatPage(
            controller: _controller,
            sessionId: id,
            title: title,
            workspaceLabel: workspace.name,
          ),
        ),
      );
      if (mounted) await _controller.loadSessions();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('发送失败：$exception')));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openSessions({String filter = 'all'}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SessionsListPage(controller: _controller, initialFilter: filter),
      ),
    );
    if (mounted) await _controller.loadSessions();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      key: _scaffoldKey,
      drawer: _drawer(context),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _topBar(palette),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const ParticleWordmark(height: 150),
                      const SizedBox(height: 22),
                      Text(
                        '今天想做什么',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 28,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '把任务交给 Agent',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _bottomBar(palette),
          ],
        ),
      ),
    );
  }

  Widget _topBar(AppPalette palette) {
    final online = _controller.phase == ConnectionPhase.connected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
      child: Row(
        children: [
          CircleIconButton(
            icon: Icons.menu_rounded,
            tooltip: '菜单',
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          ),
          Expanded(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: palette.shadow,
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDot(
                      color: online ? palette.text : palette.faint,
                      size: 7,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      online ? _statusLabel : '重连中…',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          CircleIconButton(
            icon: Icons.add_rounded,
            tooltip: '新建会话',
            onPressed: _newSession,
          ),
        ],
      ),
    );
  }

  Widget _bottomBar(AppPalette palette) {
    return Container(
      color: palette.bg,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  if (_runningCount > 0)
                    _actionChip(
                      palette,
                      Icons.bolt_rounded,
                      '运行中 $_runningCount',
                      () => _openSessions(filter: 'running'),
                    ),
                  _actionChip(
                    palette,
                    Icons.chat_bubble_outline_rounded,
                    '全部会话',
                    () => _openSessions(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: palette.shadow,
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: IconButton(
                        onPressed: _newSession,
                        tooltip: '新建会话',
                        icon: Icon(
                          Icons.add_rounded,
                          size: 23,
                          color: palette.muted,
                        ),
                        padding: EdgeInsets.zero,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _composer,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _quickSend(),
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 16,
                          height: 1.4,
                        ),
                        decoration: InputDecoration(
                          hintText: '给 Agent 下个任务…',
                          hintStyle: TextStyle(
                            color: palette.faint,
                            fontSize: 15,
                          ),
                          filled: false,
                          isDense: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: Material(
                        color: palette.inverse,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _sending ? null : _quickSend,
                          child: Center(
                            child: _sending
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: palette.onInverse,
                                    ),
                                  )
                                : Icon(
                                    Icons.arrow_upward_rounded,
                                    size: 20,
                                    color: palette.onInverse,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '内容由 AI 生成',
              style: TextStyle(color: palette.faint, fontSize: 11),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Widget _actionChip(
    AppPalette palette,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 16, color: palette.muted),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _drawer(BuildContext context) {
    final palette = context.palette;
    final device = _controller.device;
    final online = _controller.phase == ConnectionPhase.connected;
    final recent = _controller.sessions
        .where((session) => !_controller.isArchived(session.sessionId))
        .toList()
      ..sort((a, b) {
        final aPinned = _controller.isPinned(a.sessionId);
        final bPinned = _controller.isPinned(b.sessionId);
        if (aPinned != bPinned) return aPinned ? -1 : 1;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return Drawer(
      width: MediaQuery.sizeOf(context).width * 0.86,
      backgroundColor: palette.bg,
      surfaceTintColor: Colors.transparent,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
              child: Row(
                children: [
                  const BrandMark(size: 44),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          device?.label ?? 'MAKERY',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          online ? '$_statusLabel · 已连接' : '未连接',
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _drawerItem(palette, Icons.add_rounded, '新任务', () {
              _scaffoldKey.currentState?.closeDrawer();
              _newSession();
            }),
            _drawerItem(palette, Icons.chat_bubble_outline_rounded, '全部会话', () {
              _scaffoldKey.currentState?.closeDrawer();
              _openSessions();
            }),
            _drawerItem(palette, Icons.tune_rounded, '设置', () {
              _scaffoldKey.currentState?.closeDrawer();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SettingsPage(controller: _controller),
                ),
              );
            }),
            _drawerItem(palette, Icons.contrast_rounded, '外观', () {
              _scaffoldKey.currentState?.closeDrawer();
              _showAppearance();
            }),
            if (_controller.mainPluginContributions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 14, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '插件',
                        style: TextStyle(color: palette.muted, fontSize: 13),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: palette.muted,
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        _scaffoldKey.currentState?.closeDrawer();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                PluginCenterPage(controller: _controller),
                          ),
                        );
                      },
                      child: const Text('管理'),
                    ),
                  ],
                ),
              ),
              ..._controller.mainPluginContributions.take(3).map(
                (entry) => _drawerItem(
                  palette,
                  pluginIcon(entry.icon),
                  entry.title,
                  () {
                    _scaffoldKey.currentState?.closeDrawer();
                    openPluginSurface(context, _controller, entry);
                  },
                ),
              ),
              if (_controller.mainPluginContributions.length > 3)
                _drawerItem(palette, Icons.apps_rounded, '全部插件页面', () {
                  _scaffoldKey.currentState?.closeDrawer();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => PluginPageHub(controller: _controller),
                    ),
                  );
                }),
            ],
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Text(
                '历史会话',
                style: TextStyle(color: palette.muted, fontSize: 13),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: recent.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(22, 10, 22, 10),
                      child: Text(
                        '还没有会话',
                        style: TextStyle(color: palette.faint, fontSize: 13),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(top: 2),
                      itemCount: recent.length > 8 ? 8 : recent.length,
                      itemBuilder: (context, index) {
                        final session = recent[index];
                        final workspace = _controller.sessionWorkspace(session);
                        final pinned = _controller.isPinned(session.sessionId);
                        return InkWell(
                          onTap: () {
                            _scaffoldKey.currentState?.closeDrawer();
                            _openChat(session);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 9,
                            ),
                            child: Row(
                              children: [
                                if (session.running) ...[
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: palette.text,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (pinned) ...[
                                            Icon(
                                              Icons.push_pin_rounded,
                                              size: 12,
                                              color: palette.muted,
                                            ),
                                            const SizedBox(width: 4),
                                          ],
                                          Expanded(
                                            child: Text(
                                              session.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: palette.text,
                                                fontSize: 15,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        workspace.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.faint,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 22),
              child: Text(
                '局域网直连 · 组网覆盖\n不开放公网端口\nMAKERY ${_version?.display ?? 'M2'}',
                style: TextStyle(
                  color: palette.faint,
                  fontSize: 12,
                  height: 1.6,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openChat(SessionSummary session) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatPage(
          controller: _controller,
          sessionId: session.sessionId,
          title: session.title,
          model: session.model,
          workspaceLabel: _controller.sessionWorkspace(session).label,
        ),
      ),
    );
    if (mounted) await _controller.loadSessions();
  }

  Widget _drawerItem(
    AppPalette palette,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 21, color: palette.muted),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAppearance() async {
    final selected = await showAppearanceSheet(context, _controller.themeMode);
    if (selected != null) await _controller.setThemeMode(selected);
  }
}
