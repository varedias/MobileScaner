// v0.43 picking architecture — phase 5: local geometric snapping on a locked
// surface.
//
// Given a SurfaceLockConstraint (world members + coarse plane/patch) and the
// current crosshair CameraRay:
//   1. extract local support points near the coarse ray∩plane guess (adaptive
//      radius from the locked surface's spacing);
//   2. fit a local least-squares plane (PCA / covariance + Jacobi 3×3);
//   3. quality-check: support count, RMS/max residual (curvature/edge/noise),
//      in-plane distribution (degenerate/collinear), hull area, ray incidence
//      angle, support-boundary clearance, nearest-support distance;
//   4. intersect the ray with the LOCAL plane, require the hit inside the
//      convex hull of local support + edge clearance + support distance;
//   5. compute a multi-factor confidence (support, residual, distribution,
//      density, boundary/inside, incidence, proximity) — never residual alone.
//
// On any failure the caller (SurfaceSnapService) falls back to the CURRENT
// locked surface's raw candidates if reliable, else returns an explicit
// failure; this module never switches surfaces.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import 'surface_lock.dart';
import 'surface_model.dart';

/// Tunables for local plane geometry snapping. Defaults are conservative for
/// Mid-360-scale metre coordinates; threshold values are reported in evidence.
class SurfaceGeometrySnapConfig {
  const SurfaceGeometrySnapConfig({
    this.minSupportPoints = 4,
    this.targetSupportPoints = 16,
    this.minLocalRadiusMeters = 0.16,
    this.localRadiusSpacingFactor = 1.8,
    this.maxLocalRadiusMeters = 0.75,
    this.maxFitRmsMeters = 0.035,
    this.maxPointResidualMeters = 0.085,
    this.minInPlaneStdMeters = 0.015,
    this.minSupportAreaMeters2 = 0.003,
    this.minRayPlaneSin = 0.18,
    this.minEdgeClearanceMeters = 0.008,
    this.maxNearestSupportDistanceMeters = 0.30,
    this.edgeConfidenceDistanceMeters = 0.05,
    this.densityReferenceNearestMeters = 0.25,
    this.referenceSupportSpreadMeters = 0.16,
    this.rawFallbackMaxRayDistanceMeters = 0.12,
  });

  /// Absolute minimum local support points for a 2D plane estimate (4 points
  /// give an over-determined plane when non-collinear; 3 is the mathematical
  /// minimum but too fragile). Sparse valid planes may use 4 with low
  /// confidence and are reported as fallback-prone.
  final int minSupportPoints;
  final int targetSupportPoints;

  /// Adaptive local radius = clamp(max(minLocalRadius, spacing × factor),
  /// minLocalRadius, maxLocalRadius). One 1.5× expansion is tried when the
  /// first selection is too small.
  final double minLocalRadiusMeters;
  final double localRadiusSpacingFactor;
  final double maxLocalRadiusMeters;

  /// Local plane fit quality gates. RMS is the plane-fit RMS residual; max
  /// residual catches isolated outliers / edges / curvature within the window.
  final double maxFitRmsMeters;
  final double maxPointResidualMeters;

  /// 2D distribution gates (degenerate / collinear / narrow strip point sets).
  final double minInPlaneStdMeters;
  final double minSupportAreaMeters2;

  /// |ray direction · plane normal| must be >= this (default 0.18 ≈ 10.4°);
  /// avoids numerically unstable near-parallel intersections.
  final double minRayPlaneSin;

  /// Hit must be inside the local convex hull and at least this far from its
  /// boundary (edge quality; otherwise fall back to raw candidates).
  final double minEdgeClearanceMeters;

  /// Hit must be within this distance of an actual local support point (avoid
  /// extrapolating into large unsupported holes).
  final double maxNearestSupportDistanceMeters;

  /// Confidence factor reference distances.
  final double edgeConfidenceDistanceMeters;
  final double densityReferenceNearestMeters;
  final double referenceSupportSpreadMeters;

  /// Raw fallback reliability: nearest locked-surface raw candidate must be
  /// within this distance of the current crosshair ray (metres, source world).
  final double rawFallbackMaxRayDistanceMeters;
}

enum SurfaceGeometryFailure {
  noCameraRay,
  rayParallel,
  nearParallelRay,
  behindCamera,
  outsideLockedPatch,
  insufficientLocalSupport,
  degenerateDistribution,
  fitResidualTooHigh,
  outsideLocalSupport,
  nearSupportEdge,
  supportTooDistant,
}

