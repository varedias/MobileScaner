import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

/// Render-layer colour helpers. Nothing here mutates point data: inputs are
/// distances / existing ARGB ints, outputs are ARGB ints written to the
/// painter's colour buffer.

/// Colour stops for the redesigned dynamic **camera-distance** ramp (0.26):
///
/// * near  → vivid bright yellow `#FFE600` (high saturation/brightness)
/// * ~0.22 → bright cyan bridge (keeps the yellow→blue transition vivid; no
///   muddy olive/grey segment as a plain RGB yellow→blue lerp would give)
/// * 0.50  → saturated blue `#1E6BFF`
/// * ~0.78 → lighter blue
/// * far   → clear light blue `#AFD6FF` (still clearly blue & visible, never
///   white or transparent)
///
/// The ramp is continuous piecewise-linear RGB over these stops: no fixed
/// distance bands, no hard switch at any threshold, alpha is always 0xFF.
/// Callers pass normalised `t = (d − near) / (far − near)` from the dynamic
/// P10/P90 anchors (see [CameraDistanceColorMapper]).
class CameraDistanceColors {
  const CameraDistanceColors._();

  static const int nearArgb = 0xFFFFE600; // vivid bright yellow (255,230,0)
  static const int cyanArgb = 0xFF4AEBFF; // bright cyan bridge (74,235,255)
  static const int midArgb = 0xFF1E6BFF; // saturated blue (30,107,255)
  static const int lightMidArgb = 0xFF66B0FF; // lighter blue (102,176,255)
  static const int farArgb = 0xFFAFD6FF; // light blue (175,214,255)

  /// Ordered stops (t, ARGB) for [at] and the legend gradient.
  static const List<int> legendArgb = <int>[
    nearArgb,
    cyanArgb,
    midArgb,
    lightMidArgb,
    farArgb,
  ];

  static const List<double> _stopT = <double>[0.0, 0.22, 0.50, 0.78, 1.0];
  static const List<int> _stopArgb = legendArgb;

  /// ARGB for normalised t in [0,1] over the continuous 5-stop ramp; clamps
  /// out-of-range/non-finite t, always opaque.
  ///
  /// Phase 0.5: no per-call allocation. The previous `_rgb()` helper created
  /// two `List<int>` objects for every call (≈220k lists per 111,841-point
  /// refresh, ≈1M per 1M-point refresh). Channel values are extracted inline
  /// from the const ARGB stops with the exact same integer math, so the ARGB
  /// output is bit-identical to the old implementation (verified by the
  /// reference differential test in `viewer_color_pipeline_test.dart`).
  static int at(double t) {
    // Manual finite/clamp + fixed segment selection avoids the generic
    // `double.clamp`/loop/list lookups on this per-point hot path. It is
    // bit-identical to the legacy formula (differential test).
    final double tt;
    if (!t.isFinite || t <= 0.0) {
      tt = 0.0;
    } else if (t >= 1.0) {
      tt = 1.0;
    } else {
      tt = t;
    }
    final int i;
    if (tt <= _stopT[1]) {
      i = 0;
    } else if (tt <= _stopT[2]) {
      i = 1;
    } else if (tt <= _stopT[3]) {
      i = 2;
    } else {
      i = 3;
    }
    final t0 = _stopT[i], t1 = _stopT[i + 1];
    final u = ((tt - t0) / (t1 - t0)).clamp(0.0, 1.0);
    final a = _stopArgb[i];
    final b = _stopArgb[i + 1];
    final r = _lerp((a >> 16) & 0xFF, (b >> 16) & 0xFF, u);
    final g = _lerp((a >> 8) & 0xFF, (b >> 8) & 0xFF, u);
    final bl = _lerp(a & 0xFF, b & 0xFF, u);
    return 0xFF000000 | (r << 16) | (g << 8) | bl;
  }

  static int _lerp(int a, int b, double t) {
    final v = (a + (b - a) * t).round();
    return v < 0 ? 0 : (v > 255 ? 255 : v);
  }
}

/// Camera-distance → colour mapping with **dynamic anchors** from the current
/// point-distance distribution (P10/P90 by default) and temporal smoothing so
/// moving the camera does not make colours flicker.
///
/// Distances are metres `d = ||P − C||`. Anchors are not fixed distance bands:
/// they follow the current scene/camera distance distribution; the colour is a
/// single continuous ramp between `near` and `far`.
class CameraDistanceColorMapper {
  CameraDistanceColorMapper({
    this.anchorSmoothing = 0.22,
    this.minSpanMeters = 0.75,
    this.minNearMeters = 0.25,
  });

  /// EMA factor for anchor updates (1 = snap, never used after init).
  final double anchorSmoothing;

  /// If the P90−P10 span is smaller than this, widen `far` so the ramp still
  /// has a usable range (degenerate / tiny scenes).
  final double minSpanMeters;
  final double minNearMeters;

  double _near = 1.0;
  double _far = 10.0;
  bool _hasAnchors = false;

  double get near => _near;
  double get far => _far;
  bool get hasAnchors => _hasAnchors;

  void reset() {
    _near = 1.0;
    _far = 10.0;
    _hasAnchors = false;
  }

