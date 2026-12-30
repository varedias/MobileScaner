// Viewer settings, tuning constants and legend/colour helpers for the embedded
// Capture PCD viewer. The colour maths and the distance / height ramps mirror
// Capture's `pcd_viewer_page.dart` (HSV distance colouring 240°→0° and the
// blue→cyan→green→yellow→red distance legend; teal→orange Z-height ramp).
//
// Tuning knobs (kept in one place so the integration lead can adjust them after
// measuring on the emulator) are the `kViewer*` constants below.
library;

import 'package:flutter/painting.dart';

import 'viewer_color_pipeline.dart';

// ---------------------------------------------------------------------------
// Tuning constants (centralised)
// ---------------------------------------------------------------------------

/// Default point size (Capture: 1.2). Slider range 1.0–5.0, step 0.1.
const double kViewerDefaultPointWidth = 1.2;
const double kViewerMinPointWidth = 1.0;
const double kViewerMaxPointWidth = 5.0;

/// Point-size slider step.
const double kViewerPointWidthStep = 0.1;

/// While a one/two-finger camera gesture is active the cloud is drawn at most
/// this many points (render-only LOD; display/source/picking/selection/Focus
/// stay on the FULL display set).
const int kViewerInteractionPointLimit = int.fromEnvironment(
  'PT_INTERACTION_POINT_LIMIT',
  defaultValue: 25000,
);

/// Phase 2 / P2-2 — persistent render-only point budget for non-interacting
/// frames (post PCD viewer AND live mapping follow/free views). The phone
/// baseline (vivo V2301A Profile) showed full-quality paint costs of 38–56 ms
/// (real 279k Orbit, 111,841 submitted / 672k vertices) and 312–510 ms
/// (synthetic 1M, 509,544 submitted / 3.06M vertices); the old interaction-only
/// LOD restored that full frame on gesture end (P2-1 A/B: full restore 44–53 ms
/// real, 367–490 ms synth). Submitted points are now capped to this budget on
/// all frames, with deterministic stride = ceil(candidates / budget); data,
/// display set, picking, polygon selection, Focus counting/colour-modulation and
/// distance anchors remain FULL-display. UI reports `画质降采样` whenever a
/// static frame is strided; `submittedPointCount` / `submittedStride` expose it.
/// Overridable at build time only for tuning: --dart-define=PT_STATIC_POINT_LIMIT.
const int kViewerStaticRenderPointLimit = int.fromEnvironment(
  'PT_STATIC_POINT_LIMIT',
  defaultValue: 25000,
);

/// v0.47 — 事后查看大 PCD 的渐进显示（progressive reveal）默认「流畅」上限。
/// v0.57：恢复 300k；层级采样负责均匀稀疏，不再靠降低默认预算掩盖缺块。
///
/// 手势结束不再一次性把全部 display 点提交（10.76M 源点 → 3.74M display 点
/// 的全量单帧在 V2301A 上可达数百 ms~秒级），而是从交互预算 (25k) 开始逐级
/// 加密。默认「流畅」模式的目标上限 = 本常量（≤ displayPointCount）；同时
/// 用 FrameTiming（build+raster）做闭环反馈：某档帧耗时超过软/硬阈值就暂停
/// 增长或回退到上一个快速档位并停住。用户可在「显示设置 → 静置显示」切换为
/// 「完整」——目标 = 全部 display 点（会继续渐进到全量，超大点云最后可能卡）。
/// 仅影响渲染提交预算；display/picking/选区/测量/Focus 仍用完整数据。
const int kViewerProgressiveSmoothPointLimit = int.fromEnvironment(
  'PT_PROGRESSIVE_SMOOTH_LIMIT',
  defaultValue: 300000,
);

/// v0.47 渐进显示每档间隔（ms）与帧耗时阈值（ms，build+raster 工作耗时）。
const int kViewerProgressiveRevealIntervalMs = 60;
const double kViewerProgressiveSoftFrameMs = 24.0;
const double kViewerProgressiveHardFrameMs = 42.0;

/// FrameTiming 是异步上报的：如果某次 tick 还没等到上一档的耗时样本，默认
/// 最多先等这么多 tick（≈120ms）再退回「无样本=按快速增长」的兜底，避免
/// 采样延迟时盲速连涨多档。widget 测试/无 timing 的平台会在 2 tick 后继续。
const int kViewerProgressiveMaxNoSampleHold = 2;

/// Phase 2 / P2-3 — live-motion colour cadence. During real-time mapping the
/// follow camera C moves every pose tick; previously every tick recomputed the
/// FULL display colour layer (11 ms real 279k / ~44 ms synth 1M per tick) plus
/// an `_activePoints` copy. While C keeps moving, anchor/colour updates are
/// coalesced to at most once per interval (or immediately on the first move);
/// the colour layer is flagged globally invalid in between and a trailing
/// timer/settle performs ONE controlled full-display pass. Data/display/pick/
/// selection/Focus/anchor consistency rules remain Phase 1/2-1. Tunable at
/// build time via --dart-define=PT_LIVE_COLOR_INTERVAL_MS (default 160 ms).
const int kViewerLiveColorRefreshIntervalMs = int.fromEnvironment(
  'PT_LIVE_COLOR_INTERVAL_MS',
  defaultValue: 200,
);

