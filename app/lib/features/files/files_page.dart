import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../app_controller.dart';
import '../../core/models.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'html_preview.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({
    super.key,
    required this.controller,
    required this.sessionId,
    required this.title,
  });

  final AppController controller;
  final String sessionId;
  final String title;

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  final List<String> _stack = [];
  WorkspaceListing? _listing;
  bool _loading = true;
  String? _error;
  String _downloading = '';

  String get _path => _stack.isEmpty ? '.' : _stack.join('/');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final listing = await widget.controller.client.listFiles(
        widget.sessionId,
        _path,
      );
      if (!mounted) return;
      setState(() {
        _listing = listing;
        _loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _error = exception.toString();
        _loading = false;
      });
    }
  }

  void _openDirectory(WorkspaceEntry entry) {
    setState(() => _stack.add(entry.name));
    _load();
  }

  void _goUp() {
    if (_stack.isEmpty) return;
    setState(() => _stack.removeLast());
    _load();
  }

  Future<void> _openFile(WorkspaceEntry entry) async {
    final lower = entry.name.toLowerCase();
    if (isHtmlPreviewPath(entry.name)) {
      final error = await openWorkspaceHtmlPreview(
        controller: widget.controller,
        sessionId: widget.sessionId,
        path: entry.path,
        title: entry.name,
      );
      if (error == null || !mounted) return;
      _snack('网页预览失败：$error');
      // Fall through to the text dialog so a broken page is still inspectable.
    }
    final textual = RegExp(
      r'\.(md|txt|json|ya?ml|toml|ini|csv|log|dart|kt|java|ts|tsx|js|jsx|py|rs|go|c|h|cpp|html|css|xml|sh|ps1)$',
    ).hasMatch(lower);
    if (textual) {
      try {
        final result = await widget.controller.client.readFile(
          widget.sessionId,
          entry.path,
        );
        final text = (result['text'] as String?) ?? '';
        if (!mounted) return;
        final palette = context.palette;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: palette.surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
            title: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.text,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: SelectableText(
                  text.isEmpty ? '（空文件）' : text,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 12,
                    height: 1.45,
                    fontFamily: AppFonts.mono,
                    fontFamilyFallback: AppFonts.monoFallback,
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('关闭', style: TextStyle(color: palette.accent)),
              ),
            ],
          ),
        );
      } catch (exception) {
        _snack('读取失败：$exception');
      }
      return;
    }
    await _download(entry);
  }

  Future<void> _download(WorkspaceEntry entry) async {
    setState(() => _downloading = entry.name);
    try {
      final bytes = await widget.controller.client.downloadFile(
        widget.sessionId,
        entry.path,
      );
      final dir = await getApplicationDocumentsDirectory();
      final target = Directory(
        '${dir.path}${Platform.pathSeparator}dsh-mobile-downloads',
      );
      await target.create(recursive: true);
      final file = File('${target.path}${Platform.pathSeparator}${entry.name}');
      await file.writeAsBytes(bytes);
      if (!mounted) return;
      _snack('已保存到 ${file.path}');
    } catch (exception) {
      _snack('下载失败：$exception');
    } finally {
      if (mounted) setState(() => _downloading = '');
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final entries = [...(_listing?.entries ?? const <WorkspaceEntry>[])];
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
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
                    tooltip: _stack.isEmpty ? '返回' : '上一级',
                    onPressed: _stack.isEmpty
                        ? () => Navigator.of(context).pop()
                        : _goUp,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '工作区文件',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _path == '.' ? '/' : '/$_path',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11,
                            fontFamily: AppFonts.mono,
                            fontFamilyFallback: AppFonts.monoFallback,
                          ),
                        ),
                      ],
                    ),
                  ),
                  CircleIconButton(
                    icon: Icons.refresh_rounded,
                    iconSize: 19,
                    tooltip: '刷新',
                    onPressed: _load,
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? Center(
                      child: CircularProgressIndicator(color: palette.accent),
                    )
                  : _error != null
                  ? EmptyState(
                      icon: Icons.folder_off_outlined,
                      title: '无法读取目录',
                      subtitle: _error,
                      action: FilledButton.tonal(
                        onPressed: _load,
                        child: const Text('重试'),
                      ),
                    )
                  : RefreshIndicator(
                      color: palette.accent,
                      backgroundColor: palette.surface,
                      onRefresh: _load,
                      child: entries.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: const [
                                SizedBox(
                                  height: 420,
                                  child: EmptyState(title: '空目录'),
                                ),
                              ],
                            )
                          : ListView.builder(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(0, 6, 0, 24),
                              itemCount: entries.length,
                              itemBuilder: (context, index) =>
                                  _fileRow(palette, entries[index]),
                            ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fileRow(AppPalette palette, WorkspaceEntry entry) {
    final downloading = _downloading == entry.name;
    return InkWell(
      onTap: downloading
          ? null
          : () => entry.isDirectory ? _openDirectory(entry) : _openFile(entry),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                entry.isDirectory
                    ? Icons.folder_rounded
                    : Icons.description_outlined,
                size: 19,
                color: entry.isDirectory ? palette.accent : palette.muted,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Text(
                entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 10),
            if (downloading)
              SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: palette.accent,
                ),
              )
            else if (entry.isDirectory)
              Icon(Icons.chevron_right_rounded, size: 19, color: palette.faint)
            else
              Text(
                entry.size == null ? '' : _formatBytes(entry.size!),
                style: TextStyle(color: palette.faint, fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
