// Phase 2 / P2-4 — picking / polygon-selection parity against the legacy
// allocation-based projection loop (independent reference implementation).
//
// The optimized `_findNearestPoint` / `_computeSelectionIndices` reuse a scratch
// Vector3 and inline the legacy math (world−pivot → perspectiveTransform;
// first-person depth = forward·(world−pivot) with near/far; screen = +half;
// even-odd polygon test). Results must be IDENTICAL to the old algorithm:
// same stride/budget, same nearest-distance/depth tie-break, same near/far /
// behind-camera rejection, same selected index order.
import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _size = Size(1200, 540);

List<Point3D> _cloud() {
  final out = <Point3D>[];
  // PCD source coords → viewer (x, z, -y). x 0.5..4 (ahead +X for FP), z/y ±1.5.
  for (var ix = 0; ix < 8; ix++) {
    for (var iy = 0; iy < 5; iy++) {
      for (var iz = 0; iz < 5; iz++) {
        out.add(
          Point3D(
            vm.Vector3(0.5 + ix * 0.5, -1.0 + iy * 0.5, -1.0 + iz * 0.5),
            width: 1.2,
          ),
        );
      }
    }
  }
  return out;
}

ViewerDevicePose _originPose() => ViewerDevicePose(
  position: vm.Vector3.zero(),
  orientation: vm.Quaternion.identity(),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: 0,
);

/// Legacy/reference projection: allocates Vector3/Offset/record exactly like
/// the pre-P2-4 `_projectToScreenWithMatrix`.
({double x, double y, double depth})? _refProject(
  PointCloudViewerController c,
  vm.Vector3 world,
  vm.Matrix4 matrix,
) {
  final p = c.pivotViewer;
  final projected = vm.Vector3.copy(world)..sub(p);
  matrix.perspectiveTransform(projected);
  if (c.poseCameraActive) {
    final fp = c.firstPersonCameraPose;
    if (fp != null) {
      final depth = fp.forward.dot(world - p);
      final near = c.firstPersonConfig.sanitizedNear;
      final far = c.firstPersonConfig.sanitizedFar;
      if (!depth.isFinite || depth < near - 1e-6 || depth > far + 1e-6) {
        return null;
      }
    }
  }
  return (
    x: projected.x + _size.width / 2,
    y: projected.y + _size.height / 2,
    depth: projected.z,
  );
}

vm.Matrix4 _refMatrix(PointCloudViewerController c) {
  final fp = c.buildFirstPersonCameraMatrix();
  if (fp != null) return fp;
  prepareViewerCameraScale(
    c.camera,
    c.sceneBounds,
    viewportWidth: _size.width,
    viewportHeight: _size.height,
  );
  return composeOrbitViewMatrix(
    c.camera,
    c.sceneBounds,
    perspective: c.perspective,
  );
}

vm.Vector3? _refPick(PointCloudViewerController c, Offset tap) {
  final matrix = _refMatrix(c);
  final points = c.debugBasePoints;
  final stride = ((points.length / kViewerPickPointBudget).ceil()).clamp(
    1,
    1 << 30,
  );
  final radiusSquared = kViewerPickRadius * kViewerPickRadius;
  vm.Vector3? bestPoint;
  var bestDistanceSquared = double.infinity;
  var bestDepth = double.infinity;
  for (var i = 0; i < points.length; i += stride) {
    final projected = _refProject(c, points[i].position, matrix);
    if (projected == null) continue;
    final dx = projected.x - tap.dx;
    final dy = projected.y - tap.dy;
    final distanceSquared = dx * dx + dy * dy;
    if (distanceSquared > radiusSquared) continue;
    if (distanceSquared < bestDistanceSquared ||
        (distanceSquared == bestDistanceSquared &&
            projected.depth < bestDepth)) {
      bestDistanceSquared = distanceSquared;
      bestDepth = projected.depth;
      bestPoint = points[i].position;
    }
  }
  return bestPoint == null ? null : vm.Vector3.copy(bestPoint);
}

bool _refInside(double x, double y, List<Offset> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final pi = polygon[i];
    final pj = polygon[j];
    final intersect =
        ((pi.dy > y) != (pj.dy > y)) &&
        (x <
            (pj.dx - pi.dx) *
                    (y - pi.dy) /
                    ((pj.dy - pi.dy).abs() < 1e-9 ? 1e-9 : (pj.dy - pi.dy)) +
                pi.dx);
    if (intersect) inside = !inside;
  }
  return inside;
}

List<int>? _refSelection(PointCloudViewerController c, List<Offset> polygon) {
  final matrix = _refMatrix(c);
  if (c.debugDisplayPoints.isEmpty || polygon.length < 3) return null;
  var left = double.infinity, right = -double.infinity;
  var top = double.infinity, bottom = -double.infinity;
  for (final p in polygon) {
    if (p.dx < left) left = p.dx;
    if (p.dx > right) right = p.dx;
    if (p.dy < top) top = p.dy;
    if (p.dy > bottom) bottom = p.dy;
  }
  final selected = <int>[];
  final points = c.debugDisplayPoints;
  for (var i = 0; i < points.length; i++) {
    final projected = _refProject(c, points[i].position, matrix);
    if (projected == null) continue;
    if (projected.x < left ||
        projected.x > right ||
        projected.y < top ||
        projected.y > bottom) {
      continue;
    }
    if (!_refInside(projected.x, projected.y, polygon)) continue;
    selected.add(i);
  }
  return selected;
}

