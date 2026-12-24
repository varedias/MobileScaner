import 'package:flutter/material.dart';

/// Fallback font families for CJK glyphs that Instrument Sans does not cover.
///
/// Tried in order. Android also falls back to the system CJK font when none of
/// these families is installed, so Chinese text always renders on device.
const List<String> kPtFontFallback = <String>[
  'Noto Sans SC',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
  'PingFang SC',
  'Microsoft YaHei',
];

/// PointTrail dark palette (tokens from the bridge contract + reference UI).
abstract final class PtColors {
  static const Color bg = Color(0xFF060B12);
  static const Color bgDeep = Color(0xFF04080D);
  static const Color surface = Color(0xFF0E1B26);
  static const Color surfaceRaised = Color(0xFF12222F);
  static const Color surfaceHigh = Color(0xFF1A3343);
  static const Color border = Color(0xFF1E3442);
  static const Color borderStrong = Color(0xFF2B4A5C);

  static const Color accent = Color(0xFF63E6C4);
  static const Color accentBright = Color(0xFF8CF5DA);
  static const Color accentDeep = Color(0xFF1D8C7A);
  static const Color accentSurface = Color(0xFF152D36);
  static const Color accentInk = Color(0xFF04211D);

  static const Color text = Color(0xFFE8F0F5);
  static const Color textSoft = Color(0xFFC3D2DC);
  static const Color muted = Color(0xFF8CA0AE);
  static const Color faint = Color(0xFF5F7584);

  static const Color warning = Color(0xFFF5A65B);
  static const Color warningBright = Color(0xFFFFC98A);
  static const Color warningSurface = Color(0xFF3A2A1E);
  static const Color warningBorder = Color(0xFF5C4128);
  static const Color danger = Color(0xFFFF8676);
  static const Color dangerSurface = Color(0xFF3D1F1D);
  static const Color info = Color(0xFF86CBEF);

  static const Color panelTop = Color(0xF7142634);
  static const Color panelBottom = Color(0xF60A151F);
  static const Color glass = Color(0xE612222F);
  static const Color glassStrong = Color(0xF20E1B26);
  static const Color scrimBlack = Color(0x33000000);

  /// Dark translucent plate behind the brand wordmark on a light map backdrop
  /// (keeps the white "PointTrail" wordmark at high contrast).
  static const Color headerPlate = Color(0xF212222F);

  /// Text/icon colours used on the light map backdrop option.
  static const Color lightSurface = Color(0xEAF3F6F9);
  static const Color lightBorder = Color(0xFFCAD6DE);
  static const Color lightText = Color(0xFF10202B);
  static const Color lightMuted = Color(0xFF4D616F);
}

/// Corner radii shared by cards, panel, buttons and tiles.
abstract final class PtRadii {
  static const double panel = 26;
  static const double card = 18;
  static const double tile = 15;
  static const double button = 14;
  static const double chip = 11;
  static const double field = 12;
  static const double fab = 19;
}

/// Common type styles. Sizes are logical pixels and respect the system text
/// scaler wherever they are used with `Text`.
abstract final class PtText {
  static const TextStyle brand = TextStyle(
    fontSize: 25,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    height: 1.1,
    color: PtColors.text,
  );

  static const TextStyle panelTitle = TextStyle(
    fontSize: 21,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    height: 1.15,
    color: PtColors.text,
  );

  static const TextStyle heroTitle = TextStyle(
    fontSize: 30,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    height: 1.15,
    color: PtColors.text,
  );

  static const TextStyle section = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.3,
    height: 1.2,
    color: PtColors.muted,
  );

  static const TextStyle tileTitle = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w600,
    height: 1.2,
    color: PtColors.text,
  );

  static const TextStyle tileValue = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: PtColors.muted,
  );

  static const TextStyle body = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
    color: PtColors.text,
  );

  static const TextStyle bodyStrong = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w600,
    height: 1.35,
    color: PtColors.text,
  );

  static const TextStyle muted = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.4,
    color: PtColors.muted,
  );

  static const TextStyle caption = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: PtColors.muted,
  );

  static const TextStyle chip = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    height: 1.2,
    color: PtColors.text,
  );

  static const TextStyle button = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w600,
    height: 1.2,
    letterSpacing: 0.1,
  );

  static const TextStyle metricLabel = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w500,
    height: 1.2,
    letterSpacing: 0.2,
    color: PtColors.muted,
  );

  static const TextStyle metricValue = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    height: 1.15,
    letterSpacing: -0.3,
    color: PtColors.text,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  static const TextStyle mono = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    height: 1.5,
    color: PtColors.textSoft,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  static const TextStyle error = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    height: 1.35,
    color: PtColors.danger,
  );

  /// Creates a copy of [style] with the given colour, keeping other tokens.
  static TextStyle tint(TextStyle style, Color color) =>
      style.copyWith(color: color);
}

