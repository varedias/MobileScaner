// Phase 1 / P1-7: live incremental append + distance-anchor consistency.
//
// Default live path (10 Hz distance mode):
//  * display list grows in place (same identity); chunks append locally (no
//    full chunk rebuild); no full colour-list / active-list rebuild;
//  * anchors stay FROZEN; only new display colour indices are written, old
//    entries remain bit-identical; new points use the current valid anchors;
//  * first-person rotation at the same C leaves anchors + colour buffer
//    untouched; viewport/chunk-visibility changes never touch them;
//  * moving the camera position C updates anchors (EMA) and performs ONE
//    explicitly tracked full-display recolour (last full write count == display);
//  * Focus count is incremental on append; Focus modulation still applies to
//    new points without changing old colours.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

int _u32(int v) => v & 0xFFFFFFFF;

/// Viewer-space point (x, y, z) → PCD source coords: (x, -z, y).
List<double> _src(vm.Vector3 viewer) => <double>[viewer.x, -viewer.z, viewer.y];

Uint8List _previewBytes(List<vm.Vector3> viewerPoints) {
  final data = ByteData(viewerPoints.length * 16);
  for (var i = 0; i < viewerPoints.length; i++) {
    final s = _src(viewerPoints[i]);
    data.setFloat32(i * 16, s[0], Endian.little);
    data.setFloat32(i * 16 + 4, s[1], Endian.little);
    data.setFloat32(i * 16 + 8, s[2], Endian.little);
    data.setFloat32(i * 16 + 12, 0, Endian.little);
  }
  return data.buffer.asUint8List();
}

void _append(PointCloudViewerController c, List<vm.Vector3> viewerPoints) {
  c.appendLivePreviewPoints(_previewBytes(viewerPoints), totalPoints: 0);
}

ViewerDevicePose _poseAt(vm.Vector3 source, {vm.Quaternion? q, double t = 0}) =>
    ViewerDevicePose(
      position: source,
      orientation: q ?? vm.Quaternion.identity(),
      gravityWorld: vm.Vector3(0, 0, -9.81),
      timestamp: t,
    );

int _expectedDistanceColor(PointCloudViewerController c, vm.Vector3 viewerPos) {
  final cam = c.cameraWorldPositionViewer;
  final dx = viewerPos.x - cam.x;
  final dy = viewerPos.y - cam.y;
  final dz = viewerPos.z - cam.z;
  final d = math.sqrt(dx * dx + dy * dy + dz * dz);
  final near = c.debugDistanceAnchorNear!;
  final far = c.debugDistanceAnchorFar!;
  final t = ((d - near) / (far - near)).clamp(0.0, 1.0);
  return CameraDistanceColors.at(t);
}

