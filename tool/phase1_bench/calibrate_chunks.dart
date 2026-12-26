// Phase 1 / P1-8 chunk-parameter calibration (NOT a product test).
//
// Measures, on the accepted Phase 1 datasets only:
//   * real 279k: docs\evidence\0.25\L_20261225_074816_H.pcd
//     (279,110 raw / 111,841 display at ultra 0.08 m)
//   * synthetic 1M: build\phase1_bench\synthetic_1m_warehouse.pcd
//     (1,000,000 raw / 509,544 display at ultra 0.08 m)
//
// For every candidate ChunkConfig and camera scenario (post-origin first-person
// yaws, live device-follow poses, free-orbit global / rotated / zoomed /
// perspective) it records:
//   chunks, min/avg/P95/max points per chunk, chunk-build ms,
//   AABB chunk-cull rate  = 1 - visibleChunks / totalChunks,
//   AABB point-cull rate  = 1 - visibleChunkPointCount / displayPointCount.
// `visibleChunkPointCount` is the AABB-level metric (before selection / gesture
// LOD / point-level clipping); it is NOT visiblePointCount.
//
// Run:
//   flutter --no-version-check test --no-pub tool/phase1_bench/calibrate_chunks.dart \
//       --plain-name CAL --reporter expanded
//
// Environment: Windows host, flutter test -> Dart JIT/flutter_tester. Results
// are relative comparisons on this host, not device FPS.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ditredi/ditredi.dart';
import 'package:flutter/painting.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/chunk_manager.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_render_scheduler.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/trajectory.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/viewer/visibility_manager.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'synthetic_pcd.dart';

const String _realPcd = r'docs\evidence\0.25\L_20261225_074816_H.pcd';
const String _realTraj =
    r'docs\evidence\0.25\L_20261225_074816_H_trajectory.csv';
const String _syntheticPcd = r'build\phase1_bench\synthetic_1m_warehouse.pcd';
const String _outJson = r'build\phase1_bench\chunk_calibration.json';
const Size _size = Size(1200, 540);

class _Scenario {
  _Scenario(this.name, this.matrix, this.pivot, this.depthClip);
  final String name;
  final vm.Matrix4 matrix;
  final vm.Vector3 pivot;
  final bool depthClip;
}

double _round(double v, [int digits = 2]) {
  final p = math.pow(10, digits);
  return (v * p).round() / p;
}

List<ViewerDevicePose> _livePosesReal(List<TrajectoryPose> poses) {
  final usable = poses.where((p) => p.hasDevicePose).toList();
  final src = usable.isNotEmpty ? usable : poses;
  if (src.isEmpty) return const <ViewerDevicePose>[];
  final out = <ViewerDevicePose>[];
  final n = src.length;
  for (var k = 0; k < 6; k++) {
    final p = src[((k + 0.5) * n / 6).floor().clamp(0, n - 1)];
    out.add(
      ViewerDevicePose(
        position: vm.Vector3.copy(p.position),
        orientation: p.orientation == null
            ? vm.Quaternion.identity()
            : vm.Quaternion.copy(p.orientation!),
        gravityWorld: p.gravityWorld == null
            ? vm.Vector3(0, 0, -9.81)
            : vm.Vector3.copy(p.gravityWorld!),
        timestamp: p.time,
      ),
    );
  }
  return out;
}

List<ViewerDevicePose> _livePosesSynthetic() {
  // Device positions along a line through the 40 x 20 x 4 m room, forward +X.
  return <ViewerDevicePose>[
    for (final x in <double>[2, 8, 14, 20, 26, 32])
      ViewerDevicePose(
        position: vm.Vector3(x, 4.0, 2.0),
        orientation: vm.Quaternion.identity(),
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: x,
      ),
  ];
}

