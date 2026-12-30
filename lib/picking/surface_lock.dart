// v0.42 picking architecture — phase 4: world-space surface lock constraints.
//
// A SurfaceLockConstraint is a self-contained geometric constraint in SOURCE
// world coordinates (metres), created when the user locks a SurfaceCandidate:
//   * a local plane fitted to the surface members at lock time (PCA smallest
//     eigenvector of the covariance; Jacobi 3×3 eigen solve);
//   * the member source points (copied) + display indices for stable
//     association/identity across regenerated candidate groups;
//   * in-plane centroid + patch radius (the supported local extent).
// No screen coordinates and no dynamic candidate-list indices are stored as
// identity. Camera movement uses a fresh CameraRay through the crosshair and
// recomputes the intersection with this original plane; the lock survives
// grouping changes because it does not depend on the current candidate list.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import 'surface_candidate.dart';
import 'surface_model.dart';
import 'robust_plane_fit.dart';
import '../viewer/connected_plane_region.dart' show SurfacePlanarRegion;
import '../viewer/point_cloud_viewer.dart' show ViewerPickCandidate;

/// Camera ray through the crosshair, in source world coordinates.
class CameraRay {
  factory CameraRay({
    required vm.Vector3 originSource,
    required vm.Vector3 directionSource,
  }) {
    if (!_finite(originSource)) {
      throw ArgumentError.value(originSource, 'originSource', 'must be finite');
    }
    if (!_finite(directionSource) || directionSource.length2 < 1e-24) {
      throw ArgumentError.value(
        directionSource,
        'directionSource',
        'must be a finite, non-zero vector',
      );
    }
    return CameraRay._(
      vm.Vector3.copy(originSource),
      vm.Vector3.copy(directionSource)..normalize(),
    );
  }

  CameraRay._(this._origin, this._direction);

  final vm.Vector3 _origin;
  final vm.Vector3 _direction;

  vm.Vector3 get originSource => vm.Vector3.copy(_origin);
  vm.Vector3 get directionSource => vm.Vector3.copy(_direction);

  static bool _finite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;
}

enum SurfaceRayMiss { parallel, behindCamera, outsidePatch }

extension SurfaceRayMissLabels on SurfaceRayMiss {
  String get label => switch (this) {
    SurfaceRayMiss.parallel => '准星射线与锁定表面平行',
    SurfaceRayMiss.behindCamera => '准星未指向前方锁定表面',
    SurfaceRayMiss.outsidePatch => '准星已移出锁定表面范围',
  };
}

class SurfaceLockHit {
  const SurfaceLockHit({
    required this.position,
    required this.t,
    required this.distanceFromCentroidMeters,
  });

  final vm.Vector3 position;
  final double t;
  final double distanceFromCentroidMeters;
}

class SurfaceRayHitResult {
  const SurfaceRayHitResult.hit(SurfaceLockHit this.hit) : miss = null;
  const SurfaceRayHitResult.miss(SurfaceRayMiss this.miss) : hit = null;

  final SurfaceLockHit? hit;
  final SurfaceRayMiss? miss;
}

class SurfacePlaneFitOutcome {
  const SurfacePlaneFitOutcome.success(SurfaceLockConstraint this.constraint)
    : message = null;
  const SurfacePlaneFitOutcome.failure(this.message) : constraint = null;

  final SurfaceLockConstraint? constraint;
  final String? message;
  bool get success => constraint != null;
}

/// World-space geometric constraint of one locked surface.
class SurfaceLockConstraint {
  SurfaceLockConstraint._({
    required this.surface,
    required this.associationDisplayIndices,
    required this.plane,
    required this.members,
    required this.memberDisplayIndices,
    required this.centroid,
    required this.patchRadiusMeters,
    required this.planeRmsMeters,
    required this.planeMaxResidualMeters,
    required this.inlierRatio,
    required this.coverageCells,
    required this.inlierCount,
    required this.inputCount,
    required this.p95ResidualMeters,
    required this.quality,
    required this.qualityThresholdMeters,
    required this.region,
  });

