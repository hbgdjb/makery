import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/net/mobile_client.dart';
import 'approval_bar.dart';

/// Hosts the global approval bar above the navigator.
///
/// The bar deliberately listens to the gateway event stream here instead of
/// observing [AppController]: the controller is also used by background
/// screens, and an approval must render even when the active route is not the
/// chat page. This widget is mounted once in [MaterialApp.builder], so its
/// `setState` is the single source of truth for the visible approval.
class ApprovalHost extends StatefulWidget {
  const ApprovalHost({super.key, required this.client, required this.child});

  final MobileClient client;
  final Widget child;

  @override
  State<ApprovalHost> createState() => _ApprovalHostState();
}

class _ApprovalHostState extends State<ApprovalHost> {
  final List<ApprovalRequest> _queue = <ApprovalRequest>[];
  StreamSubscription<Map<String, dynamic>>? _subscription;

  ApprovalRequest? get _approval => _queue.isEmpty ? null : _queue.first;

  @override
  void initState() {
    super.initState();
    _subscription = widget.client.events.listen(_onEvent);
  }

  @override
  void didUpdateWidget(covariant ApprovalHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client)) {
      _subscription?.cancel();
      _subscription = widget.client.events.listen(_onEvent);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> event) {
    final name = event['event'] as String?;
    final data =
        (event['data'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    if (name == 'approval.request') {
      final request = ApprovalRequest.fromJson(_sanitize(data));
      if (!mounted) return;
      // Parallel tool calls can ask at the same time; keep every pending
      // approval instead of letting the newest overwrite the older one.
      if (_queue.any((item) => item.approvalId == request.approvalId)) return;
      setState(() => _queue.add(request));
    } else if (name == 'approval.resolved') {
      final approvalId = data['approvalId'] as String?;
      if (_queue.isEmpty) return;
      ApprovalRequest? matched;
      if (approvalId == null) {
        matched = _queue.first;
      } else {
        for (final item in _queue) {
          if (item.approvalId == approvalId) {
            matched = item;
            break;
          }
        }
      }
      if (matched == null) return;
      if (!mounted) return;
      setState(() => _queue.remove(matched));
    }
  }

  Map<String, dynamic> _sanitize(Map<String, dynamic> data) {
    if (data['toolName'] != 'web_fetch') return data;
    final preview = data['argsPreview'];
    if (preview is! String || preview.isEmpty) return data;
    return {...data, 'argsPreview': _redactWebFetchArguments(preview)};
  }

  /// Hide query-string values from the call preview. The destination host and
  /// path remain visible so the user can judge the request, but a secret placed
  /// in a query parameter is not rendered into a screenshot or shoulder-surf.
  String _redactWebFetchArguments(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['url'] is String) {
        final uri = Uri.parse(decoded['url'] as String);
        decoded['url'] =
            '${uri.scheme}://${uri.authority}${uri.path}'
            '${uri.hasQuery ? '?<redacted>' : ''}';
        return jsonEncode(decoded);
      }
    } catch (_) {
      // Fall through to a text-level redaction.
    }
    return raw.replaceAll(
      RegExp(r'(https?://[^\s"\\?]+)(\?[^\s"\\]*)'),
      r'$1?<redacted>',
    );
  }

  Future<void> _decide(String outcome) async {
    if (_queue.isEmpty) return;
    final current = _queue.removeAt(0);
    setState(() {});
    try {
      await widget.client.decide(current.approvalId, outcome);
    } catch (exception) {
      if (!mounted) return;
      // The approval is still live on the Host; put it back at the front so
      // the user can retry instead of silently letting it time out.
      setState(() => _queue.insert(0, current));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('审批提交失败：$exception')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_approval != null)
          Positioned(
            left: 12,
            right: 12,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ApprovalBar(
                  key: ValueKey(_approval!.approvalId),
                  approval: _approval!,
                  pendingCount: _queue.length,
                  onDecision: _decide,
                  onDismiss: () => _decide('rejected'),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
