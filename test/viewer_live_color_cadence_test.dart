// Phase 2 / P2-3 — live real-time mapping colour cadence & pose path.
//
// During device-follow live mapping the pose tick moves C every time. Previously
// every tick performed a full-display colour pass (real 111k ~11ms; synth 509k
// ~44ms) + Focus recount + `_activePoints` full copy. Now:
//   * moving C while live-follow coalesces anchor/colour full passes to the
//     cadence interval (first move / elapsed interval / trailing timer / settle);
//   * previous valid colours + anchors stay frozen between passes, explicitly
//     flagged globally invalid;
//   * live append during a deferred pass writes only new display indices with
//     the current frozen anchors and leaves the old buffer untouched;
//   * pose samples skip the O(N) `_activePoints` rebuild and Focus recount on
//     the chunk path (display/selection/Focus membership unchanged);
//   * a stationary pose stream settles EMA anchors but coalesces its full pass
//     to the same cadence; non-live pose updates keep immediate EMA+full.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Size;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _size = Size(800, 600);

int _u32(int v) => v & 0xFFFFFFFF;

/// Viewer-space points on a 4×3 grid in front of the follow camera; converted
/// to PCD source coords for append bytes (source = viewer(x, -z, y)).
List<vm.Vector3> _viewerPoints() => <vm.Vector3>[
  for (var ix = 0; ix < 4; ix++)
    for (var iy = 0; iy < 3; iy++) vm.Vector3(1.0 + ix * 0.5, iy * 0.5, 0),
];

