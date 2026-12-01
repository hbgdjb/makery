import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../core/net/host_address.dart';
import '../../core/net/mobile_client.dart';
import '../../core/net/protocol.dart';
import '../../core/plugins/plugin_models.dart';
import '../../core/runtime/runtime_controller.dart';
import '../../core/skills/skill_models.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import '../codegraph/codegraph_settings_page.dart';
import '../models/model_settings_page.dart';
import '../models/special_model_settings_page.dart';
import '../plugins/plugin_center_page.dart';
import '../skills/skills_page.dart';
import '../study/study_mode_page.dart';
import '../usage/usage_models.dart';
import '../usage/usage_page.dart';
import '../workspace/workspace_page.dart';
import 'about_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppController get controller => widget.controller;
  String? _pluginSummary;
  bool _summaryLoading = false;
  String? _skillSummary;
  bool _skillSummaryLoading = false;
  String? _usageSummary;
  bool _usageSummaryLoading = false;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    _loadPluginSummary();
    _loadSkillSummary();
    _loadUsageSummary();
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
    if (_pluginSummary == null && !_summaryLoading && controller.connected) {
      _loadPluginSummary();
    }
    if (_skillSummary == null &&
        !_skillSummaryLoading &&
        controller.connected) {
      _loadSkillSummary();
    }
    if (_usageSummary == null &&
        !_usageSummaryLoading &&
        controller.connected) {
      _loadUsageSummary();
    }
  }

  Future<void> _loadUsageSummary() async {
    if (_usageSummaryLoading || !controller.connected) return;
    _usageSummaryLoading = true;
    try {
      final map = await controller.client.usageHeadline();
      final totals = UsageNumbers.fromJson(map['totals']);
      if (!mounted) return;
      setState(() {
        _usageSummary = totals.isEmpty
            ? 'Token / 缓存 / 会话明细'
            : '累计 ${formatTokenCount(totals.totalTokens)} tokens';
      });
    } catch (_) {
      // Older gateways do not answer usage.*; keep the static fallback label.
    } finally {
      _usageSummaryLoading = false;
    }
  }

  Future<void> _loadSkillSummary() async {
    if (_skillSummaryLoading || !controller.connected) return;
    _skillSummaryLoading = true;
    try {
      final result = await controller.client.skillsList();
      final items = (result['skills'] as List?) ?? const [];
      final skills = items
          .whereType<Map>()
          .map((item) => SkillSummary.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      if (!mounted) return;
      final enabled = skills.where((skill) => skill.enabled).length;
      setState(() {
        _skillSummary = skills.isEmpty
            ? '内置 / 导入 / 启停'
            : '$enabled 个启用 · ${skills.length} 个共';
      });
    } catch (_) {
      // Older gateways do not answer skills.*; keep the static label.
    } finally {
      _skillSummaryLoading = false;
    }
  }

  Future<void> _loadPluginSummary() async {
    if (_summaryLoading || !controller.connected) return;
    _summaryLoading = true;
    try {
      final inventory = PluginInventory.fromMap(
        await controller.client.pluginsList(
          includeEntries: false,
          includeRows: false,
        ),
      );
      if (!mounted) return;
      final installed = inventory.bundles
          .where((bundle) => bundle.installed || bundle.isShipped)
          .length;
      final updates = inventory.bundles
          .where((bundle) => bundle.hasUpdate)
          .length;
      setState(() {
        _pluginSummary = updates > 0
            ? '$installed 已安装 · $updates 可更新'
            : '$installed 已安装';
      });
    } catch (_) {
      // Older gateways may not answer; keep the static fallback label.
    } finally {
      _summaryLoading = false;
    }
  }

  String _runtimeLabel(RuntimeStatus status) => switch (status.state) {
    RuntimeState.running => '运行中',
    RuntimeState.installing => status.message ?? '安装中',
    RuntimeState.starting => status.message ?? '启动中',
    RuntimeState.error => status.message ?? '启动失败',
    RuntimeState.idle => status.installed ? '已安装，未启动' : '未安装',
  };

  Future<void> _openModelSettings() async {
    if (controller.specialEdition != null) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SpecialModelSettingsPage(controller: controller),
        ),
      );
      if (mounted) setState(() {});
      return;
    }
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ModelSettingsPage(controller: controller),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {});
    final applied = result == 'applied';
    final pendingReset = result == 'pendingReset';
    final clearedRestartFailed = result == 'clearedRestartFailed';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          applied
              ? '模型配置已应用，无需重启；当前会话可在聊天右上角直接切换模型'
              : pendingReset
              ? '本机配置已清除并重启；内核侧将在下次连接 Host 时清理'
              : clearedRestartFailed
              ? '模型配置已清除，但本机 Agent 重启失败，请稍后手动重启'
              : result == 'restarted'
              ? '模型配置已保存，本机 Agent 已重启'
              : '模型配置已保存，本机 Agent 已重启（动态应用失败：${result.substring(10)}）',
        ),
      ),
    );
  }

  Future<void> _restartRuntime() async {
    final status = await controller.runtime.restart();
    if (!mounted) return;
    if (!status.isRunning) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('本机 Agent 重启失败：${status.message ?? '未知错误'}')),
      );
      setState(() {});
      return;
    }
    await controller.startLocalMode();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          controller.connected ? '本机 Agent 已重启并重新连接' : '本机 Agent 已重启，正在等待 App 连接',
        ),
      ),
    );
  }

  Future<void> _openWorkspace() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => WorkspacePage(controller: controller)),
    );
    if (!mounted) return;
    if (changed == true) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已选择工作区「${controller.activeWorkspace?.name ?? '默认工作区'}」，新建会话将自动使用该目录',
          ),
        ),
      );
    }
  }

  Future<void> _openAbout() async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const AboutPage()));
  }

  Future<void> _openPlugins() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PluginCenterPage(controller: controller),
      ),
    );
    if (!mounted) return;
    setState(() {});
    _loadPluginSummary();
  }

  Future<void> _openSkills() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => SkillsPage(controller: controller)),
    );
    if (!mounted) return;
    setState(() {});
    _loadSkillSummary();
  }

  Future<void> _openCodeGraph() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CodeGraphSettingsPage(controller: controller),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _openUsage() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => UsagePage(controller: controller)),
    );
    if (!mounted) return;
    _usageSummary = null;
    await _loadUsageSummary();
    if (mounted) setState(() {});
  }

  Future<void> _requestBatteryExemption() async {
    final outcome = await controller.runtime.requestBatteryExemption();
    if (!mounted) return;
    final text = outcome == 'already'
        ? '系统已允许本机 Agent 在后台运行'
        : '请在系统弹窗中允许后台运行；vivo/iQOO 还需在「电池 → 后台耗电管理」放行 MAKERY';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openVendorBattery() async {
    final outcome = await controller.runtime.openVendorBatterySettings();
    if (!mounted) return;
    final text = switch (outcome) {
      'vivo' => '已打开后台耗电管理：请选择「允许后台耗电」',
      'app' => '未找到厂商页面，已打开应用信息；请进入 电池 → 后台耗电管理 → 允许后台耗电',
      _ => '无法打开系统设置，请手动进入 设置 → 电池 → 后台耗电管理',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openVendorAutostart() async {
    final outcome = await controller.runtime.openVendorAutostartSettings();
    if (!mounted) return;
    final text = switch (outcome) {
      'vivo' => '已打开自启动管理：请允许 MAKERY 自启动',
      'app' => '未找到厂商页面，已打开应用信息；请在权限/自启动中允许 MAKERY',
      _ => '无法打开系统设置，请手动在系统设置中允许自启动',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openDeveloperOptions() async {
    final outcome = await controller.runtime.openDeveloperOptions();
    if (!mounted) return;
    final text = switch (outcome) {
      'developer' => '请找到「暂停执行已缓存的应用」并关闭（没有该项可忽略）',
      'app' => '未找到开发者选项，请先在「关于手机」连点版本号开启，再回来设置',
      _ => '无法打开开发者选项，请手动在系统设置中查找',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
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

  Future<void> _removeHost(String address) async {
    await controller.removeHost(address);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已移除 $address')));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final device = controller.device;
    final client = controller.client;
    final addresses = device?.addresses ?? const <String>[];
    final current = client.host ?? device?.host;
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
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    '设置',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
                children: [
                  if (controller.isLocalMode ||
                      controller.localDevice != null ||
                      controller.runtime.status.state != RuntimeState.idle)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 2),
                      child: _statusCard(palette),
                    ),
                  if (AppController.remoteEnabled) ...[
                    const SectionHeader(
                      '当前连接',
                      padding: EdgeInsets.fromLTRB(4, 14, 4, 8),
                    ),
                    _group(palette, [
                      _row(palette, '状态', _phaseLabel(client.phase)),
                      _row(
                        palette,
                        '电脑',
                        device == null
                            ? '未配对'
                            : '${current ?? device.host}:${device.port}',
                      ),
                      _row(palette, '设备名', device?.label ?? '-'),
                      _row(palette, '设备 ID', device?.deviceId ?? '-'),
                      _row(
                        palette,
                        '协议',
                        (client.hello?['proto'] as String?) ?? 'dsm/1',
                      ),
                    ]),
                  ],
                  if (controller.isLocalMode ||
                      controller.localDevice != null ||
                      controller.runtime.status.state != RuntimeState.idle) ...[
                    const SectionHeader(
                      '核心',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      _row(
                        palette,
                        '模型服务',
                        controller.specialEdition != null
                            ? '内置 ${controller.specialEdition!.providers.length} 个供应商 · ${controller.specialEdition!.models.length} 个模型'
                            : '供应商 / 端点 / API / 模型',
                        icon: Icons.tune_rounded,
                        onTap: _openModelSettings,
                      ),
                      _row(
                        palette,
                        '插件中心',
                        _pluginSummary ?? '已安装 / 启停 / 详情',
                        icon: Icons.extension_outlined,
                        onTap: _openPlugins,
                      ),
                      _row(
                        palette,
                        '技能',
                        _skillSummary ?? '内置 / 导入 / 启停',
                        icon: Icons.auto_awesome_outlined,
                        onTap: _openSkills,
                      ),
                      _row(
                        palette,
                        '代码图谱',
                        controller.codeGraphEnabled
                            ? '已启用 · 本地代码索引'
                            : '已关闭 · 实验功能',
                        icon: Icons.account_tree_outlined,
                        onTap: _openCodeGraph,
                      ),
                      _row(
                        palette,
                        '用量统计',
                        _usageSummary ?? 'Token / 缓存 / 会话明细',
                        icon: Icons.insights_outlined,
                        onTap: _openUsage,
                      ),
                      _row(
                        palette,
                        '工作区与存储',
                        controller.activeWorkspace?.name ?? '自动分配',
                        icon: Icons.folder_outlined,
                        onTap: _openWorkspace,
                      ),
                    ]),
                    const SectionHeader(
                      '模式',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      _row(
                        palette,
                        '学习模式',
                        controller.studyAvailable
                            ? '诊断式评分与追问'
                            : '插件未启用',
                        icon: Icons.school_outlined,
                        onTap: _openStudy,
                      ),
                    ]),
                    const SectionHeader(
                      '系统',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      _row(
                        palette,
                        '电池优化',
                        '系统后台白名单',
                        icon: Icons.battery_saver_rounded,
                        onTap: _requestBatteryExemption,
                      ),
                      _row(
                        palette,
                        '后台耗电管理',
                        '允许后台耗电',
                        icon: Icons.battery_charging_full_rounded,
                        onTap: _openVendorBattery,
                      ),
                      _row(
                        palette,
                        '自启动',
                        'vivo / iQOO 自启动管理',
                        icon: Icons.rocket_launch_outlined,
                        onTap: _openVendorAutostart,
                      ),
                      _row(
                        palette,
                        '开发者选项',
                        '关闭「暂停执行已缓存的应用」',
                        icon: Icons.developer_mode_rounded,
                        onTap: _openDeveloperOptions,
                      ),
                    ]),
                    const SectionHeader(
                      '诊断',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      _row(
                        palette,
                        '重启本机 Agent',
                        '',
                        icon: Icons.restart_alt_rounded,
                        onTap: _restartRuntime,
                      ),
                      _row(
                        palette,
                        '查看日志',
                        '',
                        icon: Icons.article_outlined,
                        onTap: _showLogs,
                      ),
                    ]),
                  ],
                  if (AppController.remoteEnabled && addresses.isNotEmpty) ...[
                    const SectionHeader(
                      '连接地址',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      for (final address in addresses)
                        _addressRow(
                          palette,
                          address,
                          current,
                          addresses.length > 1,
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                        child: Text(
                          '重连时按顺序尝试，成功后会记住这条地址。',
                          style: TextStyle(
                            color: palette.faint,
                            fontSize: 11,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ]),
                  ],
                  if (AppController.remoteEnabled) ...[
                    const SectionHeader(
                      '证书指纹',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(
                          device == null
                              ? '-'
                              : formatFingerprint(device.fingerprint),
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11,
                            height: 1.55,
                            fontFamily: AppFonts.mono,
                            fontFamilyFallback: AppFonts.monoFallback,
                          ),
                        ),
                      ),
                    ]),
                  ],
                  const SectionHeader(
                    '外观',
                    padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                  ),
                  _group(palette, [
                    _row(
                      palette,
                      '主题',
                      _themeLabel(controller.themeMode),
                      onTap: () async {
                        final selected = await showAppearanceSheet(
                          context,
                          controller.themeMode,
                        );
                        if (selected != null) {
                          await controller.setThemeMode(selected);
                        }
                      },
                    ),
                  ]),
                  if (AppController.remoteEnabled) ...[
                    const SectionHeader(
                      '操作',
                      padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                    ),
                    _group(palette, [
                      _row(
                        palette,
                        '重新连接',
                        '',
                        icon: Icons.refresh_rounded,
                        onTap: () async {
                          await controller.reconnect();
                          if (context.mounted) Navigator.of(context).pop();
                        },
                      ),
                      _row(
                        palette,
                        '解除配对并清除令牌',
                        '',
                        icon: Icons.link_off_rounded,
                        danger: true,
                        onTap: () async {
                          await controller.forgetDevice();
                          if (context.mounted) Navigator.of(context).pop();
                        },
                      ),
                    ]),
                  ],
                  const SectionHeader(
                    '关于',
                    padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                  ),
                  _group(palette, [
                    _row(
                      palette,
                      '版本与组件',
                      '应用版本 / 网关 / 运行时',
                      icon: Icons.info_outline_rounded,
                      onTap: _openAbout,
                    ),
                  ]),
                  const SizedBox(height: 26),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        color: palette.success,
                        size: 17,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          AppController.remoteEnabled
                              ? '连接在局域网或私有组网内建立，公网地址默认会被网关拒绝。'
                                    '证书指纹固定后，证书变化会被拒绝。'
                              : '本机 Agent 只监听 127.0.0.1；远程连接功能已暂时关闭。',
                          style: TextStyle(
                            color: palette.faint,
                            fontSize: 12,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(AppPalette palette) {
    final status = controller.runtime.status;
    final running = status.isRunning;
    final port = status.port > 0 ? status.port : 9450;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: running ? palette.text : palette.faint,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _runtimeLabel(status),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (status.version != null && status.version!.isNotEmpty)
                Text(
                  'v${status.version}',
                  style: TextStyle(color: palette.muted, fontSize: 11.5),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '127.0.0.1:$port · ${controller.connected ? '已连接' : '未连接'}',
            style: TextStyle(color: palette.muted, fontSize: 11.5),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _statusButton(
                icon: Icons.restart_alt_rounded,
                label: '重启',
                onTap: _restartRuntime,
              ),
              const SizedBox(width: 4),
              _statusButton(
                icon: Icons.article_outlined,
                label: '日志',
                onTap: _showLogs,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }

  Widget _addressRow(
    AppPalette palette,
    String address,
    String? current,
    bool removable,
  ) {
    final active = address == current;
    final kind = classifyHost(address);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 10, removable ? 6 : 16, 10),
      child: Row(
        children: [
          Icon(
            active ? Icons.check_circle_rounded : Icons.circle_outlined,
            size: 18,
            color: active ? palette.text : palette.faint,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontFamily: AppFonts.mono,
                    fontFamilyFallback: AppFonts.monoFallback,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  active ? '${hostKindLabel(kind)} · 当前' : hostKindLabel(kind),
                  style: TextStyle(color: palette.muted, fontSize: 11),
                ),
              ],
            ),
          ),
          if (removable)
            IconButton(
              onPressed: () => _removeHost(address),
              tooltip: '移除地址',
              icon: Icon(
                Icons.remove_circle_outline_rounded,
                size: 19,
                color: palette.faint,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openStudy() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudyModePage(controller: controller),
      ),
    );
  }

  Widget _group(AppPalette palette, List<Widget> children) {
    return SettingsGroup(children: children);
  }

  Widget _row(
    AppPalette palette,
    String label,
    String value, {
    IconData? icon,
    VoidCallback? onTap,
    bool danger = false,
  }) {
    return SettingsTile(
      title: label,
      value: value,
      icon: icon,
      onTap: onTap,
      danger: danger,
    );
  }

  String _themeLabel(ThemeMode mode) => switch (mode) {
    ThemeMode.light => '浅色',
    ThemeMode.dark => '深色',
    ThemeMode.system => '跟随系统',
  };

  String _phaseLabel(ConnectionPhase phase) => switch (phase) {
    ConnectionPhase.connected => '已连接',
    ConnectionPhase.connecting => '连接中',
    ConnectionPhase.pairingRequired => '等待配对',
    ConnectionPhase.reconnecting => '重连中',
    ConnectionPhase.error => '连接失败',
    ConnectionPhase.disconnected => '未连接',
  };
}
