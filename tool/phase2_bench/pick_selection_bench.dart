// Phase 2 / P2-4 — headless picking & polygon-selection A/B (NOT a product test).
//
// Same-process A/B: legacy allocation-based projection (Vector3.copy + sub +
// perspectiveTransform + Offset/_ProjectedPoint per tested point, even-odd
// Offset polygon test) vs the P2-4 zero-allocation scratch projection and raw
// double polygon test. Both run on the SAME controller state and dataset; results
// are compared exactly (picked point x/y/z; selected index list).
//
// Run:
//   flutter --no-version-check test --no-pub tool/phase2_bench/pick_selection_bench.dart --plain-name PICK_REAL --reporter expanded
//   ... PICK_1M
//
// Windows host Dart JIT/flutter_tester; this is a CPU micro-benchmark of the
// synchronous pick/selection computation only (no colour refresh/Focus recount/
// paint). Not a device latency claim; phone P2-0 baseline (not rerun per user
// steer) had pick 41.39ms / selection_finish 18.01ms on real 279k.
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter/painting.dart' show Offset, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const String _realPcd =
    r'G:\NewCapture\PointTrail-Flutter\docs\evidence\0.25\L_20261225_074816_H.pcd';
const String _syntheticPcd =
    r'G:\NewCapture\PointTrail-Flutter\build\phase1_bench\synthetic_1m_warehouse.pcd';
const Size _size = Size(1200, 540);
String _f(double v) => v.toStringAsFixed(3);

({double x, double y, double depth})? _legacyProject(
  PointCloudViewerController c,
  vm.Vector3 world,
  vm.Matrix4 matrix,
  vm.Vector3 pivot,
) {
  final projected = vm.Vector3.copy(world)..sub(pivot);
  matrix.perspectiveTransform(projected);
  if (c.poseCameraActive) {
    final fp = c.firstPersonCameraPose;
    if (fp != null) {
      final depth = fp.forward.dot(world - pivot);
      final near = c.firstPersonConfig.sanitizedNear;
      final far = c.firstPersonConfig.sanitizedFar;
      if (!depth.isFinite || depth < near - 1e-6 || depth > far + 1e-6) {
        return null;
      }
    }
  }
  return (x: projected.x, y: projected.y, depth: projected.z);
}

