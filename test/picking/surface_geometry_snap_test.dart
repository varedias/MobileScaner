import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

const SurfaceGeometrySnapConfig _cfg = SurfaceGeometrySnapConfig();

final CameraDepthAxis _axis = CameraDepthAxis(
  originSource: vm.Vector3.zero(),
  forwardSource: vm.Vector3(0, 0, 1),
);

(vm.Vector3, vm.Vector3) _basis(vm.Vector3 n) {
  final ref = n.x.abs() < 0.8 ? vm.Vector3(1, 0, 0) : vm.Vector3(0, 1, 0);
  final u = ref.cross(n)..normalize();
  final v = n.cross(u)..normalize();
  return (u, v);
}

/// Points on a plane (center [c], unit [normal]) with spacing, optional
/// deterministic Gaussian noise along the normal.
List<ViewerPickCandidate> _plane({
  required vm.Vector3 center,
  required vm.Vector3 normal,
  required double spacing,
  int nx = 7,
  int ny = 7,
  double noiseSigma = 0,
  int seed = 7,
  int startIndex = 0,
}) {
  final n = normal.normalized();
  final (u, v) = _basis(n);
  final rnd = math.Random(seed);
  double gauss() {
    final u1 = math.max(1e-12, rnd.nextDouble());
    final u2 = rnd.nextDouble();
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }

  final out = <ViewerPickCandidate>[];
  var idx = startIndex;
  for (var iy = 0; iy < ny; iy++) {
    for (var ix = 0; ix < nx; ix++) {
      final x = (ix - (nx - 1) / 2) * spacing;
      final y = (iy - (ny - 1) / 2) * spacing;
      final p =
          center +
          u * x +
          v * y +
          n * (noiseSigma == 0 ? 0 : gauss() * noiseSigma);
      out.add(
        rawCandidate(
          displayIndex: idx++,
          source: p,
          screenDistance: x.abs() + y.abs(),
          depth: 0.5,
        ),
      );
    }
  }
  return out;
}

SurfaceCandidate _surface(
  List<ViewerPickCandidate> pts, {
  String id = 'synth',
}) => SurfaceCandidate(
  id: id,
  rawCandidates: pts,
  representativeDepthMeters: 3.0,
  geometricQuality: SurfaceQuality(
    score: 0.9,
    rmsSpreadMeters: 0.05,
    maxSpreadMeters: 0.15,
    depthThicknessMeters: 0.02,
  ),
  confidence: 0.9,
);

SurfaceLockConstraint _constraint(List<ViewerPickCandidate> pts) =>
    SurfaceLockConstraint.tryFromSurface(_surface(pts))!;

/// Ray aimed exactly at [target] on a plane with [normal]. [sinInc] is
/// |ray direction · normal| (1 = perpendicular view, 0.05 = near parallel).
CameraRay _rayAt(
  vm.Vector3 target,
  vm.Vector3 normal, {
  double sinInc = 1.0,
  double distance = 1.2,
}) {
  final n = normal.normalized();
  if (sinInc >= 0.999999) {
    return CameraRay(originSource: target + n * distance, directionSource: -n);
  }
  final (u, _) = _basis(n);
  final dir = (u * math.sqrt(1 - sinInc * sinInc) - n * sinInc).normalized();
  return CameraRay(originSource: target - dir * distance, directionSource: dir);
}

SurfaceGeometryAttempt _snap(
  List<ViewerPickCandidate> pts,
  vm.Vector3 target,
  vm.Vector3 normal, {
  double sinInc = 1.0,
}) {
  const snapper = SurfaceGeometrySnapper(config: _cfg);
  return snapper.snap(
    constraint: _constraint(pts),
    ray: _rayAt(target, normal, sinInc: sinInc),
  );
}

double _errMeters(vm.Vector3 a, vm.Vector3 b) => (a - b).length;