  /// Fits a plane to [group]'s member source points (PCA). Returns null when
  /// fewer than 3 finite points or a degenerate (zero) normal results.
  ///
  /// This is a simple local least-squares plane intended for locking a local
  /// surface patch; it is NOT a general surface/RANSAC fitting pipeline.
  static SurfaceLockConstraint? tryFromSurface(SurfaceCandidate group) {
    final pts = <vm.Vector3>[
      for (final c in group.rawCandidates)
        if (_finite(c.sourcePosition)) vm.Vector3.copy(c.sourcePosition),
    ];
    if (pts.length < 3) return null;
    final centroid = vm.Vector3.zero();
    for (final p in pts) {
      centroid.add(p);
    }
    centroid.scale(1.0 / pts.length);
    // Symmetric covariance.
    var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0;
    for (final p in pts) {
      final dx = p.x - centroid.x, dy = p.y - centroid.y, dz = p.z - centroid.z;
      xx += dx * dx;
      xy += dx * dy;
      xz += dx * dz;
      yy += dy * dy;
      yz += dy * dz;
      zz += dz * dz;
    }
    final normal = _smallestEigenvector(xx, xy, xz, yy, yz, zz);
    if (normal == null || normal.length2 < 1e-18) return null;
    normal.normalize();
    // Residuals.
    var sum2 = 0.0, maxAbs = 0.0;
    var patchR2 = 0.0;
    for (final p in pts) {
      final d = p - centroid;
      final h = d.dot(normal);
      sum2 += h * h;
      if (h.abs() > maxAbs) maxAbs = h.abs();
      final inPlane2 = math.max(0.0, d.length2 - h * h);
      if (inPlane2 > patchR2) patchR2 = inPlane2;
    }
    final rms = math.sqrt(sum2 / pts.length);
    if (!rms.isFinite || !maxAbs.isFinite) return null;
    final plane = PlaneModel(
      pointOnPlane: vm.Vector3.copy(centroid),
      normal: normal,
    );
    return SurfaceLockConstraint._(
      surface: group,
      associationDisplayIndices: Set<int>.unmodifiable(<int>{
        for (final c in group.rawCandidates) c.displayIndex,
      }),
      plane: plane,
      members: List<vm.Vector3>.unmodifiable(<vm.Vector3>[
        for (final p in pts) vm.Vector3.copy(p),
      ]),
      memberDisplayIndices: Set<int>.unmodifiable(<int>{
        for (final c in group.rawCandidates) c.displayIndex,
      }),
      centroid: vm.Vector3.copy(centroid),
      patchRadiusMeters: math.sqrt(patchR2),
      planeRmsMeters: rms,
      planeMaxResidualMeters: maxAbs,
      inlierRatio: 1.0,
      coverageCells: 0,
      inlierCount: pts.length,
      inputCount: group.rawCandidates.length,
      p95ResidualMeters: maxAbs,
      quality: null,
      qualityThresholdMeters: 0,
      region: null,
    );
  }

