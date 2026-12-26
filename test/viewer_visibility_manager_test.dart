// Phase 1 / P1-2: ViewerFrustum + VisibilityManager.
//
// Correctness oracle: the existing per-point `PointCloudScenePainter.isVectorVisible`
// (fed by the same shared matrices the painter uses). Tests assert zero false
// negatives: every point the painter would draw has its containing chunk kept.
import 'dart:ui' as ui;

import 'package:ditredi/ditredi.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/painting.dart' show Offset, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/scene_painter.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/visibility_manager.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _size = Size(1200, 540);

/// Grid cloud in source/PCD coordinates; returned viewer-space points are in
/// display order (voxel 0.08 m keeps every 4 m-spaced point: 100 display pts).
Future<(PointCloudViewerController, List<vm.Vector3>)> _gridController() async {
  final source = <Point3D>[];
  final viewer = <vm.Vector3>[];
  for (final x in <double>[-12, -6, 0, 6, 12]) {
    for (final y in <double>[-12, -6, 0, 6, 12]) {
      for (final z in <double>[-6, -2, 2, 6]) {
        source.add(Point3D(vm.Vector3(x, y, z)));
        viewer.add(vm.Vector3(x, z, -y));
      }
    }
  }
  final c = PointCloudViewerController(parser: FakePcdParser(points: source));
  await c.loadSnapshot('/fake/grid.pcd');
  c.updateViewerSize(_size);
  expect(c.displayPointCount, 100);
  return (c, viewer);
}

ViewerDevicePose _pose({
  vm.Vector3? position,
  vm.Quaternion? orientation,
  double t = 0,
}) => ViewerDevicePose(
  position: position ?? vm.Vector3(4, 0, 1),
  orientation: orientation ?? vm.Quaternion.identity(),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: t,
);

/// Oracle = the real painter's per-point `isVectorVisible`, fed the same
/// view-projection matrix + same `-pivot` vertex translation as the painter.
class _Oracle {
  _Oracle._(this.c, this.painter, this.matrix, this.effective, this.frustum);

  final PointCloudViewerController c;
  final PointCloudScenePainter painter;
  final vm.Matrix4 matrix;
  final vm.Matrix4 effective;
  final ViewerFrustum frustum;

  static _Oracle create(PointCloudViewerController c) {
    final repaint = ChangeNotifier();
    final painter = PointCloudScenePainter(
      camera: c.camera,
      config: c.viewerConfig,
      figuresBuilder: () => <Model3D>[Point3D(vm.Vector3.zero())],
      boundsBuilder: () => c.sceneBounds,
      perspectiveBuilder: () => c.perspective,
      matrixOverrideBuilder: () => c.buildFirstPersonCameraMatrix(),
      depthClipBuilder: () => c.poseCameraActive,
      repaint: repaint,
    );
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    painter.paint(canvas, _size);
    rec.endRecording().dispose();
    repaint.dispose();
    final matrix = c.poseCameraActive
        ? c.buildFirstPersonCameraMatrix()!
        : composeOrbitViewMatrix(
            c.camera,
            c.sceneBounds,
            perspective: c.perspective,
          );
    final pivot = c.pivotViewer;
    final effective = matrix.multiplied(
      vm.Matrix4.translationValues(-pivot.x, -pivot.y, -pivot.z),
    );
    final frustum = ViewerFrustum.fromViewProjection(
      effective,
      ViewerClipSpec(
        halfWidth: 600,
        halfHeight: 270,
        depthClip: c.poseCameraActive,
        maxDepth: kViewerOrbitMaxDepth,
      ),
    )!;
    return _Oracle._(c, painter, matrix, effective, frustum);
  }

  bool visible(vm.Vector3 world) {
    final q = vm.Vector3.copy(world)..sub(c.pivotViewer);
    matrix.perspectiveTransform(q);
    return painter.isVectorVisible(q);
  }

  ViewerFrustum get frustumForTest => frustum;
}

List<ViewerAabb> _boxesFromPoints(List<vm.Vector3> pts, double cell) {
  final groups = <String, List<vm.Vector3>>{};
  for (final p in pts) {
    final key =
        '${(p.x / cell).floor()}/${(p.y / cell).floor()}/${(p.z / cell).floor()}';
    groups.putIfAbsent(key, () => <vm.Vector3>[]).add(p);
  }
  final boxes = <ViewerAabb>[];
  for (final g in groups.values) {
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;
    for (final p in g) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.z < minZ) minZ = p.z;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
      if (p.z > maxZ) maxZ = p.z;
    }
    boxes.add(
      ViewerAabb(
        minX: minX,
        minY: minY,
        minZ: minZ,
        maxX: maxX,
        maxY: maxY,
        maxZ: maxZ,
      ),
    );
  }
  return boxes;
}