void main() {
  group('SurfaceGeometrySnapper — local plane fitting/snap quality', () {
    final normal = vm.Vector3(0, 0, 1);
    final center = vm.Vector3(0, 0, 3.0);

    test(
      'dense plane: geometry snap ~ground truth, high multi-factor confidence, fittingError/support recorded',
      () {
        final pts = _plane(
          center: center,
          normal: normal,
          spacing: 0.04,
          nx: 9,
          ny: 9,
        );
        final att = _snap(pts, center, normal);
        expect(att.failure, isNull);
        final snap = att.snap!;
        expect(_errMeters(snap.position, center), lessThan(1e-4));
        expect(snap.fittingError, lessThan(1e-6));
        expect(snap.supportPointCount, greaterThanOrEqualTo(40));
        expect(snap.normal.z.abs(), closeTo(1, 1e-9));
        expect(snap.center.z, closeTo(3.0, 1e-9));
        expect(snap.confidence, greaterThan(0.75));
        final f = snap.confidenceBreakdown;
        expect(f.support, greaterThan(0.5));
        expect(f.residual, greaterThan(0.95));
        expect(f.distribution, greaterThan(0.5));
        expect(f.density, greaterThan(0.5));
        expect(f.boundary, greaterThan(0.5));
        expect(f.incidence, greaterThan(0.95));
        expect(f.proximity, greaterThan(0.5));
        expect(f.total, snap.confidence);
        expect(snap.hullAreaMeters2, greaterThan(0.02));
        expect(snap.rayPlaneSin, closeTo(1.0, 1e-6));
      },
    );

    test(
      'sparse plane (4 points): geometry succeeds with lower confidence than dense',
      () {
        final sparse = <ViewerPickCandidate>[
          for (final x in <double>[-0.15, 0.15])
            for (final y in <double>[-0.15, 0.15])
              rawCandidate(
                displayIndex: x > 0 ? (y > 0 ? 3 : 2) : (y > 0 ? 1 : 0),
                source: vm.Vector3(x, y, 3.0),
                screenDistance: x.abs() + y.abs(),
                depth: 0.5,
              ),
        ];
        final densePts = _plane(
          center: center,
          normal: normal,
          spacing: 0.04,
          nx: 9,
          ny: 9,
        );
        final sparseSnap = _snap(sparse, center, normal).snap!;
        final denseSnap = _snap(densePts, center, normal).snap!;
        expect(_errMeters(sparseSnap.position, center), lessThan(1e-4));
        expect(sparseSnap.supportPointCount, 4);
        expect(sparseSnap.confidence, lessThan(denseSnap.confidence));
        expect(sparseSnap.confidence, greaterThan(0.2));
        expect(sparseSnap.confidenceBreakdown.support, lessThan(0.2));
        expect(sparseSnap.confidenceBreakdown.density, lessThan(0.1));
        expect(sparseSnap.confidenceBreakdown.distribution, greaterThan(0.5));
      },
    );

    test(
      'tilted plane + oblique views: accurate; confidence drops with shallow incidence; near-parallel rejected',
      () {
        final tilt = vm.Vector3(0, -0.5, math.sqrt(3) / 2).normalized();
        final pts = _plane(center: center, normal: tilt, spacing: 0.05);
        final frontal = _snap(pts, center, tilt);
        expect(frontal.failure, isNull);
        expect(_errMeters(frontal.snap!.position, center), lessThan(1e-4));
        expect(frontal.snap!.normal.y.abs(), closeTo(0.5, 1e-4));
        expect(frontal.snap!.rayPlaneSin, closeTo(1.0, 1e-4));

        final oblique = _snap(pts, center, tilt, sinInc: 0.5);
        expect(oblique.failure, isNull);
        expect(_errMeters(oblique.snap!.position, center), lessThan(1e-4));
        expect(oblique.snap!.rayPlaneSin, closeTo(0.5, 1e-4));
        expect(oblique.snap!.confidence, lessThan(frontal.snap!.confidence));

        final shallow = _snap(pts, center, tilt, sinInc: 0.25);
        expect(shallow.failure, isNull);
        expect(_errMeters(shallow.snap!.position, center), lessThan(1e-4));
        expect(shallow.snap!.confidence, lessThan(oblique.snap!.confidence));

        // sin=0.05 → below minRayPlaneSin=0.18: rejected, no intersection used.
        final nearParallel = _snap(pts, center, tilt, sinInc: 0.05);
        expect(nearParallel.failure, SurfaceGeometryFailure.nearParallelRay);
        expect(nearParallel.snap, isNull);
      },
    );

    test(
      'noisy planes: residual gate + confidence reflects error; σ=.01/.02 pass, clean has higher confidence',
      () {
        final clean = _snap(
          _plane(center: center, normal: normal, spacing: 0.05),
          center,
          normal,
        ).snap!;
        final n01 = _snap(
          _plane(
            center: center,
            normal: normal,
            spacing: 0.05,
            noiseSigma: 0.01,
            seed: 11,
          ),
          center,
          normal,
        );
        final n02 = _snap(
          _plane(
            center: center,
            normal: normal,
            spacing: 0.05,
            noiseSigma: 0.02,
            seed: 12,
          ),
          center,
          normal,
        );
        expect(
          n01.failure,
          isNull,
          reason: 'noise σ=.01 within local residual gate',
        );
        expect(
          n02.failure,
          isNull,
          reason: 'noise σ=.02 within local residual gate',
        );
        expect(n01.snap!.fittingError, greaterThan(0.004));
        expect(n02.snap!.fittingError, greaterThan(n01.snap!.fittingError));
        expect(n01.snap!.confidence, lessThan(clean.confidence));
        expect(n02.snap!.confidence, lessThan(n01.snap!.confidence));
        expect(
          n02.snap!.confidenceBreakdown.residual,
          lessThan(clean.confidenceBreakdown.residual),
        );
        // Snapped position still near truth (plane fit averages noise; test not a
        // fixed-mm promise — accuracy study reports distributions).
        expect(_errMeters(n01.snap!.position, center), lessThan(0.02));
        expect(_errMeters(n02.snap!.position, center), lessThan(0.04));
      },
    );

    test('degenerate / insufficient local point sets rejected', () {
      // Two parallel lines (full set spans a valid plane z=3, but local support
      // around the centre is a single collinear line → degenerate).
      final lines = <ViewerPickCandidate>[];
      var idx = 0;
      for (final y in <double>[0.0, 0.5]) {
        for (var i = -6; i <= 6; i++) {
          lines.add(
            rawCandidate(
              displayIndex: idx++,
              source: vm.Vector3(i * 0.05, y, 3.0),
              screenDistance: i.abs() * 0.05 + y,
              depth: 0.5,
            ),
          );
        }
      }
      final c = SurfaceLockConstraint.tryFromSurface(_surface(lines));
      expect(c, isNotNull);
      const snapper = SurfaceGeometrySnapper(config: _cfg);
      final deg = snapper.snap(constraint: c!, ray: _rayAt(center, normal));
      expect(deg.failure, SurfaceGeometryFailure.degenerateDistribution);
      expect(deg.snap, isNull);
      expect(deg.localSupportCount, greaterThanOrEqualTo(4));

      // 3 local points → below minSupportPoints=4.
      final three = <ViewerPickCandidate>[
        rawCandidate(
          displayIndex: 0,
          source: vm.Vector3(-0.1, -0.1, 3),
          screenDistance: 0.2,
          depth: 0.5,
        ),
        rawCandidate(
          displayIndex: 1,
          source: vm.Vector3(0.1, -0.1, 3),
          screenDistance: 0.2,
          depth: 0.5,
        ),
        rawCandidate(
          displayIndex: 2,
          source: vm.Vector3(0.0, 0.12, 3),
          screenDistance: 0.12,
          depth: 0.5,
        ),
      ];
      final c3 = SurfaceLockConstraint.tryFromSurface(_surface(three));
      if (c3 != null) {
        final att = snapper.snap(constraint: c3, ray: _rayAt(center, normal));
        expect(att.failure, SurfaceGeometryFailure.insufficientLocalSupport);
        expect(att.snap, isNull);
      }
    });

    test(
      'graded low lock: the wider band passes local geometry instead of raw fallback',
      () {
        final pts = <ViewerPickCandidate>[];
        var idx = 0;
        for (var iy = 0; iy < 10; iy++) {
          for (var ix = 0; ix < 10; ix++) {
            final flipped =
                (ix == 0 && iy == 1) ||
                (ix == 1 && iy == 0) ||
                (ix == 2 && iy == 1) ||
                (ix == 1 && iy == 2);
            final lower = ((ix + iy) % 2 == 0) || flipped;
            pts.add(
              rawCandidate(
                displayIndex: idx++,
                source: vm.Vector3(
                  lower ? 3.0 : 3.072,
                  (ix - 4.5) * 0.05,
                  (iy - 4.5) * 0.05,
                ),
                screenDistance: 0,
                depth: 0.5,
              ),
            );
          }
        }
        final outcome = SurfaceLockConstraint.tryFromSurfaceRobust(
          _surface(pts),
          candidates: pts,
          requiredPoint: vm.Vector3(3.0, 0, 0),
        );
        expect(outcome.success, isTrue, reason: outcome.message);
        final constraint = outcome.constraint!;
        expect(constraint.quality, PlaneFitQuality.low);
        expect(constraint.qualityThresholdMeters, 0.08);
        expect(constraint.inlierCount, 100);
        expect(constraint.inlierRatio, closeTo(1.0, 1e-9));
        expect(
          constraint.planeRmsMeters,
          closeTo(math.sqrt(0.46) * 0.072, 1e-3),
        );
        expect(constraint.qualityNote, contains('拟合质量：低'));
        expect(constraint.qualityNote, contains('8cm内 100%'));

        final att = const SurfaceGeometrySnapper().snap(
          constraint: constraint,
          ray: _rayAt(vm.Vector3(3.03, 0, 0), vm.Vector3(1, 0, 0)),
        );
        expect(att.success, isTrue, reason: att.detail);
        // Local RMS is ~3.6 cm: above the legacy 3.5 cm geometry gate, which
        // would have forced raw fallback, but inside the low-grade 8 cm band.
        expect(att.snap!.fittingError, greaterThan(0.035));
        expect(att.snap!.fittingError, lessThan(0.08));
      },
    );
  });

  group('SurfaceSnapService — geometry snap + raw fallback + explicit failure', () {
    test(
      'dense lock: plane-member snap gives an actual point with surfaceId/confidence/plane residual; surfaceId stable',
      () {
        final pts = _plane(
          center: vm.Vector3(0, 0, 3),
          normal: vm.Vector3(0, 0, 1),
          spacing: 0.05,
        );
        final svc = SurfaceSnapService();
        var st = svc.updateFromCandidates(
          pts,
          camera: _axis,
          ray: _rayAt(vm.Vector3(0, 0, 3), vm.Vector3(0, 0, 1)),
        );
        expect(st.autoRecommendedSurfaceId, isNotNull);
        expect(svc.lockSurface().success, isTrue);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.isRawFallback, isFalse);
        expect(st.snapNotice, isNull);
        final r = st.snapResult!;
        expect(r.kind, GeometricPickKind.rawPoint);
        expect(r.snapType, GeometricSnapType.planeMemberSnap);
        expect(r.surfaceId, st.lockedSurfaceId);
        expect(r.surfaceId, startsWith('lock-'));
        expect(r.position, isNotNull);
        expect(_errMeters(r.position, vm.Vector3(0, 0, 3)), lessThan(1e-4));
        expect(r.confidence, inInclusiveRange(0.0, 1.0));
        expect(r.confidence, greaterThan(0.6));
        expect(r.fittingError, isNotNull);
        expect(r.fittingError!, lessThan(1e-5));
        expect(r.supportPointCount, 1);
        expect(r.model, isNull);
        expect(st.preview!.anchor.sourcePosition, isNotNull);
        // The picked position is the actual nearest plane member, not a
        // ray-plane intersection.
        expect(_errMeters(r.position, st.preview!.anchor.sourcePosition), 0);
        expect(r.residualMeters, isNull);
      },
    );

    test(
      'robust lock ignores a local bump and keeps the healthy plane (no raw fallback, no auto switch)',
      () {
        final cloud = <List<double>>[];
        for (var iy = 0; iy < 9; iy++) {
          for (var ix = 0; ix < 9; ix++) {
            var z = 3.0;
            if ((ix >= 3 && ix <= 5) && (iy >= 3 && iy <= 5)) {
              // 3×3 central bump: robust fitting keeps the outer 72 inliers and
              // excludes the bump instead of tilting/failing the whole lock.
              z += ((ix + iy) % 2 == 0) ? 0.08 : -0.08;
            }
            cloud.add(<double>[(ix - 4) * 0.1, (iy - 4) * 0.1, z]);
          }
        }
        final raws = <ViewerPickCandidate>[
          for (var i = 0; i < cloud.length; i++)
            rawCandidate(
              displayIndex: i,
              source: vm.Vector3(cloud[i][0], cloud[i][1], cloud[i][2]),
              screenDistance: 0,
              depth: 0.5,
            ),
        ];
        final svc = SurfaceSnapService();
        final ray = _rayAt(vm.Vector3(0, 0, 3), vm.Vector3(0, 0, 1));
        var st = svc.updateFromCandidates(raws, camera: _axis, ray: ray);
        expect(
          st.options,
          hasLength(1),
          reason: 'bump stays one surface group',
        );
        expect(st.hasReliableSurface, isTrue);
        final lock = svc.lockSurface();
        expect(lock.success, isTrue);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedConstraint!.planeRmsMeters, lessThan(1e-6));
        expect(st.lockedConstraint!.inlierCount, 72);
        expect(st.lockedConstraint!.inputCount, 81);
        expect(st.lockedConstraint!.inlierRatio, closeTo(72 / 81, 0.01));
        expect(st.lockedConstraint!.quality, PlaneFitQuality.high);
        expect(st.lockedConstraint!.qualityThresholdMeters, 0.03);
        expect(st.preview, isNotNull);
        expect(st.isRawFallback, isFalse);
        final r = st.snapResult!;
        expect(r.kind, GeometricPickKind.rawPoint);
        expect(r.snapType, GeometricSnapType.planeMemberSnap);
        expect(r.surfaceId, st.lockedSurfaceId);
        expect(r.anchorRawCandidate, isNotNull);
        // The healthy outer plane wins; the centre bump at ±0.08 is excluded.
        // The snapped position is the nearest real outer member, not a point
        // invented in the bumpy centre.
        expect(r.position.z, closeTo(3.0, 1e-6));
        expect(r.position.x.abs() + r.position.y.abs(), closeTo(0.2, 1e-9));
        expect(
          st.lockedConstraint!.members.any(
            (m) => _errMeters(m, r.position) < 1e-9,
          ),
          isTrue,
        );
        expect(r.fittingError, isNotNull);
        expect(r.fittingError!, lessThan(1e-5));
        expect(r.supportPointCount, 1);
        expect(r.confidence, inInclusiveRange(0.0, 1.0));
        expect(st.snapNotice, isNull);
        expect(st.previewIssue, isNull);
        expect(
          st.options,
          hasLength(1),
          reason: 'still locked on the same surface',
        );
      },
    );

    test(
      'near-edge ray snaps to the nearest plane member; far outside → no plane point near ray, stays LOCKED',
      () {
        final normal = vm.Vector3(0, 0, 1);
        final center = vm.Vector3(0, 0, 3);
        final pts = _plane(
          center: center,
          normal: normal,
          spacing: 0.1,
          nx: 9,
          ny: 9,
        );
        final svc = SurfaceSnapService();
        var st = svc.updateFromCandidates(
          pts,
          camera: _axis,
          ray: _rayAt(center, normal),
        );
        expect(svc.lockSurface().success, isTrue);
        final lockId = svc.state.lockedSurfaceId;
        final autoId = svc.state.autoRecommendedSurfaceId;

        // Slightly beyond the data corner: the selected plane still has a real
        // member near the ray, so snap to that member instead of inventing a
        // point on the plane.
        st = svc.updateFromCandidates(
          pts,
          camera: _axis,
          ray: _rayAt(vm.Vector3(0.47, 0.47, 3.0), normal),
        );
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.isRawFallback, isFalse);
        expect(st.snapNotice, isNull);
        expect(st.snapResult!.snapType, GeometricSnapType.planeMemberSnap);
        expect(st.snapResult!.kind, GeometricPickKind.rawPoint);
        expect(st.snapResult!.surfaceId, lockId);
        expect(
          _errMeters(st.snapResult!.position, vm.Vector3(0.4, 0.4, 3.0)),
          lessThan(1e-6),
        );
        expect(st.anchorRawCandidate!.sourcePosition, st.snapResult!.position);

        // Far outside the member cloud: no selected-plane point lies near the
        // ray; the lock persists but has no preview.
        st = svc.updateFromCandidates(
          pts,
          camera: _axis,
          ray: _rayAt(vm.Vector3(0.8, 0, 3.0), normal),
        );
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceId, lockId);
        expect(st.autoRecommendedSurfaceId, autoId);
        expect(st.preview, isNull);
        expect(st.snapResult, isNull);
        expect(st.anchorRawCandidate, isNull);
        expect(st.isRawFallback, isFalse);
        expect(st.previewIssue, SurfacePreviewIssue.noPlanePointNearRay);
        expect(st.previewErrorMessage, contains('没有选定平面上的点'));
        expect(
          st.isLocked,
          isTrue,
          reason: 'failure does not unlock or auto-switch',
        );
        expect(svc.unlockSurface(), isTrue);
        expect(svc.state.mode, SurfaceSnapMode.auto);
      },
    );

    test(
      'near-parallel ray still snaps to the nearest real point of the selected plane',
      () {
        final normal = vm.Vector3(0, 0, 1);
        final center = vm.Vector3(0, 0, 3);
        final pts = _plane(
          center: center,
          normal: normal,
          spacing: 0.1,
          nx: 7,
          ny: 7,
        );
        final ray = _rayAt(center, normal, sinInc: 0.05);
        final axis = CameraDepthAxis(
          originSource: ray.originSource,
          forwardSource: ray.directionSource,
        );
        final svc = SurfaceSnapService();
        var st = svc.updateFromCandidates(pts, camera: axis, ray: ray);
        expect(st.options, hasLength(1));
        final lock = svc.lockSurface();
        expect(lock.success, isTrue);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.isRawFallback, isFalse);
        expect(st.preview, isNotNull);
        final r = st.snapResult!;
        expect(r.snapType, GeometricSnapType.planeMemberSnap);
        expect(r.kind, GeometricPickKind.rawPoint);
        expect(r.fittingError, lessThan(1e-5));
        expect(r.supportPointCount, 1);
        expect(_errMeters(r.position, center), lessThan(1e-6));
        expect(st.snapNotice, isNull);
        expect(st.snapResult!.model, isNull);
        expect(st.previewIssue, isNull);
      },
    );
  });
}
