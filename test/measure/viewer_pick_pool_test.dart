import 'dart:math' as math;
import 'dart:ui';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

Future<PointCloudViewerController> _controllerFor(
  List<vm.Vector3> sources,
) async {
  final controller = PointCloudViewerController(
    parser: FakePcdParser(
      points: <Point3D>[for (final p in sources) Point3D(vm.Vector3.copy(p))],
    ),
  );
  await controller.loadSnapshot('/fake/pick_pool.pcd');
  controller.updateViewerSize(const Size(800, 360));
  return controller;
}

List<vm.Vector3> _cloudWithCluster() {
  final out = <vm.Vector3>[];
  // 25-point cluster at 0.1m spacing (> the 0.08m display voxel cell) so all
  // 25 survive as distinct display points; the 10m scene span keeps the 0.4m
  // cluster only a few px wide → >12 candidates around the crosshair.
  for (var iy = 0; iy < 5; iy++) {
    for (var ix = 0; ix < 5; ix++) {
      out.add(vm.Vector3((ix - 2) * 0.1, (iy - 2) * 0.1, 0));
    }
  }
  // Far points keep a realistic scene scale (cluster is a few pixels wide).
  out.addAll(<vm.Vector3>[
    vm.Vector3(5, 5, 0),
    vm.Vector3(-5, -5, 0),
    vm.Vector3(0, 0, 3),
    vm.Vector3(0, 0, -3),
  ]);
  return out;
}

