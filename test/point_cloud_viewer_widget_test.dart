import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/first_person_camera.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/scene_painter.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _portrait = Size(360, 800);
int _expectedPainterVertices(PointCloudViewerController c) =>
    c.submittedPointCount * 6 + _axesVertexCount;
const int _axesVertexCount = 3 * 6 + 6; // 3 axis lines + amber pivot point

Finder _key(String value) => find.byKey(ValueKey<String>(value));

PointCloudScenePainter _scenePainter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(_key('capture-scene'));
  return paint.painter! as PointCloudScenePainter;
}

Future<PointCloudViewerController> _pumpViewer(
  WidgetTester tester, {
  FakePcdParser? parser,
  ViewerSettings? settings,
  bool load = true,
  VoidCallback? onTap,
}) async {
  await tester.binding.setSurfaceSize(_portrait);
  final p = parser ?? FakePcdParser();
  final c = PointCloudViewerController(parser: p, settings: settings);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPointTrailTheme(),
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.black,
        body: PointCloudViewer(controller: c, onTap: onTap),
      ),
    ),
  );
  await tester.pump();
  if (load) {
    await c.loadSnapshot('/fake/viewer.pcd');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
  }
  return c;
}

Future<void> _unmount(WidgetTester tester, PointCloudViewerController c) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  c.dispose();
  await tester.binding.setSurfaceSize(null);
}

