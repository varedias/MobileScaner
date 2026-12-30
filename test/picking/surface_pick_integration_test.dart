// v0.44 phase 6: unified pick service — raw fallback ownership, raw selection
// reconciliation, revision and state-consistency unit tests.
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

CameraRay _ray([vm.Vector3? target]) {
  final t = target ?? vm.Vector3(0, 0, 2);
  return CameraRay(originSource: vm.Vector3.zero(), directionSource: t);
}

ViewerPickCandidate _raw(int idx, vm.Vector3 source, {required double sd}) =>
    rawCandidate(
      displayIndex: idx,
      source: source,
      screenDistance: sd,
      depth: sd * 0.1,
    );

void main() {
  test(
    'raw fallback candidates come from the SAME pool, legacy ordering/cap 12, only in AUTO no-reliable mode',
    () {
      final svc = SurfaceSnapService();
      // Three tight 5-point clusters, far apart in 3D: each candidate group has
      // support 5 < minSupportPoints 6 → NO reliable surface; raw fallback only.
      // Mix inner (≤6px) and outer raw candidates for legacy ordering.
      final pool = <ViewerPickCandidate>[
        _raw(0, vm.Vector3(0.2, 0.0, 2.0), sd: 12), // cluster A, outer
        _raw(1, vm.Vector3(0.1, 0.0, 2.0), sd: 5), // inner
        _raw(2, vm.Vector3(-0.1, 0.0, 2.0), sd: 8),
        _raw(3, vm.Vector3(0.0, 0.0, 2.0), sd: 2), // inner, depth 0.2
        _raw(4, vm.Vector3(-0.2, 0.0, 2.0), sd: 24),
        for (var i = 0; i < 5; i++) // cluster B: depth ≈ 8
          _raw(5 + i, vm.Vector3(5.0 + i * 0.1, 0.0, 8.0), sd: 30.0 + i),
        for (var i = 0; i < 5; i++) // cluster C: depth ≈ 16
          _raw(10 + i, vm.Vector3(10.0 + i * 0.1, 0.0, 16.0), sd: 40.0 + i),
      ];
      var st = svc.updateFromCandidates(pool, camera: _axis, ray: _ray());
      expect(st.options, isEmpty);
      expect(st.hasReliableSurface, isFalse);
      expect(st.isRawFallbackMode, isTrue);
      expect(
        st.rawCandidates,
        hasLength(12),
        reason: 'legacy cap 12 from pool',
      );
      // Inner first (depth asc then screen distance): sd=2 (depth .2) before sd=5.
      expect(st.rawCandidates[0].displayIndex, 3);
      expect(st.rawCandidates[1].displayIndex, 1);
      // Outer by screen distance then depth: sd=8 then sd=12 then sd=24...
      expect(st.rawCandidates[2].displayIndex, 2);
      expect(st.rawCandidates[3].displayIndex, 0);
      expect(st.rawCandidates[4].displayIndex, 4);
      expect(st.selectedRawCandidate!.displayIndex, 3);
      expect(st.rawCandidateIndex, 0);
      expect(st.revision, greaterThan(0));
      final r0 = st.revision;

      // "换一个" via service; revision must advance.
      expect(svc.selectNextRawCandidate(), isTrue);
      st = svc.state;
      expect(st.rawCandidateIndex, 1);
      expect(st.selectedRawCandidate!.displayIndex, 1);
      expect(st.revision, greaterThan(r0));
      expect(svc.selectPreviousRawCandidate(), isTrue);
      expect(svc.state.rawCandidateIndex, 0);

      // Same-view refresh preserves the selected candidate by displayIndex even
      // if the raw list order changes; if it disappears, selection resets to 0.
      expect(svc.selectRawCandidate(1), isTrue); // displayIndex 1
      final reordered = <ViewerPickCandidate>[
        _raw(3, vm.Vector3(0.02, 0.02, 2.0), sd: 1),
        _raw(2, vm.Vector3(-0.2, 0.1, 2.0), sd: 3),
        _raw(1, vm.Vector3(0.05, 0.0, 2.0), sd: 4),
        _raw(0, vm.Vector3(0.6, 0.0, 2.0), sd: 9),
      ];
      st = svc.updateFromCandidates(reordered, camera: _axis, ray: _ray());
      expect(st.rawCandidates.map((c) => c.displayIndex).toList(), <int>[
        3,
        2,
        1,
        0,
      ]);
      expect(
        st.selectedRawCandidate!.displayIndex,
        1,
        reason: 'selection follows the same displayIndex across refresh',
      );
      // Candidate 1 vanishes → reset to the fresh nearest (index 0).
      st = svc.updateFromCandidates(
        <ViewerPickCandidate>[
          _raw(3, vm.Vector3(0.02, 0.02, 2.0), sd: 1),
          _raw(2, vm.Vector3(-0.2, 0.1, 2.0), sd: 3),
        ],
        camera: _axis,
        ray: _ray(),
      );
      expect(st.selectedRawCandidate!.displayIndex, 3);
    },
  );

  test(
    'raw selection/cycle is disabled when a reliable surface or lock exists (no raw bypass of surface state)',
    () {
      final svc = SurfaceSnapService();
      final plane = <ViewerPickCandidate>[];
      var k = 0;
      for (var iy = 0; iy < 7; iy++) {
        for (var ix = 0; ix < 7; ix++) {
          plane.add(
            _raw(
              k++,
              vm.Vector3((ix - 3) * 0.1, (iy - 3) * 0.1, 2.0),
              sd: 0.01 * (ix + iy),
            ),
          );
        }
      }
      var st = svc.updateFromCandidates(plane, camera: _axis, ray: _ray());
      expect(st.options, isNotEmpty);
      expect(st.isRawFallbackMode, isFalse);
      expect(svc.selectNextRawCandidate(), isFalse);
      expect(svc.selectPreviousRawCandidate(), isFalse);
      expect(svc.selectRawCandidate(1), isFalse);
      expect(st.preview!.result.snapType, GeometricSnapType.surfacePoint);

      expect(svc.lockSurface().success, isTrue);
      st = svc.state;
      expect(st.mode, SurfaceSnapMode.locked);
      expect(st.isRawFallbackMode, isFalse);
      expect(st.preview, isNotNull);
      expect(
        svc.selectNextRawCandidate(),
        isFalse,
        reason: 'LOCKED cannot be replaced by pool raw candidates',
      );
      expect(svc.state.mode, SurfaceSnapMode.locked);
      expect(
        svc.state.preview!.result.snapType,
        GeometricSnapType.planeMemberSnap,
      );
    },
  );

  test(
    'revision is monotonic across refresh/cycle/lock/unlock and grouping fixture update clears raw list',
    () {
      final svc = SurfaceSnapService();
      final sparse = <ViewerPickCandidate>[
        _raw(0, vm.Vector3(0.0, 0.0, 2.0), sd: 2),
        _raw(1, vm.Vector3(0.2, 0.0, 2.0), sd: 8),
        _raw(2, vm.Vector3(0.0, 0.2, 2.0), sd: 9),
        _raw(3, vm.Vector3(0.0, 0.0, 2.2), sd: 3),
      ];
      var st = svc.updateFromCandidates(sparse, camera: _axis, ray: _ray());
      final r1 = st.revision;
      st = svc.updateFromCandidates(sparse, camera: _axis, ray: _ray());
      expect(st.revision, greaterThan(r1));
      final r2 = st.revision;
      expect(svc.selectNextRawCandidate(), isTrue);
      st = svc.state;
      expect(st.revision, greaterThan(r2));
      final r3 = st.revision;
      // A fresh update after cycling keeps the new state revision newer.
      st = svc.updateFromCandidates(sparse, camera: _axis, ray: _ray());
      expect(st.revision, greaterThan(r3));

      // Grouping fixture entry has no raw pool → raw fallback list is cleared.
      final f = SurfaceGroupingResult(
        groups: const <SurfaceCandidate>[],
        layers: const <DepthLayer>[],
        stats: const SurfaceGroupingStats(
          inputCandidateCount: 0,
          validCandidateCount: 0,
          analyzedCandidateCount: 0,
          invalidCandidateCount: 0,
          cappedCandidateCount: 0,
          layerCount: 0,
          groupCount: 0,
          spacingEstimateMeters: 0.1,
          noiseEstimateMeters: 0,
          depthGapThresholdMeters: 0.2,
          clusterRadiusMeters: 0.24,
          medianDepthMeters: 2.0,
          neighborDistanceChecks: 0,
          elapsedMicroseconds: 0,
        ),
      );
      st = svc.updateFromGrouping(f, ray: _ray());
      expect(st.rawCandidates, isEmpty);
      expect(st.isRawFallbackMode, isFalse);
      expect(st.preview, isNull);
      expect(st.isEmpty, isTrue);
    },
  );
}
