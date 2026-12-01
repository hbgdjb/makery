import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/net/protocol.dart';
import '../../core/skills/skill_archive.dart';
import '../../core/skills/skill_models.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Pick a `.zip`, preview its files, then install it through `skills.install`.
class SkillImportSheet extends StatefulWidget {
  const SkillImportSheet({super.key, required this.controller});

  final AppController controller;

  static Future<String?> show(BuildContext context, AppController controller) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: SkillImportSheet(controller: controller),
      ),
    );
  }

  @override
  State<SkillImportSheet> createState() => _SkillImportSheetState();
}

class _SkillImportSheetState extends State<SkillImportSheet> {
  SkillPackage? _package;
  SkillValidation? _validation;
  String? _error;
  String? _fileName;
  bool _picking = false;
  bool _installing = false;

  AppController get controller => widget.controller;

  String _message(Object error) {
    if (error is RpcException) return error.message;
    if (error is SkillImportException) return error.message;
    return error.toString();
  }

  Future<void> _pick() async {
    if (_picking || _installing) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) {
        if (mounted) setState(() => _picking = false);
        return;
      }
      final picked = result.files.single;
      Uint8List? bytes = picked.bytes;
      if (bytes == null && picked.path != null) {
        bytes = await File(picked.path!).readAsBytes();
      }
      if (bytes == null) throw SkillImportException('无法读取所选文件');
      final package = decodeSkillZip(bytes);
      final validation = SkillValidation.fromJson(
        await controller.client.skillValidate(package.entries),
      );
      if (!mounted) return;
      setState(() {
        _package = package;
        _validation = validation;
        _fileName = picked.name;
        _picking = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _message(error);
        _picking = false;
      });
    }
  }

  Future<void> _install() async {
    final package = _package;
    if (package == null || _installing) return;
    if (_validation != null && !_validation!.ok) return;
    setState(() {
      _installing = true;
      _error = null;
    });
    try {
      final result = await controller.client.skillInstall(package.entries);
      if (!mounted) return;
      Navigator.of(context).pop(result['slug'] as String?);
    } catch (error) {
      if (!mounted) return;
      if (error is RpcException && error.code == 'CONFLICT') {
        setState(() => _installing = false);
        final overwrite = await _confirmOverwrite();
        if (overwrite == true) {
          setState(() => _installing = true);
          try {
            final result = await controller.client.skillInstall(
              package.entries,
              overwrite: true,
            );
            if (!mounted) return;
            Navigator.of(context).pop(result['slug'] as String?);
            return;
          } catch (retryError) {
            if (!mounted) return;
            setState(() {
              _installing = false;
              _error = _message(retryError);
            });
            return;
          }
        }
        return;
      }
      setState(() {
        _installing = false;
        _error = _message(error);
      });
    }
  }

  Future<bool?> _confirmOverwrite() {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('覆盖已有技能？'),
        content: Text(
          '技能 ${_validation?.preview?.slug ?? ''} 已经存在。覆盖会替换原有文件，无法撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('覆盖'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final preview = _validation?.preview;
    final canInstall =
        _package != null && (_validation?.ok ?? false) && !_installing;
    return Container(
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
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '导入技能',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _fileName ?? '选择一个 .zip 技能包',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _installing
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                children: [
                  _notice(palette),
                  const SizedBox(height: 14),
                  if (_picking)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: Center(child: SettingsLoading()),
                    )
                  else if (_package == null)
                    _picker(palette)
                  else ...[
                    if (preview != null) _previewCard(palette, preview),
                    if (_validation != null && !_validation!.ok)
                      _errors(palette, _validation!.errors),
                    if (_error != null) _errorBar(palette, _error!),
                    const SizedBox(height: 12),
                    _fileList(palette),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _installing ? null : _pick,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                      label: const Text('换一个文件'),
                    ),
                  ],
                  if (_error != null && _package == null)
                    _errorBar(palette, _error!),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: canInstall ? _install : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inverse,
                    foregroundColor: palette.onInverse,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                  ),
                  child: Text(_installing ? '正在安装…' : '安装到本机'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice(AppPalette palette) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 18, color: palette.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '技能会指示模型执行命令。只导入可信来源；安装后仍需在新会话里由模型按需加载，'
              '不会自动执行。单个技能最多 100 个文件、2 MB。',
              style: TextStyle(color: palette.muted, fontSize: 12, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _picker(AppPalette palette) {
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: _picking ? null : _pick,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
          child: Column(
            children: [
              Icon(Icons.folder_zip_outlined, size: 34, color: palette.muted),
              const SizedBox(height: 12),
              Text(
                '选择技能压缩包',
                style: TextStyle(color: palette.text, fontSize: 15),
              ),
              const SizedBox(height: 5),
              Text(
                '支持 SKILL.md 在根目录，或外层包一层文件夹',
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _previewCard(AppPalette palette, SkillPreview preview) {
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
                  preview.name,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SettingsBadge(text: preview.slug),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            preview.description,
            style: TextStyle(color: palette.muted, fontSize: 12.5, height: 1.5),
          ),
          const SizedBox(height: 10),
          Text(
            '${preview.fileCount} 个文件 · ${formatSkillBytes(preview.totalBytes)}',
            style: TextStyle(color: palette.faint, fontSize: 11.5),
          ),
          for (final warning in preview.warnings) ...[
            const SizedBox(height: 6),
            Text(
              warning,
              style: TextStyle(color: palette.muted, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _errors(AppPalette palette, List<String> errors) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.danger.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '这个包不能导入',
            style: TextStyle(color: palette.danger, fontSize: 13),
          ),
          const SizedBox(height: 6),
          for (final error in errors)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '· $error',
                style: TextStyle(color: palette.muted, fontSize: 12, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }

  Widget _errorBar(AppPalette palette, String error) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: palette.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              error,
              style: TextStyle(color: palette.danger, fontSize: 12, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fileList(AppPalette palette) {
    final files = _validation?.preview?.files ?? const <SkillFileInfo>[];
    if (files.isEmpty) return const SizedBox.shrink();
    final shown = files.take(60).toList();
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          for (var index = 0; index < shown.length; index++) ...[
            if (index > 0)
              Divider(height: 0.6, thickness: 0.6, color: palette.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Icon(
                    shown[index].path.endsWith('.md')
                        ? Icons.description_outlined
                        : Icons.insert_drive_file_outlined,
                    size: 16,
                    color: palette.muted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      shown[index].path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.text, fontSize: 12.5),
                    ),
                  ),
                  Text(
                    formatSkillBytes(shown[index].size),
                    style: TextStyle(color: palette.faint, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
          if (files.length > shown.length)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: Text(
                '还有 ${files.length - shown.length} 个文件…',
                style: TextStyle(color: palette.faint, fontSize: 11.5),
              ),
            ),
        ],
      ),
    );
  }
}
