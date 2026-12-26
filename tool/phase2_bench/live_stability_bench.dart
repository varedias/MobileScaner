// Phase 2.7 / P0 — headless live-display **temporal stability** (churn) bench.
// NOT a product test; read-only diagnostics before/after the stable sampler.
//
// Realistic live workload: initial display from the accepted dataset, then
// 10 Hz ticks where 8,000 new raw points arrive **inside the visible frontier**
// (viewer region x=40 m ahead, rises with the moving device pose), the device
// moves +0.5 m/tick along +X, a trajectory pose is appended, and the scene is
// painted once. The helper `debugSubmittedDisplayIndices()` returns the exact
// display indices the current plan submits; we compare consecutive ticks:
//   oldRetention = |prevSubmitted ∩ currSubmitted| / |prevSubmitted|
//   oldDropped   = |prevSubmitted \ currSubmitted|
//   newShown     = |currSubmitted ∩ newly appended display indices|
//   jaccard      = |∩| / |∪|
// Also `pose_only` (camera moves, no append) vs `combined` to separate the
// append-induced churn from camera/culling-induced churn.
//
// Run:
//   flutter --no-version-check test --no-pub tool/phase2_bench/live_stability_bench.dart --plain-name STAB_REAL_COMBINED --reporter expanded
//   ... STAB_REAL_POSEONLY / STAB_1M_COMBINED / STAB_1M_POSEONLY
//
// Windows host Dart JIT/flutter_tester, headless picture recording (no raster/
// GPU/device FPS). Single short run; use relative before/after + per-tick sets.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/scene_painter.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../phase1_bench/synthetic_pcd.dart';

const String _realPcd =
    r'G:\NewCapture\PointTrail-Flutter\docs\evidence\0.25\L_20261225_074816_H.pcd';
const String _syntheticPcd =
    r'G:\NewCapture\PointTrail-Flutter\build\phase1_bench\synthetic_1m_warehouse.pcd';
const Size _size = Size(1200, 540);
String _f(double v) => v.toStringAsFixed(3);

PointCloudScenePainter _painter(PointCloudViewerController c) =>
    PointCloudScenePainter(
      camera: c.camera,
      config: c.viewerConfig,
      figuresBuilder: c.buildFigures,
      boundsBuilder: () => c.sceneBounds,
      perspectiveBuilder: () => c.perspective,
      matrixOverrideBuilder: () => c.buildFirstPersonCameraMatrix(),
      depthClipBuilder: () => c.poseCameraActive,
      repaint: c.sceneRepaint,
    );

void _paintOnce(PointCloudScenePainter p) {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  p.paint(canvas, _size);
  final pic = rec.endRecording();
  pic.dispose();
}

