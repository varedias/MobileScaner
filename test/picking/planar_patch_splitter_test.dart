import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/planar_patch_splitter.dart';
import 'package:pointtrail_flutter/picking/robust_plane_fit.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const PlanarPatchSplitter _splitter = PlanarPatchSplitter();

List<vm.Vector3> _wallAndFloorCorner() {
  return <vm.Vector3>[
    for (var iy = 0; iy < 7; iy++)
      for (var ix = 0; ix < 15; ix++)
        vm.Vector3((ix - 7) * 0.06, (iy - 3) * 0.06 + 0.12, 2.0),
    for (var iz = 0; iz < 15; iz++)
      for (var ix = 0; ix < 15; ix++)
        vm.Vector3((ix - 7) * 0.06, -0.1, 1.6 + iz * 0.06),
  ];
}

void main() {
  group('PlanarPatchSplitter', () {
    test('splits a touching wall and floor into two plane orientations', () {
      final points = _wallAndFloorCorner();
      final groups = _splitter.split(points, spacingMeters: 0.06);
      expect(groups, hasLength(2));
      expect(
        groups.expand((g) => g).toList()..sort(),
        List<int>.generate(points.length, (i) => i),
      );
      final normals = <vm.Vector3>[];
      for (final group in groups) {
        final fit = RobustPlaneFit.fit(<vm.Vector3>[
          for (final i in group) points[i],
        ]);
        expect(fit.success, isTrue, reason: fit.detail);
        normals.add(fit.fit!.plane.normal);
      }
      expect(
        normals.any((n) => n.y.abs() > 0.99 && n.z.abs() < 0.05),
        isTrue,
        reason: 'floor normal should survive as its own surface',
      );
      expect(
        normals.any((n) => n.z.abs() > 0.99 && n.y.abs() < 0.05),
        isTrue,
        reason: 'wall normal should survive as its own surface',
      );
    });

    test('keeps a single tilted plane as one group', () {
      final points = <vm.Vector3>[
        for (var iy = 0; iy < 9; iy++)
          for (var ix = 0; ix < 9; ix++)
            vm.Vector3(
              (ix - 4) * 0.06,
              (iy - 4) * 0.06,
              2.0 + 0.8 * (ix - 4) * 0.06 + 0.25 * (iy - 4) * 0.06,
            ),
      ];
      final groups = _splitter.split(points, spacingMeters: 0.06);
      expect(groups, hasLength(1));
      expect(groups.single, hasLength(points.length));
    });

    test('does not split parallel slabs into duplicate surfaces', () {
      final points = <vm.Vector3>[
        for (var iy = 0; iy < 7; iy++)
          for (var ix = 0; ix < 7; ix++)
            vm.Vector3((ix - 3) * 0.06, (iy - 3) * 0.06, 2.0),
        for (var iy = 0; iy < 7; iy++)
          for (var ix = 0; ix < 7; ix++)
            vm.Vector3((ix - 3) * 0.06, (iy - 3) * 0.06, 2.2),
      ];
      final groups = _splitter.split(points, spacingMeters: 0.06);
      expect(groups, hasLength(1));
    });
  });
}
