// v0.41 picking architecture — phase 3: Auto Surface Snap recommendation +
// manual surface switching (unified pick service; no UI code here).
//
// Inputs: a SurfaceGroupingResult (depth layers + SurfaceCandidate groups from
// phase 2) or raw candidates + CameraDepthAxis / controller.
// Outputs: an immutable SurfacePickState with:
//   * valid surface options ordered front-to-back (the ONLY ordering UI reads);
//   * evaluations/rejection reasons for every group (noise filtering);
//   * autoRecommendedSurfaceId (composite score: depth + support + continuity
//     + cluster quality + geometric fit quality when available);
//   * manualSelectedSurfaceId (explicit prev/next/select choice);
//   * activeSurfaceId = manual ?? auto; activeIndex + validSurfaceCount;
//   * isLocked (reserved; always false in phase 3 — no formal lock);
//   * activeOption.snapResult = GeometricPickResult (surface-anchored pick).
//
// Manual selection reconciles across dynamic group updates by member overlap
// (display indices), not blind ID matching: if groups reorder/IDs shift while
// the same display points survive, the manual choice follows that surface; if
// it disappears or drops below validity, manual clears and auto takes over.
// With <=1 valid surface there is nothing to switch: manual clears and the
// state reports canSwitch=false.
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:vector_math/vector_math_64.dart' as vm;

import '../viewer/point_cloud_viewer.dart'
    show PointCloudViewerController, ViewerPickCandidate;
import 'camera_depth_axis.dart';
import 'geometric_pick_result.dart';
import 'surface_candidate.dart';
import 'surface_grouping_result.dart';
import 'surface_grouping_service.dart';
import 'surface_model.dart';

/// Tunables for Auto Surface Snap. Distances in camera/source metres.
class SurfacePickConfig {
  const SurfacePickConfig({
    this.minSupportPoints = 6,
    this.minSupportFraction = 0.05,
    this.minContinuity = 0.5,
    this.minClusterQuality = 0.30,
    this.continuityNeighborCap = 4,
    this.fitResidualToleranceMeters = 0.05,
    this.minFitQuality = 0.2,
    this.depthWeight = 0.40,
    this.supportWeight = 0.20,
    this.continuityWeight = 0.15,
    this.clusterQualityWeight = 0.15,
    this.fitWeight = 0.10,
    this.manualRetentionMinOverlapFraction = 0.5,
  }) : assert(minSupportPoints >= 1),
       assert(minSupportFraction >= 0 && minSupportFraction <= 1),
       assert(minContinuity >= 0 && minContinuity <= 1),
       assert(minClusterQuality >= 0 && minClusterQuality <= 1),
       assert(continuityNeighborCap >= 1),
       assert(fitResidualToleranceMeters > 0),
       assert(minFitQuality >= 0 && minFitQuality <= 1),
       assert(depthWeight > 0),
       assert(supportWeight >= 0),
       assert(continuityWeight >= 0),
       assert(clusterQualityWeight >= 0),
       assert(fitWeight >= 0),
       assert(
         manualRetentionMinOverlapFraction >= 0 &&
             manualRetentionMinOverlapFraction <= 1,
       );

  /// Absolute minimum member count for a valid surface.
  final int minSupportPoints;

  /// Minimum fraction of analysed raw candidates a valid surface must hold
  /// (relative support; guards isolated small clusters in a large pool).
  final double minSupportFraction;

  /// Minimum local continuity [0,1] (mean capped neighbour count / cap).
  final double minContinuity;

  /// Minimum phase-2 cluster quality score [0,1].
  final double minClusterQuality;

  /// Neighbour count cap used by the continuity metric.
  final int continuityNeighborCap;

  /// If planeResidualMeters is available: residual at which fitQuality → 0.
  final double fitResidualToleranceMeters;

  /// Minimum fit quality [0,1] when plane fit quality is available.
  final double minFitQuality;

  /// Composite score weights. Fit weight is only used when fit quality is
  /// available; used weights are normalised so scores stay in [0,1].
  final double depthWeight;
  final double supportWeight;
  final double continuityWeight;
  final double clusterQualityWeight;
  final double fitWeight;

