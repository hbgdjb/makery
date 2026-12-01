import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/special_edition.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

/// Special-edition model page: the remote providers are fixed at build time
/// with bundled keys. On-device GGUF support is temporarily removed from the
/// app build and will return once the local runtime is ready again.
class SpecialModelSettingsPage extends StatefulWidget {
  const SpecialModelSettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SpecialModelSettingsPage> createState() =>
      _SpecialModelSettingsPageState();
}

class _SpecialModelSettingsPageState extends State<SpecialModelSettingsPage> {
  SpecialEditionInfo get _info => widget.controller.specialEdition!;
  String _model = '';
  bool _saving = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _model = _info.defaultModel;
    _load();
  }

  Future<void> _load() async {
    await _loadCurrent();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadCurrent() async {
    try {
      final config = await widget.controller.runtime.modelConfig();
      final current = config['model']?.toString() ?? '';
      if (current.isNotEmpty && _info.modelIds.contains(current)) {
        _model = current;
      }
    } catch (_) {
      // Keep the build-time default.
    }
  }

  bool _modelEnabled(String id) {
    if (_saving) return false;
    final provider = _info.providerForModel(id);
    return provider != null && provider.keyConfigured;
  }

  Future<void> _save() async {
    if (_saving || _model.isEmpty) return;
    final provider = _info.providerForModel(_model);
    if (provider == null || !provider.keyConfigured) return;
    setState(() => _saving = true);
    var restarted = false;
    var connected = false;
    try {
      await widget.controller.runtime.applySpecialEditionModel(_model);
      try {
        final status = await widget.controller.runtime.restart();
        restarted = status.isRunning;
        if (restarted) {
          // A model switch replaces provider, endpoint and key, so every live
          // agent had to die with the Host. Reconnect through the normal local
          // start path (it also probes/repairs a stale Host) instead of only
          // reopening the saved socket.
          await widget.controller.startLocalMode();
          connected = widget.controller.client.isConnected;
        } else {
          debugPrint(
            'special edition host restart failed: ${status.message ?? ''}',
          );
        }
      } catch (exception) {
        debugPrint('special edition host restart failed: $exception');
      }
      if (!mounted) return;
      final label = _labelFor(_model);
      final routeName = provider.name;
      final message = !restarted
          ? '已保存 $label（$routeName），但本机 Agent 重启失败；请稍后重试'
          : !connected
          ? '已切换到 $label（$routeName）并重启了本机 Agent，但 App 尚未连上，请稍后重试'
          : '已切换到 $label（$routeName），并重启了本机 Agent';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$exception')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _labelFor(String id) {
    for (final model in _info.models) {
      if (model.id == id) return model.label;
    }
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final info = _info;
    final allKeys = info.providers.every((provider) => provider.keyConfigured);
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        title: const Text('模型服务'),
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
                  Row(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 20,
                        color: palette.text,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '内置模型',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      SettingsBadge(
                        text: allKeys ? '内置 Key' : '部分 Key 缺失',
                        tone: allKeys
                            ? SettingsBadgeTone.success
                            : SettingsBadgeTone.danger,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '此版本固定使用 ${info.providers.length} 个内置供应商，'
                    '不能修改供应商、端点或 API Key；可以在下列 '
                    '${info.models.length} 个内置模型之间切换。',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final provider in info.providers)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          Icon(
                            provider.keyConfigured
                                ? Icons.check_circle_outline_rounded
                                : Icons.error_outline_rounded,
                            size: 14,
                            color: provider.keyConfigured
                                ? palette.muted
                                : palette.danger,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${provider.name} · ${provider.baseURL.isEmpty ? '端点未配置' : provider.baseURL}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: provider.keyConfigured
                                    ? palette.muted
                                    : palette.danger,
                                fontSize: 10.5,
                                fontFamily: AppFonts.mono,
                                fontFamilyFallback: AppFonts.monoFallback,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SectionHeader(
              '可用模型',
              padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: SettingsLoading(),
              )
            else
              for (final provider in info.providers) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          provider.name,
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (!provider.keyConfigured)
                        Text(
                          'Key 缺失',
                          style: TextStyle(color: palette.danger, fontSize: 11),
                        ),
                    ],
                  ),
                ),
                SettingsGroup(
                  children: [
                    for (final model in provider.models)
                      _ModelOption(
                        model: model,
                        selected: model.id == _model,
                        enabled: _modelEnabled(model.id),
                        onTap: _modelEnabled(model.id)
                            ? () => setState(() => _model = model.id)
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: palette.inverse,
                  foregroundColor: palette.onInverse,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: _modelEnabled(_model) && _model.isNotEmpty
                    ? _save
                    : null,
                child: _saving
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.onInverse,
                        ),
                      )
                    : const Text('保存默认模型'),
              ),
            ),
            if (!allKeys) ...[
              const SizedBox(height: 12),
              Text(
                '有供应商没有读到内置 Key，其模型无法选择。请联系构建者重新生成 APK。',
                style: TextStyle(
                  color: palette.danger,
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
            ],
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '内置 Key 会随 APK 分发，任何拿到安装包的人都可能提取并滥用它。'
                '请勿公开分享此特别版，并留意供应商的用量和条款。',
                style: TextStyle(
                  color: palette.muted,
                  fontSize: 11.5,
                  height: 1.55,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModelOption extends StatelessWidget {
  const _ModelOption({
    required this.model,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final SpecialEditionModel model;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Opacity(
        opacity: enabled ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.label,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 15,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    if (model.label != model.id) ...[
                      const SizedBox(height: 2),
                      Text(
                        model.id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.faint,
                          fontSize: 10.5,
                          fontFamily: AppFonts.mono,
                          fontFamilyFallback: AppFonts.monoFallback,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 20,
                color: selected ? palette.text : palette.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