/// Builds the Material 3 dark theme used across the app. A single theme is
/// intentional: PointTrail is a dark map-first tool, and the `background`
/// visual setting only affects the native map/legend contrast.
ThemeData buildPointTrailTheme() {
  const fallbackFonts = kPtFontFallback;
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: PtColors.accent,
    onPrimary: PtColors.accentInk,
    secondary: PtColors.accent,
    onSecondary: PtColors.accentInk,
    error: PtColors.danger,
    onError: Color(0xFF2A0906),
    surface: PtColors.surface,
    onSurface: PtColors.text,
    surfaceContainerHighest: PtColors.surfaceRaised,
    onSurfaceVariant: PtColors.muted,
    outline: PtColors.border,
    outlineVariant: PtColors.border,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: PtColors.text,
    onInverseSurface: PtColors.surface,
    inversePrimary: PtColors.accentDeep,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: PtColors.bg,
    canvasColor: PtColors.surface,
    fontFamily: 'InstrumentSans',
    fontFamilyFallback: fallbackFonts,
    visualDensity: VisualDensity.standard,
    splashFactory: InkRipple.splashFactory,
    splashColor: PtColors.accent.withValues(alpha: 0.08),
    highlightColor: PtColors.accent.withValues(alpha: 0.04),
    hoverColor: Colors.white.withValues(alpha: 0.04),
    dividerColor: PtColors.border,
    disabledColor: PtColors.faint,
  );

  final textTheme = base.textTheme.apply(
    bodyColor: PtColors.text,
    displayColor: PtColors.text,
    fontFamily: 'InstrumentSans',
    fontFamilyFallback: fallbackFonts,
  );

  return base.copyWith(
    textTheme: textTheme,
    iconTheme: const IconThemeData(color: PtColors.textSoft, size: 22),
    dividerTheme: const DividerThemeData(
      color: PtColors.border,
      thickness: 1,
      space: 1,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      preferBelow: true,
      decoration: BoxDecoration(
        color: const Color(0xFF1C3646),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: PtColors.borderStrong),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Colors.black54,
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      textStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: PtColors.text,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.3,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF1A3444),
      elevation: 0,
      // Default margin: keep the floating SnackBar clear of the FAB row.
      insetPadding: const EdgeInsets.fromLTRB(14, 0, 14, 78),
      contentTextStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: PtColors.text,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        height: 1.35,
      ),
      actionTextColor: PtColors.accent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: PtColors.borderStrong),
      ),
      dismissDirection: DismissDirection.horizontal,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xFF0F1E2A),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: PtColors.borderStrong),
      ),
      titleTextStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: PtColors.text,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        height: 1.25,
      ),
      contentTextStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: PtColors.textSoft,
        fontSize: 14,
        height: 1.45,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: PtColors.surfaceRaised,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      hintStyle: const TextStyle(color: PtColors.faint, fontSize: 13.5),
      labelStyle: const TextStyle(color: PtColors.muted, fontSize: 13),
      floatingLabelStyle: const TextStyle(
        color: PtColors.accent,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      helperStyle: const TextStyle(color: PtColors.muted, fontSize: 11.5),
      helperMaxLines: 3,
      errorStyle: const TextStyle(
        color: PtColors.danger,
        fontSize: 11.5,
        height: 1.3,
      ),
      errorMaxLines: 3,
      prefixIconColor: PtColors.muted,
      suffixIconColor: PtColors.muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PtRadii.field),
        borderSide: const BorderSide(color: PtColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PtRadii.field),
        borderSide: const BorderSide(color: PtColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PtRadii.field),
        borderSide: const BorderSide(color: PtColors.accent, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PtRadii.field),
        borderSide: const BorderSide(color: PtColors.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PtRadii.field),
        borderSide: const BorderSide(color: PtColors.danger, width: 1.4),
      ),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: PtColors.accent,
      inactiveTrackColor: PtColors.border,
      disabledActiveTrackColor: PtColors.borderStrong,
      disabledInactiveTrackColor: PtColors.border,
      thumbColor: PtColors.accent,
      disabledThumbColor: PtColors.faint,
      overlayColor: PtColors.accent.withValues(alpha: 0.14),
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: Colors.transparent,
      tickMarkShape: SliderTickMarkShape.noTickMark,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      trackShape: const RoundedRectSliderTrackShape(),
      padding: const EdgeInsets.symmetric(horizontal: 2),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) {
          return states.contains(WidgetState.selected)
              ? PtColors.accentDeep
              : PtColors.faint;
        }
        return states.contains(WidgetState.selected)
            ? PtColors.accentInk
            : PtColors.muted;
      }),
      trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) {
          return states.contains(WidgetState.selected)
              ? PtColors.accentDeep.withValues(alpha: 0.35)
              : PtColors.surfaceHigh;
        }
        return states.contains(WidgetState.selected)
            ? PtColors.accent
            : PtColors.surfaceHigh;
      }),
      trackOutlineColor: WidgetStateProperty.all<Color?>(Colors.transparent),
      materialTapTargetSize: MaterialTapTargetSize.padded,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: PtColors.accent,
      linearTrackColor: PtColors.border,
      linearMinHeight: 3,
      refreshBackgroundColor: PtColors.surfaceRaised,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: PtColors.accent,
      selectionColor: PtColors.accent.withValues(alpha: 0.32),
      selectionHandleColor: PtColors.accent,
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: PtColors.accent,
        textStyle: const TextStyle(
          fontFamily: 'InstrumentSans',
          fontFamilyFallback: kPtFontFallback,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.2,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: PtColors.text,
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: PtColors.accent,
      textColor: PtColors.text,
      contentPadding: EdgeInsets.symmetric(horizontal: 4),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all<Color?>(
        PtColors.muted.withValues(alpha: 0.35),
      ),
      radius: const Radius.circular(4),
      thickness: WidgetStateProperty.all<double>(3.5),
    ),
  );
}
