// Phase 0.5 benchmark (NOT a product test; not part of `flutter test` default).
//
// Run each case in its own process so memory/time are comparable:
//   flutter test tool/phase1_bench/phase05_bench.dart --plain-name P05_AT
//   flutter test tool/phase1_bench/phase05_bench.dart --plain-name P05_REAL
//   flutter test tool/phase1_bench/phase05_bench.dart --plain-name P05_1M
//
// Environment: Windows host, `flutter test` -> Dart JIT + flutter_tester.
// `paint` is measured with ui.PictureRecorder (headless recording of
// PointCloudScenePainter.paint); it does NOT include Skia rasterization/GPU
// upload or emulator/device FrameTiming. Timings are relative comparisons
// within this harness, not FPS claims. See tool/phase1_bench/README.md.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show Offset, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/scene_painter.dart';
import 'package:pointtrail_flutter/viewer/trajectory.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'synthetic_pcd.dart';

const String _realPcd = r'docs\evidence\0.25\L_20261225_074816_H.pcd';
// The real trajectory used by the app (same basename as the PCD).
const String _realTraj =
    r'docs\evidence\0.25\L_20261225_074816_H_trajectory.csv';
const String _syntheticPcd = r'build\phase1_bench\synthetic_1m_warehouse.pcd';
const Size _size = Size(914, 411);

void _paintOnce(PointCloudScenePainter p) {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  p.paint(canvas, _size);
  final pic = rec.endRecording();
  pic.dispose();
}

double _avgPaint(PointCloudScenePainter p, {int warm = 1, int n = 3}) {
  for (var i = 0; i < warm; i++) {
    _paintOnce(p);
  }
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    _paintOnce(p);
  }
  sw.stop();
  return sw.elapsedMicroseconds / n / 1000.0;
}

PointCloudScenePainter _painter(PointCloudViewerController c) {
  return PointCloudScenePainter(
    camera: c.camera,
    config: c.viewerConfig,
    figuresBuilder: c.buildFigures,
    boundsBuilder: () => c.sceneBounds,
    perspectiveBuilder: () => c.perspective,
    matrixOverrideBuilder: () => c.buildFirstPersonCameraMatrix(),
    depthClipBuilder: () => c.poseCameraActive,
    repaint: c.sceneRepaint,
  );
}

/// Nearest-to-centre projected point among the first [maxScan] rendered points.
Offset? _findTarget(PointCloudViewerController c, {int maxScan = 20000}) {
  final points = c.debugBasePoints;
  final centre = Offset(_size.width / 2, _size.height / 2);
  Offset? best;
  var bestD = double.infinity;
  final n = points.length < maxScan ? points.length : maxScan;
  for (var i = 0; i < n; i++) {
    final s = c.projectToScreen(points[i].position);
    if (s == null) continue;
    final d = (s - centre).distance;
    if (d < bestD) {
      bestD = d;
      best = s;
    }
  }
  return best;
}

