import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  group('PlaneModel — explicit analytic plane (phase 1, no fitting)', () {
    test('normalises the normal and exposes a unit normal + offset', () {
      final plane = PlaneModel(
        pointOnPlane: vm.Vector3(0, 0, 2),
        normal: vm.Vector3(0, 0, 5),
      );
      expect(plane, isA<SurfaceModel>());
      expect(plane.normal.x, closeTo(0, 1e-12));
      expect(plane.normal.y, closeTo(0, 1e-12));
      expect(plane.normal.z, closeTo(1, 1e-12));
      expect(plane.normal.length, closeTo(1, 1e-12));
      expect(plane.pointOnPlane.x, closeTo(0, 1e-12));
      expect(plane.pointOnPlane.y, closeTo(0, 1e-12));
      expect(plane.pointOnPlane.z, closeTo(2, 1e-12));
      expect(plane.offset, closeTo(2, 1e-12));
    });

    test('signed distance is positive on the normal side, negative behind', () {
      final plane = PlaneModel(
        pointOnPlane: vm.Vector3(0, 0, 2),
        normal: vm.Vector3(0, 0, 1),
      );
      expect(plane.signedDistanceTo(vm.Vector3(0, 0, 5)), closeTo(3, 1e-12));
      expect(plane.signedDistanceTo(vm.Vector3(0, 0, -1)), closeTo(-3, 1e-12));
      // Any point on the plane has zero signed distance.
      expect(plane.signedDistanceTo(vm.Vector3(4, -2, 2)), closeTo(0, 1e-12));
      expect(plane.signedDistanceTo(vm.Vector3(-10, 7, 2)), closeTo(0, 1e-12));
    });

    test('projection is orthogonal and lands on the plane', () {
      final plane = PlaneModel(
        pointOnPlane: vm.Vector3(0, 0, 2),
        normal: vm.Vector3(0, 0, 1),
      );
      final p = vm.Vector3(4, -2, 5);
      final projected = plane.project(p);
      expect(projected.x, closeTo(4, 1e-12));
      expect(projected.y, closeTo(-2, 1e-12));
      expect(projected.z, closeTo(2, 1e-12));
      expect(plane.signedDistanceTo(projected), closeTo(0, 1e-12));
      // Anchor → projection is exactly along the normal by signed distance.
      final delta = p - projected;
      expect(delta.x, closeTo(0, 1e-12));
      expect(delta.y, closeTo(0, 1e-12));
      expect(delta.z, closeTo(3, 1e-12));
      expect(plane.signedDistanceTo(p), closeTo((p - projected).length, 1e-12));
    });

    test('projection is idempotent and fixed for points on the plane', () {
      final plane = PlaneModel(
        pointOnPlane: vm.Vector3(1, -2, 0.5),
        normal: vm.Vector3(2, 3, -4),
      );
      // 2*2 + 3*0 - 4*2.5 = -6 = normal · pointOnPlane.
      final onPlane = vm.Vector3(2, 0, 2.5);
      expect(plane.signedDistanceTo(onPlane), closeTo(0, 1e-12));
      final fixed = plane.project(onPlane);
      expect(fixed.x, closeTo(onPlane.x, 1e-12));
      expect(fixed.y, closeTo(onPlane.y, 1e-12));
      expect(fixed.z, closeTo(onPlane.z, 1e-12));

      final once = plane.project(vm.Vector3(5, 6, 7));
      final twice = plane.project(once);
      expect(twice.x, closeTo(once.x, 1e-12));
      expect(twice.y, closeTo(once.y, 1e-12));
      expect(twice.z, closeTo(once.z, 1e-12));
    });

    test('tilted plane: sqrt(2) signed distance and orthogonal foot', () {
      final plane = PlaneModel(
        pointOnPlane: vm.Vector3(1, 0, 0),
        normal: vm.Vector3(1, 1, 0),
      );
      expect(plane.offset, closeTo(1 / math.sqrt2, 1e-12));
      final p = vm.Vector3(2, 1, 0);
      expect(plane.signedDistanceTo(p), closeTo(math.sqrt2, 1e-12));
      // Closest point on x+y=1 from (2,1,0) is (1,0,0).
      final projected = plane.project(p);
      expect(projected.x, closeTo(1, 1e-12));
      expect(projected.y, closeTo(0, 1e-12));
      expect(projected.z, closeTo(0, 1e-12));
      expect(plane.signedDistanceTo(projected), closeTo(0, 1e-12));
    });

    test('constructor copies inputs and getters return defensive copies', () {
      final point = vm.Vector3(1, 2, 3);
      final normal = vm.Vector3(0, 0, 2);
      final plane = PlaneModel(pointOnPlane: point, normal: normal);
      // Mutating constructor arguments does not affect the model.
      point.setValues(9, 9, 9);
      normal.setValues(9, 9, 9);
      expect(plane.pointOnPlane.x, closeTo(1, 1e-12));
      expect(plane.pointOnPlane.y, closeTo(2, 1e-12));
      expect(plane.pointOnPlane.z, closeTo(3, 1e-12));
      expect(plane.normal.x, closeTo(0, 1e-12));
      expect(plane.normal.y, closeTo(0, 1e-12));
      expect(plane.normal.z, closeTo(1, 1e-12));

      // Mutating getter results does not affect the model.
      plane.normal.setValues(7, 7, 7);
      plane.pointOnPlane.setValues(8, 8, 8);
      expect(plane.normal.z, closeTo(1, 1e-12));
      expect(plane.pointOnPlane.x, closeTo(1, 1e-12));
      expect(plane.offset, closeTo(3, 1e-12));
    });

    test('rejects zero, tiny and non-finite normals', () {
      expect(
        () => PlaneModel(
          pointOnPlane: vm.Vector3.zero(),
          normal: vm.Vector3.zero(),
        ),
        throwsArgumentError,
      );
      expect(
        () => PlaneModel(
          pointOnPlane: vm.Vector3.zero(),
          normal: vm.Vector3(1e-13, 0, 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => PlaneModel(
          pointOnPlane: vm.Vector3.zero(),
          normal: vm.Vector3(double.nan, 0, 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => PlaneModel(
          pointOnPlane: vm.Vector3.zero(),
          normal: vm.Vector3(0, double.infinity, 0),
        ),
        throwsArgumentError,
      );
    });

    test('rejects non-finite pointOnPlane', () {
      expect(
        () => PlaneModel(
          pointOnPlane: vm.Vector3(double.nan, 0, 0),
          normal: vm.Vector3(0, 0, 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => PlaneModel(
          pointOnPlane: vm.Vector3(0, double.negativeInfinity, 0),
          normal: vm.Vector3(0, 0, 1),
        ),
        throwsArgumentError,
      );
    });
  });
}
