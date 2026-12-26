// Phase 1 / P1-6: controller integration of chunks + chunked figure + metrics
// (visibleChunkPointCount / submittedPointCount / visiblePointCount) and
// decoupling of Focus count, colour anchors/buffer and selection from culling.
import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/viewer/dynamic_cloud_figure.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/scene_painter.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _size = Size(360, 800);
const int _axesVertices = 3 * 6 + 6; // 3 axes + pivot marker

PointCloudScenePainter _painter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(const ValueKey<String>('capture-scene')),
  );
  return paint.painter! as PointCloudScenePainter;
}

Future<PointCloudViewerController> _pump(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(_size);
  final c = PointCloudViewerController(parser: FakePcdParser());
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPointTrailTheme(),
      debugShowCheckedModeBanner: false,
      home: Scaffold(body: PointCloudViewer(controller: c)),
    ),
  );
  await tester.pump();
  await c.loadSnapshot('/fake/viewer.pcd');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  return c;
}

Future<void> _unmount(WidgetTester tester, PointCloudViewerController c) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  c.dispose();
  await tester.binding.setSurfaceSize(null);
}

ViewerDevicePose _originPose() => ViewerDevicePose(
  position: vm.Vector3.zero(),
  orientation: vm.Quaternion.identity(),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: 0,
);