Uint8List _previewBytes(List<vm.Vector3> viewerPoints) {
  final data = ByteData(viewerPoints.length * 16);
  for (var i = 0; i < viewerPoints.length; i++) {
    final v = viewerPoints[i];
    data.setFloat32(i * 16, v.x, Endian.little);
    data.setFloat32(i * 16 + 4, -v.z, Endian.little);
    data.setFloat32(i * 16 + 8, v.y, Endian.little);
    data.setFloat32(i * 16 + 12, 0, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// Device source (x,0,2) → viewer C=(x,2,0), forward +X, gravity down.
ViewerDevicePose _poseAtX(double x, {double t = 0}) => ViewerDevicePose(
  position: vm.Vector3(x, 0, 2),
  orientation: vm.Quaternion.identity(),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: t,
);

/// Device pose whose smoothed target equals the current viewer C, so repeated
/// pose ticks keep C exactly unchanged (stationary pose stream).
ViewerDevicePose _holdPoseAtCurrentC(
  PointCloudViewerController c, {
  double t = 0,
}) {
  final cam = c.cameraWorldPositionViewer;
  return ViewerDevicePose(
    position: vm.Vector3(cam.x, -cam.z, cam.y),
    orientation: vm.Quaternion.identity(),
    gravityWorld: vm.Vector3(0, 0, -9.81),
    timestamp: t,
  );
}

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

// Wait just past the cadence tick (timer fires at the interval). A shorter
// margin means subsequent hold-pose updates happen soon after the full pass,
// keeping the "same-C settle is deferred" assertion robust under host load.
Future<void> _waitCadence() => Future<void>.delayed(
  const Duration(milliseconds: kViewerLiveColorRefreshIntervalMs + 40),
);

Future<PointCloudViewerController> _liveController() async {
  final c = PointCloudViewerController(parser: FakePcdParser());
  c.updateViewerSize(_size);
  c.beginLivePreview();
  c.setFollowEnabled(true);
  c.updateDevicePose(_poseAtX(0)); // C=(0,2,0), follow bounds fixed ±15
  final pts = _viewerPoints();
  c.appendLivePreviewPoints(_previewBytes(pts), totalPoints: pts.length);
  expect(c.displayPointCount, pts.length);
  expect(c.followActive, isTrue);
  return c;
}

void main() {
  test(
    'live follow pose ticks coalesce colours/anchors to cadence; old buffer frozen + invalid between; trailing timer does ONE full pass; no active-list rebuild',
    () async {
      final c = await _liveController();
      addTearDown(c.dispose);
      final display = c.displayPointCount;
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final gen0 = c.debugAnchorGeneration;
      final full0 = c.debugFullColorRefreshCount;
      final active0 = c.debugActiveListRebuildCount;
      final buf0 = c.debugDynamicColorBuffer!;
      expect(buf0, hasLength(display));

      // Two pose ticks within the cadence interval: C moves each tick but the
      // full colour pass is deferred; anchors/buffer stay frozen and invalid
      // is explicit. Pose path must not rebuild the active list.
      c.updateDevicePose(_poseAtX(0.5, t: 1));
      c.updateDevicePose(_poseAtX(1.0, t: 2));
      // Position smoothing converges toward 1.0 (not necessarily exact in 2 ticks).
      expect(c.cameraWorldPositionViewer.x, closeTo(1.0, 0.02));
      expect(c.debugDistanceAnchorNear, near0);
      expect(c.debugDistanceAnchorFar, far0);
      expect(c.debugAnchorGeneration, gen0);
      expect(
        c.debugFullColorRefreshCount,
        full0,
        reason: 'no full display colour pass on each live pose tick',
      );
      expect(c.debugDynamicColorBuffer, orderedEquals(buf0));
      expect(c.debugColorsGloballyInvalid, isTrue);
      expect(c.debugLiveColorRefreshPending, isTrue);
      expect(c.debugLiveColorDeferrals, greaterThanOrEqualTo(2));
      expect(
        c.debugActiveListRebuildCount,
        active0,
        reason: 'pose path skips _activePoints full copy on chunk path',
      );
      expect(c.submittedPointCount, lessThanOrEqualTo(display));

      // Trailing timer fires once at the cadence → EMA anchors + FULL pass.
      await _waitCadence();
      final near1 = c.debugDistanceAnchorNear!;
      final far1 = c.debugDistanceAnchorFar!;
      expect(near1 != near0 || far1 != far0, isTrue);
      expect(c.debugAnchorGeneration, gen0 + 1);
      expect(
        c.debugFullColorRefreshCount,
        full0 + 1,
        reason: 'one coalesced full pass for both deferred pose ticks',
      );
      expect(c.debugLastFullColorWriteCount, display);
      expect(c.debugColorsGloballyInvalid, isFalse);
      expect(c.debugLiveColorRefreshPending, isFalse);
      final buf1 = c.debugDynamicColorBuffer!;
      expect(buf1, hasLength(display));
      for (var i = 0; i < display; i++) {
        expect(
          _u32(buf1[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
          reason: 'timer pass recolours ALL display points at final C',
        );
      }
      expect(c.debugActiveListRebuildCount, active0);
      expect(c.debugDisplayPoints.length, display);
      expect(c.sourcePointCount, display);

      // A stationary pose stream (same C) settles EMA anchors; its full pass is
      // also coalesced to the cadence instead of running every tick.
      final fullBeforeSettle = c.debugFullColorRefreshCount;
      final genBeforeSettle = c.debugAnchorGeneration;
      // Hold the exact current C so pose smoothing does not move it: this is a
      // stationary pose stream → same-C EMA anchor settle path.
      c.updateDevicePose(_holdPoseAtCurrentC(c, t: 3));
      c.updateDevicePose(_holdPoseAtCurrentC(c, t: 4));
      c.updateDevicePose(_holdPoseAtCurrentC(c, t: 5));
      expect(
        c.debugAnchorGeneration,
        greaterThan(genBeforeSettle),
        reason: 'same-C pose settle still advances EMA anchors',
      );
      expect(
        c.debugFullColorRefreshCount,
        fullBeforeSettle,
        reason: 'but the full pass is deferred to cadence',
      );
      expect(
        c.debugDynamicColorBuffer,
        orderedEquals(buf1),
        reason: 'old buffer remains valid until the coalesced pass',
      );
      expect(c.debugColorsGloballyInvalid, isTrue);
      expect(c.debugLiveColorRefreshPending, isTrue);
      expect(c.debugActiveListRebuildCount, active0);
      await _waitCadence();
      expect(
        c.debugFullColorRefreshCount,
        fullBeforeSettle + 1,
        reason: 'one coalesced settle pass',
      );
      expect(c.debugColorsGloballyInvalid, isFalse);
      expect(c.debugLiveColorRefreshPending, isFalse);
      expect(c.debugLastFullColorWriteCount, display);
      expect(c.debugActiveListRebuildCount, active0);
      final buf2 = c.debugDynamicColorBuffer!;
      for (var i = 0; i < display; i++) {
        expect(
          _u32(buf2[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
        );
      }
    },
  );

  test(
    'live append while a live colour pass is deferred writes only new indices with frozen anchors; old colours stay bit-identical; trailing pass recolours full display',
    () async {
      final c = await _liveController();
      addTearDown(c.dispose);
      final display0 = c.displayPointCount;
      final near0 = c.debugDistanceAnchorNear!;
      final far0 = c.debugDistanceAnchorFar!;
      final buf0 = c.debugDynamicColorBuffer!;
      // Move C within cadence → pending/invalid, anchors frozen.
      c.updateDevicePose(_poseAtX(0.5, t: 1));
      expect(c.debugLiveColorRefreshPending, isTrue);
      expect(c.debugColorsGloballyInvalid, isTrue);

      // Append 2 new points while the full pass is pending.
      final extra = <vm.Vector3>[
        vm.Vector3(1.25, 0.25, 0),
        vm.Vector3(1.75, 0.75, 0),
      ];
      c.appendLivePreviewPoints(_previewBytes(extra), totalPoints: 0);
      expect(c.displayPointCount, display0 + 2);
      expect(
        c.debugDistanceAnchorNear,
        near0,
        reason: 'anchors frozen on append',
      );
      expect(c.debugDistanceAnchorFar, far0);
      expect(
        c.debugLiveColorRefreshPending,
        isTrue,
        reason: 'append does not silently resolve the deferred full pass',
      );
      expect(c.debugColorsGloballyInvalid, isTrue);
      final bufMid = c.debugDynamicColorBuffer!;
      expect(bufMid, hasLength(display0 + 2));
      for (var i = 0; i < display0; i++) {
        expect(
          bufMid[i],
          buf0[i],
          reason: 'old colour entries remain bit-identical during deferral',
        );
      }
      for (var i = display0; i < display0 + 2; i++) {
        expect(
          _u32(bufMid[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
          reason:
              'new entries use current frozen anchors + current camera C, full display index',
        );
      }
      expect(c.debugLastIncrementalColorWriteCount, 2);

      // Trailing cadence timer: ONE full pass at final C covers old + new.
      await _waitCadence();
      expect(c.debugColorsGloballyInvalid, isFalse);
      expect(c.debugLiveColorRefreshPending, isFalse);
      expect(c.debugLastFullColorWriteCount, display0 + 2);
      final bufEnd = c.debugDynamicColorBuffer!;
      for (var i = 0; i < display0 + 2; i++) {
        expect(
          _u32(bufEnd[i]),
          _u32(_expectedDistanceColor(c, c.debugDisplayPoints[i].position)),
        );
      }
      expect(c.sourcePointCount, display0 + 2);
    },
  );

  test(
    'Focus membership count stays full-display across deferred live pose ticks (no recount/active copy on pose path); Focus highlight survives the coalesced full pass',
    () async {
      final c = await _liveController();
      addTearDown(c.dispose);
      Offset? target;
      for (final p in c.debugDisplayPoints) {
        final s = c.projectToScreen(p.position);
        if (s != null &&
            s.dx > 0 &&
            s.dx < _size.width &&
            s.dy > 0 &&
            s.dy < _size.height) {
          target = s;
          break;
        }
      }
      expect(target, isNotNull);
      expect(c.focusAt(target!), isTrue);
      final focusCount = c.focusState.selectedCount;
      expect(focusCount, greaterThan(0));
      final display = c.displayPointCount;
      final activeBefore = c.debugActiveListRebuildCount;
      final fullBefore = c.debugFullColorRefreshCount;
      c.updateDevicePose(_poseAtX(0.5, t: 1));
      c.updateDevicePose(_poseAtX(1.0, t: 2));
      expect(c.debugLiveColorRefreshPending, isTrue);
      expect(
        c.focusState.selectedCount,
        focusCount,
        reason: 'pose updates do not change Focus membership / recount',
      );
      expect(c.debugActiveListRebuildCount, activeBefore);
      expect(c.submittedPointCount, lessThanOrEqualTo(display));
      await _waitCadence();
      expect(c.debugFullColorRefreshCount, fullBefore + 1);
      expect(c.focusState.selectedCount, focusCount);
      final buf = c.debugDynamicColorBuffer!;
      expect(buf, hasLength(display));
      expect(
        buf
            .where((v) => (v & 0xFFFFFFFF) == FocusColorModulator.highlightArgb)
            .length,
        focusCount,
        reason: 'coalesced full pass keeps full-display Focus highlight',
      );
    },
  );
}
