import 'package:flutter/material.dart';

import 'theme.dart';

class CircleIconButton extends StatelessWidget {
  const CircleIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.size = 44,
    this.iconSize = 21,
    this.color,
    this.background,
    this.elevated = true,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double iconSize;
  final Color? color;
  final Color? background;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final button = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? palette.surface,
        shape: BoxShape.circle,
        boxShadow: elevated
            ? [BoxShadow(color: palette.shadow, blurRadius: 18, offset: const Offset(0, 6))]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Icon(icon, size: iconSize, color: color ?? palette.text),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: palette.faint.withValues(alpha: 0.65), width: 1.2),
      ),
      alignment: Alignment.center,
      child: Container(
        width: size * 0.38,
        height: size * 0.38,
        decoration: BoxDecoration(color: palette.text, shape: BoxShape.circle),
      ),
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing, this.padding = const EdgeInsets.fromLTRB(20, 22, 20, 8)});

  final String text;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: palette.muted,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.2,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: palette.faint, size: 30),
              const SizedBox(height: 12),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.text, fontSize: 17, fontWeight: FontWeight.w600),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.muted, fontSize: 13, height: 1.5),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

/// Small grabber at the top of a bottom sheet.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    // Many sheet bodies use CrossAxisAlignment.stretch. A bare Container
    // would then be stretched to the full sheet width and read as a divider
    // instead of a grabber.
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.palette.hairline,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

class SheetAction extends StatelessWidget {
  const SheetAction({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = danger ? palette.danger : palette.text;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
        child: Row(
          children: [
            Icon(icon, size: 21, color: danger ? palette.danger : palette.muted),
            const SizedBox(width: 16),
            Expanded(
              child: Text(label, style: TextStyle(color: color, fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared appearance picker. Returns the chosen mode, or null when dismissed.
Future<ThemeMode?> showAppearanceSheet(BuildContext context, ThemeMode current) {
  return showModalBottomSheet<ThemeMode>(
    context: context,
    builder: (sheetContext) {
      final palette = sheetContext.palette;
      Widget tile(ThemeMode mode, String label) {
        final active = current == mode;
        return InkWell(
          onTap: () => Navigator.of(sheetContext).pop(mode),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
            child: Row(
              children: [
                Expanded(child: Text(label, style: TextStyle(color: palette.text, fontSize: 16))),
                if (active) Icon(Icons.check_rounded, size: 20, color: palette.accent),
              ],
            ),
          ),
        );
      }

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 6),
              child: Text('外观', style: TextStyle(color: palette.text, fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            tile(ThemeMode.system, '跟随系统'),
            tile(ThemeMode.light, '浅色'),
            tile(ThemeMode.dark, '深色'),
            const SizedBox(height: 12),
          ],
        ),
      );
    },
  );
}

String relativeTime(int millis) {  if (millis <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(millis);
  final diff = DateTime.now().difference(date);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inDays < 1) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
