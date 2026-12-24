import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/capture_viewer/capture_scene_painter.dart';
import 'package:pointtrail_flutter/capture_viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/ui/widgets/panel_widgets.dart';

import 'support/fake_pcd_parser.dart';
import 'support/test_harness.dart';
import 'support/ui_helpers.dart';

/// Overlay opened via the right-rail 显示 button. Snapshot feeder is disabled
/// in these tests (`snapshotInterval: Duration.zero`); the viewer is seeded
/// directly so the assertions are deterministic.
const Duration _noFeed = Duration.zero;

void main() {
  setUp(() {
    captureScenePainterCreations = 0;
  });

  testApp(
    'display overlay: new Capture-viewer controls, non-modal, closes on map tap / back / system back / onNewMap',
    (tester, app) async {
      await seedViewer(tester, app);
      expect(key('legend-card'), findsOneWidget);

      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      expect(key('overlay-panel'), findsOneWidget);
      expect(tester.widget<Text>(key('overlay-title')).data, '显示设置');
      expect(find.byType(BottomSheet), findsNothing);
      // HUD / dock / rail / idle card hidden while an overlay is open.
      expect(key('bottom-dock'), findsNothing);
      expect(key('idle-import-card'), findsNothing);
      expect(key('rail-display'), findsNothing);
      // Bottom sheet leaves the upper map visible; no old native-visual controls.
      final overlayRect = tester.getRect(key('overlay-panel'));
      expect(overlayRect.top, greaterThan(kPortrait.height * 0.25));
      expect(overlayRect.bottom, lessThanOrEqualTo(kPortrait.height));
      expectNoOldViewerKeys();

      // Capture-viewer controls.
      expect(find.text('点云显示'), findsOneWidget);
      expect(key('viewer-point-width-slider'), findsOneWidget);
      expect(key('viewer-color-distance'), findsOneWidget);
      expect(key('viewer-color-height'), findsOneWidget);
      expect(key('viewer-color-flat'), findsOneWidget);
      expect(key('viewer-bg-black'), findsOneWidget);
      expect(key('viewer-bg-deepBlue'), findsOneWidget);
      expect(key('viewer-toggle-axes'), findsOneWidget);
      expect(key('viewer-selection-toggle'), findsOneWidget);
      expect(
        key('viewer-selection-clear'),
        findsNothing,
        reason: 'no selection filter yet',
      );
      expect(key('viewer-reset-pivot'), findsOneWidget);
      expect(key('viewer-reset-defaults'), findsOneWidget);

      // A tap on the uncovered map (via the viewer's onTap callback) closes it.
      await tester.tapAt(const Offset(30, 170));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(key('overlay-panel'), findsNothing);
      expect(key('bottom-dock'), findsOneWidget);
      expect(key('legend-card'), findsOneWidget);

      // Back arrow closes.
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      expect(key('overlay-panel'), findsOneWidget);
      await tapKey(
        tester,
        'overlay-back',
        after: const Duration(milliseconds: 220),
      );
      expect(key('overlay-panel'), findsNothing);

      // System back closes the overlay (PopScope), not the app.
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(key('overlay-panel'), findsNothing);

      // onNewMap closes the overlay and clears the viewer data.
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      expect(app.viewer.hasData, isTrue);
      app.fake.emitNewMap();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(key('overlay-panel'), findsNothing);
      expect(app.viewer.hasData, isFalse);
      expect(key('legend-card'), findsNothing);
    },
    snapshotInterval: _noFeed,
    bridge: activeBridge,
  );

  testApp(
    'point size, colour mode, background and axes drive the viewer; legend follows; state persists across re-open',
    (tester, app) async {
      await seedViewer(tester, app);
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );

      // Point width: drag the slider and release → controller rebuilds widths
      // in place (no re-parse, camera untouched).
      expect(app.viewer.settings.pointWidth, 1.2);
      final slider = key('viewer-point-width-slider');
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      await tester.drag(slider, const Offset(60, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final width = app.viewer.settings.pointWidth;
      expect(width, greaterThan(1.2));
      expect(width, inInclusiveRange(1.0, 5.0));
      expect(
        width * 10,
        closeTo((width * 10).roundToDouble(), 1e-9),
        reason: '0.1 step',
      );
      expect(app.viewer.renderedPoints.every((p) => p.width == width), isTrue);
      expect(
        app.parser.calls,
        hasLength(1),
        reason: 'width change is in-place',
      );
      expect(find.text('${width.toStringAsFixed(1)} px'), findsOneWidget);
      final widthAfterDrag = width;

      // Height colouring (teal→orange) + deep blue background + axes off.
      await tapKey(tester, 'viewer-color-height');
      await tapKey(tester, 'viewer-bg-deepBlue');
      await tapKey(tester, 'viewer-toggle-axes');
      await tester.pump();
      expect(app.viewer.settings.colorMode, ViewerColorMode.height);
      expect(app.viewer.settings.background, ViewerBackground.deepBlue);
      expect(app.viewer.settings.showAxes, isFalse);
      expect(app.viewer.renderedPoints.first.color, viewerHeightColor(0));
      expect(app.viewer.renderedPoints.last.color, viewerHeightColor(1));
      expect(app.viewer.buildFigures(), hasLength(1));

      // Close: the HUD legend is viewer-driven (height), background deep blue,
      // the painter draws the cloud only.
      await tapKey(
        tester,
        'overlay-close',
        after: const Duration(milliseconds: 220),
      );
      expect(key('legend-card'), findsOneWidget);
      expect(legendText(tester), 'Z 高度 · -1.00 ~ 4.50 m');
      expect(legendGradientColors(tester), <Color>[
        for (final c in kHeightLegendColors) Color(c),
      ]);
      expect(key('legend-near-label'), findsNothing);
      expect(
        tester.widget<Container>(key('capture-viewer')).color,
        const Color(0xFF060B12),
      );
      final painter =
          tester.widget<CustomPaint>(key('capture-scene')).painter!
              as CaptureScenePainter;
      expect(painter.lastVertexCount, 12 * 6);
      expect(captureScenePainterCreations, 1);

      // Re-open: controls reflect the persisted state; switch to flat colour.
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      expect(
        tester.widget<PtChoiceChip>(key('viewer-color-height')).selected,
        isTrue,
      );
      expect(
        tester.widget<PtChoiceChip>(key('viewer-bg-deepBlue')).selected,
        isTrue,
      );
      expect(
        tester.widget<Slider>(key('viewer-point-width-slider')).value,
        widthAfterDrag,
      );
      await tapKey(tester, 'viewer-color-flat');
      await tester.pump();
      expect(
        app.viewer.renderedPoints.every(
          (p) => p.color == const Color(0xFFFFFFFF),
        ),
        isTrue,
      );
      await tapKey(
        tester,
        'overlay-close',
        after: const Duration(milliseconds: 220),
      );
      expect(legendText(tester), '单色 · #FFFFFF');
      expect(legendGradientColors(tester), <Color>[
        const Color(0xFFFFFFFF),
        const Color(0xFFFFFFFF),
      ]);
    },
    snapshotInterval: _noFeed,
    bridge: activeBridge,
  );

  testApp(
    'display budget: 2.5万 default, switching reloads the current snapshot with new maxPoints, counts update, camera kept',
    (tester, app) async {
      await seedViewer(
        tester,
        app,
        points: FakePcdParser.largeCloud(count: 30000),
        sourceCount: 30000,
      );
      // Default 2.5万: stride ceil(30000/25000)=2 → 15000 sampled.
      expect(app.viewer.settings.displayBudget, 25000);
      expect(app.viewer.sourcePointCount, 30000);
      expect(app.viewer.displayPointCount, 15000);
      expect(app.parser.calls.single.maxPoints, 25000);
      app.viewer.camera.update(
        rotationX: 28,
        rotationY: 205,
        translation: const Offset(5, 5),
        userScale: 1.4,
      );
      await tester.pump();

      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      await tester.ensureVisible(key('viewer-info-source'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(key('viewer-info-source')).data, '30,000');
      expect(tester.widget<Text>(key('viewer-info-display')).data, '15,000');
      expect(tester.widget<Text>(key('viewer-info-render')).data, '15,000');

      await tapKey(
        tester,
        'viewer-budget-50000',
        after: const Duration(milliseconds: 120),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(app.viewer.settings.displayBudget, 50000);
      expect(app.parser.calls.last.maxPoints, 50000);
      expect(
        app.parser.calls.last.path,
        '/fake/seed.pcd',
        reason: 'reloads the current snapshot',
      );
      expect(app.viewer.displayPointCount, 30000);
      expect(app.viewer.sourcePointCount, 30000);
      expect(
        app.viewer.rotationX,
        28,
        reason: 'budget reload keeps the camera',
      );
      expect(app.viewer.rotationY, 205);
      expect(app.viewer.translation, const Offset(5, 5));
      expect(app.viewer.userScale, 1.4);
      expect(tester.widget<Text>(key('viewer-info-display')).data, '30,000');
      expect(tester.widget<Text>(key('viewer-info-render')).data, '30,000');

      await tapKey(
        tester,
        'viewer-budget-100000',
        after: const Duration(milliseconds: 120),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(app.viewer.settings.displayBudget, 100000);
      expect(app.parser.calls.last.maxPoints, 100000);
      expect(app.viewer.displayPointCount, 30000);

      await tapKey(
        tester,
        'viewer-budget-200000',
        after: const Duration(milliseconds: 120),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(app.viewer.settings.displayBudget, 200000);
      expect(app.parser.calls.last.maxPoints, 200000);
      expect(app.viewer.displayPointCount, 30000);
      expect(app.viewer.rotationX, 28);

      // Budget chips reflect the selected one.
      expect(
        tester.widget<PtChoiceChip>(key('viewer-budget-200000')).selected,
        isTrue,
      );
      expect(
        tester.widget<PtChoiceChip>(key('viewer-budget-25000')).selected,
        isFalse,
      );
    },
    snapshotInterval: _noFeed,
    bridge: activeBridge,
  );

  testApp(
    'selection controls: 开始选区/退出选区, clear only with a filter, summary + render counts update, 清除选区 restores the cloud',
    (tester, app) async {
      await seedViewer(tester, app);
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      expect(key('viewer-selection-clear'), findsNothing);
      await tapKey(tester, 'viewer-selection-toggle');
      expect(app.viewer.selectionModeEnabled, isTrue);
      await pumpSnackIn(tester);
      expect(find.text('自由选区已开启：单指绘制闭环后自动筛选'), findsOneWidget);
      await pumpSnackBarOut(tester);
      // The button label toggles to 退出选区 while selection mode is on.
      expect(find.text('退出选区'), findsOneWidget);

      // Close the overlay and draw a closed polygon around the centre point.
      await tapKey(
        tester,
        'overlay-close',
        after: const Duration(milliseconds: 220),
      );
      expect(app.viewer.selectionModeEnabled, isTrue);
      final selected = await drawSelectionBox(tester, app);
      expect(selected, greaterThan(0));
      expect(selected, lessThan(12));
      expect(app.viewer.hasSelection, isTrue);
      expect(app.viewer.renderedPointCount, selected);
      expect(app.viewer.selectionModeEnabled, isFalse);
      expect(find.text('选区完成：显示 $selected / 12 个点'), findsOneWidget);
      expect(
        key('legend-card'),
        findsOneWidget,
        reason: 'legend still shown while filtered',
      );

      // Let the selection SnackBar expire: it floats above the dock/rail area.
      await pumpSnackBarOut(tester);

      // Re-open: 清除选区 appears only now, plus the filter summary; render
      // count reflects the selection while 显示 stays the sampled total.
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      await tester.ensureVisible(key('viewer-info-render'));
      await tester.pumpAndSettle();
      expect(key('viewer-selection-clear'), findsOneWidget);
      expect(key('viewer-selection-summary'), findsOneWidget);
      expect(find.text('已筛选：显示 $selected / 12 点'), findsOneWidget);
      expect(tester.widget<Text>(key('viewer-info-display')).data, '12');
      expect(tester.widget<Text>(key('viewer-info-render')).data, '$selected');
      expect(find.text('已筛选'), findsWidgets);

      await tapKey(tester, 'viewer-selection-clear');
      await tester.pump(const Duration(milliseconds: 120));
      expect(app.viewer.hasSelection, isFalse);
      expect(app.viewer.renderedPointCount, 12);
      expect(app.viewer.selectionModeEnabled, isFalse);
      expect(key('viewer-selection-clear'), findsNothing);
      expect(key('viewer-selection-summary'), findsNothing);
      expect(tester.widget<Text>(key('viewer-info-render')).data, '12');
      expect(find.text('已取消选中，恢复全量显示'), findsOneWidget);
      await pumpSnackBarOut(tester);
    },
    snapshotInterval: _noFeed,
    bridge: activeBridge,
  );

  testApp(
    'reset pivot, restore defaults (Capture defaults, selection off, budget 2.5万 reload), camera kept',
    (tester, app) async {
      await seedViewer(tester, app);
      // Pick a pivot first via the projection helper.
      final center = Offset(
        app.viewer.viewerSize.width / 2,
        app.viewer.viewerSize.height / 2,
      );
      Offset? nearest;
      var best = double.infinity;
      for (final p in app.viewer.renderedPoints) {
        final o = app.viewer.projectToScreen(p.position);
        if (o == null) continue;
        final d = (o - center).distanceSquared;
        if (d < best) {
          best = d;
          nearest = o;
        }
      }
      app.viewer.pickPivotAt(nearest!);
      await tester.pump();
      expect(app.viewer.pivotViewer.length, greaterThan(0));
      // Dismiss the pivot-pick SnackBar: it floats above the dock and can cover
      // the rail until it auto-dismisses.
      await pumpSnackBarOut(tester);

      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      await tapKey(tester, 'viewer-reset-pivot');
      await tester.pump(const Duration(milliseconds: 80));
      expect(app.viewer.pivotViewer.x, 0);
      expect(app.viewer.pivotViewer.y, 0);
      expect(app.viewer.pivotViewer.z, 0);
      expect(find.text('旋转中心已重置到 (0, 0, 0)'), findsOneWidget);
      await pumpSnackBarOut(tester);

      // Change everything away from defaults through the controller.
      app.viewer.setPointWidth(3.5);
      app.viewer.setColorMode(ViewerColorMode.height);
      app.viewer.setBackground(ViewerBackground.deepBlue);
      app.viewer.setShowAxes(false);
      await app.viewer.setDisplayBudget(50000);
      app.viewer.camera.update(
        rotationX: 31,
        rotationY: 200,
        translation: const Offset(6, 6),
        userScale: 1.6,
      );
      await tester.pump();
      expect(app.viewer.settings, isNot(ViewerSettings.defaults));
      final callsBefore = app.parser.calls.length;

      await tapKey(
        tester,
        'viewer-reset-defaults',
        after: const Duration(milliseconds: 160),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pump(const Duration(milliseconds: 80));

      expect(app.viewer.settings, ViewerSettings.defaults);
      expect(app.viewer.settings.pointWidth, 1.2);
      expect(app.viewer.settings.colorMode, ViewerColorMode.distance);
      expect(app.viewer.settings.background, ViewerBackground.black);
      expect(app.viewer.settings.showAxes, isTrue);
      expect(app.viewer.settings.displayBudget, 25000);
      expect(app.viewer.hasSelection, isFalse);
      expect(app.viewer.selectionModeEnabled, isFalse);
      expect(app.viewer.renderedPoints.every((p) => p.width == 1.2), isTrue);
      expect(app.viewer.buildFigures(), hasLength(5));
      expect(
        app.parser.calls.length,
        callsBefore + 1,
        reason: 'budget reset reloads 2.5万',
      );
      expect(app.parser.calls.last.maxPoints, 25000);
      expect(app.viewer.displayPointCount, 12);
      // Camera is not part of restore-defaults (适配 resets the camera).
      expect(app.viewer.rotationX, 31);
      expect(app.viewer.rotationY, 200);
      expect(app.viewer.translation, const Offset(6, 6));
      expect(app.viewer.userScale, 1.6);
      await pumpSnackIn(tester);
      expect(find.text('已恢复默认显示设置'), findsOneWidget);
      await pumpSnackBarOut(tester);
      expect(
        tester.widget<PtChoiceChip>(key('viewer-color-distance')).selected,
        isTrue,
      );
      expect(
        tester.widget<PtChoiceChip>(key('viewer-bg-black')).selected,
        isTrue,
      );
      expect(
        tester.widget<PtChoiceChip>(key('viewer-budget-25000')).selected,
        isTrue,
      );

      // Close: distance legend + pure black background are back.
      await tapKey(
        tester,
        'overlay-close',
        after: const Duration(milliseconds: 220),
      );
      expect(legendText(tester), '距离着色 · 1.41 ~ 12.82 m');
      expect(
        tester.widget<Container>(key('capture-viewer')).color,
        const Color(0xFF000000),
      );
    },
    snapshotInterval: _noFeed,
    bridge: activeBridge,
  );

  testApp(
    'landscape: display overlay docks right, leaves the left map area visible; tapping the left map closes it',
    (tester, app) async {
      await seedViewer(tester, app);
      await tapKey(
        tester,
        'rail-display',
        after: const Duration(milliseconds: 300),
      );
      expect(key('overlay-panel'), findsOneWidget);
      final overlayRect = tester.getRect(key('overlay-panel'));
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(overlayRect.left, greaterThan(size.width * 0.4));
      expect(overlayRect.right, lessThanOrEqualTo(size.width));
      expect(overlayRect.top, greaterThanOrEqualTo(0));
      expect(overlayRect.bottom, lessThanOrEqualTo(size.height));
      expect(find.byType(BottomSheet), findsNothing);
      expect(key('bottom-dock'), findsNothing);

      await tester.tapAt(const Offset(60, 180));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(key('overlay-panel'), findsNothing);
      expect(key('bottom-dock'), findsOneWidget);
      expect(key('legend-card'), findsOneWidget);
    },
    size: kLandscape,
    snapshotInterval: _noFeed,
    bridge: activeBridge,
  );
}
