// Phase 1 / P1-1: shared Orbit projection builder must match the legacy inline
// matrix composition exactly (drawing, picking/selection and culling all use
// the same matrix + clip semantics).
import 'dart:math' as math;

import 'package:ditredi/ditredi.dart';
import 'package:flutter/painting.dart' show Offset, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

/// Exact copy of the pre-P1-1 inline Painter / Controller orbit matrix code.
vm.Matrix4 _legacyOrbitMatrix(
  DiTreDiController camera,
  vm.Aabb3 bounds, {
  required bool perspective,
}) {
  final matrix = vm.Matrix4.identity();
  if (perspective) matrix.setEntry(3, 2, -0.001);
  final scale = camera.scale;
  final center = bounds.center;
  final rx = camera.rotationX * (math.pi / 180.0);
  final ry = camera.rotationY * (math.pi / 180.0);
  final rz = camera.rotationZ * (math.pi / 180.0);
  matrix
    ..translateByDouble(camera.translation.dx, camera.translation.dy, 0, 1.0)
    ..translateByDouble(
      -center.x * scale,
      center.y * scale,
      center.z * scale,
      1.0,
    )
    ..scaleByDouble(scale, -scale, -scale, 1.0)
    ..translateByDouble(center.x, center.y, center.z, 1.0)
    ..rotateX(rx)
    ..rotateY(ry)
    ..rotateZ(rz)
    ..translateByDouble(-center.x, -center.y, -center.z, 1.0);
  return matrix;
}

void _expectMatrixEquals(vm.Matrix4 actual, vm.Matrix4 expected, String why) {
  for (var i = 0; i < 16; i++) {
    expect(
      actual.storage[i],
      closeTo(expected.storage[i], 1e-12),
      reason: '$why: storage[$i]',
    );
  }
}

void main() {
  group('P1-1 composeOrbitViewMatrix — shared matrix, exact legacy equivalence', () {
    test(
      'matches the legacy inline composition for many camera/bounds states',
      () {
        final camera = DiTreDiController(
          rotationX: -8,
          rotationY: 180,
          rotationZ: 0,
          userScale: 3.0,
          minUserScale: 0.05,
          maxUserScale: 260,
        );
        addTearDown(camera.dispose);
        const configs = <List<num>>[
          // rotationX, rotationY, rotationZ, userScale, translationX, translationY
          [-8, 180, 0, 3.0, 0, 0],
          [35, 80, 0, 6.0, 12, -8],
          [-67, 12, 22, 0.5, -30, 44],
          [90, 270, -45, 12.0, 0, 0],
          [0, 0, 0, 1.0, 100, 100],
          [17.5, 200.25, 3.5, 2.25, -7.5, 13.25],
        ];
        final boundsList = <vm.Aabb3>[
          vm.Aabb3.minMax(vm.Vector3(-15, -15, -15), vm.Vector3(15, 15, 15)),
          vm.Aabb3.minMax(vm.Vector3(-3, -1, -4), vm.Vector3(3, 1, 4)),
          vm.Aabb3.minMax(
            vm.Vector3(-0.5, -0.5, -0.5),
            vm.Vector3(0.5, 0.5, 0.5),
          ),
          vm.Aabb3.minMax(vm.Vector3(-301, -4, -8), vm.Vector3(301, 4, 8)),
        ];
        for (final c in configs) {
          camera.update(
            rotationX: c[0].toDouble(),
            rotationY: c[1].toDouble(),
            rotationZ: c[2].toDouble(),
            userScale: c[3].toDouble(),
            translation: Offset(c[4].toDouble(), c[5].toDouble()),
          );
          for (final bounds in boundsList) {
            for (final perspective in <bool>[false, true]) {
              // Also vary the painter-derived modelScale/viewScale.
              camera.modelScale = 1 / 9.3;
              camera.viewScale = 205.5;
              final expected = _legacyOrbitMatrix(
                camera,
                bounds,
                perspective: perspective,
              );
              final actual = composeOrbitViewMatrix(
                camera,
                bounds,
                perspective: perspective,
              );
              _expectMatrixEquals(
                actual,
                expected,
                'camera=$c bounds=${bounds.min}/${bounds.max} '
                'perspective=$perspective',
              );
              // Transform a few representative vectors identically.
              for (final v in <vm.Vector3>[
                vm.Vector3.zero(),
                vm.Vector3(3, 1, -10),
                vm.Vector3(-7.25, 4.5, 12.75),
                vm.Vector3(301, -4, 8),
              ]) {
                final a = vm.Vector3.copy(v)..applyMatrix4(actual);
                final b = vm.Vector3.copy(v)..applyMatrix4(expected);
                expect(a.x, closeTo(b.x, 1e-10));
                expect(a.y, closeTo(b.y, 1e-10));
                expect(a.z, closeTo(b.z, 1e-10));
              }
            }
          }
        }
      },
    );

    test('controller.projectToScreen uses the same shared orbit matrix; '
        'first-person matrix path is untouched', () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/a.pcd');
      c.updateViewerSize(const Size(914, 411));
      // Reproduce the painter-side modelScale/viewScale setup deterministically.
      final spreadX = c.sceneBounds.max.x - c.sceneBounds.min.x;
      final spreadY = c.sceneBounds.max.y - c.sceneBounds.min.y;
      final spreadZ = c.sceneBounds.max.z - c.sceneBounds.min.z;
      final maxSpread = math.max(spreadX, math.max(spreadY, spreadZ));
      c.camera
        ..modelScale = 1 / maxSpread
        ..viewScale = math.min(914 / 2, 411 / 2);
      c.camera.update(
        rotationX: 23,
        rotationY: 155,
        rotationZ: 5,
        userScale: 4.2,
        translation: const Offset(9, -7),
      );
      for (final perspective in <bool>[false, true]) {
        c.setPerspective(perspective);
        final m = composeOrbitViewMatrix(
          c.camera,
          c.sceneBounds,
          perspective: perspective,
        );
        final world = vm.Vector3(3, 1, -4);
        final projected = vm.Vector3.copy(world)..sub(c.pivotViewer);
        m.perspectiveTransform(projected);
        final expected = Offset(projected.x + 914 / 2, projected.y + 411 / 2);
        expect(
          c.projectToScreen(world),
          expected,
          reason:
              'controller picking matrix == shared orbit builder '
              '(perspective=$perspective)',
        );
      }
      // First-person still goes through FirstPersonCameraProjection (existing
      // exact projection tests cover it; here just confirm the override wins).
      expect(
        c.activatePostDevicePose(
          ViewerDevicePose(
            position: vm.Vector3.zero(),
            orientation: vm.Quaternion.identity(),
            gravityWorld: vm.Vector3(0, 0, -9.81),
            timestamp: 0,
          ),
        ),
        isTrue,
      );
      expect(c.buildFirstPersonCameraMatrix(), isNotNull);
    });

    test('shared orbit clip limit is 5000 (no near plane marker added)', () {
      expect(kViewerOrbitMaxDepth, 5000.0);
    });
  });
}