vm.Matrix4 _matrix(PointCloudViewerController c) {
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

vm.Vector3? _legacyPick(PointCloudViewerController c, Offset tap) {
  final matrix = _matrix(c);
  final pivot = c.pivotViewer;
  final points = c.debugDisplayPoints;
  final stride = (points.length / kViewerPickPointBudget).ceil();
  final radiusSquared = kViewerPickRadius * kViewerPickRadius;
  vm.Vector3? bestPoint;
  var bestDistanceSquared = double.infinity;
  var bestDepth = double.infinity;
  const hw = 600.0, hh = 270.0;
  for (var i = 0; i < points.length; i += stride) {
    final projected = _legacyProject(c, points[i].position, matrix, pivot);
    if (projected == null) continue;
    final dx = projected.x + hw - tap.dx;
    final dy = projected.y + hh - tap.dy;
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

List<int>? _legacySelection(
  PointCloudViewerController c,
  List<Offset> polygon,
) {
  final matrix = _matrix(c);
  final pivot = c.pivotViewer;
  final points = c.debugDisplayPoints;
  if (polygon.length < 3) return null;
  var left = double.infinity, right = -double.infinity;
  var top = double.infinity, bottom = -double.infinity;
  for (final p in polygon) {
    if (p.dx < left) left = p.dx;
    if (p.dx > right) right = p.dx;
    if (p.dy < top) top = p.dy;
    if (p.dy > bottom) bottom = p.dy;
  }
  final selected = <int>[];
  const hw = 600.0, hh = 270.0;
  bool inside(double x, double y) {
    var ins = false;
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
      if (intersect) ins = !ins;
    }
    return ins;
  }

  for (var i = 0; i < points.length; i++) {
    final projected = _legacyProject(c, points[i].position, matrix, pivot);
    if (projected == null) continue;
    final x = projected.x + hw;
    final y = projected.y + hh;
    if (x < left || x > right || y < top || y > bottom) continue;
    if (!inside(x, y)) continue;
    selected.add(i);
  }
  return selected;
}

bool _samePoint(vm.Vector3? a, vm.Vector3? b) {
  if (a == null || b == null) return a == null && b == null;
  return a.x == b.x && a.y == b.y && a.z == b.z;
}

bool _sameIndices(List<int>? a, List<int>? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<void> _bench({required bool synthetic}) async {
  final dataset = synthetic ? 'synthetic1m' : 'real279k';
  final c = PointCloudViewerController();
  c.updateViewerSize(_size);
  final ok = await c.loadSnapshot(synthetic ? _syntheticPcd : _realPcd);
  if (!ok) throw StateError('load failed: ${c.lastError}');
  final n = c.displayPointCount;
  // Focus/pick & selection in the real-time mapping-like follow view: origin
  // first-person on real data; synthetic has no sidecar → Orbit whole-map.
  if (!synthetic) {
    c.activatePostDevicePose(
      ViewerDevicePose(
        position: vm.Vector3.zero(),
        orientation: vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: 0,
      ),
    );
  }
  final pickReps = synthetic ? 8 : 16;
  final selReps = synthetic ? 4 : 8;
  const tap = Offset(600, 270);
  final poly = <Offset>[
    const Offset(430, 170),
    const Offset(760, 170),
    const Offset(760, 360),
    const Offset(430, 360),
  ];
  // Warm-up + parity.
  final newPick = c.debugPickPointAt(tap);
  final oldPick = _legacyPick(c, tap);
  final newSel = c.debugSelectionIndicesForPolygon(poly);
  final oldSel = _legacySelection(c, poly);
  final pickParity = _samePoint(newPick, oldPick);
  final selParity = _sameIndices(newSel, oldSel);
  // JIT warmups (3 each), then interleaved measured reps.
  for (var i = 0; i < 3; i++) {
    c.debugPickPointAt(tap);
    _legacyPick(c, tap);
    c.debugSelectionIndicesForPolygon(poly);
    _legacySelection(c, poly);
  }
  final oldPickUs = <int>[];
  final newPickUs = <int>[];
  for (var i = 0; i < pickReps; i++) {
    var sw = Stopwatch()..start();
    _legacyPick(c, tap);
    sw.stop();
    oldPickUs.add(sw.elapsedMicroseconds);
    sw = Stopwatch()..start();
    c.debugPickPointAt(tap);
    sw.stop();
    newPickUs.add(sw.elapsedMicroseconds);
  }
  final oldSelUs = <int>[];
  final newSelUs = <int>[];
  for (var i = 0; i < selReps; i++) {
    var sw = Stopwatch()..start();
    _legacySelection(c, poly);
    sw.stop();
    oldSelUs.add(sw.elapsedMicroseconds);
    sw = Stopwatch()..start();
    c.debugSelectionIndicesForPolygon(poly);
    sw.stop();
    newSelUs.add(sw.elapsedMicroseconds);
  }
  double avg(List<int> a) => a.reduce((x, y) => x + y) / a.length / 1000.0;
  double mn(List<int> a) => a.reduce((x, y) => x < y ? x : y) / 1000.0;
  double mx(List<int> a) => a.reduce((x, y) => x > y ? x : y) / 1000.0;
  print(
    'P2_PICK dataset=$dataset rows=${c.totalChunkCount} display=$n '
    'scenario=${synthetic ? "orbit" : "origin-first-person"} '
    'pickOldMs=${_f(avg(oldPickUs))} pickNewMs=${_f(avg(newPickUs))} '
    'pickOldMinMax=${_f(mn(oldPickUs))}-${_f(mx(oldPickUs))} '
    'pickNewMinMax=${_f(mn(newPickUs))}-${_f(mx(newPickUs))} pickParity=$pickParity '
    'selOldMs=${_f(avg(oldSelUs))} selNewMs=${_f(avg(newSelUs))} '
    'selOldMinMax=${_f(mn(oldSelUs))}-${_f(mx(oldSelUs))} '
    'selNewMinMax=${_f(mn(newSelUs))}-${_f(mx(newSelUs))} selParity=$selParity '
    'selected=${newSel?.length ?? -1} pickHit=${newPick != null ? 1 : 0} '
    'rssMB=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)}',
  );
  c.dispose();
}

void main() {
  test('PICK_REAL', () => _bench(synthetic: false));
  test('PICK_1M', () => _bench(synthetic: true));
}