  /// Fraction of the previously manually selected surface's member display
  /// indices that must survive in one new valid group to keep the manual pick.
  final double manualRetentionMinOverlapFraction;
}

/// Which source currently determines the active surface.
enum SurfaceSelectionOrigin { none, auto, manual }

/// Why a SurfaceCandidate was rejected from auto recommendation.
enum SurfaceRejectionReason {
  missingDepth,
  insufficientSupport,
  lowContinuity,
  lowClusterQuality,
  poorPlaneFit,
}

extension SurfaceRejectionReasonLabels on SurfaceRejectionReason {
  String get label => switch (this) {
    SurfaceRejectionReason.missingDepth => '缺少深度',
    SurfaceRejectionReason.insufficientSupport => '支持点不足',
    SurfaceRejectionReason.lowContinuity => '连续性不足',
    SurfaceRejectionReason.lowClusterQuality => '聚类质量不足',
    SurfaceRejectionReason.poorPlaneFit => '拟合质量不足',
  };
}

extension SurfaceSelectionOriginLabels on SurfaceSelectionOrigin {
  String get label => switch (this) {
    SurfaceSelectionOrigin.none => '无',
    SurfaceSelectionOrigin.auto => '自动',
    SurfaceSelectionOrigin.manual => '手动',
  };
}

/// Score factors + validity decision for one SurfaceCandidate.
class SurfacePickEvaluation {
  SurfacePickEvaluation({
    required this.surfaceId,
    required this.representativeDepthMeters,
    required this.supportCount,
    required this.requiredSupportCount,
    required this.continuity,
    required this.clusterQuality,
    this.planeResidualMeters,
    this.fitQuality,
    this.frontness,
    this.score,
    List<SurfaceRejectionReason> rejectionReasons = const [],
  }) : rejectionReasons = List<SurfaceRejectionReason>.unmodifiable(
         rejectionReasons,
       );

  final String surfaceId;
  final double? representativeDepthMeters;

  /// Member count (support points).
  final int supportCount;

  /// Adaptive support threshold for this run:
  /// max(minSupportPoints, ceil(minSupportFraction × analysed candidates)).
  final int requiredSupportCount;

  /// Local continuity in [0,1].
  final double continuity;

  /// Cluster quality in [0,1] (phase-2 quality.score or fallback).
  final double clusterQuality;

  /// Plane residual in metres when the group carries a plane-fit residual.
  final double? planeResidualMeters;

  /// Fit quality in [0,1] when planeResidualMeters is available; else null.
  final double? fitQuality;

  /// Depth frontness in [0,1] among valid surfaces (1 = nearest); null invalid.
  final double? frontness;

  /// Composite score in [0,1]; null when invalid.
  final double? score;

  /// Non-empty for rejected groups.
  final List<SurfaceRejectionReason> rejectionReasons;

  bool get isValid => rejectionReasons.isEmpty;
  bool get hasFitQuality => fitQuality != null;

  @override
  String toString() =>
      'SurfacePickEvaluation($surfaceId: valid=$isValid, score=$score, '
      'frontness=$frontness, support=$supportCount/$requiredSupportCount, '
      'continuity=${continuity.toStringAsFixed(2)}, '
      'clusterQ=${clusterQuality.toStringAsFixed(2)}, fitQ=$fitQuality, '
      'reasons=${rejectionReasons.map((e) => e.name).join(',')})';
}

/// One valid surface option: the SurfaceCandidate + its score + the snapped
/// measurement target (anchor raw candidate inside the surface + snap result).
class SurfacePickOption {
  const SurfacePickOption({
    required this.surface,
    required this.evaluation,
    required this.anchor,
    required this.snapResult,
  });

  final SurfaceCandidate surface;
  final SurfacePickEvaluation evaluation;

  /// Raw member of [surface] chosen as the snap anchor (nearest screen
  /// distance to the crosshair, then legacy depth, then display index).
  final ViewerPickCandidate anchor;

