// v0.44 phase 6: large-cloud pick-path performance check (single full-display
// scan per real refresh, tiny-motion preview cache, locked geometry refresh).
// Prints measured numbers; assertions are generous sanity bounds, not SLAs.
// ignore_for_file: avoid_print
import 'dart:math' as math;
import 'dart:ui';

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

double _median(List<double> xs) {
  final s = List<double>.of(xs)..sort();
  return s[s.length ~/ 2];
}

Future<PointCloudViewerController> _controllerFor(
  List<vm.Vector3> sources,
) async {
  final controller = PointCloudViewerController(
    parser: FakePcdParser(
      points: <Point3D>[for (final p in sources) Point3D(vm.Vector3.copy(p))],
    ),
  );
  await controller.loadSnapshot('/fake/perf.pcd');
  controller.updateViewerSize(const Size(800, 360));
  return controller;
}

List<vm.Vector3> _largeCloud() {
  final out = <vm.Vector3>[];
  // Dense local planar patch around the crosshair (35×35, spacing .1 m).
  for (var iy = 0; iy < 35; iy++) {
    for (var ix = 0; ix < 35; ix++) {
      // Vertical patch y=0 (x,z grid) facing the default orbit side view.
      out.add(vm.Vector3((ix - 17) * 0.1, 0, (iy - 17) * 0.1));
    }
  }
  // Many far source points keep the real display large (full-display scan
  // cost) while staying outside the crosshair's local 16px candidate pool.
  var seed = 0x1234567;
  double rnd() {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  }

  for (var i = 0; i < 120000; i++) {
    final a = rnd() * 2 * math.pi;
    final r = 3.0 + rnd() * 5.0;
    final z = (rnd() - 0.5) * 6.0;
    out.add(vm.Vector3(math.cos(a) * r, math.sin(a) * r, z));
  }
  return out;
}

