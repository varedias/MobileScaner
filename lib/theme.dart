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

/// PointTrail light palette — borrowed from the Capture reference UI
/// (white cards on a soft grey-blue page, blue primary, green action buttons,
/// amber stop, light-blue active tabs).
///
/// Token names are kept stable from the previous dark palette so every page
/// and shared widget continues to compile; only the values changed.
abstract final class PtColors {
  // ---- Surfaces -----------------------------------------------------------
  static const Color bg = Color(0xFFF3F6FA);
  static const Color bgDeep = Color(0xFFE9EFF6);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceRaised = Color(0xFFF8FAFC);
  static const Color surfaceHigh = Color(0xFFEEF3F8);
  static const Color border = Color(0xFFE5E7EB);
  static const Color borderStrong = Color(0xFFCBD5E1);

  // ---- Brand / action -----------------------------------------------------
  /// Capture primary blue (#005B8F).
  static const Color accent = Color(0xFF005B8F);
  static const Color accentBright = Color(0xFF0B74B0);
  static const Color accentDeep = Color(0xFF00476F);

  /// Light-blue active tab / selected chip fill (#DCEBFB).
  static const Color accentSurface = Color(0xFFDCEBFB);

  /// Text/icon colour on [accent] (white) — also the legacy `accentInk` token.
  static const Color accentInk = Color(0xFFFFFFFF);

  /// Capture-style green primary action (#16A34A).
  static const Color success = Color(0xFF16A34A);
  static const Color successBright = Color(0xFF15803D);
  static const Color successSurface = Color(0xFFDCFCE7);
  static const Color successBorder = Color(0xFF86EFAC);

  /// Teal secondary accent (#00A3A3).
  static const Color teal = Color(0xFF00A3A3);

  /// Active / selected-tab ink (#005B8F is [accent]; this is the dark blue
  /// used on the light-blue fill).
  static const Color primary = Color(0xFF005B8F);
  static const Color primarySurface = Color(0xFFDCEBFB);

  // ---- Text ---------------------------------------------------------------
  static const Color text = Color(0xFF1F2937);
  static const Color textSoft = Color(0xFF334155);
  static const Color muted = Color(0xFF64748B);
  static const Color faint = Color(0xFF94A3B8);

  // ---- Feedback -----------------------------------------------------------
  /// Amber used by the stop-and-save button.
  static const Color warning = Color(0xFFD97706);
  static const Color warningBright = Color(0xFFB45309);
  static const Color warningSurface = Color(0xFFFEF3C7);
  static const Color warningBorder = Color(0xFFFDE68A);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerSurface = Color(0xFFFEE2E2);
  static const Color info = Color(0xFF0369A1);

  // ---- Legacy surface aliases (now white / light) -------------------------
  static const Color panelTop = Color(0xFFFFFFFF);
  static const Color panelBottom = Color(0xFFF8FAFC);
  static const Color glass = Color(0xFFFFFFFF);
  static const Color glassStrong = Color(0xFFFFFFFF);
  static const Color scrimBlack = Color(0x66000000);

  /// Plate behind the brand wordmark on a map backdrop (light now).
  static const Color headerPlate = Color(0xFFFFFFFF);

  /// Text/icon colours used by the viewer's light map backdrop option.
  static const Color lightSurface = Color(0xEAF3F6F9);
  static const Color lightBorder = Color(0xFFCAD6DE);
  static const Color lightText = Color(0xFF10202B);
  static const Color lightMuted = Color(0xFF4D616F);
}

/// Corner radii shared by cards, panels, buttons and tiles.
abstract final class PtRadii {
  static const double panel = 20;
  static const double card = 14;
  static const double tile = 12;
  static const double button = 12;
  static const double chip = 10;
  static const double field = 10;
  static const double fab = 18;
}

