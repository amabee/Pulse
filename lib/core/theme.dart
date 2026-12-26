import 'package:flutter/material.dart';

/// Colors from design/design-rules.md.
class PulseColors extends ThemeExtension<PulseColors> {
  const PulseColors({
    required this.background,
    required this.ink,
    required this.quiet,
    required this.fill,
    required this.onFill,
    required this.glass,
    required this.glassEdge,
    required this.bar,
  });

  final Color background;
  final Color ink;
  final Color quiet;
  final Color fill;
  final Color onFill;
  final Color glass;
  final Color glassEdge;
  final Color bar;

  static const dark = PulseColors(
    background: Color(0xff121715),
    ink: Color(0xfff4f3ef),
    quiet: Color(0xffbfc3bf),
    fill: Color(0xfff6f4ee),
    onFill: Color(0xff141414),
    glass: Color(0x1cf4f3ef),
    glassEdge: Color(0x1fffffff),
    bar: Color(0xb3121715),
  );
  static const light = PulseColors(
    background: Color(0xfff8f4ee),
    ink: Color(0xff1b1a18),
    quiet: Color(0xff57544e),
    fill: Color(0xff1b1a18),
    onFill: Color(0xffffffff),
    glass: Color(0x99fffdf9),
    glassEdge: Color(0xb3ffffff),
    bar: Color(0xc7f8f4ee),
  );

  @override
  PulseColors copyWith() => this;
  @override
  PulseColors lerp(PulseColors? other, double t) => other == null || t < 0.5 ? this : other;
}

extension PulseContext on BuildContext {
  PulseColors get colors => Theme.of(this).extension<PulseColors>()!;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Duration motion(int ms) => MediaQuery.disableAnimationsOf(this) ? Duration.zero : Duration(milliseconds: ms);
}

double contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

/// The soft color a title gives its page. Null for gray or missing artwork.
/// The result always keeps small text readable on top of it.
Color? tintFor(String? hex, PulseColors colors, {required bool dark}) {
  final value = hex == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex) ? null : int.parse(hex.substring(1), radix: 16);
  if (value == null) return null;
  var hsl = HSLColor.fromColor(Color(0xff000000 | value));
  if (hsl.saturation < 0.12) return null;
  hsl = hsl.withSaturation(hsl.saturation.clamp(0.25, 0.6)).withLightness(dark ? 0.22 : 0.86);
  while (contrast(colors.quiet, hsl.toColor()) < 4.5) {
    final next = hsl.lightness + (dark ? -0.02 : 0.02);
    if (next <= 0.02 || next >= 0.98) break;
    hsl = hsl.withLightness(next);
  }
  return hsl.toColor();
}

ThemeData pulseTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark ? PulseColors.dark : PulseColors.light;
  final base = ThemeData(
    brightness: brightness,
    fontFamily: 'MonaSans',
    fontFamilyFallback: const ['MonaSansExt'],
    scaffoldBackgroundColor: colors.background,
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff4c6b5d), brightness: brightness).copyWith(
      primary: colors.fill,
      onPrimary: colors.onFill,
      surface: colors.background,
      onSurface: colors.ink,
    ),
    splashFactory: InkSparkle.splashFactory,
    extensions: [colors],
  );
  TextStyle style(double size, int weight, {double height = 1.3, double spacing = 0, Color? color}) => TextStyle(
        fontFamily: 'MonaSans',
        fontFamilyFallback: const ['MonaSansExt'],
        fontSize: size,
        fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
        fontVariations: [FontVariation('wght', weight.toDouble())],
        height: height,
        letterSpacing: spacing,
        color: color ?? colors.ink,
      );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      displaySmall: style(37, 680, height: 1.04, spacing: -1.1),
      headlineMedium: style(31, 680, height: 1.1, spacing: -0.8),
      titleLarge: style(19.5, 650, height: 1.2, spacing: -0.3),
      titleMedium: style(15.5, 620, height: 1.25),
      bodyLarge: style(16, 430, height: 1.45),
      bodyMedium: style(14, 430, color: colors.quiet),
      labelLarge: style(16, 620, height: 1.2),
      labelSmall: style(12, 560, height: 1.2, color: colors.quiet),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: brightness == Brightness.dark ? const Color(0xff1b211f) : const Color(0xfffffefc),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors.fill,
      contentTextStyle: style(14.5, 500, color: colors.onFill),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}
