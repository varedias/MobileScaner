// v0.40 picking architecture — phase 2: geometric quality of a surface group.
//
// Recorded per SurfaceCandidate by the depth-layering / local spatial clustering
// service. Phase 2 does not fit planes for every group; `planeResidualMeters`
// is reserved for later phases and currently left null. No Dart/Flutter UI
// imports here: this is a plain value object.
class SurfaceQuality {
  factory SurfaceQuality({
    required double score,
    required double rmsSpreadMeters,
    required double maxSpreadMeters,
    required double depthThicknessMeters,
    double? planeResidualMeters,
  }) {
    if (!score.isFinite || score < 0 || score > 1) {
      throw ArgumentError.value(score, 'score', 'must be finite and in [0, 1]');
    }
    if (!rmsSpreadMeters.isFinite || rmsSpreadMeters < 0) {
      throw ArgumentError.value(
        rmsSpreadMeters,
        'rmsSpreadMeters',
        'must be finite and non-negative',
      );
    }
    if (!maxSpreadMeters.isFinite || maxSpreadMeters < 0) {
      throw ArgumentError.value(
        maxSpreadMeters,
        'maxSpreadMeters',
        'must be finite and non-negative',
      );
    }
    if (!depthThicknessMeters.isFinite || depthThicknessMeters < 0) {
      throw ArgumentError.value(
        depthThicknessMeters,
        'depthThicknessMeters',
        'must be finite and non-negative',
      );
    }
    if (planeResidualMeters != null &&
        (!planeResidualMeters.isFinite || planeResidualMeters < 0)) {
      throw ArgumentError.value(
        planeResidualMeters,
        'planeResidualMeters',
        'must be finite and non-negative when provided',
      );
    }
    return SurfaceQuality._(
      score: score,
      rmsSpreadMeters: rmsSpreadMeters,
      maxSpreadMeters: maxSpreadMeters,
      depthThicknessMeters: depthThicknessMeters,
      planeResidualMeters: planeResidualMeters,
    );
  }

  const SurfaceQuality._({
    required this.score,
    required this.rmsSpreadMeters,
    required this.maxSpreadMeters,
    required this.depthThicknessMeters,
    required this.planeResidualMeters,
  });

  /// Overall geometric quality in [0, 1] (higher = better supported / cleaner /
  /// more compact relative to the adaptive scene scale). Heuristic — not a
  /// calibrated probability.
  final double score;

  /// RMS of member distances (metres) from the group's source centroid.
  final double rmsSpreadMeters;

  /// Maximum member distance (metres) from the group's source centroid.
  final double maxSpreadMeters;

  /// Span (metres) of member camera-space depths within the group:
  /// `max(depth) - min(depth)`. Large for steeply sloped surfaces or noisy
  /// clouds; not by itself a sign of a bad group.
  final double depthThicknessMeters;

  /// Reserved for later plane-fitting phases; `null` in phase 2 (no plane fit
  /// is required for a group). When present, the RMS residual of members to a
  /// fitted plane in metres.
  final double? planeResidualMeters;

  @override
  String toString() =>
      'SurfaceQuality(score: ${score.toStringAsFixed(3)}, '
      'rmsSpread: ${rmsSpreadMeters.toStringAsFixed(4)} m, '
      'maxSpread: ${maxSpreadMeters.toStringAsFixed(4)} m, '
      'depthThickness: ${depthThicknessMeters.toStringAsFixed(4)} m, '
      'planeResidual: $planeResidualMeters)';
}