  /// Robust production path used by the lock state machine.
  ///
  /// [candidates] may be a complete local display patch around the target,
  /// independent of the 16 px / 512 candidate pool that seeded surface
  /// selection. A deterministic RANSAC finds the dominant local plane, then
  /// only its inliers are kept in the locked snapshot. The original group's
  /// display ids are retained separately as [associationDisplayIndices] for
  /// label/switch overlap; fitted members/fallbacks use the inlier snapshot.
  static SurfacePlaneFitOutcome tryFromSurfaceRobust(
    SurfaceCandidate group, {
    List<ViewerPickCandidate>? candidates,
    vm.Vector3? requiredPoint,
    RobustPlaneFitConfig config = const RobustPlaneFitConfig(),
    PlaneFitQuality? forcedQuality,
  }) {
    final source = candidates ?? group.rawCandidates;
    final validCandidates = <ViewerPickCandidate>[];
    final points = <vm.Vector3>[];
    for (final c in source) {
      if (!_finite(c.sourcePosition)) continue;
      validCandidates.add(c);
      points.add(vm.Vector3.copy(c.sourcePosition));
    }
    final fit = forcedQuality == null
        ? RobustPlaneFit.fitGraded(
            points,
            config: config,
            requiredPoint: requiredPoint,
          )
        : RobustPlaneFit.fitForQuality(
            points,
            quality: forcedQuality,
            config: config,
            requiredPoint: requiredPoint,
          );
    if (!fit.success) {
      return SurfacePlaneFitOutcome.failure(
        '${fit.failure?.label ?? '平面拟合失败'}'
        '${fit.detail == null ? '' : '（${fit.detail}）'}',
      );
    }
    final result = fit.fit!;
    final inlierCandidates = <ViewerPickCandidate>[
      for (final i in result.inlierIndices) validCandidates[i],
    ];
    if (inlierCandidates.length < 3) {
      return const SurfacePlaneFitOutcome.failure('平面内点不足');
    }
    final inlierPoints = <vm.Vector3>[
      for (final c in inlierCandidates) vm.Vector3.copy(c.sourcePosition),
    ];
    var patchR2 = 0.0;
    for (final p in inlierPoints) {
      final d = p - result.centroid;
      final along = d.dot(result.plane.normal);
      final inPlane2 = math.max(0.0, d.length2 - along * along);
      if (inPlane2 > patchR2) patchR2 = inPlane2;
    }
    final fittedSurface = SurfaceCandidate(
      id: group.id,
      rawCandidates: inlierCandidates,
      kind: SurfaceKind.plane,
      model: result.plane,
      label: group.label,
      confidence: group.confidence,
      representativeDepthMeters: group.representativeDepthMeters,
      geometricQuality: group.geometricQuality,
    );
    return SurfacePlaneFitOutcome.success(
      SurfaceLockConstraint._(
        surface: fittedSurface,
        associationDisplayIndices: Set<int>.unmodifiable(<int>{
          for (final c in group.rawCandidates) c.displayIndex,
        }),
        plane: result.plane,
        members: List<vm.Vector3>.unmodifiable(inlierPoints),
        memberDisplayIndices: Set<int>.unmodifiable(<int>{
          for (final c in inlierCandidates) c.displayIndex,
        }),
        centroid: result.centroid,
        patchRadiusMeters: math.sqrt(patchR2),
        planeRmsMeters: result.rmsMeters,
        planeMaxResidualMeters: result.maxResidualMeters,
        inlierRatio: result.inlierRatio,
        coverageCells: result.coverageCells,
        inlierCount: result.inlierCount,
        inputCount: result.inputCount,
        p95ResidualMeters: result.p95ResidualMeters,
        quality: result.quality,
        qualityThresholdMeters: result.thresholdMeters,
        region: null,
      ),
    );
  }

  /// v0.53: finalize this fit with its seed-connected planar region. The
  /// constraint plane/centroid become the region-refitted plane; the local
  /// quality-grade statistics stay as the acceptance record, and [region]
  /// carries connectivity/extent/fit statistics for highlight/mesh/picking.
  SurfaceLockConstraint withPlanarRegion(SurfacePlanarRegion region) {
    return SurfaceLockConstraint._(
      surface: surface,
      associationDisplayIndices: associationDisplayIndices,
      plane: PlaneModel(
        pointOnPlane: vm.Vector3.copy(region.centroidSource),
        normal: vm.Vector3.copy(region.normalSource),
      ),
      members: members,
      memberDisplayIndices: memberDisplayIndices,
      centroid: vm.Vector3.copy(region.centroidSource),
      patchRadiusMeters: patchRadiusMeters,
      planeRmsMeters: planeRmsMeters,
      planeMaxResidualMeters: planeMaxResidualMeters,
      inlierRatio: inlierRatio,
      coverageCells: coverageCells,
      inlierCount: inlierCount,
      inputCount: inputCount,
      p95ResidualMeters: p95ResidualMeters,
      quality: quality,
      qualityThresholdMeters: qualityThresholdMeters,
      region: region,
    );
  }

