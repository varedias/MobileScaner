import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/coverage_analyzer.dart';
import 'package:pointtrail_flutter/viewer/coverage_overlay_painter.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/scene_painter.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

const Size _portrait = Size(360, 800);
const int _cloudVertexCount = 12 * 6; // 12 points × 6 vertices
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
        expect(painter.lastVertexCount, _cloudVertexCount + _axesVertexCount);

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
        expect(c.renderedPointCount, 12);

        // Axes switch hides the axes + pivot marker (vertex count drops) but
        // keeps the cloud.
        c.setShowAxes(false);
        await tester.pump();
        expect(c.buildFigures(), hasLength(1));
        expect(_scenePainter(tester).lastVertexCount, _cloudVertexCount);
        c.setShowAxes(true);
        await tester.pump();
        expect(
          _scenePainter(tester).lastVertexCount,
          _cloudVertexCount + _axesVertexCount,
        );

        // Height colouring → teal→orange; flat → white; point size → widths.
        c.setColorMode(ViewerColorMode.height);
        await tester.pump();
        expect(c.renderedPoints.first.color, viewerHeightColor(0));
        expect(c.renderedPoints.last.color, viewerHeightColor(1));

        c.setColorMode(ViewerColorMode.flat);
        await tester.pump();
        expect(
          c.renderedPoints.every((p) => p.color == const Color(0xFFFFFFFF)),
          isTrue,
        );

        c.setPointWidth(3.0);
        await tester.pump();
        expect(c.renderedPoints.every((p) => p.width == 3.0), isTrue);
        expect(c.renderedPoints, hasLength(12));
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
        expect(c.renderedPointCount, 12);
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
        for (final p in c.renderedPoints) {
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
          _cloudVertexCount + _axesVertexCount,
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
    'free-form polygon selection: single-finger draw filters the rendered points; clearSelection restores; live snapshot keeps the filter',
    (tester) async {
      final c = await _pumpViewer(tester);
      try {
        final painter = _scenePainter(tester);
        final center = Offset(c.viewerSize.width / 2, c.viewerSize.height / 2);
        Offset? target;
        var bestDistance = double.infinity;
        for (final p in c.renderedPoints) {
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
        expect(c.renderedPointCount, c.selectedCount);
        expect(
          c.displayPointCount,
          12,
          reason: 'display set stays the full sample',
        );
        expect(c.debugMessages.last, '选区完成：显示 ${c.selectedCount} / 12 个点');
        // The scene painter now draws only the selected subset + axes/pivot.
        expect(
          _scenePainter(tester).lastVertexCount,
          c.selectedCount * 6 + _axesVertexCount,
        );
        expect(_scenePainter(tester), same(painter));

        // Clear restores the full display set (Capture: 取消选中).
        c.clearSelection();
        await tester.pump();
        expect(c.hasSelection, isFalse);
        expect(c.selectedCount, 0);
        expect(c.renderedPointCount, 12);
        expect(c.debugMessages.last, '已取消选中，恢复全量显示');
        expect(
          _scenePainter(tester).lastVertexCount,
          _cloudVertexCount + _axesVertexCount,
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
        expect(c.renderedPointCount, selectedBefore);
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
    '0.25 Focus Mode canvas tap: picks nearest point via existing picking (no host onTap), shows dynamic focus buffer without changing point count; turning Focus off restores host tap; coverage overlay is a separate layer that can be toggled without touching the cloud',
    (tester) async {
      var hostTaps = 0;
      final c = await _pumpViewer(tester, onTap: () => hostTaps++);
      try {
        final beforeCount = c.renderedPointCount;
        expect(beforeCount, 12);
        // Pick a rendered point whose projection is well inside the viewport.
        Offset? target;
        var best = double.infinity;
        for (final p in c.renderedPoints) {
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

        // Focus Mode ON: tap selects focus; host onTap is NOT called.
        c.setFocusMode(true);
        await tester.pump();
        await tester.tapAt(target!);
        await tester.pump(const Duration(milliseconds: 60));
        expect(c.focusModeEnabled, isTrue);
        expect(c.focusHasSelection, isTrue);
        expect(c.focusState.selectedCount, greaterThanOrEqualTo(1));
        expect(
          hostTaps,
          0,
          reason: 'Focus tap must not trigger host overlay dismiss',
        );
        expect(
          c.renderedPointCount,
          beforeCount,
          reason: 'Focus highlights/dims but never filters points',
        );
        expect(c.debugDynamicColorBuffer, isNotNull);
        expect(
          _scenePainter(tester).lastVertexCount,
          greaterThanOrEqualTo(12 * 6),
        );
        // No polygon selection is created by Focus.
        expect(c.hasSelection, isFalse);

        // Exit Focus Mode: normal host tap works again; buffer gone.
        c.setFocusMode(false);
        await tester.pump();
        expect(c.debugDynamicColorBuffer, isNull);
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 30));
        expect(hostTaps, 1, reason: 'original host tap behaviour restored');
        expect(c.focusHasSelection, isFalse);

        // Coverage overlay: toggled layer above the scene, drawn only when
        // enabled; all points remain rendered and the cloud painter is intact.
        c.updateCoverageInputs(
          poses: <CoveragePose>[
            CoveragePose(position: vm.Vector3(4, 1.4, 0), time: 0),
            CoveragePose(position: vm.Vector3(4, 1.2, 0.2), time: 1),
          ],
          gravityViewer: vm.Vector3(0, -9.81, 0),
        );
        c.setCoverageEnabled(true);
        await tester.pump();
        expect(c.coverageResult, isNotNull);
        expect(c.coverageResult!.available, isTrue);
        expect(_key('capture-coverage-overlay'), findsOneWidget);
        final overlayPaint = tester.widget<CustomPaint>(
          _key('capture-coverage-overlay'),
        );
        expect(overlayPaint.painter, isA<ViewerCoverageOverlayPainter>());
        expect(c.renderedPointCount, beforeCount);
        expect(c.displayPointCount, 12);
        expect(_key('capture-scene'), findsOneWidget);
        expect(_scenePainter(tester), isNotNull);
        c.setCoverageEnabled(false);
        await tester.pump();
        expect(_key('capture-coverage-overlay'), findsNothing);
        expect(c.renderedPointCount, beforeCount);
      } finally {
        await _unmount(tester, c);
      }
    },
  );
}