Future<void> _benchReal() async {
  final rss0 = ProcessInfo.currentRss;
  final c = PointCloudViewerController();
  c.updateViewerSize(_size);
  final swLoad = Stopwatch()..start();
  final ok = await c.loadSnapshot(_realPcd);
  swLoad.stop();
  final rssLoaded = ProcessInfo.currentRss;
  final poses = await TrajectoryCsv.readPosesFile(_realTraj);
  final last = TrajectoryCsv.lastDevicePose(poses);
  final painter = _painter(c);
  final orbitPaint = _avgPaint(painter, warm: 2, n: 3);
  final activated =
      last != null &&
      last.orientation != null &&
      last.gravityWorld != null &&
      c.activatePostDevicePose(
        ViewerDevicePose(
          position: last.position,
          orientation: last.orientation!,
          gravityWorld: last.gravityWorld!,
          timestamp: last.time,
        ),
      );
  final fpPaint = _avgPaint(painter, warm: 2, n: 3);

  // Warm the dynamic-colour path (JIT + anchor state) before measuring.
  c.setFocusMode(true);
  c.setFocusMode(false);

  // Single dynamic-colour refresh via Focus toggle: measure both elapsed and
  // the actual refresh count so duplicate passes are visible in the log.
  final r0 = c.debugDynamicColorRefreshCount;
  final swFocus = Stopwatch()..start();
  for (var i = 0; i < 6; i++) {
    c.setFocusMode(true);
    c.setFocusMode(false);
  }
  swFocus.stop();
  final refreshDelta = c.debugDynamicColorRefreshCount - r0;
  final perRefreshMs = refreshDelta > 0
      ? swFocus.elapsedMicroseconds / refreshDelta / 1000.0
      : -1.0;
  final perToggleMs = swFocus.elapsedMicroseconds / 12 / 1000.0;

  // Warm the pose-update path (JIT) before measuring.
  c.updateDevicePose(
    ViewerDevicePose(
      position: last!.position,
      orientation: last.orientation!,
      gravityWorld: last.gravityWorld!,
      timestamp: last.time - 0.05,
    ),
  );

  // Pose update path (post-origin first-person). Counter delta proves whether
  // _refreshDynamicColors ran once or twice per sample.
  final r1 = c.debugDynamicColorRefreshCount;
  final swPose = Stopwatch()..start();
  for (var i = 0; i < 5; i++) {
    c.updateDevicePose(
      ViewerDevicePose(
        position: last.position,
        orientation: last.orientation!,
        gravityWorld: last.gravityWorld!,
        timestamp: last.time + i * 0.1,
      ),
    );
  }
  swPose.stop();
  final poseRefreshDelta = c.debugDynamicColorRefreshCount - r1;
  final poseMs = swPose.elapsedMicroseconds / 5 / 1000.0;
  final posePerRefreshMs = poseRefreshDelta > 0
      ? swPose.elapsedMicroseconds / poseRefreshDelta / 1000.0
      : -1.0;

  // Focus tap: clearFocus is outside the timer; tap target fixed before timing.
  final target = _findTarget(c);
  var focusTapMs = -1.0;
  var picked = -1;
  if (target != null) {
    // Warm JIT for picking + Focus modulation, then time 3 taps.
    c.focusAt(target);
    c.clearFocus();
    final swTap = Stopwatch()..start();
    for (var i = 0; i < 3; i++) {
      c.clearFocus();
      final hit = c.focusAt(target);
      picked = hit ? c.focusState.selectedCount : -1;
    }
    swTap.stop();
    focusTapMs = swTap.elapsedMicroseconds / 3 / 1000.0;
    c.setFocusMode(false);
  }

  print(
    'P05_REAL env=${Platform.operatingSystem} dart=${Platform.version.split(' ').first} '
    'ok=$ok source=${c.sourcePointCount} display=${c.displayPointCount} '
    'loadMs=${swLoad.elapsedMilliseconds} orbitPaintMs=${orbitPaint.toStringAsFixed(2)} '
    'fpPaintMs=${fpPaint.toStringAsFixed(2)} activated=$activated '
    'focusCycles=6 refreshDelta=$refreshDelta perRefreshMs=${perRefreshMs.toStringAsFixed(2)} '
    'perToggleMs=${perToggleMs.toStringAsFixed(2)} '
    'poseUpdates=5 poseRefreshDelta=$poseRefreshDelta poseMs=${poseMs.toStringAsFixed(2)} '
    'posePerRefreshMs=${posePerRefreshMs.toStringAsFixed(2)} '
    'focusTapMs=${focusTapMs.toStringAsFixed(1)} picked=$picked '
    'rss0MB=${(rss0 / 1048576).toStringAsFixed(0)} rssLoadedMB=${(rssLoaded / 1048576).toStringAsFixed(0)} '
    'rssEndMB=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)} '
    'maxRssMB=${(ProcessInfo.maxRss / 1048576).toStringAsFixed(0)}',
  );
  c.dispose();
}