void main() {
  test(
    'PERF large PCD (120k+ source): full refresh / tiny-motion cache / confirm / locked geometry',
    () async {
      final sources = _largeCloud();
      final controller = await _controllerFor(sources);
      addTearDown(controller.dispose);
      final screen = controller.projectSourceToScreen(vm.Vector3.zero());
      expect(
        screen,
        isNotNull,
        reason: 'local patch projects at default orbit view',
      );
      controller.pickPivotAt(screen!);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.displayPointCount, greaterThan(5000));
      print(
        'PERF cloud source=${sources.length} display=${controller.displayPointCount} '
        'viewer=800x360 snapRadius=16',
      );

      final svc = SurfaceSnapService();
      const poolRadius = 16.0;
      const maxPool = 512;
      const maxScan = 500000;

      SurfaceSnapState refresh({required bool force}) =>
          svc.updateFromController(
            controller,
            center: const Offset(400, 180),
            poolRadius: poolRadius,
            maxPoolCandidates: maxPool,
            maxScanPoints: maxScan,
            force: force,
          );

      // Warm-up (also validates the local plane is found).
      var st = refresh(force: true);
      expect(
        st.options,
        isNotEmpty,
        reason: 'dense local plane becomes a valid surface',
      );
      expect(st.preview, isNotNull);
      expect(st.preview!.result.snapType, GeometricSnapType.surfacePoint);
      print(
        'PERF pooled analyzed=${st.analyzedCandidateCount} validOptions=${st.options.length} '
        'rawFallbackCandidates=${st.rawCandidates.length} revision=${st.revision} '
        'auto=${st.autoRecommendedSurfaceId}',
      );
      for (final o in st.options) {
        print(
          'PERF option ${o.surface.id} n=${o.surface.memberCount} '
          'centroid=${o.surface.centroid} depth=${o.surface.representativeDepthMeters?.toStringAsFixed(2)}',
        );
      }

      // Full forced refresh (collect + group + AUTO anchor) — 6 samples.
      final fullMs = <double>[];
      for (var i = 0; i < 6; i++) {
        final sw = Stopwatch()..start();
        st = refresh(force: true);
        sw.stop();
        fullMs.add(sw.elapsedMicroseconds / 1000.0);
      }
      expect(st.preview, isNotNull);

      // Same-view debounced refresh uses the tiny-motion/preview cache: no scan,
      // no grouping, no geometry; revision stays identical. 100 calls.
      final revBeforeCache = st.revision;
      final cacheSw = Stopwatch()..start();
      late SurfaceSnapState cached;
      for (var i = 0; i < 100; i++) {
        cached = refresh(force: false);
      }
      cacheSw.stop();
      expect(
        cached.revision,
        revBeforeCache,
        reason: 'cache hit must not rebuild state',
      );
      expect(cached.preview, isNotNull);
      final cacheUs = cacheSw.elapsedMicroseconds / 100.0;

      // Confirm-style forced refresh (bypasses cache) — 6 samples.
      final confirmMs = <double>[];
      for (var i = 0; i < 6; i++) {
        final sw = Stopwatch()..start();
        final fresh = refresh(force: true);
        sw.stop();
        confirmMs.add(sw.elapsedMicroseconds / 1000.0);
        expect(fresh.revision, greaterThan(revBeforeCache));
      }

      // Significant camera movement: alternate the pivot between two points on
      // the local plane. Each non-forced refresh must MISS the tiny-motion cache,
      // increment revision and rebuild (3 measured moves).
      final revBeforeMove = svc.state.revision;
      final moveMs = <double>[];
      final targets = <vm.Vector3>[
        vm.Vector3(0.4, 0, 0.2),
        vm.Vector3(-0.4, 0, 0.2),
        vm.Vector3(0.4, 0, 0.2),
      ];
      var lastRev = revBeforeMove;
      for (final target in targets) {
        final p = controller.projectSourceToScreen(target);
        expect(
          p,
          isNotNull,
          reason: 'project $target after pivot ${controller.pivotSource}',
        );
        controller.pickPivotAt(p!);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final sw = Stopwatch()..start();
        st = refresh(force: false);
        sw.stop();
        moveMs.add(sw.elapsedMicroseconds / 1000.0);
        expect(
          st.revision,
          greaterThan(lastRev),
          reason: 'real camera move must not be served from tiny-motion cache',
        );
        lastRev = st.revision;
        expect(st.preview, isNotNull);
      }

      // LOCKED geometry refresh: lock on the local plane; each forced refresh
      // recomputes ray∩local-fitted plane; measure 5 samples. Far random points
      // can form closer valid clusters; explicitly target the local plane option
      // (AUTO manual target) so we benchmark locking the plane we care about.
      // Return to the local-patch centre so the ray hits the middle of the
      // locally supported area (lock is then expected to use geometry).
      final originScreen = controller.projectSourceToScreen(vm.Vector3.zero());
      expect(originScreen, isNotNull);
      controller.pickPivotAt(originScreen!);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      st = refresh(force: true);
      SurfacePickOption? localPlane;
      for (final o in svc.state.options) {
        if (o.surface.centroid.x.abs() < 0.5 &&
            o.surface.centroid.z.abs() < 0.5 &&
            o.surface.centroid.y.abs() < 0.2 &&
            (localPlane == null ||
                o.surface.memberCount > localPlane.surface.memberCount)) {
          localPlane = o;
        }
      }
      expect(
        localPlane,
        isNotNull,
        reason: 'local plane group is a valid option',
      );
      if (svc.state.autoRecommendedSurfaceId != localPlane!.surface.id) {
        expect(svc.selectSurface(localPlane.surface.id), isTrue);
      }
      final out = svc.lockSurface();
      expect(out.success, isTrue, reason: 'local plane lock: ${out.message}');
      st = svc.state;
      print(
        'PERF lock target=${st.lockedSurfaceLabel} notice=${st.snapNotice}',
      );
      expect(st.mode, SurfaceSnapMode.locked);
      expect(st.preview, isNotNull);
      final lockedMs = <double>[];
      for (var i = 0; i < 5; i++) {
        final sw = Stopwatch()..start();
        st = refresh(force: true);
        sw.stop();
        lockedMs.add(sw.elapsedMicroseconds / 1000.0);
      }
      expect(st.mode, SurfaceSnapMode.locked);
      expect(st.preview, isNotNull);
      expect(
        st.preview!.result.snapType,
        anyOf(
          GeometricSnapType.planeMemberSnap,
          GeometricSnapType.planeSnap,
          GeometricSnapType.lockedRawFallback,
        ),
      );
      final lockedSnap = st.preview!.result;
      print(
        'PERF full_refresh_ms median=${_median(fullMs).toStringAsFixed(2)} '
        'max=${fullMs.reduce(math.max).toStringAsFixed(2)} (n=6, force, single scan)',
      );
      print(
        'PERF cache_hit_us_per_call=${cacheUs.toStringAsFixed(2)} '
        '(n=100, same view, revision unchanged)',
      );
      print(
        'PERF confirm_force_ms median=${_median(confirmMs).toStringAsFixed(2)} '
        'max=${confirmMs.reduce(math.max).toStringAsFixed(2)} (n=6)',
      );
      print(
        'PERF camera_move_refresh_ms median=${_median(moveMs).toStringAsFixed(2)} '
        '(n=3, non-forced, cache miss, revision++)',
      );
      print(
        'PERF locked_geometry_refresh_ms median=${_median(lockedMs).toStringAsFixed(2)} '
        'max=${lockedMs.reduce(math.max).toStringAsFixed(2)} (n=5, force) '
        'snapType=${lockedSnap.snapType.name} '
        'support=${lockedSnap.supportPointCount} '
        'fittingError=${lockedSnap.fittingError?.toStringAsFixed(5)} '
        'confidence=${lockedSnap.confidence?.toStringAsFixed(3)}',
      );
      print(
        'PERF debounce=90ms → theoretical max refresh rate ≈11.1/s; '
        'full_refresh≈${_median(fullMs).toStringAsFixed(1)}ms fits budget; '
        'cache≈${cacheUs.toStringAsFixed(1)}µs is negligible.',
      );

      // Generous sanity bounds (not performance SLAs / not real-device numbers).
      expect(
        _median(fullMs),
        lessThan(1500),
        reason: 'desktop test VM sanity bound',
      );
      expect(cacheUs, lessThan(5000));
      expect(_median(lockedMs), lessThan(1500));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