/// Phase 2.7 / P1 — live stability tuning.
///
/// Recently visible chunks are kept in the live render plan for a few plan
/// updates after leaving the frustum (hysteresis/dwell) so a chunk crossing
/// the view boundary does not vanish all at once. Only live device-follow
/// frames pass this hold; static Orbit / post first-person culling stays exact
/// (Phase 1 semantics/tests). At 10 Hz pose updates 3 frames ≈ 300 ms.
const int kViewerLiveChunkVisibilityHoldFrames = 3;

/// Weight multiplier for chunks touched by the LATEST live append when
/// distributing spare headroom of the stable render budget. 1.0 = no boost;
/// 1.5 = default. Tunable for audit/bench.
const double kViewerLiveFrontierWeight = 1.5;

/// Share of the live render budget reserved for the latest frontier append
/// (chunks touched by the most recent live append). Permille; default 100
/// (10%). New/frontier points get this share; old non-frontier chunks keep
/// their existing quota (sticky); previous frontier chunks are trimmed first.
/// Bench tuning (stability bench, 8 live ticks): 10% gave real 0.956 / synth
/// 0.941 still-visible candidate retention with 61% / 42% of new display
/// points shown immediately; 15%: 0.938 / 0.901 with 75% / 62%; 20%: 0.933 /
/// 0.878 with 83% / 75%. 10% chosen to prioritise old-cloud stability; unseen
/// new points are still retained in data/display and appear progressively as
/// headroom grows. Tunable: --dart-define=PT_LIVE_FRONTIER_PERMILLE.
const int kViewerLiveFrontierBudgetPermille = int.fromEnvironment(
  'PT_LIVE_FRONTIER_PERMILLE',
  defaultValue: 100,
);

/// Phase 2.7 / P2 — live visual smoothing (time-based, advanced on the existing
/// paint ticks + one trailing settle repaint; no 30/60fps render loop added).
///
/// * Newly revealed live display points fade in over 220 ms. "Revealed" = first
///   time the index is in the submitted plan (so points hidden by the budget
///   fade when they actually appear, not when they were captured).
/// * Points removed from the submitted plan fade out over 180 ms as a bounded
///   transition overlay drawn in the same single drawVertices call. They are
///   NOT counted in submittedPointCount / pointBudget; see transitionPointCount.
/// * Live distance colours interpolate from the previous full-pass colour
///   buffer to the new one over 180 ms (the 200 ms anchor cadence stays).
/// Repaints only at data ticks and one trailing settle timer; alpha/dither
/// feasibility was verified in tool/phase2_bench/alpha_fade_probe_test.dart
/// (per-vertex ARGB alpha composites correctly with BlendMode.dst).
const int kViewerNewPointFadeInMs = 220;
const int kViewerPointFadeOutMs = 180;
const int kViewerLiveColorTransitionMs = 180;

/// v0.54 — live-mapping startup render ramp.
///
/// A fresh real-time mapping session starts with a small submitted-point budget
/// and grows smoothly (smoothstep, not a geometric jump) to the normal 25k
/// static render budget. Display/source/picking data are still appended in
/// full; this only limits what is submitted during the first few seconds.
/// Off unless the live mapping controller enables it, so static PCD/post tests
/// and direct viewer embeddings keep their existing immediate budgets.
const int kViewerLiveStartupStartPointLimit = int.fromEnvironment(
  'PT_LIVE_STARTUP_START_POINTS',
  defaultValue: 1200,
);
const int kViewerLiveStartupDurationMs = int.fromEnvironment(
  'PT_LIVE_STARTUP_DURATION_MS',
  defaultValue: 6000,
);
const int kViewerLiveStartupTickMs = int.fromEnvironment(
  'PT_LIVE_STARTUP_TICK_MS',
  defaultValue: 100,
);

/// Debounce for the ONE trailing settle repaint: while live data ticks keep
/// arriving (paints every ~100 ms) the fades advance on those normal paints and
/// the settle timer is pushed back, so no extra paint rate is added. Only after
/// no paint for 240 ms does one settle repaint finish/interpolate to the final
/// state and cancel itself. ≥ fade-in/fade-out/colour durations.
const int kViewerVisualSettleDelayMs = 240;

/// Upper bound for the transient fade-out overlay (display points, same single
/// draw; not part of the render budget). Bounds worst-case memory/vertex work
/// after a large plan/selection change. Normal live tail trims are ~1-3k.
const int kViewerMaxFadeOutPoints = 4096;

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