/// Oracle assertion for one scene: zero false negatives + (optionally) some
/// chunk-level culling. Returns (visiblePoints, keptChunks, culledChunks).
(int, int, int) _checkOracle(
  _Oracle oracle,
  List<vm.Vector3> points,
  double cell, {
  required String label,
  bool expectSomeCulling = false,
}) {
  final boxes = _boxesFromPoints(points, cell);
  var visiblePoints = 0;
  var kept = 0;
  var culled = 0;
  for (var b = 0; b < boxes.length; b++) {
    final box = boxes[b];
    var anyVisible = false;
    for (final p in points) {
      if (p.x < box.minX || p.x > box.maxX) continue;
      if (p.y < box.minY || p.y > box.maxY) continue;
      if (p.z < box.minZ || p.z > box.maxZ) continue;
      if (oracle.visible(p)) anyVisible = true;
    }
    final intersects = oracle.frustumForTest.intersectsAabb(box);
    if (anyVisible) {
      visiblePoints++;
      expect(
        intersects,
        isTrue,
        reason:
            '$label: chunk $b contains an oracle-visible point but was culled',
      );
    }
    if (!intersects) {
      expect(
        anyVisible,
        isFalse,
        reason: '$label: culled chunk $b still has an oracle-visible point',
      );
      culled++;
    } else {
      kept++;
    }
  }
  expect(
    visiblePoints,
    greaterThan(0),
    reason: '$label: scene should see points',
  );
  if (expectSomeCulling) {
    expect(
      culled,
      greaterThan(0),
      reason: '$label: expected some AABB culling',
    );
  }
  return (visiblePoints, kept, culled);
}

