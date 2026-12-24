import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/capture_viewer/capture_pcd_viewer.dart';
import 'package:pointtrail_flutter/capture_viewer/capture_scene_painter.dart';
import 'package:pointtrail_flutter/models/status.dart';

import 'support/fake_pcd_parser.dart';
import 'support/fake_point_trail_bridge.dart';
import 'support/test_harness.dart';
import 'support/ui_helpers.dart';

const Duration _noFeed = Duration.zero;

FakePointTrailBridge _bridgeRate(double rate) {
  final json = activePcapStatusJson(rate: rate);
  (json['prefs'] as Map<String, dynamic>)['replayRate'] = rate;
  return FakePointTrailBridge(
    bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
    status: TrailStatus.fromJson(json),
  );
}

void main() {
  setUp(() {
    captureScenePainterCreations = 0;
  });

  group('idle dock & imports', () {
    testApp(
      'idle dock: 导入录包 calls pickPcap; 导出 PCD disabled; 停止 hidden',
      (tester, app) async {
        expect(find.text('导入录包'), findsOneWidget);
        expect(key('dock-stop'), findsNothing);
        await tapKey(tester, 'dock-pick');
        expect(app.fake.countOf('pickPcap'), 1);
        expect(find.byType(SnackBar), findsNothing);

        await tapKey(tester, 'dock-export');
        await tester.pump(const Duration(milliseconds: 150));
        expect(app.fake.countOf('exportPcd'), 0);
        expect(find.byType(SnackBar), findsNothing);
        expect(app.controller.lastActionError, isNull);
      },
      snapshotInterval: _noFeed,
    );

    testApp(
      'import progress banner replaces the idle card and disables import until done',
      (tester, app) async {
        expect(key('import-banner'), findsOneWidget);
        expect(find.text('正在读取 · 12.3 / 68.3 MB'), findsOneWidget);
        expect(find.text('导入中'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(key('idle-import-card'), findsNothing);
        expect(find.text('—'), findsNWidgets(3));

        await tester.ensureVisible(key('dock-pick'));
        await tester.pump();
        await tester.tap(key('dock-pick'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 100));
        expect(app.fake.countOf('pickPcap'), 0);

        app.fake.setStatus(TrailStatus.fromJson(baseStatusJson()));
        await tester.pump(const Duration(milliseconds: 420));
        await tester.pump();
        expect(key('import-banner'), findsNothing);
        expect(key('idle-import-card'), findsOneWidget);
      },
      settle: false,
      snapshotInterval: _noFeed,
      bridge: () => FakePointTrailBridge(
        bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
        status: TrailStatus.fromJson(
          baseStatusJson()..['importProgress'] = '正在读取 · 12.3 / 68.3 MB',
        ),
      ),
    );

    testApp(
      'poll failure (no status.error) shows a plain error banner and clears on recovery',
      (tester, app) async {
        expect(app.controller.connectionError, '状态刷新失败：与原生服务断开');
        expect(key('error-banner'), findsOneWidget);
        expect(find.text('状态刷新失败：与原生服务断开'), findsOneWidget);
        expect(find.text('诊断'), findsNothing);
        expect(key('idle-import-card'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 420));
        await tester.pump();
        expect(key('error-banner'), findsNothing);
        expect(app.controller.connectionError, isNull);
      },
      snapshotInterval: _noFeed,
      bridge: () {
        final fake = FakePointTrailBridge(
          bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
        );
        fake.failNext('status', '状态刷新失败：与原生服务断开');
        return fake;
      },
    );

    testApp(
      'invalid suffix error from the bridge is shown as a SnackBar above the dock',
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
      snapshotInterval: _noFeed,
    );
  });

  group('active dock & SnackBars', () {
    testApp(
      'active dock: 更换录包 disabled; 导出 PCD / 停止 call the bridge, confirm via SnackBar above the dock, and the dock stays tappable',
      (tester, app) async {
        await seedViewer(tester, app);
        expect(find.text('更换录包'), findsOneWidget);
        expect(key('dock-stop'), findsOneWidget);
        expect(key('dock-export'), findsOneWidget);
        expect(key('legend-card'), findsOneWidget);
        expect(key('session-strip'), findsOneWidget);

        await tapKey(tester, 'dock-pick');
        expect(app.fake.countOf('pickPcap'), 0);
        expect(find.byType(SnackBar), findsNothing);

        await tapKey(tester, 'dock-export');
        await pumpSnackIn(tester);
        expect(find.text('已导出'), findsOneWidget);
        expect(app.fake.countOf('exportPcd'), 1);
        expect(snackClearanceAboveDock(tester, '已导出'), greaterThan(8));
        await pumpSnackBarOut(tester);

        await tapKey(tester, 'dock-stop');
        await pumpSnackIn(tester);
        expect(app.fake.countOf('stop'), 1);
        expect(find.text('已停止，点云可继续查看或导出'), findsOneWidget);
        expect(
          snackClearanceAboveDock(tester, '已停止，点云可继续查看或导出'),
          greaterThan(8),
        );
        await pumpSnackBarOut(tester);
      },
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );

    testApp(
      'export PCD failure surfaces the native message as a SnackBar',
      (tester, app) async {
        app.fake.failNext('exportPcd', '暂无可导出的点云或存储空间不足');
        await tapKey(tester, 'dock-export');
        await pumpSnackIn(tester);
        expect(find.text('暂无可导出的点云或存储空间不足'), findsOneWidget);
        expect(app.controller.lastActionError, '暂无可导出的点云或存储空间不足');
        await pumpSnackBarOut(tester);
      },
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );

    testApp(
      'after 停止: 停止 disappears, 更换录包 and 导出 PCD become available',
      (tester, app) async {
        await seedViewer(tester, app);
        app.fake.setStatus(stoppedWithPoints());
        await tester.pump(const Duration(milliseconds: 420));
        await tester.pump(const Duration(milliseconds: 100));

        expect(key('dock-stop'), findsNothing);
        expect(find.text('更换录包'), findsOneWidget);
        expect(key('dock-export'), findsOneWidget);
        expect(
          find.descendant(
            of: key('status-badge'),
            matching: find.text('分段已保存'),
          ),
          findsOneWidget,
        );
        expect(
          key('legend-card'),
          findsOneWidget,
          reason: 'viewer cloud stays visible',
        );

        await tapKey(tester, 'dock-export');
        await pumpSnackIn(tester);
        expect(app.fake.countOf('exportPcd'), 1);
        expect(find.text('已导出'), findsOneWidget);
        await pumpSnackBarOut(tester);

        await tapKey(tester, 'dock-pick');
        expect(app.fake.countOf('pickPcap'), 1);
      },
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );

    testApp(
      'SnackBar stays above the dock and the dock remains tappable in landscape',
      (tester, app) async {
        await seedViewer(tester, app);
        const message = '导出失败：存储空间不足，请清理空间后重试（这是一条较长的错误提示）';
        app.fake.failNext('exportPcd', message);
        await tapKey(tester, 'dock-export');
        await pumpSnackIn(tester);
        expect(find.text(message), findsOneWidget);
        expect(snackClearanceAboveDock(tester, message), greaterThan(8));
        final textRect = tester.getRect(find.text(message));
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(textRect.left, greaterThanOrEqualTo(0));
        expect(textRect.right, lessThanOrEqualTo(size.width));
        expect(textRect.top, greaterThanOrEqualTo(0));

        await tester.tap(key('dock-stop'));
        await tester.pump(const Duration(milliseconds: 160));
        expect(app.fake.countOf('stop'), 1);
        await pumpSnackBarOut(tester);
      },
      size: kLandscape,
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );
  });

  group('engine chooser', () {
    testApp(
      'idle: selecting Point-LIO confirms, closes the overlay and updates the header chip; re-tapping the current engine just closes',
      (tester, app) async {
        await tester.tap(key('engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(key('overlay-panel'), findsOneWidget);
        expect(key('overlay-title'), findsOneWidget);
        expect(find.text('当前'), findsOneWidget);
        expect(
          find.descendant(
            of: key('engine-option-fastlio2'),
            matching: find.byIcon(Icons.check_circle_rounded),
          ),
          findsOneWidget,
        );

        await tapKey(tester, 'engine-option-pointlio');
        await pumpSnackIn(tester);
        expect(app.fake.lastCall('selectEngine')?.args, 'pointlio');
        expect(app.controller.engineId, 'pointlio');
        expect(find.text('已切换引擎：Point-LIO'), findsOneWidget);
        expect(
          key('overlay-panel'),
          findsNothing,
          reason: 'closes after a successful switch',
        );
        expect(
          find.descendant(
            of: key('engine-chip'),
            matching: find.text('Point-LIO'),
          ),
          findsOneWidget,
        );
        await pumpSnackBarOut(tester);

        await tester.tap(key('engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('当前'), findsOneWidget);
        final callsBefore = app.fake.countOf('selectEngine');
        await tapKey(tester, 'engine-option-pointlio');
        expect(app.fake.countOf('selectEngine'), callsBefore);
        expect(key('overlay-panel'), findsNothing);
      },
      snapshotInterval: _noFeed,
      // Idle bridge: an active session refuses engine switching (tested below).
      bridge: () => FakePointTrailBridge(
        bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
      ),
    );

    testApp(
      'active session: choosing another engine shows the existing SnackBar, does not switch, keeps the chooser open',
      (tester, app) async {
        await tester.tap(key('engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(key('overlay-panel'), findsOneWidget);

        await tapKey(tester, 'engine-option-vtlio');
        await pumpSnackIn(tester);
        expect(find.text('请先停止当前会话再切换引擎'), findsOneWidget);
        expect(app.fake.countOf('selectEngine'), 0);
        expect(app.controller.engineId, 'fastlio2');
        expect(key('overlay-panel'), findsOneWidget);
        expect(find.text('当前'), findsOneWidget);
        await pumpSnackBarOut(tester);

        await tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 220),
        );
        expect(key('overlay-panel'), findsNothing);
        expect(key('bottom-dock'), findsOneWidget);
      },
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );

    testApp(
      'chooser closes via back, map tap, system back, and onNewMap (which also clears the viewer)',
      (tester, app) async {
        await seedViewer(tester, app);
        Future<void> open() async {
          await tester.tap(key('engine-chip'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(key('overlay-panel'), findsOneWidget);
        }

        await open();
        await tapKey(
          tester,
          'overlay-back',
          after: const Duration(milliseconds: 220),
        );
        expect(key('overlay-panel'), findsNothing);

        await open();
        await tester.tapAt(const Offset(30, 170));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(key('overlay-panel'), findsNothing);
        expect(app.viewer.hasData, isTrue, reason: 'plain tap dismiss only');

        await open();
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(key('overlay-panel'), findsNothing);

        await open();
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
  });

  group('speed control & rail', () {
    testApp(
      'drag previews the value, release commits via setReplayRate, prefs and label follow',
      (tester, app) async {
        final slider = key('dock-speed-slider');
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(key('dock-speed-value')).data, '0.25×');

        final gesture = await tester.startGesture(tester.getCenter(slider));
        await gesture.moveBy(const Offset(50, 0));
        await tester.pump(const Duration(milliseconds: 60));
        expect(
          app.fake.countOf('setReplayRate'),
          0,
          reason: 'preview only while dragging',
        );
        final preview = tester.widget<Text>(key('dock-speed-value')).data!;
        expect(preview, isNot('0.25×'));

        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        expect(app.fake.countOf('setReplayRate'), 1);
        final applied = app.fake.lastCall('setReplayRate')!.args! as double;
        expect(applied, inInclusiveRange(0.10, 10.00));
        expect(app.controller.prefs.replayRate, applied);
        expect(tester.widget<Text>(key('dock-speed-value')).data, preview);
      },
      snapshotInterval: _noFeed,
      bridge: () => activeBridge(),
    );

    testApp(
      'current speed follows the status/replay rate (1.50×)',
      (tester, app) async {
        await tester.pump(const Duration(milliseconds: 420));
        await tester.pump();
        expect(app.controller.replayRate, 1.5);
        expect(tester.widget<Text>(key('dock-speed-value')).data, '1.50×');
        expect(app.fake.countOf('setReplayRate'), 0);
      },
      snapshotInterval: _noFeed,
      bridge: () => _bridgeRate(1.5),
    );

    testApp(
      'failed rate change reverts the label and reports the native error',
      (tester, app) async {
        app.fake.failNext('setReplayRate', '无法保存回放速度');
        final slider = key('dock-speed-slider');
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        await tester.drag(slider, const Offset(70, 0));
        await tester.pump();
        await pumpSnackIn(tester);
        expect(find.text('无法保存回放速度'), findsOneWidget);
        expect(app.controller.prefs.replayRate, 0.25);
        expect(tester.widget<Text>(key('dock-speed-value')).data, '0.25×');
        await pumpSnackBarOut(tester);
      },
      snapshotInterval: _noFeed,
      bridge: () => activeBridge(),
    );

    testApp(
      '适配 resets the Capture camera + pivot (viewer.resetView, silent); no old fit/focus/resetCamera calls; no 复位',
      (tester, app) async {
        await seedViewer(tester, app);
        expect(find.text('复位'), findsNothing);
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
        await pumpSnackBarOut(tester);
        app.viewer.camera.update(
          rotationX: 33,
          rotationY: 210,
          translation: const Offset(7, -3),
          userScale: 2.0,
        );
        await tester.pump();

        await tapKey(tester, 'rail-fit');
        expect(app.viewer.rotationX, kViewerInitialRotationX);
        expect(app.viewer.rotationY, kViewerInitialRotationY);
        expect(app.viewer.rotationZ, 0);
        expect(app.viewer.translation, Offset.zero);
        expect(app.viewer.userScale, 1.0);
        expect(app.viewer.pivotViewer.length, 0);
        expect(app.viewer.hasData, isTrue);
        expect(find.byType(SnackBar), findsNothing, reason: '适配 is silent');
        expect(app.fake.countOf('fit'), 0);
        expect(app.fake.countOf('focusMainCloud'), 0);
        expect(app.fake.countOf('resetCamera'), 0);
        expectNoRemovedLabels();
        expectNoOldViewerKeys();
      },
      snapshotInterval: _noFeed,
      bridge: activeBridge,
    );
  });

  group('live snapshot feeder', () {
    testApp(
      'snapshot failure is silent and retried on the next tick',
      (tester, app) async {
        app.fake.failNext('snapshotPcd', 'snapshot write failed');
        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), 1);
        expect(app.parser.calls, isEmpty);
        expect(app.viewer.hasData, isFalse);
        expect(find.byType(SnackBar), findsNothing);
        expect(app.controller.lastActionError, isNull);
        expect(app.controller.connectionError, isNull);

        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), 2);
        expect(app.parser.calls, hasLength(1));
        expect(app.viewer.hasData, isTrue);
        expect(key('legend-card'), findsOneWidget);
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: activeBridge,
    );

    testApp(
      'parse failure keeps the viewer empty silently and is retried on the next tick',
      (tester, app) async {
        app.parser.failNext = true;
        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), 1);
        expect(app.parser.calls, hasLength(1));
        expect(app.viewer.hasData, isFalse);
        expect(app.viewer.lastError, contains('PCD 加载失败'));
        expect(find.byType(SnackBar), findsNothing);
        expect(app.controller.lastActionError, isNull);

        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), 2);
        expect(app.parser.calls, hasLength(2));
        expect(app.viewer.hasData, isTrue);
        expect(key('legend-card'), findsOneWidget);
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: activeBridge,
    );

    testApp(
      'cacheDir empty → snapshot path falls back to Directory.systemTemp; snapshot stays silent',
      (tester, app) async {
        await pumpTick(tester);
        final path =
            (app.fake.lastCall('snapshotPcd')!.args!
                    as Map<String, dynamic>)['path']
                as String;
        expect(path, endsWith('/pointtrail_viewer_snapshot.pcd'));
        expect(path, startsWith(Directory.systemTemp.path));
        expect(app.viewer.hasData, isTrue);
        expect(find.byType(SnackBar), findsNothing);
        expect(app.controller.lastActionError, isNull);
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: () => activeBridge(cacheDir: ''),
    );

    testApp(
      'stale snapshot result is discarded after onNewMap; the next tick loads a fresh cloud',
      (tester, app) async {
        final gate = Completer<void>();
        var gated = false;
        app.fake.beforeReturn = (method, args) async {
          if (method == 'snapshotPcd' && !gated) {
            gated = true;
            await gate.future;
          }
        };

        // Tick 1: snapshotPcd is gated in flight (no parse yet).
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(app.fake.countOf('snapshotPcd'), 1);
        expect(app.parser.calls, isEmpty);

        // New map arrives while the snapshot is in flight.
        app.fake.emitNewMap();
        await tester.pump();
        expect(app.viewer.hasData, isFalse);

        // Stale snapshot completes → must NOT be parsed/loaded.
        gate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        await tester.pump();
        expect(app.parser.calls, isEmpty, reason: 'stale result discarded');
        expect(app.viewer.hasData, isFalse);

        // Tick 2 takes a fresh snapshot and loads it.
        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), 2);
        expect(app.parser.calls, hasLength(1));
        expect(app.viewer.hasData, isTrue);
        expect(key('legend-card'), findsOneWidget);
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: activeBridge,
    );

    testApp(
      'idle / no points clears the viewer and stops snapshotting; active → idle → active starts a fresh cloud',
      (tester, app) async {
        await pumpTick(tester);
        expect(app.viewer.hasData, isTrue);
        final count1 = app.fake.countOf('snapshotPcd');
        expect(count1, 1);

        // Replay stops and points disappear (import reset / engine reset).
        app.fake.setStatus(TrailStatus.fromJson(baseStatusJson()));
        await tester.pump(const Duration(milliseconds: 400));
        await pumpTick(tester);
        expect(app.viewer.hasData, isFalse);
        expect(key('legend-card'), findsNothing);
        expect(key('idle-import-card'), findsOneWidget);
        final countIdle = app.fake.countOf('snapshotPcd');

        await pumpTick(tester);
        await pumpTick(tester);
        expect(
          app.fake.countOf('snapshotPcd'),
          countIdle,
          reason: 'no snapshots while idle',
        );

        // New replay session: active + points again → snapshots resume and the
        // viewer shows the new cloud.
        app.parser.points = FakePcdParser.defaultCloud();
        app.fake.setStatus(TrailStatus.fromJson(activePcapStatusJson()));
        await tester.pump(const Duration(milliseconds: 400));
        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), greaterThan(countIdle));
        expect(app.viewer.hasData, isTrue);
        expect(key('legend-card'), findsOneWidget);
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: activeBridge,
    );

    testApp(
      'changing the engine while idle drops the old viewer cloud; the next tick reloads a fresh snapshot',
      (tester, app) async {
        await pumpTick(tester);
        expect(app.viewer.hasData, isTrue);
        final before = app.fake.countOf('snapshotPcd');

        await tester.tap(key('engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tapKey(tester, 'engine-option-pointlio');
        expect(app.controller.engineId, 'pointlio');
        expect(app.fake.countOf('selectEngine'), 1);
        await tester.pump();
        expect(
          app.viewer.hasData,
          isFalse,
          reason: 'engine switch clears the cloud',
        );
        expect(key('legend-card'), findsNothing);
        await pumpSnackBarOut(tester);

        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), before + 1);
        expect(app.viewer.hasData, isTrue);
        expect(key('legend-card'), findsOneWidget);
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: () => FakePointTrailBridge(
        bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
        status: stoppedWithPoints(),
      ),
    );

    testApp(
      'snapshots continue while the display-settings overlay is open and the data overview updates',
      (tester, app) async {
        await pumpTick(tester);
        expect(app.viewer.hasData, isTrue);
        final before = app.fake.countOf('snapshotPcd');

        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(key('overlay-panel'), findsOneWidget);
        app.parser.points = FakePcdParser.largeCloud(count: 30000);
        app.parser.sourceCountOverride = 30000;
        // tapKey pumps fake time; a tick may already have fired while opening.
        final beforeTick = app.fake.countOf('snapshotPcd');
        expect(beforeTick, greaterThanOrEqualTo(before));
        await pumpTick(tester);
        expect(app.fake.countOf('snapshotPcd'), beforeTick + 1);
        expect(
          key('overlay-panel'),
          findsOneWidget,
          reason: 'overlay stays open',
        );
        await tester.ensureVisible(key('viewer-info-display'));
        await tester.pump();
        expect(tester.widget<Text>(key('viewer-info-source')).data, '30,000');
        // Default 2.5万 budget → stride ceil(30000/25000)=2 → 15000 sampled.
        expect(tester.widget<Text>(key('viewer-info-display')).data, '15,000');
        expect(tester.widget<Text>(key('viewer-info-render')).data, '15,000');
      },
      snapshotInterval: const Duration(milliseconds: 500),
      bridge: activeBridge,
    );
  });

  group('bootstrap, autoPcap & lifecycle', () {
    testApp(
      'bootstrap failure shows the retry card and retry recovers to the idle import card',
      (tester, app) async {
        expect(find.text('无法连接点迹服务'), findsOneWidget);
        expect(find.text('原生服务初始化失败'), findsOneWidget);
        expect(key('idle-import-card'), findsNothing);

        await tester.tap(key('bootstrap-retry'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();
        expect(find.text('无法连接点迹服务'), findsNothing);
        expect(key('idle-import-card'), findsOneWidget);
        expect(key('capture-viewer'), findsOneWidget);
        expect(app.controller.bootstrapped, isTrue);
      },
      settle: false,
      snapshotInterval: _noFeed,
      bridge: () {
        final fake = FakePointTrailBridge(
          bootstrap: defaultBootstrap(cacheDir: '/fake/cache'),
        );
        fake.failNext('bootstrap', '原生服务初始化失败');
        return fake;
      },
    );

    testApp(
      'autoPcap (.zz) runs engine → rate → importPcapPath after bootstrap',
      (tester, app) async {
        await tester.pump(const Duration(milliseconds: 120));
        final names = app.fake.methodNames;
        final engineIndex = names.indexOf('selectEngine');
        final rateIndex = names.indexOf('setReplayRate');
        final importIndex = names.indexOf('importPcapPath');
        expect(engineIndex, greaterThanOrEqualTo(0));
        expect(rateIndex, greaterThan(engineIndex));
        expect(importIndex, greaterThan(rateIndex));
        expect(app.fake.lastCall('selectEngine')?.args, 'vtlio');
        expect(app.fake.lastCall('setReplayRate')?.args, 1.5);
        expect(app.fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/sdcard/auto.zz',
        });
        expect(app.controller.engineId, 'vtlio');
        expect(app.controller.prefs.replayRate, 1.5);
        expect(find.byType(SnackBar), findsNothing);
      },
      snapshotInterval: _noFeed,
      bridge: () => FakePointTrailBridge(
        bootstrap: defaultBootstrap(
          cacheDir: '/fake/cache',
          autoPcap: '/sdcard/auto.zz',
          autoEngine: 'vtlio',
          autoRate: 1.5,
        ),
      ),
    );

    testApp(
      'autoPcap (.pcap) import failure is reported through the normal SnackBar path',
      (tester, app) async {
        await tester.pump(const Duration(milliseconds: 100));
        await pumpSnackIn(tester);
        expect(find.text('PCAP 回放失败：录包无法读取'), findsOneWidget);
        expect(app.controller.lastActionError, 'PCAP 回放失败：录包无法读取');
        expect(app.fake.countOf('importPcapPath'), 1);
        expect(app.fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/sdcard/broken.pcap',
        });
        await pumpSnackBarOut(tester);
      },
      snapshotInterval: _noFeed,
      bridge: () {
        final fake = FakePointTrailBridge(
          bootstrap: defaultBootstrap(
            cacheDir: '/fake/cache',
            autoPcap: '/sdcard/broken.pcap',
          ),
        );
        fake.failNext('importPcapPath', 'PCAP 回放失败：录包无法读取');
        return fake;
      },
    );

    testApp(
      'polling stops while paused and resumes on resumed',
      (tester, app) async {
        final initial = app.fake.countOf('status');
        expect(initial, greaterThanOrEqualTo(1));

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 800));
        final afterPause = app.fake.countOf('status');
        await tester.pump(const Duration(milliseconds: 800));
        expect(app.fake.countOf('status'), afterPause);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(app.fake.countOf('status'), greaterThan(afterPause));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      },
      snapshotInterval: _noFeed,
      bridge: () => activeBridge(),
    );
  });

  testApp(
    'viewer memory regression on the full page: one painter across many polls, snapshots and overlay/selection toggles',
    (tester, app) async {
      expect(captureScenePainterCreations, 1);
      final initialViewerListeners = app.viewer.debugListenerCount;
      // Polling (metrics), snapshot loads, opening/closing both overlays and
      // toggling settings must not create new painters or accumulate listeners.
      await pumpTick(tester);
      await pumpTick(tester);
      expect(app.viewer.hasData, isTrue);
      expect(captureScenePainterCreations, 1);

      for (var i = 0; i < 6; i++) {
        await tapKey(
          tester,
          'rail-display',
          after: const Duration(milliseconds: 300),
        );
        await tapKey(tester, 'viewer-selection-toggle');
        await tapKey(tester, 'viewer-selection-toggle');
        await tapKey(tester, 'viewer-reset-defaults');
        await tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 220),
        );
        await tapKey(tester, 'rail-fit');
        await pumpTick(tester);
        expect(app.viewer.hasData, isTrue);
      }
      expect(
        captureScenePainterCreations,
        1,
        reason: 'a composer per rebuild would explode here',
      );
      expect(app.viewer.debugListenerCount, initialViewerListeners);
      final painter =
          tester.widget<CustomPaint>(key('capture-scene')).painter!
              as CaptureScenePainter;
      expect(painter.paintCount, greaterThan(0));
      expect(painter.lastVertexCount, greaterThan(0));
    },
    snapshotInterval: const Duration(milliseconds: 500),
    bridge: activeBridge,
  );
}
