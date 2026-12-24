import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/capture_viewer/capture_scene_painter.dart';

import 'support/test_harness.dart';
import 'support/ui_helpers.dart';

const Duration _noFeed = Duration.zero;

const String _longError = '回放失败：录包在第 412 包处提前结束，请检查文件完整性后重新选择录包（.pcap 或 .zz）';

Future<void> _scrollSettings(WidgetTester tester) async {
  final scroll = key('viewer-settings-scroll');
  await tester.ensureVisible(scroll);
  await tester.pump();
  for (var i = 0; i < 3; i++) {
    await tester.drag(scroll, const Offset(0, -360));
    await tester.pump();
  }
  for (var i = 0; i < 3; i++) {
    await tester.drag(scroll, const Offset(0, 360));
    await tester.pump();
  }
  await tester.pump();
}

Future<void> _closeOverlay(WidgetTester tester) async {
  await tapKey(
    tester,
    'overlay-close',
    after: const Duration(milliseconds: 220),
  );
  expect(key('overlay-panel'), findsNothing);
}

void main() {
  setUp(() {
    captureScenePainterCreations = 0;
  });

  for (final size in <Size>[kPortrait, kLandscape]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testApp(
      'idle page + engine chooser + viewer display settings fit at $label',
      (tester, app) async {
        expect(key('idle-import-card'), findsOneWidget);
        expect(key('capture-viewer'), findsOneWidget);
        expect(key('bottom-dock'), findsOneWidget);
        expect(key('rail-fit'), findsOneWidget);
        expect(key('rail-display'), findsOneWidget);
        expectNoRemovedLabels();
        expectNoOldViewerKeys();

        await tapKey(
          tester,
          'engine-chip',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        expect(key('engine-option-liorf'), findsOneWidget);
        await _closeOverlay(tester);
        expect(key('idle-import-card'), findsOneWidget);

        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        expect(find.text('显示设置'), findsOneWidget);
        expect(key('viewer-point-width-slider'), findsOneWidget);
        await _scrollSettings(tester);
        await tester.ensureVisible(key('viewer-reset-defaults'));
        await tester.pump();
        expect(key('viewer-reset-defaults'), findsOneWidget);
        expect(key('viewer-info-source'), findsOneWidget);
        await _closeOverlay(tester);
        expect(key('idle-import-card'), findsOneWidget);
        expect(
          captureScenePainterCreations,
          1,
          reason: 'one painter across overlays/rebuilds',
        );
      },
      size: size,
      snapshotInterval: _noFeed,
    );

    testApp(
      'active page (viewer cloud + legend + summary) + both overlays fit at $label',
      (tester, app) async {
        await seedViewer(tester, app);
        expect(key('legend-card'), findsOneWidget);
        expect(key('session-strip'), findsOneWidget);
        expect(key('idle-import-card'), findsNothing);
        expect(key('dock-stop'), findsOneWidget);
        expect(key('dock-export'), findsOneWidget);
        expect(legendText(tester), '距离着色 · 1.41 ~ 12.82 m');

        await tapKey(
          tester,
          'engine-chip',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        expect(key('engine-option-fastlio2'), findsOneWidget);
        await _closeOverlay(tester);

        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        await _scrollSettings(tester);
        await tester.ensureVisible(key('viewer-info-render'));
        await tester.pump();
        expect(tester.widget<Text>(key('viewer-info-display')).data, '12');
        await _closeOverlay(tester);
        expect(key('bottom-dock'), findsOneWidget);
        expect(key('legend-card'), findsOneWidget);
      },
      size: size,
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );

    testApp(
      'long error banner + viewer legend fit at $label (plain banner, no diagnostics)',
      (tester, app) async {
        await seedViewer(tester, app);
        expect(key('error-banner'), findsOneWidget);
        expect(find.text(_longError), findsOneWidget);
        expect(key('bottom-dock'), findsOneWidget);
        expect(key('legend-card'), findsOneWidget);
        expect(find.text('诊断'), findsNothing);
        expect(find.text('运行诊断'), findsNothing);
        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        await _scrollSettings(tester);
        await _closeOverlay(tester);
        expect(key('error-banner'), findsOneWidget);
      },
      size: size,
      snapshotInterval: _noFeed,
      bridge: () => activeBridge(error: _longError),
    );

    testApp(
      '1.3x text scale: idle page + both overlays fit at $label',
      (tester, app) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(key('idle-import-card'), findsOneWidget);
        expect(key('bottom-dock'), findsOneWidget);
        await tapKey(
          tester,
          'engine-chip',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        await _closeOverlay(tester);
        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        await _scrollSettings(tester);
        await _closeOverlay(tester);
        expect(key('idle-import-card'), findsOneWidget);
      },
      size: size,
      snapshotInterval: _noFeed,
    );

    testApp(
      '1.3x text scale: active page (legend + strip) + both overlays fit at $label',
      (tester, app) async {
        await seedViewer(tester, app);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(key('legend-card'), findsOneWidget);
        expect(key('session-strip'), findsOneWidget);
        expect(key('bottom-dock'), findsOneWidget);
        expect(key('dock-stop'), findsOneWidget);
        await tapKey(
          tester,
          'engine-chip',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        await _closeOverlay(tester);
        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        await _scrollSettings(tester);
        await _closeOverlay(tester);
        expect(key('bottom-dock'), findsOneWidget);
        expect(key('legend-card'), findsOneWidget);
      },
      size: size,
      snapshotInterval: _noFeed,
      bridge: () => activeBridge(),
    );
  }
}
