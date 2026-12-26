import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

/// Pure two-point length geometry for the measurement feature (v0.30).
///
/// Coordinates are **PCD source world coordinates** (metres), never viewer axes
/// (`viewer = (source.x, source.z, -source.y)`). [up] is the normalized world
/// "up" direction (opposite gravity), used only to split a segment into
/// horizontal / vertical components and slope. The primary length is always the
/// straight 3D Euclidean distance between the two picked points.
///
/// This file intentionally has no Flutter / viewer dependencies so it is
/// reusable for later tools (polyline, angle, area, volume...) and unit-testable
/// with exact synthetic geometry.
class PointPairMeasurement {
  const PointPairMeasurement({
    required this.a,
    required this.b,
    required this.delta,
    required this.distanceMeters,
    required this.horizontalMeters,
    required this.verticalMeters,
    required this.slopePercent,
    required this.slopeDegrees,
  });

  /// First picked point (source world, metres).
  final vm.Vector3 a;

  /// Second picked point (source world, metres).
  final vm.Vector3 b;

  /// `b - a` in source world coordinates.
  final vm.Vector3 delta;

  /// Straight 3D distance `|b - a|` — the primary "长度".
  final double distanceMeters;

  /// Distance projected onto the horizontal plane (perpendicular to [up]).
  final double horizontalMeters;

  /// Signed height difference along [up] (`(b - a) · up`); positive = b higher.
  final double verticalMeters;

  /// Vertical rise over horizontal run, in percent (`vertical/horizontal*100`).
  /// Zero when the horizontal run is zero (purely vertical segment).
  final double slopePercent;

  /// Inclination in degrees (`atan2(vertical, horizontal)`), 0 = horizontal.
  final double slopeDegrees;

  bool get isDegenerate => distanceMeters <= 1e-9;

  /// Compact label for the primary length, e.g. `2.345 m`.
  String get label => formatMeters(distanceMeters);

  /// Secondary readout for the floating measurement window.
  String get detailLabel {
    final h = formatMeters(horizontalMeters);
    final v = formatMeters(verticalMeters);
    final slope = slopePercent.isFinite
        ? '${slopePercent.toStringAsFixed(1)}%'
        : '—';
    return '水平 $h · 高差 ${verticalMeters >= 0 ? '+' : ''}$v · 坡度 $slope';
  }
}

/// One completed two-point length measurement (source world coordinates).
/// In-memory for now; persistence (sidecar JSON) is a later measurement phase.
class LengthRecord {
  const LengthRecord({required this.id, required this.result});

  final int id;
  final PointPairMeasurement result;

  String get name => '长度 $id';
}

/// Format metres with millimetre display precision (e.g. `2.345 m`).
/// Measurements are estimates from a 0.08 m voxel point cloud; the display
/// precision does not claim millimetre accuracy.
String formatMeters(double meters) {
  if (!meters.isFinite) return '— m';
  return '${meters.toStringAsFixed(3)} m';
}

/// Computes the two-point length metrics. [up] is normalized defensively;
/// when it is null / zero / non-finite a neutral world-up `(0, 0, 1)` is used
/// (PCD source world is Z-up in the SLAM output).
PointPairMeasurement measurePointPair(
  vm.Vector3 a,
  vm.Vector3 b, {
  vm.Vector3? up,
}) {
  var upN = up == null ? null : vm.Vector3.copy(up);
  if (upN == null ||
      !upN.x.isFinite ||
      !upN.y.isFinite ||
      !upN.z.isFinite ||
      upN.length2 < 1e-12) {
    upN = vm.Vector3(0, 0, 1);
  } else {
    upN.normalize();
  }
  final delta = b - a;
  final distance = delta.length;
  final vertical = delta.dot(upN);
  final horizVec = delta - upN * vertical;
  final horizontal = horizVec.length;
  final slopePct = horizontal > 1e-9
      ? (vertical / horizontal) * 100.0
      : (vertical.abs() > 1e-9 ? double.infinity : 0.0);
  final slopeDeg = horizontal > 1e-9
      ? math.atan2(vertical, horizontal) * 180.0 / math.pi
      : (vertical > 0 ? 90.0 : (vertical < 0 ? -90.0 : 0.0));
  return PointPairMeasurement(
    a: vm.Vector3.copy(a),
    b: vm.Vector3.copy(b),
    delta: delta,
    distanceMeters: distance,
    horizontalMeters: horizontal,
    verticalMeters: vertical,
    slopePercent: slopePct,
    slopeDegrees: slopeDeg,
  );
}