Future<void> _benchSynthetic() async {
  await ensureSyntheticPcd(_syntheticPcd);
  final rss0 = ProcessInfo.currentRss;
  final c = PointCloudViewerController();
  c.updateViewerSize(_size);
  final swLoad = Stopwatch()..start();
  final ok = await c.loadSnapshot(_syntheticPcd);
  swLoad.stop();
  final rssLoaded = ProcessInfo.currentRss;
  final painter = _painter(c);
  final orbitPaint = _avgPaint(painter, warm: 2, n: 3);
  final activated = c.activatePostDevicePose(
    ViewerDevicePose(
      position: vm.Vector3.zero(),
      orientation: vm.Quaternion.identity(),
      gravityWorld: vm.Vector3(0, 0, -9.81),
      timestamp: 0,
    ),
  );
  final fpPaint = _avgPaint(painter, warm: 2, n: 3);

  c.setFocusMode(true);
  c.setFocusMode(false);
  final r0 = c.debugDynamicColorRefreshCount;
  final swFocus = Stopwatch()..start();
  for (var i = 0; i < 3; i++) {
    c.setFocusMode(true);
    c.setFocusMode(false);
  }
  swFocus.stop();
  final refreshDelta = c.debugDynamicColorRefreshCount - r0;
  final perRefreshMs = refreshDelta > 0
      ? swFocus.elapsedMicroseconds / refreshDelta / 1000.0
      : -1.0;
  final perToggleMs = swFocus.elapsedMicroseconds / 6 / 1000.0;

  c.updateDevicePose(
    ViewerDevicePose(
      position: vm.Vector3.zero(),
      orientation: vm.Quaternion.identity(),
      gravityWorld: vm.Vector3(0, 0, -9.81),
      timestamp: 0.05,
    ),
  );
  final r1 = c.debugDynamicColorRefreshCount;
  final swPose = Stopwatch()..start();
  for (var i = 0; i < 3; i++) {
    c.updateDevicePose(
      ViewerDevicePose(
        position: vm.Vector3.zero(),
        orientation: vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: i * 0.1 + 0.1,
      ),
    );
  }
  swPose.stop();
  final poseRefreshDelta = c.debugDynamicColorRefreshCount - r1;
  final poseMs = swPose.elapsedMicroseconds / 3 / 1000.0;
  final posePerRefreshMs = poseRefreshDelta > 0
      ? swPose.elapsedMicroseconds / poseRefreshDelta / 1000.0
      : -1.0;

  final target = _findTarget(c, maxScan: 20000);
  var focusTapMs = -1.0;
  var picked = -1;
  if (target != null) {
    c.focusAt(target);
    c.clearFocus();
    final swTap = Stopwatch()..start();
    for (var i = 0; i < 3; i++) {
      c.clearFocus();
      final hit = c.focusAt(target);
      picked = hit ? c.focusState.selectedCount : -1;
    }
    swTap.stop();
    focusTapMs = swTap.elapsedMicroseconds / 3 / 1000.0;
    c.setFocusMode(false);
  }

  print(
    'P05_1M env=${Platform.operatingSystem} dart=${Platform.version.split(' ').first} '
    'ok=$ok source=${c.sourcePointCount} display=${c.displayPointCount} '
    'loadMs=${swLoad.elapsedMilliseconds} orbitPaintMs=${orbitPaint.toStringAsFixed(2)} '
    'fpPaintMs=${fpPaint.toStringAsFixed(2)} activated=$activated '
    'focusCycles=3 refreshDelta=$refreshDelta perRefreshMs=${perRefreshMs.toStringAsFixed(2)} '
    'perToggleMs=${perToggleMs.toStringAsFixed(2)} '
    'poseUpdates=3 poseRefreshDelta=$poseRefreshDelta poseMs=${poseMs.toStringAsFixed(2)} '
    'posePerRefreshMs=${posePerRefreshMs.toStringAsFixed(2)} '
    'focusTapMs=${focusTapMs.toStringAsFixed(1)} picked=$picked '
    'rss0MB=${(rss0 / 1048576).toStringAsFixed(0)} rssLoadedMB=${(rssLoaded / 1048576).toStringAsFixed(0)} '
    'rssEndMB=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)} '
    'maxRssMB=${(ProcessInfo.maxRss / 1048576).toStringAsFixed(0)}',
  );
  c.dispose();
}