void main() {
  group('P1-2 ViewerFrustum — homogeneous clip semantics', () {
    test(
      'Orbit orthographic has NO near plane: negative-z points inside x/y stay visible; only z>5000 is culled',
      () {
        final frustum = ViewerFrustum.fromViewProjection(
          vm.Matrix4.identity(),
          const ViewerClipSpec(
            halfWidth: 100,
            halfHeight: 100,
            depthClip: false,
            maxDepth: kViewerOrbitMaxDepth,
          ),
        )!;
        // Legacy isVectorVisible(orbit): x/y inside ±100 and z <= 5000 only.
        expect(
          frustum.intersectsAabb(
            const ViewerAabb(
              minX: -1,
              minY: -1,
              minZ: -100.25,
              maxX: 1,
              maxY: 1,
              maxZ: -99.75,
            ),
          ),
          isTrue,
          reason:
              'negative depth is visible in orthographic orbit (no near plane)',
        );
        expect(
          frustum.intersectsAabb(
            const ViewerAabb(
              minX: -1,
              minY: -1,
              minZ: 5001,
              maxX: 1,
              maxY: 1,
              maxZ: 6000,
            ),
          ),
          isFalse,
          reason: 'entirely beyond z=5000',
        );
        // A box spanning from negative z up through the visible slab is kept.
        expect(
          frustum.intersectsAabb(
            const ViewerAabb(
              minX: -1,
              minY: -1,
              minZ: -7000,
              maxX: 1,
              maxY: 1,
              maxZ: 6000,
            ),
          ),
          isTrue,
        );
        expect(
          frustum.intersectsAabb(
            const ViewerAabb(
              minX: 100.5,
              minY: 0,
              minZ: 0,
              maxX: 110,
              maxY: 1,
              maxZ: 1,
            ),
          ),
          isFalse,
        );
        expect(
          frustum.intersectsAabb(
            const ViewerAabb(
              minX: 90,
              minY: 0,
              minZ: 0,
              maxX: 110,
              maxY: 1,
              maxZ: 1,
            ),
          ),
          isTrue,
          reason: 'AABB straddling the x boundary must be kept (p-vertex test)',
        );
      },
    );

    test(
      'Orbit perspective w handling: positive w uses planes; w crossing 0 is kept conservatively',
      () {
        // w = 1 - 0.001*z (a legacy-style pseudo-perspective matrix).
        final m = vm.Matrix4.identity()..setEntry(3, 2, -0.001);
        final f = ViewerFrustum.fromViewProjection(
          m,
          const ViewerClipSpec(
            halfWidth: 100,
            halfHeight: 100,
            depthClip: false,
            maxDepth: kViewerOrbitMaxDepth,
          ),
        )!;
        // z = 900..1100 -> w = +0.1 .. -0.1: sign flips; keep conservatively.
        expect(
          f.intersectsAabb(
            const ViewerAabb(
              minX: 1e6,
              minY: 1e6,
              minZ: 900,
              maxX: 1e6 + 1,
              maxY: 1e6 + 1,
              maxZ: 1100,
            ),
          ),
          isTrue,
          reason: 'w range crosses zero → cannot use fixed planes → keep',
        );
        // z = -2000..-1000 -> w = 3..2 (positive), x far outside → cull via plane.
        expect(
          f.intersectsAabb(
            const ViewerAabb(
              minX: 1e6,
              minY: 1e6,
              minZ: -2000,
              maxX: 1e6 + 1,
              maxY: 1e6 + 1,
              maxZ: -1000,
            ),
          ),
          isFalse,
        );
        // Same far z range but x within ±(100*w) ~ ±200..300 at some w → kept.
        expect(
          f.intersectsAabb(
            const ViewerAabb(
              minX: -10,
              minY: -10,
              minZ: -2000,
              maxX: 10,
              maxY: 10,
              maxZ: -1000,
            ),
          ),
          isTrue,
        );
      },
    );

    test(
      'invalid clip spec → null frustum; VisibilityManager falls back to ALL visible',
      () {
        expect(
          ViewerFrustum.fromViewProjection(
            vm.Matrix4.identity(),
            const ViewerClipSpec(
              halfWidth: 0,
              halfHeight: 270,
              depthClip: false,
            ),
          ),
          isNull,
        );
        final boxes = <ViewerAabb>[
          for (var i = 0; i < 5; i++)
            ViewerAabb(
              minX: i.toDouble(),
              minY: 0,
              minZ: 0,
              maxX: i + 0.5,
              maxY: 1,
              maxZ: 1,
            ),
        ];
        final vmgr = VisibilityManager();
        expect(vmgr.selectVisible(frustum: null, boxes: boxes), 5);
        expect(vmgr.visibleCount, 5);
        expect(vmgr.buffer.sublist(0, 5), <int>[0, 1, 2, 3, 4]);
        expect(
          vmgr.selectVisible(frustum: null, boxes: const <ViewerAabb>[]),
          0,
        );
        vmgr.clear();
        expect(vmgr.visibleCount, 0);
      },
    );
  });

  group('P1-2 VisibilityManager — real painter oracle (zero false negatives)', () {
    test(
      'Orbit orthographic: rotations / zoom / translation / pivot — every visible point chunk kept',
      () async {
        final (c, viewer) = await _gridController();
        addTearDown(c.dispose);
        final configs = <void Function()>[
          () {},
          () => c.camera.update(rotationX: 25, rotationY: 120, userScale: 6),
          () => c.camera.update(
            rotationX: -15,
            rotationY: 300,
            rotationZ: 10,
            userScale: 10,
            translation: const Offset(120, -60),
          ),
          () => c.camera.update(rotationX: 0, rotationY: 0, userScale: 2),
        ];
        var sawAnyCulling = false;
        for (var i = 0; i < configs.length; i++) {
          configs[i]();
          if (c.perspective) c.setPerspective(false);
          final oracle = _Oracle.create(c);
          final (_, kept, culled) = _checkOracle(
            oracle,
            viewer,
            4.0,
            label: 'orbit ortho config $i',
          );
          expect(kept + culled, greaterThan(0));
          if (culled > 0) sawAnyCulling = true;
        }
        // With the 10× zoom / rotated viewport at least some chunks leave the
        // x/y window (orthographic has no depth cull, so this also proves the
        // test would catch a too-aggressive x/y plane).
        expect(
          sawAnyCulling,
          isTrue,
          reason: 'zoomed orbit should cull at least some far chunks',
        );
      },
    );

    test(
      'Orbit perspective: no false negatives (including w crossing)',
      () async {
        final (c, viewer) = await _gridController();
        addTearDown(c.dispose);
        c.setPerspective(true);
        c.camera.update(rotationX: 20, rotationY: 150, userScale: 8);
        final oracle = _Oracle.create(c);
        _checkOracle(oracle, viewer, 4.0, label: 'orbit perspective');
      },
    );

    test(
      'First-person perspective: origin/rotated poses — visible chunks kept; behind and far chunks culled',
      () async {
        final (c, viewer) = await _gridController();
        addTearDown(c.dispose);
        final poses = <ViewerDevicePose>[
          _pose(t: 0),
          _pose(
            orientation: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), 1.2),
            t: 0.1,
          ),
          _pose(
            position: vm.Vector3(-2, 0, 1),
            orientation: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), -0.8),
            t: 0.2,
          ),
        ];
        var anyCull = false;
        for (var i = 0; i < poses.length; i++) {
          expect(c.activatePostDevicePose(poses[i]), isTrue);
          expect(c.poseCameraActive, isTrue);
          final oracle = _Oracle.create(c);
          final (_, _, culled) = _checkOracle(
            oracle,
            viewer,
            4.0,
            label: 'first-person pose $i',
            expectSomeCulling: true,
          );
          if (culled > 0) anyCull = true;
          // Points behind the camera must be culled by the near/w handling.
          final pose = c.firstPersonCameraPose!;
          final p = pose.position;
          final f = pose.forward;
          // AABB 5 m behind the anchor (and beyond), definitely outside.
          final behindCenter = p - f * 6.0;
          expect(
            oracle.frustumForTest.intersectsAabb(
              ViewerAabb(
                minX: behindCenter.x - 1,
                minY: behindCenter.y - 1,
                minZ: behindCenter.z - 1,
                maxX: behindCenter.x + 1,
                maxY: behindCenter.y + 1,
                maxZ: behindCenter.z + 1,
              ),
            ),
            isFalse,
            reason: 'chunk behind first-person camera must be culled',
          );
          // AABB far beyond far=300 m (forward is horizontal-ish).
          final farCenter = p + f * 400.0;
          expect(
            oracle.frustumForTest.intersectsAabb(
              ViewerAabb(
                minX: farCenter.x - 1,
                minY: farCenter.y - 1,
                minZ: farCenter.z - 1,
                maxX: farCenter.x + 1,
                maxY: farCenter.y + 1,
                maxZ: farCenter.z + 1,
              ),
            ),
            isFalse,
            reason: 'chunk beyond first-person far plane must be culled',
          );
        }
        expect(anyCull, isTrue);
      },
    );

    test('First-person orthographic option: no false negatives', () async {
      final (c, viewer) = await _gridController();
      addTearDown(c.dispose);
      expect(c.activatePostDevicePose(_pose(t: 0)), isTrue);
      c.setPerspective(false);
      expect(c.firstPersonPerspectiveActive, isFalse);
      final oracle = _Oracle.create(c);
      _checkOracle(oracle, viewer, 4.0, label: 'first-person ortho');
    });

    test(
      'VisibilityManager indices match the oracle & reuse its buffer across calls',
      () async {
        final (c, viewer) = await _gridController();
        addTearDown(c.dispose);
        expect(c.activatePostDevicePose(_pose(t: 0)), isTrue);
        final oracle = _Oracle.create(c);
        final boxes = _boxesFromPoints(viewer, 4.0);
        final vmgr = VisibilityManager();
        final n = vmgr.selectVisible(
          frustum: oracle.frustumForTest,
          boxes: boxes,
        );
        final firstBuffer = vmgr.buffer;
        expect(n, greaterThan(0));
        expect(n, lessThan(boxes.length));
        final selected = <int>{};
        for (var i = 0; i < n; i++) {
          selected.add(vmgr.buffer[i]);
          expect(
            oracle.frustumForTest.intersectsAabb(boxes[vmgr.buffer[i]]),
            isTrue,
          );
        }
        for (var b = 0; b < boxes.length; b++) {
          if (oracle.frustumForTest.intersectsAabb(boxes[b])) {
            expect(
              selected.contains(b),
              isTrue,
              reason: 'chunk $b should be selected',
            );
          }
        }
        // Reuse: the same typed buffer object is retained across calls.
        vmgr.selectVisible(frustum: oracle.frustumForTest, boxes: boxes);
        expect(identical(vmgr.buffer, firstBuffer), isTrue);
        // Fallback call keeps the buffer and marks every chunk visible.
        expect(vmgr.selectVisible(frustum: null, boxes: boxes), boxes.length);
        expect(vmgr.visibleCount, boxes.length);
      },
    );
  });
}