  /// Final geometric pick target for confirmation/preview. Phase 2 groups have
  /// no plane model → kind surfacePoint at anchor.sourcePosition, residual 0;
  /// if a SurfaceModel is attached → projected point (planeProjection for
  /// PlaneModel) with residual = anchor→projection distance.
  final GeometricPickResult snapResult;

  vm.Vector3 get snapPosition => snapResult.position;
}

/// Immutable output of [SurfacePickService]; UI reads everything from here.
class SurfacePickState {
  SurfacePickState({
    required List<SurfacePickOption> options,
    required List<SurfacePickEvaluation> evaluations,
    required this.autoRecommendedSurfaceId,
    required this.manualSelectedSurfaceId,
    required this.isLocked,
    required this.analyzedCandidateCount,
    this.groupingStats,
  }) : options = List<SurfacePickOption>.unmodifiable(options),
       evaluations = List<SurfacePickEvaluation>.unmodifiable(evaluations);

  const SurfacePickState.empty()
    : options = const <SurfacePickOption>[],
      evaluations = const <SurfacePickEvaluation>[],
      autoRecommendedSurfaceId = null,
      manualSelectedSurfaceId = null,
      isLocked = false,
      analyzedCandidateCount = 0,
      groupingStats = null;

  /// Valid options only, ordered front-to-back by representative depth (tie:
  /// score desc, support desc, id). Surface numbering `表面 i/N` uses this order.
  final List<SurfacePickOption> options;
  final List<SurfacePickEvaluation> evaluations;

  /// The surface Auto Surface Snap recommends (score winner among valid).
  final String? autoRecommendedSurfaceId;

  /// Explicit manual choice from selectNext/selectPrevious/selectSurface;
  /// null unless the user switched. Cleared when the surface disappears, when
  /// candidate groups no longer retain enough members, or when <=1 valid.
  final String? manualSelectedSurfaceId;

  /// Reserved for phase 4 formal locking; always false in phase 3.
  final bool isLocked;

  /// Raw candidates analysed by the grouping service for this state.
  final int analyzedCandidateCount;

  /// Adaptive parameters/quality stats from phase-2 grouping (if available).
  final SurfaceGroupingStats? groupingStats;

  int get validSurfaceCount => options.length;
  bool get hasReliableSurface => options.isNotEmpty;
  bool get isEmpty => options.isEmpty;
  bool get canSwitch => options.length > 1;

  /// manual if explicitly chosen, else auto, else none.
  SurfaceSelectionOrigin get origin => manualSelectedSurfaceId != null
      ? SurfaceSelectionOrigin.manual
      : (autoRecommendedSurfaceId != null
            ? SurfaceSelectionOrigin.auto
            : SurfaceSelectionOrigin.none);

  bool get isManualOverride => manualSelectedSurfaceId != null;

  String? get activeSurfaceId =>
      manualSelectedSurfaceId ?? autoRecommendedSurfaceId;

  SurfacePickOption? _optionById(String? id) {
    if (id == null) return null;
    for (final o in options) {
      if (o.surface.id == id) return o;
    }
    return null;
  }

  SurfacePickOption? get activeOption => _optionById(activeSurfaceId);
  SurfacePickOption? get autoRecommendedOption =>
      _optionById(autoRecommendedSurfaceId);
  SurfacePickOption? get manualSelectedOption =>
      _optionById(manualSelectedSurfaceId);

  /// 0-based index of the active option in the front-to-back [options] order;
  /// -1 when there is no reliable surface.
  int get activeIndex {
    final id = activeSurfaceId;
    if (id == null) return -1;
    for (var i = 0; i < options.length; i++) {
      if (options[i].surface.id == id) return i;
    }
    return -1;
  }

  GeometricPickResult? get snapResult => activeOption?.snapResult;
  ViewerPickCandidate? get anchorRawCandidate => activeOption?.anchor;
  SurfaceCandidate? get activeSurface => activeOption?.surface;

