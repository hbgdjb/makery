import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/codegraph/codegraph_models.dart';
import '../../core/net/mobile_client.dart';
import '../../core/workspaces.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// CodeGraph master switch and per-workspace index management.
///
/// The feature is off by default. Enabling writes the MCP entry for the next
/// Host start; disabling removes it and keeps existing indexes until the user
/// explicitly deletes them.
class CodeGraphSettingsPage extends StatefulWidget {
  const CodeGraphSettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<CodeGraphSettingsPage> createState() => _CodeGraphSettingsPageState();
}

class _CodeGraphSettingsPageState extends State<CodeGraphSettingsPage> {
  AppController get controller => widget.controller;

  CodeGraphInfo _info = const CodeGraphInfo();
  final Map<String, CodeGraphStatus> _statuses = {};
  final Map<String, String> _statusErrors = {};
  final Set<String> _loadingWorkspaces = {};
  bool _loadingInfo = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    unawaited(_loadInfo());
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    if (_info.enabled && controller.connected) {
      unawaited(_loadStatuses());
    }
  }

  Future<void> _loadInfo() async {
    setState(() {
      _loadingInfo = true;
      _error = null;
    });
    try {
      final map = await controller.runtime.codeGraphInfo();
      if (!mounted) return;
      setState(() {
        _info = CodeGraphInfo.fromMap(map);
        _loadingInfo = false;
      });
      if (_info.enabled) {
        unawaited(_loadStatuses());
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _message(error);
        _loadingInfo = false;
      });
    }
  }

  Future<void> _loadStatuses() async {
    if (!_info.enabled || !controller.connected) return;
    for (final workspace in controller.workspaces) {
      if (_statuses.containsKey(workspace.path) ||
          _loadingWorkspaces.contains(workspace.path)) {
        continue;
      }
      _loadingWorkspaces.add(workspace.path);
      if (mounted) setState(() {});
      try {
        final map = await controller.client.codeGraphStatus(workspace.path);
        if (!mounted) return;
        setState(() {
          _statuses[workspace.path] = CodeGraphStatus.fromMap(map);
          _statusErrors.remove(workspace.path);
        });
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _statusErrors[workspace.path] = _message(error);
        });
      } finally {
        _loadingWorkspaces.remove(workspace.path);
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _refreshWorkspace(WorkspaceRecord workspace) async {
    _statuses.remove(workspace.path);
    _statusErrors.remove(workspace.path);
    await _loadStatuses();
  }

  Future<void> _setEnabled(bool value) async {
    if (_busy) return;
    if (value) {
      final confirmed = await _confirmEnable();
      if (!confirmed || !mounted) return;
    } else {
      final confirmed = await _confirmDisable();
      if (!confirmed || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await controller.setCodeGraphEnabled(value);
      await _loadInfo();
      if (!mounted) return;
      if (controller.runtime.status.isRunning) {
        final status = await controller.runtime.restart();
        await controller.runtime.refresh();
        if (status.isRunning) {
          await controller.startLocalMode();
        }
        await _loadInfo();
        if (!mounted) return;
        setState(() {});
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(value ? '代码图谱已启用' : '代码图谱已关闭')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('操作失败：${_message(error)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmEnable() async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('启用代码图谱？'),
            content: const Text(
              '代码图谱在本机为工作区建立符号索引，不上传代码。\n\n'
              '首次启用需要解压约 135 MB 组件；大项目建立索引会占用 CPU 和存储。'
              '索引不会自动建立，需要你在工作区中手动开始。\n\n'
              '启用后需要重启本机 Agent，当前任务会中断。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('启用并重启'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> _confirmDisable() async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('关闭代码图谱？'),
            content: const Text(
              '关闭后会停止代码图谱服务，Agent 不再看到 codegraph 工具，已有索引会保留。\n\n'
              '关闭需要重启本机 Agent，当前任务会中断。索引可在关闭后单独删除。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('关闭并重启'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _openWorkspace(WorkspaceRecord workspace) async {
    final status = _statuses[workspace.path];
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                workspace.name,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                workspace.path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 16),
              if (status != null && status.initialized) ...[
                _kv('符号', '${status.nodeCount}'),
                _kv('文件', '${status.fileCount}'),
                _kv('索引大小', _bytes(status.dbSizeBytes)),
                _kv('最后索引', _time(status.lastIndexed)),
                if (status.pending)
                  _kv(
                    '待同步',
                    '+${status.pendingAdded} ~${status.pendingModified} -${status.pendingRemoved}',
                  ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop('sync');
                  },
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('立即同步'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop('rebuild');
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重建索引'),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop('delete');
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('删除索引'),
                ),
              ] else ...[
                Text(
                  _loadingWorkspaces.contains(workspace.path)
                      ? '正在查询索引状态…'
                      : '该工作区还没有代码图谱索引。',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop('init');
                  },
                  icon: const Icon(Icons.account_tree_outlined, size: 18),
                  label: const Text('建立索引'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'init':
        await _startOperation(workspace, 'init');
      case 'sync':
        await _startOperation(workspace, 'sync');
      case 'rebuild':
        await _startOperation(workspace, 'rebuild');
      case 'delete':
        await _deleteIndex(workspace);
    }
  }

  Future<void> _startOperation(WorkspaceRecord workspace, String kind) async {
    try {
      final result = await controller.client.codeGraphStart(
        workspace.path,
        kind: kind,
      );
      final raw = result['operation'];
      if (raw is! Map) throw StateError('没有返回索引任务');
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        isDismissible: true,
        showDragHandle: true,
        builder: (_) => _CodeGraphOperationSheet(
          client: controller.client,
          initial: CodeGraphOperation.fromMap(raw),
        ),
      );
      if (mounted) await _refreshWorkspace(workspace);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法开始索引：${_message(error)}')));
    }
  }

  Future<void> _deleteIndex(WorkspaceRecord workspace) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('删除代码图谱索引？'),
            content: Text('将删除「${workspace.name}」里的 .codegraph 目录，代码文件不受影响。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await controller.client.codeGraphDelete(workspace.path);
      if (!mounted) return;
      await _refreshWorkspace(workspace);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除失败：${_message(error)}')));
    }
  }

  Future<void> _cleanupAll() async {
    final indexed = _statuses.values
        .where((status) => status.initialized)
        .map((status) => status.workspace)
        .toList();
    if (indexed.isEmpty) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('清理全部索引？'),
            content: Text(
              '将删除 ${indexed.length} 个工作区的 .codegraph 目录，代码文件不受影响。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('清理'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      for (final path in indexed) {
        await controller.client.codeGraphDelete(path);
      }
      _statuses.clear();
      await _loadStatuses();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('索引已清理')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('清理失败：${_message(error)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteComponent() async {
    if (_info.enabled) return;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('删除代码图谱组件缓存？'),
            content: const Text('将删除约 135 MB 的解压文件。下次启用时会重新解压，索引不受影响。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('删除'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await controller.runtime.deleteCodeGraphComponent();
      await _loadInfo();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('删除失败：${_message(error)}')));
    }
  }

  Future<void> _showLogs() async {
    final logs = await controller.runtime.logs(lines: 300);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('本机 Agent 日志'),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: SingleChildScrollView(
            child: SelectableText(
              logs.isEmpty ? '暂无日志' : logs,
              style: const TextStyle(
                fontSize: 11,
                fontFamily: AppFonts.mono,
                fontFamilyFallback: AppFonts.monoFallback,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _copyDiagnostics() async {
    final buffer = StringBuffer()
      ..writeln('MAKERY CodeGraph')
      ..writeln('enabled=${_info.enabled}')
      ..writeln('installed=${_info.installed}')
      ..writeln('version=${_info.version}')
      ..writeln('component=${_bytes(_info.componentBytes)}')
      ..writeln('connected=${controller.connected}');
    for (final workspace in controller.workspaces) {
      final status = _statuses[workspace.path];
      buffer.writeln(
        '${workspace.name}: ${status == null ? 'unknown' : '${status.nodeCount} nodes / ${_bytes(status.dbSizeBytes)}'}',
      );
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('诊断信息已复制')));
  }

  String _message(Object error) {
    final text = error.toString();
    return text.replaceFirst(RegExp(r'^RpcException: '), '');
  }

  String _bytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _time(String? raw) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return '-';
    final parsed = DateTime.tryParse(value)?.toLocal();
    if (parsed == null) return value;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${parsed.year}-${two(parsed.month)}-${two(parsed.day)} '
        '${two(parsed.hour)}:${two(parsed.minute)}';
  }

  Widget _kv(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 76, child: Text(label)),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final statuses = _statuses.values.toList();
    final indexBytes = statuses.fold<int>(
      0,
      (sum, status) => sum + status.dbSizeBytes,
    );
    final indexedCount = statuses.where((status) => status.initialized).length;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('代码图谱'),
        actions: [
          IconButton(
            onPressed: _loadingInfo ? null : _loadInfo,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Text(
              '为工作区建立本地符号图谱，让 Agent 一次拿到相关源码和影响范围。'
              '索引保存在工作区的 .codegraph 目录，不上传代码。',
              style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 18),
            SettingsGroup(
              children: [
                SettingsSwitchTile(
                  title: '启用代码图谱（实验）',
                  subtitle: _loadingInfo
                      ? '读取状态…'
                      : _info.enabled
                      ? '已启用 · 随本机 Agent 启动'
                      : '已关闭 · 不启动本地索引服务',
                  icon: Icons.account_tree_outlined,
                  value: _info.enabled,
                  busy: _busy,
                  onChanged: _busy ? null : _setEnabled,
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: palette.danger, fontSize: 12),
              ),
            ],
            if (_info.enabled) ...[
              const SectionHeader('工作区索引'),
              SettingsGroup(
                children: [
                  for (final workspace in controller.workspaces)
                    _workspaceTile(workspace),
                  if (controller.workspaces.isEmpty)
                    SettingsTile(
                      title: '还没有工作区',
                      subtitle: '先到「工作区与存储」新建一个目录',
                      icon: Icons.folder_outlined,
                    ),
                ],
              ),
              const SectionHeader('存储'),
              SettingsGroup(
                children: [
                  SettingsTile(
                    title: '索引占用',
                    subtitle: '$indexedCount 个工作区已索引',
                    value: _bytes(indexBytes),
                    icon: Icons.storage_rounded,
                  ),
                  SettingsTile(
                    title: '清理全部索引',
                    subtitle: '只删除 .codegraph，不动代码文件',
                    icon: Icons.delete_sweep_outlined,
                    onTap: indexedCount == 0 || _busy ? null : _cleanupAll,
                  ),
                  SettingsTile(
                    title: '组件缓存',
                    subtitle: 'CodeGraph ${_info.version}',
                    value: _bytes(_info.componentBytes),
                    icon: Icons.memory_rounded,
                    onTap: _info.installed && !_busy ? _deleteComponent : null,
                  ),
                ],
              ),
            ] else ...[
              const SectionHeader('关于'),
              SettingsGroup(
                children: [
                  SettingsTile(
                    title: '本地运行',
                    subtitle: '索引和查询都在本机完成，不上传代码',
                    icon: Icons.lock_outline_rounded,
                  ),
                  SettingsTile(
                    title: '组件缓存',
                    subtitle: _info.installed
                        ? '已解压 · 启用后可直接使用'
                        : '启用后首次启动时解压约 135 MB',
                    value: _bytes(_info.componentBytes),
                    icon: Icons.memory_rounded,
                    onTap: _info.installed && !_busy ? _deleteComponent : null,
                  ),
                ],
              ),
            ],
            const SectionHeader('诊断'),
            SettingsGroup(
              children: [
                SettingsTile(
                  title: 'CodeGraph 版本',
                  value: _info.version.isEmpty ? '-' : _info.version,
                  icon: Icons.info_outline_rounded,
                ),
                SettingsTile(
                  title: '复制诊断信息',
                  icon: Icons.copy_rounded,
                  onTap: _copyDiagnostics,
                ),
                SettingsTile(
                  title: '查看 Host 日志',
                  icon: Icons.article_outlined,
                  onTap: _showLogs,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _workspaceTile(WorkspaceRecord workspace) {
    final status = _statuses[workspace.path];
    final error = _statusErrors[workspace.path];
    final loading = _loadingWorkspaces.contains(workspace.path);
    final subtitle =
        error ??
        (loading
            ? '查询中…'
            : status == null
            ? '点击查看索引'
            : status.initialized
            ? '${status.nodeCount} 符号 · ${status.fileCount} 文件 · ${_bytes(status.dbSizeBytes)}'
            : '未建立索引');
    return SettingsTile(
      title: workspace.name,
      subtitle: subtitle,
      icon: Icons.folder_outlined,
      value: status?.initialized == true ? '已索引' : null,
      onTap: _busy ? null : () => _openWorkspace(workspace),
    );
  }
}

class _CodeGraphOperationSheet extends StatefulWidget {
  const _CodeGraphOperationSheet({required this.client, required this.initial});

  final MobileClient client;
  final CodeGraphOperation initial;

  @override
  State<_CodeGraphOperationSheet> createState() =>
      _CodeGraphOperationSheetState();
}

class _CodeGraphOperationSheetState extends State<_CodeGraphOperationSheet> {
  late CodeGraphOperation _operation = widget.initial;
  Timer? _timer;
  bool _cancelling = false;

  @override
  void initState() {
    super.initState();
    if (_operation.running) {
      _timer = Timer.periodic(const Duration(milliseconds: 700), (_) {
        unawaited(_poll());
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    try {
      final result = await widget.client.codeGraphOperation(_operation.id);
      final raw = result['operation'];
      if (!mounted || raw is! Map) return;
      setState(() => _operation = CodeGraphOperation.fromMap(raw));
      if (!_operation.running) {
        _timer?.cancel();
        _timer = null;
      }
    } catch (_) {
      // The connection may drop while a long index runs; keep the last state.
    }
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    try {
      await widget.client.codeGraphCancel(_operation.id);
    } catch (_) {
      // The operation may have finished between the tap and the request.
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  String get _phaseLabel => switch (_operation.phase) {
    'starting' => '准备中',
    'scanning' => '扫描文件',
    'parsing' => '解析代码',
    'resolving' => '解析引用',
    'linking' => '连接动态调用',
    'writing' => '写入索引',
    'done' => '完成',
    'cancelling' => '正在取消',
    _ => _operation.phase.isEmpty ? '运行中' : _operation.phase,
  };

  String get _kindLabel => switch (_operation.kind) {
    'init' => '建立索引',
    'sync' => '同步索引',
    'rebuild' => '重建索引',
    _ => '索引任务',
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final log = _operation.log.length > 12
        ? _operation.log.sublist(_operation.log.length - 12)
        : _operation.log;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          4,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _kindLabel,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              _operation.workspace,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
            const SizedBox(height: 16),
            if (_operation.running) ...[
              const LinearProgressIndicator(minHeight: 3),
              const SizedBox(height: 10),
            ],
            Text(
              '$_phaseLabel${_operation.running ? '…' : ''}',
              style: TextStyle(color: palette.text, fontSize: 14),
            ),
            if (_operation.message.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _operation.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.muted, fontSize: 11.5),
              ),
            ],
            if (log.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(maxHeight: 150),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    log.join('\n'),
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.4,
                      fontFamily: AppFonts.mono,
                      fontFamilyFallback: AppFonts.monoFallback,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (_operation.running)
              OutlinedButton.icon(
                onPressed: _cancelling ? null : _cancel,
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: Text(_cancelling ? '正在取消…' : '取消任务'),
              )
            else
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  _operation.state == 'succeeded'
                      ? '完成'
                      : _operation.state == 'cancelled'
                      ? '已取消'
                      : '关闭',
                ),
              ),
            if (_operation.running) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('后台运行'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
