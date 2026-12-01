import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app_controller.dart';
import '../../core/plugins/plugin_models.dart';
import '../../core/plugins/plugin_repository.dart';
import '../../ui/markdown_math.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'plugin_install_flow_page.dart';

/// Market entry detail: metadata, compatibility, README, install/update.
class PluginCatalogDetailPage extends StatefulWidget {
  const PluginCatalogDetailPage({
    super.key,
    required this.controller,
    required this.repository,
    required this.indexUrl,
    required this.indexTitle,
    required this.entry,
  });

  final AppController controller;
  final PluginRepository repository;
  final String indexUrl;
  final String indexTitle;
  final PluginCatalogEntry entry;

  @override
  State<PluginCatalogDetailPage> createState() =>
      _PluginCatalogDetailPageState();
}

class _PluginCatalogDetailPageState extends State<PluginCatalogDetailPage> {
  PluginDetailDocument? _detail;
  bool _loadingDetail = true;
  String? _detailError;
  bool _busy = false;

  PluginCatalogEntry get _entry => widget.entry;
  PluginCatalogVersion? get _version => _entry.defaultVersionInfo;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    final version = _version;
    if (version == null) {
      setState(() => _loadingDetail = false);
      return;
    }
    setState(() {
      _loadingDetail = true;
      _detailError = null;
    });
    try {
      final detail = await widget.repository.entryDetail(
        url: widget.indexUrl,
        name: _entry.name,
        version: version.version,
      );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loadingDetail = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _detailError = PluginFailure.from(exception).friendlyMessage;
        _loadingDetail = false;
      });
    }
  }

  Future<void> _installOrUpdate() async {
    final version = _version;
    if (version == null || _busy) return;
    if (!version.compatible) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('该版本与当前运行时不兼容')));
      return;
    }
    final update = _entry.hasUpdate;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(update ? '更新插件' : '安装插件'),
        content: Text(
          update
              ? '将把 ${_entry.name} 更新到 ${version.version}。'
                    '更新由本机 Agent 执行，完成后插件会重新加载，连接可能短暂中断。'
              : '将从 ${widget.indexTitle} 安装 ${_entry.name}@${version.version}。'
                    '插件以本机权限运行，只安装你信任的来源。'
                    '安装由本机 Agent 执行，完成后插件会加载，连接可能短暂中断。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(update ? '更新' : '安装'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final spec = version.spec ?? '${_entry.name}@${version.version}';
    final registry = version.registry;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginInstallFlowPage(
          controller: widget.controller,
          repository: widget.repository,
          kind: update ? 'update' : 'install',
          title: update ? '更新插件' : '安装插件',
          target: '${_entry.name}@${version.version}',
          start: () => update
              ? widget.repository.update(
                  name: _entry.name,
                  version: version.version,
                )
              : widget.repository.install(
                  spec: spec,
                  registry: registry,
                  expectedName: _entry.name,
                  expectedVersion: version.version,
                ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (changed == true) {
      Navigator.of(context).pop(true);
    } else {
      await _loadDetail();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final version = _version;
    final canAct =
        version != null &&
        version.compatible &&
        !_entry.isInstalled &&
        _entry.installationStatus != 'provided';
    final canUpdate =
        _entry.hasUpdate &&
        version?.compatible == true &&
        _entry.installationStatus != 'provided';
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        title: const Text('插件详情'),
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
                  Text(
                    _entry.title,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _entry.name,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 11.5,
                      fontFamily: AppFonts.mono,
                      fontFamilyFallback: AppFonts.monoFallback,
                    ),
                  ),
                  if (version != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      'v${version.version}',
                      style: TextStyle(color: palette.faint, fontSize: 11.5),
                    ),
                  ],
                  if (_entry.description != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _entry.description!,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 13,
                        height: 1.55,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (_entry.isProvided)
                        const SettingsBadge(text: '随运行时内置')
                      else if (_entry.isOtherVersion)
                        const SettingsBadge(text: '已安装其他版本')
                      else if (_entry.isInstalled)
                        const SettingsBadge(
                          text: '已安装',
                          tone: SettingsBadgeTone.success,
                        ),
                      if (_entry.hasUpdate) const SettingsBadge(text: '可更新'),
                      if (version != null && !version.compatible)
                        const SettingsBadge(
                          text: '不兼容',
                          tone: SettingsBadgeTone.danger,
                        ),
                      if (_entry.author != null)
                        SettingsBadge(text: _entry.author!),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: (canAct || canUpdate) && !_busy
                          ? _installOrUpdate
                          : null,
                      child: Text(
                        _busy
                            ? '处理中…'
                            : canUpdate
                            ? '更新到 v${version?.version ?? ''}'
                            : _entry.isProvided
                            ? '随运行时内置'
                            : _entry.isOtherVersion
                            ? '已安装其他版本'
                            : _entry.isInstalled
                            ? '已安装'
                            : version == null
                            ? '没有可安装版本'
                            : !version.compatible
                            ? '与当前运行时不兼容'
                            : '安装 v${version.version}',
                      ),
                    ),
                  ),
                  if (version != null && !version.compatible) ...[
                    const SizedBox(height: 10),
                    Text(
                      '需要 ${version.runtimeVersion ?? '其他内核版本'}'
                      '${version.requirements.isEmpty ? '' : ' · ${version.requirements.entries.map((entry) => '${entry.key} ${entry.value}').join('，')}'}',
                      style: TextStyle(
                        color: palette.danger,
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SectionHeader(
              '来源',
              padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            ),
            SettingsGroup(
              children: [
                SettingsTile(title: '索引', subtitle: widget.indexUrl),
                if (_entry.author != null)
                  SettingsTile(title: '作者', value: _entry.author),
                if (_entry.homepage != null)
                  SettingsTile(title: '主页', subtitle: _entry.homepage),
                if (_entry.repositoryUrl != null)
                  SettingsTile(title: '仓库', subtitle: _entry.repositoryUrl),
                if (version?.publishTimestamp != null)
                  SettingsTile(
                    title: '发布时间',
                    value: _publishedLabel(version!.publishTimestamp!),
                  ),
              ],
            ),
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
            const SizedBox(height: 22),
            Text(
              '插件内容来自第三方索引，不是官方指令。安装前请确认来源可信。',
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

  String _publishedLabel(int seconds) {
    final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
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