  /// Returns a copy with a new manual selection (or null = auto). Keeps auto
  /// recommendation/lock/stats; used by the service on manual switch/reset.
  SurfacePickState withManualSelection(String? manualId) => SurfacePickState(
    options: options,
    evaluations: evaluations,
    autoRecommendedSurfaceId: autoRecommendedSurfaceId,
    manualSelectedSurfaceId: manualId,
    isLocked: isLocked,
    analyzedCandidateCount: analyzedCandidateCount,
    groupingStats: groupingStats,
  );

  @override
  String toString() =>
      'SurfacePickState(valid=${options.length}, active=$activeSurfaceId, '
      'index=$activeIndex, auto=$autoRecommendedSurfaceId, '
      'manual=$manualSelectedSurfaceId, locked=$isLocked, origin=${origin.name})';
}

class _FactorRow {
  _FactorRow({
    required this.group,
    required this.depth,
    required this.support,
    required this.continuity,
    required this.clusterQuality,
    required this.planeResidual,
    required this.fitQuality,
    required this.reasons,
  });

  final SurfaceCandidate group;
  final double? depth;
  final int support;
  final double continuity;
  final double clusterQuality;
  final double? planeResidual;
  final double? fitQuality;
  final List<SurfaceRejectionReason> reasons;
  double? frontness;
  double? score;
}

class SurfacePickService {
  SurfacePickService({
    this.config = const SurfacePickConfig(),
    SurfaceGroupingService? groupingService,
  }) : _grouping = groupingService ?? const SurfaceGroupingService();

  final SurfacePickConfig config;
  final SurfaceGroupingService _grouping;

  SurfacePickState _state = const SurfacePickState.empty();
  String? _manualSurfaceId;
  Set<int>? _manualMembers;

  SurfacePickState get state => _state;

  /// Clears all state including manual selection.
  void reset() {
    _state = const SurfacePickState.empty();
    _manualSurfaceId = null;
    _manualMembers = null;
  }

  /// End-to-end convenience: collect the phase-2 pool near the crosshair from
  /// [controller], build the source-metre camera depth frame, group, recommend.
  /// Pure read-only on the controller; no UI/confirm side effects.
  SurfacePickState updateFromController(
    PointCloudViewerController controller, {
    Offset? center,
    double poolRadius = 16.0,
    int maxPoolCandidates = 512,
    int maxScanPoints = 500000,
  }) {
    final c = center ?? controller.viewerSize.center(Offset.zero);
    final pool = controller.collectPickCandidatesAt(
      c,
      radius: poolRadius,
      maxCandidates: maxPoolCandidates,
      maxScanPoints: maxScanPoints,
    );
    final axis = CameraDepthAxis(
      originSource: controller.cameraWorldPositionSource,
      forwardSource: controller.cameraForwardSource,
    );
    return updateFromCandidates(pool, camera: axis);
  }

  /// Group raw candidates with the phase-2 service, then recommend/reconcile.
  SurfacePickState updateFromCandidates(
    List<ViewerPickCandidate> candidates, {
    required CameraDepthAxis camera,
  }) {
    final grouping = _grouping.analyze(candidates, camera: camera);
    return updateFromGrouping(grouping);
  }