/// 0.26 distance legend stops: the same vivid yellow → cyan → saturated blue →
/// lighter blue → light blue ramp used by the dynamic camera-distance colouring
/// (`CameraDistanceColors`), not the legacy blue→red rainbow.
const List<int> kDistanceLegendColors = CameraDistanceColors.legendArgb;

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

/// User-selectable **point-cloud density**, expressed as the voxel spacing used
/// to choose one representative point per occupied voxel. Smaller spacing =
/// denser cloud. Density is spatial, not a point-count cap: the point count
/// grows with the scanned area at the chosen spacing, so a large map stays
/// fully covered instead of being progressively thinned; old occupied voxels
/// never get evicted to make room for new points.
enum ViewerDensity {
  sparse('稀疏', 0.40),
  standard('标准', 0.25),
  dense('密集', 0.15),
  ultra('超密', 0.08);

  const ViewerDensity(this.label, this.voxelMeters);

  final String label;

  /// Edge length (metres) of one voxel in PCD/world coordinates.
  final double voxelMeters;

  /// Chip label, e.g. `标准 0.25m`.
  String get chipLabel => '$label ${voxelMeters.toStringAsFixed(2)}m';
}

/// Default density: `超密 0.08 m` — the highest preset (0.24 user feedback:
/// default to the highest density so surfaces and boundaries read clearly
/// while modelling). Users can still pick 稀疏/标准/密集 for speed.
const ViewerDensity kViewerDefaultDensity = ViewerDensity.ultra;

/// How display points are coloured. Default is Capture's distance colouring.
enum ViewerColorMode {
  /// 0.26 redesigned distance colouring: **dynamic camera distance**
  /// (`d = ‖P − C‖`, C = real camera position), continuous ramp
  /// vivid yellow → cyan bridge → saturated blue → light blue, with dynamic
  /// P10/P90 anchors + smoothing. This is the default mode.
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
    this.showTrajectory = true,
    this.density = kViewerDefaultDensity,
  }) : assert(
         pointWidth >= kViewerMinPointWidth &&
             pointWidth <= kViewerMaxPointWidth,
       );

  /// Defaults = Capture viewer: point width 1.2, distance colouring, black
  /// background, axes on, trajectory overlay on, highest (超密 0.08 m) voxel
  /// density.
  static const ViewerSettings defaults = ViewerSettings();

  final double pointWidth;
  final ViewerColorMode colorMode;
  final ViewerBackground background;
  final bool showAxes;

  /// Whether the trajectory overlay (warm-gold path + newest-pose marker) is
  /// drawn when trajectory data is present. Data survives toggling off/on.
  final bool showTrajectory;

  /// Spatial density used to sample the cumulative source cloud for display.
  final ViewerDensity density;

  ViewerSettings copyWith({
    double? pointWidth,
    ViewerColorMode? colorMode,
    ViewerBackground? background,
    bool? showAxes,
    bool? showTrajectory,
    ViewerDensity? density,
  }) {
    return ViewerSettings(
      pointWidth: snapViewerPointWidth(pointWidth ?? this.pointWidth),
      colorMode: colorMode ?? this.colorMode,
      background: background ?? this.background,
      showAxes: showAxes ?? this.showAxes,
      showTrajectory: showTrajectory ?? this.showTrajectory,
      density: density ?? this.density,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ViewerSettings &&
        other.pointWidth == pointWidth &&
        other.colorMode == colorMode &&
        other.background == background &&
        other.showAxes == showAxes &&
        other.showTrajectory == showTrajectory &&
        other.density == density;
  }

  @override
  int get hashCode => Object.hash(
    pointWidth,
    colorMode,
    background,
    showAxes,
    showTrajectory,
    density,
  );

  @override
  String toString() =>
      'ViewerSettings(width: $pointWidth, color: ${colorMode.name}, '
      'bg: ${background.name}, axes: $showAxes, trajectory: $showTrajectory, '
      'density: ${density.name})';
}

/// Snaps a point width to the 0.1 slider grid and clamps to 1.0–5.0.
double snapViewerPointWidth(double value) {
  if (!value.isFinite) return kViewerDefaultPointWidth;
  // Round on the 0.1 grid as a decimal (avoids 2.3000000000000003 artefacts).
  final tenths = (value / kViewerPointWidthStep).round();
  final stepped = tenths / 10;
  return stepped.clamp(kViewerMinPointWidth, kViewerMaxPointWidth).toDouble();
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
      // 0.26: dynamic P10/P90 camera-distance ramp; no fixed metre thresholds
      // in the legend (the actual anchors are runtime scene statistics).
      return const ViewerLegend(
        text: '距离着色 · 近亮黄 → 蓝 → 远浅蓝',
        colors: kDistanceLegendColors,
        lowLabel: '近',
        highLabel: '远',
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

/// Backwards-compatible alias for the old 0.25 legend constant name; points to
/// the redesigned yellow→blue→light-blue distance ramp.
const List<int> kCameraDistanceLegendColors = kDistanceLegendColors;
