import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/capture_viewer/capture_scene_painter.dart';
import 'package:pointtrail_flutter/capture_viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/services/point_trail_bridge.dart';

import 'support/fake_point_trail_bridge.dart';
import 'support/test_harness.dart';
import 'support/ui_helpers.dart';

void main() {
  testApp(
    'idle core page: slim HUD, PCAP/ZZ import card, dock, two-button rail, Capture viewer canvas',
    (tester, app) async {
      // Brand + compact status badge + engine chip (top-right on phones).
      expect(find.text('PointTrail'), findsOneWidget);
      expect(key('status-badge'), findsOneWidget);
      expect(
        find.descendant(
          of: key('status-badge'),
          matching: find.text('FAST-LIO2'),
        ),
        findsOneWidget,
      );
      expect(key('engine-chip'), findsOneWidget);
      final chipCenter = tester.getCenter(key('engine-chip'));
      expect(
        chipCenter.dx,
        greaterThan(360 / 2),
        reason: 'engine selector sits top-right',
      );
      expect(chipCenter.dy, lessThan(110));
      expect(find.text('SLAM 引擎'), findsOneWidget);

      expect(find.text('注册点数'), findsOneWidget);
      expect(find.text('有效匹配'), findsOneWidget);
      expect(find.text('单帧耗时'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(3));

      // Idle import card (no illustration / demo / radar / projects).
      expect(key('idle-import-card'), findsOneWidget);
      expect(find.text('选择录包开始建图'), findsOneWidget);
      expect(find.text('支持 .pcap 与 .zz 后缀 · Mid‑360 点云 + IMU'), findsOneWidget);
      expect(find.text('选择 PCAP / ZZ 文件'), findsOneWidget);
      expect(find.text('可在右上角切换 SLAM 引擎'), findsOneWidget);
      expect(key('hero-art-caption'), findsNothing);

      // Background is the embedded Capture PCD viewer (one owned painter), not
      // an AndroidView / native map / stub fake map.
      expect(key('capture-viewer'), findsOneWidget);
      expect(key('capture-viewer-canvas'), findsOneWidget);
      expect(key('capture-scene'), findsOneWidget);
      expect(find.byType(AndroidView), findsNothing);
      expect(key('fake-map'), findsNothing);
      expect(captureScenePainterCreations, 1);
      expect(app.viewer.hasData, isFalse, reason: 'no snapshot yet while idle');
      expect(key('legend-card'), findsNothing);

      // Bottom dock: speed + import + disabled export; no stop while idle.
      expect(key('bottom-dock'), findsOneWidget);
      expect(tester.widget<Text>(key('dock-speed-value')).data, '0.25×');
      expect(key('dock-pick'), findsOneWidget);
      expect(find.text('导入录包'), findsOneWidget);
      expect(key('dock-stop'), findsNothing);
      expect(key('dock-export'), findsOneWidget);
      expect(find.text('导出 PCD'), findsOneWidget);

      // Slim rail: only 适配 + 显示.
      expect(key('rail-fit'), findsOneWidget);
      expect(key('rail-display'), findsOneWidget);
      expect(find.text('适配'), findsOneWidget);
      expect(find.text('显示'), findsOneWidget);
      expectNoRemovedLabels();
      expectNoOldViewerKeys();
    },
  );

  testApp('primary 「选择 PCAP / ZZ 文件」 calls pickPcap; cancel is silent', (
    tester,
    app,
  ) async {
    await tester.tap(key('idle-pick'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(app.fake.countOf('pickPcap'), 1);
    expect(app.controller.lastActionError, isNull);
    expect(find.byType(SnackBar), findsNothing);

    app.fake.pickPcapOutcome = ActionOutcome.cancelled;
    await tester.tap(key('idle-pick'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.fake.countOf('pickPcap'), 2);
    expect(find.byType(SnackBar), findsNothing);
  });

  testApp(
    'invalid-suffix error from the picker is shown as a SnackBar above the dock',
    (tester, app) async {
      const message = '仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）';
      app.fake.failNext('pickPcap', message);
      await tester.tap(key('idle-pick'));
      await pumpSnackIn(tester);
      expect(find.text(message), findsOneWidget);
      expect(app.controller.lastActionError, message);
      expect(snackClearanceAboveDock(tester, message), greaterThan(8));
      await pumpSnackBarOut(tester);
    },
  );

  testApp(
    'engine chip opens the compact chooser with all four engines; X closes it',
    (tester, app) async {
      await tester.tap(key('engine-chip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(key('overlay-panel'), findsOneWidget);
      expect(tester.widget<Text>(key('overlay-title')).data, 'SLAM 引擎');
      for (final id in <String>['fastlio2', 'pointlio', 'vtlio', 'liorf']) {
        expect(key('engine-option-$id'), findsOneWidget, reason: id);
      }
      expect(find.text('LIO-SAM / LIO-RAF'), findsOneWidget);
      expect(find.text('当前'), findsOneWidget);
      expect(key('bottom-dock'), findsNothing);
      expect(key('idle-import-card'), findsNothing);

      await tapKey(
        tester,
        'overlay-close',
        after: const Duration(milliseconds: 120),
      );
      expect(key('overlay-panel'), findsNothing);
      expect(key('idle-import-card'), findsOneWidget);
      expect(key('bottom-dock'), findsOneWidget);
    },
  );

  testApp('显示 opens the Capture viewer display settings; back dismisses it', (
    tester,
    app,
  ) async {
    await tapKey(
      tester,
      'rail-display',
      after: const Duration(milliseconds: 300),
    );
    expect(key('overlay-panel'), findsOneWidget);
    expect(tester.widget<Text>(key('overlay-title')).data, '显示设置');
    // New viewer controls (not the old 27-key native visual page).
    expect(find.text('点云显示'), findsOneWidget);
    expect(key('viewer-point-width-slider'), findsOneWidget);
    expect(key('viewer-color-distance'), findsOneWidget);
    expect(key('viewer-bg-black'), findsOneWidget);
    expect(key('viewer-toggle-axes'), findsOneWidget);
    expect(key('viewer-selection-toggle'), findsOneWidget);
    expectNoOldViewerKeys();
    // The old native page was taller/different; scroll to the data overview.
    await tester.dragUntilVisible(
      key('viewer-info-source'),
      key('viewer-settings-scroll'),
      const Offset(0, -240),
    );
    await tester.pump();
    expect(find.text('数据概览'), findsOneWidget);

    await tapKey(
      tester,
      'overlay-back',
      after: const Duration(milliseconds: 120),
    );
    expect(key('overlay-panel'), findsNothing);
    expect(key('idle-import-card'), findsOneWidget);
  });

  testApp(
    'active replay: feeder snapshots the algorithm cloud every 2 s, viewer shows it, final snapshot after stop',
    (tester, app) async {
      expect(
        app.viewer.hasData,
        isFalse,
        reason: 'first snapshot is due at 2 s',
      );
      expect(app.fake.countOf('snapshotPcd'), 0);

      // Regular live refresh tick.
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();

      expect(app.fake.countOf('snapshotPcd'), 1);
      expect(app.fake.lastCall('snapshotPcd')!.args, <String, dynamic>{
        'path': '/fake/cache/pointtrail_viewer_snapshot.pcd',
      });
      expect(app.parser.calls, hasLength(1));
      expect(
        app.parser.calls.single.path,
        '/fake/cache/pointtrail_viewer_snapshot.pcd',
      );
      expect(app.parser.calls.single.maxPoints, kViewerDefaultDisplayBudget);
      expect(app.parser.calls.single.pointWidth, 1.2);

      // Snapshot is silent: no busy/error/SnackBar side effects.
      expect(app.controller.lastActionError, isNull);
      expect(find.byType(SnackBar), findsNothing);
      expect(app.fake.countOf('exportPcd'), 0);
      expect(app.fake.countOf('savePcd'), 0);

      // Viewer now has the Capture cloud: HUD legend + near/far labels, summary
      // strip, metrics from native status.
      expect(app.viewer.hasData, isTrue);
      expect(app.viewer.displayPointCount, 12);
      expect(key('legend-card'), findsOneWidget);
      expect(legendText(tester), '距离着色 · 1.41 ~ 12.82 m');
      expect(find.text('近 1.41 m'), findsOneWidget);
      expect(find.text('远 12.82 m'), findsOneWidget);
      expect(legendGradientColors(tester), <Color>[
        for (final c in kDistanceLegendColors) Color(c),
      ]);
      expect(key('session-strip'), findsOneWidget);
      expect(find.text('PCAP 0.25× · 回放中 · 3.2 s · 412 包'), findsOneWidget);
      expect(find.text('1,541,504'), findsOneWidget);
      expect(find.text('18.2 ms'), findsOneWidget);
      expect(key('idle-import-card'), findsNothing);
      final painter = tester.widget<CustomPaint>(key('capture-scene')).painter;
      expect(painter, isNotNull);

      // Second tick → second snapshot at the same path, cloud reloaded.
      await tester.pump(const Duration(milliseconds: 2000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(app.fake.countOf('snapshotPcd'), 2);
      expect(app.parser.calls.length, 2);
      expect(app.parser.paths.toSet(), <String>{
        '/fake/cache/pointtrail_viewer_snapshot.pcd',
      });

      // Replay ends (active → inactive with points): exactly ONE final snapshot,
      // then the feeder goes quiet.
      app.fake.setStatus(stoppedWithPoints());
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 1700));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      final afterFinal = app.fake.countOf('snapshotPcd');
      expect(
        afterFinal,
        3,
        reason: 'one final snapshot after the session ended',
      );
      expect(key('dock-stop'), findsNothing);
      expect(find.text('更换录包'), findsOneWidget);
      expect(
        key('legend-card'),
        findsOneWidget,
        reason: 'final cloud stays visible',
      );
      expect(app.viewer.hasData, isTrue);

      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump(const Duration(milliseconds: 2100));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(
        app.fake.countOf('snapshotPcd'),
        afterFinal,
        reason: 'no snapshots after the final one',
      );
    },
    bridge: activeBridge,
  );

  testApp(
    'idle → points present: a one-off snapshot is taken when the viewer is empty (e.g. app opened on saved points)',
    (tester, app) async {
      await pumpTick(tester, interval: const Duration(milliseconds: 520));
      expect(app.fake.countOf('snapshotPcd'), 1);
      expect(app.viewer.hasData, isTrue);
      expect(key('legend-card'), findsOneWidget);
      await pumpTick(tester, interval: const Duration(milliseconds: 520));
      await pumpTick(tester, interval: const Duration(milliseconds: 520));
      expect(
        app.fake.countOf('snapshotPcd'),
        1,
        reason: 'one-off: no repeat while inactive & loaded',
      );
    },
    bridge: () => FakePointTrailBridge(
      bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
      status: stoppedWithPoints(),
    ),
    snapshotInterval: const Duration(milliseconds: 500),
  );

  testApp(
    'snapshot cadence defaults to 2000 ms (kViewerSnapshotInterval)',
    (tester, app) async {
      expect(kViewerSnapshotInterval, const Duration(milliseconds: 2000));
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump();
      expect(app.fake.countOf('snapshotPcd'), 0, reason: 'not due before 2 s');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump();
      expect(app.fake.countOf('snapshotPcd'), 1, reason: 'due at 2 s');
    },
    bridge: activeBridge,
  );
}
