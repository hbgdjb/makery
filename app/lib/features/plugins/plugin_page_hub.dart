import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../ui/theme.dart';
import 'dsh_web.dart';
import 'plugin_surface.dart';

/// Launcher for global plugin pages (`main` placement).
///
/// This is not a second plugin center: it only starts plugin surfaces and
/// keeps the 内核 Web fallback reachable.
class PluginPageHub extends StatelessWidget {
  const PluginPageHub({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final entries = controller.mainPluginContributions;
        return Scaffold(
          backgroundColor: palette.bg,
          appBar: AppBar(
            backgroundColor: palette.bg,
            surfaceTintColor: Colors.transparent,
            title: Text('插件页面', style: TextStyle(color: palette.text)),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 48, 12, 24),
                  child: Column(
                    children: [
                      Icon(Icons.extension_outlined, size: 36, color: palette.faint),
                      const SizedBox(height: 12),
                      Text(
                        '还没有插件提供全局页面',
                        style: TextStyle(color: palette.muted, fontSize: 14),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '插件在 dsh.mobile 里声明 main 入口后会出现在这里。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.faint, fontSize: 12),
                      ),
                    ],
                  ),
                )
              else
                ...entries.map(
                  (entry) => ListTile(
                    leading: Icon(pluginIcon(entry.icon), color: palette.text),
                    title: Text(
                      entry.title,
                      style: TextStyle(color: palette.text, fontSize: 15),
                    ),
                    subtitle: Text(
                      entry.plugin,
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                    trailing: entry.bridgeUnavailable
                        ? Text('需要更新', style: TextStyle(color: palette.faint, fontSize: 12))
                        : Icon(Icons.chevron_right_rounded, color: palette.faint),
                    enabled: !entry.bridgeUnavailable,
                    onTap: entry.bridgeUnavailable
                        ? null
                        : () => openPluginSurface(context, controller, entry),
                  ),
                ),
              const SizedBox(height: 16),
              ListTile(
                leading: Icon(Icons.open_in_new_rounded, color: palette.muted),
                title: Text(
                  '在内核 Web 中打开',
                  style: TextStyle(color: palette.text, fontSize: 14),
                ),
                subtitle: Text(
                  '插件页面不可用时的兜底入口',
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
                onTap: () => openDshWeb(context, controller),
              ),
            ],
          ),
        );
      },
    );
  }
}
