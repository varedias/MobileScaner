// Phase 2.7 / P2 — live visual smoothing: new-point fade-in, removed-point
// fade-out overlay (same single draw), and colour interpolation across the
// 200 ms anchor cadence. Time-based, advanced on existing paint ticks + one
// trailing settle repaint (no 30/60 fps render loop). Live-only: static PCD
// browsing keeps immediate switches (covered by existing suites).
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/chunked_cloud_figure.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const Size _size = Size(1200, 540);

Uint8List _viewerBytes(List<vm.Vector3> viewerPoints) {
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

ViewerDevicePose _pose(double x) => ViewerDevicePose(
  position: vm.Vector3(x, 0, 2),
  orientation: vm.Quaternion.identity(),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: x,
);

ChunkedPointCloud3D _cloudOf(PointCloudViewerController c) {
  for (final f in c.buildFigures()) {
    if (f is ChunkedPointCloud3D) return f;
    if (f is TransformModifier3D && f.figure is ChunkedPointCloud3D) {
      return f.figure as ChunkedPointCloud3D;
    }
  }
  throw StateError('ChunkedPointCloud3D figure not found');
}

int _alpha(int argb) => (argb >>> 24) & 0xFF;

int _lerpArgb(int a, int b, double t) {
  int ch(int shift) {
    final x = (a >>> shift) & 0xFF;
    final y = (b >>> shift) & 0xFF;
    return (x + (y - x) * t).round() & 0xFF;
  }

  return (ch(24) << 24) | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

Future<PointCloudViewerController> _smallLive() async {
  final c = PointCloudViewerController();
  c.updateViewerSize(_size);
  c.beginLivePreview();
  c.setFollowEnabled(true);
  c.updateDevicePose(_pose(0));
  final initial = <vm.Vector3>[
    for (var ix = 0; ix < 10; ix++)
      for (var iy = 0; iy < 10; iy++)
        for (var iz = 0; iz < 5; iz++)
          vm.Vector3(2.0 + ix * 0.1, 1.0 + iy * 0.1, -0.2 + iz * 0.1),
  ];
  c.appendLivePreviewPoints(_viewerBytes(initial), totalPoints: 0);
  return c;
}

void main() {
  test(
    'new live points fade in on first reveal (alpha 0 → ~0.5 at 120 ms → 1 at 220 ms); initial batch and old points are immediately opaque; trailing settle timer only while fading',
    () async {
      final c = await _smallLive();
      addTearDown(c.dispose);
      expect(c.displayPointCount, 500);
      // Initial live batch is revealed immediately (no blank first frame / no
      // fade timer for session initial data).
      var cloud = _cloudOf(c);
      expect(cloud.plan.submittedPointCount, 500);
      expect(cloud.colorModulator, isNotNull);
      final initialColor = 0xFFFFFFFF;
      expect(_alpha(cloud.colorModulator!(0, initialColor)), 255);
      expect(c.debugVisualSettleTimerScheduled, isFalse);
      expect(c.transitionPointCount, 0);

      // 20 new points appended → new display indices 500..519, all submitted.
      final added = <vm.Vector3>[
        for (var ix = 0; ix < 10; ix++)
          for (var iy = 0; iy < 2; iy++)
            vm.Vector3(3.5 + ix * 0.1, 1.5 + iy * 0.1, 0.0),
      ];
      c.appendLivePreviewPoints(_viewerBytes(added), totalPoints: 0);
      expect(c.displayPointCount, 520);
      cloud = _cloudOf(c);
      expect(cloud.plan.submittedPointCount, 520);
      final mod = cloud.colorModulator!;
      final newColor0 = mod(500, initialColor);
      final oldColor0 = mod(0, initialColor);
      expect(
        _alpha(oldColor0),
        255,
        reason: 'old points are not faded by new arrivals',
      );
      expect(
        _alpha(newColor0),
        lessThan(80),
        reason: 'new point starts near alpha 0 on its first reveal paint',
      );
      expect(
        c.transitionPointCount,
        0,
        reason: 'fade-IN does not use the fade-out overlay',
      );
      expect(
        c.debugVisualSettleTimerScheduled,
        isTrue,
        reason: 'one trailing settle repaint is armed for fade completion',
      );

      await Future<void>.delayed(const Duration(milliseconds: 120));
      cloud = _cloudOf(c);
      final mid = cloud.colorModulator!(500, initialColor);
      final midAlpha = _alpha(mid);
      expect(midAlpha, greaterThan(60));
      expect(
        midAlpha,
        lessThan(235),
        reason: 'mid-fade alpha ≈ 120/220 (~139)',
      );
      expect(_alpha(cloud.colorModulator!(0, initialColor)), 255);

      await Future<void>.delayed(
        const Duration(milliseconds: kViewerNewPointFadeInMs - 60),
      );
      cloud = _cloudOf(c);
      expect(
        _alpha(cloud.colorModulator!(500, initialColor)),
        255,
        reason: 'fully opaque after the fade-in window',
      );
      expect(
        c.debugVisualSettleTimerScheduled,
        isFalse,
        reason: 'no animation remains → settle timer cancelled/finished',
      );
      expect(cloud.verticesCount(), 520 * 6);
    },
  );

  test(
    'removed live points fade out in a bounded same-draw overlay (alpha 1 → 0 over 180 ms), excluded from submitted/budget and visible count; overlay disappears after fade',
    () async {
      final c = PointCloudViewerController();
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      c.beginLivePreview();
      c.setFollowEnabled(true);
      c.updateDevicePose(_pose(0));
      final initial = <vm.Vector3>[
        for (var ix = 0; ix < 30; ix++)
          for (var iy = 0; iy < 30; iy++)
            for (var iz = 0; iz < 30; iz++)
              vm.Vector3(6.0 + ix * 0.1, iy * 0.1, -1.0 + iz * 0.1),
      ];
      c.appendLivePreviewPoints(_viewerBytes(initial), totalPoints: 0);
      expect(c.submittedPointCount, 25000);
      var cloud = _cloudOf(c);
      expect(c.transitionPointCount, 0);
      expect(cloud.verticesCount(), 25000 * 6);
      expect(cloud.outgoingIndices, anyOf(isNull, isEmpty));

      // New visible frontier chunk (1,000 points) → quota trim removes exactly
      // 1,000 tail points of the largest old chunk; budget stays 25k.
      final frontier = <vm.Vector3>[
        for (var ix = 0; ix < 10; ix++)
          for (var iy = 0; iy < 10; iy++)
            for (var iz = 0; iz < 10; iz++)
              vm.Vector3(16.0 + ix * 0.1, 1.0 + iy * 0.1, iz * 0.1),
      ];
      c.appendLivePreviewPoints(_viewerBytes(frontier), totalPoints: 0);
      expect(
        c.submittedPointCount,
        25000,
        reason: 'budget: overlay is NOT counted in submittedPointCount',
      );
      // Transition state is reconciled at paint time (buildFigures); paint now.
      cloud = _cloudOf(c);
      expect(
        c.transitionPointCount,
        1000,
        reason: 'removed tail points enter the bounded fade-out overlay',
      );
      expect(
        c.transitionPointCount,
        lessThanOrEqualTo(kViewerMaxFadeOutPoints),
      );
      expect(cloud.outgoingIndices, isNotNull);
      expect(cloud.outgoingIndices!.length, 1000);
      expect(cloud.outgoingAlphas!.first, closeTo(1.0, 0.05));
      expect(
        cloud.verticesCount(),
        (25000 + 1000) * 6,
        reason: 'overlay drawn in the same single drawVertices buffer',
      );
      expect(c.debugVisualSettleTimerScheduled, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 90));
      cloud = _cloudOf(c);
      expect(c.transitionPointCount, 1000);
      final aMid = cloud.outgoingAlphas!.first;
      expect(aMid, greaterThan(0.2));
      expect(aMid, lessThan(0.8), reason: '≈ 1 - 90/180');
      expect(cloud.plan.submittedPointCount, 25000);

      await Future<void>.delayed(const Duration(milliseconds: 130));
      cloud = _cloudOf(c);
      expect(
        c.transitionPointCount,
        0,
        reason: 'overlay entries expire after kViewerPointFadeOutMs',
      );
      expect(cloud.outgoingIndices, anyOf(isNull, isEmpty));
      expect(cloud.verticesCount(), 25000 * 6);
      expect(c.submittedPointCount, 25000);
      expect(c.debugVisualSettleTimerScheduled, isFalse);
    },
  );

  test(
    'live distance-colour refresh interpolates previous → current full-pass buffer over 180 ms; base buffer holds only the new colours; static/new points are not tinted',
    () async {
      final c = await _smallLive();
      addTearDown(c.dispose);
      // Complete the initial snap; paint once so submit/transition state exists.
      var cloud = _cloudOf(c);
      expect(cloud.colorModulator, isNotNull);
      final oldColors = List<int>.of(c.debugDynamicColorBuffer!);
      final fullBefore = c.debugFullColorRefreshCount;

      // Move follow C 2 m: within cadence → deferred, then trailing timer runs
      // one full-display colour pass (P2-3 semantics unchanged).
      c.updateDevicePose(_pose(2.0));
      var guard = 0;
      while (c.debugColorTransitionAgeMs < 0 && guard < 80) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        guard++;
      }
      expect(
        c.debugFullColorRefreshCount,
        greaterThan(fullBefore),
        reason: 'cadence timer ran one full colour pass',
      );
      expect(c.debugColorTransitionAgeMs, greaterThanOrEqualTo(0));
      final newColors = List<int>.of(c.debugDynamicColorBuffer!);
      var idx = -1;
      for (var i = 0; i < newColors.length; i++) {
        if (newColors[i] != oldColors[i]) {
          idx = i;
          break;
        }
      }
      expect(idx, greaterThanOrEqualTo(0), reason: 'C moved → colours changed');
      final oldC = oldColors[idx];
      final newC = newColors[idx];
      // Base dynamic buffer is already the NEW full-pass result (not blended).
      expect(c.debugDynamicColorBuffer![idx], newC);

      cloud = _cloudOf(c);
      var mod = cloud.colorModulator!;
      final atStart = mod(idx, newC);
      final age0 = c.debugColorTransitionAgeMs;
      expect(age0, lessThan(kViewerLiveColorTransitionMs));
      final expected0 = _lerpArgb(
        oldC,
        newC,
        age0 / kViewerLiveColorTransitionMs,
      );
      for (final shift in <int>[24, 16, 8, 0]) {
        expect(
          (atStart >>> shift) & 0xFF,
          closeTo((expected0 >>> shift) & 0xFF, 24),
          reason: 'colour at transition age $age0 ms ≈ prev→current lerp',
        );
      }
      // Old colour should still be a meaningful component at an early age
      // (otherwise the test would not distinguish interpolation from a snap).
      if (age0 < 90) {
        expect((atStart >>> 16) & 0xFF, isNot(equals((newC >>> 16) & 0xFF)));
      }

      await Future<void>.delayed(const Duration(milliseconds: 80));
      cloud = _cloudOf(c);
      mod = cloud.colorModulator!;
      final age1 = c.debugColorTransitionAgeMs;
      if (age1 >= 0 && age1 < kViewerLiveColorTransitionMs) {
        final mid = mod(idx, newC);
        final expected1 = _lerpArgb(
          oldC,
          newC,
          age1 / kViewerLiveColorTransitionMs,
        );
        for (final shift in <int>[24, 16, 8, 0]) {
          expect(
            (mid >>> shift) & 0xFF,
            closeTo((expected1 >>> shift) & 0xFF, 24),
          );
        }
      }

      await Future<void>.delayed(const Duration(milliseconds: 140));
      cloud = _cloudOf(c);
      mod = cloud.colorModulator!;
      expect(
        c.debugColorTransitionAgeMs,
        greaterThanOrEqualTo(kViewerLiveColorTransitionMs),
      );
      expect(
        mod(idx, newC),
        newC,
        reason:
            'after transition: base buffer colour exactly (no residual tint)',
      );
      expect(cloud.plan.submittedPointCount, 500);
      // Alpha stays 255 for old/initial points (no fade-in tint left).
      expect(_alpha(mod(idx, newC)), 255);
    },
  );
}