/// Builds the same view-projection matrices the controller/scheduler use for a
/// list of realistic camera states, then releases the controller's own chunks
/// (the calibration builds each candidate ChunkManager from the display list).
Future<({List<_Scenario> scenarios, List<ViewerDevicePose> livePoses})>
_buildScenarios(PointCloudViewerController c, {required bool synthetic}) async {
  final orbit = <_Scenario>[];
  vm.Matrix4 orbitMatrix() {
    prepareViewerCameraScale(
      c.camera,
      c.sceneBounds,
      viewportWidth: _size.width,
      viewportHeight: _size.height,
    );
    final m = composeOrbitViewMatrix(
      c.camera,
      c.sceneBounds,
      perspective: c.perspective,
    );
    return m;
  }

  // 1) Free orbit: default global framing.
  orbit.add(_Scenario('orbit_default', orbitMatrix(), c.pivotViewer, false));
  // 2) Rotated right 45°, tilted up a little.
  c.camera.update(rotationX: -22, rotationY: 45, userScale: 3.0);
  orbit.add(_Scenario('orbit_rot45', orbitMatrix(), c.pivotViewer, false));
  // 3) Rotated the other side + stronger tilt.
  c.camera.update(rotationX: 28, rotationY: 140, userScale: 3.0);
  orbit.add(_Scenario('orbit_rot140', orbitMatrix(), c.pivotViewer, false));
  // 4) Zoomed in (6× user scale) toward the pivot.
  c.camera.update(rotationX: -8, rotationY: 0, userScale: 6.0);
  orbit.add(_Scenario('orbit_zoom6x', orbitMatrix(), c.pivotViewer, false));
  // 5) Perspective orbit (near/far; no depth clip, orbit keeps z<=5000 only).
  c.setPerspective(true);
  c.camera.update(rotationX: -18, rotationY: 35, userScale: 3.0);
  orbit.add(
    _Scenario('orbit_persp_rot35', orbitMatrix(), c.pivotViewer, false),
  );
  c.setPerspective(false);
  c.camera.update(rotationX: -8, rotationY: 0, userScale: 3.0);

  // 6) Post-origin first-person: C=(0,0,0), yaw sweep (attitude+gravity pose).
  final post = <_Scenario>[];
  for (final yawDeg in <double>[0, 45, 90, 135, 180, 270]) {
    final q = vm.Quaternion.axisAngle(
      vm.Vector3(0, 0, 1),
      yawDeg * math.pi / 180.0,
    );
    final ok = c.activatePostDevicePose(
      ViewerDevicePose(
        position: vm.Vector3(40, 0, 2), // ignored by origin-first-person C
        orientation: q,
        gravityWorld: vm.Vector3(0, 0, -9.81),
        timestamp: yawDeg,
      ),
    );
    if (!ok || !c.firstPersonAtOrigin) continue;
    final m = c.buildFirstPersonCameraMatrix();
    if (m == null) continue;
    post.add(_Scenario('post_yaw${yawDeg.toInt()}', m, c.pivotViewer, true));
  }

  // 7) Live device-follow first-person: C = device position, local ±15 m.
  c.resetDevicePose();
  c.setFollowEnabled(true);
  final livePoses = synthetic
      ? _livePosesSynthetic()
      : _livePosesReal(await TrajectoryCsv.readPosesFile(_realTraj));
  final live = <_Scenario>[];
  for (var i = 0; i < livePoses.length; i++) {
    c.updateDevicePose(livePoses[i]);
    if (!c.firstPersonFollowingDevice) continue;
    final m = c.buildFirstPersonCameraMatrix();
    if (m == null) continue;
    live.add(_Scenario('live_pose$i', m, c.pivotViewer, true));
  }
  return (
    scenarios: <_Scenario>[...orbit, ...post, ...live],
    livePoses: livePoses,
  );
}

Map<String, Object?> _measureCandidate({
  required String dataset,
  required String candidate,
  required String kind,
  required ViewerChunkConfig config,
  required List<Point3D> display,
  required List<_Scenario> scenarios,
  required int scenarioCountFallback,
}) {
  final sw = Stopwatch()..start();
  final cm = ChunkManager(config: config);
  cm.buildFromDisplayPoints(display);
  sw.stop();
  final stats = cm.stats();
  final scheduler = PointCloudRenderScheduler();
  final perScenario = <Map<String, Object?>>[];
  var fallback = 0;
  final pointCulls = <double>[];
  final chunkCulls = <double>[];
  for (final sc in scenarios) {
    final effective = sc.matrix.multiplied(
      vm.Matrix4.translationValues(-sc.pivot.x, -sc.pivot.y, -sc.pivot.z),
    );
    final frustum = ViewerFrustum.fromViewProjection(
      effective,
      ViewerClipSpec(
        halfWidth: _size.width / 2,
        halfHeight: _size.height / 2,
        depthClip: sc.depthClip,
        maxDepth: kViewerOrbitMaxDepth,
      ),
    );
    final plan = scheduler.update(chunkManager: cm, frustum: frustum);
    if (frustum == null || plan.allVisible) fallback++;
    final totalChunks = cm.chunks.length;
    final totalPoints = cm.displayPointCount;
    final chunkCull = totalChunks == 0
        ? 0.0
        : 1.0 - plan.visibleChunkCount / totalChunks;
    final pointCull = totalPoints == 0
        ? 0.0
        : 1.0 - plan.visibleChunkPointCount / totalPoints;
    pointCulls.add(pointCull);
    chunkCulls.add(chunkCull);
    perScenario.add(<String, Object?>{
      'scenario': sc.name,
      'visibleChunks': plan.visibleChunkCount,
      'visibleChunkPointCount': plan.visibleChunkPointCount,
      'submittedPointCount': plan.submittedPointCount,
      'chunkCullRate': _round(chunkCull, 4),
      'pointCullRate': _round(pointCull, 4),
      'allVisibleFallback': plan.allVisible,
    });
  }
  double avg(List<double> xs) =>
      xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;
  double minOf(List<double> xs) => xs.isEmpty ? 0 : xs.reduce(math.min);
  double maxOf(List<double> xs) => xs.isEmpty ? 0 : xs.reduce(math.max);
  return <String, Object?>{
    'dataset': dataset,
    'candidate': candidate,
    'kind': kind,
    'config': <String, Object?>{
      'cellSizeMeters': config.cellSizeMeters,
      'minCellMeters': config.minCellMeters,
      'maxCellMeters': config.maxCellMeters,
      'targetPointsPerChunk': config.targetPointsPerChunk,
      'minChunks': config.minChunks,
      'maxChunks': config.maxChunks,
      'maxPointsPerChunk': config.maxPointsPerChunk,
      'liveCellMeters': config.liveCellMeters,
      'resolvedCellMeters': _round(cm.cellSizeMeters, 3),
    },
    'displayPointCount': display.length,
    'chunkCount': stats.chunkCount,
    'minPoints': stats.minPoints,
    'averagePoints': _round(stats.averagePoints, 2),
    'p95Points': stats.p95Points,
    'maxPoints': stats.maxPoints,
    'estimatedIndexBytes': stats.estimatedIndexBytes,
    'buildMs': _round(sw.elapsedMicroseconds / 1000.0, 2),
    'scenarioCount': scenarios.length,
    'fallbackCount': fallback,
    'avgChunkCullRate': _round(avg(chunkCulls), 4),
    'avgPointCullRate': _round(avg(pointCulls), 4),
    'worstPointCullRate': _round(minOf(pointCulls), 4),
    'bestPointCullRate': _round(maxOf(pointCulls), 4),
    'fallbackScenariosExpected': scenarioCountFallback,
    'scenarios': perScenario,
  };
}

