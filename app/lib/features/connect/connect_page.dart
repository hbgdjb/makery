import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/net/mobile_client.dart';
import '../../core/runtime/runtime_controller.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'mdns_discovery.dart';
import 'qr_payload.dart';
import 'scanner_page.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _host = TextEditingController();
  final _altHosts = TextEditingController();
  final _port = TextEditingController(text: '9450');
  final _fingerprint = TextEditingController();
  final _code = TextEditingController();
  final _label = TextEditingController(text: 'Android phone');

  bool _busy = false;
  bool _discovering = false;
  String? _lastDeviceId;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncFromDevice);
    _syncFromDevice();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFromDevice);
    _host.dispose();
    _altHosts.dispose();
    _port.dispose();
    _fingerprint.dispose();
    _code.dispose();
    _label.dispose();
    super.dispose();
  }

  void _syncFromDevice() {
    final saved = widget.controller.device;
    if (saved == null || saved.deviceId == _lastDeviceId) return;
    _lastDeviceId = saved.deviceId;
    _host.text = saved.host;
    _altHosts.text = saved.hosts
        .where((address) => address != saved.host)
        .join(', ');
    _port.text = saved.port.toString();
    _fingerprint.text = saved.fingerprint;
    _label.text = saved.label;
    _code.clear();
  }

  List<String> get _extraHosts => _altHosts.text
      .split(RegExp(r'[,，\s]+'))
      .map((address) => address.trim())
      .where((address) => address.isNotEmpty)
      .toList();

  Future<void> _scan() async {
    final payload = await Navigator.of(
      context,
    ).push<QrPayload>(MaterialPageRoute(builder: (_) => const ScannerPage()));
    if (payload == null || !mounted) return;
    setState(() {
      _host.text = payload.host;
      _altHosts.text = payload.alternates.join(', ');
      _port.text = payload.port.toString();
      _fingerprint.text = payload.fingerprint;
      _code.text = payload.code;
    });
    if (payload.host.isEmpty || payload.fingerprint.isEmpty) {
      _show('二维码信息不完整，请手动填写地址和证书指纹');
      _manualSheet();
      return;
    }
    // A scan already carries host, fingerprint and pairing code, so proceed
    // straight to pairing instead of dropping the user back on the welcome
    // screen with a silently filled-in form.
    final ok = await _connect();
    if (!ok && mounted) _manualSheet(repair: widget.controller.device != null);
  }

  Future<void> _discover() async {
    setState(() => _discovering = true);
    final results = await MdnsDiscovery().discover();
    if (!mounted) return;
    setState(() => _discovering = false);
    if (results.isEmpty) {
      _show('没有发现设备。请用二维码或手动输入电脑 IP。');
      return;
    }
    final picked = await showModalBottomSheet<DiscoveredHost>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
              child: Text(
                '局域网发现的电脑',
                style: TextStyle(
                  color: context.palette.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ...results.map(
              (item) => SheetAction(
                icon: Icons.computer_rounded,
                label: '${item.name} · ${item.host}:${item.port}',
                onTap: () => Navigator.of(context).pop(item),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _host.text = picked.host;
      _port.text = picked.port.toString();
      _fingerprint.text = picked.fingerprint;
      _code.clear();
    });
  }

  Future<bool> _connect({bool forcePair = false}) async {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    final fingerprint = _fingerprint.text.trim();
    if (host.isEmpty || port == null || fingerprint.isEmpty) {
      _show('请先填写地址、端口和证书指纹，或扫描二维码');
      return false;
    }
    final saved = widget.controller.device;
    final code = _code.text.trim();
    if ((saved == null || forcePair) && code.length != 6) {
      _show('请输入电脑端显示的 6 位配对码');
      return false;
    }
    setState(() => _busy = true);
    final hosts = [host, ..._extraHosts];
    try {
      if (!forcePair &&
          saved != null &&
          code.isEmpty &&
          saved.host == host &&
          saved.port == port) {
        await widget.controller.updateHosts(hosts);
        await widget.controller.reconnect();
      } else {
        await widget.controller.pair(
          host: host,
          port: port,
          fingerprint: fingerprint,
          code: code,
          label: _label.text.trim().isEmpty
              ? 'Android phone'
              : _label.text.trim(),
          hosts: hosts,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return widget.controller.error == null && widget.controller.device != null;
  }

  Future<void> _startLocal() async {
    setState(() => _busy = true);
    try {
      await widget.controller.startLocalMode();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final message = widget.controller.error;
    if (message != null) _show(message);
  }

  void _show(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _localOnly(BuildContext context, AppPalette palette) {
    final controller = widget.controller;
    final status = controller.runtime.status;
    final busy =
        _busy ||
        status.state == RuntimeState.installing ||
        status.state == RuntimeState.starting ||
        controller.phase == ConnectionPhase.connecting ||
        controller.phase == ConnectionPhase.pairingRequired;
    final runtimeMessage = switch (status.state) {
      RuntimeState.installing => status.message ?? '正在安装本机运行时…',
      RuntimeState.starting => status.message ?? '正在启动本机 Agent…',
      RuntimeState.running =>
        controller.phase == ConnectionPhase.connected ? '已连接' : '正在连接本机 Agent…',
      RuntimeState.error => status.message ?? '启动失败',
      RuntimeState.idle => '尚未启动',
    };
    final error = controller.error;
    return Scaffold(
      backgroundColor: palette.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
          child: Column(
            children: [
              const Spacer(),
              const BrandMark(size: 88),
              const SizedBox(height: 24),
              Text(
                'MAKERY',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '本机 Agent 运行时',
                style: TextStyle(color: palette.muted, fontSize: 14),
              ),
              const SizedBox(height: 28),
              Text(
                runtimeMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: status.state == RuntimeState.error
                      ? palette.danger
                      : palette.muted,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              if (error != null && error != runtimeMessage) ...[
                const SizedBox(height: 10),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: palette.danger,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: busy ? null : _startLocal,
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inverse,
                    foregroundColor: palette.onInverse,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: busy
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.onInverse,
                          ),
                        )
                      : Text(
                          status.state == RuntimeState.error
                              ? '重试'
                              : '启动本机 Agent',
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '远程连接已暂时关闭',
                style: TextStyle(color: palette.faint, fontSize: 11),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (!AppController.remoteEnabled) return _localOnly(context, palette);
    final controller = widget.controller;
    final saved = controller.device;
    final error = controller.error;
    final runtimeMessage = switch (controller.runtime.status.state) {
      RuntimeState.installing =>
        controller.runtime.status.message ?? '正在安装本机运行时…',
      RuntimeState.starting =>
        controller.runtime.status.message ?? '正在启动本机 Agent…',
      RuntimeState.running => '本机 Agent 已就绪',
      RuntimeState.error => controller.runtime.status.message,
      RuntimeState.idle => null,
    };
    final status = switch (controller.phase) {
      ConnectionPhase.connecting => '正在连接…',
      ConnectionPhase.pairingRequired => '已连接电脑，请扫码或输入配对码',
      ConnectionPhase.reconnecting => '连接断开，正在重连…',
      ConnectionPhase.error => '连接失败',
      _ => null,
    };

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          children: [
            const SizedBox(height: 18),
            const Center(child: BrandMark(size: 84)),
            const SizedBox(height: 26),
            Text(
              saved == null ? '开始使用 MAKERY' : '欢迎回来',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.text,
                fontSize: 26,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              saved == null
                  ? '本机运行，或连接局域网 / 组网内的电脑'
                  : '${saved.label} · ${saved.host}:${saved.port}',
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.muted, fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 34),
            if (saved != null) ...[
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: palette.shadow,
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.computer_rounded,
                        color: palette.accent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            saved.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.text,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            saved.hosts.length > 1
                                ? '${saved.host}:${saved.port} · 另有 ${saved.hosts.length - 1} 个地址'
                                : '${saved.host}:${saved.port}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 12,
                              fontFamily: AppFonts.mono,
                              fontFamilyFallback: AppFonts.monoFallback,
                            ),
                          ),
                        ],
                      ),
                    ),
                    StatusDot(
                      color: controller.phase == ConnectionPhase.connected
                          ? palette.success
                          : palette.faint,
                      size: 8,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              _primaryButton(
                palette,
                label: _busy ? '连接中…' : '连接',
                icon: Icons.bolt_rounded,
                busy: _busy,
                onTap: _busy ? null : controller.reconnect,
              ),
              const SizedBox(height: 10),
              _secondaryButton(
                palette,
                label: controller.isLocalMode ? '重新连接本机' : '切换到本机 Agent',
                icon: Icons.phone_android_rounded,
                onTap: _busy ? null : _startLocal,
              ),
              const SizedBox(height: 10),
              _secondaryButton(
                palette,
                label: '重新配对',
                onTap: _busy ? null : () => _manualSheet(repair: true),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : controller.forgetDevice,
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                child: const Text('解除配对并清除令牌'),
              ),
            ] else ...[
              _primaryButton(
                palette,
                label: _busy ? '正在准备本机 Agent…' : '在本机运行 Agent',
                icon: Icons.phone_android_rounded,
                busy: _busy,
                onTap: _busy ? null : _startLocal,
              ),
              const SizedBox(height: 10),
              _secondaryButton(
                palette,
                label: '扫码配对电脑',
                icon: Icons.qr_code_scanner_rounded,
                onTap: _busy ? null : _scan,
              ),
              const SizedBox(height: 10),
              _secondaryButton(
                palette,
                label: _discovering ? '正在查找…' : '在局域网中查找',
                icon: Icons.wifi_find_rounded,
                busy: _discovering,
                onTap: _discovering ? null : _discover,
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _busy ? null : () => _manualSheet(),
                child: Text(
                  '手动输入地址',
                  style: TextStyle(color: palette.muted, fontSize: 14),
                ),
              ),
            ],
            if (runtimeMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                runtimeMessage,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: palette.danger.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  error,
                  style: TextStyle(
                    color: palette.danger,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (status != null) ...[
              const SizedBox(height: 14),
              Text(
                status,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 40),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, color: palette.success, size: 17),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '连接在局域网或私有组网（Tailscale / WireGuard）内建立，不开放公网端口。'
                    '首次配对需要电脑「手机远控」面板里的二维码或 6 位配对码，'
                    '配对码 10 分钟内有效；证书指纹固定后，证书变化会被拒绝。',
                    style: TextStyle(
                      color: palette.faint,
                      fontSize: 12,
                      height: 1.65,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _primaryButton(
    AppPalette palette, {
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
    bool busy = false,
  }) {
    return SizedBox(
      height: 54,
      child: Material(
        color: palette.inverse,
        borderRadius: BorderRadius.circular(27),
        child: InkWell(
          borderRadius: BorderRadius.circular(27),
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.onInverse,
                  ),
                )
              else
                Icon(icon, size: 20, color: palette.onInverse),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: palette.onInverse,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _secondaryButton(
    AppPalette palette, {
    required String label,
    required VoidCallback? onTap,
    IconData? icon,
    bool busy = false,
  }) {
    return SizedBox(
      height: 54,
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(27),
        child: InkWell(
          borderRadius: BorderRadius.circular(27),
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.muted,
                  ),
                )
              else if (icon != null)
                Icon(icon, size: 20, color: palette.text),
              if (busy || icon != null) const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: palette.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fieldLabel(AppPalette palette, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 6),
      child: Text(text, style: TextStyle(color: palette.muted, fontSize: 12)),
    );
  }

  Future<void> _manualSheet({bool repair = false}) async {
    final palette = context.palette;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 0, 4),
                    child: Text(
                      repair ? '重新配对' : '手动连接',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Text(
                      '地址和证书指纹可从电脑「手机远控」面板获取。',
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _fieldLabel(palette, '电脑 IP'),
                            TextField(
                              controller: _host,
                              keyboardType: TextInputType.url,
                              decoration: const InputDecoration(
                                hintText: '192.168.1.5 / 100.x',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _fieldLabel(palette, '端口'),
                            TextField(
                              controller: _port,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                hintText: '9450',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _fieldLabel(palette, '备用地址（可选）'),
                  TextField(
                    controller: _altHosts,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      hintText: 'Tailscale / WireGuard 地址，多个用逗号分隔',
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      fontFamily: AppFonts.mono,
                      fontFamilyFallback: AppFonts.monoFallback,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _fieldLabel(palette, '证书指纹'),
                  TextField(
                    controller: _fingerprint,
                    decoration: const InputDecoration(hintText: 'SHA256:...'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontFamily: AppFonts.mono,
                      fontFamilyFallback: AppFonts.monoFallback,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _fieldLabel(palette, '6 位配对码'),
                            TextField(
                              controller: _code,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              maxLength: 6,
                              decoration: const InputDecoration(
                                counterText: '',
                                hintText: '电脑端显示',
                                hintStyle: TextStyle(letterSpacing: 0),
                              ),
                              style: const TextStyle(
                                letterSpacing: 5,
                                fontSize: 17,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 4,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _fieldLabel(palette, '设备名'),
                            TextField(
                              controller: _label,
                              decoration: const InputDecoration(
                                hintText: 'Android phone',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            _scan();
                          },
                          icon: const Icon(
                            Icons.qr_code_scanner_rounded,
                            size: 18,
                          ),
                          label: const Text('扫二维码'),
                        ),
                      ),
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            _discover();
                          },
                          icon: const Icon(Icons.wifi_find_rounded, size: 18),
                          label: const Text('局域网发现'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _primaryButton(
                    palette,
                    label: '连接并配对',
                    icon: Icons.link_rounded,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _connect(forcePair: repair);
                    },
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '配对码在电脑面板里生成，10 分钟内有效，最多输错 3 次。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.faint, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
