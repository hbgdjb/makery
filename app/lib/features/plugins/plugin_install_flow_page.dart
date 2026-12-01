import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/plugins/plugin_models.dart';
import '../../core/plugins/plugin_repository.dart';
import '../../core/runtime/runtime_controller.dart';
import '../../ui/theme.dart';

/// Full-screen progress for install, update and uninstall operations.
///
/// The operation lives in the gateway; this page starts it, polls its snapshot,
/// and offers cancel/restart. It never writes the profile itself.
class PluginInstallFlowPage extends StatefulWidget {
  const PluginInstallFlowPage({
    super.key,
    required this.controller,
    required this.repository,
    required this.kind,
    required this.title,
    required this.target,
    required this.start,
  });

  final AppController controller;
  final PluginRepository repository;
  final String kind; // install | update | uninstall
  final String title;
  final String target;
  final Future<PluginOperation> Function() start;

  @override
  State<PluginInstallFlowPage> createState() => _PluginInstallFlowPageState();
}

class _PluginInstallFlowPageState extends State<PluginInstallFlowPage> {
  PluginOperation? _operation;
  String? _error;
  bool _starting = true;
  bool _polling = false;
  bool _cancelling = false;
  bool _restarting = false;
  Timer? _timer;
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  bool _changed = false;
  int _missingPolls = 0;

  @override
  void initState() {
    super.initState();
    _eventSubscription = widget.controller.client.events.listen(_onClientEvent);
    _run();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _eventSubscription?.cancel();
    super.dispose();
  }

  String _message(Object error) => PluginFailure.from(error).friendlyMessage;

  void _onClientEvent(Map<String, dynamic> event) {
    if (event['event'] != 'plugin.operation') return;
    final data = event['data'];
    if (data is! Map) return;
    final operation = PluginOperation.fromMap(data);
    final current = _operation;
    if (current != null &&
        operation.operationId.isNotEmpty &&
        operation.operationId != current.operationId) {
      return;
    }
    if (!mounted) return;
    setState(() => _operation = operation);
    if (operation.isDone) {
      _timer?.cancel();
      if (operation.succeeded) _changed = true;
    }
  }