void main() {
  test(
    'live append: anchors frozen, only new colour indices written, old colours unchanged, same display list, local chunks, no full rebuild',
    () {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(const Size(800, 600));
      c.beginLivePreview();
      // Real live path: device-follow first-person. C = device position and the
      // local follow bounds (±15 m) stay fixed, so appends never move C/anchor.
      c.setFollowEnabled(true);
      c.updateDevicePose(_poseAt(vm.Vector3.zero(), t: 0));
      expect(c.followActive, isTrue);
      expect(c.firstPersonFollowingDevice, isTrue);

      // 4×4 grid in the x/y plane (0.5 m spacing → distinct ultra voxels).
      final b1 = <vm.Vector3>[
        for (var ix = 0; ix < 4; ix++)
          for (var iy = 0; iy < 4; iy++)
            vm.Vector3(1.0 + ix * 0.5, iy * 0.5, 0),
      ];
      _append(c, b1);
      expect(c.displayPointCount, 16);
      expect(c.submittedPointCount, lessThanOrEqualTo(16));
      expect(c.submittedPointCount, greaterThan(0));
      expect(c.debugDynamicColorBuffer, hasLength(16));

      final token = c.debugDisplayListIdentity;
      final chunkBuilds = c.debugChunkBuildCount;
      final chunksAfterFirst = c.totalChunkCount;
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final inc0 = c.debugIncrementalColorAppendCount;
      expect(
        full0,
        greaterThanOrEqualTo(1),
        reason:
            'first append initialises the colour layer with one controlled full pass',
      );
      final oldBuffer = Int32List.fromList(c.debugDynamicColorBuffer!);
      final camera = c.cameraWorldPositionViewer;

      // Batch 2: a near point (new chunk in the scanned area) + 4 far-away
      // points that create/extend other chunks.
      final b2 = <vm.Vector3>[
        vm.Vector3(2.25, 2.0, 0),
        vm.Vector3(20.0, 0, 0),
        vm.Vector3(20.5, 0.5, 0),
        vm.Vector3(20.0, 1.0, 0),
        vm.Vector3(20.5, 1.5, 0),
      ];
      _append(c, b2);
      expect(c.displayPointCount, 21);
      expect(
        identical(c.debugDisplayListIdentity, token),
        isTrue,
        reason:
            'live append must grow _displayPoints in place (addAll), not spread-copy it',
      );
      expect(
        c.debugChunkBuildCount,
        chunkBuilds,
        reason: 'append must not rebuild all chunks',
      );
      expect(c.totalChunkCount, greaterThan(chunksAfterFirst));
      expect(
        c.debugDistanceAnchorNear,
        near0,
        reason: 'anchors are frozen during live append',
      );
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'incremental append must not perform a full colour pass',
      );
      expect(c.debugIncrementalColorAppendCount, inc0 + 1);
      expect(
        c.debugLastIncrementalColorWriteCount,
        5,
        reason: 'only the 5 new display indices are written',
      );
      expect(c.debugLastFullColorWriteCount, 0);
      final buf2 = c.debugDynamicColorBuffer!;
      expect(buf2, hasLength(21));
      for (var i = 0; i < 16; i++) {
        expect(
          buf2[i],
          oldBuffer[i],
          reason:
              'old display index $i must keep its exact colour after append',
        );
      }
      for (var i = 16; i < 21; i++) {
        expect(
          _u32(buf2[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
          reason: 'new index $i uses the frozen anchors and current camera C',
        );
      }
      expect(c.cameraWorldPositionViewer, camera);

      // Batch 3: more far points in a new direction; batch-2 entries are now
      // "old" and must also stay bit-identical.
      final b3 = <vm.Vector3>[
        vm.Vector3(-20.0, 0, 0),
        vm.Vector3(-20.5, 0.5, 0),
      ];
      _append(c, b3);
      expect(c.displayPointCount, 23);
      expect(identical(c.debugDisplayListIdentity, token), isTrue);
      expect(c.debugChunkBuildCount, chunkBuilds);
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(c.debugFullColorRefreshCount, full0);
      expect(c.debugIncrementalColorAppendCount, inc0 + 2);
      expect(c.debugLastIncrementalColorWriteCount, 2);
      final buf3 = c.debugDynamicColorBuffer!;
      expect(buf3, hasLength(23));
      for (var i = 0; i < 21; i++) {
        expect(
          buf3[i],
          buf2[i],
          reason:
              'all previously coloured indices (including batch 2) stay exact',
        );
      }
      for (var i = 21; i < 23; i++) {
        expect(
          _u32(buf3[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
        );
      }
      expect(c.submittedPointCount, lessThanOrEqualTo(23));
      expect(c.submittedPointCount, greaterThan(0));
      // Selection mask / Focus count were not involved here; no selection.
      expect(c.hasSelection, isFalse);
      expect(c.selectedCount, 0);
    },
  );

  test(
    'rotation-only + first-person zoom + viewport/chunk-visibility changes leave anchors and colour buffer untouched; camera position move = anchors change + ONE tracked full recolour',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/a.pcd');
      c.updateViewerSize(const Size(1200, 540));
      c.setFollowEnabled(true);
      c.updateDevicePose(_poseAt(vm.Vector3(4, 0, 1), t: 0));
      // Deterministic snap of anchors at C=(4,1,0) via flat → distance.
      c.setColorMode(ViewerColorMode.flat);
      c.setColorMode(ViewerColorMode.distance);
      expect(c.debugDistanceAnchorNear, isNotNull);
      expect(c.debugDynamicColorBuffer, hasLength(12));
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final inc0 = c.debugIncrementalColorAppendCount;
      final buf0 = Int32List.fromList(c.debugDynamicColorBuffer!);
      final c0 = c.cameraWorldPositionViewer;
      expect(c0.x, closeTo(4, 1e-6));

      // First-person rotation only (same C): anchors + colours untouched.
      final qYaw90 = vm.Quaternion.axisAngle(
        vm.Vector3(0, 0, 1),
        1.5707963267948966,
      );
      c.updateDevicePose(_poseAt(vm.Vector3(4, 0, 1), q: qYaw90, t: 0.2));
      expect(c.cameraWorldPositionViewer.x, closeTo(4, 1e-6));
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(
        c.debugAnchorGeneration,
        gen0,
        reason: 'rotation-only at converged anchors is not an anchor update',
      );
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'rotation-only must not trigger any full colour pass',
      );
      expect(c.debugIncrementalColorAppendCount, inc0);
      expect(c.debugDynamicColorBuffer, orderedEquals(buf0));
      expect(c.debugColorsGloballyInvalid, isFalse);

      // First-person pinch zoom changes projection only, not C or colours.
      final planGen0 = c.debugRenderPlanGeneration;
      c.camera.update(userScale: 4.2);
      expect(c.debugRenderPlanGeneration, greaterThan(planGen0));
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(c.debugFullColorRefreshCount, full0);
      expect(c.debugDynamicColorBuffer, orderedEquals(buf0));

      // Viewport / chunk-visibility change: scheduler plan is recomputed, but
      // anchors & colour layer are not touched (even if visible chunks change).
      final visBefore = c.visibleChunkPointCount;
      c.updateViewerSize(const Size(320, 160));
      expect(c.debugRenderPlanGeneration, greaterThan(planGen0));
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(c.debugFullColorRefreshCount, full0);
      expect(c.debugIncrementalColorAppendCount, inc0);
      expect(c.debugDynamicColorBuffer, orderedEquals(buf0));
      // Plan still classifies the new viewport (all-visible fallback or fewer
      // chunks); no assertion on a particular count, just that metrics remain
      // ordered and data is untouched.
      expect(c.visibleChunkPointCount, lessThanOrEqualTo(c.displayPointCount));
      expect(visBefore, lessThanOrEqualTo(c.displayPointCount));

      // Camera position C moves to (10,1,0): EMA anchors change + exactly one
      // full-display recolour (12 writes), not an append-only patch.
      c.updateDevicePose(_poseAt(vm.Vector3(10, 0, 1), t: 0.3));
      final near1 = c.debugDistanceAnchorNear!;
      final far1 = c.debugDistanceAnchorFar!;
      expect(
        near1 != near0 || far1 != far0,
        isTrue,
        reason: 'camera C change updates the anchor distribution',
      );
      expect(c.debugAnchorGeneration, gen0 + 1);
      expect(c.debugFullColorRefreshCount, full0 + 1);
      expect(c.debugIncrementalColorAppendCount, inc0);
      expect(
        c.debugLastFullColorWriteCount,
        12,
        reason:
            'controlled refresh writes ALL display points, not only visible/new ones',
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
              'post-move full pass must recolour every display index $i with the new anchors',
        );
      }
      expect(c.cameraWorldPositionViewer.x, closeTo(10, 1e-6));
      expect(c.displayPointCount, 12);
      expect(c.sourcePointCount, 12);
    },
  );

  test(
    'Focus active during live append: count increments for new in-sphere points only, old colours unchanged, new points get highlight/dim with frozen anchors',
    () {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(const Size(800, 600));
      c.beginLivePreview();
      // Device-follow first-person at the origin, facing +X, so the whole grid
      // is in front and C / follow bounds stay fixed across appends.
      c.setFollowEnabled(true);
      c.updateDevicePose(_poseAt(vm.Vector3.zero(), t: 0));
      expect(c.followActive, isTrue);
      final b1 = <vm.Vector3>[
        for (var ix = 0; ix < 4; ix++)
          for (var iy = 0; iy < 4; iy++)
            vm.Vector3(1.0 + ix * 0.5, iy * 0.5, 0),
      ];
      _append(c, b1);
      expect(c.displayPointCount, 16);

      Offset? target;
      for (final p in c.debugDisplayPoints) {
        final s = c.projectToScreen(p.position);
        if (s != null && s.dx >= 0 && s.dx <= 800 && s.dy >= 0 && s.dy <= 600) {
          target = s;
          break;
        }
      }
      expect(target, isNotNull);
      expect(c.focusAt(target!), isTrue);
      expect(c.focusHasSelection, isTrue);
      final centre = c.focusState.centerViewer!;
      final oldFocusCount = c.focusState.selectedCount;
      expect(oldFocusCount, greaterThan(0));
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final inc0 = c.debugIncrementalColorAppendCount;
      final oldBuffer = Int32List.fromList(c.debugDynamicColorBuffer!);
      expect(oldBuffer, hasLength(16));

      // 4 points inside the 1.2 m Focus sphere + 1 far outside point.
      final inside = <vm.Vector3>[
        centre + vm.Vector3(0.25, 0, 0),
        centre + vm.Vector3(-0.25, 0, 0),
        centre + vm.Vector3(0, 0.25, 0),
        centre + vm.Vector3(0, 0, 0.25),
      ];
      final outside = centre + vm.Vector3(8, 8, 0);
      final added = <vm.Vector3>[...inside, outside];
      _append(c, added);
      expect(c.displayPointCount, 21);
      expect(
        c.focusState.selectedCount,
        oldFocusCount + 4,
        reason:
            'incremental Focus count adds only the new points inside the sphere',
      );
      expect(
        c.debugDistanceAnchorNear,
        near0,
        reason: 'Focus / append never move anchors',
      );
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'Focus append is incremental, no full colour pass',
      );
      expect(c.debugIncrementalColorAppendCount, inc0 + 1);
      expect(c.debugLastIncrementalColorWriteCount, 5);
      expect(c.debugLastFullColorWriteCount, 0);

      final buf = c.debugDynamicColorBuffer!;
      expect(buf, hasLength(21));
      for (var i = 0; i < 16; i++) {
        expect(
          buf[i],
          oldBuffer[i],
          reason:
              'old colours including Focus highlight/dim stay exact on append',
        );
      }
      for (var k = 0; k < 4; k++) {
        final idx = 16 + k;
        expect(
          _u32(buf[idx]),
          _u32(FocusColorModulator.highlightArgb),
          reason: 'new inside point ${idx - 16} is highlighted',
        );
        expect(c.debugDisplayPoints[idx].position, added[k]);
      }
      expect(
        _u32(buf[20]),
        _u32(
          FocusColorModulator.apply(
            _expectedDistanceColor(c, added[4]),
            focused: false,
          ),
        ),
        reason: 'new outside point is dimmed but retains its distance hue',
      );
      expect(
        c.focusState.selectedCount,
        lessThanOrEqualTo(c.displayPointCount),
      );
      expect(c.displayPointCount, 21);
    },
  );

  test(
    'free-orbit live preview also freezes C, bounds and anchors after the first batch; later appends are incremental with old colours unchanged even when points extend beyond the first framing',
    () {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(const Size(800, 600));
      c.beginLivePreview();
      // No pose → free-orbit preview. The first batch frames the cloud.
      _append(c, <vm.Vector3>[
        vm.Vector3(0, 0, 0),
        vm.Vector3(0.5, 0.5, 0),
        vm.Vector3(1.0, 1.0, 0),
        vm.Vector3(1.5, 1.5, 0),
      ]);
      expect(c.displayPointCount, 4);
      final c0 = c.cameraWorldPositionViewer;
      final bounds0 = c.sceneBounds;
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final inc0 = c.debugIncrementalColorAppendCount;
      final token = c.debugDisplayListIdentity;
      final buf0 = Int32List.fromList(c.debugDynamicColorBuffer!);

      // A far point that would have expanded the bounds (and moved the orbit
      // eye) under the old full-rebuild behaviour.
      _append(c, <vm.Vector3>[vm.Vector3(30, 0, 0), vm.Vector3(30.5, 0.5, 0)]);
      expect(c.displayPointCount, 6);
      expect(identical(c.debugDisplayListIdentity, token), isTrue);
      expect(c.cameraWorldPositionViewer.x, closeTo(c0.x, 1e-12));
      expect(c.cameraWorldPositionViewer.y, closeTo(c0.y, 1e-12));
      expect(c.cameraWorldPositionViewer.z, closeTo(c0.z, 1e-12));
      expect(
        c.sceneBounds.max.x,
        bounds0.max.x,
        reason: 'orbit bounds are frozen after the first live batch',
      );
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'no full recolour for later orbit live appends',
      );
      expect(c.debugIncrementalColorAppendCount, inc0 + 1);
      expect(c.debugLastIncrementalColorWriteCount, 2);
      final buf = c.debugDynamicColorBuffer!;
      expect(buf, hasLength(6));
      for (var i = 0; i < 4; i++) {
        expect(
          buf[i],
          buf0[i],
          reason: 'orbit live append must not disturb existing colours',
        );
      }
      for (var i = 4; i < 6; i++) {
        expect(
          _u32(buf[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
        );
      }
      // Data/chunks grow locally; the far points may be culled from submission
      // but remain in display & the colour buffer.
      expect(c.totalChunkCount, greaterThanOrEqualTo(2));
      expect(c.submittedPointCount, lessThanOrEqualTo(6));
      expect(c.sourcePointCount, 6);
    },
  );

  test(
    'height/flat live append still grows in place and rebuilds static colours; chunks stay local; no stale dynamic buffer',
    () {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      c.updateViewerSize(const Size(800, 600));
      c.beginLivePreview();
      _append(c, <vm.Vector3>[
        vm.Vector3(0, 0, 0),
        vm.Vector3(0.5, 0.5, 0),
        vm.Vector3(1.0, 1.0, 0),
        vm.Vector3(1.5, 1.5, 0),
      ]);
      expect(c.displayPointCount, 4);
      expect(c.debugDynamicColorBuffer, isNotNull);
      c.setColorMode(ViewerColorMode.height);
      expect(c.debugDynamicColorBuffer, isNull);
      final token = c.debugDisplayListIdentity;
      final chunkBuilds = c.debugChunkBuildCount;

      _append(c, <vm.Vector3>[
        vm.Vector3(2.0, 2.0, 0),
        vm.Vector3(2.5, 2.5, 0),
      ]);
      expect(c.displayPointCount, 6);
      expect(identical(c.debugDisplayListIdentity, token), isTrue);
      expect(c.debugChunkBuildCount, chunkBuilds);
      expect(c.debugBasePoints, hasLength(6));
      expect(c.debugDynamicColorBuffer, isNull);
      expect(c.debugBasePoints.every((p) => p.color != null), isTrue);

      c.setColorMode(ViewerColorMode.flat);
      _append(c, <vm.Vector3>[vm.Vector3(3.0, 3.0, 0)]);
      expect(c.displayPointCount, 7);
      expect(identical(c.debugDisplayListIdentity, token), isTrue);
      expect(c.debugChunkBuildCount, chunkBuilds);
      expect(c.debugDynamicColorBuffer, isNull);
      expect(
        c.debugBasePoints.every((p) => p.color == const Color(0xFFFFFFFF)),
        isTrue,
      );
      expect(c.sourcePointCount, 7);
    },
  );
}
