import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

class _FixedNormalModel implements SurfaceModel {
  @override
  vm.Vector3 get normal => vm.Vector3(1, 0, 0);

  @override
  double signedDistanceTo(vm.Vector3 point) => 0;

  @override
  vm.Vector3 project(vm.Vector3 point) => vm.Vector3.copy(point);
}

void main() {
  group('SurfaceCandidate — local spatial surface candidate group', () {
    final r0 = rawCandidate(displayIndex: 0, source: vm.Vector3(0, 0, 0));
    final r1 = rawCandidate(displayIndex: 1, source: vm.Vector3(2, 0, 0));
    final r2 = rawCandidate(displayIndex: 2, source: vm.Vector3(0, 2, 0));
    final r3 = rawCandidate(displayIndex: 3, source: vm.Vector3(0, 0, 2));

    test('wraps existing raw candidates and keeps member order/identity', () {
      final group = SurfaceCandidate(
        id: 'surface-1',
        rawCandidates: <ViewerPickCandidate>[r1, r0, r2],
      );
      expect(group.id, 'surface-1');
      expect(group.kind, SurfaceKind.unknown);
      expect(group.model, isNull);
      expect(group.label, isNull);
      expect(group.confidence, isNull);
      expect(group.planeModel, isNull);
      expect(group.normal, isNull);
      expect(group.memberCount, 3);
      expect(group.displayIndices, <int>[1, 0, 2]);
      expect(group.rawCandidates, hasLength(3));
      expect(identical(group.rawCandidates[0], r1), isTrue);
      expect(identical(group.rawCandidates[1], r0), isTrue);
      expect(identical(group.rawCandidates[2], r2), isTrue);
      expect(group.displayLabel, '未知');
    });

    test('derives centroid, bounds and radius from source positions', () {
      final group = SurfaceCandidate(
        id: 'surface-1',
        rawCandidates: <ViewerPickCandidate>[r1, r0, r2],
      );
      final c = group.centroid;
      expect(c.x, closeTo(2 / 3, 1e-12));
      expect(c.y, closeTo(2 / 3, 1e-12));
      expect(c.z, closeTo(0, 1e-12));

      final all = SurfaceCandidate(
        id: 'all',
        rawCandidates: <ViewerPickCandidate>[r0, r1, r2, r3],
      );
      final min = all.boundsMin;
      final max = all.boundsMax;
      expect(min.x, closeTo(0, 1e-12));
      expect(min.y, closeTo(0, 1e-12));
      expect(min.z, closeTo(0, 1e-12));
      expect(max.x, closeTo(2, 1e-12));
      expect(max.y, closeTo(2, 1e-12));
      expect(max.z, closeTo(2, 1e-12));
      // Centroid is (0.5,0.5,0.5); the farthest member is (0,0,2) or
      // (2,0,0): dx/dy = ±1.5/±0.5 → sqrt(2.75).
      expect(all.radiusMeters, closeTo(math.sqrt(2.75), 1e-12));
    });

    test('single-member group has centroid at the point and radius 0', () {
      final group = SurfaceCandidate(
        id: 'one',
        rawCandidates: <ViewerPickCandidate>[r0],
      );
      expect(group.memberCount, 1);
      expect(group.centroid.x, closeTo(0, 1e-12));
      expect(group.centroid.y, closeTo(0, 1e-12));
      expect(group.centroid.z, closeTo(0, 1e-12));
      expect(group.radiusMeters, closeTo(0, 1e-12));
      expect(group.boundsMin.x, closeTo(0, 1e-12));
      expect(group.boundsMax.x, closeTo(0, 1e-12));
    });

    test('sourcePoints returns copied source vectors in member order', () {
      final group = SurfaceCandidate(
        id: 's',
        rawCandidates: <ViewerPickCandidate>[r1, r0],
      );
      final pts = group.sourcePoints;
      expect(pts, hasLength(2));
      expect(pts[0].x, closeTo(2, 1e-12));
      expect(pts[1].x, closeTo(0, 1e-12));
      // Mutating the returned vector/list does not affect the group.
      pts[0].setValues(99, 99, 99);
      expect(group.rawCandidates[0].sourcePosition.x, closeTo(2, 1e-12));
      expect(group.centroid.x, closeTo(1, 1e-12));
      expect(() => pts.add(vm.Vector3.zero()), throwsUnsupportedError);
    });

    test('can carry an explicit plane model, kind, label and confidence', () {
      final plane = PlaneModel(
        pointOnPlane: vm.Vector3(0, 0, 0),
        normal: vm.Vector3(0, 0, 1),
      );
      final group = SurfaceCandidate(
        id: 'ground',
        rawCandidates: <ViewerPickCandidate>[r0, r1, r2],
        kind: SurfaceKind.plane,
        model: plane,
        label: '地面',
        confidence: 0.8,
      );
      expect(group.kind, SurfaceKind.plane);
      expect(group.kind.label, '平面');
      expect(group.planeModel, same(plane));
      expect(group.normal, isNotNull);
      expect(group.normal!.z, closeTo(1, 1e-12));
      expect(group.label, '地面');
      expect(group.displayLabel, '地面');
      expect(group.confidence, closeTo(0.8, 1e-12));
      expect(group.model, same(plane));
    });

    test(
      'accepts any SurfaceModel; planeModel is null for non-plane models',
      () {
        final model = _FixedNormalModel();
        final group = SurfaceCandidate(
          id: 'custom',
          rawCandidates: <ViewerPickCandidate>[r0, r1],
          kind: SurfaceKind.edge,
          model: model,
        );
        expect(group.model, same(model));
        expect(group.planeModel, isNull);
        expect(group.normal, isNotNull);
        expect(group.normal!.x, 1);
        expect(group.displayLabel, '边');
      },
    );

    test(
      'copies the input member list and hides it behind an unmodifiable view',
      () {
        final input = <ViewerPickCandidate>[r0, r1];
        final group = SurfaceCandidate(id: 's', rawCandidates: input);
        input.add(r2);
        expect(group.memberCount, 2);
        expect(group.displayIndices, <int>[0, 1]);
        expect(() => group.rawCandidates.add(r2), throwsUnsupportedError);
        expect(() => group.rawCandidates.removeLast(), throwsUnsupportedError);
        expect(() => group.displayIndices.add(9), throwsUnsupportedError);
      },
    );

    test('rejects an empty raw candidate group', () {
      expect(
        () => SurfaceCandidate(
          id: 'empty',
          rawCandidates: <ViewerPickCandidate>[],
        ),
        throwsArgumentError,
      );
    });

    test('trims id and rejects blank ids', () {
      final group = SurfaceCandidate(
        id: '  surface-2  ',
        rawCandidates: <ViewerPickCandidate>[r0],
      );
      expect(group.id, 'surface-2');
      expect(
        () => SurfaceCandidate(
          id: '   ',
          rawCandidates: <ViewerPickCandidate>[r0],
        ),
        throwsArgumentError,
      );
      expect(
        () =>
            SurfaceCandidate(id: '', rawCandidates: <ViewerPickCandidate>[r0]),
        throwsArgumentError,
      );
    });

    test('rejects non-finite raw source positions', () {
      for (final bad in <vm.Vector3>[
        vm.Vector3(double.nan, 0, 0),
        vm.Vector3(0, double.infinity, 0),
        vm.Vector3(0, 0, double.negativeInfinity),
      ]) {
        final raw = rawCandidate(displayIndex: 5, source: bad);
        expect(
          () => SurfaceCandidate(
            id: 'bad',
            rawCandidates: <ViewerPickCandidate>[raw],
          ),
          throwsArgumentError,
        );
      }
    });

    test('rejects confidence outside [0, 1] or non-finite', () {
      for (final bad in <double>[-0.001, 1.001, double.nan, double.infinity]) {
        expect(
          () => SurfaceCandidate(
            id: 's',
            rawCandidates: <ViewerPickCandidate>[r0],
            confidence: bad,
          ),
          throwsArgumentError,
        );
      }
      expect(
        SurfaceCandidate(
          id: 's',
          rawCandidates: <ViewerPickCandidate>[r0],
          confidence: 0,
        ).confidence,
        0,
      );
      expect(
        SurfaceCandidate(
          id: 's',
          rawCandidates: <ViewerPickCandidate>[r0],
          confidence: 1,
        ).confidence,
        1,
      );
    });

    test(
      'phase-2 metrics: representative depth + geometric quality are optional',
      () {
        final quality = SurfaceQuality(
          score: 0.8,
          rmsSpreadMeters: 0.1,
          maxSpreadMeters: 0.2,
          depthThicknessMeters: 0.03,
        );
        final group = SurfaceCandidate(
          id: 's',
          rawCandidates: <ViewerPickCandidate>[r0, r1],
          representativeDepthMeters: 2.35,
          geometricQuality: quality,
        );
        expect(group.representativeDepthMeters, closeTo(2.35, 1e-12));
        expect(group.geometricQuality, same(quality));
        expect(group.rawCandidates, hasLength(2));
        // Defaults remain null for manually constructed groups.
        final plain = SurfaceCandidate(
          id: 'plain',
          rawCandidates: <ViewerPickCandidate>[r0],
        );
        expect(plain.representativeDepthMeters, isNull);
        expect(plain.geometricQuality, isNull);
      },
    );

    test('rejects non-finite representativeDepthMeters', () {
      for (final bad in <double>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => SurfaceCandidate(
            id: 's',
            rawCandidates: <ViewerPickCandidate>[r0],
            representativeDepthMeters: bad,
          ),
          throwsArgumentError,
        );
      }
    });

    test('kind labels and default display label', () {
      expect(SurfaceKind.unknown.label, '未知');
      expect(SurfaceKind.plane.label, '平面');
      expect(SurfaceKind.edge.label, '边');
      expect(SurfaceKind.corner.label, '角点');
      for (final kind in SurfaceKind.values) {
        final group = SurfaceCandidate(
          id: 'kind-${kind.name}',
          rawCandidates: <ViewerPickCandidate>[r0],
          kind: kind,
        );
        expect(group.displayLabel, kind.label);
      }
    });
  });
}
