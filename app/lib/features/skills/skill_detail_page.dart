import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app_controller.dart';
import '../../core/skills/skill_archive.dart';
import '../../core/skills/skill_models.dart';
import '../../ui/markdown_math.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Skill detail: read, edit SKILL.md, inspect files, toggle, export, delete.
class SkillDetailPage extends StatefulWidget {
  const SkillDetailPage({
    super.key,
    required this.controller,
    required this.initial,
    this.startEditing = false,
  });

  final AppController controller;
  final SkillSummary initial;
  final bool startEditing;

  @override
  State<SkillDetailPage> createState() => _SkillDetailPageState();
}

class _SkillDetailPageState extends State<SkillDetailPage> {
  late String _slug = widget.initial.slug;
  late final TextEditingController _editor = TextEditingController();
  SkillDetail? _detail;
  bool _loading = true;
  bool _editing = false;
  bool _saving = false;
  bool _busy = false;
  bool _changed = false;
  String? _error;

  AppController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _editing = widget.startEditing;
    unawaited(_load());
  }

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  String _message(Object error) {
    final text = error.toString();
    return text.replaceFirst(RegExp(r'^RpcException: '), '');
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = SkillDetail.fromJson(
        await controller.client.skillRead(_slug),
      );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _slug = detail.summary.slug;
        _editor.text = detail.skillMd;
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

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await controller.client.skillSave(
        slug: _slug,
        skillMd: _editor.text,
      );
      if (!mounted) return;
      final newSlug = (result['slug'] as String?) ?? _slug;
      setState(() {
        _slug = newSlug;
        _editing = false;
        _changed = true;
      });
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存；下一步或新会话生效')));
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggle(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await controller.client.skillSetEnabled(_slug, enabled);
      if (!mounted) return;
      _changed = true;
      if (!_editing) await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(enabled ? '已启用' : '已停用，文件仍保留')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('操作失败：${_message(error)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await controller.client.skillExport(_slug);
      final entries = ((result['entries'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final bytes = encodeSkillZip(entries);
      final path = await FilePicker.saveFile(
        dialogTitle: '导出技能',
        fileName: '$_slug.zip',
        bytes: bytes,
        type: FileType.custom,
        allowedExtensions: const ['zip'],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(path == null ? '已取消导出' : '已导出到 $path')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出失败：${_message(error)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('删除 $_slug'),
        content: const Text('删除会移除技能目录，无法撤销。只想暂时禁用时请使用开关。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await controller.client.skillDelete(_slug);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除失败：${_message(error)}')));
    }
  }

  void _previewFile(SkillFileInfo file) {
    final text = file.text;
    if (text == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${file.path} 是二进制或过大文件（${formatSkillBytes(file.size)}），无法预览',
          ),
        ),
      );
      return;
    }
    final palette = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.82,
        child: Container(
          decoration: BoxDecoration(
            color: palette.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          file.path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                    child: SelectableText(
                      text,
                      style: TextStyle(
                        color: palette.text,
                        fontFamily: AppFonts.mono,
                        fontFamilyFallback: AppFonts.monoFallback,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final summary = _detail?.summary ?? widget.initial;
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
        title: Text(summary.name),
        actions: [
          if (_editing)
            TextButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '保存中…' : '保存'),
            )
          else
            IconButton(
              onPressed: _loading
                  ? null
                  : () {
                      setState(() {
                        _editor.text = _detail?.skillMd ?? '';
                        _editing = true;
                      });
                    },
              tooltip: '编辑 SKILL.md',
              icon: const Icon(Icons.edit_outlined),
            ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'export') unawaited(_export());
              if (value == 'delete') unawaited(_delete());
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'export', child: Text('导出 zip')),
              PopupMenuItem(value: 'delete', child: Text('删除技能')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: SettingsLoading())
            : _error != null && _detail == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                children: [
                  _header(palette, summary),
                  const SizedBox(height: 10),
                  _enableCard(palette, summary),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    _errorBar(palette, _error!),
                  ],
                  const SectionHeader(
                    'SKILL.md',
                    padding: EdgeInsets.fromLTRB(4, 20, 4, 8),
                  ),
                  _editing ? _editorCard(palette) : _markdownCard(palette),
                  const SectionHeader(
                    '文件',
                    padding: EdgeInsets.fromLTRB(4, 20, 4, 8),
                  ),
                  _fileCard(palette),
                ],
              ),
      ),
    );
  }

  Widget _header(AppPalette palette, SkillSummary summary) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  summary.name,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (summary.builtin)
                const SettingsBadge(text: '内置')
              else
                const SettingsBadge(text: '我的'),
              const SizedBox(width: 6),
              if (!summary.enabled) const SettingsBadge(text: '已停用'),
            ],
          ),
          if (summary.description.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              summary.description,
              style: TextStyle(
                color: palette.muted,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 9),
          Text(
            [
              'ID: ${summary.slug}',
              if (summary.version != null) '版本 ${summary.version}',
              '${summary.fileCount} 个文件',
              formatSkillBytes(summary.size),
              formatSkillTime(summary.updatedAt),
            ].join(' · '),
            style: TextStyle(color: palette.faint, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _enableCard(AppPalette palette, SkillSummary summary) {
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: SwitchListTile.adaptive(
        value: summary.enabled,
        activeTrackColor: palette.inverse,
        onChanged: _busy ? null : _toggle,
        title: Text(
          summary.enabled ? '已启用' : '已停用',
          style: TextStyle(color: palette.text, fontSize: 14),
        ),
        subtitle: Text(
          summary.enabled ? '模型可以在需要时加载这个技能' : '目录已移出扫描范围，文件仍保留',
          style: TextStyle(color: palette.muted, fontSize: 11.5),
        ),
      ),
    );
  }

  Widget _errorBar(AppPalette palette, String error) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        error,
        style: TextStyle(color: palette.danger, fontSize: 12, height: 1.45),
      ),
    );
  }

  Widget _markdownCard(AppPalette palette) {
    final body = skillMarkdownBody(_detail?.skillMd ?? '');
    if (body.isEmpty) {
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '正文为空，点右上角编辑补充说明',
          style: TextStyle(color: palette.muted, fontSize: 12),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: DshMarkdownBody(
        data: body,
        styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
          p: TextStyle(color: palette.text, fontSize: 13, height: 1.55).appSans,
          h1: TextStyle(
            color: palette.text,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ).appSans,
          h2: TextStyle(
            color: palette.text,
            fontSize: 16,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ).appSans,
          h3: TextStyle(
            color: palette.text,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ).appSans,
          code: TextStyle(
            color: palette.text,
            backgroundColor: palette.surfaceMuted,
            fontSize: 12,
          ).appMono,
          blockquoteDecoration: BoxDecoration(
            color: palette.surfaceMuted,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    );
  }

  Widget _editorCard(AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: TextField(
            controller: _editor,
            minLines: 14,
            maxLines: null,
            keyboardType: TextInputType.multiline,
            style: TextStyle(
              color: palette.text,
              fontFamily: AppFonts.mono,
              fontFamilyFallback: AppFonts.monoFallback,
              fontSize: 12.5,
              height: 1.5,
            ),
            decoration: InputDecoration(
              border: InputBorder.none,
              hintText: '---\nname: my-skill\ndescription: 什么时候使用\n---\n',
              hintStyle: TextStyle(color: palette.faint, fontSize: 12.5),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'frontmatter 的 name 使用小写字母、数字和连字符；改名会自动迁移目录。',
          style: TextStyle(color: palette.faint, fontSize: 11),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            TextButton(
              onPressed: _saving
                  ? null
                  : () {
                      setState(() {
                        _editing = false;
                        _error = null;
                      });
                    },
              child: const Text('取消'),
            ),
            const Spacer(),
            FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: palette.inverse,
                foregroundColor: palette.onInverse,
              ),
              child: Text(_saving ? '保存中…' : '保存'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _fileCard(AppPalette palette) {
    final files = _detail?.files ?? const <SkillFileInfo>[];
    if (files.isEmpty) {
      return Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '还没有文件',
          style: TextStyle(color: palette.muted, fontSize: 12),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          for (var index = 0; index < files.length; index++) ...[
            if (index > 0)
              Divider(height: 0.6, thickness: 0.6, color: palette.hairline),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => _previewFile(files[index]),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 11, 14, 11),
                child: Row(
                  children: [
                    Icon(
                      files[index].path.endsWith('.md')
                          ? Icons.description_outlined
                          : Icons.insert_drive_file_outlined,
                      size: 17,
                      color: palette.muted,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        files[index].path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.text, fontSize: 13),
                      ),
                    ),
                    Text(
                      files[index].text == null
                          ? formatSkillBytes(files[index].size)
                          : '查看',
                      style: TextStyle(color: palette.faint, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
