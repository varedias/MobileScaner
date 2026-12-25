import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

/// Render-layer colour helpers for 0.25. Nothing here mutates point data:
/// inputs are distances / existing ARGB ints, outputs are ARGB ints written to
/// the painter's colour buffer.

/// Three colour stops for the dynamic **camera-distance** mode:
/// near = bright yellow, mid = blue, far = dark blue. Interpolated continuously
/// (no fixed distance bands / hard switches), alpha always 0xFF.
class CameraDistanceColors {
  const CameraDistanceColors._();

  static const int nearArgb = 0xFFFFE84D; // bright yellow
  static const int midArgb = 0xFF2F7BFF; // blue
  static const int farArgb = 0xFF0B1F5C; // dark blue

  /// ARGB for normalised t in [0, 1]: 0 → bright yellow, 0.5 → blue, 1 → dark
  /// blue; continuous piecewise-linear RGB interpolation, always opaque.
  static int at(double t) {
    final tt = t.isFinite ? t.clamp(0.0, 1.0) : 0.0;
    final n = _rgb(nearArgb);
    final m = _rgb(midArgb);
    final f = _rgb(farArgb);
    final int r, g, b;
    if (tt <= 0.5) {
      final u = tt * 2.0;
      r = _lerp(n[0], m[0], u);
      g = _lerp(n[1], m[1], u);
      b = _lerp(n[2], m[2], u);
    } else {
      final u = (tt - 0.5) * 2.0;
      r = _lerp(m[0], f[0], u);
      g = _lerp(m[1], f[1], u);
      b = _lerp(m[2], f[2], u);
    }
    return 0xFF000000 | (r << 16) | (g << 8) | b;
  }

  static int _lerp(int a, int b, double t) =>
      (a + (b - a) * t).round().clamp(0, 255);

  static List<int> _rgb(int argb) => <int>[
    (argb >> 16) & 0xFF,
    (argb >> 8) & 0xFF,
    argb & 0xFF,
  ];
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
/// static viewer colour list or the dynamic camera-distance colour).
///
/// * focused → clearly highlighted (mix toward a warm bright highlight).
/// * non-focused → dimmed / desaturated, **still opaque and still drawn**.
///
/// Alpha is always 0xFF: Focus never hides points.
class FocusColorModulator {
  const FocusColorModulator._();

  static const int highlightArgb = 0xFFFFF4B8; // warm bright highlight

  /// Mix factor toward [highlightArgb] for focused points.
  static const double highlightMix = 0.62;

  /// Brightness / saturation retained for non-focused points.
  static const double dimBrightness = 0.46;
  static const double dimSaturation = 0.55;

  static int apply(int baseArgb, {required bool focused}) {
    final r = (baseArgb >> 16) & 0xFF;
    final g = (baseArgb >> 8) & 0xFF;
    final b = baseArgb & 0xFF;
    final int rr, gg, bb;
    if (focused) {
      final hr = (highlightArgb >> 16) & 0xFF;
      final hg = (highlightArgb >> 8) & 0xFF;
      final hb = highlightArgb & 0xFF;
      rr = _mix(r, hr, highlightMix);
      gg = _mix(g, hg, highlightMix);
      bb = _mix(b, hb, highlightMix);
    } else {
      final lum = (0.2126 * r + 0.7152 * g + 0.0722 * b);
      final sr = lum + (r - lum) * dimSaturation;
      final sg = lum + (g - lum) * dimSaturation;
      final sb = lum + (b - lum) * dimSaturation;
      rr = (sr * dimBrightness).round().clamp(0, 255);
      gg = (sg * dimBrightness).round().clamp(0, 255);
      bb = (sb * dimBrightness).round().clamp(0, 255);
    }
    return 0xFF000000 | (rr << 16) | (gg << 8) | bb;
  }

  static int _mix(int a, int b, double t) =>
      (a + (b - a) * t).round().clamp(0, 255);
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

/// Default Focus neighbourhood radius (user requirement: initially 0.6 m,
/// adjustable later).
const double kViewerFocusDefaultRadiusMeters = 0.6;
