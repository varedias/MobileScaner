// Phase 2 / P2-1: interaction-phase deferral of Orbit full colour refresh.
//
// Phone baseline showed Orbit drag on real 279k performed 110 full-display
// colour passes × ~11 ms for one 4-swipe gesture (synthetic 1M: 29 × 30–60 ms).
// While `isInteracting`, a moved camera C now:
//   * updates the plan only;
//   * leaves anchors + previous colour buffer frozen;
//   * marks the colour layer globally invalid and requests a full pass;
//   * performs ONE EMA-anchor + full-display recolour after the 180 ms gesture
//     restore timer.
// Non-interactive camera moves keep updating immediately. Focus/mode changes at
// the same C are not affected. Data/display/submitted metrics are untouched.
import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _size = Size(1200, 540);

int _u32(int v) => v & 0xFFFFFFFF;

ViewerDevicePose _pose({vm.Vector3? position, vm.Quaternion? orientation}) =>
    ViewerDevicePose(
      position: position ?? vm.Vector3.zero(),
      orientation: orientation ?? vm.Quaternion.identity(),
      gravityWorld: vm.Vector3(0, 0, -9.81),
      timestamp: 0,
    );

int _expectedDistanceColor(PointCloudViewerController c, vm.Vector3 p) {
  final cam = c.cameraWorldPositionViewer;
  final dx = p.x - cam.x;
  final dy = p.y - cam.y;
  final dz = p.z - cam.z;
  final d = math.sqrt(dx * dx + dy * dy + dz * dz);
  final near = c.debugDistanceAnchorNear!;
  final far = c.debugDistanceAnchorFar!;
  final t = ((d - near) / (far - near)).clamp(0.0, 1.0);
  return CameraDistanceColors.at(t);
}

ScaleStartDetails _start(Offset at) =>
    ScaleStartDetails(focalPoint: at, localFocalPoint: at, pointerCount: 1);

ScaleUpdateDetails _update(
  Offset at,
  Offset delta, {
  int pointerCount = 1,
  double scale = 1.0,
}) => ScaleUpdateDetails(
  focalPoint: at,
  localFocalPoint: at,
  focalPointDelta: delta,
  pointerCount: pointerCount,
  scale: scale,
);

Future<void> _waitRestore() =>
    Future<void>.delayed(const Duration(milliseconds: 240));