/// The exact pre-Phase-0.5 formula (2 temporary `List<int>` per call);
/// kept here ONLY as the same-process A/B reference for `CameraDistanceColors.at`.
int _legacyAt(double t) {
  const stopT = <double>[0.0, 0.22, 0.50, 0.78, 1.0];
  const stopArgb = <int>[
    CameraDistanceColors.nearArgb,
    CameraDistanceColors.cyanArgb,
    CameraDistanceColors.midArgb,
    CameraDistanceColors.lightMidArgb,
    CameraDistanceColors.farArgb,
  ];
  final tt = t.isFinite ? t.clamp(0.0, 1.0) : 0.0;
  var i = 0;
  while (i < stopT.length - 2 && tt > stopT[i + 1]) {
    i++;
  }
  final t0 = stopT[i], t1 = stopT[i + 1];
  final u = t1 <= t0 ? 0.0 : ((tt - t0) / (t1 - t0)).clamp(0.0, 1.0);
  List<int> rgb(int argb) => <int>[
    (argb >> 16) & 0xFF,
    (argb >> 8) & 0xFF,
    argb & 0xFF,
  ];
  int lerp(int a, int b, double t) => (a + (b - a) * t).round().clamp(0, 255);
  final a = rgb(stopArgb[i]);
  final b = rgb(stopArgb[i + 1]);
  final r = lerp(a[0], b[0], u);
  final g = lerp(a[1], b[1], u);
  final bl = lerp(a[2], b[2], u);
  return 0xFF000000 | (r << 16) | (g << 8) | bl;
}

({double medianMs, int checksum, List<double> reps}) _measureAt(
  int Function() runOnce,
) {
  // Warm-up pass for JIT before timed reps.
  var sum = runOnce();
  final reps = <double>[];
  for (var r = 0; r < 5; r++) {
    final sw = Stopwatch()..start();
    sum += runOnce();
    sw.stop();
    reps.add(sw.elapsedMicroseconds / 1000.0);
  }
  final sorted = List<double>.of(reps)..sort();
  return (medianMs: sorted[2], checksum: sum, reps: reps);
}

/// Dedicated loops (no per-call indirect `fn` dispatch) so the A/B isolates
/// the at()/legacy body rather than a function-pointer call.
int _runLegacyAt(List<double> ts) {
  var sum = 0;
  for (var i = 0; i < ts.length; i++) {
    sum += _legacyAt(ts[i]);
  }
  return sum;
}

int _runNewAt(List<double> ts) {
  var sum = 0;
  for (var i = 0; i < ts.length; i++) {
    sum += CameraDistanceColors.at(ts[i]);
  }
  return sum;
}

void _benchAt() {
  // Deterministic t sequence over [0, 1]; same-process A/B: legacy formula
  // (temporary List<int> per call) vs the optimized at().
  const n = 1000000;
  final ts = List<double>.generate(
    n,
    (i) => ((i * 7919) % 1000003) / 1000003.0,
    growable: false,
  );
  final legacy = _measureAt(() => _runLegacyAt(ts));
  final current = _measureAt(() => _runNewAt(ts));
  print(
    'P05_AT env=${Platform.operatingSystem} dart=${Platform.version.split(' ').first} '
    'calls=$n legacyMs=${legacy.reps.map((e) => e.toStringAsFixed(1)).join('/')} '
    'legacyMedianMs=${legacy.medianMs.toStringAsFixed(1)} '
    'newMs=${current.reps.map((e) => e.toStringAsFixed(1)).join('/')} '
    'newMedianMs=${current.medianMs.toStringAsFixed(1)} '
    'speedup=${(legacy.medianMs / current.medianMs).toStringAsFixed(2)}x '
    'legacyChecksum=${legacy.checksum} newChecksum=${current.checksum} '
    'same=${legacy.checksum == current.checksum}',
  );
}

void main() {
  test(
    'P05_AT CameraDistanceColors.at throughput',
    _benchAt,
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'P05_REAL real 279k probe',
    _benchReal,
    timeout: const Timeout(Duration(minutes: 4)),
  );
  test(
    'P05_1M synthetic 1M probe',
    _benchSynthetic,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
