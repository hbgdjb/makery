import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/models.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.controller,
    required this.sessionId,
    required this.title,
  });

  final AppController controller;
  final String sessionId;
  final String title;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  static final _ansi = RegExp(
    r'\x1B\[[0-?]*[ -/]*[@-~]' // CSI sequences (colors, cursor movement, erase)
    r'|\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)' // OSC titles, BEL- or ST-terminated
    r'|\x1B[@-_]', // remaining two-byte escapes
  );

  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  StreamSubscription<Map<String, dynamic>>? _sub;

  String _output = '';
  String? _terminalId;
  final String _attachmentId = 'att_${DateTime.now().microsecondsSinceEpoch}';
  String? _streamId;
  final List<Map<String, dynamic>> _earlyFrames = [];
  String _state = 'running';
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = widget.controller.client.events.listen(_onEvent);
    _start();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!widget.controller.terminalEnabled) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _output = '';
      _streamId = null;
      _earlyFrames.clear();
    });
    try {
      var terminals = await widget.controller.client.terminalList(
        widget.sessionId,
      );
      TerminalInfo? terminal;
      for (final item in terminals) {
        if (item.state == 'running') {
          terminal = item;
          break;
        }
      }
      terminal ??= await widget.controller.client.terminalCreate(
        widget.sessionId,
      );
      final chosen = terminal;
      final streamId = await widget.controller.client.terminalFollow(
        widget.sessionId,
        chosen.id,
        _attachmentId,
      );
      if (!mounted) return;
      final early = List<Map<String, dynamic>>.of(_earlyFrames);
      _earlyFrames.clear();
      setState(() {
        _terminalId = chosen.id;
        _streamId = streamId;
        _state = chosen.state;
        _loading = false;
      });
      for (final data in early) {
        if (data['streamId'] == streamId) _applyFrame(data);
      }
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _error = exception.toString();
        _loading = false;
      });
    }
  }

  void _onEvent(Map<String, dynamic> event) {
    if (event['event'] != 'terminal.frame') return;
    final data =
        (event['data'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final streamId = _streamId;
    if (streamId == null) {
      if (_earlyFrames.length < 200) _earlyFrames.add(data);
      return;
    }
    if (data['streamId'] != streamId) return;
    _applyFrame(data);
  }

  void _applyFrame(Map<String, dynamic> data) {
    final frame =
        (data['frame'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final type = frame['type'];
    if (!mounted) return;
    setState(() {
      if (type == 'snapshot') {
        _output = _clean((frame['screen'] as String?) ?? '');
        final info =
            (frame['info'] as Map?)?.cast<String, dynamic>() ?? const {};
        _state = (info['state'] as String?) ?? _state;
      } else if (type == 'output') {
        _output += _clean((frame['data'] as String?) ?? '');
        if (_output.length > 200000)
          _output = _output.substring(_output.length - 200000);
      } else if (type == 'state') {
        final info =
            (frame['info'] as Map?)?.cast<String, dynamic>() ?? const {};
        _state = (info['state'] as String?) ?? _state;
        if (frame['error'] != null) _error = frame['error'].toString();
      }
    });
    _scrollToBottom();
  }

  String _clean(String value) => value.replaceAll(_ansi, '');

  Future<void> _send() async {
    final command = _input.text.trim();
    final id = _terminalId;
    if (command.isEmpty || id == null || _sending) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) {
        final palette = context.palette;
        return AlertDialog(
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(
            '确认执行命令',
            style: TextStyle(
              color: palette.text,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '命令会在电脑上以当前用户权限执行，请确认内容：',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  command,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontFamily: AppFonts.mono,
                    fontFamilyFallback: AppFonts.monoFallback,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text('取消', style: TextStyle(color: palette.muted)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: palette.inverse,
                foregroundColor: palette.onInverse,
              ),
              child: const Text('执行'),
            ),
          ],
        );
      },
    );
    if (approved != true || !mounted) return;
    setState(() => _sending = true);
    try {
      await widget.controller.client.terminalCommand(
        widget.sessionId,
        id,
        _attachmentId,
        command,
      );
      _input.clear();
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(exception.toString())));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _closeTerminal() async {
    final id = _terminalId;
    if (id != null) {
      await widget.controller.client
          .terminalClose(widget.sessionId, id)
          .catchError((_) {});
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent + 200,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!widget.controller.terminalEnabled) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _header(palette),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      '终端功能未启用。请在电脑端插件配置中开启 features.terminal，并确认你了解命令执行风险。',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 13,
                        height: 1.6,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _header(palette),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, color: palette.warning, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '以电脑当前用户权限执行 · 白名单限制 · 每次执行前二次确认',
                      style: TextStyle(color: palette.warning, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Text(
                  _error!,
                  style: TextStyle(color: palette.danger, fontSize: 11),
                ),
              ),
            Expanded(
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF050608),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: _loading
                    ? Center(
                        child: CircularProgressIndicator(color: palette.accent),
                      )
                    : SingleChildScrollView(
                        controller: _scroll,
                        child: SelectableText(
                          _output.isEmpty ? '（终端已连接，输入命令开始）' : _output,
                          style: const TextStyle(
                            color: Color(0xFFD8DEE9),
                            fontSize: 12,
                            height: 1.4,
                            fontFamily: AppFonts.mono,
                            fontFamilyFallback: AppFonts.monoFallback,
                          ),
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: palette.shadow,
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: TextField(
                          controller: _input,
                          style: TextStyle(
                            color: palette.text,
                            fontFamily: AppFonts.mono,
                            fontFamilyFallback: AppFonts.monoFallback,
                            fontSize: 13,
                          ),
                          decoration: InputDecoration(
                            hintText: '输入命令（白名单：ls / pwd / cat / git …）',
                            hintStyle: TextStyle(
                              color: palette.faint,
                              fontSize: 13,
                            ),
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 14,
                            ),
                          ),
                          onSubmitted: (_) => _send(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: Material(
                        color: palette.inverse,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _sending ? null : _send,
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
          ],
        ),
      ),
    );
  }

  Widget _header(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          CircleIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            iconSize: 18,
            tooltip: '返回',
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '远程终端',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${widget.title} · $_state',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _state == 'running'
                        ? palette.success
                        : palette.muted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          CircleIconButton(
            icon: Icons.refresh_rounded,
            iconSize: 19,
            tooltip: '重连',
            onPressed: _start,
          ),
          const SizedBox(width: 8),
          CircleIconButton(
            icon: Icons.close_rounded,
            iconSize: 19,
            tooltip: '关闭终端',
            onPressed: _closeTerminal,
          ),
        ],
      ),
    );
  }
}