  /// Computes robust P10/P90 anchors from raw distances (one value per sampled
  /// point), then smooths toward them. Returns true when anchors are ready.
  ///
  /// [sample] is sorted in place (plain doubles; no per-point objects).
  bool updateAnchorsFromSample(List<double> sample, {bool snap = false}) {
    if (sample.isEmpty) return _hasAnchors;
    sample.sort();
    final p10 = _percentileSorted(sample, 0.10);
    final p90 = _percentileSorted(sample, 0.90);
    final near = math.max(minNearMeters, p10);
    var far = p90;
    if (!far.isFinite || far <= near + minSpanMeters) {
      far = near + minSpanMeters;
    }
    if (!_hasAnchors || snap) {
      _near = near;
      _far = far;
      _hasAnchors = true;
    } else {
      final a = anchorSmoothing.clamp(0.01, 1.0);
      _near += (near - _near) * a;
      _far += (far - _far) * a;
      if (_far <= _near + minSpanMeters * 0.5) {
        _far = _near + minSpanMeters * 0.5;
      }
    }
    return true;
  }

  /// Colour for distance [d] using the current smoothed anchors. If no anchors
  /// are ready, uses the defaults (1 m near → 10 m far).
  int colorFor(double d) {
    final span = _far - _near;
    final t = span.abs() < 1e-6 ? 0.0 : (d - _near) / span;
    return CameraDistanceColors.at(t);
  }

  /// Normalised t for debugging/tests.
  double tFor(double d) {
    final span = _far - _near;
    if (span.abs() < 1e-6) return 0.0;
    return ((d - _near) / span).clamp(0.0, 1.0);
  }

  static double _percentileSorted(List<double> sorted, double p) {
    if (sorted.isEmpty) return 0.0;
    final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }
}

/// Focus Mode colour modulation applied on top of the base colour (either a
/// static height/flat colour or the dynamic camera-distance colour).
///
/// 0.26 redesign:
/// * focused → **vivid bright cyan** `#45F2FF` directly (high saturation &
///   brightness; the previous warm-white *mix* turned bluish base colours into
///   grey/pale highlights, which the user rejected). Alpha FF.
/// * non-focused → **keep the underlying colour relationship** (distance /
///   height / flat hue), only reduce visual weight: brightness × [dimBrightness]
///   with a small saturation reduction ([dimSaturation] = 0.92, so hues stay
///   vivid and the cloud does not turn grey). Alpha FF.
///
/// Focus never hides points; every active point is still drawn opaque.
class FocusColorModulator {
  const FocusColorModulator._();

  /// Vivid bright cyan highlight used for focused points (79,242,255).
  static const int highlightArgb = 0xFF45F2FF;

  /// Brightness retained for non-focused points (visual weight reduced, but
  /// the base hue is preserved — not converted to grey).
  static const double dimBrightness = 0.42;

  /// Saturation retained for non-focused points (0.92 → hue stays clear).
  static const double dimSaturation = 0.92;

  static int apply(int baseArgb, {required bool focused}) {
    if (focused) return highlightArgb;
    final r = (baseArgb >> 16) & 0xFF;
    final g = (baseArgb >> 8) & 0xFF;
    final b = baseArgb & 0xFF;
    final lum = (0.2126 * r + 0.7152 * g + 0.0722 * b);
    final sr = lum + (r - lum) * dimSaturation;
    final sg = lum + (g - lum) * dimSaturation;
    final sb = lum + (b - lum) * dimSaturation;
    final rr = (sr * dimBrightness).round().clamp(0, 255);
    final gg = (sg * dimBrightness).round().clamp(0, 255);
    final bb = (sb * dimBrightness).round().clamp(0, 255);
    return 0xFF000000 | (rr << 16) | (gg << 8) | bb;
  }
}

/// Immutable snapshot of Focus Mode state (world-space fixed sphere).
class ViewerFocusState {
  const ViewerFocusState({
    this.enabled = false,
    this.centerViewer,
    this.radiusMeters = kViewerFocusDefaultRadiusMeters,
    this.selectedCount = 0,
  });

  final bool enabled;

  /// Picked point centre in viewer axes; null until the first pick (or after
  /// clear). World/viewer-space fixed — does not follow the camera.
  final vm.Vector3? centerViewer;

  final double radiusMeters;
  final int selectedCount;

  bool get hasSelection => centerViewer != null;

  bool contains(vm.Vector3 position) {
    final c = centerViewer;
    if (c == null) return false;
    final dx = position.x - c.x;
    final dy = position.y - c.y;
    final dz = position.z - c.z;
    final r = radiusMeters;
    return dx * dx + dy * dy + dz * dz <= r * r * 1.000001;
  }

  ViewerFocusState copyWith({
    bool? enabled,
    vm.Vector3? centerViewer,
    bool clearCenter = false,
    double? radiusMeters,
    int? selectedCount,
  }) => ViewerFocusState(
    enabled: enabled ?? this.enabled,
    centerViewer: clearCenter ? null : (centerViewer ?? this.centerViewer),
    radiusMeters: radiusMeters ?? this.radiusMeters,
    selectedCount: selectedCount ?? this.selectedCount,
  );
}

/// Default Focus neighbourhood radius (0.26: enlarged from 0.6 m to 1.2 m;
/// real 3D world-space distance, adjustable via `setFocusRadius` / config).
const double kViewerFocusDefaultRadiusMeters = 1.2;