  /// Core update: evaluate every group, compute adaptive support threshold,
  /// composite auto recommendation, reconcile manual selection by overlap.
  SurfacePickState updateFromGrouping(SurfaceGroupingResult grouping) {
    final analysed = grouping.stats.analyzedCandidateCount;
    final supportThreshold = math.max(
      config.minSupportPoints,
      (config.minSupportFraction * analysed).ceil(),
    );
    final spacing = grouping.stats.spacingEstimateMeters > 0
        ? grouping.stats.spacingEstimateMeters
        : 0.01;
    final clusterRadius = grouping.stats.clusterRadiusMeters;

    final rows = <_FactorRow>[];
    for (final group in grouping.groups) {
      final reasons = <SurfaceRejectionReason>[];
      final depth = group.representativeDepthMeters;
      final depthOk = depth != null && depth.isFinite;
      if (!depthOk) reasons.add(SurfaceRejectionReason.missingDepth);
      final support = group.memberCount;
      if (support < supportThreshold) {
        reasons.add(SurfaceRejectionReason.insufficientSupport);
      }
      final continuity = _continuity(group, clusterRadius);
      if (continuity < config.minContinuity) {
        reasons.add(SurfaceRejectionReason.lowContinuity);
      }
      final clusterQuality = _clusterQuality(group, spacing);
      if (clusterQuality < config.minClusterQuality) {
        reasons.add(SurfaceRejectionReason.lowClusterQuality);
      }
      final residual = group.geometricQuality?.planeResidualMeters;
      double? fitQuality;
      if (residual != null) {
        if (!residual.isFinite || residual < 0) {
          fitQuality = 0;
        } else {
          fitQuality = (1.0 - residual / config.fitResidualToleranceMeters)
              .clamp(0.0, 1.0)
              .toDouble();
        }
        if (fitQuality < config.minFitQuality) {
          reasons.add(SurfaceRejectionReason.poorPlaneFit);
        }
      }
      rows.add(
        _FactorRow(
          group: group,
          depth: depthOk ? depth : null,
          support: support,
          continuity: continuity,
          clusterQuality: clusterQuality,
          planeResidual: residual,
          fitQuality: fitQuality,
          reasons: reasons,
        ),
      );
    }

    final validRows = rows.where((r) => r.reasons.isEmpty).toList();
    final minDepth = validRows.isEmpty
        ? 0.0
        : validRows.map((r) => r.depth!).reduce((a, b) => math.min(a, b));
    final maxDepth = validRows.isEmpty
        ? 0.0
        : validRows.map((r) => r.depth!).reduce((a, b) => math.max(a, b));
    final span = math.max(maxDepth - minDepth, math.max(spacing, 0.01));
    final supportFull = config.minSupportPoints * 3.0;

    for (final row in validRows) {
      final d = row.depth!;
      row.frontness = validRows.length <= 1
          ? 1.0
          : (1.0 - (d - minDepth) / span).clamp(0.0, 1.0).toDouble();
      final supportScore = (row.support / supportFull).clamp(0.0, 1.0);
      final continuityScore = row.continuity.clamp(0.0, 1.0);
      final clusterScore = row.clusterQuality.clamp(0.0, 1.0);
      var weightedSum =
          row.frontness! * config.depthWeight +
          supportScore * config.supportWeight +
          continuityScore * config.continuityWeight +
          clusterScore * config.clusterQualityWeight;
      var weightSum =
          config.depthWeight +
          config.supportWeight +
          config.continuityWeight +
          config.clusterQualityWeight;
      if (row.fitQuality != null) {
        weightedSum += row.fitQuality! * config.fitWeight;
        weightSum += config.fitWeight;
      }
      row.score = weightSum <= 0
          ? 0.0
          : (weightedSum / weightSum).clamp(0.0, 1.0).toDouble();
    }

    // 1) Valid options front-to-back; 2) auto = highest score (ties: frontness,
    // support, nearer depth, id).
    final validRowList = <_FactorRow>[...validRows]
      ..sort((a, b) {
        var c = a.depth!.compareTo(b.depth!);
        if (c != 0) return c;
        c = b.score!.compareTo(a.score!);
        if (c != 0) return c;
        c = b.support.compareTo(a.support);
        if (c != 0) return c;
        return a.group.id.compareTo(b.group.id);
      });
    _FactorRow? autoRow;
    for (final row in validRowList) {
      if (autoRow == null) {
        autoRow = row;
        continue;
      }
      final c = row.score!.compareTo(autoRow.score!);
      if (c > 0 ||
          (c == 0 &&
              (row.frontness! > autoRow.frontness! ||
                  (row.frontness == autoRow.frontness &&
                      (row.support > autoRow.support ||
                          (row.support == autoRow.support &&
                              (row.depth! < autoRow.depth! ||
                                  (row.depth == autoRow.depth &&
                                      row.group.id.compareTo(autoRow.group.id) <
                                          0)))))))) {
        autoRow = row;
      }
    }

    final evaluations = <SurfacePickEvaluation>[
      for (final r in rows)
        SurfacePickEvaluation(
          surfaceId: r.group.id,
          representativeDepthMeters: r.depth,
          supportCount: r.support,
          requiredSupportCount: supportThreshold,
          continuity: r.continuity,
          clusterQuality: r.clusterQuality,
          planeResidualMeters: r.planeResidual,
          fitQuality: r.fitQuality,
          frontness: r.frontness,
          score: r.score,
          rejectionReasons: r.reasons,
        ),
    ];

    final options = <SurfacePickOption>[];
    for (var i = 0; i < validRowList.length; i++) {
      final row = validRowList[i];
      final evaluation = evaluations.firstWhere(
        (e) => e.surfaceId == row.group.id,
      );
      final anchor = _pickAnchor(row.group);
      final snap = _buildSnapResult(
        row.group,
        anchor,
        score: row.score!,
        label: '表面 ${i + 1}/${validRowList.length}',
      );
      options.add(
        SurfacePickOption(
          surface: row.group,
          evaluation: evaluation,
          anchor: anchor,
          snapResult: snap,
        ),
      );
    }

    final autoId = autoRow?.group.id;

    // Reconcile previous manual choice against the new valid options by member
    // overlap (display indices). Only meaningful with >1 valid option.
    String? newManualId;
    Set<int>? newManualMembers;
    final priorMembers = _manualMembers;
    if (_manualSurfaceId != null &&
        priorMembers != null &&
        priorMembers.isNotEmpty &&
        options.length > 1) {
      SurfacePickOption? best;
      var bestOverlap = 0;
      for (final o in options) {
        var overlap = 0;
        for (final idx in o.surface.displayIndices) {
          if (priorMembers.contains(idx)) overlap++;
        }
        if (overlap > bestOverlap) {
          best = o;
          bestOverlap = overlap;
        }
      }
      final required = math.max(
        1,
        (priorMembers.length * config.manualRetentionMinOverlapFraction).ceil(),
      );
      if (best != null && bestOverlap >= required) {
        newManualId = best.surface.id;
        newManualMembers = best.surface.displayIndices.toSet();
      }
    }
    _manualSurfaceId = newManualId;
    _manualMembers = newManualMembers;

    _state = SurfacePickState(
      options: options,
      evaluations: evaluations,
      autoRecommendedSurfaceId: autoId,
      manualSelectedSurfaceId: newManualId,
      isLocked: false,
      analyzedCandidateCount: analysed,
      groupingStats: grouping.stats,
    );
    return _state;
  }