extension SurfaceGeometryFailureLabels on SurfaceGeometryFailure {
  String get label => switch (this) {
    SurfaceGeometryFailure.noCameraRay => '无有效相机射线',
    SurfaceGeometryFailure.rayParallel => '射线与平面平行',
    SurfaceGeometryFailure.nearParallelRay => '射线与平面夹角过小',
    SurfaceGeometryFailure.behindCamera => '交点在相机后方',
    SurfaceGeometryFailure.outsideLockedPatch => '交点超出锁定表面范围',
    SurfaceGeometryFailure.insufficientLocalSupport => '局部支持点不足',
    SurfaceGeometryFailure.degenerateDistribution => '局部点集退化（共线/过窄）',
    SurfaceGeometryFailure.fitResidualTooHigh => '局部拟合残差过大（曲面/边缘/噪声）',
    SurfaceGeometryFailure.outsideLocalSupport => '交点位于局部支持区域外',
    SurfaceGeometryFailure.nearSupportEdge => '交点过于靠近支持边缘',
    SurfaceGeometryFailure.supportTooDistant => '交点距最近支持点过远',
  };
}

/// Multi-factor confidence breakdown; all factors in [0, 1].
class SurfaceSnapConfidence {
  const SurfaceSnapConfidence({
    required this.support,
    required this.residual,
    required this.distribution,
    required this.density,
    required this.boundary,
    required this.incidence,
    required this.proximity,
    required this.total,
  });

  final double support;
  final double residual;
  final double distribution;
  final double density;
  final double boundary;
  final double incidence;
  final double proximity;
  final double total;

  Map<String, double> toJson() => <String, double>{
    'support': support,
    'residual': residual,
    'distribution': distribution,
    'density': density,
    'boundary': boundary,
    'incidence': incidence,
    'proximity': proximity,
    'total': total,
  };
}

/// Successful local plane geometry snap (all source/world metres).
class SurfacePlaneSnap {
  const SurfacePlaneSnap({
    required this.position,
    required this.plane,
    required this.center,
    required this.normal,
    required this.fittingError,
    required this.maxResidualMeters,
    required this.supportPointCount,
    required this.confidence,
    required this.confidenceBreakdown,
    required this.hullAreaMeters2,
    required this.edgeClearanceMeters,
    required this.nearestSupportDistanceMeters,
    required this.rayPlaneSin,
    required this.localSpacingMeters,
    required this.meanNearestNeighborMeters,
    required this.localRadiusMeters,
    required this.supportDisplayIndices,
  });

  final vm.Vector3 position;
  final PlaneModel plane;
  final vm.Vector3 center;
  final vm.Vector3 normal;
  final double fittingError;
  final double maxResidualMeters;
  final int supportPointCount;
  final double confidence;
  final SurfaceSnapConfidence confidenceBreakdown;
  final double hullAreaMeters2;
  final double edgeClearanceMeters;
  final double nearestSupportDistanceMeters;
  final double rayPlaneSin;
  final double localSpacingMeters;
  final double meanNearestNeighborMeters;
  final double localRadiusMeters;
  final List<int> supportDisplayIndices;
}

/// Result of one local geometry attempt: either a snap or a failure reason.
class SurfaceGeometryAttempt {
  const SurfaceGeometryAttempt.success(SurfacePlaneSnap this.snap)
    : failure = null,
      detail = null,
      fittingError = null,
      _localSupportCount = 0;
  const SurfaceGeometryAttempt.failure(
    SurfaceGeometryFailure this.failure, {
    this.detail,
    int localSupportCount = 0,
    this.fittingError,
  }) : snap = null,
       _localSupportCount = localSupportCount;

  final SurfacePlaneSnap? snap;
  final SurfaceGeometryFailure? failure;
  final String? detail;
  final int _localSupportCount;

  /// Number of local support points considered (snap support count, or the
  /// attempted count on failure).
  int get localSupportCount => snap?.supportPointCount ?? _localSupportCount;

  /// Last local fit RMS when available (diagnostics / messages).
  final double? fittingError;

  bool get success => snap != null;
}

class SurfaceGeometrySnapper {
  const SurfaceGeometrySnapper({
    this.config = const SurfaceGeometrySnapConfig(),
  });

  final SurfaceGeometrySnapConfig config;

