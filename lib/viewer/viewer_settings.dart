// Viewer settings, tuning constants and legend/colour helpers for the embedded
// Capture PCD viewer. The colour maths and the distance / height ramps mirror
// Capture's `pcd_viewer_page.dart` (HSV distance colouring 240°→0° and the
// blue→cyan→green→yellow→red distance legend; teal→orange Z-height ramp).
//
// Tuning knobs (kept in one place so the integration lead can adjust them after
// measuring on the emulator) are the `kViewer*` constants below.
library;

import 'package:flutter/painting.dart';

// ---------------------------------------------------------------------------
// Tuning constants (centralised)
// ---------------------------------------------------------------------------

/// Default point size (Capture: 1.2). Slider range 1.0–5.0, step 0.1.
const double kViewerDefaultPointWidth = 1.2;
const double kViewerMinPointWidth = 1.0;
const double kViewerMaxPointWidth = 5.0;

/// Point-size slider step.
const double kViewerPointWidthStep = 0.1;

/// Default / selectable `maxPoints` budgets for the PCD parser (display only).
///
/// Tuned for live display on the emulator: 25,000 points by default keeps the
/// per-frame vertex count (6 vertices / point) and the SwiftShader fill cost
/// manageable while a replay is running; the larger options remain available
/// in 显示设置 → 显示点数.
const int kViewerDefaultDisplayBudget = 25000;
const List<int> kViewerDisplayBudgetOptions = <int>[
  25000,
  50000,
  100000,
  200000,
];

/// While a one/two-finger camera gesture is active the cloud is drawn at most
/// this many points (Capture `_interactionPointLimit`; lowered to 25,000 so
/// gestures stay responsive when a larger display budget is selected),
/// restoring the full display set ~180 ms after the gesture ends.
const int kViewerInteractionPointLimit = 25000;

/// Double-tap pivot picking samples at most this many display points within a
/// 30 px screen radius (Capture `_pickPointBudget` / `_pickRadius`).
const int kViewerPickPointBudget = 120000;
const double kViewerPickRadius = 30;

/// Live snapshot cadence: the host page writes a fresh PCD from the SLAM
/// algorithm's current registered cloud every interval while a replay is
/// active (and once more after it ends). Tuned from 1500 ms → 2000 ms for the
/// live emulator run (fewer file writes/parses and repaints per second).
const Duration kViewerSnapshotInterval = Duration(milliseconds: 2000);

/// Fixed snapshot file name inside `controller.cacheDir` (or the system temp
/// directory when the cache dir is unknown). Overwritten on every refresh.
const String kViewerSnapshotFileName = 'pointtrail_viewer_snapshot.pcd';

/// Flat-colour mode colour (Capture default points are white).
const int kViewerFlatColorArgb = 0xFFFFFFFF;

/// Capture's distance legend stops (Material blue → cyan → green → yellow → red).
const List<int> kDistanceLegendColors = <int>[
  0xFF2196F3,
  0xFF00BCD4,
  0xFF4CAF50,
  0xFFFFEB3B,
  0xFFF44336,
];

/// Teal → orange Z-height ramp stops (same colours as the legacy native legend).
const List<int> kHeightLegendColors = <int>[0xFF1FC7D9, 0xFFFFA63B];

/// Solid flat-colour legend stops.
const List<int> kFlatLegendColors = <int>[
  kViewerFlatColorArgb,
  kViewerFlatColorArgb,
];

/// Height-ramp interpolation stops (teal → orange; 2-stop linear like the old
/// native legend gradient).
const List<int> kViewerHeightStops = kHeightLegendColors;

// ---------------------------------------------------------------------------
// Enums
// ---------------------------------------------------------------------------

/// How display points are coloured. Default is Capture's distance colouring.
enum ViewerColorMode {
  distance('距离着色'),
  height('高度着色'),
  flat('单色');

  const ViewerColorMode(this.label);

  final String label;
}

/// Opaque viewer background. Pure black is Capture's default.
enum ViewerBackground {
  black('纯黑', 0xFF000000),
  deepBlue('深蓝', 0xFF060B12);

  const ViewerBackground(this.label, this.colorValue);

  final String label;
  final int colorValue;

  Color get color => Color(colorValue);
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

/// Immutable display settings of the Capture PCD viewer.
class ViewerSettings {
  const ViewerSettings({
    this.pointWidth = kViewerDefaultPointWidth,
    this.colorMode = ViewerColorMode.distance,
    this.background = ViewerBackground.black,
    this.showAxes = true,
    this.displayBudget = kViewerDefaultDisplayBudget,
  }) : assert(
         pointWidth >= kViewerMinPointWidth &&
             pointWidth <= kViewerMaxPointWidth,
       ),
       assert(displayBudget > 0);

  /// Defaults = Capture viewer: point width 1.2, distance colouring, black
  /// background, axes on, 2.5 万 display points (tuned for live display).
  static const ViewerSettings defaults = ViewerSettings();

  final double pointWidth;
  final ViewerColorMode colorMode;
  final ViewerBackground background;
  final bool showAxes;
  final int displayBudget;