Uint8List _previewBytesForViewer(List<vm.Vector3> viewerPoints) {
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

/// 8,000 new raw points in a 2 m cube inside the first-person visible frontier
/// ahead of the camera (+X), well inside near/far and FOV. Viewer region moves
/// +1 m/tick while the camera moves +0.5 m/tick, so the new scan front grows.
Uint8List _nearBatchBytes(int tick) {
  final pts = <vm.Vector3>[];
  final baseX = 40.0 + tick * 1.0;
  final baseY = 2.0;
  final baseZ = -1.0;
  for (var ix = 0; ix < 20; ix++) {
    for (var iy = 0; iy < 20; iy++) {
      for (var iz = 0; iz < 20; iz++) {
        pts.add(
          vm.Vector3(baseX + ix * 0.1, baseY + iy * 0.1, baseZ + iz * 0.1),
        );
      }
    }
  }
  return _previewBytesForViewer(pts);
}

/// Current visible candidate set (no selection mask in this bench): every
/// display index in every chunk the plan considers visible (raw + held).
/// Used to separate legitimate view-culling churn from LOD re-selection churn:
/// `oldCandidateRetention` only looks at old submitted points that are STILL
/// in the current candidate set.
Set<int> _candidateSet(PointCloudViewerController c) {
  final plan = c.debugRenderPlan;
  final chunks = c.debugChunks;
  final out = <int>{};
  // P2.7: raw AABB/frustum-visible chunks only (exclude live visibility-hold
  // chunks that are already outside the frustum). Older plans (P0) leave
  // rawVisibleChunkCount == 0 → use all plan-visible chunks.
  final rawCount = plan.rawVisibleChunkCount > 0
      ? plan.rawVisibleChunkCount
      : plan.visibleChunkCount;
  for (var ci = 0; ci < rawCount; ci++) {
    final chunk = chunks[plan.visibleChunkIndices[ci]];
    final indices = chunk.displayIndices;
    for (var j = 0; j < indices.length; j++) {
      out.add(indices[j]);
    }
  }
  return out;
}

Future<void> _bench({required bool synthetic, required bool poseOnly}) async {
  final dataset = synthetic ? 'synthetic1m' : 'real279k';
  final scenario = poseOnly ? 'pose_only' : 'combined';
  if (synthetic) await ensureSyntheticPcd(_syntheticPcd);
  final source = PointCloudViewerController();
  source.updateViewerSize(_size);
  final ok = await source.loadSnapshot(synthetic ? _syntheticPcd : _realPcd);
  if (!ok) throw StateError('load failed: ${source.lastError}');
  final viewerPoints = <vm.Vector3>[
    for (final p in source.debugDisplayPoints) vm.Vector3.copy(p.position),
  ];
  source.dispose();

  final c = PointCloudViewerController();
  c.updateViewerSize(_size);
  c.beginLivePreview();
  c.setFollowEnabled(true);
  c.updateDevicePose(
    ViewerDevicePose(
      position: vm.Vector3.zero(),
      orientation: vm.Quaternion.identity(),
      gravityWorld: vm.Vector3(0, 0, -9.81),
      timestamp: 0,
    ),
  );
  c.appendLivePreviewPoints(
    _previewBytesForViewer(viewerPoints),
    totalPoints: viewerPoints.length,
  );
  final painter = _painter(c);
  _paintOnce(painter);

  const ticks = 8;
  var prevDisplay = c.displayPointCount;
  var prevSubmitted = c.debugSubmittedDisplayIndices();
  var prevStride = c.submittedStride;
  var prevVisibleChunks = c.visibleChunkCount;
  var prevChunks = c.totalChunkCount;
  final oldRetentions = <double>[];
  final oldCandidateRetentions = <double>[];
  final jaccards = <double>[];
  var totalStillCandidates = 0;
  var totalCandidateDropped = 0;
  var totalOutOfView = 0;
  var totalOldDropped = 0;
  var totalNewShown = 0;
  var totalNewDisplay = 0;
  var strideChanges = 0;
  var chunkCountChanges = 0;
  var visibleChunkChanges = 0;
  final trajPositions = <vm.Vector3>[];
  print(
    'P2_STAB_START dataset=$dataset scenario=$scenario display=${c.displayPointCount} '
    'submitted=${c.submittedPointCount} stride=$prevStride visibleChunks=$prevVisibleChunks '
    'chunks=$prevChunks',
  );
  for (var tick = 1; tick <= ticks; tick++) {
    var newDisplay = 0;
    if (!poseOnly) {
      final beforeDisplay = c.displayPointCount;
      c.appendLivePreviewPoints(_nearBatchBytes(tick), totalPoints: 0);
      newDisplay = c.displayPointCount - beforeDisplay;
    }
    c.updateDevicePose(
      ViewerDevicePose(
        position: vm.Vector3(tick * 0.5, 0, 2.0),
        orientation: vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: tick.toDouble(),
      ),
    );
    trajPositions.add(vm.Vector3(tick * 0.5, 0, 2.0));
    c.setTrajectory(trajPositions);
    _paintOnce(painter);

    final currDisplay = c.displayPointCount;
    final currSubmitted = c.debugSubmittedDisplayIndices();
    final currStride = c.submittedStride;
    final currVisibleChunks = c.visibleChunkCount;
    final currChunks = c.totalChunkCount;

    // Previous-tick submitted indices are stable display identities; newly
    // appended points are exactly display indices [prevDisplay, currDisplay).
    final prevSet = prevSubmitted.toSet();
    final currSet = currSubmitted.toSet();
    var retainedOld = 0;
    for (final i in prevSubmitted) {
      if (currSet.contains(i)) retainedOld++;
    }
    var retainedAll = 0;
    var newShown = 0;
    for (final i in currSubmitted) {
      if (prevSet.contains(i)) {
        retainedAll++;
      } else if (i >= prevDisplay && i < currDisplay) {
        newShown++;
      }
    }
    final oldDropped = prevSubmitted.length - retainedOld;
    final oldRetention = prevSubmitted.isEmpty
        ? 1.0
        : retainedOld / prevSubmitted.length;
    // Candidate-scoped stability: old submitted points still visible as
    // candidates should almost all stay submitted. Churn here is LOD
    // re-selection, not legitimate view culling.
    final candidatesNow = _candidateSet(c);
    var stillCandidates = 0;
    var candidateDropped = 0;
    for (final i in prevSubmitted) {
      if (candidatesNow.contains(i)) {
        stillCandidates++;
        if (!currSet.contains(i)) candidateDropped++;
      }
    }
    final oldCandidateRetention = stillCandidates == 0
        ? 1.0
        : (stillCandidates - candidateDropped) / stillCandidates;
    oldCandidateRetentions.add(oldCandidateRetention);
    totalStillCandidates += stillCandidates;
    totalCandidateDropped += candidateDropped;
    totalOutOfView += prevSubmitted.length - stillCandidates;
    final union = prevSet.length + currSet.length - retainedAll;
    final jaccard = union == 0 ? 1.0 : retainedAll / union;
    oldRetentions.add(oldRetention);
    jaccards.add(jaccard);
    totalOldDropped += oldDropped;
    totalNewShown += newShown;
    totalNewDisplay += newDisplay;
    if (currStride != prevStride) strideChanges++;
    if (currChunks != prevChunks) chunkCountChanges++;
    if (currVisibleChunks != prevVisibleChunks) visibleChunkChanges++;
    print(
      'P2_STAB_TICK dataset=$dataset scenario=$scenario tick=$tick '
      'display=$currDisplay newDisplay=$newDisplay submitted=${currSubmitted.length} '
      'stride=$currStride oldCount=${prevSubmitted.length} retainedOld=$retainedOld '
      'oldDropped=$oldDropped oldRetention=${_f(oldRetention)} '
      'stillCandidates=$stillCandidates candidateDropped=$candidateDropped '
      'oldCandidateRetention=${_f(oldCandidateRetention)} '
      'outOfViewOrUncandidate=${prevSubmitted.length - stillCandidates} newShown=$newShown '
      'newRetention=${_f(newDisplay == 0 ? 0 : newShown / newDisplay)} jaccard=${_f(jaccard)} '
      'visibleChunks=$currVisibleChunks chunkDelta=${currChunks - prevChunks} '
      'chunks=$currChunks',
    );
    prevDisplay = currDisplay;
    prevSubmitted = currSubmitted;
    prevStride = currStride;
    prevVisibleChunks = currVisibleChunks;
    prevChunks = currChunks;
  }
  double avg(List<double> a) => a.reduce((x, y) => x + y) / a.length;
  print(
    'P2_STAB_SUMMARY dataset=$dataset scenario=$scenario ticks=$ticks '
    'avgOldRetention=${_f(avg(oldRetentions))} '
    'avgOldCandidateRetention=${_f(avg(oldCandidateRetentions))} '
    'avgJaccard=${_f(avg(jaccards))} '
    'totalOldDropped=$totalOldDropped totalStillCandidates=$totalStillCandidates '
    'totalCandidateDropped=$totalCandidateDropped totalOutOfView=$totalOutOfView '
    'totalNewShown=$totalNewShown '
    'totalNewDisplay=$totalNewDisplay strideChanges=$strideChanges '
    'chunkCountChanges=$chunkCountChanges visibleChunkChanges=$visibleChunkChanges '
    'rssMB=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)}',
  );
  c.dispose();
}

void main() {
  test('STAB_REAL_COMBINED', () => _bench(synthetic: false, poseOnly: false));
  test('STAB_REAL_POSEONLY', () => _bench(synthetic: false, poseOnly: true));
  test('STAB_1M_COMBINED', () => _bench(synthetic: true, poseOnly: false));
  test('STAB_1M_POSEONLY', () => _bench(synthetic: true, poseOnly: true));
}
