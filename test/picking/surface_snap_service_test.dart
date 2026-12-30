import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

final CameraDepthAxis _axis = CameraDepthAxis(
  originSource: vm.Vector3.zero(),
  forwardSource: vm.Vector3(0, 0, 1),
);

CameraRay _ray({vm.Vector3? origin, vm.Vector3? target}) {
  final o = origin ?? vm.Vector3.zero();
  final t = target ?? vm.Vector3(0, 0, 2);
  return CameraRay(originSource: o, directionSource: t - o);
}

List<ViewerPickCandidate> _patch({
  required double z0,
  int nx = 5,
  int ny = 5,
  double spacing = 0.06,
  int startIndex = 0,
}) {
  final out = <ViewerPickCandidate>[];
  var idx = startIndex;
  for (var iy = 0; iy < ny; iy++) {
    for (var ix = 0; ix < nx; ix++) {
      final x = (ix - (nx - 1) / 2) * spacing;
      final y = (iy - (ny - 1) / 2) * spacing;
      out.add(
        rawCandidate(
          displayIndex: idx++,
          source: vm.Vector3(x, y, z0),
          screenDistance: x.abs() + y.abs(),
          depth: 0.5,
        ),
      );
    }
  }
  return out;
}

List<ViewerPickCandidate> _roughBack(int startIndex) {
  final out = <ViewerPickCandidate>[];
  var idx = startIndex;
  var k = 0;
  for (var iy = 0; iy < 4; iy++) {
    for (var ix = 0; ix < 4; ix++) {
      final x = (ix - 1) * 0.1;
      final y = (iy - 1) * 0.1;
      // Two z layers 16 cm apart, 8/16 points each (50/50): no band up to
      // 8 cm can reach the 55% purity gate, so every quality tier rejects it.
      final z = 2.4 + ((k++ % 2 == 0) ? 0.08 : -0.08);
      out.add(
        rawCandidate(
          displayIndex: idx++,
          source: vm.Vector3(x, y, z),
          screenDistance: x.abs() + y.abs(),
          depth: 0.5,
        ),
      );
    }
  }
  return out;
}

/// A vertical wall (z=2) touching a horizontal floor (y=-0.1). The two
/// surfaces are spatially adjacent at the corner, so plain depth+spatial
/// clustering merges them; measurement grouping must split them into two
/// switchable plane options.
List<ViewerPickCandidate> _cornerPlanes() {
  final out = <ViewerPickCandidate>[];
  var idx = 0;
  ViewerPickCandidate make(double x, double y, double z) => rawCandidate(
    displayIndex: idx++,
    source: vm.Vector3(x, y, z),
    screenDistance: vm.Vector3(x, y + 0.1, z - 2.0).length,
    depth: 0.5,
  );
  for (var iy = 0; iy < 7; iy++) {
    for (var ix = 0; ix < 15; ix++) {
      out.add(make((ix - 7) * 0.06, (iy - 3) * 0.06 + 0.12, 2.0));
    }
  }
  for (var iz = 0; iz < 15; iz++) {
    for (var ix = 0; ix < 15; ix++) {
      out.add(make((ix - 7) * 0.06, -0.1, 1.6 + iz * 0.06));
    }
  }
  return out;
}

SurfaceCandidate _fixtureGroup(
  String id,
  List<ViewerPickCandidate> members, {
  required double depth,
  double quality = 0.9,
}) => SurfaceCandidate(
  id: id,
  rawCandidates: members,
  representativeDepthMeters: depth,
  geometricQuality: SurfaceQuality(
    score: quality,
    rmsSpreadMeters: 0.06,
    maxSpreadMeters: 0.15,
    depthThicknessMeters: 0.02,
  ),
  confidence: quality,
);

SurfaceGroupingResult _fixtureResult(List<SurfaceCandidate> groups) =>
    SurfaceGroupingResult(
      groups: groups,
      layers: const <DepthLayer>[],
      stats: SurfaceGroupingStats(
        inputCandidateCount: 34,
        validCandidateCount: 34,
        analyzedCandidateCount: 34,
        invalidCandidateCount: 0,
        cappedCandidateCount: 0,
        layerCount: 2,
        groupCount: groups.length,
        spacingEstimateMeters: 0.1,
        noiseEstimateMeters: 0,
        depthGapThresholdMeters: 0.2,
        clusterRadiusMeters: 0.3,
        medianDepthMeters: 2.2,
        neighborDistanceChecks: 0,
        elapsedMicroseconds: 0,
      ),
    );