/// Common type styles. Sizes are logical pixels and respect the system text
/// scaler wherever they are used with `Text`.
abstract final class PtText {
  static const TextStyle brand = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    height: 1.1,
    color: PtColors.text,
  );

  static const TextStyle panelTitle = TextStyle(
    fontSize: 19,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.1,
    height: 1.2,
    color: PtColors.text,
  );

  static const TextStyle heroTitle = TextStyle(
    fontSize: 26,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    height: 1.15,
    color: PtColors.text,
  );

  static const TextStyle section = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.3,
    height: 1.2,
    color: PtColors.muted,
  );

  static const TextStyle tileTitle = TextStyle(
    fontSize: 13.5,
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
    height: 1.4,
    color: PtColors.text,
  );

  static const TextStyle bodyStrong = TextStyle(
    fontSize: 14,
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
    fontSize: 21,
    fontWeight: FontWeight.w700,
    height: 1.15,
    letterSpacing: -0.3,
    color: PtColors.text,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  static const TextStyle mono = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    height: 1.45,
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

/// Builds the Material 3 light theme used across the app: Capture-style white
/// cards on a soft grey-blue page, blue primary accents and green actions.
ThemeData buildPointTrailTheme() {
  const fallbackFonts = kPtFontFallback;
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: PtColors.accent,
    onPrimary: Colors.white,
    secondary: PtColors.teal,
    onSecondary: Colors.white,
    error: PtColors.danger,
    onError: Colors.white,
    surface: PtColors.surface,
    onSurface: PtColors.text,
    surfaceContainerHighest: PtColors.surfaceHigh,
    onSurfaceVariant: PtColors.muted,
    outline: PtColors.borderStrong,
    outlineVariant: PtColors.border,
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: PtColors.text,
    onInverseSurface: Colors.white,
    inversePrimary: PtColors.accentSurface,
    primaryContainer: PtColors.accentSurface,
    onPrimaryContainer: PtColors.accentDeep,
    secondaryContainer: Color(0xFFCCFBF1),
    onSecondaryContainer: Color(0xFF134E4A),
    surfaceContainerLow: Color(0xFFF8FAFC),
    surfaceContainer: Color(0xFFF1F5F9),
    surfaceContainerHigh: Color(0xFFEEF3F8),
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: PtColors.bg,
    canvasColor: PtColors.surface,
    cardColor: PtColors.surface,
    fontFamily: 'InstrumentSans',
    fontFamilyFallback: fallbackFonts,
    visualDensity: VisualDensity.standard,
    splashFactory: InkRipple.splashFactory,
    splashColor: PtColors.accent.withValues(alpha: 0.08),
    highlightColor: PtColors.accent.withValues(alpha: 0.05),
    hoverColor: Colors.black.withValues(alpha: 0.03),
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
    cardTheme: CardThemeData(
      color: PtColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 1,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PtRadii.card),
        side: const BorderSide(color: PtColors.border),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: PtColors.surface,
      foregroundColor: PtColors.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: PtColors.textSoft, size: 22),
      titleTextStyle: TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: fallbackFonts,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: PtColors.text,
        height: 1.2,
      ),
    ),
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
        color: PtColors.text,
        borderRadius: BorderRadius.circular(8),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      textStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        height: 1.3,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: PtColors.text,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentTextStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: Colors.white,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        height: 1.35,
      ),
      actionTextColor: const Color(0xFF93C5FD),
      dismissDirection: DismissDirection.horizontal,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: PtColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: PtColors.border),
      ),
      titleTextStyle: const TextStyle(
        fontFamily: 'InstrumentSans',
        fontFamilyFallback: kPtFontFallback,
        color: PtColors.text,
        fontSize: 18,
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
      fillColor: PtColors.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
        borderSide: const BorderSide(color: PtColors.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(PtRadii.field),
        borderSide: const BorderSide(color: PtColors.borderStrong),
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
      inactiveTrackColor: const Color(0xFFE2E8F0),
      disabledActiveTrackColor: PtColors.borderStrong,
      disabledInactiveTrackColor: PtColors.border,
      thumbColor: PtColors.accent,
      disabledThumbColor: PtColors.faint,
      overlayColor: PtColors.accent.withValues(alpha: 0.12),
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
              ? Colors.white
              : const Color(0xFFE2E8F0);
        }
        return Colors.white;
      }),
      trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.disabled)) {
          return states.contains(WidgetState.selected)
              ? PtColors.accent.withValues(alpha: 0.35)
              : const Color(0xFFE2E8F0);
        }
        return states.contains(WidgetState.selected)
            ? PtColors.accent
            : const Color(0xFFCBD5E1);
      }),
      trackOutlineColor: WidgetStateProperty.all<Color?>(Colors.transparent),
      materialTapTargetSize: MaterialTapTargetSize.padded,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: PtColors.accent,
      linearTrackColor: Color(0xFFE2E8F0),
      linearMinHeight: 3,
      refreshBackgroundColor: PtColors.surface,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: PtColors.accent,
      selectionColor: PtColors.accent.withValues(alpha: 0.22),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: PtColors.textSoft,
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
