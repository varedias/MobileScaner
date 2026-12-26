// Phase 2.7 / P1 — controller-level live stability: sticky world-cell quotas +
// frontier reserve + hash prefixes on a real live append sequence.
//
// Scenario: 27,000-point live cloud in front of the first-person camera
// (budget 25k → first plan fills exactly 25,000 with per-chunk hash prefixes).
// Then a new visible frontier chunk (1,000 points) is appended. Expected:
//   * the new chunk gets its reserved frontier share immediately (all 1,000
//     new points are submitted);
//   * old selected points are almost all retained: the frontier share is
//     funded by trimming tails of the largest old chunk quota only;
//   * total submitted stays at the 25k budget; no global rephase, no data/
//     display/source loss; effective stride is derived from candidates.
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const Size _size = Size(1200, 540);

Uint8List _viewerBytes(List<vm.Vector3> viewerPoints) {
  final data = ByteData(viewerPoints.length * 16);
  for (var i = 0; i < viewerPoints.length; i++) {
    final v = viewerPoints[i];
    // viewer = (source.x, source.z, -source.y) → inverse below.
    data.setFloat32(i * 16, v.x, Endian.little);
    data.setFloat32(i * 16 + 4, -v.z, Endian.little);
    data.setFloat32(i * 16 + 8, v.y, Endian.little);
    data.setFloat32(i * 16 + 12, 0, Endian.little);
  }
  return data.buffer.asUint8List();
}

ViewerDevicePose _originPose() => ViewerDevicePose(
  position: vm.Vector3(0, 0, 2),
  orientation: vm.Quaternion.identity(),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: 0,
);

