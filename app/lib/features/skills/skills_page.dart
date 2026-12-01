import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/skills/skill_models.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'skill_detail_page.dart';
import 'skill_import_sheet.dart';

/// Native skill manager.
///
/// Skills live under `$DSH_HOME/skills`; DSH's bundled `skill-filesystem`
/// provider scans that directory, so saving here makes the skill available to
/// the model on the next step or in a new session without restarting Host.
class SkillsPage extends StatefulWidget {
  const SkillsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SkillsPage> createState() => _SkillsPageState();
}

class _SkillsPageState extends State<SkillsPage> {
  List<SkillSummary> _skills = const [];
  bool _loading = true;
  String? _error;
  String? _busySlug;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await controller.client.skillsList();
      final items = (result['skills'] as List?) ?? const [];
      if (!mounted) return;
      setState(() {
        _skills = items
            .whereType<Map>()
            .map((item) => SkillSummary.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _message(error);
        _loading = false;
      });
    }
  }

  String _message(Object error) {
    final text = error.toString();
    return text.replaceFirst(RegExp(r'^RpcException: '), '');
  }

  SkillSummary? _find(String slug) {
    for (final skill in _skills) {
      if (skill.slug == slug) return skill;
    }
    return null;
  }

  Future<void> _import() async {
    final slug = await SkillImportSheet.show(context, controller);
    if (!mounted) return;
    if (slug != null) {
      await _load();
      if (!mounted) return;
      final skill = _find(slug);
      if (skill != null) await _open(skill);
    }
  }

  Future<void> _create() async {
    final draft = await showDialog<({String slug, String description})>(
      context: context,
      builder: (dialogContext) => const _NewSkillDialog(),
    );
    if (draft == null || !mounted) return;
    final md = '''---
name: ${draft.slug}
description: ${draft.description}
version: 1
---

# 何时使用

在这里写清楚什么任务应该使用这个技能。

# 步骤

1. 写清第一步。

# 注意

- 写清禁止事项和验收标准。
''';
    try {
      final result = await controller.client.skillSave(skillMd: md);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final slug = (result['slug'] as String?) ?? draft.slug;
      final skill = _find(slug);
      if (skill != null) {
        await _open(skill, startEditing: true);
        if (mounted) await _load();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('新建失败：${_message(error)}')));
    }
  }

  Future<void> _open(SkillSummary skill, {bool startEditing = false}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SkillDetailPage(
          controller: controller,
          initial: skill,
          startEditing: startEditing,
        ),
      ),
    );
    // Refresh on every return: the system back gesture does not carry the
    // page's `changed` result, and a stale list hides enable/disable changes.
    if (mounted) await _load();
  }

  Future<void> _toggle(SkillSummary skill, bool enabled) async {
    if (_busySlug != null) return;
    setState(() => _busySlug = skill.slug);
    try {
      await controller.client.skillSetEnabled(skill.slug, enabled);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? '${skill.name} 已启用，下一步或新会话可用'
                : '${skill.name} 已停用，文件仍保留',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('操作失败：${_message(error)}')));
    } finally {
      if (mounted) setState(() => _busySlug = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final builtins = _skills.where((skill) => skill.builtin).toList();
    final users = _skills.where((skill) => !skill.builtin).toList();
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('技能'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            onPressed: _create,
            tooltip: '新建技能',
            icon: const Icon(Icons.add_rounded),
          ),
          IconButton(
            onPressed: _import,
            tooltip: '导入 zip',
            icon: const Icon(Icons.file_upload_outlined),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: SettingsLoading())
            : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: palette.muted, fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                        TextButton(onPressed: _load, child: const Text('重试')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    children: [
                      _intro(palette),
                      if (builtins.isNotEmpty) ...[
                        const SectionHeader(
                          '内置',
                          padding: EdgeInsets.fromLTRB(4, 20, 4, 8),
                        ),
                        for (final skill in builtins) _card(palette, skill),
                      ],
                      if (users.isNotEmpty) ...[
                        const SectionHeader(
                          '我的',
                          padding: EdgeInsets.fromLTRB(4, 20, 4, 8),
                        ),
                        for (final skill in users) _card(palette, skill),
                      ],
                      if (_skills.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: Column(
                            children: [
                              Text(
                                '还没有技能',
                                style: TextStyle(
                                  color: palette.text,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '点右上角 + 新建，或导入一个 zip 技能包',
                                style: TextStyle(
                                  color: palette.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
      ),
    );
  }

  Widget _intro(AppPalette palette) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        '技能是给模型的任务说明。启用后，模型会在需要时用 `skill` 工具按需加载，'
        '不会常驻上下文。保存或导入后，下一步或新会话生效，无需重启 Host。',
        style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
      ),
    );
  }

  Widget _card(AppPalette palette, SkillSummary skill) {
    final busy = _busySlug == skill.slug;
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(skill),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      skill.builtin
                          ? Icons.auto_awesome_outlined
                          : Icons.extension_outlined,
                      size: 17,
                      color: palette.muted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      skill.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: skill.enabled ? palette.text : palette.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (skill.valid == false)
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: SettingsBadge(
                        text: '格式错误',
                        tone: SettingsBadgeTone.danger,
                      ),
                    ),
                  if (!skill.enabled)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: SettingsBadge(text: '已停用'),
                    ),
                  Switch.adaptive(
                    value: skill.enabled,
                    activeTrackColor: palette.inverse,
                    onChanged: busy ? null : (value) => _toggle(skill, value),
                  ),
                ],
              ),
              if (skill.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 46),
                  child: Text(
                    skill.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 46),
                child: Text(
                  [
                    if (skill.valid == false && skill.error != null) skill.error!,
                    '${skill.fileCount} 个文件',
                    formatSkillBytes(skill.size),
                    formatSkillTime(skill.updatedAt),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.faint, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewSkillDialog extends StatefulWidget {
  const _NewSkillDialog();

  @override
  State<_NewSkillDialog> createState() => _NewSkillDialogState();
}

class _NewSkillDialogState extends State<_NewSkillDialog> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final slug = _name.text.trim();
    final description = _description.text.trim();
    if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(slug)) {
      setState(() => _error = '技能标识只能用小写字母、数字和连字符');
      return;
    }
    if (description.isEmpty) {
      setState(() => _error = '请填写描述');
      return;
    }
    Navigator.of(context).pop((slug: slug, description: description));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      backgroundColor: palette.surface,
      title: const Text('新建技能'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '技能标识',
                hintText: '例如 weekly-report',
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _description,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '描述',
                hintText: '一句话说明什么时候使用',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(color: palette.danger, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _submit, child: const Text('创建')),
      ],
    );
  }
}
