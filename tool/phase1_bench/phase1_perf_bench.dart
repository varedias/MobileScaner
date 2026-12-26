// Phase 1 performance measurements (NOT a product test, not in default suite).
//
// P1_PLAN_REAL / P1_PLAN_1M:
//   PointCloudRenderScheduler.update() ms with the calibrated default chunk
//   config (fixed 2 m grid) and realistic frustums from the controller:
//   orbit global, orbit rotated, post-origin first-person yaw0/yaw90, live
//   device-follow. Plan-only (no colour refresh, no painting); this is the
//   JIT/headless comparison for the Phase 1 plan targets (real <= 2 ms,
//   1M <= 5 ms).
//
// P1_LIVE_REAL / P1_LIVE_1M:
//   Default live 10 Hz path (device-follow first-person, distance mode): load
//   the accepted dataset's display set into a live controller (first batch),
//   then append 8,000 new points per tick (X ticks) and measure
//   appendLivePreviewPoints() wall time. The measured path includes voxel
//   dedupe, local chunk append, incremental anchor-frozen colour writes for
//   the new indices, incremental Focus-less stats, plan update and notify.
//   It must NOT perform a full colour pass, chunk rebuild, anchor update or
//   display-list copy; counters are printed to prove that.
//
// Run each case in its own process:
//   flutter --no-version-check test --no-pub tool/phase1_bench/phase1_perf_bench.dart --plain-name P1_PLAN_REAL --reporter expanded
//   ... P1_PLAN_1M / P1_LIVE_REAL / P1_LIVE_1M
//
// Environment: Windows host, flutter test -> Dart JIT/flutter_tester. Not
// Skia rasterization/GPU/device FPS; headless recordable only. Timings vary
// with host load; numbers are reported with min/avg/max and counters.
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/chunk_manager.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_render_scheduler.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/viewer/visibility_manager.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'synthetic_pcd.dart';

const String _realPcd = r'docs\evidence\0.25\L_20261225_074816_H.pcd';
const String _syntheticPcd = r'build\phase1_bench\synthetic_1m_warehouse.pcd';
const Size _size = Size(1200, 540);

double _ms(int micros) => micros / 1000.0;
String _f(double v) => v.toStringAsFixed(3);

class _PlanScenario {
  _PlanScenario(this.name, this.frustum);
  final String name;
  final ViewerFrustum? frustum;
}

Future<PointCloudViewerController> _loadDataset(bool synthetic) async {
  if (synthetic) await ensureSyntheticPcd(_syntheticPcd);
  final c = PointCloudViewerController();
  c.updateViewerSize(_size);
  final ok = await c.loadSnapshot(synthetic ? _syntheticPcd : _realPcd);
  if (!ok) throw StateError('load failed: ${c.lastError}');
  return c;
}