  ViewerSettings copyWith({
    double? pointWidth,
    ViewerColorMode? colorMode,
    ViewerBackground? background,
    bool? showAxes,
    int? displayBudget,
  }) {
    return ViewerSettings(
      pointWidth: snapViewerPointWidth(pointWidth ?? this.pointWidth),
      colorMode: colorMode ?? this.colorMode,
      background: background ?? this.background,
      showAxes: showAxes ?? this.showAxes,
      displayBudget: snapViewerDisplayBudget(
        displayBudget ?? this.displayBudget,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ViewerSettings &&
        other.pointWidth == pointWidth &&
        other.colorMode == colorMode &&
        other.background == background &&
        other.showAxes == showAxes &&
        other.displayBudget == displayBudget;
  }

  @override
  int get hashCode =>
      Object.hash(pointWidth, colorMode, background, showAxes, displayBudget);

  @override
  String toString() =>
      'ViewerSettings(width: $pointWidth, color: ${colorMode.name}, '
      'bg: ${background.name}, axes: $showAxes, budget: $displayBudget)';
}

/// Snaps a point width to the 0.1 slider grid and clamps to 1.0–5.0.
double snapViewerPointWidth(double value) {
  if (!value.isFinite) return kViewerDefaultPointWidth;
  // Round on the 0.1 grid as a decimal (avoids 2.3000000000000003 artefacts).
  final tenths = (value / kViewerPointWidthStep).round();
  final stepped = tenths / 10;
  return stepped.clamp(kViewerMinPointWidth, kViewerMaxPointWidth).toDouble();
}

/// Snaps a display budget to the nearest supported option.
int snapViewerDisplayBudget(int value) {
  var best = kViewerDisplayBudgetOptions.first;
  var bestDelta = (value - best).abs();
  for (final option in kViewerDisplayBudgetOptions) {
    final delta = (value - option).abs();
    if (delta < bestDelta) {
      best = option;
      bestDelta = delta;
    }
  }
  return best;
}

/// Chinese label for a display budget, e.g. 50000 → `5万`, 25000 → `2.5万`.
String viewerBudgetLabel(int budget) {
  final wan = budget / 10000;
  if (wan == wan.roundToDouble()) return '${wan.round()}万';
  return '${wan.toStringAsFixed(1)}万';
}

// ---------------------------------------------------------------------------
// Colour mapping
// ---------------------------------------------------------------------------

/// Capture's distance colour: HSV hue 240° (blue, near) → 0° (red, far) at full
/// saturation/value. [ratio] is `(distance - min) / (max - min)` clamped 0..1.
Color viewerDistanceColor(double ratio) {
  final t = ratio.clamp(0.0, 1.0);
  final hue = 240.0 * (1.0 - t);
  return HSVColor.fromAHSV(1.0, hue, 1.0, 1.0).toColor();
}

/// Z-height colour: teal (low) → orange (high), linearly interpolated over the
/// ramp stops. [ratio] is `(z - zMin) / (zMax - zMin)` clamped 0..1.
Color viewerHeightColor(double ratio) {
  final t = ratio.clamp(0.0, 1.0);
  const stops = kViewerHeightStops;
  final scaled = t * (stops.length - 1);
  final index = scaled.floor().clamp(0, stops.length - 2);
  final local = scaled - index;
  return Color.lerp(Color(stops[index]), Color(stops[index + 1]), local)!;
}

// ---------------------------------------------------------------------------
// Legend
// ---------------------------------------------------------------------------

/// Legend text + gradient stops exposed to the host HUD (above the dock) and to
/// the display-settings overlay.
class ViewerLegend {
  const ViewerLegend({
    required this.text,
    required this.colors,
    this.lowLabel,
    this.highLabel,
  });

  /// e.g. `距离着色 · 0.00 ~ 37.91 m`, `Z 高度 · -4.46 ~ 37.91 m`,
  /// `单色 · #FFFFFF`.
  final String text;

  /// ARGB gradient stops for the bar.
  final List<int> colors;

  /// Optional end labels (Capture's `近 0.00m` / `远 37.91m` for distance).
  final String? lowLabel;
  final String? highLabel;

  @override
  bool operator ==(Object other) {
    return other is ViewerLegend &&
        other.text == text &&
        other.lowLabel == lowLabel &&
        other.highLabel == highLabel &&
        _listEquals(other.colors, colors);
  }

  @override
  int get hashCode =>
      Object.hash(text, lowLabel, highLabel, Object.hashAll(colors));

  @override
  String toString() => 'ViewerLegend($text)';
}

bool _listEquals(List<int> a, List<int> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Builds the host legend for the current viewer settings + stats.
///
/// * distance → `距离着色 · min ~ max m` + Capture's blue→…→red gradient with
///   `近 … m` / `远 … m` end labels;
/// * height → `Z 高度 · zMin ~ zMax m` + teal→orange;
/// * flat → `单色 · #FFFFFF` solid white.
ViewerLegend viewerLegendFor({
  required ViewerColorMode mode,
  required double minDistance,
  required double maxDistance,
  required double zMin,
  required double zMax,
}) {
  switch (mode) {
    case ViewerColorMode.distance:
      final lo = minDistance.toStringAsFixed(2);
      final hi = maxDistance.toStringAsFixed(2);
      return ViewerLegend(
        text: '距离着色 · $lo ~ $hi m',
        colors: kDistanceLegendColors,
        lowLabel: '近 $lo m',
        highLabel: '远 $hi m',
      );
    case ViewerColorMode.height:
      return ViewerLegend(
        text:
            'Z 高度 · ${zMin.toStringAsFixed(2)} ~ ${zMax.toStringAsFixed(2)} m',
        colors: kHeightLegendColors,
      );
    case ViewerColorMode.flat:
      return const ViewerLegend(
        text: '单色 · #FFFFFF',
        colors: kFlatLegendColors,
      );
  }
}