  /// Surface snapshot at lock time (source members / original surface id).
  final SurfaceCandidate surface;

  /// Display ids of the original selected group, kept for label/switch overlap.
  /// Fitted members may also contain extra local-display inliers beyond that
  /// original candidate pool.
  final Set<int> associationDisplayIndices;

  /// Fitted source-world plane (unit normal, passes through [centroid]).
  final PlaneModel plane;

  /// Member source points captured at lock time (read-only copies).
  final List<vm.Vector3> members;

  /// Display indices of the members at lock time (stable association tokens,
  /// never used as the sole identity; the world geometry is authoritative).
  final Set<int> memberDisplayIndices;

  /// Source-space centroid of the members (lies on [plane]).
  final vm.Vector3 centroid;

  /// Supported patch radius around [centroid] in the plane (max in-plane
  /// distance of a lock-time member; 0 for collinear).
  final double patchRadiusMeters;

  /// RMS & max distance of the lock-time members to the fitted plane (metres).
  final double planeRmsMeters;
  final double planeMaxResidualMeters;
  final double inlierRatio;
  final int coverageCells;
  final int inlierCount;
  final int inputCount;
  final double p95ResidualMeters;

  /// Production lock grade (null only for the legacy all-points PCA path).
  final PlaneFitQuality? quality;

  /// Half-width of the accepted inlier band for [quality] (metres).
  final double qualityThresholdMeters;

  /// v0.53: seed-connected planar region (membership + refit stats). Null for
  /// legacy ungraded constraints and for an initial fit not yet region-grown.
  final SurfacePlanarRegion? region;

  /// Persistent, user-facing fit summary shown in the measurement HUD.
  String? get qualityNote {
    final q = quality;
    if (q == null) return null;
    final bandCm = qualityThresholdMeters * 100;
    final bandText = bandCm == bandCm.roundToDouble()
        ? bandCm.toStringAsFixed(0)
        : bandCm.toStringAsFixed(1);
    final ratio = (inlierRatio * 100).toStringAsFixed(0);
    final rmsCm = (planeRmsMeters * 100).toStringAsFixed(1);
    final base =
        '拟合质量：${q.label}（${bandText}cm内 $ratio%，'
        'RMS $rmsCm cm，$inlierCount/$inputCount点）';
    final r = region;
    if (r == null) return base;
    final regionRms = (r.rmsMeters * 100).toStringAsFixed(1);
    return '$base；连续区域 ${r.memberCount}点/${r.cellCount}格'
        '（RMS $regionRms cm）';
  }

  /// Intersects [ray] with the original locked plane. A hit is accepted only
  /// when it lies in front of the camera and within the locked patch
  /// (patchRadius × [patchRadiusFactor] + [patchMarginMeters]).
  SurfaceRayHitResult intersectRay(
    CameraRay ray, {
    double patchRadiusFactor = 1.15,
    double patchMarginMeters = 0.02,
  }) {
    final origin = ray.originSource;
    final dir = ray.directionSource;
    final n = plane.normal;
    final denom = n.dot(dir);
    if (denom.abs() < 1e-9) {
      return const SurfaceRayHitResult.miss(SurfaceRayMiss.parallel);
    }
    final t = (centroid - origin).dot(n) / denom;
    if (!t.isFinite || t <= 1e-6) {
      return const SurfaceRayHitResult.miss(SurfaceRayMiss.behindCamera);
    }
    final pos = origin + dir * t;
    final d = (pos - centroid).length;
    final limit = patchRadiusMeters * patchRadiusFactor + patchMarginMeters;
    if (d > limit) {
      return const SurfaceRayHitResult.miss(SurfaceRayMiss.outsidePatch);
    }
    return SurfaceRayHitResult.hit(
      SurfaceLockHit(
        position: vm.Vector3.copy(pos),
        t: t,
        distanceFromCentroidMeters: d,
      ),
    );
  }

