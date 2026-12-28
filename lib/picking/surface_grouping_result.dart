// v0.40 picking architecture — phase 2: result of depth layering + local
// spatial clustering. Independent service output; no Flutter UI imports.
import 'surface_candidate.dart';

/// One detected camera-space depth layer (front-to-back order), before/after
/// spatial clustering. A layer can contain several [SurfaceCandidate] groups
/// (e.g. two spatially separated structures at the same depth).
class DepthLayer {
  DepthLayer({
    required this.index,
    required this.candidateCount,
    required this.minDepthMeters,
    required this.maxDepthMeters,
    required this.medianDepthMeters,
    List<String> groupIds = const <String>[],
  }) : groupIds = List<String>.unmodifiable(groupIds) {
    if (index < 0) {
      throw ArgumentError.value(index, 'index', 'must be non-negative');
    }
    if (candidateCount < 0) {
      throw ArgumentError.value(
        candidateCount,
        'candidateCount',
        'must be non-negative',
      );
    }
    for (final d in <double>[
      minDepthMeters,
      maxDepthMeters,
      medianDepthMeters,
    ]) {
      if (!d.isFinite) {
        throw ArgumentError.value(d, 'depth', 'must be finite');
      }
    }
    if (minDepthMeters > maxDepthMeters) {
      throw ArgumentError('minDepthMeters must be <= maxDepthMeters');
    }
    if (medianDepthMeters < minDepthMeters ||
        medianDepthMeters > maxDepthMeters) {
      throw ArgumentError('medianDepthMeters must lie within [min, max]');
    }
  }

  /// Zero-based layer index, ordered front-to-back (ascending camera depth).
  final int index;

  /// Number of raw candidates in this depth layer.
  final int candidateCount;

  /// Minimum camera-space depth (metres) among layer members.
  final double minDepthMeters;

  /// Maximum camera-space depth (metres) among layer members.
  final double maxDepthMeters;

  /// Median camera-space depth (metres) among layer members.
  final double medianDepthMeters;

  /// IDs of the final [SurfaceCandidate] groups in this layer, in group order.
  /// Unmodifiable.
  final List<String> groupIds;

  @override
  String toString() =>
      'DepthLayer($index: n=$candidateCount, depth='
      '${minDepthMeters.toStringAsFixed(3)}..${maxDepthMeters.toStringAsFixed(3)} m, '
      'median=${medianDepthMeters.toStringAsFixed(3)} m, groups=$groupIds)';
}

/// Adaptive parameters / operation counters / timing for one grouping run.
///
/// All thresholds are in camera-space metres. They are estimated from the
/// analysed candidate set (spacing, local noise) and median depth, plus small
/// safety floors — never one fixed depth threshold like 10 cm.
class SurfaceGroupingStats {
  const SurfaceGroupingStats({
    required this.inputCandidateCount,
    required this.validCandidateCount,
    required this.analyzedCandidateCount,
    required this.invalidCandidateCount,
    required this.cappedCandidateCount,
    required this.layerCount,
    required this.groupCount,
    required this.spacingEstimateMeters,
    required this.noiseEstimateMeters,
    required this.depthGapThresholdMeters,
    required this.clusterRadiusMeters,
    required this.medianDepthMeters,
    required this.neighborDistanceChecks,
    required this.elapsedMicroseconds,
  });

  /// Raw candidates passed in.
  final int inputCandidateCount;

  /// Candidates with finite source coordinates (eligible for analysis).
  final int validCandidateCount;

  /// Candidates actually analysed after applying `maxInputCandidates`.
  final int analyzedCandidateCount;

  /// Candidates skipped because source coordinates were non-finite.
  final int invalidCandidateCount;

  /// Valid candidates dropped by the service's `maxInputCandidates` cap.
  final int cappedCandidateCount;

  final int layerCount;
  final int groupCount;

  /// Median nearest-neighbour 3D spacing (metres) of analysed candidates
  /// (density + point spacing + distance scale in camera-space metres).
  final double spacingEstimateMeters;

  /// Median local depth-plane residual RMS (metres) — local noise estimate,
  /// robust to tilt (fits a local depth trend z ≈ a·x + b·y + c).
  final double noiseEstimateMeters;

  /// Adaptive initial depth-gap threshold (metres):
  /// `max(spacingFactor*spacing, noiseFactor*noise, relative*medianDepth, floor)`.
  final double depthGapThresholdMeters;

  /// 3D radius used for connected-component clustering inside a depth layer,
  /// in metres.
  final double clusterRadiusMeters;

  /// Median camera-space depth of all analysed candidates (metres); 0 if none.
  final double medianDepthMeters;

  /// Number of pairwise candidate distance evaluations performed by the
  /// neighbour/scale/cluster passes (operation-count proxy for the budget).
  final int neighborDistanceChecks;

  /// Wall-clock analysis time measured inside the service (diagnostic only).
  final int elapsedMicroseconds;

  @override
  String toString() =>
      'SurfaceGroupingStats(input=$inputCandidateCount, valid=$validCandidateCount, '
      'analyzed=$analyzedCandidateCount, capped=$cappedCandidateCount, '
      'layers=$layerCount, groups=$groupCount, spacing='
      '${spacingEstimateMeters.toStringAsFixed(4)} m, noise='
      '${noiseEstimateMeters.toStringAsFixed(4)} m, gap='
      '${depthGapThresholdMeters.toStringAsFixed(4)} m, cluster='
      '${clusterRadiusMeters.toStringAsFixed(4)} m, '
      'medianDepth=${medianDepthMeters.toStringAsFixed(3)} m, '
      'checks=$neighborDistanceChecks, elapsed=${elapsedMicroseconds}us)';
}

/// Output of the phase-2 depth-layering + local-spatial-clustering service.
class SurfaceGroupingResult {
  SurfaceGroupingResult({
    required List<SurfaceCandidate> groups,
    required List<DepthLayer> layers,
    required this.stats,
  }) : groups = List<SurfaceCandidate>.unmodifiable(groups),
       layers = List<DepthLayer>.unmodifiable(layers);

  /// Final independent surface candidate groups, ordered by depth layer
  /// (front-to-back) then deterministic spatial cluster order inside a layer.
  final List<SurfaceCandidate> groups;

  /// Depth layers, front-to-back.
  final List<DepthLayer> layers;

  /// Adaptive parameters, operation counters and timing.
  final SurfaceGroupingStats stats;

  bool get isEmpty => groups.isEmpty;

  /// Looks up a group by its stable [`SurfaceCandidate.id`], or `null`.
  SurfaceCandidate? groupById(String id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  @override
  String toString() =>
      'SurfaceGroupingResult(layers=${layers.length}, groups=${groups.length}, $stats)';
}