  /// Move to the next valid surface (cyclic) as an explicit manual choice.
  /// Returns false when there is nothing to switch (<=1 valid or no active).
  bool selectNextSurface() {
    final st = _state;
    if (!st.canSwitch || st.options.isEmpty) return false;
    final current = st.activeIndex < 0 ? 0 : st.activeIndex;
    final next = st.options[(current + 1) % st.options.length];
    _setManual(next);
    return true;
  }

  /// Move to the previous valid surface (cyclic) as a manual choice.
  bool selectPreviousSurface() {
    final st = _state;
    if (!st.canSwitch || st.options.isEmpty) return false;
    final current = st.activeIndex < 0 ? 0 : st.activeIndex;
    final prev =
        st.options[(current - 1 + st.options.length) % st.options.length];
    _setManual(prev);
    return true;
  }

  /// Explicitly select a valid surface by id as a manual choice.
  bool selectSurface(String surfaceId) {
    final st = _state;
    if (!st.canSwitch) return false;
    SurfacePickOption? option;
    for (final o in st.options) {
      if (o.surface.id == surfaceId) option = o;
    }
    if (option == null) return false;
    _setManual(option);
    return true;
  }

  /// Return to auto recommendation (clears manual selection).
  bool clearManualSelection() {
    if (_manualSurfaceId == null) return false;
    _manualSurfaceId = null;
    _manualMembers = null;
    _state = _state.withManualSelection(null);
    return true;
  }

  void _setManual(SurfacePickOption option) {
    _manualSurfaceId = option.surface.id;
    _manualMembers = option.surface.displayIndices.toSet();
    _state = _state.withManualSelection(option.surface.id);
  }