void main() {
  test(
    'Orbit drag defers full colour/anchor work: frozen during gesture, explicitly invalid, exactly one EMA full pass on restore',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/a.pcd');
      c.setColorMode(ViewerColorMode.flat);
      c.setColorMode(ViewerColorMode.distance); // snap anchors at orbit eye
      expect(c.debugDistanceAnchorNear, isNotNull);
      expect(c.debugDynamicColorBuffer, hasLength(12));
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final inc0 = c.debugIncrementalColorAppendCount;
      final buf0 = c.debugDynamicColorBuffer!;
      final rotY0 = c.rotationY;
      final disp0 = c.debugDisplayPoints.length;

      c.onScaleStart(_start(const Offset(600, 270)));
      expect(c.isInteracting, isTrue);
      // Four camera moves in one gesture → one plan update each, zero colour
      // passes, zero anchor moves, one global invalidation.
      for (var i = 0; i < 4; i++) {
        c.onScaleUpdate(
          _update(
            Offset(600 - 45.0 * (i + 1), 270 - 18.0 * (i + 1)),
            const Offset(-45, -18),
          ),
        );
      }
      expect(c.rotationY, isNot(rotY0));
      expect(c.isInteracting, isTrue);
      expect(
        c.debugDistanceAnchorNear,
        near0,
        reason: 'anchors stay frozen for the whole gesture',
      );
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'no full colour pass while the gesture is active',
      );
      expect(c.debugIncrementalColorAppendCount, inc0);
      expect(
        c.debugDynamicColorBuffer,
        orderedEquals(buf0),
        reason: 'previous valid colour buffer is kept during the gesture',
      );
      expect(
        c.debugColorsGloballyInvalid,
        isTrue,
        reason: 'stale colours vs final C must be explicitly flagged',
      );
      expect(c.debugDisplayPoints.length, disp0);
      expect(c.sourcePointCount, 12);
      expect(c.submittedPointCount, c.visibleChunkPointCount);
      expect(c.visiblePointCount == null || c.visiblePointCount! <= 12, isTrue);

      // Gesture end → 180 ms timer → ONE EMA anchor update + full display pass.
      c.onScaleEnd(ScaleEndDetails());
      await _waitRestore();
      expect(c.isInteracting, isFalse);
      final near1 = c.debugDistanceAnchorNear!;
      final far1 = c.debugDistanceAnchorFar!;
      expect(
        near1 != near0 || far1 != far0,
        isTrue,
        reason: 'final camera C changes the anchor distribution once',
      );
      expect(c.debugAnchorGeneration, gen0 + 1);
      expect(
        c.debugFullColorRefreshCount,
        full0 + 1,
        reason: 'exactly one full pass for the whole gesture',
      );
      expect(c.debugIncrementalColorAppendCount, inc0);
      expect(
        c.debugLastFullColorWriteCount,
        12,
        reason: 'restore recolours ALL display points, not only visible/new',
      );
      expect(c.debugLastIncrementalColorWriteCount, 0);
      expect(c.debugColorsGloballyInvalid, isFalse);
      final buf1 = c.debugDynamicColorBuffer!;
      expect(buf1, hasLength(12));
      expect(buf1, isNot(orderedEquals(buf0)));
      for (var i = 0; i < 12; i++) {
        expect(
          _u32(buf1[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
          reason:
              'post-gesture full pass must colour index $i with final C/anchors',
        );
      }
      expect(c.submittedStride, 1);
      expect(c.submittedPointCount, c.visibleChunkPointCount);
    },
  );

  test(
    'first-person pinch zoom during a gesture keeps C unchanged → no anchor/full colour pass during or after restore',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/a.pcd');
      expect(c.activatePostDevicePose(_pose()), isTrue);
      c.setColorMode(ViewerColorMode.flat);
      c.setColorMode(ViewerColorMode.distance); // snap at C=(0,0,0)
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final lastFull0 = c.debugLastFullColorWriteCount;
      final buf0 = c.debugDynamicColorBuffer!;
      final cam0 = c.cameraWorldPositionViewer;
      final user0 = c.userScale;

      c.onScaleStart(_start(const Offset(600, 270)));
      expect(c.isInteracting, isTrue);
      c.onScaleUpdate(
        _update(
          const Offset(610, 275),
          const Offset(10, 5),
          pointerCount: 2,
          scale: 1.25,
        ),
      );
      expect(
        c.userScale,
        isNot(user0),
        reason: 'pinch changes the focal scale',
      );
      expect(c.cameraWorldPositionViewer, cam0, reason: 'C unchanged');
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(c.debugFullColorRefreshCount, full0);
      expect(c.debugDynamicColorBuffer, orderedEquals(buf0));
      expect(c.debugColorsGloballyInvalid, isFalse);

      c.onScaleEnd(ScaleEndDetails());
      await _waitRestore();
      expect(c.isInteracting, isFalse);
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'same C → restore does not need a colour pass',
      );
      expect(c.debugDynamicColorBuffer, orderedEquals(buf0));
      expect(c.debugColorsGloballyInvalid, isFalse);
      expect(
        c.debugLastFullColorWriteCount,
        lastFull0,
        reason: 'no full pass happened during or after the pinch',
      );
    },
  );

  test(
    'non-interactive Orbit camera.update still updates anchors + full colour immediately (deferral only while interacting)',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/a.pcd');
      c.setColorMode(ViewerColorMode.flat);
      c.setColorMode(ViewerColorMode.distance);
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final buf0 = c.debugDynamicColorBuffer!;

      c.camera.update(rotationY: 32, rotationX: -14);
      final near1 = c.debugDistanceAnchorNear!;
      final far1 = c.debugDistanceAnchorFar!;
      expect(near1 != near0 || far1 != far0, isTrue);
      expect(c.debugAnchorGeneration, gen0 + 1);
      expect(c.debugFullColorRefreshCount, full0 + 1);
      expect(c.debugLastFullColorWriteCount, 12);
      expect(c.debugColorsGloballyInvalid, isFalse);
      expect(c.debugDynamicColorBuffer, isNot(orderedEquals(buf0)));
      for (var i = 0; i < 12; i++) {
        expect(
          _u32(c.debugDynamicColorBuffer![i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
        );
      }
    },
  );
}