  /// Median nearest-neighbour distance between lock-time members (source
  /// metres), used to choose an adaptive local support radius / density score.
  /// Computed once per constraint; 0.01 m fallback for <2 members.
  late final double memberSpacingMeters = _medianNearestNeighbour(members);

  /// Stable lock identity derived from world geometry (centroid + plane normal
  /// + patch radius) — NOT a dynamic candidate-list id/index and not the screen
  /// position. Used by SurfaceSnapState.lockedSurfaceId / switch identity so a
  /// locked object survives candidate-group regeneration and id reuse.
  String get identityKey {
    int r(double v, int scale) => (v * scale).round();
    return 'lock-${r(centroid.x, 100)}_${r(centroid.y, 100)}_${r(centroid.z, 100)}'
        '_${r(plane.normal.x, 100)}_${r(plane.normal.y, 100)}_${r(plane.normal.z, 100)}'
        '_${r(patchRadiusMeters, 1000)}';
  }

  /// Nearest member (source distance) to [position]; used as the result anchor.
  int nearestMemberIndex(vm.Vector3 position) {
    var best = 0;
    var bestD2 = double.infinity;
    for (var i = 0; i < members.length; i++) {
      final d2 = (members[i] - position).length2;
      if (d2 < bestD2) {
        bestD2 = d2;
        best = i;
      }
    }
    return best;
  }

  static bool _finite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  /// Jacobi eigen decomposition for a symmetric 3×3 matrix; returns the
  /// eigenvector of the smallest eigenvalue (the plane normal), or null.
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
      // Largest off-diagonal element.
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
      final c = math.cos(phi), s = math.sin(phi);
      // Rotate A' = Jᵀ A J.
      for (var k = 0; k < 3; k++) {
        if (k == p || k == q) continue;
        final akp = a[k][p], akq = a[k][q];
        final np = c * akp - s * akq;
        final nq = s * akp + c * akq;
        a[k][p] = np;
        a[p][k] = np;
        a[k][q] = nq;
        a[q][k] = nq;
      }
      final newPP = c * c * app - 2 * s * c * apq + s * s * aqq;
      final newQQ = s * s * app + 2 * s * c * apq + c * c * aqq;
      a[p][p] = newPP;
      a[q][q] = newQQ;
      a[p][q] = 0;
      a[q][p] = 0;
      // V' = V J.
      for (var k = 0; k < 3; k++) {
        final vkp = v[k][p], vkq = v[k][q];
        v[k][p] = c * vkp - s * vkq;
        v[k][q] = s * vkp + c * vkq;
      }
    }
    var idx = 0;
    if (a[1][1] < a[idx][idx]) idx = 1;
    if (a[2][2] < a[idx][idx]) idx = 2;
    final n = vm.Vector3(v[0][idx], v[1][idx], v[2][idx]);
    if (!_finite(n) || n.length2 < 1e-24) return null;
    return n;
  }
}

double _medianNearestNeighbour(List<vm.Vector3> pts) {
  if (pts.length < 2) return 0.01;
  final nn = <double>[];
  for (var i = 0; i < pts.length; i++) {
    var best = double.infinity;
    for (var j = 0; j < pts.length; j++) {
      if (i == j) continue;
      final d2 = (pts[i] - pts[j]).length2;
      if (d2 < best) best = d2;
    }
    if (best.isFinite && best >= 0) nn.add(math.sqrt(best));
  }
  if (nn.isEmpty) return 0.01;
  nn.sort();
  final d = nn[nn.length ~/ 2];
  return d.isFinite && d > 1e-6 ? d : 0.01;
}
