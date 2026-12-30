import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/connected_plane_region.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

List<vm.Vector3> _grid({
  required double originX,
  double originY = 0,
  double originZ = 0,
  double spacing = 0.1,
  int nx = 5,
  int ny = 5,
}) {
  return <vm.Vector3>[
    for (var iy = 0; iy < ny; iy++)
      for (var ix = 0; ix < nx; ix++)
        vm.Vector3(originX + ix * spacing, originY + iy * spacing, originZ),
  ];
}

ConnectedPlaneRegionResult? _fit(
  List<vm.Vector3> points, {
  required vm.Vector3 seed,
  required double halfBand,
  double cell = 0.125,
  vm.Vector3? planePoint,
  vm.Vector3? planeNormal,
  int minMemberCount = 4,
  int minCellCount = 1,
}) {
  return ConnectedPlaneRegionFitter.fit(
    pointCount: points.length,
    positionAt: (i) => points[i],
    planePoint: planePoint ?? vm.Vector3.zero(),
    planeNormal: planeNormal ?? vm.Vector3(0, 0, 1),
    seedPoint: seed,
    halfBandMeters: halfBand,
    cellSizeMeters: cell,
    minMemberCount: minMemberCount,
    minCellCount: minCellCount,
  );
}

void main() {
  group('ConnectedPlaneRegionFitter', () {
    test(
      'keeps only the seed-connected in-band component and excludes a separate coplanar patch',
      () {
        final near = _grid(originX: -0.2, originY: -0.2);
        final far = _grid(originX: 2.0, originY: -0.2);
        final points = <vm.Vector3>[
          ...near,
          ...far,
          // An out-of-band bump physically adjacent to the near patch.
          vm.Vector3(0.05, 0.05, 0.08),
        ];
        final result = _fit(points, seed: vm.Vector3.zero(), halfBand: 0.03);
        expect(result, isNotNull);
        expect(result!.memberCount, 25);
        expect(result.cellCount, 16);
        expect(result.areaMeters2, closeTo(16 * 0.125 * 0.125, 1e-12));
        expect(result.centroid.x, closeTo(0, 1e-9));
        expect(result.centroid.y, closeTo(0, 1e-9));
        expect(result.centroid.z, closeTo(0, 1e-9));
        expect(result.normal.z.abs(), closeTo(1, 1e-9));
        expect(result.rmsMeters, lessThan(1e-9));
        expect(result.iterations, greaterThanOrEqualTo(2));
        for (var i = 0; i < points.length; i++) {
          final expectedMember = i < near.length;
          expect(
            result.memberMask[i] != 0,
            expectedMember,
            reason: 'point $i ${points[i]} membership',
          );
        }
      },
    );

    test(
      'refits the plane from connected members when the initial plane is tilted',
      () {
        // True plane: z = 0.05 + 0.1x. The initial plane is z = 0.05 with a
        // vertical normal; only the connected members should determine the
        // refined tilt.
        final trueNormal = vm.Vector3(-0.1, 0, 1)..normalize();
        final points = <vm.Vector3>[
          for (var iy = 0; iy < 5; iy++)
            for (var ix = 0; ix < 5; ix++)
              vm.Vector3(
                -0.2 + ix * 0.1,
                -0.2 + iy * 0.1,
                0.05 + 0.1 * (-0.2 + ix * 0.1),
              ),
        ];
        final result = _fit(
          points,
          seed: vm.Vector3(0, 0, 0.05),
          halfBand: 0.03,
          planePoint: vm.Vector3(0, 0, 0.05),
        );
        expect(result, isNotNull);
        expect(result!.memberCount, 25);
        expect(result.iterations, greaterThanOrEqualTo(2));
        expect(result.normal.dot(trueNormal).abs(), closeTo(1, 1e-9));
        expect(result.centroid.z, closeTo(0.05, 1e-9));
        expect(result.rmsMeters, lessThan(1e-9));
      },
    );

    test('returns null for a distant seed, too few members, or cells', () {
      final points = _grid(originX: -0.2, originY: -0.2);
      expect(
        _fit(points, seed: vm.Vector3(3, 3, 0), halfBand: 0.03),
        isNull,
        reason: 'seed is not near any occupied cell',
      );
      expect(
        _fit(
          points,
          seed: vm.Vector3.zero(),
          halfBand: 0.03,
          minMemberCount: 26,
        ),
        isNull,
      );
      expect(
        _fit(points, seed: vm.Vector3.zero(), halfBand: 0.03, minCellCount: 17),
        isNull,
      );
      expect(
        ConnectedPlaneRegionFitter.fit(
          pointCount: 0,
          positionAt: (_) => vm.Vector3.zero(),
          planePoint: vm.Vector3.zero(),
          planeNormal: vm.Vector3(0, 0, 1),
          seedPoint: vm.Vector3.zero(),
          halfBandMeters: 0.03,
          cellSizeMeters: 0.125,
        ),
        isNull,
      );
    });

    test('eligibility mask excludes points from growth and refit', () {
      final points = _grid(originX: -0.2, originY: -0.2);
      final mask = Uint8List.fromList(List<int>.filled(points.length, 1));
      // Remove the far column (ix == 4) from eligibility.
      for (var iy = 0; iy < 5; iy++) {
        mask[iy * 5 + 4] = 0;
      }
      final result = ConnectedPlaneRegionFitter.fit(
        pointCount: points.length,
        positionAt: (i) => points[i],
        planePoint: vm.Vector3.zero(),
        planeNormal: vm.Vector3(0, 0, 1),
        seedPoint: vm.Vector3.zero(),
        halfBandMeters: 0.03,
        cellSizeMeters: 0.125,
        eligibilityMask: mask,
      );
      expect(result, isNotNull);
      expect(result!.memberCount, 20);
      // Refitting moves the plane origin to the remaining members' centroid,
      // so the occupied-cell footprint is measured against the new origin.
      expect(result.cellCount, 16);
      for (var i = 0; i < points.length; i++) {
        expect(result.memberMask[i] != 0, i % 5 != 4);
      }
    });

    test(
      'a sparse bridge of in-band cells keeps two patches in one component',
      () {
        final left = _grid(originX: -0.2, originY: -0.2);
        final right = _grid(originX: 2.0, originY: -0.2);
        final points = <vm.Vector3>[...left, ...right];
        // One connecting sample in the same plane. With 0.125m cells a straight
        // chain of cell neighbours links the two patches without filling the gap
        // in the mesh.
        for (var i = 3; i <= 19; i++) {
          points.add(vm.Vector3(i * 0.1, 0, 0));
        }
        final result = _fit(points, seed: vm.Vector3.zero(), halfBand: 0.03);
        expect(result, isNotNull);
        expect(result!.memberCount, greaterThan(left.length));
        expect(result.memberMask[left.length], 1);
        expect(result.memberCount, 25 + 25 + 17);
        expect(result.cellCount, greaterThan(16 + 16));
      },
    );
  });

  test(
    'SurfacePlanarRegion binary-search membership works on sorted indices',
    () {
      final region = SurfacePlanarRegion(
        memberDisplayIndices: Uint32List.fromList(<int>[0, 2, 5, 9, 100]),
        memberCount: 5,
        cellCount: 5,
        cellSizeMeters: 0.1,
        areaMeters2: 0.05,
        centroidSource: vm.Vector3.zero(),
        normalSource: vm.Vector3(0, 0, 1),
        rmsMeters: 0,
        iterations: 1,
        inputPointCount: 101,
      );
      for (final index in <int>[0, 2, 5, 9, 100]) {
        expect(region.containsDisplayIndex(index), isTrue);
      }
      for (final index in <int>[-1, 1, 3, 4, 6, 99, 101]) {
        expect(region.containsDisplayIndex(index), isFalse);
      }
    },
  );
}