void main() {
  test(
    'live append: new visible frontier chunk gets reserved share; old chunks keep almost all submitted points (tails only); budget/data/display intact',
    () async {
      final c = PointCloudViewerController();
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      c.beginLivePreview();
      c.setFollowEnabled(true);
      c.updateDevicePose(_originPose());

      // 30×30×30 = 27,000 unique ultra voxels in front of the camera.
      final initial = <vm.Vector3>[
        for (var ix = 0; ix < 30; ix++)
          for (var iy = 0; iy < 30; iy++)
            for (var iz = 0; iz < 30; iz++)
              vm.Vector3(6.0 + ix * 0.1, iy * 0.1, -1.0 + iz * 0.1),
      ];
      expect(initial.length, 27000);
      c.appendLivePreviewPoints(_viewerBytes(initial), totalPoints: 0);
      expect(c.displayPointCount, 27000);
      expect(c.sourcePointCount, 27000);
      expect(c.visibleChunkPointCount, greaterThanOrEqualTo(27000));
      expect(
        c.submittedPointCount,
        25000,
        reason: 'first plan fills the 25k budget with per-chunk prefixes',
      );
      expect(c.submittedStride, 2, reason: 'effective ceil(27000/25000)');
      expect(c.isStaticRenderLodActive, isTrue);
      final before = c.debugSubmittedDisplayIndices();
      expect(before.length, 25000);
      final beforeSet = before.toSet();
      final chunksBefore = c.totalChunkCount;
      expect(chunksBefore, greaterThan(1));

      // New frontier: a separate 2 m chunk at x=16..16.9, y=1..1.9, z=0..0.9
      // (viewer), visible in first-person at ~16 m. 10×10×10 = 1,000 new raw.
      final frontier = <vm.Vector3>[
        for (var ix = 0; ix < 10; ix++)
          for (var iy = 0; iy < 10; iy++)
            for (var iz = 0; iz < 10; iz++)
              vm.Vector3(16.0 + ix * 0.1, 1.0 + iy * 0.1, iz * 0.1),
      ];
      c.appendLivePreviewPoints(_viewerBytes(frontier), totalPoints: 0);
      expect(c.displayPointCount, 28000);
      expect(c.sourcePointCount, 28000);
      expect(c.totalChunkCount, chunksBefore + 1);
      expect(
        c.submittedPointCount,
        25000,
        reason: 'budget stays exactly 25k — no integer-stride cliff',
      );
      expect(c.submittedStride, 2);

      final after = c.debugSubmittedDisplayIndices();
      expect(after.length, 25000);
      final afterSet = after.toSet();
      var retainedOld = 0;
      for (final i in beforeSet) {
        if (afterSet.contains(i)) retainedOld++;
      }
      var newShown = 0;
      for (var i = 27000; i < 28000; i++) {
        if (afterSet.contains(i)) newShown++;
      }
      // New frontier chunk got its reserved 10% share (1,000 points → all
      // shown; the reserve target is min(frontier candidates, 2,500) = 1,000).
      expect(
        newShown,
        1000,
        reason: 'all new frontier points in the new visible chunk shown',
      );
      // Old selected 25k: only 1,000 tail points of the largest old quota are
      // trimmed to fund the frontier → 24,000 retained (96%).
      expect(
        retainedOld,
        24000,
        reason: 'only bounded tail trim of the largest old chunk quota',
      );
      expect(afterSet.length, 25000);
      expect(
        c.debugSubmittedDisplayIndices().length,
        25000,
        reason: 'helper uses the authoritative stable submitted list',
      );

      // Data / display / source remain complete; full colour buffer intact.
      expect(c.displayPointCount, 28000);
      expect(c.sourcePointCount, 28000);
      expect(c.debugDisplayPoints.length, 28000);
      expect(c.debugDynamicColorBuffer, hasLength(28000));
      expect(c.isStaticRenderLodActive, isTrue);
      expect(c.visibleChunkPointCount, greaterThanOrEqualTo(28000));

      // Repeated plan update with no changes (same pose / no append) must not
      // churn the submitted set at all.
      c.updateDevicePose(_originPose());
      final steady = c.debugSubmittedDisplayIndices();
      expect(steady.length, 25000);
      var changed = 0;
      for (final i in afterSet) {
        if (!steady.contains(i)) changed++;
      }
      expect(changed, 0, reason: 'sticky quotas: steady state has zero churn');
    },
  );

  test(
    'live pose-only movement (no append): still-visible submitted points are retained; only out-of-view points leave',
    () async {
      final c = PointCloudViewerController();
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      c.beginLivePreview();
      c.setFollowEnabled(true);
      c.updateDevicePose(_originPose());
      final initial = <vm.Vector3>[
        for (var ix = 0; ix < 30; ix++)
          for (var iy = 0; iy < 30; iy++)
            for (var iz = 0; iz < 30; iz++)
              vm.Vector3(6.0 + ix * 0.1, iy * 0.1, -1.0 + iz * 0.1),
      ];
      c.appendLivePreviewPoints(_viewerBytes(initial), totalPoints: 0);
      expect(c.submittedPointCount, 25000);
      final before = c.debugSubmittedDisplayIndices().toSet();
      // Move the follow pose forward by ~0.4 m (position smoothing will
      // converge toward the new target); no append. Some old points leave the
      // viewport, but those still in the candidate chunks must stay selected.
      for (var t = 1; t <= 3; t++) {
        c.updateDevicePose(
          ViewerDevicePose(
            position: vm.Vector3(0.2 * t, 0, 2.0),
            orientation: vm.Quaternion.identity(),
            gravityWorld: vm.Vector3(0, 0, -9.81),
            timestamp: t.toDouble(),
          ),
        );
      }
      final after = c.debugSubmittedDisplayIndices().toSet();
      final chunks = c.debugChunks;
      final plan = c.debugRenderPlan;
      final rawCount = plan.rawVisibleChunkCount > 0
          ? plan.rawVisibleChunkCount
          : plan.visibleChunkCount;
      final candidates = <int>{};
      for (var ci = 0; ci < rawCount; ci++) {
        candidates.addAll(chunks[plan.visibleChunkIndices[ci]].displayIndices);
      }
      var stillVisibleOld = 0;
      var stillVisibleOldDropped = 0;
      for (final i in before) {
        if (!candidates.contains(i)) continue;
        stillVisibleOld++;
        if (!after.contains(i)) stillVisibleOldDropped++;
      }
      expect(stillVisibleOld, greaterThan(0));
      expect(
        stillVisibleOldDropped,
        0,
        reason:
            'pose-only move must not re-select / drop still-visible old points',
      );
      expect(after.length, lessThanOrEqualTo(25000));
      expect(c.displayPointCount, 27000);
    },
  );
}