void main() {
  group('collectPickCandidatesAt — phase-2 raw pool (shared projection/mask)', () {
    late PointCloudViewerController controller;
    late List<vm.Vector3> displaySources;
    late Offset center;

    setUp(() async {
      controller = await _controllerFor(_cloudWithCluster());
      addTearDown(controller.dispose);
      displaySources = controller.measurementSourcePoints(selectedOnly: false);
      center = controller.projectSourceToScreen(vm.Vector3.zero())!;
    });

    test(
      'returns the full pool (>12) via the shared projection, with source coords',
      () {
        const radius = 24.0;
        final expected = <int>{};
        for (var i = 0; i < displaySources.length; i++) {
          final s = controller.projectSourceToScreen(displaySources[i]);
          if (s != null && (s - center).distance <= radius) expected.add(i);
        }
        expect(expected.length, greaterThan(12));

        final pool = controller.collectPickCandidatesAt(
          center,
          radius: radius,
          maxCandidates: 256,
          maxScanPoints: 100000,
        );
        expect(pool.length, expected.length);
        expect(pool.map((c) => c.displayIndex).toSet(), expected);
        expect(pool.length, greaterThan(12));
        for (final c in pool) {
          final source = displaySources[c.displayIndex];
          expect((c.sourcePosition - source).length, closeTo(0, 1e-12));
          final screen = controller.projectSourceToScreen(source);
          expect(screen, isNotNull);
          expect((screen! - c.screenPosition).distance, lessThan(1e-6));
          expect(c.screenDistance, closeTo((screen - center).distance, 1e-6));
          expect(c.depth.isFinite, isTrue);
        }
        // Ordering: screen distance ascending (deterministic pool order).
        for (var i = 1; i < pool.length; i++) {
          expect(
            pool[i - 1].screenDistance,
            lessThanOrEqualTo(pool[i].screenDistance + 1e-12),
          );
        }

        // Collector is read-only: the original display set is untouched.
        expect(controller.displayPointCount, displaySources.length);
        expect(
          controller.measurementSourcePoints(selectedOnly: false).length,
          displaySources.length,
        );

        // Legacy API is untouched: still capped at 24 and a subset of the pool.
        final legacy = controller.pickCandidatesAt(
          center,
          radius: radius,
          maxCandidates: 24,
        );
        expect(legacy.length, math.min(24, expected.length));
        expect(legacy.every((c) => expected.contains(c.displayIndex)), isTrue);
        if (expected.length > 24) {
          expect(pool.length, greaterThan(legacy.length));
        }
      },
    );

    test('maxCandidates bounds the pool; ties are deterministic', () {
      final pool = controller.collectPickCandidatesAt(
        center,
        radius: 24,
        maxCandidates: 7,
        maxScanPoints: 100000,
      );
      expect(pool.length, 7);
      expect(pool.map((c) => c.displayIndex).toSet().length, 7);
      for (var i = 1; i < pool.length; i++) {
        final a = pool[i - 1];
        final b = pool[i];
        final cmp = a.screenDistance.compareTo(b.screenDistance);
        if (cmp == 0) {
          final d = a.depth.compareTo(b.depth);
          if (d == 0) {
            expect(a.displayIndex, lessThan(b.displayIndex));
          } else {
            expect(d, lessThan(0));
          }
        } else {
          expect(cmp, lessThan(0));
        }
      }
      final clamped = controller.collectPickCandidatesAt(
        center,
        radius: 24,
        maxCandidates: 0,
        maxScanPoints: 100000,
      );
      expect(clamped.length, 1);
    });

    test(
      'maxScanPoints samples display indices deterministically (budget)',
      () {
        final full = controller.collectPickCandidatesAt(
          center,
          radius: 24,
          maxCandidates: 256,
          maxScanPoints: 100000,
        );
        final n = displaySources.length;
        const budget = 7;
        final stride = (n / budget).ceil();
        final sampled = controller.collectPickCandidatesAt(
          center,
          radius: 24,
          maxCandidates: 256,
          maxScanPoints: budget,
        );
        expect(sampled, isNotEmpty);
        expect(sampled.length, lessThanOrEqualTo(budget));
        expect(sampled.length, lessThan(full.length));
        expect(sampled.every((c) => c.displayIndex % stride == 0), isTrue);
        final expectedIndices = <int>{
          for (final c in full)
            if (c.displayIndex % stride == 0) c.displayIndex,
        };
        expect(sampled.map((c) => c.displayIndex).toSet(), expectedIndices);
      },
    );

    test('respects the active selection mask (same as pickCandidatesAt)', () {
      final full = controller.collectPickCandidatesAt(
        center,
        radius: 24,
        maxCandidates: 256,
        maxScanPoints: 100000,
      );
      // Draw a small closed polygon around the crosshair with the controller's
      // own selection gestures; only candidates inside it may remain.
      controller.startSelectionMode();
      final corners = <Offset>[
        center + const Offset(-8, -8),
        center + const Offset(-8, 8),
        center + const Offset(8, 8),
        center + const Offset(8, -8),
        center + const Offset(-8, -8),
      ];
      controller.onScaleStart(
        ScaleStartDetails(
          focalPoint: corners.first,
          localFocalPoint: corners.first,
          pointerCount: 1,
        ),
      );
      for (final p in corners.skip(1)) {
        controller.onScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: p,
            localFocalPoint: p,
            pointerCount: 1,
          ),
        );
      }
      controller.onScaleEnd(ScaleEndDetails());
      expect(
        controller.hasSelection,
        isTrue,
        reason: 'selection should complete',
      );
      expect(controller.selectedCount, greaterThan(0));
      expect(controller.selectedCount, lessThan(displaySources.length));

      final filtered = controller.collectPickCandidatesAt(
        center,
        radius: 24,
        maxCandidates: 256,
        maxScanPoints: 100000,
      );
      final selectedSources = controller.measurementSourcePoints(
        selectedOnly: true,
      );
      // The small polygon is inside the 24px candidate disk: all selected points
      // that project near the crosshair are returned — and nothing unselected.
      expect(filtered.length, lessThanOrEqualTo(full.length));
      expect(filtered.length, controller.selectedCount);
      expect(
        filtered.every(
          (c) =>
              selectedSources.any((s) => (s - c.sourcePosition).length < 1e-12),
        ),
        isTrue,
        reason: 'masked pool must contain only points of the selected set',
      );
      // Legacy API sees the same mask (shared collection helper).
      final legacy = controller.pickCandidatesAt(
        center,
        radius: 24,
        maxCandidates: 24,
      );
      expect(legacy.length, math.min(24, filtered.length));
      expect(
        legacy.every(
          (c) => filtered.any((p) => p.displayIndex == c.displayIndex),
        ),
        isTrue,
      );
      debugPrint(
        '[phase2][mask-collector] full=${full.length} selected=${filtered.length} '
        'selectedCount=${controller.selectedCount}',
      );
    });

    test('camera forward + depth axis feed the grouping service end-to-end', () {
      final pool = controller.collectPickCandidatesAt(
        center,
        radius: 24,
        maxCandidates: 512,
        maxScanPoints: 100000,
      );
      expect(pool, isNotEmpty);
      final axis = CameraDepthAxis(
        originSource: controller.cameraWorldPositionSource,
        forwardSource: controller.cameraForwardSource,
      );
      expect(axis.forwardSource.length, closeTo(1, 1e-9));
      expect(axis.depthOf(vm.Vector3.zero()).isFinite, isTrue);
      // Depth increases with distance along the camera forward direction.
      final p0 = controller.cameraWorldPositionSource;
      final fwd = controller.cameraForwardSource;
      final d0 = axis.depthOf(p0);
      final d1 = axis.depthOf(p0 + fwd);
      expect(d1 - d0, closeTo(1.0, 1e-9));

      final result = const SurfaceGroupingService().analyze(pool, camera: axis);
      expect(result.stats.inputCandidateCount, pool.length);
      expect(result.stats.analyzedCandidateCount, pool.length);
      expect(result.stats.invalidCandidateCount, 0);
      expect(result.groups, isNotEmpty);
      final seen = <int>{};
      for (final g in result.groups) {
        expect(g.representativeDepthMeters, isNotNull);
        expect(g.representativeDepthMeters!.isFinite, isTrue);
        expect(g.geometricQuality, isNotNull);
        expect(g.geometricQuality!.score, inInclusiveRange(0, 1));
        for (final c in g.rawCandidates) {
          expect(seen.add(c.displayIndex), isTrue);
        }
      }
      expect(seen.length, pool.length);
      expect(identical(pool.first, pool.first), isTrue);
      debugPrint(
        '[phase2][collector→service] pool=${pool.length} '
        'layers=${result.layers.length} groups=${result.groups.length} '
        'depths=${result.layers.map((l) => l.medianDepthMeters.toStringAsFixed(2)).join('/')} '
        'us=${result.stats.elapsedMicroseconds}',
      );
    });
    test(
      'CrosshairSurfaceGrouper: collector + camera axis + service end-to-end',
      () {
        const grouper = CrosshairSurfaceGrouper(
          poolRadius: 24,
          maxPoolCandidates: 256,
          maxScanPoints: 100000,
        );
        final r = grouper.group(controller);
        expect(r.stats.inputCandidateCount, 25);
        expect(r.stats.analyzedCandidateCount, 25);
        expect(r.stats.invalidCandidateCount, 0);
        expect(r.groups, isNotEmpty);
        expect(r.layers, isNotEmpty);
        expect(r.groups.fold<int>(0, (sum, g) => sum + g.memberCount), 25);
        for (final g in r.groups) {
          expect(g.representativeDepthMeters, isNotNull);
          expect(g.representativeDepthMeters!.isFinite, isTrue);
          expect(g.geometricQuality, isNotNull);
          expect(g.geometricQuality!.score, inInclusiveRange(0, 1));
        }
        // No camera/selection/display mutation from grouping.
        expect(controller.displayPointCount, displaySources.length);
        debugPrint(
          '[phase2][grouper] pool=${r.stats.inputCandidateCount} '
          'layers=${r.layers.length} groups=${r.groups.length} '
          'depths=${r.layers.map((l) => l.medianDepthMeters.toStringAsFixed(2)).join('/')} '
          'us=${r.stats.elapsedMicroseconds}',
        );
      },
    );

    test('empty area → empty pool; original callers unchanged', () {
      final pool = controller.collectPickCandidatesAt(
        const Offset(2, 2),
        radius: 1,
        maxCandidates: 256,
      );
      expect(pool, isEmpty);
      final legacy = controller.pickCandidatesAt(const Offset(2, 2), radius: 1);
      expect(legacy, isEmpty);
      expect(controller.displayPointCount, displaySources.length);
    });

    test(
      'first-person pose: behind/near/far clipping comes from the shared projection',
      () async {
        // Axis: origin first-person pose looks along +X in viewer axes
        // (device orientation identity, gravity -Z, source x ahead).
        final pts = <vm.Vector3>[
          for (final x in <double>[-2.0, -0.5, 0.5, 1.0, 1.5, 2.0, 3.0, 5.0])
            for (final y in <double>[-0.3, 0.0, 0.3])
              for (final z in <double>[-0.2, 0.2]) vm.Vector3(x, y, z),
        ];
        final c = await _controllerFor(pts);
        addTearDown(c.dispose);
        expect(
          c.activatePostDevicePose(
            ViewerDevicePose(
              position: vm.Vector3.zero(),
              orientation: vm.Quaternion.identity(),
              gravityWorld: vm.Vector3(0, 0, -9.81),
              timestamp: 0,
            ),
          ),
          isTrue,
        );
        expect(c.poseCameraActive, isTrue);
        final sources = c.measurementSourcePoints(selectedOnly: false);
        final center = const Offset(400, 180);
        const radius = 200.0;
        final expected = <int>{};
        for (var i = 0; i < sources.length; i++) {
          final s = c.projectSourceToScreen(sources[i]);
          if (s != null && (s - center).distance <= radius) expected.add(i);
        }
        expect(expected, isNotEmpty);
        final pool = c.collectPickCandidatesAt(
          center,
          radius: radius,
          maxCandidates: 512,
          maxScanPoints: 100000,
        );
        expect(pool.map((p) => p.displayIndex).toSet(), expected);
        // Source points behind the first-person camera (x < 0) are never returned.
        expect(
          sources.any((s) => s.x < 0),
          isTrue,
          reason: 'cloud includes behind-camera points for the clipping check',
        );
        for (final p in pool) {
          expect(p.sourcePosition.x, greaterThan(0));
          expect(
            (p.sourcePosition - sources[p.displayIndex]).length,
            closeTo(0, 1e-12),
          );
        }
        // Camera forward for the first-person pose is the source +X direction.
        final fwdSource = c.cameraForwardSource;
        expect(fwdSource.x, closeTo(1, 1e-6));
        final axis = CameraDepthAxis(
          originSource: c.cameraWorldPositionSource,
          forwardSource: fwdSource,
        );
        expect(axis.depthOf(vm.Vector3(2, 0, 0)), closeTo(2, 1e-5));
        // A behind-camera point has negative camera depth.
        expect(axis.depthOf(vm.Vector3(-2, 0, 0)), lessThan(0));
        final grouped = const SurfaceGroupingService().analyze(
          pool,
          camera: axis,
        );
        expect(grouped.stats.analyzedCandidateCount, pool.length);
        expect(grouped.groups, isNotEmpty);
        for (final p in pool) {
          expect(axis.depthOf(p.sourcePosition), greaterThan(0));
        }
      },
    );
  });

  group('collectPickCandidatesAt — large candidate pool performance boundary', () {
    test(
      '1600-point near grid → capped at 512, bounded scan/collection time',
      () async {
        final sources = <vm.Vector3>[];
        // 40×40 grid at 0.1m spacing (> 0.08m voxel cell): 1600 distinct display
        // points across ~3.9m, each in its own display voxel.
        for (var iy = 0; iy < 40; iy++) {
          for (var ix = 0; ix < 40; ix++) {
            sources.add(vm.Vector3((ix - 19.5) * 0.1, (iy - 19.5) * 0.1, 0));
          }
        }
        final controller = await _controllerFor(sources);
        addTearDown(controller.dispose);
        final center = controller.projectSourceToScreen(vm.Vector3.zero())!;
        final sw = Stopwatch()..start();
        final pool = controller.collectPickCandidatesAt(
          center,
          radius: 200,
          // default cap 512 + default scan budget 500000
        );
        sw.stop();
        expect(controller.displayPointCount, sources.length);
        expect(pool.length, 512);
        expect(pool.map((c) => c.displayIndex).toSet().length, 512);
        for (var i = 1; i < pool.length; i++) {
          expect(
            pool[i - 1].screenDistance,
            lessThanOrEqualTo(pool[i].screenDistance + 1e-12),
          );
        }
        expect(sw.elapsedMilliseconds, lessThan(3000));
        debugPrint(
          '[phase2][collector-large] display=${sources.length} candidates=512 '
          'elapsed=${sw.elapsedMicroseconds}us',
        );
      },
    );

    test(
      'large 3-plane pool (1500 candidates) via service: bounded by maxInputCandidates, reported timing',
      () {
        // Generate 1500 candidates directly (3 planes × 500) to stress the
        // service independent of the controller collector.
        final list = <ViewerPickCandidate>[];
        var id = 0;
        final rng = math.Random(11);
        for (final z in <double>[2.0, 2.5, 3.0]) {
          for (var iy = 0; iy < 25; iy++) {
            for (var ix = 0; ix < 20; ix++) {
              final x = (ix - 9.5) * 0.05;
              final y = (iy - 12) * 0.05;
              list.add(
                ViewerPickCandidate(
                  displayIndex: id++,
                  sourcePosition: vm.Vector3(x, y, z),
                  screenPosition: const Offset(400, 180),
                  screenDistance: rng.nextDouble() * 12,
                  depth: 0.5,
                ),
              );
            }
          }
        }
        expect(list.length, 1500);
        final sw = Stopwatch()..start();
        final r = const SurfaceGroupingService().analyze(
          list,
          camera: CameraDepthAxis(
            originSource: vm.Vector3.zero(),
            forwardSource: vm.Vector3(0, 0, 1),
          ),
        );
        sw.stop();
        expect(r.stats.inputCandidateCount, 1500);
        expect(r.stats.analyzedCandidateCount, 1024);
        expect(r.stats.cappedCandidateCount, 476);
        expect(r.stats.layerCount, greaterThanOrEqualTo(2));
        expect(r.groups, isNotEmpty);
        expect(r.groups.fold<int>(0, (sum, g) => sum + g.memberCount), 1024);
        // Generous wall-clock guard (performance boundary); actual timing is
        // reported below and in the phase-2 evidence.
        expect(sw.elapsedMilliseconds, lessThan(5000));
        debugPrint(
          '[phase2][service-large] input=1500 analyzed=${r.stats.analyzedCandidateCount} '
          'capped=${r.stats.cappedCandidateCount} layers=${r.layers.length} groups=${r.groups.length} '
          'checks=${r.stats.neighborDistanceChecks} wall=${sw.elapsedMicroseconds}us '
          'serviceElapsed=${r.stats.elapsedMicroseconds}us',
        );
      },
    );
  });
}
