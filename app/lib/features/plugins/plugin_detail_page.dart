import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app_controller.dart';
import '../../core/plugins/plugin_models.dart';
import '../../core/plugins/plugin_repository.dart';
import '../../ui/markdown_math.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'dsh_web.dart';
import 'plugin_install_flow_page.dart';
import 'plugin_surface.dart';

/// Bundle detail and lifecycle actions for the native plugin center.
class PluginDetailPage extends StatefulWidget {
  const PluginDetailPage({
    super.key,
    required this.controller,
    required this.repository,
    required this.bundle,
  });

  final AppController controller;
  final PluginRepository repository;
  final PluginBundle bundle;

  @override
  State<PluginDetailPage> createState() => _PluginDetailPageState();
}

class _PluginDetailPageState extends State<PluginDetailPage> {
  late PluginBundle _bundle = widget.bundle;
  bool _busy = false;
  PluginDetailDocument? _detail;
  bool _loadingDetail = true;
  String? _detailError;
  PluginUpdateInfo? _update;
  bool _checkingUpdate = false;
  bool _checkedUpdate = false;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.refreshPluginContributions());
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loadingDetail = true;
      _detailError = null;
    });
    try {
      final detail = await widget.repository.bundleDetail(_bundle.name);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loadingDetail = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _detailError = _message(exception);
        _loadingDetail = false;
      });
    }
  }

  String _message(Object error) => PluginFailure.from(error).friendlyMessage;

  String _placementLabel(PluginPlacement placement) {
    switch (placement) {
      case PluginPlacement.main:
        return '全局页面 · 抽屉入口';
      case PluginPlacement.sessionView:
        return '会话页面 · 更多菜单';
      case PluginPlacement.rightTab:
        return '会话右栏 · 平板/横屏';
    }
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final updates = await widget.repository.checkUpdates([_bundle.name]);
      if (!mounted) return;
      setState(() {
        _update = updates.isEmpty ? null : updates.first;
        _checkedUpdate = true;
        _checkingUpdate = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() => _checkingUpdate = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('检查更新失败：${_message(exception)}')));
    }
  }

  Future<void> _toggle(bool enabled) async {
    if (_busy) return;
    if (!enabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('停用 ${_bundle.title}'),
          content: const Text('停用后该 Bundle 的插件会停止运行，相关功能可能立即不可用。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('停用'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final result = await widget.repository.setBundleEnabled(
        _bundle.name,
        enabled,
      );
      if (!mounted) return;
      setState(() => _bundle = _bundle.copyWith(enabled: enabled));
      final restart =
          result['application'] == 'restart-required' ||
          result['restartRequired'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            restart
                ? '已保存 ${_bundle.name}；重启本机 Agent 后生效'
                : '${enabled ? '已启用' : '已停用'} ${_bundle.name}',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换失败：${_message(exception)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openWeb() => openDshWeb(context, widget.controller);

  Future<void> _updatePlugin() async {
    final latest = _update?.latest;
    if (latest == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('更新插件'),
        content: Text(
          '将把 ${_bundle.name} 更新到 $latest。'
          '更新由本机 Agent 执行，完成后插件重新加载，连接可能短暂中断。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('更新'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginInstallFlowPage(
          controller: widget.controller,
          repository: widget.repository,
          kind: 'update',
          title: '更新插件',
          target: '${_bundle.name}@$latest',
          start: () =>
              widget.repository.update(name: _bundle.name, version: latest),
        ),
      ),
    );
    if (!mounted) return;
    if (changed == true) {
      Navigator.of(context).pop(true);
    } else {
      await _checkUpdate();
    }
  }

  Future<void> _uninstall() async {
    final field = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('卸载插件'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '卸载会从本机 Agent profile 移除 ${_bundle.name} 及其依赖，并重新加载插件。'
                '工作区文件、会话和模型配置不会删除。',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: field,
                autofocus: true,
                onChanged: (_) => setDialogState(() {}),
                decoration: InputDecoration(
                  labelText: '输入包名确认',
                  hintText: _bundle.name,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: field.text.trim() == _bundle.name
                  ? () => Navigator.of(dialogContext).pop(true)
                  : null,
              child: const Text('卸载'),
            ),
          ],
        ),
      ),
    );
    field.dispose();
    if (confirmed != true || !mounted) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginInstallFlowPage(
          controller: widget.controller,
          repository: widget.repository,
          kind: 'uninstall',
          title: '卸载插件',
          target: _bundle.name,
          start: () => widget.repository.uninstall(_bundle.name),
        ),
      ),
    );
    if (!mounted) return;
    if (changed == true) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bundle = _bundle;
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        title: const Text('插件详情'),
        actions: [
          IconButton(
            onPressed: _openWeb,
            tooltip: '在内核 Web 中打开',
            icon: const Icon(Icons.open_in_new_rounded, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Glyph(label: bundle.title),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              bundle.title,
                              style: TextStyle(
                                color: palette.text,
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              bundle.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.muted,
                                fontSize: 11.5,
                                fontFamily: AppFonts.mono,
                                fontFamilyFallback: AppFonts.monoFallback,
                              ),
                            ),
                            if (bundle.version != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                'v${bundle.version}',
                                style: TextStyle(
                                  color: palette.faint,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (bundle.isShipped)
                        const SettingsBadge(text: '内置')
                      else if (bundle.official)
                        const SettingsBadge(text: '官方')
                      else
                        const SettingsBadge(text: '第三方'),
                      if (bundle.optional) const SettingsBadge(text: '可选'),
                      if (bundle.isProtected) const SettingsBadge(text: '受保护'),
                      if (bundle.enabled)
                        const SettingsBadge(
                          text: '已启用',
                          tone: SettingsBadgeTone.success,
                        )
                      else
                        const SettingsBadge(text: '已停用'),
                      if (bundle.hasUpdate) const SettingsBadge(text: '可更新'),
                      if (bundle.hasError)
                        const SettingsBadge(
                          text: '加载异常',
                          tone: SettingsBadgeTone.danger,
                        ),
                    ],
                  ),
                  if (bundle.description != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      bundle.description!,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 13,
                        height: 1.55,
                      ),
                    ),
                  ],
                  if (bundle.errorDiagnostic != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      '${bundle.errorCode ?? '错误'}：${bundle.errorDiagnostic}',
                      style: TextStyle(
                        color: palette.danger,
                        fontSize: 11.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SectionHeader(
              '启用',
              padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            ),
            SettingsGroup(
              children: [
                SettingsSwitchTile(
                  title: '在本机 Agent 中启用',
                  subtitle: bundle.canToggle
                      ? '开关直接作用于本机 Host。'
                      : bundle.isMissing
                      ? '尚未安装；请在「发现」中安装。'
                      : '该条目由内核管理，不能在 App 内切换。',
                  value: bundle.enabled,
                  busy: _busy,
                  onChanged: bundle.canToggle ? _toggle : null,
                ),
              ],
            ),
            if (bundle.canUpdate) ...[
              const SectionHeader(
                '更新',
                padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
              ),
              SettingsGroup(
                children: [
                  if (_update == null && _checkedUpdate)
                    SettingsTile(
                      title: '已是最新版本',
                      subtitle: '当前 v${bundle.version ?? '-'}',
                      onTap: _checkingUpdate ? null : _checkUpdate,
                    )
                  else if (_update == null)
                    SettingsTile(
                      title: '检查更新',
                      subtitle: _checkingUpdate
                          ? '正在从 registry 检查…'
                          : '检查是否有更新的发布版本',
                      onTap: _checkingUpdate ? null : _checkUpdate,
                    )
                  else if (_update!.hasUpdate)
                    SettingsTile(
                      title: '可更新到 v${_update!.latest}',
                      subtitle: '当前 v${bundle.version ?? '-'} · 点击开始更新',
                      onTap: _updatePlugin,
                    )
                  else
                    SettingsTile(
                      title: '已是最新版本',
                      subtitle:
                          _update!.error ?? '当前 v${bundle.version ?? '-'}',
                    ),
                ],
              ),
            ],
            const SectionHeader(
              '信息',
              padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            ),
            SettingsGroup(
              children: [
                SettingsTile(title: '类型', value: _typeLabel(bundle)),
                SettingsTile(title: '来源', value: _sourceLabel(bundle)),
                if (bundle.source != null)
                  SettingsTile(title: '安装 spec', subtitle: bundle.source),
                if (bundle.installSpec != null)
                  SettingsTile(title: '可安装目标', subtitle: bundle.installSpec),
                SettingsTile(
                  title: '可卸载',
                  value: bundle.canUninstall ? '是' : '否',
                ),
                if (bundle.readOnlyReason != null)
                  SettingsTile(title: '只读原因', subtitle: bundle.readOnlyReason),
                SettingsTile(title: '插件条目', value: '${bundle.rows.length} 个'),
              ],
            ),
            if (bundle.rows.isNotEmpty) ...[
              const SectionHeader(
                '包含的插件',
                padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
              ),
              SettingsGroup(
                children: [
                  for (final row in bundle.rows)
                    SettingsTile(
                      title: row.title ?? row.entryId ?? row.moduleName,
                      subtitle: row.moduleName,
                    ),
                ],
              ),
            ],
            const SectionHeader(
              '说明',
              padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            ),
            if (_loadingDetail)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: SettingsLoading(),
              )
            else if (_detailError != null)
              SettingsGroup(
                children: [
                  SettingsTile(
                    title: '无法读取说明',
                    subtitle: _detailError,
                    onTap: _loadDetail,
                  ),
                ],
              )
            else if (_detail?.hasContent == true)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: DshMarkdownBody(
                  data: _detail!.markdown!,
                  selectable: true,
                  styleSheet: _markdownStyle(palette),
                ),
              )
            else
              SettingsGroup(
                children: const [
                  SettingsTile(
                    title: '暂无说明',
                    subtitle: '该插件没有提供 README 或详情文档。',
                  ),
                ],
              ),
            if (widget.controller
                .pluginContributionsFor(_bundle.name)
                .isNotEmpty) ...[
              const SectionHeader(
                '移动端入口',
                padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
              ),
              SettingsGroup(
                children: widget.controller
                    .pluginContributionsFor(_bundle.name)
                    .map(
                      (entry) => SettingsTile(
                        title: entry.title,
                        subtitle:
                            '${_placementLabel(entry.placement)}'
                            '${entry.bridgeUnavailable ? ' · 需要更新插件' : ''}',
                        icon: pluginIcon(entry.icon),
                        onTap: entry.bridgeUnavailable
                            ? null
                            : () => openPluginSurface(
                                context,
                                widget.controller,
                                entry,
                              ),
                      ),
                    )
                    .toList(),
              ),
            ],
            const SectionHeader(
              '配置',
              padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            ),
            SettingsGroup(
              children: [
                SettingsTile(
                  title: '插件专属设置',
                  subtitle: '该插件暂未提供原生配置。你仍然可以在 内核 Web 中修改它的专属设置。',
                  icon: Icons.tune_rounded,
                  onTap: _openWeb,
                ),
              ],
            ),
            if (bundle.canUninstall) ...[
              const SectionHeader(
                '危险操作',
                padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
              ),
              SettingsGroup(
                children: [
                  SettingsTile(
                    title: '卸载插件',
                    subtitle: '从本机 Agent profile 移除该插件并重新加载',
                    danger: true,
                    onTap: _uninstall,
                  ),
                ],
              ),
            ],
            const SizedBox(height: 22),
            Text(
              '插件以本机权限运行，可能读取工作区、网络和本机配置。只安装你信任的来源。',
              style: TextStyle(
                color: palette.faint,
                fontSize: 11.5,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _typeLabel(PluginBundle bundle) {
    if (bundle.isShipped) return '内核组件';
    if (bundle.isGateway) return '手机连接组件';
    if (bundle.official) return '官方组件';
    return '第三方插件';
  }

  String _sourceLabel(PluginBundle bundle) {
    if (bundle.isShipped) return '随内核安装';
    if (bundle.isGateway) return 'profile 依赖（APK 随包）';
    if (bundle.installed) return 'profile 依赖';
    if (bundle.isMissing) return '官方按需目录（未安装）';
    return bundle.availability;
  }

  MarkdownStyleSheet _markdownStyle(AppPalette palette) {
    return MarkdownStyleSheet(
      p: TextStyle(color: palette.text, fontSize: 13, height: 1.6).appSans,
      h1: TextStyle(
        color: palette.text,
        fontSize: 19,
        fontWeight: FontWeight.w600,
      ).appSans,
      h2: TextStyle(
        color: palette.text,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ).appSans,
      h3: TextStyle(
        color: palette.text,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ).appSans,
      a: TextStyle(
        color: palette.text,
        decoration: TextDecoration.underline,
      ).appSans,
      code: TextStyle(
        color: palette.text,
        backgroundColor: palette.surfaceMuted,
        fontSize: 12,
      ).appMono,
      codeblockDecoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
      ),
      blockquoteDecoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
      ),
      listBullet: TextStyle(color: palette.muted, fontSize: 13).appSans,
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
    );
  }
}

class _Glyph extends StatelessWidget {
  const _Glyph({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final letter = label.trim().isEmpty ? '?' : label.trim().characters.first;
    return Container(
      width: 46,
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        letter.toUpperCase(),
        style: TextStyle(
          color: palette.text,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
