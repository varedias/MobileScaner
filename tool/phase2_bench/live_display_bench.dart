// Phase 2 — headless live-mapping display benchmark (NOT a product test).
//
// Focus: DYNAMIC display during real-time mapping (device-follow first-person
// live preview), not the static PCD viewer. Simulates a 10 Hz live tick:
//   append 8,000 new raw points + move device pose (follow C moves) + append
//   a trajectory pose + paint the whole scene via ui.PictureRecorder.
// Measures appendMs / poseMs / trajectoryMs / paintMs / tickTotalMs separately,
// prints submitted/stride and the colour/anchor counters.
//
// Run (own process):
//   flutter --no-version-check test --no-pub tool/phase2_bench/live_display_bench.dart --plain-name LIVE_REAL --reporter expanded
//   ... LIVE_1M
//
// Windows host, Dart JIT/flutter_tester; paint = headless picture recording
// (Dart matrix/fill/Vertices.raw/drawVertices recording), NOT Skia raster/GPU/
// device FPS. Used for Phase 2 before/after relative comparisons (same host).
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
double _ms(int us) => us / 1000.0;
String _f(double v) => v.toStringAsFixed(2);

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

double _paintOnce(PointCloudScenePainter p) {
  final sw = Stopwatch()..start();
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  p.paint(canvas, _size);
  final pic = rec.endRecording();
  pic.dispose();
  sw.stop();
  return _ms(sw.elapsedMicroseconds);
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

Uint8List _batchBytes(int tick) {
  final pts = <vm.Vector3>[];
  final baseX = 1000.0 + tick * 12.0;
  for (var ix = 0; ix < 20; ix++) {
    for (var iy = 0; iy < 20; iy++) {
      for (var iz = 0; iz < 20; iz++) {
        pts.add(vm.Vector3(baseX + ix * 0.1, iy * 0.1, iz * 0.1));
      }
    }
  }
  return _previewBytesForViewer(pts);
}

Future<void> _bench({required bool synthetic}) async {
  final dataset = synthetic ? 'synthetic1m' : 'real279k';
  if (synthetic) await ensureSyntheticPcd(_syntheticPcd);
  final source = PointCloudViewerController();
  source.updateViewerSize(_size);
  final ok = await source.loadSnapshot(synthetic ? _syntheticPcd : _realPcd);
  if (!ok) throw StateError('load failed: ${source.lastError}');
  final display = source.debugDisplayPoints;
  final viewerPoints = <vm.Vector3>[
    for (final p in display) vm.Vector3.copy(p.position),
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
  final swInit = Stopwatch()..start();
  c.appendLivePreviewPoints(
    _previewBytesForViewer(viewerPoints),
    totalPoints: viewerPoints.length,
  );
  swInit.stop();
  final painter = _painter(c);
  // Warm the paint path once (not counted).
  _paintOnce(painter);
  print(
    'P2_LIVE_START dataset=$dataset raw=${c.sourcePointCount} display=${c.displayPointCount} '
    'submitted=${c.submittedPointCount} stride=${c.submittedStride} visibleChunks=${c.visibleChunkCount} '
    'initialAppendMs=${_f(_ms(swInit.elapsedMicroseconds))}',
  );

  const ticks = 8;
  final appended = <double>[];
  final posed = <double>[];
  final traj = <double>[];
  final painted = <double>[];
  final total = <double>[];
  final submitted = <int>[];
  final strides = <int>[];
  final full0 = c.debugFullColorRefreshCount;
  final gen0 = c.debugAnchorGeneration;
  final inc0 = c.debugIncrementalColorAppendCount;
  final trajPositions = <vm.Vector3>[];
  for (var tick = 1; tick <= ticks; tick++) {
    final b = _batchBytes(tick);
    final swA = Stopwatch()..start();
    c.appendLivePreviewPoints(b, totalPoints: 0);
    swA.stop();
    appended.add(_ms(swA.elapsedMicroseconds));

    // Move the device 0.5 m along +X each tick (C changes; follow camera moves).
    final swP = Stopwatch()..start();
    c.updateDevicePose(
      ViewerDevicePose(
        position: vm.Vector3(tick * 0.5, 0, 2.0),
        orientation: vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: tick.toDouble(),
      ),
    );
    swP.stop();
    posed.add(_ms(swP.elapsedMicroseconds));

    trajPositions.add(vm.Vector3(tick * 0.5, 0, 2.0));
    final swT = Stopwatch()..start();
    c.setTrajectory(trajPositions);
    swT.stop();
    traj.add(_ms(swT.elapsedMicroseconds));

    final swPnt = Stopwatch()..start();
    _paintOnce(painter);
    swPnt.stop();
    painted.add(_ms(swPnt.elapsedMicroseconds));
    total.add(appended.last + posed.last + traj.last + painted.last);
    submitted.add(c.submittedPointCount);
    strides.add(c.submittedStride);
  }
  // P2-3: allow the coalesced live colour timer to fire and record the
  // final settle frame (one full-display pass + one paint) separately.
  await Future<void>.delayed(const Duration(milliseconds: 280));
  final settlePaint = _paintOnce(painter);
  double avg(List<double> a) => a.reduce((x, y) => x + y) / a.length;
  double mx(List<double> a) => a.reduce((x, y) => x > y ? x : y);
  print(
    'P2_LIVE dataset=$dataset ticks=$ticks '
    'appendAvg=${_f(avg(appended))} poseAvg=${_f(avg(posed))} trajAvg=${_f(avg(traj))} '
    'paintAvg=${_f(avg(painted))} paintMax=${_f(mx(painted))} tickAvg=${_f(avg(total))} tickMax=${_f(mx(total))} '
    'submitted=${submitted.join("/")} stride=${strides.join("/")} display=${c.displayPointCount} '
    'fullColorDelta=${c.debugFullColorRefreshCount - full0} anchorGenDelta=${c.debugAnchorGeneration - gen0} '
    'incAppendDelta=${c.debugIncrementalColorAppendCount - inc0} '
    'settlePaint=${_f(settlePaint)} lastIncWrite=${c.debugLastIncrementalColorWriteCount} rssMB=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)}',
  );
  c.dispose();
}

void main() {
  test('LIVE_REAL', () => _bench(synthetic: false));
  test('LIVE_1M', () => _bench(synthetic: true));
}