  SurfaceGeometryAttempt snap({
    required SurfaceLockConstraint constraint,
    required CameraRay? ray,
  }) {
    if (ray == null) {
      return const SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.noCameraRay,
      );
    }
    final origin = ray.originSource;
    final dir = ray.directionSource;
    final members = constraint.members;
    if (members.isEmpty) {
      return const SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.insufficientLocalSupport,
      );
    }
    final coarseNormal = constraint.plane.normal;
    final coarseCentroid = constraint.centroid;
    final sin0 = dir.dot(coarseNormal).abs();
    if (sin0 < 1e-6) {
      return const SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.rayParallel,
      );
    }
    if (sin0 < config.minRayPlaneSin) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.nearParallelRay,
        detail: 'sin=${sin0.toStringAsFixed(3)} < ${config.minRayPlaneSin}',
      );
    }
    final denom0 = dir.dot(coarseNormal);
    final t0 = (coarseCentroid - origin).dot(coarseNormal) / denom0;
    if (!t0.isFinite || t0 <= 1e-6) {
      return const SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.behindCamera,
      );
    }
    final coarseHit = origin + dir * t0;
    final coarseLimit =
        constraint.patchRadiusMeters * 1.15 + 0.03; // same spirit as phase 4
    if ((coarseHit - coarseCentroid).length > coarseLimit) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.outsideLockedPatch,
        detail:
            'coarse hit ${(coarseHit - coarseCentroid).length.toStringAsFixed(3)} m '
            '> patch ${coarseLimit.toStringAsFixed(3)} m',
      );
    }

    // ---- 1. local support extraction (in-plane distance to coarse guess) ----
    final spacing = constraint.memberSpacingMeters;
    var radius = (spacing * config.localRadiusSpacingFactor).clamp(
      config.minLocalRadiusMeters,
      config.maxLocalRadiusMeters,
    );
    List<int> select(double r) {
      final out = <int>[];
      for (var i = 0; i < members.length; i++) {
        final d = members[i] - coarseHit;
        final along = d.dot(coarseNormal);
        final inPlane2 = math.max(0.0, d.length2 - along * along);
        if (inPlane2 <= r * r) out.add(i);
      }
      return out;
    }

    var selected = select(radius);
    if (selected.length < config.minSupportPoints &&
        radius < config.maxLocalRadiusMeters - 1e-9) {
      radius = math.min(config.maxLocalRadiusMeters, radius * 1.5);
      selected = select(radius);
    }
    if (selected.length < config.minSupportPoints) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.insufficientLocalSupport,
        detail:
            'support=${selected.length} < ${config.minSupportPoints} '
            '(radius ${radius.toStringAsFixed(3)} m)',
        localSupportCount: selected.length,
      );
    }
    final localPts = <vm.Vector3>[for (final i in selected) members[i]];

    // ---- 2. local PCA plane fit ----
    final fit = _fitPlane(localPts);
    if (fit == null) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.degenerateDistribution,
        detail: 'planar fit returned null',
        localSupportCount: localPts.length,
      );
    }
    final localNormal = fit.normal;
    final localCenter = fit.centroid;
    final plane = PlaneModel(
      pointOnPlane: vm.Vector3.copy(localCenter),
      normal: localNormal,
    );

    // A graded lock deliberately admits thicker local bands (5/8 cm). Its
    // point-to-plane residual limit must follow that grade, otherwise every
    // low/medium lock would immediately fall back to raw points. High-grade
    // and legacy (ungraded) constraints keep the original conservative limits.
    final qualityBand = constraint.quality == null
        ? 0.0
        : constraint.qualityThresholdMeters;
    final maxFitRms = math.max(config.maxFitRmsMeters, qualityBand);
    final maxPointResidual = math.max(
      config.maxPointResidualMeters,
      qualityBand * 1.5,
    );

    // ---- 3. quality checks ----
    if (fit.rms > maxFitRms + 1e-12 ||
        fit.maxResidual > maxPointResidual + 1e-12) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.fitResidualTooHigh,
        detail:
            'rms=${fit.rms.toStringAsFixed(4)} m (max $maxFitRms), '
            'max=${fit.maxResidual.toStringAsFixed(4)} m '
            '(max $maxPointResidual)',
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }

    final basis = _planeBasis(localNormal);
    final u = basis.$1, v = basis.$2;
    final uv = <_Vec2>[];
    final std2 = _inPlaneStats(localPts, localCenter, u, v);
    for (final p in localPts) {
      final d = p - localCenter;
      uv.add(_Vec2(d.dot(u), d.dot(v)));
    }
    final hull = _convexHull(uv);
    final area = _polygonArea(hull).abs();
    if (area < config.minSupportAreaMeters2 ||
        std2.$1 < config.minInPlaneStdMeters ||
        std2.$2 < config.minInPlaneStdMeters) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.degenerateDistribution,
        detail:
            'area=${area.toStringAsFixed(5)} m², in-plane std '
            '${std2.$1.toStringAsFixed(4)}/${std2.$2.toStringAsFixed(4)} m',
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }

    // Local plane ray intersection + incidence angle check.
    final denom = dir.dot(localNormal);
    final sinTheta = denom.abs();
    if (sinTheta < config.minRayPlaneSin) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.nearParallelRay,
        detail:
            'local sin=${sinTheta.toStringAsFixed(3)} < ${config.minRayPlaneSin}',
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }
    final t = (localCenter - origin).dot(localNormal) / denom;
    if (!t.isFinite || t <= 1e-6) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.behindCamera,
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }
    final hit = origin + dir * t;
    final rel = hit - localCenter;
    final hit2 = _Vec2(rel.dot(u), rel.dot(v));
    final edgeClearance = _insideClearance(hull, hit2);
    if (edgeClearance < 0) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.outsideLocalSupport,
        detail:
            'hit ${edgeClearance.abs().toStringAsFixed(4)} m outside local hull '
            '(support=${localPts.length})',
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }
    if (edgeClearance < config.minEdgeClearanceMeters) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.nearSupportEdge,
        detail:
            'edge clearance ${edgeClearance.toStringAsFixed(4)} m '
            '< ${config.minEdgeClearanceMeters} m',
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }

    // Distance from hit to nearest local support point (no huge unsupported
    // extrapolation even inside a sparse convex hull).
    var nearestDist2 = double.infinity;
    for (var i = 0; i < localPts.length; i++) {
      final d2 = (localPts[i] - hit).length2;
      if (d2 < nearestDist2) nearestDist2 = d2;
    }
    final nearestDist = math.sqrt(nearestDist2);
    if (nearestDist > config.maxNearestSupportDistanceMeters + 1e-12) {
      return SurfaceGeometryAttempt.failure(
        SurfaceGeometryFailure.supportTooDistant,
        detail:
            'nearest support ${nearestDist.toStringAsFixed(3)} m '
            '> ${config.maxNearestSupportDistanceMeters} m',
        localSupportCount: localPts.length,
        fittingError: fit.rms,
      );
    }

    // Local density: mean nearest-neighbour distance among local support.
    var nnSum = 0.0;
    for (var i = 0; i < localPts.length; i++) {
      var best = double.infinity;
      for (var j = 0; j < localPts.length; j++) {
        if (i == j) continue;
        final d2 = (localPts[i] - localPts[j]).length2;
        if (d2 < best) best = d2;
      }
      nnSum += math.sqrt(best);
    }
    final meanNn = nnSum / localPts.length;

    // ---- 4. multi-factor confidence ----
    final supportFactor =
        ((localPts.length - config.minSupportPoints + 1) /
                (config.targetSupportPoints - config.minSupportPoints + 1))
            .clamp(0.0, 1.0)
            .toDouble();
    final residualFactor = (1.0 - fit.rms / maxFitRms)
        .clamp(0.0, 1.0)
        .toDouble();
    final distributionFactor =
        (math.sqrt(area) / (2 * config.referenceSupportSpreadMeters))
            .clamp(0.0, 1.0)
            .toDouble();
    final densityFactor = (1.0 - meanNn / config.densityReferenceNearestMeters)
        .clamp(0.05, 1.0)
        .toDouble();
    final boundaryFactor = (edgeClearance / config.edgeConfidenceDistanceMeters)
        .clamp(0.0, 1.0)
        .toDouble();
    final incidenceFactor =
        ((sinTheta - config.minRayPlaneSin) / (1.0 - config.minRayPlaneSin))
            .clamp(0.0, 1.0)
            .toDouble();
    final proximityFactor =
        (1.0 - nearestDist / config.maxNearestSupportDistanceMeters)
            .clamp(0.0, 1.0)
            .toDouble();
    final total =
        (0.22 * supportFactor +
                0.18 * residualFactor +
                0.15 * distributionFactor +
                0.15 * densityFactor +
                0.12 * boundaryFactor +
                0.10 * incidenceFactor +
                0.08 * proximityFactor)
            .clamp(0.0, 1.0)
            .toDouble();

    return SurfaceGeometryAttempt.success(
      SurfacePlaneSnap(
        position: vm.Vector3.copy(hit),
        plane: plane,
        center: vm.Vector3.copy(localCenter),
        normal: vm.Vector3.copy(localNormal),
        fittingError: fit.rms,
        maxResidualMeters: fit.maxResidual,
        supportPointCount: localPts.length,
        confidence: total,
        confidenceBreakdown: SurfaceSnapConfidence(
          support: supportFactor,
          residual: residualFactor,
          distribution: distributionFactor,
          density: densityFactor,
          boundary: boundaryFactor,
          incidence: incidenceFactor,
          proximity: proximityFactor,
          total: total,
        ),
        hullAreaMeters2: area,
        edgeClearanceMeters: edgeClearance,
        nearestSupportDistanceMeters: nearestDist,
        rayPlaneSin: sinTheta,
        localSpacingMeters: spacing,
        meanNearestNeighborMeters: meanNn,
        localRadiusMeters: radius,
        supportDisplayIndices: List<int>.unmodifiable(<int>[
          for (final i in selected)
            if (i < constraint.surface.rawCandidates.length)
              constraint.surface.rawCandidates[i].displayIndex,
        ]),
      ),
    );
  }

  // ---- Math helpers (self-contained; pure Dart) ----

  static _PlaneFit? _fitPlane(List<vm.Vector3> pts) {
    if (pts.length < 3) return null;
    final c = vm.Vector3.zero();
    for (final p in pts) {
      c.add(p);
    }
    c.scale(1.0 / pts.length);
    var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0;
    for (final p in pts) {
      final dx = p.x - c.x, dy = p.y - c.y, dz = p.z - c.z;
      xx += dx * dx;
      xy += dx * dy;
      xz += dx * dz;
      yy += dy * dy;
      yz += dy * dz;
      zz += dz * dz;
    }
    final n = _smallestEigenvector(xx, xy, xz, yy, yz, zz);
    if (n == null || n.length2 < 1e-18) return null;
    n.normalize();
    var sum2 = 0.0, maxAbs = 0.0;
    for (final p in pts) {
      final h = (p - c).dot(n);
      sum2 += h * h;
      if (h.abs() > maxAbs) maxAbs = h.abs();
    }
    final rms = math.sqrt(sum2 / pts.length);
    if (!rms.isFinite || !maxAbs.isFinite) return null;
    return _PlaneFit(c, n, rms, maxAbs);
  }

  static vm.Vector3? _smallestEigenvector(
    double xx,
    double xy,
    double xz,
    double yy,
    double yz,
    double zz,
  ) {
    final a = <List<double>>[
      <double>[xx, xy, xz],
      <double>[xy, yy, yz],
      <double>[xz, yz, zz],
    ];
    final v = <List<double>>[
      <double>[1, 0, 0],
      <double>[0, 1, 0],
      <double>[0, 0, 1],
    ];
    for (var iter = 0; iter < 24; iter++) {
      var p = 0, q = 1;
      var maxOff = a[0][1].abs();
      if (a[0][2].abs() > maxOff) {
        maxOff = a[0][2].abs();
        p = 0;
        q = 2;
      }
      if (a[1][2].abs() > maxOff) {
        maxOff = a[1][2].abs();
        p = 1;
        q = 2;
      }
      if (maxOff < 1e-18) break;
      final app = a[p][p], aqq = a[q][q], apq = a[p][q];
      final phi = 0.5 * math.atan2(2 * apq, aqq - app);
      final cs = math.cos(phi), sn = math.sin(phi);
      for (var k = 0; k < 3; k++) {
        if (k == p || k == q) continue;
        final akp = a[k][p], akq = a[k][q];
        final np = cs * akp - sn * akq;
        final nq = sn * akp + cs * akq;
        a[k][p] = np;
        a[p][k] = np;
        a[k][q] = nq;
        a[q][k] = nq;
      }
      final newPP = cs * cs * app - 2 * sn * cs * apq + sn * sn * aqq;
      final newQQ = sn * sn * app + 2 * sn * cs * apq + cs * cs * aqq;
      a[p][p] = newPP;
      a[q][q] = newQQ;
      a[p][q] = 0;
      a[q][p] = 0;
      for (var k = 0; k < 3; k++) {
        final vkp = v[k][p], vkq = v[k][q];
        v[k][p] = cs * vkp - sn * vkq;
        v[k][q] = sn * vkp + cs * vkq;
      }
    }
    var idx = 0;
    if (a[1][1] < a[idx][idx]) idx = 1;
    if (a[2][2] < a[idx][idx]) idx = 2;
    final n = vm.Vector3(v[0][idx], v[1][idx], v[2][idx]);
    if (!n.x.isFinite || !n.y.isFinite || !n.z.isFinite || n.length2 < 1e-24) {
      return null;
    }
    return n;
  }

  /// Orthonormal basis (u, v) of the plane with unit [normal].
  static (vm.Vector3, vm.Vector3) _planeBasis(vm.Vector3 normal) {
    final ref = normal.x.abs() < 0.8
        ? vm.Vector3(1, 0, 0)
        : vm.Vector3(0, 1, 0);
    final u = ref.cross(normal)..normalize();
    final v = normal.cross(u)..normalize();
    return (u, v);
  }

  /// (min in-plane std, max in-plane std) of local support around [center].
  static (double, double) _inPlaneStats(
    List<vm.Vector3> pts,
    vm.Vector3 center,
    vm.Vector3 u,
    vm.Vector3 v,
  ) {
    var uu = 0.0, uv = 0.0, vv = 0.0;
    for (final p in pts) {
      final d = p - center;
      final x = d.dot(u), y = d.dot(v);
      uu += x * x;
      uv += x * y;
      vv += y * y;
    }
    final n = pts.length;
    uu /= n;
    uv /= n;
    vv /= n;
    final trace = uu + vv;
    final det = uu * vv - uv * uv;
    final disc = math.sqrt(math.max(0.0, trace * trace / 4 - det));
    final l1 = math.max(0.0, trace / 2 - disc);
    final l2 = math.max(0.0, trace / 2 + disc);
    return (math.sqrt(l1), math.sqrt(l2));
  }

  static List<_Vec2> _convexHull(List<_Vec2> points) {
    if (points.length < 3) return List<_Vec2>.of(points);
    final sorted = List<_Vec2>.of(points)
      ..sort((a, b) => a.x == b.x ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
    double cross(_Vec2 o, _Vec2 a, _Vec2 b) =>
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
    final lower = <_Vec2>[];
    for (final p in sorted) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, p) <= 1e-14) {
        lower.removeLast();
      }
      lower.add(p);
    }
    final upper = <_Vec2>[];
    for (final p in sorted.reversed) {
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, p) <= 1e-14) {
        upper.removeLast();
      }
      upper.add(p);
    }
    lower.removeLast();
    upper.removeLast();
    return <_Vec2>[...lower, ...upper]; // CCW
  }

  static double _polygonArea(List<_Vec2> hull) {
    if (hull.length < 3) return 0;
    var a = 0.0;
    for (var i = 0; i < hull.length; i++) {
      final p = hull[i];
      final q = hull[(i + 1) % hull.length];
      a += p.x * q.y - q.x * p.y;
    }
    return a / 2;
  }

  /// Signed distance inside a CCW convex hull (>0 inside, <0 outside); for a
  /// degenerate hull returns a large negative value.
  static double _insideClearance(List<_Vec2> hull, _Vec2 p) {
    if (hull.length < 3) return -1e9;
    var minDist = double.infinity;
    for (var i = 0; i < hull.length; i++) {
      final a = hull[i];
      final b = hull[(i + 1) % hull.length];
      final ex = b.x - a.x, ey = b.y - a.y;
      final len = math.sqrt(ex * ex + ey * ey);
      if (len < 1e-12) return -1e9;
      // CCW: inside is to the left of every edge.
      final d = (ex * (p.y - a.y) - ey * (p.x - a.x)) / len;
      if (d < minDist) minDist = d;
    }
    return minDist;
  }
}

class _Vec2 {
  const _Vec2(this.x, this.y);
  final double x;
  final double y;
}

class _PlaneFit {
  const _PlaneFit(this.centroid, this.normal, this.rms, this.maxResidual);
  final vm.Vector3 centroid;
  final vm.Vector3 normal;
  final double rms;
  final double maxResidual;
}