void main() {
  setUp(() {
    scenePainterCreations = 0;
  });

  testWidgets(
    'renders through ONE owned PointCloudScenePainter: axes + pivot + distance cloud on pure black',
    (tester) async {
      final c = await _pumpViewer(tester);
      try {
        expect(_key('capture-viewer'), findsOneWidget);
        expect(_key('capture-viewer-canvas'), findsOneWidget);
        // Stock DiTreDi is not used; our stable CustomPaint owns one painter.
        expect(
          find.byKey(const ValueKey<String>('capture-scene')),
          findsOneWidget,
        );
        expect(scenePainterCreations, 1);
        final painter = _scenePainter(tester);
        expect(painter.camera, same(c.camera));
        expect(painter.paintCount, greaterThanOrEqualTo(1));
        // 12 points × 6 vertices + 3 axis lines × 6 + amber pivot × 6.
        expect(painter.lastVertexCount, _expectedPainterVertices(c));
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        expect(c.submittedPointCount, lessThanOrEqualTo(12));

        // Pure black default background (Capture), deep blue on demand.
        expect(
          tester.widget<Container>(_key('capture-viewer')).color,
          const Color(0xFF000000),
        );
        c.setBackground(ViewerBackground.deepBlue);
        await tester.pump();
        expect(
          tester.widget<Container>(_key('capture-viewer')).color,
          const Color(0xFF060B12),
        );
        expect(
          _scenePainter(tester),
          same(painter),
          reason: 'settings never recreate the painter',
        );

        // Capture figures: cloud first, then 3 axes + amber pivot on top.
        final figures = c.buildFigures();
        expect(figures, hasLength(5));
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        expect(c.submittedPointCount, lessThanOrEqualTo(12));

        // Axes switch hides the axes + pivot marker (vertex count drops) but
        // keeps the cloud.
        c.setShowAxes(false);
        await tester.pump();
        expect(c.buildFigures(), hasLength(1));
        expect(
          _scenePainter(tester).lastVertexCount,
          c.submittedPointCount * 6,
        );
        c.setShowAxes(true);
        await tester.pump();
        expect(
          _scenePainter(tester).lastVertexCount,
          _expectedPainterVertices(c),
        );

        // Height colouring → teal→orange; flat → white; point size → widths.
        c.setColorMode(ViewerColorMode.height);
        await tester.pump();
        expect(c.debugBasePoints.first.color, viewerHeightColor(0));
        expect(c.debugBasePoints.last.color, viewerHeightColor(1));

        c.setColorMode(ViewerColorMode.flat);
        await tester.pump();
        expect(
          c.debugBasePoints.every((p) => p.color == const Color(0xFFFFFFFF)),
          isTrue,
        );

        c.setPointWidth(3.0);
        await tester.pump();
        expect(c.debugBasePoints.every((p) => p.width == 3.0), isTrue);
        expect(c.debugBasePoints, hasLength(12));
        expect(
          c.rotationX,
          kViewerInitialRotationX,
          reason: 'settings keep camera',
        );
        expect(_scenePainter(tester), same(painter));
        expect(scenePainterCreations, 1);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'one-finger drag rotates the Capture camera; camera repaints the SAME painter and interaction restores after 180 ms',
    (tester) async {
      final c = await _pumpViewer(tester);
      try {
        final painter = _scenePainter(tester);
        final paintsBefore = painter.paintCount;
        final center = tester.getCenter(_key('capture-viewer-canvas'));
        final gesture = await tester.startGesture(center);
        await gesture.moveBy(const Offset(-40, -20));
        await tester.pump();
        await gesture.moveBy(const Offset(-40, -20));
        await tester.pump(const Duration(milliseconds: 30));

        expect(c.isInteracting, isTrue);
        // Gesture LOD (limit 25k) does not stride 12 points; chunk culling may
        // still submit fewer than the 12 display points.
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        expect(c.submittedPointCount, lessThanOrEqualTo(12));
        expect(c.submittedPointCount, greaterThan(0));
        expect(
          (c.rotationY - kViewerInitialRotationY).abs() > 0.01 ||
              (c.rotationX - kViewerInitialRotationX).abs() > 0.01,
          isTrue,
          reason: 'rotation should change while dragging',
        );
        expect(c.translation, Offset.zero);
        expect(c.userScale, kViewerDefaultUserScale);
        // Camera updates repaint the existing painter directly (no rebuild and
        // definitely no new painter).
        expect(painter.paintCount, greaterThan(paintsBefore));
        expect(_scenePainter(tester), same(painter));
        expect(scenePainterCreations, 1);

        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(c.isInteracting, isFalse, reason: 'restored after 180 ms');
        expect(c.displayPointCount, 12);

        c.resetView();
        await tester.pump();
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);
        expect(_scenePainter(tester), same(painter));
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'two-finger gesture pans and zooms (Capture onScale: pointerCount > 1)',
    (tester) async {
      final c = await _pumpViewer(tester);
      try {
        c.onScaleStart(
          ScaleStartDetails(
            focalPoint: const Offset(90, 100),
            localFocalPoint: const Offset(90, 100),
            pointerCount: 2,
          ),
        );
        c.onScaleUpdate(
          ScaleUpdateDetails(
            focalPoint: const Offset(110, 120),
            localFocalPoint: const Offset(110, 120),
            pointerCount: 2,
            scale: 1.5,
          ),
        );
        await tester.pump();
        expect(c.translation, const Offset(20, 20));
        expect(c.userScale, kViewerDefaultUserScale * 1.5);
        expect(c.isInteracting, isTrue);
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);

        c.onScaleEnd(ScaleEndDetails());
        await tester.pump(const Duration(milliseconds: 300));
        expect(c.isInteracting, isFalse);
        expect(
          c.userScale,
          kViewerDefaultUserScale * 1.5,
          reason: 'zoom is kept after the gesture',
        );
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'pivot pick (Capture double-tap handler → pickPivotAt): nearest point becomes pivot in PCD source coords; resetPivot/resetView restore origin',
    (tester) async {
      final c = await _pumpViewer(tester);
      try {
        final center = Offset(c.viewerSize.width / 2, c.viewerSize.height / 2);
        Offset? bestOffset;
        vm.Vector3? bestPosition;
        var bestDistance = double.infinity;
        for (final p in c.debugBasePoints) {
          final o = c.projectToScreen(p.position);
          if (o == null) continue;
          final d = (o - center).distanceSquared;
          if (d < bestDistance) {
            bestDistance = d;
            bestOffset = o;
            bestPosition = p.position;
          }
        }
        expect(
          bestOffset,
          isNotNull,
          reason: 'projection needs the painted viewer',
        );
        expect(bestOffset!.dx, inInclusiveRange(4, 356));
        expect(bestOffset.dy, inInclusiveRange(4, 796));

        // The GestureDetector's onDoubleTapDown calls exactly this with the local
        // tap position (the real double-tap gesture itself is verified on the
        // emulator; driving Flutter's double-tap recogniser in widget tests is
        // flaky and hung the test runner).
        c.pickPivotAt(bestOffset);
        await tester.pump();

        expect(c.pivotViewer.x, closeTo(bestPosition!.x, 1e-6));
        expect(c.pivotViewer.y, closeTo(bestPosition.y, 1e-6));
        expect(c.pivotViewer.z, closeTo(bestPosition.z, 1e-6));
        expect(c.pivotSource.x, closeTo(bestPosition.x, 1e-6));
        expect(c.pivotSource.y, closeTo(-bestPosition.z, 1e-6));
        expect(c.pivotSource.z, closeTo(bestPosition.y, 1e-6));
        final src = c.pivotSource;
        final expectedMessage =
            '旋转中心: (${src.x.toStringAsFixed(2)}, ${src.y.toStringAsFixed(2)}, ${src.z.toStringAsFixed(2)})';
        expect(c.debugMessages, contains(expectedMessage));
        expect(c.hasData, isTrue, reason: 'pivot pick keeps the cloud');
        expect(
          _scenePainter(tester).lastVertexCount,
          _expectedPainterVertices(c),
        );

        // Picking the pivot does not change the camera.
        expect(c.rotationX, kViewerInitialRotationX);
        expect(c.rotationY, kViewerInitialRotationY);

        c.resetPivot();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(c.pivotViewer, vm.Vector3.zero());
        expect(c.pivotSource, vm.Vector3.zero());
        expect(c.debugMessages.last, '旋转中心已重置到 (0, 0, 0)');

        // A double-tap far from any point is a no-op with Capture's hint.
        c.pickPivotAt(const Offset(4, 4));
        await tester.pump();
        expect(c.pivotViewer, vm.Vector3.zero());
        expect(c.debugMessages.last, '未命中点，请双击更靠近点云区域的位置');

        c.resetView();
        await tester.pump();
        expect(c.pivotViewer, vm.Vector3.zero());
        expect(c.rotationY, kViewerInitialRotationY);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'one-tap pivot mode: tap selects the rotation centre, consumes the host tap, and can be cancelled',
    (tester) async {
      var hostTaps = 0;
      final c = await _pumpViewer(
        tester,
        onTap: () {
          hostTaps++;
        },
      );
      try {
        final center = Offset(c.viewerSize.width / 2, c.viewerSize.height / 2);
        Offset? bestOffset;
        vm.Vector3? bestPosition;
        var bestDistance = double.infinity;
        for (final p in c.debugBasePoints) {
          final o = c.projectToScreen(p.position);
          if (o == null) continue;
          final d = (o - center).distanceSquared;
          if (d < bestDistance) {
            bestDistance = d;
            bestOffset = o;
            bestPosition = p.position;
          }
        }
        expect(bestOffset, isNotNull);

        c.beginPivotPick();
        await tester.pump();
        expect(c.pivotPickMode, isTrue);
        final rect = tester.getRect(_key('capture-viewer-canvas'));
        await tester.tapAt(rect.topLeft + bestOffset!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(c.pivotPickMode, isFalse);
        expect(c.pivotViewer.x, closeTo(bestPosition!.x, 1e-6));
        expect(c.pivotViewer.y, closeTo(bestPosition.y, 1e-6));
        expect(c.pivotViewer.z, closeTo(bestPosition.z, 1e-6));
        expect(hostTaps, 0, reason: 'the pivot tap must not trigger host tap');
        expect(
          c.debugMessages.last,
          startsWith('旋转中心: '),
          reason: 'pivot success is announced for both host modes',
        );

        // A miss keeps the mode armed for another tap.
        c.beginPivotPick();
        await tester.pump();
        c.pickPivotAt(const Offset(4, 4));
        expect(c.pivotPickMode, isTrue);
        expect(c.debugMessages.last, contains('旋转中心未命中点'));
        c.cancelPivotPick();
        expect(c.pivotPickMode, isFalse);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'free-form polygon selection: single-finger draw filters the rendered points; clearSelection restores; live snapshot keeps the filter',
    (tester) async {
      final c = await _pumpViewer(tester);
      try {
        final painter = _scenePainter(tester);
        final center = Offset(c.viewerSize.width / 2, c.viewerSize.height / 2);
        Offset? target;
        var bestDistance = double.infinity;
        for (final p in c.debugBasePoints) {
          final o = c.projectToScreen(p.position);
          if (o == null) continue;
          final d = (o - center).distanceSquared;
          if (d < bestDistance) {
            bestDistance = d;
            target = o;
          }
        }
        expect(target, isNotNull);
        final t = target!;
        expect(t.dx, inInclusiveRange(40, 320));
        expect(t.dy, inInclusiveRange(40, 760));

        c.toggleSelectionMode();
        await tester.pump();
        expect(c.selectionModeEnabled, isTrue);
        expect(c.debugMessages.last, '自由选区已开启：单指绘制闭环后自动筛选');

        // Draw a closed box around the centre-most point. The first ~18 px are
        // consumed by drag slop, hence the generous half-size.
        const half = 24.0;
        final corners = <Offset>[
          Offset(t.dx - half, t.dy - half),
          Offset(t.dx + half, t.dy - half),
          Offset(t.dx + half, t.dy + half),
          Offset(t.dx - half, t.dy + half),
          Offset(t.dx - half, t.dy - half),
        ];
        final g = await tester.startGesture(corners.first);
        await tester.pump();
        for (var cIdx = 1; cIdx < corners.length; cIdx++) {
          final from = corners[cIdx - 1];
          final to = corners[cIdx];
          for (var step = 1; step <= 10; step++) {
            await g.moveTo(Offset.lerp(from, to, step / 10)!);
            await tester.pump(const Duration(milliseconds: 12));
          }
        }
        // While drawing, Capture's orange polygon preview painter is shown.
        expect(c.isSelectingRegion, isTrue);
        expect(c.selectionPathPoints.length, greaterThan(2));
        expect(_key('capture-viewer-selection-path'), findsOneWidget);

        await g.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        expect(c.isSelectingRegion, isFalse);
        expect(c.selectionModeEnabled, isFalse);
        expect(_key('capture-viewer-selection-path'), findsNothing);
        expect(c.hasSelection, isTrue);
        expect(c.selectedCount, greaterThan(0));
        expect(
          c.selectedCount,
          lessThan(12),
          reason: 'box filters out far points',
        );
        // Chunk culling may drop selected points in culled chunks; the
        // selection count itself is always computed on the full display.
        expect(c.submittedPointCount, lessThanOrEqualTo(c.selectedCount));
        expect(c.submittedPointCount, greaterThan(0));
        expect(
          c.displayPointCount,
          12,
          reason: 'display set stays the full sample',
        );
        expect(c.debugMessages.last, '选区完成：显示 ${c.selectedCount} / 12 个点');
        // The scene painter now draws only submitted (selected ∩ visible
        // chunks) points + axes/pivot.
        expect(
          _scenePainter(tester).lastVertexCount,
          _expectedPainterVertices(c),
        );
        expect(_scenePainter(tester), same(painter));

        // Clear restores the full display set (Capture: 取消选中).
        c.clearSelection();
        await tester.pump();
        expect(c.hasSelection, isFalse);
        expect(c.selectedCount, 0);
        expect(c.submittedPointCount, c.visibleChunkPointCount);
        expect(c.submittedPointCount, lessThanOrEqualTo(12));
        expect(c.debugMessages.last, '已取消选中，恢复全量显示');
        expect(
          _scenePainter(tester).lastVertexCount,
          _expectedPainterVertices(c),
        );

        // A live snapshot while a filter is active keeps the selection applied
        // (re-projected against the new cloud) and the camera unchanged.
        c.toggleSelectionMode();
        await tester.pump();
        final g2 = await tester.startGesture(corners.first);
        await tester.pump();
        for (var cIdx = 1; cIdx < corners.length; cIdx++) {
          final from = corners[cIdx - 1];
          final to = corners[cIdx];
          for (var step = 1; step <= 10; step++) {
            await g2.moveTo(Offset.lerp(from, to, step / 10)!);
            await tester.pump(const Duration(milliseconds: 12));
          }
        }
        await g2.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(c.hasSelection, isTrue);
        final selectedBefore = c.selectedCount;
        expect(selectedBefore, greaterThan(0));

        await c.loadSnapshot('/fake/viewer.pcd');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(
          c.hasSelection,
          isTrue,
          reason: 'selection survives live updates',
        );
        expect(c.selectedCount, selectedBefore);
        expect(c.submittedPointCount, lessThanOrEqualTo(selectedBefore));
        expect(c.rotationY, kViewerInitialRotationY);
        expect(c.pivotViewer, vm.Vector3.zero());
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'onTap fires for a single tap on the map (host uses it to dismiss overlays)',
    (tester) async {
      var taps = 0;
      final c = await _pumpViewer(tester, onTap: () => taps++);
      try {
        await tester.tapAt(const Offset(40, 180));
        await tester.pump(const Duration(milliseconds: 80));
        expect(taps, 1);
        await tester.tapAt(const Offset(300, 600));
        await tester.pump(const Duration(milliseconds: 80));
        expect(taps, 2);
        expect(c.hasData, isTrue);
        expect(c.rotationY, kViewerInitialRotationY);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    'memory regression: painter created once, listener count bounded across many rebuilds/notifies, listeners removed on unmount',
    (tester) async {
      final c = await _pumpViewer(tester);
      expect(scenePainterCreations, 1);
      final painter = _scenePainter(tester);
      final initialListeners = c.debugListenerCount;
      // One ListenableBuilder on the controller; the painter listens to
      // sceneRepaint/camera (not to the controller directly).
      expect(initialListeners, 1);
      final paintsBefore = painter.paintCount;

      // Simulate a live host: many setting changes, selection toggles, pivot
      // resets and rebuilds. A leaking implementation (stock DiTreDi) would have
      // created dozens of painters retained by the camera controller here.
      for (var i = 0; i < 40; i++) {
        c.setPointWidth(1.0 + (i % 9) * 0.4);
        c.setColorMode(ViewerColorMode.values[i % 3]);
        c.setShowAxes(i.isEven);
        c.setBackground(
          i.isEven ? ViewerBackground.black : ViewerBackground.deepBlue,
        );
        c.toggleSelectionMode();
        if (i % 4 == 0) c.toggleSelectionMode();
        c.resetPivot();
        c.resetView();
        await tester.pump();
      }
      expect(scenePainterCreations, 1, reason: 'no painter per rebuild');
      expect(_scenePainter(tester), same(painter));
      expect(c.debugListenerCount, initialListeners);
      expect(painter.paintCount, greaterThan(paintsBefore));
      expect(painter.lastVertexCount, greaterThan(0));

      // Unmount: RenderCustomPaint detaches the painter's repaint Listenable and
      // ListenableBuilder removes its listener → no listeners are left behind.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        c.debugListenerCount,
        0,
        reason: 'no leaked listeners after unmount',
      );
      c.dispose();
      await tester.binding.setSurfaceSize(null);
    },
  );

  testWidgets(
    '0.26 Focus Mode canvas tap: projected pick, 1.2 m cyan highlight + retained-hue dim without changing point count; coverage/heatmap overlay keys absent; host tap restored when Focus off; static modes drop the buffer',
    (tester) async {
      var hostTaps = 0;
      final c = await _pumpViewer(tester, onTap: () => hostTaps++);
      try {
        final beforeCount = c.submittedPointCount;
        expect(c.displayPointCount, 12);
        expect(beforeCount, inInclusiveRange(1, 12));
        // Pick a rendered point whose projection is well inside the viewport.
        Offset? target;
        var best = double.infinity;
        for (final p in c.debugBasePoints) {
          final s = c.projectToScreen(p.position);
          if (s == null) continue;
          final d = (s - const Offset(180, 400)).distance;
          if (d < best) {
            best = d;
            target = s;
          }
        }
        expect(target, isNotNull);
        expect(best, lessThan(150));

        // 0.26 removed the Coverage Heatmap: no overlay layer/key/text exists.
        expect(_key('capture-coverage-overlay'), findsNothing);
        expect(find.textContaining('热力'), findsNothing);
        expect(find.textContaining('覆盖'), findsNothing);

        // 0.26: the default 距离着色 is dynamic camera-distance colouring, so
        // the render-layer buffer exists even without Focus.
        expect(c.settings.colorMode, ViewerColorMode.distance);
        expect(c.debugDynamicColorBuffer, isNotNull);
        final base = Int32List.fromList(c.debugDynamicColorBuffer!);
        expect(base, hasLength(12));

        // Focus Mode ON: tap selects focus; host onTap is NOT called.
        c.setFocusMode(true);
        await tester.pump();
        await tester.tapAt(target!);
        await tester.pump(const Duration(milliseconds: 60));
        expect(c.focusModeEnabled, isTrue);
        expect(c.focusHasSelection, isTrue);
        expect(c.focusState.selectedCount, greaterThanOrEqualTo(1));
        expect(c.focusState.radiusMeters, 1.2);
        expect(kViewerFocusDefaultRadiusMeters, 1.2);
        expect(
          hostTaps,
          0,
          reason: 'Focus tap must not trigger host overlay dismiss',
        );
        expect(
          c.submittedPointCount,
          beforeCount,
          reason: 'Focus highlights/dims but never filters points',
        );
        expect(
          _scenePainter(tester).lastVertexCount,
          greaterThanOrEqualTo(beforeCount * 6),
        );
        // No polygon selection is created by Focus.
        expect(c.hasSelection, isFalse);

        // Focused points are exactly the vivid cyan highlight; non-focused
        // points keep their distance hue dimmed (opaque, never grey/hidden).
        final buf = c.debugDynamicColorBuffer!;
        expect(buf, hasLength(12));
        var cyan = 0;
        for (var i = 0; i < 12; i++) {
          final argb = buf[i] & 0xFFFFFFFF;
          expect((argb >> 24) & 0xFF, 0xFF);
          if (argb == FocusColorModulator.highlightArgb) {
            cyan++;
          } else {
            expect(
              argb,
              FocusColorModulator.apply(base[i] & 0xFFFFFFFF, focused: false),
              reason: 'non-focused point $i keeps its dimmed distance colour',
            );
            expect(argb, isNot(base[i] & 0xFFFFFFFF));
          }
        }
        expect(
          cyan,
          c.focusState.selectedCount,
          reason: 'the selected neighbourhood is the cyan highlight set',
        );
        expect(cyan, greaterThanOrEqualTo(1));
        expect(_key('capture-coverage-overlay'), findsNothing);

        // Exit Focus Mode: distance colouring stays dynamic and restores the
        // base colours exactly; host tap works again.
        c.setFocusMode(false);
        await tester.pump();
        expect(c.focusHasSelection, isFalse);
        expect(c.debugDynamicColorBuffer, isNotNull);
        for (var i = 0; i < 12; i++) {
          expect(
            c.debugDynamicColorBuffer![i] & 0xFFFFFFFF,
            base[i] & 0xFFFFFFFF,
            reason: 'exiting Focus restores the distance colour at $i',
          );
        }
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 30));
        expect(hostTaps, 1, reason: 'original host tap behaviour restored');

        // Static 单色 without Focus → no dynamic buffer; Focus over a static
        // mode brings the modulation buffer back without touching point colours.
        c.setColorMode(ViewerColorMode.flat);
        await tester.pump();
        expect(c.debugDynamicColorBuffer, isNull);
        c.setFocusMode(true);
        await tester.pump();
        expect(c.debugDynamicColorBuffer, isNotNull);
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 60));
        expect(c.focusHasSelection, isTrue);
        expect(c.submittedPointCount, beforeCount);
        expect(
          c.debugBasePoints.every((p) => p.color == const Color(0xFFFFFFFF)),
          isTrue,
        );
        final flatBuf = c.debugDynamicColorBuffer!;
        expect(
          flatBuf.any(
            (v) => (v & 0xFFFFFFFF) == FocusColorModulator.highlightArgb,
          ),
          isTrue,
        );
        for (final argb in flatBuf) {
          expect((argb >> 24) & 0xFF, 0xFF);
        }
        c.setFocusMode(false);
        await tester.pump();
        expect(c.debugDynamicColorBuffer, isNull);
        c.setColorMode(ViewerColorMode.distance);
        await tester.pump();
        expect(c.debugDynamicColorBuffer, isNotNull);
      } finally {
        await _unmount(tester, c);
      }
    },
  );

  testWidgets(
    '0.26 first-person camera in the widget: perspective matrix override + depth-clipped paint still counts every vertex (cloud + clipped axes); focus tap routes through the projected point; orthographic first-person keeps the vertex count',
    (tester) async {
      // Viewer-space points, written in PCD source coords via viewerToSource.
      // Camera at the world origin facing +X / up +Y / right +Z (identity
      // attitude, gravity down): x_cam = q.z, y_cam = q.y, depth = q.x.
      final parser = FakePcdParser(
        points: <Point3D>[
          Point3D(viewerToSource(vm.Vector3(9, 3, 0))), // visible, centre line
          Point3D(viewerToSource(vm.Vector3(9, 3, 2))), // visible, right of it
          Point3D(viewerToSource(vm.Vector3(-3, 1, 0))), // behind → clipped
          Point3D(
            viewerToSource(vm.Vector3(305, 0, 0)),
          ), // beyond far → clipped
        ],
      );
      final c = await _pumpViewer(tester, parser: parser);
      try {
        expect(c.displayPointCount, 4);
        expect(c.submittedPointCount, inInclusiveRange(1, 4));
        expect(c.sourcePointCount, 4);
        final painter = _scenePainter(tester);
        final paintsBefore = painter.paintCount;
        expect(c.firstPersonActive, isFalse);
        expect(_key('capture-coverage-overlay'), findsNothing);

        // Post initial pose → origin-first-person, perspective by default.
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
        await tester.pump();
        expect(c.firstPersonAtOrigin, isTrue);
        expect(c.firstPersonFollowingDevice, isFalse);
        expect(c.poseCameraActive, isTrue);
        expect(c.perspective, isTrue);
        expect(c.firstPersonPerspectiveActive, isTrue);
        expect(c.userScale, kViewerDefaultUserScale);
        expect(c.cameraWorldPositionViewer, vm.Vector3.zero());
        expect(painter.paintCount, greaterThan(paintsBefore));
        // Clipped vertices are zeroed by the painter, never dropped: the cloud
        // (4×6) and axes/pivot (3×6 + 6) are all still counted, even though the
        // axes at the origin are clipped at the camera plane.
        expect(painter.lastVertexCount, _expectedPainterVertices(c));
        expect(c.submittedPointCount, inInclusiveRange(1, 4));

        // First-person projection uses the viewport height FOV (65°) and the
        // real camera position: 360×800 → f = 400 / tan(32.5°).
        final f = 400 / math.tan(32.5 * math.pi / 180.0);
        final p0 = c.projectToScreen(vm.Vector3(9, 3, 0))!;
        expect(p0.dx, closeTo(180, 1e-6));
        expect(p0.dy, closeTo(400 - f * 3 / 9, 1e-6));
        final p1 = c.projectToScreen(vm.Vector3(9, 3, 2))!;
        expect(p1.dx, closeTo(180 + f * 2 / 9, 1e-6));
        expect(p1.dy, closeTo(400 - f * 3 / 9, 1e-6));
        // Behind / beyond-far points are not hittable (clipped), but stay in
        // the data and the render list.
        expect(c.projectToScreen(vm.Vector3(-3, 1, 0)), isNull);
        expect(c.projectToScreen(vm.Vector3(305, 0, 0)), isNull);
        expect(c.submittedPointCount, inInclusiveRange(1, 4));
        expect(c.sourcePointCount, 4);
        expect(painter.lastVertexCount, _expectedPainterVertices(c));

        // Tap-to-focus in first-person: the canvas tap at the projected point
        // picks that world point, highlights it cyan and dims the rest — while
        // keeping every vertex/point. Snap the dynamic anchors to the origin
        // camera first so the base colours are stable across the Focus refresh.
        c.setColorMode(ViewerColorMode.flat);
        c.setColorMode(ViewerColorMode.distance);
        await tester.pump();
        final base = Int32List.fromList(c.debugDynamicColorBuffer!);
        expect(base, hasLength(4));
        c.setFocusMode(true);
        await tester.pump();
        await tester.tapAt(p0);
        await tester.pump(const Duration(milliseconds: 60));
        expect(c.focusHasSelection, isTrue);
        expect(c.focusState.centerViewer!.x, closeTo(9, 1e-6));
        expect(c.focusState.centerViewer!.y, closeTo(3, 1e-6));
        expect(c.focusState.centerViewer!.z, closeTo(0, 1e-6));
        expect(c.focusState.radiusMeters, 1.2);
        expect(c.focusState.selectedCount, 1);
        final focused = c.debugDynamicColorBuffer!;
        expect(focused, hasLength(4));
        expect(focused[0] & 0xFFFFFFFF, FocusColorModulator.highlightArgb);
        for (var i = 1; i < 4; i++) {
          expect(
            focused[i] & 0xFFFFFFFF,
            FocusColorModulator.apply(base[i] & 0xFFFFFFFF, focused: false),
            reason: 'non-focused point $i keeps its dimmed distance hue',
          );
          expect((focused[i] >> 24) & 0xFF, 0xFF);
        }
        expect(c.submittedPointCount, inInclusiveRange(1, 4));
        expect(painter.lastVertexCount, _expectedPainterVertices(c));

        // Orthographic first-person keeps the same vertex count and frames at
        // the 5 m reference depth: offset = (f/5)·x_cam (no perspective divide).
        c.setFocusMode(false);
        c.setPerspective(false);
        await tester.pump();
        expect(c.perspective, isFalse);
        expect(c.poseCameraActive, isTrue);
        expect(kViewerFirstPersonOrthoReferenceDepthMeters, 5.0);
        final f5 = f / kViewerFirstPersonOrthoReferenceDepthMeters;
        final o0 = c.projectToScreen(vm.Vector3(9, 3, 0))!;
        expect(o0.dx, closeTo(180, 1e-6));
        expect(o0.dy, closeTo(400 - f5 * 3, 1e-6));
        final o1 = c.projectToScreen(vm.Vector3(9, 3, 2))!;
        expect(o1.dx, closeTo(180 + f5 * 2, 1e-6));
        expect(o1.dy, closeTo(400 - f5 * 3, 1e-6));
        expect(c.submittedPointCount, inInclusiveRange(1, 4));
        expect(painter.lastVertexCount, _expectedPainterVertices(c));
        expect(_key('capture-coverage-overlay'), findsNothing);
        expect(find.textContaining('热力'), findsNothing);
      } finally {
        await _unmount(tester, c);
      }
    },
  );
}
