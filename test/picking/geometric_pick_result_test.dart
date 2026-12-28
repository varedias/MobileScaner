import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

void main() {
  group('GeometricPickResult — final measurement position + provenance', () {
    test('rawPoint wraps an existing ViewerPickCandidate unchanged', () {
      final raw = rawCandidate(
        displayIndex: 7,
        source: vm.Vector3(1.5, -2, 0.25),
        screenDistance: 3.5,
        depth: 4.25,
      );
      final result = GeometricPickResult.rawPoint(
        raw,
        label: '特征 · 最高',
        confidence: 0.9,
      );
      expect(result.kind, GeometricPickKind.rawPoint);
      expect(result.position.x, closeTo(1.5, 1e-12));
      expect(result.position.y, closeTo(-2, 1e-12));
      expect(result.position.z, closeTo(0.25, 1e-12));
      expect(result.anchorRawCandidate, same(raw));
      expect(result.isRawPoint, isTrue);
      expect(result.isComputed, isFalse);
      expect(result.surfaceCandidates, isEmpty);
      expect(result.primarySurface, isNull);
      expect(result.model, isNull);
      expect(result.residualMeters, isNull);
      expect(result.confidence, closeTo(0.9, 1e-12));
      expect(result.label, '特征 · 最高');
      expect(result.displayLabel, '特征 · 最高');
      expect(result.referencedRawCandidates, hasLength(1));
      expect(identical(result.referencedRawCandidates.single, raw), isTrue);
      // Existing raw candidate fields are not modified by wrapping.
      expect(raw.displayIndex, 7);
      expect(raw.screenDistance, closeTo(3.5, 1e-12));
      expect(raw.depth, closeTo(4.25, 1e-12));
    });

    test(
      'rawPoint defaults: label falls back to kind label, no confidence',
      () {
        final raw = rawCandidate(displayIndex: 0, source: vm.Vector3.zero());
        final result = GeometricPickResult.rawPoint(raw);
        expect(result.label, isNull);
        expect(result.displayLabel, '原始点');
        expect(result.confidence, isNull);
        expect(result.residualMeters, isNull);
      },
    );

    test('rawPoint copies its position and rejects non-finite raw sources', () {
      final raw = rawCandidate(displayIndex: 1, source: vm.Vector3(1, 2, 3));
      final result = GeometricPickResult.rawPoint(raw);
      raw.sourcePosition.setValues(9, 9, 9);
      expect(result.position.x, closeTo(1, 1e-12));
      expect(result.position.y, closeTo(2, 1e-12));
      expect(result.position.z, closeTo(3, 1e-12));
      // Getter returns defensive copies.
      result.position.setValues(8, 8, 8);
      expect(result.position.x, closeTo(1, 1e-12));

      for (final bad in <vm.Vector3>[
        vm.Vector3(double.nan, 0, 0),
        vm.Vector3(0, double.infinity, 0),
        vm.Vector3(0, 0, double.negativeInfinity),
      ]) {
        final invalid = rawCandidate(displayIndex: 2, source: bad);
        expect(
          () => GeometricPickResult.rawPoint(invalid),
          throwsArgumentError,
        );
      }
    });

    test('surfacePoint combines an explicit position with a surface group', () {
      final r0 = rawCandidate(displayIndex: 0, source: vm.Vector3(0, 0, 0));
      final r1 = rawCandidate(displayIndex: 1, source: vm.Vector3(2, 0, 0));
      final group = SurfaceCandidate(
        id: 'surface-1',
        rawCandidates: <ViewerPickCandidate>[r0, r1],
        kind: SurfaceKind.plane,
      );
      final result = GeometricPickResult.computed(
        position: group.centroid,
        kind: GeometricPickKind.surfacePoint,
        anchorRawCandidate: r1,
        surfaceCandidates: <SurfaceCandidate>[group],
        residualMeters: 0.125,
        confidence: 0.75,
        label: '表面中心',
      );
      expect(result.kind, GeometricPickKind.surfacePoint);
      expect(result.isRawPoint, isFalse);
      expect(result.isComputed, isTrue);
      expect(result.position.x, closeTo(1, 1e-12));
      expect(result.position.y, closeTo(0, 1e-12));
      expect(result.position.z, closeTo(0, 1e-12));
      expect(result.anchorRawCandidate, same(r1));
      expect(result.surfaceCandidates, hasLength(1));
      expect(result.surfaceCandidates.single, same(group));
      expect(result.primarySurface, same(group));
      expect(result.model, isNull);
      expect(result.residualMeters, closeTo(0.125, 1e-12));
      expect(result.confidence, closeTo(0.75, 1e-12));
      expect(result.label, '表面中心');
      expect(result.displayLabel, '表面中心');
      // Anchor (r1) first, then group members with duplicate display indices
      // removed → [1, 0].
      expect(
        result.referencedRawCandidates.map((c) => c.displayIndex).toList(),
        <int>[1, 0],
      );
    });

    test(
      'planeProjection carries the PlaneModel and non-negative residual',
      () {
        final plane = PlaneModel(
          pointOnPlane: vm.Vector3(0, 0, 0),
          normal: vm.Vector3(0, 0, 1),
        );
        final r0 = rawCandidate(displayIndex: 0, source: vm.Vector3(0, 0, 0));
        final r1 = rawCandidate(displayIndex: 1, source: vm.Vector3(2, 0, 0));
        final anchor = rawCandidate(
          displayIndex: 2,
          source: vm.Vector3(1, 2, 0.4),
        );
        final group = SurfaceCandidate(
          id: 'ground',
          rawCandidates: <ViewerPickCandidate>[r0, r1],
          kind: SurfaceKind.plane,
          model: plane,
        );
        final projected = plane.project(anchor.sourcePosition);
        final residual = plane.signedDistanceTo(anchor.sourcePosition).abs();
        final result = GeometricPickResult.computed(
          position: projected,
          kind: GeometricPickKind.planeProjection,
          anchorRawCandidate: anchor,
          surfaceCandidates: <SurfaceCandidate>[group],
          model: plane,
          residualMeters: residual,
          confidence: 0.95,
        );
        expect(result.kind, GeometricPickKind.planeProjection);
        expect(result.position.x, closeTo(1, 1e-12));
        expect(result.position.y, closeTo(2, 1e-12));
        expect(result.position.z, closeTo(0, 1e-12));
        expect(result.model, same(plane));
        expect(result.primarySurface, same(group));
        expect(result.primarySurface!.planeModel, same(plane));
        expect(result.residualMeters, closeTo(0.4, 1e-12));
        expect(result.confidence, closeTo(0.95, 1e-12));
        expect(
          result.referencedRawCandidates.map((c) => c.displayIndex).toList(),
          <int>[2, 0, 1],
        );
        // The anchor itself is NOT the final position for a plane projection.
        expect(
          (result.position - anchor.sourcePosition).length,
          closeTo(0.4, 1e-12),
        );
      },
    );

    test(
      'cornerPoint can reference multiple surface groups (primary first)',
      () {
        final rawA = rawCandidate(
          displayIndex: 10,
          source: vm.Vector3(0, 0, 0),
        );
        final rawB = rawCandidate(
          displayIndex: 11,
          source: vm.Vector3(1, 0, 0),
        );
        final rawC = rawCandidate(
          displayIndex: 12,
          source: vm.Vector3(1, 1, 0),
        );
        final surfaceA = SurfaceCandidate(
          id: 'surface-a',
          rawCandidates: <ViewerPickCandidate>[rawA, rawB],
          kind: SurfaceKind.plane,
        );
        final surfaceB = SurfaceCandidate(
          id: 'surface-b',
          rawCandidates: <ViewerPickCandidate>[rawB, rawC],
          kind: SurfaceKind.plane,
        );
        final result = GeometricPickResult.computed(
          position: vm.Vector3(1, 0, 0),
          kind: GeometricPickKind.cornerPoint,
          anchorRawCandidate: rawB,
          surfaceCandidates: <SurfaceCandidate>[surfaceA, surfaceB],
          residualMeters: 0.01,
        );
        expect(result.kind, GeometricPickKind.cornerPoint);
        expect(result.displayLabel, '角点');
        expect(result.primarySurface, same(surfaceA));
        expect(result.surfaceCandidates, hasLength(2));
        expect(result.surfaceCandidates[1], same(surfaceB));
        expect(result.model, isNull);
        expect(result.confidence, isNull);
        expect(
          result.referencedRawCandidates.map((c) => c.displayIndex).toList(),
          <int>[11, 10, 12],
        );
        expect(result.position.x, closeTo(1, 1e-12));
      },
    );

    test('edgePoint / custom results may have no anchor or surfaces', () {
      final edge = GeometricPickResult.computed(
        position: vm.Vector3(0.5, 0, 0),
        kind: GeometricPickKind.edgePoint,
      );
      expect(edge.kind, GeometricPickKind.edgePoint);
      expect(edge.isComputed, isTrue);
      expect(edge.displayLabel, '边线点');
      expect(edge.anchorRawCandidate, isNull);
      expect(edge.surfaceCandidates, isEmpty);
      expect(edge.primarySurface, isNull);
      expect(edge.model, isNull);
      expect(edge.residualMeters, isNull);
      expect(edge.confidence, isNull);
      expect(edge.referencedRawCandidates, isEmpty);

      final custom = GeometricPickResult.computed(
        position: vm.Vector3.zero(),
        kind: GeometricPickKind.custom,
        label: '手算点',
      );
      expect(custom.displayLabel, '手算点');
      expect(custom.kind.label, '自定义');
    });

    test('enum labels cover every GeometricPickKind', () {
      expect(GeometricPickKind.rawPoint.label, '原始点');
      expect(GeometricPickKind.surfacePoint.label, '表面点');
      expect(GeometricPickKind.planeProjection.label, '平面投影');
      expect(GeometricPickKind.edgePoint.label, '边线点');
      expect(GeometricPickKind.cornerPoint.label, '角点');
      expect(GeometricPickKind.custom.label, '自定义');
    });

    test(
      'copies its position, surface list and hides them behind read-only views',
      () {
        final r0 = rawCandidate(displayIndex: 0, source: vm.Vector3.zero());
        final group = SurfaceCandidate(
          id: 'g0',
          rawCandidates: <ViewerPickCandidate>[r0],
        );
        final other = SurfaceCandidate(
          id: 'g1',
          rawCandidates: <ViewerPickCandidate>[r0],
        );
        final input = <SurfaceCandidate>[group];
        final pos = vm.Vector3(3, 4, 5);
        final result = GeometricPickResult.computed(
          position: pos,
          kind: GeometricPickKind.surfacePoint,
          surfaceCandidates: input,
        );
        pos.setValues(9, 9, 9);
        input.add(other);
        expect(result.position.x, closeTo(3, 1e-12));
        expect(result.position.y, closeTo(4, 1e-12));
        expect(result.position.z, closeTo(5, 1e-12));
        expect(result.surfaceCandidates, hasLength(1));
        expect(result.surfaceCandidates.single, same(group));
        expect(
          () => result.surfaceCandidates.add(other),
          throwsUnsupportedError,
        );
        result.position.setValues(8, 8, 8);
        expect(result.position.x, closeTo(3, 1e-12));
        expect(
          () => result.referencedRawCandidates.add(r0),
          throwsUnsupportedError,
        );
      },
    );

    test('computed rejects kind rawPoint (must use rawPoint factory)', () {
      expect(
        () => GeometricPickResult.computed(
          position: vm.Vector3.zero(),
          kind: GeometricPickKind.rawPoint,
        ),
        throwsArgumentError,
      );
    });

    test('rejects non-finite positions', () {
      for (final bad in <vm.Vector3>[
        vm.Vector3(double.nan, 0, 0),
        vm.Vector3(0, double.infinity, 0),
        vm.Vector3(0, 0, double.negativeInfinity),
      ]) {
        expect(
          () => GeometricPickResult.computed(
            position: bad,
            kind: GeometricPickKind.surfacePoint,
          ),
          throwsArgumentError,
        );
      }
    });

    test('rejects negative or non-finite residuals', () {
      for (final bad in <double>[
        -1e-9,
        -1,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => GeometricPickResult.computed(
            position: vm.Vector3.zero(),
            kind: GeometricPickKind.surfacePoint,
            residualMeters: bad,
          ),
          throwsArgumentError,
        );
      }
      expect(
        GeometricPickResult.computed(
          position: vm.Vector3.zero(),
          kind: GeometricPickKind.surfacePoint,
          residualMeters: 0,
        ).residualMeters,
        0,
      );
    });

    test(
      'rejects confidence outside [0, 1] or non-finite (computed + rawPoint)',
      () {
        for (final bad in <double>[
          -0.001,
          1.001,
          double.nan,
          double.infinity,
        ]) {
          expect(
            () => GeometricPickResult.computed(
              position: vm.Vector3.zero(),
              kind: GeometricPickKind.surfacePoint,
              confidence: bad,
            ),
            throwsArgumentError,
          );
          expect(
            () => GeometricPickResult.rawPoint(
              rawCandidate(displayIndex: 0, source: vm.Vector3.zero()),
              confidence: bad,
            ),
            throwsArgumentError,
          );
        }
        expect(
          GeometricPickResult.rawPoint(
            rawCandidate(displayIndex: 0, source: vm.Vector3.zero()),
            confidence: 0,
          ).confidence,
          0,
        );
        expect(
          GeometricPickResult.computed(
            position: vm.Vector3.zero(),
            kind: GeometricPickKind.surfacePoint,
            confidence: 1,
          ).confidence,
          1,
        );
      },
    );
  });
}