  Future<void> _run() async {
    _timer?.cancel();
    setState(() {
      _starting = true;
      _error = null;
      _operation = null;
      _missingPolls = 0;
    });
    try {
      final operation = await widget.start();
      if (!mounted) return;
      setState(() {
        _operation = operation;
        _starting = false;
      });
      if (!operation.isRunning && operation.succeeded) _changed = true;
      _schedulePolling();
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _error = _message(exception);
        _starting = false;
      });
    }
  }

  void _schedulePolling() {
    final operation = _operation;
    if (operation == null || !operation.isRunning) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 700), (_) {
      unawaited(_poll());
    });
  }

  Future<void> _poll() async {
    final operation = _operation;
    if (operation == null || _polling) return;
    _polling = true;
    try {
      final next = await widget.repository.operation(operation.operationId);
      if (!mounted) return;
      if (next != null) {
        _missingPolls = 0;
        setState(() => _operation = next);
        if (!next.isRunning) {
          _timer?.cancel();
          if (next.succeeded) _changed = true;
        }
      } else {
        _missingPolls += 1;
        if (_missingPolls >= 3) {
          _timer?.cancel();
          setState(() {
            _error = 'Host 已重启或操作状态丢失；请检查插件列表，必要时重启本机 Agent。';
          });
        }
      }
    } catch (_) {
      // Transient polling failures are retried on the next tick.
    } finally {
      _polling = false;
    }
  }

  Future<void> _cancel() async {
    final operation = _operation;
    if (operation == null || _cancelling) return;
    setState(() => _cancelling = true);
    try {
      final status = await widget.repository.cancel(operation.operationId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == 'too-late'
                ? '操作已进入应用阶段，无法取消'
                : status == 'cancelled'
                ? '正在取消…'
                : '没有可取消的操作',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('取消失败：${_message(exception)}')));
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  Future<void> _restart() async {
    if (_restarting) return;
    setState(() => _restarting = true);
    try {
      final status = await widget.controller.runtime.restart();
      if (status.state != RuntimeState.running) {
        throw StateError(status.message ?? 'Host 未进入运行状态');
      }
      // startLocalMode probes a stale host and reconnects; reconnect() alone
      // would keep reporting the old client state when the new Host is slow.
      await widget.controller.startLocalMode();
      if (!widget.controller.connected) {
        throw StateError('Host 已重启，但 App 重新连接失败');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('本机 Agent 已重启并重新连接')));
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('重启失败：${_message(exception)}')));
    } finally {
      if (mounted) setState(() => _restarting = false);
    }
  }

  Future<void> _close() async {
    if (_starting || _operation?.isRunning == true) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_starting ? '操作正在启动' : '操作仍在进行'),
          content: Text(
            _starting
                ? '启动请求尚未返回；离开后操作可能已在 Host 开始，进度页会关闭。确定离开？'
                : '离开后操作可能继续，但进度页会关闭。确定离开？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('继续等待'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('离开'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    Navigator.of(context).pop(_changed);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final operation = _operation;
    final running = operation?.isRunning ?? _starting;
    final operationFailed =
        operation?.failed == true ||
        operation?.isUnknown == true ||
        operation?.interrupted == true;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: palette.bg,
        appBar: AppBar(
          backgroundColor: palette.bg,
          foregroundColor: palette.text,
          elevation: 0,
          title: Text(widget.title),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded, size: 20),
            tooltip: '关闭',
            onPressed: _close,
          ),
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                Center(child: _stateIcon(palette, operation)),
                const SizedBox(height: 18),
                Text(
                  _stateTitle(operation),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.target,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12,
                    fontFamily: AppFonts.mono,
                    fontFamilyFallback: AppFonts.monoFallback,
                  ),
                ),
                const SizedBox(height: 18),
                if (running) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      backgroundColor: palette.surfaceMuted,
                      valueColor: AlwaysStoppedAnimation<Color>(palette.text),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    operation?.step ?? '正在准备…',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.text, fontSize: 13),
                  ),
                  if (operation?.message != null &&
                      operation!.message != operation.step) ...[
                    const SizedBox(height: 6),
                    Text(
                      operation.message!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.muted, fontSize: 11.5),
                    ),
                  ],
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  _ErrorCard(message: _error!),
                ],
                if (operation != null && operation.isDone) ...[
                  const SizedBox(height: 16),
                  if (operation.errorMessage != null)
                    _ErrorCard(
                      message: operation.errorMessage!,
                      code: operation.errorCode,
                    ),
                  if (operation.interrupted || operation.isUnknown) ...[
                    const SizedBox(height: 12),
                    _InfoCard(
                      text:
                          'Host 重启或操作状态丢失。插件可能已安装、未安装或已回滚；'
                          '请返回插件列表确认，必要时重启 Host 并查看日志。',
                    ),
                  ] else if (operationFailed) ...[
                    const SizedBox(height: 12),
                    _InfoCard(
                      text:
                          'Host 会尝试恢复安装前的 profile。'
                          '如果插件列表或 Host 仍异常，请重启本机 Agent 并查看运行日志。',
                    ),
                  ],
                  if (operation.output != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 180),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          operation.output!,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 10.5,
                            height: 1.5,
                            fontFamily: AppFonts.mono,
                            fontFamilyFallback: AppFonts.monoFallback,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (operation.restartRequired) ...[
                    const SizedBox(height: 14),
                    _InfoCard(text: '配置已保存。重启本机 Agent 后插件才会加载；App 不会退出。'),
                  ],
                ],
                const Spacer(),
                if (running) ...[
                  SizedBox(
                    height: 46,
                    child: OutlinedButton(
                      onPressed: _cancelling ? null : _cancel,
                      child: Text(_cancelling ? '正在取消…' : '取消操作'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _close, child: const Text('后台继续')),
                ] else if (operation?.isDone == true) ...[
                  if (operation!.restartRequired)
                    SizedBox(
                      height: 46,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: palette.inverse,
                          foregroundColor: palette.onInverse,
                        ),
                        onPressed: _restarting ? null : _restart,
                        child: Text(_restarting ? '正在重启…' : '立即重启本机 Agent'),
                      ),
                    ),
                  if (operation.restartRequired) const SizedBox(height: 8),
                  SizedBox(
                    height: 46,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(_changed),
                      child: Text(operationFailed ? '返回' : '完成'),
                    ),
                  ),
                  if (operationFailed) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _starting ? null : _run,
                      child: const Text('重试'),
                    ),
                  ],
                ] else if (_error != null) ...[
                  SizedBox(
                    height: 46,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                      ),
                      onPressed: _starting ? null : _run,
                      child: const Text('重试'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(_changed),
                    child: const Text('返回'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _stateIcon(AppPalette palette, PluginOperation? operation) {
    if (_starting || operation?.isRunning == true) {
      return SizedBox(
        width: 42,
        height: 42,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: palette.text),
      );
    }
    final failed =
        operation?.failed == true ||
        operation?.isUnknown == true ||
        operation?.interrupted == true ||
        _error != null;
    final cancelled = operation?.cancelled == true;
    return Container(
      width: 54,
      height: 54,
      decoration: BoxDecoration(
        color: failed ? palette.surfaceMuted : palette.inverse,
        shape: BoxShape.circle,
      ),
      child: Icon(
        failed
            ? Icons.error_outline_rounded
            : cancelled
            ? Icons.remove_circle_outline_rounded
            : Icons.check_rounded,
        color: failed ? palette.danger : palette.onInverse,
        size: 27,
      ),
    );
  }

  String _stateTitle(PluginOperation? operation) {
    if (_starting) return '正在准备';
    if (operation == null) return '操作失败';
    if (operation.isRunning) {
      return switch (widget.kind) {
        'update' => '正在更新插件',
        'uninstall' => '正在卸载插件',
        _ => '正在安装插件',
      };
    }
    if (operation.cancelled) return '操作已取消';
    if (operation.interrupted) return '操作被中断';
    if (operation.isUnknown) return '操作状态未知';
    if (operation.failed) return '操作失败';
    return switch (widget.kind) {
      'update' => '更新完成',
      'uninstall' => '卸载完成',
      _ => '安装完成',
    };
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, this.code});

  final String message;
  final String? code;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (code != null)
            Text(
              code!,
              style: TextStyle(
                color: palette.danger,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                fontFamily: AppFonts.mono,
                fontFamilyFallback: AppFonts.monoFallback,
              ),
            ),
          if (code != null) const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectableText(
                  message,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ),
              IconButton(
                tooltip: '复制错误',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.copy_rounded, size: 16, color: palette.muted),
                onPressed: () {
                  final text = code == null ? message : '$code: $message';
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('错误信息已复制')));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(color: palette.muted, fontSize: 11.5, height: 1.5),
      ),
    );
  }
}