void main() {
  test('CAL — chunk candidates on real 279k + synthetic 1M', () async {
    await ensureSyntheticPcd(_syntheticPcd);
    final out = <String, Object?>{
      'generatedAt': DateTime.now().toIso8601String(),
      'viewport': '${_size.width.toInt()}x${_size.height.toInt()}',
      'datasets': <String, Object?>{},
    };
    final candidates = <({String name, String kind, ViewerChunkConfig config})>[
      for (final cell in <double>[1, 2, 4, 6, 8])
        (
          name: 'fixed_${cell.toInt()}m',
          kind: 'fixed',
          config: ViewerChunkConfig(cellSizeMeters: cell),
        ),
      for (final target in <int>[6000, 12000, 20000, 30000])
        for (final minChunks in <int>[128, 256])
          (
            name: 'auto_t${target}_mc$minChunks',
            kind: 'auto',
            config: ViewerChunkConfig(
              cellSizeMeters: null,
              targetPointsPerChunk: target,
              minChunks: minChunks,
            ),
          ),
    ];

    for (final dataset in <String>['real279k', 'synthetic1m']) {
      final synthetic = dataset == 'synthetic1m';
      final c = PointCloudViewerController();
      c.updateViewerSize(_size);
      final swLoad = Stopwatch()..start();
      final ok = await c.loadSnapshot(synthetic ? _syntheticPcd : _realPcd);
      swLoad.stop();
      if (!ok) {
        print('CAL ERROR: loadSnapshot failed for $dataset: ${c.lastError}');
        c.dispose();
        continue;
      }
      // Static flat colouring: calibration is about geometry/culling only; it
      // avoids spending host time on dynamic recolour work during camera setup.
      c.setColorMode(ViewerColorMode.flat);
      final display = c.debugDisplayPoints;
      final swScen = Stopwatch()..start();
      final built = await _buildScenarios(c, synthetic: synthetic);
      swScen.stop();
      print(
        'CAL dataset=$dataset raw=${c.sourcePointCount} display=${display.length} '
        'scenarios=${built.scenarios.length} loadMs=${_round(swLoad.elapsedMicroseconds / 1000.0, 1)} '
        'scenarioSetupMs=${_round(swScen.elapsedMicroseconds / 1000.0, 1)} '
        'loadedChunks=${c.totalChunkCount}',
      );
      final results = <Map<String, Object?>>[];
      for (final cand in candidates) {
        final r = _measureCandidate(
          dataset: dataset,
          candidate: cand.name,
          kind: cand.kind,
          config: cand.config,
          display: display,
          scenarios: built.scenarios,
          scenarioCountFallback: 0,
        );
        results.add(r);
        print(
          'CAL dataset=$dataset candidate=${cand.name} '
          'cell=${(r['config'] as Map)['resolvedCellMeters']} '
          'chunks=${r['chunkCount']} avg=${r['averagePoints']} p95=${r['p95Points']} '
          'max=${r['maxPoints']} buildMs=${r['buildMs']} '
          'avgChunkCull=${r['avgChunkCullRate']} avgPointCull=${r['avgPointCullRate']} '
          'worstPointCull=${r['worstPointCullRate']} fallback=${r['fallbackCount']}',
        );
      }
      (out['datasets'] as Map<String, Object?>)[dataset] = <String, Object?>{
        'rawPointCount': c.sourcePointCount,
        'displayPointCount': display.length,
        'scenarios': built.scenarios.map((s) => s.name).toList(),
        'results': results,
      };
      c.dispose();
    }
    final file = File(_outJson);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(out),
      flush: true,
    );
    print('CAL wrote $_outJson');
  });
}