Future<List<_PlanScenario>> _planScenarios(PointCloudViewerController c) async {
  ViewerFrustum? frustumFor(vm.Matrix4 m, vm.Vector3 pivot, bool depthClip) {
    final effective = m.multiplied(
      vm.Matrix4.translationValues(-pivot.x, -pivot.y, -pivot.z),
    );
    return ViewerFrustum.fromViewProjection(
      effective,
      ViewerClipSpec(
        halfWidth: _size.width / 2,
        halfHeight: _size.height / 2,
        depthClip: depthClip,
        maxDepth: kViewerOrbitMaxDepth,
      ),
    );
  }

  vm.Matrix4 orbitMatrix() {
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

  final out = <_PlanScenario>[];
  out.add(
    _PlanScenario(
      'orbit_default',
      frustumFor(orbitMatrix(), c.pivotViewer, false),
    ),
  );
  c.camera.update(rotationX: -22, rotationY: 45, userScale: 3.0);
  out.add(
    _PlanScenario(
      'orbit_rot45',
      frustumFor(orbitMatrix(), c.pivotViewer, false),
    ),
  );
  c.camera.update(rotationX: 28, rotationY: 140, userScale: 3.0);
  out.add(
    _PlanScenario(
      'orbit_rot140',
      frustumFor(orbitMatrix(), c.pivotViewer, false),
    ),
  );
  c.camera.update(rotationX: -8, rotationY: 0, userScale: 6.0);
  out.add(
    _PlanScenario(
      'orbit_zoom6x',
      frustumFor(orbitMatrix(), c.pivotViewer, false),
    ),
  );

  for (final yawDeg in <double>[0, 90, 180]) {
    final q = vm.Quaternion.axisAngle(
      vm.Vector3(0, 0, 1),
      yawDeg * math.pi / 180.0,
    );
    c.activatePostDevicePose(
      ViewerDevicePose(
        position: vm.Vector3(40, 0, 2),
        orientation: q,
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: yawDeg,
      ),
    );
    final m = c.buildFirstPersonCameraMatrix();
    if (m != null) {
      out.add(
        _PlanScenario(
          'post_yaw${yawDeg.toInt()}',
          frustumFor(m, c.pivotViewer, true),
        ),
      );
    }
  }
  c.resetDevicePose();
  c.setFollowEnabled(true);
  for (var k = 0; k < 4; k++) {
    c.updateDevicePose(
      ViewerDevicePose(
        position: vm.Vector3(4.0 + k * 3.0, 0, 2),
        orientation: vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: k.toDouble(),
      ),
    );
    final m = c.buildFirstPersonCameraMatrix();
    if (m != null) {
      out.add(_PlanScenario('live_pose$k', frustumFor(m, c.pivotViewer, true)));
    }
  }
  return out;
}

Future<void> _benchPlan({required bool synthetic}) async {
  final dataset = synthetic ? 'synthetic1m' : 'real279k';
  final c = await _loadDataset(synthetic);
  c.setColorMode(ViewerColorMode.flat);
  final display = c.debugDisplayPoints;
  final scenarios = await _planScenarios(c);
  final cm = ChunkManager();
  final swBuild = Stopwatch()..start();
  cm.buildFromDisplayPoints(display);
  swBuild.stop();
  final stats = cm.stats();
  print(
    'P1_PLAN dataset=$dataset display=${display.length} chunks=${stats.chunkCount} '
    'cell=${cm.cellSizeMeters} avg=${stats.averagePoints.toStringAsFixed(1)} '
    'p95=${stats.p95Points} max=${stats.maxPoints} buildMs=${_f(_ms(swBuild.elapsedMicroseconds))}',
  );
  final scheduler = PointCloudRenderScheduler();
  final allMs = <double>[];
  for (final sc in scenarios) {
    // Warmup the JIT + buffers.
    for (var i = 0; i < 12; i++) {
      scheduler.update(chunkManager: cm, frustum: sc.frustum);
    }
    final n = 120;
    final times = <double>[];
    final full = <int>[];
    final visChunks = <int>[];
    final visPoints = <int>[];
    for (var i = 0; i < n; i++) {
      final sw = Stopwatch()..start();
      final plan = scheduler.update(chunkManager: cm, frustum: sc.frustum);
      sw.stop();
      times.add(_ms(sw.elapsedMicroseconds));
      full.add(plan.submittedPointCount);
      visChunks.add(plan.visibleChunkCount);
      visPoints.add(plan.visibleChunkPointCount);
    }
    times.sort();
    final avg = times.reduce((a, b) => a + b) / n;
    final p50 = times[(n * 0.50).floor()];
    final p95 = times[(n * 0.95).floor().clamp(0, n - 1)];
    final maxT = times.last;
    allMs.addAll(times);
    print(
      'P1_PLAN dataset=$dataset scenario=${sc.name} avgMs=${_f(avg)} p50Ms=${_f(p50)} '
      'p95Ms=${_f(p95)} maxMs=${_f(maxT)} visibleChunks=${visChunks.first} '
      'visibleChunkPointCount=${visPoints.first} submitted=${full.first} '
      'allVisible=${sc.frustum == null}',
    );
  }
  allMs.sort();
  final avgAll = allMs.reduce((a, b) => a + b) / allMs.length;
  print(
    'P1_PLAN_SUMMARY dataset=$dataset n=${allMs.length} avgMs=${_f(avgAll)} '
    'p50Ms=${_f(allMs[(allMs.length * 0.50).floor()])} '
    'p95Ms=${_f(allMs[(allMs.length * 0.95).floor()])} maxMs=${_f(allMs.last)} '
    'targetJitMs=${synthetic ? '5.0' : '2.0'}',
  );
  c.dispose();
}

Uint8List _previewBytesForViewer(List<vm.Vector3> viewerPoints) {
  final data = ByteData(viewerPoints.length * 16);
  for (var i = 0; i < viewerPoints.length; i++) {
    final v = viewerPoints[i];
    // viewer (x, y, z) <- source (x, z, -y)  =>  source = (x, -z, y)
    data.setFloat32(i * 16, v.x, Endian.little);
    data.setFloat32(i * 16 + 4, -v.z, Endian.little);
    data.setFloat32(i * 16 + 8, v.y, Endian.little);
    data.setFloat32(i * 16 + 12, 0, Endian.little);
  }
  return data.buffer.asUint8List();
}

Uint8List _newBatchBytes(int tick) {
  // 20×20×20 = 8,000 points, 0.1 m spacing (unique ultra voxels), far from the
  // scanned cloud so every raw point becomes a new display point. In the
  // default live follow mode the ±15 m window stays fixed, so these are new
  // chunks/indices for the append path (not visible-submitted points).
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

Future<void> _benchLive({required bool synthetic}) async {
  final dataset = synthetic ? 'synthetic1m' : 'real279k';
  // 1) Obtain the accepted dataset's display set (and release that controller
  //    after extracting plain Point3D positions).
  final source = await _loadDataset(synthetic);
  final display = source.debugDisplayPoints;
  final viewerPoints = <vm.Vector3>[
    for (final p in display) vm.Vector3.copy(p.position),
  ];
  final expectedDisplay = viewerPoints.length;
  source.dispose();

  // 2) Fresh live controller, device-follow at the origin, first batch = the
  //    dataset's display points (distinct ultra voxels).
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
  print(
    'P1_LIVE dataset=$dataset expectedDisplay=$expectedDisplay '
    'initialDisplay=${c.displayPointCount} initialAppendMs=${_f(_ms(swInit.elapsedMicroseconds))} '
    'chunks=${c.totalChunkCount} anchorsNear=${c.debugDistanceAnchorNear?.toStringAsFixed(3)} '
    'anchorsFar=${c.debugDistanceAnchorFar?.toStringAsFixed(3)}',
  );
  // Warmup one tick (JIT, buffer growth), not included in timings.
  c.appendLivePreviewPoints(_newBatchBytes(0), totalPoints: 0);
  final baseDisplay = c.displayPointCount;
  final build0 = c.debugChunkBuildCount;
  final full0 = c.debugFullColorRefreshCount;
  final gen0 = c.debugAnchorGeneration;
  final inc0 = c.debugIncrementalColorAppendCount;
  final near0 = c.debugDistanceAnchorNear;
  final far0 = c.debugDistanceAnchorFar;
  final c0 = c.cameraWorldPositionViewer;

  const ticks = 12; // 12 × 8,000 = 96,000 new raw points
  final times = <double>[];
  var lastWrite = 0;
  for (var tick = 1; tick <= ticks; tick++) {
    final bytes = _newBatchBytes(tick);
    final sw = Stopwatch()..start();
    c.appendLivePreviewPoints(bytes, totalPoints: 0);
    sw.stop();
    times.add(_ms(sw.elapsedMicroseconds));
    lastWrite = c.debugLastIncrementalColorWriteCount;
  }
  final total = times.reduce((a, b) => a + b);
  final sorted = List<double>.of(times)..sort();
  final avg = total / ticks;
  final finalC = c.cameraWorldPositionViewer;
  print(
    'P1_LIVE dataset=$dataset ticks=$ticks addedPerTick=8000 '
    'displayBeforeTicks=$baseDisplay displayAfter=${c.displayPointCount} '
    'tickAvgMs=${_f(avg)} tickMinMs=${_f(sorted.first)} tickMaxMs=${_f(sorted.last)} '
    'tickP50Ms=${_f(sorted[ticks ~/ 2])} totalMs=${_f(total)} '
    'lastIncrementalWriteCount=$lastWrite '
    'chunkBuildDelta=${c.debugChunkBuildCount - build0} '
    'fullColorRefreshDelta=${c.debugFullColorRefreshCount - full0} '
    'anchorGenDelta=${c.debugAnchorGeneration - gen0} '
    'incrementalAppendDelta=${c.debugIncrementalColorAppendCount - inc0} '
    'anchorsFrozen=${c.debugDistanceAnchorNear == near0 && c.debugDistanceAnchorFar == far0} '
    'cameraFrozen=${(finalC - c0).length < 1e-9} '
    'submitted=${c.submittedPointCount} visibleChunkPoints=${c.visibleChunkPointCount} '
    'display=${c.displayPointCount} source=${c.sourcePointCount} rssMB=${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)}',
  );
  c.dispose();
}

void main() {
  test('P1_PLAN_REAL', () => _benchPlan(synthetic: false));
  test('P1_PLAN_1M', () => _benchPlan(synthetic: true));
  test('P1_LIVE_REAL', () => _benchLive(synthetic: false));
  test('P1_LIVE_1M', () => _benchLive(synthetic: true));
}