void main() {
  group('SurfaceLockConstraint — world-space geometry', () {
    test(
      'fits a source plane, computes rms/patch, identity, ray intersections',
      () {
        final group = _fixtureGroup('g', _patch(z0: 2.0), depth: 2.0);
        final c = SurfaceLockConstraint.tryFromSurface(group);
        expect(c, isNotNull);
        expect(c!.plane.normal.z.abs(), closeTo(1.0, 1e-9));
        expect(c.plane.normal.x.abs(), lessThan(1e-9));
        expect(c.planeRmsMeters, lessThan(1e-9));
        expect(c.centroid.x, closeTo(0, 1e-9));
        expect(c.centroid.z, closeTo(2.0, 1e-9));
        expect(c.members, hasLength(25));
        expect(c.memberDisplayIndices, hasLength(25));
        expect(c.patchRadiusMeters, greaterThan(0.1));
        expect(c.identityKey, startsWith('lock-'));
        // Stable geometry-derived identity; same geometry → same key.
        final c2 = SurfaceLockConstraint.tryFromSurface(group)!;
        expect(c2.identityKey, c.identityKey);

        final hit = c.intersectRay(_ray()).hit;
        expect(hit, isNotNull);
        expect(hit!.position.x, closeTo(0, 1e-9));
        expect(hit.position.y, closeTo(0, 1e-9));
        expect(hit.position.z, closeTo(2.0, 1e-9));

        final moved = c
            .intersectRay(_ray(target: vm.Vector3(0.06, 0.03, 2.0)))
            .hit;
        expect(moved, isNotNull);
        expect(moved!.position.x, closeTo(0.06, 1e-9));
        expect(moved.position.y, closeTo(0.03, 1e-9));
        expect(moved.position.z, closeTo(2.0, 1e-9));

        expect(
          c.intersectRay(_ray(target: vm.Vector3(0.8, 0, 2.0))).miss,
          SurfaceRayMiss.outsidePatch,
        );
        expect(
          c
              .intersectRay(
                CameraRay(
                  originSource: vm.Vector3.zero(),
                  directionSource: vm.Vector3(1, 0, 0),
                ),
              )
              .miss,
          SurfaceRayMiss.parallel,
        );
        expect(
          c
              .intersectRay(
                CameraRay(
                  originSource: vm.Vector3.zero(),
                  directionSource: vm.Vector3(0, 0, -1),
                ),
              )
              .miss,
          SurfaceRayMiss.behindCamera,
        );
      },
    );

    test('rough / insufficient members do not form a usable lock plane', () {
      final rough = _fixtureGroup('rough', _roughBack(0), depth: 2.4);
      final c = SurfaceLockConstraint.tryFromSurface(rough);
      expect(c, isNotNull);
      expect(c!.planeRmsMeters, greaterThan(0.04));
      expect(
        SurfaceLockConstraint.tryFromSurface(
          _fixtureGroup(
            'two',
            _patch(z0: 2.0, nx: 2, ny: 1, spacing: 0.1),
            depth: 2.0,
          ),
        ),
        isNull,
      );
    });
  });

  group('SurfaceSnapService — lock state machine', () {
    late SurfaceSnapService svc;
    late List<ViewerPickCandidate> front;
    late List<ViewerPickCandidate> back;

    setUp(() {
      svc = SurfaceSnapService();
      front = _patch(z0: 2.0, startIndex: 0);
      back = _patch(z0: 2.4, startIndex: 100);
    });

    SurfaceSnapState update([List<ViewerPickCandidate>? pts, CameraRay? ray]) =>
        svc.updateFromCandidates(
          pts ?? <ViewerPickCandidate>[...front, ...back],
          camera: _axis,
          ray: ray ?? _ray(),
        );

    test(
      'AUTO auto-picks front; lock front → LOCKED stores plane; crosshair ray move recalculates on locked plane',
      () {
        var st = update();
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(st.isLocked, isFalse);
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.surfacePoint);
        final autoIds = st.autoRecommendedSurfaceId;

        final out = svc.lockSurface();
        expect(out.success, isTrue);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.isLocked, isTrue);
        expect(st.lockedSurfaceId, startsWith('lock-'));
        final lockId = st.lockedSurfaceId;
        expect(st.lockedSurfaceLabel, '表面 1/2');
        expect(st.lockedConstraint, isNotNull);
        expect(st.lockedConstraint!.planeRmsMeters, lessThan(1e-6));
        final region = st.lockedConstraint!.region;
        expect(region, isNotNull);
        expect(region!.memberCount, 25);
        expect(region.cellCount, greaterThan(0));
        expect(st.lockedConstraint!.qualityNote, contains('连续区域 25点/'));
        expect(
          region.containsDisplayIndex(
            st.snapResult!.anchorRawCandidate!.displayIndex,
          ),
          isTrue,
        );
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.rawPoint);
        expect(st.snapResult!.model, isNull);
        expect(st.snapResult!.snapType, GeometricSnapType.planeMemberSnap);
        expect(st.snapResult!.surfaceId, lockId);
        expect(st.snapResult!.fittingError, lessThan(1e-6));
        expect(st.snapResult!.supportPointCount, 1);
        expect(st.snapResult!.position.x, closeTo(0, 1e-9));
        expect(st.snapResult!.position.y, closeTo(0, 1e-9));
        expect(st.snapResult!.confidence, inInclusiveRange(0.0, 1.0));
        expect(st.snapResult!.position.z, closeTo(2.0, 1e-9));
        expect(st.autoRecommendedSurfaceId, autoIds);
        expect(st.isManualOverride, isFalse);

        // Crosshair moves: the new ray still snaps to an actual point of the
        // locked plane, not to a plane-projection or a new surface anchor.
        st = update(null, _ray(target: vm.Vector3(0.06, 0.03, 2.0)));
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceId, lockId);
        expect(st.preview, isNotNull);
        expect(st.snapResult!.position.x, closeTo(0.06, 1e-9));
        expect(st.snapResult!.position.y, closeTo(0.0, 1e-9));
        expect(st.snapResult!.position.z, closeTo(2.0, 1e-9));
        expect(st.lockedSurfaceLabel, '表面 1/2');
      },
    );

    test(
      'touching wall and floor become two switchable surfaces; locking uses the manually selected plane',
      () {
        final pts = _cornerPlanes();
        final svc = SurfaceSnapService();
        final ray = _ray(target: vm.Vector3(0, -0.1, 2));
        var st = svc.updateFromCandidates(pts, camera: _axis, ray: ray);
        expect(st.options, hasLength(2));
        expect(st.canSwitch, isTrue);
        final autoId = st.autoRecommendedSurfaceId;
        expect(st.activeIndex, anyOf(0, 1));

        // Switch away from the automatic recommendation and verify the lock
        // keeps that explicit plane rather than re-picking a random one.
        expect(svc.selectNextSurface(), isTrue);
        st = svc.state;
        expect(st.isManualOverride, isTrue);
        expect(st.activeSurfaceId, isNot(autoId));
        final selectedIndex = st.activeIndex;
        final selected = st.activeOption!;

        final locked = svc.lockSurface();
        expect(locked.success, isTrue, reason: locked.message);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceLabel, '表面 ${selectedIndex + 1}/2');
        final normal = st.lockedConstraint!.plane.normal;
        // One option is the wall (normal z) and the other is the floor
        // (normal y); explicit selection must lock the matching orientation.
        final selectedCentroid = selected.surface.centroid;
        if ((selectedCentroid.y + 0.1).abs() < 0.05) {
          expect(normal.y.abs(), greaterThan(0.99));
        } else {
          expect(normal.z.abs(), greaterThan(0.99));
        }
        expect(st.lockedConstraint!.region, isNotNull);
        expect(st.preview, isNotNull);
      },
    );

    test(
      'manual selection of the smaller plane is respected even when the local patch is dominated by its neighbour',
      () {
        final pts = _cornerPlanes();
        final svc = SurfaceSnapService();
        var st = svc.updateFromCandidates(
          pts,
          camera: _axis,
          ray: _ray(target: vm.Vector3(0, -0.1, 2)),
        );
        expect(st.options, hasLength(2));
        final wallOption = st.options.firstWhere(
          (o) => o.surface.centroid.y > 0.05,
        );
        var guard = 0;
        while (!(st.activeSurfaceId == wallOption.surface.id &&
                st.isManualOverride) &&
            guard++ < 4) {
          expect(svc.selectNextSurface(), isTrue);
          st = svc.state;
        }
        expect(st.activeSurfaceId, wallOption.surface.id);
        expect(st.isManualOverride, isTrue);
        expect(st.activeOption!.surface.memberCount, 90);

        final locked = svc.lockSurface();
        expect(locked.success, isTrue, reason: locked.message);
        final normal = svc.state.lockedConstraint!.plane.normal;
        expect(normal.z.abs(), greaterThan(0.99));
        expect(normal.y.abs(), lessThan(0.05));
      },
    );

    test(
      'camera move: new ray origin/direction intersects original locked plane; lock survives',
      () {
        update();
        expect(svc.lockSurface().success, isTrue);
        final id = svc.state.lockedSurfaceId;
        final origin = vm.Vector3(0.2, 0.1, 0.0);
        final target = vm.Vector3(0.03, 0.02, 2.0);
        final st = update(null, _ray(origin: origin, target: target));
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceId, id);
        expect(st.isLocked, isTrue);
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.rawPoint);
        expect(st.snapResult!.snapType, GeometricSnapType.planeMemberSnap);
        expect(st.snapResult!.position.x, inInclusiveRange(-0.12, 0.12));
        expect(st.snapResult!.position.y, inInclusiveRange(-0.12, 0.12));
        expect(st.snapResult!.position.z, closeTo(2.0, 1e-9));
        // The picked position is the anchor itself, a real locked member.
        expect(st.snapResult!.position, st.preview!.anchor.sourcePosition);
        expect(st.snapResult!.residualMeters, isNull);
      },
    );

    test(
      'new closer candidates appear after lock → no auto jump; locked plane result preserved',
      () {
        update();
        expect(svc.lockSurface().success, isTrue);
        final id = svc.state.lockedSurfaceId;
        final oldFront = svc.state.preview!.surface;
        expect(oldFront.centroid.z, closeTo(2.0, 0.02));

        final newFront = _patch(z0: 1.5, startIndex: 500);
        final st = update(<ViewerPickCandidate>[
          ...newFront,
          ...front,
          ...back,
        ]);
        expect(st.mode, SurfaceSnapMode.locked);
        expect(
          st.lockedSurfaceId,
          id,
          reason: 'stable world-identity lock key',
        );
        expect(st.isLocked, isTrue);
        // AUTO may now prefer the new closer plane, but LOCKED must not jump.
        expect(st.autoRecommendedSurfaceId, isNot(svc.state.lockedSurfaceId));
        expect(st.snapResult!.position.z, closeTo(2.0, 1e-9));
        expect(st.preview!.surface.centroid.z, closeTo(2.0, 0.02));
        // Label refreshed by member overlap: old front is now option #2 of 3.
        expect(st.lockedSurfaceLabel, '表面 2/3');
        expect(st.switchableTargetCount, 2);
        expect(st.options, hasLength(3));
        expect(st.options[0].surface.centroid.z, closeTo(1.5, 0.02));
        expect(st.options[1].surface.centroid.z, closeTo(2.0, 0.02));
        expect(st.options[2].surface.centroid.z, closeTo(2.4, 0.02));
      },
    );

    test(
      'active switch LOCKED → SWITCH → LOCKED(new back surface); labels/preview change; auto stays independent',
      () {
        update();
        expect(svc.lockSurface().success, isTrue);
        final oldId = svc.state.lockedSurfaceId;
        final autoId = svc.state.autoRecommendedSurfaceId;

        expect(svc.selectNextSurface(), isTrue);
        final st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceId, isNot(oldId));
        expect(st.lockedSurfaceId, startsWith('lock-'));
        expect(st.lockedSurfaceLabel, '表面 2/2');
        expect(st.lockedConstraint!.centroid.z, closeTo(2.4, 1e-6));
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.rawPoint);
        expect(st.snapResult!.snapType, GeometricSnapType.planeMemberSnap);
        expect(st.snapResult!.position.z, closeTo(2.4, 1e-9));
        expect(st.preview!.surface.centroid.z, closeTo(2.4, 0.02));
        expect(st.preview!.surface.id, 'surface-l2-g1');
        expect(st.autoRecommendedSurfaceId, autoId);
        expect(st.switchTargetSurfaceId, isNull);
        expect(st.preview, isNotNull);

        // Previous returns to the original front plane constraint.
        expect(svc.selectPreviousSurface(), isTrue);
        expect(svc.state.mode, SurfaceSnapMode.locked);
        expect(svc.state.lockedSurfaceLabel, '表面 1/2');
        expect(svc.state.snapResult!.position.z, closeTo(2.0, 1e-9));
      },
    );

    test(
      'unlock returns to AUTO auto recommendation; manual target cleared',
      () {
        update();
        expect(svc.lockSurface().success, isTrue);
        expect(svc.unlockSurface(), isTrue);
        final st = svc.state;
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.isLocked, isFalse);
        expect(st.lockedConstraint, isNull);
        expect(st.lockedSurfaceId, isNull);
        expect(st.lockedSurfaceLabel, isNull);
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.surfacePoint);
        expect(st.snapResult!.position.z, closeTo(2.0, 0.02));
        expect(svc.unlockSurface(), isFalse);
      },
    );

    test(
      'AUTO manual target + lock: locks manual surface; unlock resets to auto recommendation',
      () {
        update();
        expect(svc.selectNextSurface(), isTrue); // AUTO manual back
        var st = svc.state;
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.manualSelectedSurfaceId, 'surface-l2-g1');
        expect(st.preview!.surface.centroid.z, closeTo(2.4, 0.02));
        expect(svc.lockSurface().success, isTrue);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceLabel, '表面 2/2');
        expect(st.lockedConstraint!.centroid.z, closeTo(2.4, 1e-6));
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.snapResult!.position.z, closeTo(2.4, 1e-9));
        expect(svc.unlockSurface(), isTrue);
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(st.preview!.surface.centroid.z, closeTo(2.0, 0.02));
      },
    );

    test(
      'locked preview unavailable (ray leaves patch) → still LOCKED, preview null + reason, no snapResult; unlock recovers',
      () {
        update();
        expect(svc.lockSurface().success, isTrue);
        final id = svc.state.lockedSurfaceId;
        final st = update(null, _ray(target: vm.Vector3(0.8, 0, 2.0)));
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.lockedSurfaceId, id);
        expect(st.preview, isNull);
        expect(st.snapResult, isNull);
        expect(st.hasReliablePreview, isFalse);
        expect(st.previewIssue, SurfacePreviewIssue.noPlanePointNearRay);
        expect(st.previewErrorMessage, isNotNull);
        // Confirm source is null; lock remains until unlocked.
        expect(st.isLocked, isTrue);
        expect(svc.unlockSurface(), isTrue);
        expect(svc.state.mode, SurfaceSnapMode.auto);
        expect(svc.state.preview, isNotNull);
      },
    );

    test('single surface: lock works, no switch state; next/prev no-op', () {
      update(front);
      expect(svc.state.validSurfaceCount, 1);
      expect(svc.state.canSwitch, isFalse);
      expect(svc.lockSurface().success, isTrue);
      final st = svc.state;
      expect(st.mode, SurfaceSnapMode.locked);
      expect(st.lockedSurfaceLabel, '表面 1/1');
      expect(st.lockedSurfaceId, startsWith('lock-'));
      expect(st.canSwitch, isFalse);
      expect(st.switchableTargetCount, 0);
      expect(svc.selectNextSurface(), isFalse);
      expect(svc.selectPreviousSurface(), isFalse);
      expect(svc.state.mode, SurfaceSnapMode.locked);
      expect(svc.state.lockedSurfaceLabel, '表面 1/1');
      expect(svc.unlockSurface(), isTrue);
      expect(svc.state.mode, SurfaceSnapMode.auto);
    });

    test(
      'SWITCH failure: rough target → mode switching, preview/snapResult null (no old coords), reason; unlock → AUTO',
      () {
        final f = _fixtureGroup('surface-l1-g1', front, depth: 2.0);
        final r = _fixtureGroup('surface-l2-g1', _roughBack(100), depth: 2.4);
        final fixtures = _fixtureResult(<SurfaceCandidate>[f, r]);
        final svc2 = SurfaceSnapService();
        var st = svc2.updateFromGrouping(fixtures, ray: _ray());
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(st.options, hasLength(2));
        expect(svc2.lockSurface().success, isTrue);
        final oldId = svc2.state.lockedSurfaceId;
        expect(svc2.state.snapResult, isNotNull);

        expect(svc2.selectNextSurface(), isFalse);
        st = svc2.state;
        expect(st.mode, SurfaceSnapMode.switching);
        expect(st.isLocked, isFalse);
        expect(st.isSwitching, isTrue);
        // Old lock is gone; no preview/snap coordinates → cannot confirm old data.
        expect(st.lockedConstraint, isNull);
        expect(st.lockedSurfaceId, isNull);
        expect(st.preview, isNull);
        expect(st.snapResult, isNull);
        expect(st.anchorRawCandidate, isNull);
        expect(st.previewIssue, SurfacePreviewIssue.switchTargetNotPlanar);
        expect(st.previewErrorMessage, isNotNull);
        expect(st.switchTargetSurfaceId, 'surface-l2-g1');
        expect(st.switchTargetLabel, '表面 2/2');
        expect(st.lockedSurfaceId, isNot(oldId));
        expect(svc2.lastActionMessage, isNotNull);

        // Unlock from failed SWITCH → AUTO front.
        expect(svc2.unlockSurface(), isTrue);
        st = svc2.state;
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.surfacePoint);
        expect(st.preview!.surface.centroid.z, closeTo(2.0, 0.02));
      },
    );

    test(
      'invalidateLock (surface invalid / data reload) → AUTO + reason; reset clears everything',
      () {
        update();
        expect(svc.lockSurface().success, isTrue);
        expect(svc.invalidateLock(reason: '点云已重新加载'), isTrue);
        var st = svc.state;
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.lockedConstraint, isNull);
        expect(st.lockedSurfaceId, isNull);
        expect(svc.lastActionMessage, '点云已重新加载');
        expect(st.preview, isNotNull);
        expect(st.snapResult!.kind, GeometricPickKind.surfacePoint);

        expect(svc.lockSurface().success, isTrue);
        svc.reset();
        st = svc.state;
        expect(st.mode, SurfaceSnapMode.auto);
        expect(st.isEmpty, isTrue);
        expect(st.lockedSurfaceId, isNull);
        expect(st.preview, isNull);
        expect(svc.lastActionMessage, isNull);
      },
    );

    test(
      'plane selection succeeds even when the ray misses the plane; only the preview is unavailable',
      () {
        // Aim far outside the front plane. AUTO still has a reliable surface
        // candidate; locking is the plane-selection step and must not depend on
        // the current ray hitting it (v0.52 flow).
        final auto = update(null, _ray(target: vm.Vector3(0.8, 0, 2.0)));
        expect(auto.mode, SurfaceSnapMode.auto);
        expect(auto.hasReliableSurface, isTrue);
        final out = svc.lockSurface();
        expect(out.success, isTrue);
        final st = svc.state;
        expect(st.mode, SurfaceSnapMode.locked);
        expect(st.isLocked, isTrue);
        expect(st.lockedConstraint, isNotNull);
        expect(st.lockedConstraint!.quality, isNotNull);
        expect(st.preview, isNull);
        expect(st.previewIssue, SurfacePreviewIssue.noPlanePointNearRay);
        expect(st.isRawFallback, isFalse);
        expect(svc.unlockSurface(), isTrue);
      },
    );
  });
}