void main() {
  testWidgets(
    'metrics stay distinct & consistent: visibleChunkPointCount ≥ submittedPointCount ≥ visiblePointCount; lastVertexCount = submitted×6 + overlays; buffers keep full display',
    (tester) async {
      final c = await _pump(tester);
      try {
        expect(c.sourcePointCount, 12);
        expect(c.displayPointCount, 12);
        expect(c.totalChunkCount, greaterThan(0));
        expect(c.visibleChunkCount, inInclusiveRange(1, c.totalChunkCount));
        expect(c.visibleChunkPointCount, inInclusiveRange(1, 12));
        expect(c.visibleChunkPointCount, lessThanOrEqualTo(12));
        // Orbit default with no selection / gesture: submitted == visible chunks.
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        expect(c.submittedStride, 1);
        expect(c.visiblePointCount, isNotNull);
        expect(
          c.visiblePointCount!,
          inInclusiveRange(0, c.submittedPointCount),
        );
        expect(c.visiblePointCount!, lessThanOrEqualTo(c.submittedPointCount));
        final painter = _painter(tester);
        expect(
          painter.lastVertexCount,
          c.submittedPointCount * 6 + _axesVertices,
        );
        // Colour buffer and base list remain indexed by the FULL display set.
        expect(c.debugDynamicColorBuffer!.length, c.displayPointCount);
        expect(c.debugBasePoints.length, c.displayPointCount);
        // The cloud figure holds all display points, even though only submitted
        // chunks are iterated during paint.
        final top = c.buildFigures().first;
        final cloud = top is TransformModifier3D ? top.figure : top;
        expect(cloud, isA<DynamicPointCloud3D>());
        expect((cloud as DynamicPointCloud3D).points.length, 12);

        // Culling does not remove anything from the data / display sets.
        expect(c.displayPointCount, 12);
        expect(c.sourcePointCount, 12);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'first-person: culling reduces submitted/visible points but display/source/buffer stay full; Focus count is computed over the full display set (not submitted/rendered points) and does not change on repaint',
    (tester) async {
      final c = await _pump(tester);
      try {
        expect(c.activatePostDevicePose(_originPose()), isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(c.poseCameraActive, isTrue);
        expect(c.displayPointCount, 12);
        expect(c.sourcePointCount, 12);
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        expect(c.submittedPointCount, lessThanOrEqualTo(12));
        expect(c.submittedPointCount, greaterThan(0));
        expect(c.visiblePointCount, isNotNull);
        expect(
          c.visiblePointCount!,
          inInclusiveRange(0, c.submittedPointCount),
        );
        expect(
          _painter(tester).lastVertexCount,
          c.submittedPointCount * 6 + _axesVertices,
        );
        expect(c.debugDynamicColorBuffer!.length, 12);

        // Focus at a point that is actually visible/pickable in this view.
        Offset? target;
        for (final p in c.debugDisplayPoints) {
          final s = c.projectToScreen(p.position);
          if (s != null &&
              s.dx >= 0 &&
              s.dx <= _size.width &&
              s.dy >= 0 &&
              s.dy <= _size.height) {
            target = s;
            break;
          }
        }
        expect(target, isNotNull);
        final focused = c.focusAt(target!);
        await tester.pump();
        expect(focused, isTrue);
        final focusCount = c.focusState.selectedCount;
        // Expected = count over the FULL display set (the same sphere test).
        final centre = c.focusState.centerViewer!;
        final r2 =
            c.focusState.radiusMeters * c.focusState.radiusMeters * 1.000001;
        var expected = 0;
        for (final p in c.debugDisplayPoints) {
          final dx = p.position.x - centre.x;
          final dy = p.position.y - centre.y;
          final dz = p.position.z - centre.z;
          if (dx * dx + dy * dy + dz * dz <= r2) expected++;
        }
        expect(focusCount, expected);
        expect(focusCount, greaterThan(0));
        // Focus only recolours: the plan / submitted count is unchanged; the
        // full-display buffer contains the cyan highlight (full length = 12).
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        final buf = c.debugDynamicColorBuffer!;
        expect(buf.length, 12);
        expect(
          buf
              .where(
                (v) => (v & 0xFFFFFFFF) == FocusColorModulator.highlightArgb,
              )
              .length,
          focusCount,
        );
        expect(c.sourcePointCount, 12);
        expect(c.displayPointCount, 12);
        // selectedCount (polygon) remains separate from Focus.
        expect(c.selectedCount, 0);
        expect(c.hasSelection, isFalse);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  test(
    'selection is still computed on the full display; rendering submits only selected ∩ visible-chunk points; metrics stay distinct',
    () async {
      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/a.pcd');
      c.updateViewerSize(_size);
      // Select a small box around the projection of a couple of near points.
      final projected = <Offset>[];
      for (final p in c.debugBasePoints) {
        final s = c.projectToScreen(p.position);
        if (s != null) projected.add(s);
      }
      expect(projected.length, 12);
      // Box around the projected point nearest the centre (generous 70 px).
      projected.sort(
        (a, b) => (a - const Offset(180, 400)).distance.compareTo(
          (b - const Offset(180, 400)).distance,
        ),
      );
      final t = projected.first;
      const half = 70.0;
      final corners = <Offset>[
        Offset(t.dx - half, t.dy - half),
        Offset(t.dx + half, t.dy - half),
        Offset(t.dx + half, t.dy + half),
        Offset(t.dx - half, t.dy + half),
        Offset(t.dx - half, t.dy - half),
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
            scale: 1,
            pointerCount: 1,
            focalPointDelta: corners[i] - corners[i - 1],
          ),
        );
      }
      c.onScaleEnd(ScaleEndDetails());
      expect(c.hasSelection, isTrue);
      expect(c.selectedCount, greaterThan(0));
      expect(c.selectedCount, lessThan(12));
      // Selection data is still computed against all 12 display points.
      expect(c.displayPointCount, 12);
      expect(c.sourcePointCount, 12);
      // Submitted = selected ∩ visible chunks; never more than selectedCount
      // and never more than visibleChunkPointCount.
      expect(c.submittedPointCount, lessThanOrEqualTo(c.selectedCount));
      expect(
        c.submittedPointCount,
        lessThanOrEqualTo(c.visibleChunkPointCount),
      );
      expect(c.selectedCount, lessThanOrEqualTo(12));
      expect(c.debugDynamicColorBuffer!.length, 12);
      // Clear selection → submitted returns to the visible-chunk count.
      c.clearSelection();
      expect(c.hasSelection, isFalse);
      expect(c.selectedCount, 0);
      expect(c.submittedPointCount, c.visibleChunkPointCount);
      expect(c.submittedPointCount, lessThanOrEqualTo(12));
      expect(c.displayPointCount, 12);
    },
  );
}