void _expectSamePoint(vm.Vector3? actual, vm.Vector3? expected, String why) {
  if (expected == null) {
    expect(actual, isNull, reason: why);
    return;
  }
  expect(actual, isNotNull, reason: why);
  expect(actual!.x, expected.x, reason: '$why (x)');
  expect(actual.y, expected.y, reason: '$why (y)');
  expect(actual.z, expected.z, reason: '$why (z)');
}

void main() {
  test(
    'Orbit & first-person picking: optimized result == legacy reference for centre/edge/off-cloud taps and exact tie-break',
    () async {
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: _cloud()),
      );
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/pick.pcd');
      expect(c.displayPointCount, 200);

      void sweep(String label) {
        final base = c.debugDisplayPoints
            .map((p) => c.projectToScreen(p.position))
            .whereType<Offset>()
            .toList();
        expect(base, isNotEmpty, reason: label);
        final taps = <Offset>[
          const Offset(600, 270),
          base.first,
          base[base.length ~/ 3],
          base[base.length ~/ 2],
          base[base.length - 1],
          base[base.length ~/ 2] + const Offset(29, 0),
          base[base.length ~/ 2] + const Offset(0, 29),
          base[base.length ~/ 2] + const Offset(31, 0), // outside radius
          const Offset(2, 2), // off-cloud
          Offset(_size.width - 3, _size.height - 3),
        ];
        for (final tap in taps) {
          _expectSamePoint(
            c.debugPickPointAt(tap),
            _refPick(c, tap),
            '$label tap=(${tap.dx},${tap.dy})',
          );
        }
        // A tap exactly at a projected point hits some point (ties at the same
        // pixel/depth may legitimately resolve to an equal-screen neighbour);
        // the parity check above already proves it equals the legacy pick.
        expect(c.debugPickPointAt(base[base.length ~/ 2]), isNotNull);
      }

      // Orbit default (ortho) + rotated/zoomed + perspective.
      sweep('orbit-default');
      c.camera.update(rotationX: 24, rotationY: 55, userScale: 2.2);
      sweep('orbit-rotated');
      c.setPerspective(true);
      c.camera.update(rotationX: -18, rotationY: -35, userScale: 3.4);
      sweep('orbit-perspective');
      c.setPerspective(false);

      // First-person origin pose, perspective; near/far/behind checks matter.
      expect(c.activatePostDevicePose(_originPose()), isTrue);
      sweep('first-person-persp');
      c.setPerspective(false);
      sweep('first-person-ortho');
    },
  );

  test(
    'polygon selection: optimized index list == legacy reference (Orbit ortho/persp + first-person, behind/near rejects, partial/empty polygons)',
    () async {
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: _cloud()),
      );
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/pick.pcd');

      void sweep(String label) {
        final projected = c.debugDisplayPoints
            .map((p) => c.projectToScreen(p.position))
            .whereType<Offset>()
            .toList();
        expect(projected, isNotEmpty, reason: label);
        final xs = projected.map((p) => p.dx).toList()..sort();
        final ys = projected.map((p) => p.dy).toList()..sort();
        final polies = <List<Offset>>[
          // Wide screen rectangle covering most/all points.
          const <Offset>[
            Offset(100, 20),
            Offset(1100, 20),
            Offset(1100, 520),
            Offset(100, 520),
          ],
          // Box around the lower-left quadrant.
          <Offset>[
            Offset(xs[xs.length ~/ 5], ys[ys.length ~/ 5]),
            Offset(xs[(xs.length * 3) ~/ 5], ys[ys.length ~/ 5]),
            Offset(xs[(xs.length * 3) ~/ 5], ys[(ys.length * 3) ~/ 5]),
            Offset(xs[xs.length ~/ 5], ys[(ys.length * 3) ~/ 5]),
          ],
          // Off to the corner (empty selection).
          const <Offset>[
            Offset(0, 0),
            Offset(20, 0),
            Offset(20, 20),
            Offset(0, 20),
          ],
          // Concave polygon around the centre.
          const <Offset>[
            Offset(450, 150),
            Offset(800, 150),
            Offset(800, 250),
            Offset(600, 280),
            Offset(800, 380),
            Offset(450, 380),
          ],
        ];
        for (var k = 0; k < polies.length; k++) {
          expect(
            c.debugSelectionIndicesForPolygon(polies[k]),
            _refSelection(c, polies[k]),
            reason: '$label polygon#$k',
          );
        }
        // Degenerate polygons return null in both.
        expect(c.debugSelectionIndicesForPolygon(const <Offset>[]), isNull);
        expect(
          c.debugSelectionIndicesForPolygon(const <Offset>[
            Offset(1, 1),
            Offset(2, 2),
          ]),
          isNull,
        );
      }

      sweep('orbit-default');
      c.camera.update(rotationX: 22, rotationY: 48, userScale: 2.4);
      sweep('orbit-rotated');
      c.setPerspective(true);
      sweep('orbit-perspective');
      expect(c.activatePostDevicePose(_originPose()), isTrue);
      sweep('first-person-persp');
      c.setPerspective(false);
      sweep('first-person-ortho');
    },
  );
}