  /// Anchor = raw member closest to the crosshair (screen distance; then legacy
  /// depth; then display index). Deterministic.
  static ViewerPickCandidate _pickAnchor(SurfaceCandidate group) {
    var best = group.rawCandidates.first;
    double sd(ViewerPickCandidate c) =>
        c.screenDistance.isFinite ? c.screenDistance : double.infinity;
    double dep(ViewerPickCandidate c) =>
        c.depth.isFinite ? c.depth : double.infinity;
    for (var i = 1; i < group.rawCandidates.length; i++) {
      final c = group.rawCandidates[i];
      final cSd = sd(c), bSd = sd(best);
      if (cSd < bSd ||
          (cSd == bSd &&
              (dep(c) < dep(best) ||
                  (dep(c) == dep(best) &&
                      c.displayIndex < best.displayIndex)))) {
        best = c;
      }
    }
    return best;
  }

  /// Phase 2 groups carry no model → surfacePoint at the anchor raw point.
  /// If a model is attached, project the anchor onto it (PlaneModel →
  /// planeProjection); residual = anchor→projection distance. All finite
  /// output is validated by GeometricPickResult.
  static GeometricPickResult _buildSnapResult(
    SurfaceCandidate group,
    ViewerPickCandidate anchor, {
    required double score,
    required String label,
  }) {
    final model = group.model;
    if (model != null) {
      final projected = model.project(anchor.sourcePosition);
      if (projected.x.isFinite &&
          projected.y.isFinite &&
          projected.z.isFinite) {
        final residual = (projected - anchor.sourcePosition).length;
        if (residual.isFinite) {
          return GeometricPickResult.computed(
            position: projected,
            kind: model is PlaneModel
                ? GeometricPickKind.planeProjection
                : GeometricPickKind.surfacePoint,
            surfaceCandidates: <SurfaceCandidate>[group],
            anchorRawCandidate: anchor,
            model: model,
            residualMeters: residual,
            confidence: score,
            label: label,
          );
        }
      }
    }
    return GeometricPickResult.computed(
      position: anchor.sourcePosition,
      kind: GeometricPickKind.surfacePoint,
      surfaceCandidates: <SurfaceCandidate>[group],
      anchorRawCandidate: anchor,
      residualMeters: 0,
      confidence: score,
      label: label,
    );
  }

  /// Local continuity: mean of min(neighbourCount, cap) / cap over members,
  /// counting neighbours within the phase-2 adaptive cluster radius (3D
  /// source distance; source↔camera is an isometry). Dense connected patches
  /// → ~1; thin chains → lower; isolated/singletons → 0.
  double _continuity(SurfaceCandidate group, double radius) {
    final n = group.memberCount;
    if (n <= 1 || !radius.isFinite || radius <= 0) return 0;
    final pts = group.rawCandidates;
    final r2 = radius * radius;
    final cap = config.continuityNeighborCap;
    var total = 0;
    for (var i = 0; i < n; i++) {
      final a = pts[i].sourcePosition;
      var count = 0;
      for (var j = 0; j < n; j++) {
        if (i == j) continue;
        final b = pts[j].sourcePosition;
        final dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
        if (dx * dx + dy * dy + dz * dz <= r2) {
          count++;
          if (count >= cap) break;
        }
      }
      total += math.min(count, cap);
    }
    return (total / (n * cap)).clamp(0.0, 1.0).toDouble();
  }

  static double _clusterQuality(SurfaceCandidate group, double spacing) {
    final q = group.geometricQuality;
    if (q != null) return q.score.clamp(0.0, 1.0).toDouble();
    // Fallback if a caller builds SurfaceCandidate manually without quality:
    // support (saturates at 8) + compactness vs 3× spacing.
    final m = group.memberCount;
    final c = group.centroid;
    var sum2 = 0.0;
    for (final raw in group.rawCandidates) {
      sum2 += (raw.sourcePosition - c).length2;
    }
    final rms = math.sqrt(sum2 / m);
    final support = (m / 8.0).clamp(0.0, 1.0);
    final compactness = 1.0 / (1.0 + rms / (3.0 * spacing));
    return (0.7 * support + 0.3 * compactness).clamp(0.0, 1.0).toDouble();
  }
}
