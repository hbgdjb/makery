import 'package:flutter/material.dart';

import '../../core/version_info.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  VersionInfo? _info;

  @override
  void initState() {
    super.initState();
    VersionInfo.load().then((value) {
      if (mounted) setState(() => _info = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final info = _info;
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
                    '关于',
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
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MAKERY',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          info?.display ?? '读取版本信息…',
                          style: TextStyle(
                            color: palette.text,
                            fontSize: 15,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (info != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            '${info.editionLabel} · ${info.abiLabel}',
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Text(
                          '你的手机 Agent 创作间 · 基于 DSH 内核深度改造',
                          style: TextStyle(
                            color: palette.faint,
                            fontSize: 11,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SectionHeader(
                    '组件',
                    padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
                  ),
                  SettingsGroup(
                    children: [
                      SettingsTile(
                        title: '网关',
                        value: info?.gateway ?? '-',
                        icon: Icons.hub_outlined,
                      ),
                      SettingsTile(
                        title: '本地运行时',
                        value: _runtimeLabel(info),
                        icon: Icons.memory_rounded,
                      ),
                      SettingsTile(
                        title: '内核引擎',
                        value: info == null ? '-' : 'DSH ${info.dsh}',
                        icon: Icons.terminal_rounded,
                      ),
                      SettingsTile(
                        title: '构建时间',
                        value: info?.builtAtLabel ?? '-',
                        icon: Icons.schedule_rounded,
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
                    child: Text(
                      '版本号在构建时写入 APK；报告问题或比较安装包时，请附上这里的应用版本和构建号。',
                      style: TextStyle(
                        color: palette.faint,
                        fontSize: 11,
                        height: 1.6,
                      ),
                    ),
                  ),
                  const SectionHeader(
                    '许可',
                    padding: EdgeInsets.fromLTRB(4, 22, 4, 8),
                  ),
                  SettingsGroup(
                    children: [
                      SettingsTile(
                        title: '开源许可',
                        subtitle: 'Flutter、本地运行时与字体',
                        icon: Icons.description_outlined,
                        onTap: () => showLicensePage(
                          context: context,
                          applicationName: 'MAKERY',
                          applicationVersion: info?.display ?? '',
                          applicationLegalese: 'Allo / 寒蝉全圆体 · SIL OFL 1.1',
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

  String _runtimeLabel(VersionInfo? info) {
    if (info == null) return '-';
    final marker = info.runtime;
    const prefix = 'dsh-0.2.2-rc.1-';
    return marker.startsWith(prefix) ? marker.substring(prefix.length) : marker;
  }
}
