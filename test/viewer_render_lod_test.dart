// Phase 2 / P2-2: persistent render-only point budget (LOD) on non-interacting
// frames — the same path that live mapping follow/Orbit frames use.
//
// Correctness contract: only `submittedPointCount` / `submittedStride` /
// rendered vertices are capped. source/display sets, base list, colour buffer,
// Focus count/highlight and polygon selection stay on the FULL display set.
import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/dynamic_cloud_figure.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const int _n = 40 * 40 * 20; // 32,000 distinct ultra-ish voxels
const Size _size = Size(2000, 1200);

List<Point3D> _grid32k() {
  final out = <Point3D>[];
  // 0.26 m spacing at density 0.08 m → every point is its own voxel. PCD
  // source coordinates; the viewer converts axes internally.
  for (var ix = 0; ix < 40; ix++) {
    for (var iy = 0; iy < 40; iy++) {
      for (var iz = 0; iz < 20; iz++) {
        out.add(
          Point3D(vm.Vector3(ix * 0.26, iy * 0.26, iz * 0.26), width: 1.2),
        );
      }
    }
  }
  return out;
}

void main() {
  test(
    '32k display: static Orbit submitted is capped by the quality budget while data/display/base/buffer stay 32k; Focus + selection stay full-display',
    () async {
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: _grid32k()),
      );
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/large.pcd');
      expect(c.settings.density, ViewerDensity.ultra);
      expect(c.sourcePointCount, _n);
      expect(c.displayPointCount, _n);
      expect(
        c.visibleChunkPointCount,
        _n,
        reason: 'Orbit whole-map framing still sees the full display set',
      );
      // Static (non-interacting) LOD: 32k candidates / 25k budget → stride 2.
      expect(kViewerStaticRenderPointLimit, 25000);
      expect(c.isInteracting, isFalse);
      expect(c.isStaticRenderLodActive, isTrue);
      expect(c.isRenderLodActive, isTrue);
      expect(c.renderPointBudget, kViewerStaticRenderPointLimit);
      expect(c.submittedStride, 2);
      expect(c.submittedPointCount, 25000);
      expect(c.submittedPointCount, lessThan(c.visibleChunkPointCount));
      // No data / display / colour reduction.
      expect(c.debugDisplayPoints.length, _n);
      expect(c.debugBasePoints.length, _n);
      expect(c.debugDynamicColorBuffer, hasLength(_n));
      final top = c.buildFigures().first;
      final cloud = top is TransformModifier3D ? top.figure : top;
      expect(cloud, isA<DynamicPointCloud3D>());
      expect((cloud as DynamicPointCloud3D).points.length, _n);
      // Base colours/anchors unaffected by LOD (buffer already full-display).
      final anchorsNear = c.debugDistanceAnchorNear;
      final anchorsFar = c.debugDistanceAnchorFar;

      // Focus tap: picking + Focus count + highlight are FULL-display (not
      // limited to the 25k submitted sample). The plan/submitted count is
      // unchanged by Focus.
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
      final centre = c.focusState.centerViewer!;
      final r2 =
          c.focusState.radiusMeters * c.focusState.radiusMeters * 1.000001;
      var expectedFocus = 0;
      for (final p in c.debugDisplayPoints) {
        final dx = p.position.x - centre.x;
        final dy = p.position.y - centre.y;
        final dz = p.position.z - centre.z;
        if (dx * dx + dy * dy + dz * dz <= r2) expectedFocus++;
      }
      expect(c.focusState.selectedCount, expectedFocus);
      expect(expectedFocus, greaterThan(0));
      expect(
        c.submittedPointCount,
        25000,
        reason:
            'P2.7 stable quotas fill the 25k budget; Focus must not change LOD',
      );
      expect(c.isStaticRenderLodActive, isTrue);
      final buf = c.debugDynamicColorBuffer!;
      expect(buf, hasLength(_n));
      expect(
        buf
            .where((v) => (v & 0xFFFFFFFF) == FocusColorModulator.highlightArgb)
            .length,
        expectedFocus,
        reason: 'highlight set is the full-display Focus sphere',
      );
      expect(c.debugDistanceAnchorNear, anchorsNear);
      expect(c.debugDistanceAnchorFar, anchorsFar);
      c.setFocusMode(false);
      expect(c.focusHasSelection, isFalse);

      // Polygon selection is computed on the full display set; only its
      // selected ∩ visible candidates are budget-strided for submission.
      final projected = <Offset>[];
      for (final p in c.debugDisplayPoints) {
        final s = c.projectToScreen(p.position);
        if (s != null) projected.add(s);
      }
      final boxCentre = Offset(
        projected.map((p) => p.dx).reduce((a, b) => a + b) / projected.length,
        projected.map((p) => p.dy).reduce((a, b) => a + b) / projected.length,
      );
      const half = 80.0;
      final corners = <Offset>[
        Offset(boxCentre.dx - half, boxCentre.dy - half),
        Offset(boxCentre.dx + half, boxCentre.dy - half),
        Offset(boxCentre.dx + half, boxCentre.dy + half),
        Offset(boxCentre.dx - half, boxCentre.dy + half),
        Offset(boxCentre.dx - half, boxCentre.dy - half),
      ];
      c.toggleSelectionMode();
      c.onScaleStart(
        ScaleStartDetails(
          focalPoint: corners.first,
          localFocalPoint: corners.first,
          pointerCount: 1,
        ),
      );
      for (var i = 1; i < corners.length; i++) {
        c.onScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: corners[i],
            localFocalPoint: corners[i],
            focalPointDelta: corners[i] - corners[i - 1],
            scale: 1,
            pointerCount: 1,
          ),
        );
      }
      c.onScaleEnd(ScaleEndDetails());
      expect(c.hasSelection, isTrue);
      expect(c.selectedCount, greaterThan(0));
      expect(c.selectedCount, lessThan(_n));
      expect(c.displayPointCount, _n);
      expect(c.submittedPointCount, lessThanOrEqualTo(c.selectedCount));
      expect(
        c.submittedPointCount,
        lessThanOrEqualTo(kViewerStaticRenderPointLimit),
      );
      if (c.selectedCount > kViewerStaticRenderPointLimit) {
        expect(c.submittedStride, greaterThan(1));
      } else {
        expect(c.submittedStride, 1);
      }
      expect(c.debugDynamicColorBuffer, hasLength(_n));
      c.clearSelection();
      expect(c.hasSelection, isFalse);
      expect(
        c.submittedPointCount,
        25000,
        reason: 'back to static LOD: stable quotas fill the 25k budget',
      );
      expect(c.isStaticRenderLodActive, isTrue);
      expect(c.visibleChunkPointCount, _n);
      expect(c.displayPointCount, _n);
    },
  );

  test(
    'interaction switches the same plan to the interaction budget; budget size boundary stays full; no LOD below budget',
    () async {
      // Small 12-point cloud: always below budget → full submission, no LOD.
      final small = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(small.dispose);
      small.updateViewerSize(_size);
      await small.loadSnapshot('/fake/small.pcd');
      expect(small.submittedStride, 1);
      expect(small.isRenderLodActive, isFalse);
      expect(small.isStaticRenderLodActive, isFalse);
      expect(small.submittedPointCount, small.visibleChunkPointCount);

      // 32k cloud in an interaction gesture → plan reports interacting +
      // interaction budget (25k default), submitted still capped; data intact.
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: _grid32k()),
      );
      addTearDown(c.dispose);
      c.updateViewerSize(_size);
      await c.loadSnapshot('/fake/large.pcd');
      c.onScaleStart(
        ScaleStartDetails(
          focalPoint: const Offset(1000, 600),
          localFocalPoint: const Offset(1000, 600),
          pointerCount: 1,
        ),
      );
      expect(c.isInteracting, isTrue);
      expect(c.isStaticRenderLodActive, isFalse);
      expect(c.isRenderLodActive, isTrue);
      expect(c.renderPointBudget, kViewerInteractionPointLimit);
      expect(c.submittedStride, 2);
      expect(c.submittedPointCount, 25000);
      expect(c.displayPointCount, _n);
      expect(c.visibleChunkPointCount, _n);
      c.onScaleEnd(ScaleEndDetails());
      await Future<void>.delayed(const Duration(milliseconds: 240));
      expect(c.isInteracting, isFalse);
      expect(c.isStaticRenderLodActive, isTrue);
      expect(c.submittedPointCount, 25000);
    },
  );
}
