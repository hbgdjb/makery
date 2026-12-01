import 'package:flutter/material.dart';

/// App typography. Allo carries Latin and numerals; ChillRound is the CJK
/// fallback, so mixed strings switch families per glyph.
abstract final class AppFonts {
  static const sans = 'Allo';
  static const cjk = 'ChillRound';
  static const sansFallback = <String>['ChillRound'];
  static const mono = 'monospace';
  static const monoFallback = <String>['ChillRound'];
}

extension AppFontStyle on TextStyle {
  TextStyle get appSans => copyWith(
    fontFamily: AppFonts.sans,
    fontFamilyFallback: AppFonts.sansFallback,
  );

  TextStyle get appMono => copyWith(
    fontFamily: AppFonts.mono,
    fontFamilyFallback: AppFonts.monoFallback,
  );
}

/// Semantic colors for one brightness. Widgets read these through
/// `context.palette` so light/dark switching never needs hard-coded colors.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.surface,
    required this.surfaceMuted,
    required this.text,
    required this.muted,
    required this.faint,
    required this.hairline,
    required this.accent,
    required this.success,
    required this.warning,
    required this.danger,
    required this.bubbleUser,
    required this.shadow,
    required this.inverse,
    required this.onInverse,
  });

  final Color bg;
  final Color surface;
  final Color surfaceMuted;
  final Color text;
  final Color muted;
  final Color faint;
  final Color hairline;
  final Color accent;
  final Color success;
  final Color warning;
  final Color danger;
  final Color bubbleUser;
  final Color shadow;

  /// High-contrast button color: black in light mode, white in dark mode.
  final Color inverse;
  final Color onInverse;

  static const light = AppPalette(
    bg: Color(0xFFF5F5F5),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFECECEC),
    text: Color(0xFF0B0B0B),
    muted: Color(0xFF8C8C8C),
    faint: Color(0xFFBDBDBD),
    hairline: Color(0xFFE6E6E6),
    accent: Color(0xFF0B0B0B),
    success: Color(0xFF0B0B0B),
    warning: Color(0xFF8C8C8C),
    danger: Color(0xFFC43A31),
    bubbleUser: Color(0xFFE9E9E9),
    shadow: Color(0x12000000),
    inverse: Color(0xFF0B0B0B),
    onInverse: Color(0xFFFFFFFF),
  );

  static const dark = AppPalette(
    bg: Color(0xFF000000),
    surface: Color(0xFF191919),
    surfaceMuted: Color(0xFF242424),
    text: Color(0xFFF2F2F2),
    muted: Color(0xFF8A8A8A),
    faint: Color(0xFF575757),
    hairline: Color(0xFF2A2A2A),
    accent: Color(0xFFF2F2F2),
    success: Color(0xFFF2F2F2),
    warning: Color(0xFF8A8A8A),
    danger: Color(0xFFFF5A52),
    bubbleUser: Color(0xFF2A2A2A),
    shadow: Color(0x66000000),
    inverse: Color(0xFFF2F2F2),
    onInverse: Color(0xFF0B0B0B),
  );

  @override
  AppPalette copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceMuted,
    Color? text,
    Color? muted,
    Color? faint,
    Color? hairline,
    Color? accent,
    Color? success,
    Color? warning,
    Color? danger,
    Color? bubbleUser,
    Color? shadow,
    Color? inverse,
    Color? onInverse,
  }) {
    return AppPalette(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceMuted: surfaceMuted ?? this.surfaceMuted,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      faint: faint ?? this.faint,
      hairline: hairline ?? this.hairline,
      accent: accent ?? this.accent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      bubbleUser: bubbleUser ?? this.bubbleUser,
      shadow: shadow ?? this.shadow,
      inverse: inverse ?? this.inverse,
      onInverse: onInverse ?? this.onInverse,
    );
  }

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    return AppPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      faint: Color.lerp(faint, other.faint, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      bubbleUser: Color.lerp(bubbleUser, other.bubbleUser, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      inverse: Color.lerp(inverse, other.inverse, t)!,
      onInverse: Color.lerp(onInverse, other.onInverse, t)!,
    );
  }
}

extension PaletteContext on BuildContext {
  AppPalette get palette => Theme.of(this).extension<AppPalette>()!;

  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? AppPalette.dark : AppPalette.light;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF808080),
        brightness: brightness,
      ).copyWith(
        primary: p.inverse,
        onPrimary: p.onInverse,
        secondary: p.text,
        onSecondary: p.bg,
        secondaryContainer: p.surfaceMuted,
        onSecondaryContainer: p.text,
        surface: p.bg,
        onSurface: p.text,
        error: p.danger,
        onError: Colors.white,
        outline: p.hairline,
        outlineVariant: p.hairline,
      );
  final typography = brightness == Brightness.dark
      ? Typography.material2021().white
      : Typography.material2021().black;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: AppFonts.sans,
    fontFamilyFallback: AppFonts.sansFallback,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    extensions: [p],
    textTheme: typography
        .apply(bodyColor: p.text, displayColor: p.text)
        .apply(
          fontFamily: AppFonts.sans,
          fontFamilyFallback: AppFonts.sansFallback,
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: p.text,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ).appSans,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      modalBackgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceMuted,
      hintStyle: TextStyle(color: p.faint, fontSize: 16).appSans,
      labelStyle: TextStyle(color: p.muted).appSans,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(
          color: p.accent.withValues(alpha: 0.7),
          width: 1.2,
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.inverse,
      contentTextStyle: TextStyle(color: p.onInverse, fontSize: 13).appSans,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 0,
    ),
    dividerColor: p.hairline,
    dividerTheme: DividerThemeData(
      color: p.hairline,
      thickness: 0.6,
      space: 0.6,
    ),
    iconTheme: IconThemeData(color: p.text, size: 22),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: 0.22),
      selectionHandleColor: p.accent,
    ),
    splashColor: p.text.withValues(alpha: 0.04),
    highlightColor: p.text.withValues(alpha: 0.03),
  );
}
