import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/models/bootstrap.dart';
import 'package:pointtrail_flutter/models/discover.dart';
import 'package:pointtrail_flutter/models/engine.dart';
import 'package:pointtrail_flutter/models/prefs.dart';
import 'package:pointtrail_flutter/models/segment.dart';
import 'package:pointtrail_flutter/models/status.dart';
import 'package:pointtrail_flutter/models/visual_settings.dart';
import 'package:pointtrail_flutter/services/point_trail_bridge.dart';
import 'package:pointtrail_flutter/state/trail_controller.dart';

import 'support/fake_point_trail_bridge.dart';

/// Short real-time wait used instead of fake_async for timer-based controller
/// tests (intervals are milliseconds, so the suite stays fast).
Future<void> _tick([int ms = 20]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

TrailController _controller(
  FakePointTrailBridge fake, {
  Duration interval = const Duration(seconds: 30),
}) {
  final controller = TrailController(fake, pollInterval: interval);
  addTearDown(() {
    controller.dispose();
    fake.dispose();
  });
  return controller;
}

/// Subscribes to the SnackBar message stream for the duration of the test.
List<String> _listenMessages(TrailController controller) {
  final messages = <String>[];
  final sub = controller.messages.listen(messages.add);
  addTearDown(sub.cancel);
  return messages;
}

Future<void> _boot(TrailController controller) async {
  await controller.bootstrap();
  await _tick();
}

TrailStatus _activeStatus({String sourceName = 'recording.zz'}) =>
    TrailStatus.fromJson(activePcapStatusJson(sourceName: sourceName));

void main() {
  group('bootstrap', () {
    test('loads engines, visual, prefs, app and the first status', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      await _boot(c);

      expect(c.bootstrapped, isTrue);
      expect(c.bootstrapping, isFalse);
      expect(c.bootstrapError, isNull);
      expect(c.isReady, isTrue);
      expect(c.engines, hasLength(4));
      expect(c.engineId, 'fastlio2');
      expect(c.engineName, 'FAST-LIO2');
      expect(c.selectedEngine?.matchLabel, '有效匹配');
      expect(c.matchLabel, '有效匹配');
      expect(c.visual, VisualSettings.defaults);
      expect(c.prefs.replayRate, 0.25);
      expect(c.prefs.lidar, '192.168.1.100');
      expect(c.app.version, '0.14.0');
      expect(c.status?.engineName, 'FAST-LIO2');
      expect(c.lastActionError, isNull);
      expect(c.connectionError, isNull);
      expect(fake.countOf('bootstrap'), 1);
      expect(fake.countOf('status'), greaterThanOrEqualTo(1));
      expect(c.autoRun, isNull);
    });

    test(
      'exposes the app cache directory for embedded viewer snapshots',
      () async {
        final fake = FakePointTrailBridge(
          bootstrap: defaultBootstrap(
            cacheDir: '/data/user/0/com.pointrail.flutter/cache',
            filesDir: '/data/user/0/com.pointrail.flutter/files',
          ),
        );
        final c = _controller(fake);
        await _boot(c);
        expect(c.cacheDir, '/data/user/0/com.pointrail.flutter/cache');
        expect(c.app.version, '0.14.0');
        expect(c.cacheDir, endsWith('/cache'));
      },
    );

    test(
      'failure is captured as a Chinese bootstrapError and can be retried',
      () async {
        final fake = FakePointTrailBridge();
        fake.failNext('bootstrap', '原生服务初始化失败');
        final c = _controller(fake);
        await c.bootstrap();

        expect(c.bootstrapped, isFalse);
        expect(c.bootstrapping, isFalse);
        expect(c.bootstrapError, '原生服务初始化失败');
        expect(c.status, isNull);

        await c.bootstrap();
        await _tick();
        expect(c.bootstrapped, isTrue);
        expect(c.bootstrapError, isNull);
        expect(c.status, isNotNull);
      },
    );

    test(
      'engine name and match label fall back when engines are not advertised',
      () async {
        final fake = FakePointTrailBridge(
          bootstrap: const BootstrapData(
            engines: <EngineInfo>[],
            engineId: '',
            visual: VisualSettings.defaults,
            prefs: Prefs(),
            app: AppInfo(),
          ),
        );
        final c = _controller(fake);
        await _boot(c);
        expect(c.engines, isEmpty);
        // bootstrap had no engineId, so the first status poll supplies it.
        expect(c.engineId, 'fastlio2');
        expect(c.engineName, 'FAST-LIO2'); // from status.engineName
        expect(c.matchLabel, '有效匹配');
      },
    );
  });

  group('status polling', () {
    test('polls periodically, can be stopped and restarted', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake, interval: const Duration(milliseconds: 25));
      await _boot(c);
      final afterBoot = fake.countOf('status');
      await _tick(90);
      final whileRunning = fake.countOf('status');
      expect(whileRunning, greaterThan(afterBoot));

      c.stopPolling();
      await _tick(15); // let an in-flight poll (if any) settle
      final afterStop = fake.countOf('status');
      await _tick(90);
      expect(fake.countOf('status'), afterStop);

      c.startPolling();
      await _tick(60);
      expect(fake.countOf('status'), greaterThan(afterStop));
    });

    test('startPolling before bootstrap is a no-op', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake, interval: const Duration(milliseconds: 20));
      c.startPolling();
      await _tick(70);
      expect(fake.countOf('status'), 0);
    });

    test('identical snapshots do not notify listeners', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake, interval: const Duration(milliseconds: 25));
      await _boot(c);
      var notifications = 0;
      c.addListener(() => notifications++);
      await _tick(110);
      expect(fake.countOf('status'), greaterThan(2));
      expect(notifications, 0);
    });

    test('a changed snapshot notifies listeners', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake, interval: const Duration(milliseconds: 25));
      await _boot(c);
      var notifications = 0;
      c.addListener(() => notifications++);
      fake.setStatus(_activeStatus());
      await _tick(80);
      expect(notifications, greaterThanOrEqualTo(1));
      expect(c.status?.active, isTrue);
    });

    test('overlapping polls are skipped while one is in flight', () async {
      final fake = FakePointTrailBridge();
      final gate = Completer<void>();
      fake.beforeReturn = (method, args) async {
        if (method == 'status' && !gate.isCompleted) await gate.future;
      };
      final c = _controller(fake);

      final first = c.refreshStatus();
      await _tick(5);
      await c
          .refreshStatus(); // must return immediately and not call the bridge
      expect(fake.countOf('status'), 1);
      gate.complete();
      await first;
      await _tick(5);
      expect(c.status, isNotNull);
      expect(fake.countOf('status'), 1);

      await c.refreshStatus();
      expect(fake.countOf('status'), 2);
    });

    test(
      'poll failures set connectionError, never emit messages, and clear on recovery',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        fake.failNext('status', '状态刷新失败：与原生服务断开');
        await c.refreshStatus();
        expect(c.connectionError, '状态刷新失败：与原生服务断开');
        expect(c.status, isNull);
        expect(messages, isEmpty);

        await c.refreshStatus();
        await _tick(5);
        expect(c.connectionError, isNull);
        expect(c.status, isNotNull);
        expect(messages, isEmpty);
      },
    );
  });

  group('engine selection', () {
    test('selects while idle, persists the new id and confirms', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      final ok = await c.selectEngine('vtlio');
      await _tick();
      expect(ok, isTrue);
      expect(fake.lastCall('selectEngine')?.args, 'vtlio');
      expect(c.engineId, 'vtlio');
      expect(c.engineName, 'VT-LIO');
      expect(c.status?.engineId, 'vtlio');
      expect(messages, contains('已切换引擎：VT-LIO'));
    });

    test(
      'refuses while a session is active and emits the contract SnackBar',
      () async {
        final fake = FakePointTrailBridge(status: _activeStatus());
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        final ok = await c.selectEngine('vtlio');
        await _tick(5);
        expect(ok, isFalse);
        expect(fake.countOf('selectEngine'), 0);
        expect(c.lastActionError, '请先停止当前会话再切换引擎');
        expect(messages, <String>['请先停止当前会话再切换引擎']);
        expect(c.engineId, 'fastlio2');
      },
    );

    test('silent mode suppresses the active-session SnackBar', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      expect(await c.selectEngine('vtlio', silent: true), isFalse);
      await _tick(5);
      expect(c.lastActionError, '请先停止当前会话再切换引擎');
      expect(messages, isEmpty);
    });

    test('bridge failure keeps the old engine and emits the error', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('selectEngine', '引擎不可用或当前会话尚未停止');

      final ok = await c.selectEngine('vtlio');
      await _tick(5);
      expect(ok, isFalse);
      expect(c.engineId, 'fastlio2');
      expect(c.lastActionError, '引擎不可用或当前会话尚未停止');
      expect(messages, <String>['引擎不可用或当前会话尚未停止']);
    });
  });

  group('session start/stop', () {
    test('startDemo calls the bridge and confirms', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      expect(await c.startDemo(), isTrue);
      await _tick();
      expect(fake.countOf('startDemo'), 1);
      expect(messages, contains('已开始合成演示'));
      expect(c.lastActionError, isNull);
    });

    test('startDemo is rejected while active, importing or busy', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      expect(await c.startDemo(), isFalse);
      await _tick(5);
      expect(fake.countOf('startDemo'), 0);
      expect(messages.last, '请先停止当前会话再开始合成演示');

      final importJson = baseStatusJson()
        ..['importProgress'] = '正在读取 · 1.0 / 2.0 MB';
      fake.setStatus(TrailStatus.fromJson(importJson));
      await c.refreshStatus();
      expect(await c.startDemo(), isFalse);
      await _tick(5);
      expect(messages.last, '正在导入录包，请稍候');
      expect(fake.countOf('startDemo'), 0);
    });

    test('startDemo failure is reported with the native message', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('startDemo', '合成演示启动失败');
      expect(await c.startDemo(), isFalse);
      await _tick(5);
      expect(c.lastActionError, '合成演示启动失败');
      expect(messages, <String>['合成演示启动失败']);
    });

    test('startDemo marks the controller busy while in flight', () async {
      final fake = FakePointTrailBridge();
      final gate = Completer<void>();
      fake.beforeReturn = (method, args) async {
        if (method == 'startDemo') await gate.future;
      };
      final c = _controller(fake);
      await _boot(c);

      final pending = c.startDemo();
      await _tick(5);
      expect(c.isBusy, isTrue);
      gate.complete();
      expect(await pending, isTrue);
      await _tick(5);
      expect(c.isBusy, isFalse);
    });

    test('pickPcap success, cancel and guard', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.pickPcap(), isTrue);
      await _tick(5);
      expect(fake.countOf('pickPcap'), 1);
      expect(c.lastActionError, isNull);
      expect(messages, isEmpty);

      fake.pickPcapOutcome = ActionOutcome.cancelled;
      expect(await c.pickPcap(), isFalse);
      await _tick(5);
      expect(c.lastActionError, isNull);
      expect(
        messages,
        isEmpty,
        reason: 'cancelling the picker is not an error',
      );

      fake.failNext('pickPcap', '手机没有可用的文件选择器');
      expect(await c.pickPcap(), isFalse);
      await _tick(5);
      expect(messages, <String>['手机没有可用的文件选择器']);
    });

    test('pickPcap is rejected while active', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      expect(await c.pickPcap(), isFalse);
      await _tick(5);
      expect(fake.countOf('pickPcap'), 0);
      expect(messages.last, '请先停止当前会话再导入录包');
    });

    test(
      'importPcapPath validates the path and passes name when given',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        expect(await c.importPcapPath('   '), isFalse);
        await _tick(5);
        expect(fake.countOf('importPcapPath'), 0);
        expect(messages.last, '录包路径不能为空');

        expect(
          await c.importPcapPath('  /data/a.zz  ', name: '  a.zz '),
          isTrue,
        );
        await _tick(5);
        final call = fake.lastCall('importPcapPath')!;
        expect(call.args, <String, dynamic>{
          'path': '/data/a.zz',
          'name': 'a.zz',
        });

        expect(await c.importPcapPath('/data/b.zz'), isTrue);
        await _tick(5);
        expect(fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/data/b.zz',
        });

        fake.importOutcome = ActionOutcome.cancelled;
        expect(await c.importPcapPath('/data/c.zz'), isFalse);
        await _tick(5);
        expect(messages, isNot(contains('已取消')));
      },
    );

    test('importPcapPath failure surfaces the native PCAP error', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('importPcapPath', 'PCAP 回放失败：文件缺少点云数据');
      expect(await c.importPcapPath('/data/bad.zz'), isFalse);
      await _tick(5);
      expect(c.lastActionError, 'PCAP 回放失败：文件缺少点云数据');
      expect(messages, <String>['PCAP 回放失败：文件缺少点云数据']);
    });

    test(
      'accepts .pcap and .zz paths unchanged; the native suffix error (any other suffix) is surfaced',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        expect(await c.importPcapPath('/storage/recording.pcap'), isTrue);
        await _tick(5);
        expect(fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/storage/recording.pcap',
        });

        expect(await c.importPcapPath('/storage/recording.zz'), isTrue);
        await _tick(5);
        expect(fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/storage/recording.zz',
        });

        // The native bridge validates the suffix (picker shows all files because
        // .zz has no reliable MIME type); its error reaches the SnackBar stream.
        const suffixError = '仅支持 .pcap 或 .zz 后缀的录包文件（.zz 为 PCAP 格式）';
        fake.failNext('importPcapPath', suffixError);
        expect(await c.importPcapPath('/storage/notes.txt'), isFalse);
        await _tick(5);
        expect(fake.countOf('importPcapPath'), 3);
        expect(c.lastActionError, suffixError);
        expect(messages, <String>[suffixError]);
        expect(c.status?.error ?? '', isEmpty);
      },
    );

    test('stop is a no-op when idle and works when active', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.stop(), isFalse);
      await _tick(5);
      expect(fake.countOf('stop'), 0);
      expect(messages, isEmpty);

      fake.setStatus(_activeStatus());
      await c.refreshStatus();
      expect(await c.stop(), isTrue);
      await _tick();
      expect(fake.countOf('stop'), 1);
      expect(messages, contains('已停止，点云可继续查看或导出'));
    });

    test('stop failure surfaces the native error', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('stop', '停止失败：原生服务无响应');
      expect(await c.stop(), isFalse);
      await _tick(5);
      expect(messages, <String>['停止失败：原生服务无响应']);
    });
  });

  group('display, camera and replay rate', () {
    test('setVisual stores the validated map returned by the bridge', () async {
      final fake = FakePointTrailBridge();
      fake.setVisualTransform = (v) =>
          v.copyWith(orthographic: v.view != CameraView.free);
      final c = _controller(fake);
      await _boot(c);

      final input = c.visual.copyWith(view: CameraView.top, pointSize: 6);
      expect(await c.setVisual(input), isTrue);
      final args = fake.lastCall('setVisual')!.args as Map<String, dynamic>;
      expect(args, input.toJson());
      expect(args, hasLength(27));
      expect(c.visual.view, CameraView.top);
      expect(c.visual.pointSize, 6.0);
      expect(c.visual.orthographic, isTrue);

      // Returning to free view clears the forced orthographic flag.
      expect(
        await c.setVisual(c.visual.copyWith(view: CameraView.free)),
        isTrue,
      );
      expect(c.visual.view, CameraView.free);
      expect(c.visual.orthographic, isFalse);
    });

    test(
      'setVisual failure keeps the previous map and emits an error',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);
        fake.failNext('setVisual', '显示设置保存失败');

        final ok = await c.setVisual(c.visual.copyWith(visible: false));
        await _tick(5);
        expect(ok, isFalse);
        expect(c.visual, VisualSettings.defaults);
        expect(c.lastActionError, '显示设置保存失败');
        expect(messages, <String>['显示设置保存失败']);
      },
    );

    test('resetVisual restores defaults and confirms', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      await c.setVisual(
        c.visual.copyWith(grid: false, gridZ: 3, palette: ColorPalette.rainbow),
      );
      expect(c.visual.grid, isFalse);
      expect(c.visual.gridZ, 3.0);

      expect(await c.resetVisual(), isTrue);
      await _tick(5);
      expect(fake.countOf('resetVisual'), 1);
      expect(c.visual, VisualSettings.defaults);
      expect(messages, contains('已恢复默认显示设置'));
    });

    test('setReplayRate clamps, persists and updates prefs', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.setReplayRate(1.5), isTrue);
      await _tick();
      expect(fake.lastCall('setReplayRate')?.args, 1.5);
      expect(c.prefs.replayRate, 1.5);
      expect(c.replayRate, 1.5);
      expect(c.status?.prefs.replayRate, 1.5);
      expect(messages, isEmpty, reason: 'rate changes are confirmed visually');

      expect(await c.setReplayRate(99), isTrue);
      await _tick();
      expect(fake.lastCall('setReplayRate')?.args, 10.0);
      expect(c.prefs.replayRate, 10.0);

      expect(await c.setReplayRate(0.01), isTrue);
      await _tick();
      expect(fake.lastCall('setReplayRate')?.args, 0.1);
      expect(c.prefs.replayRate, 0.1);
    });

    test(
      'setReplayRate failure keeps the old rate and emits an error',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);
        fake.failNext('setReplayRate', '无法保存回放速度');

        expect(await c.setReplayRate(2.0), isFalse);
        await _tick(5);
        expect(c.prefs.replayRate, 0.25);
        expect(c.lastActionError, '无法保存回放速度');
        expect(messages, <String>['无法保存回放速度']);
      },
    );

    test(
      'camera commands call the bridge and fit/focus require points',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        expect(await c.fit(), isFalse);
        expect(await c.focusMainCloud(), isFalse);
        await _tick(5);
        expect(messages, <String>['暂无可适配的点云', '暂无可聚焦的点云']);
        expect(fake.countOf('fit'), 0);
        expect(fake.countOf('focusMainCloud'), 0);

        expect(await c.resetCamera(), isTrue);
        expect(fake.countOf('resetCamera'), 1);

        fake.setStatus(_activeStatus());
        await c.refreshStatus();
        expect(await c.fit(), isTrue);
        expect(await c.focusMainCloud(), isTrue);
        expect(fake.countOf('fit'), 1);
        expect(fake.countOf('focusMainCloud'), 1);
      },
    );

    test('fit failure emits the native message', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('fit', '相机适配失败');
      expect(await c.fit(), isFalse);
      await _tick(5);
      expect(messages, <String>['相机适配失败']);
    });

    test('refreshVisual adopts a differing native map and notifies', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      await _boot(c);
      var notifications = 0;
      c.addListener(() => notifications++);
      final persisted = VisualSettings.defaults.copyWith(
        mode: ColorMode.flat,
        flatColor: 0xFF63E6C4,
        background: SceneBackground.deepGray,
        legend: false,
      );
      fake.visualValue = persisted;

      expect(await c.refreshVisual(), isTrue);
      expect(fake.lastCall('visual')?.args, isNull);
      expect(c.visual, persisted);
      expect(c.visual.mode, ColorMode.flat);
      expect(notifications, 1);

      // A second read with the same map does not notify again.
      expect(await c.refreshVisual(), isTrue);
      expect(notifications, 1);
    });

    test(
      'refreshVisual is skipped while a local setVisual is in flight',
      () async {
        final fake = FakePointTrailBridge();
        final gate = Completer<void>();
        fake.beforeReturn = (method, args) async {
          if (method == 'setVisual') await gate.future;
        };
        final c = _controller(fake);
        await _boot(c);
        final vis = c.visual.copyWith(
          visible: false,
          palette: ColorPalette.rainbow,
        );

        final edit = c.setVisual(vis);
        await _tick(5);
        expect(await c.refreshVisual(), isFalse);
        expect(fake.countOf('visual'), 0);

        gate.complete();
        expect(await edit, isTrue);
        await _tick(5);
        expect(c.visual, vis);
      },
    );

    test('refreshVisual errors are swallowed silently', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('visual', '读取显示设置失败');
      expect(await c.refreshVisual(), isFalse);
      await _tick(5);
      expect(c.visual, VisualSettings.defaults);
      expect(messages, isEmpty);
      expect(c.lastActionError, isNull);
    });

    test(
      'bootstrap re-reads the native visual map after the platform view is ready',
      () async {
        final fake = FakePointTrailBridge();
        // The native side restored flat colour, but bootstrap (issued before the
        // platform view existed) reported defaults.
        final persisted = VisualSettings.defaults.copyWith(
          mode: ColorMode.flat,
          flatColor: 0xFF63E6C4,
        );
        fake.visualValue = persisted;
        final c = _controller(fake);
        await c.bootstrap();
        expect(c.visual.mode, ColorMode.zHeight);

        await _tick(330);
        expect(fake.countOf('visual'), greaterThanOrEqualTo(1));
        expect(c.visual.mode, ColorMode.flat);
        expect(c.visual.flatColor, 0xFF63E6C4);

        // Once the native map differs from bootstrap's, no further retries run.
        final reads = fake.countOf('visual');
        await _tick(700);
        expect(fake.countOf('visual'), reads);
      },
    );

    test(
      'bootstrap retries the visual read when the first reply is still defaults',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        await c.bootstrap();
        // The first retry (~280 ms) still sees the default map, so another is
        // queued. The platform view becomes available a little later.
        await _tick(330);
        expect(fake.countOf('visual'), 1);
        expect(c.visual.mode, ColorMode.zHeight);
        fake.visualValue = VisualSettings.defaults.copyWith(
          mode: ColorMode.flat,
        );
        await _tick(380);
        expect(fake.countOf('visual'), greaterThanOrEqualTo(2));
        expect(c.visual.mode, ColorMode.flat);
      },
    );

    test('setPreviewPaused passes the bool and surfaces errors', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.setPreviewPaused(true), isTrue);
      await _tick();
      expect(fake.lastCall('setPreviewPaused')?.args, true);

      fake.failNext('setPreviewPaused', '预览暂停失败');
      expect(await c.setPreviewPaused(false), isFalse);
      await _tick(5);
      expect(messages, <String>['预览暂停失败']);
    });
  });

  group('exports', () {
    test(
      'exportPcd requires points and handles success, cancel and failure',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        expect(await c.exportPcd(), isFalse);
        await _tick(5);
        expect(fake.countOf('exportPcd'), 0);
        expect(messages.last, '暂无可导出的点云');

        fake.setStatus(_activeStatus());
        await c.refreshStatus();

        expect(await c.exportPcd(), isTrue);
        await _tick(5);
        expect(fake.countOf('exportPcd'), 1);
        expect(messages.last, '已导出');

        fake.exportOutcome = ActionOutcome.cancelled;
        expect(await c.exportPcd(), isFalse);
        await _tick(5);
        expect(c.lastActionError, isNull);
        expect(messages.last, '已导出', reason: 'cancel adds no message');

        fake.exportOutcome = ActionOutcome.completed;
        fake.failNext('exportPcd', '暂无可导出的点云或存储空间不足');
        expect(await c.exportPcd(), isFalse);
        await _tick(5);
        expect(messages.last, '暂无可导出的点云或存储空间不足');
      },
    );

    test('savePcd validates path and points', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.savePcd('   '), isFalse);
      await _tick(5);
      expect(messages.last, '导出路径不能为空');

      expect(await c.savePcd('/data/map.pcd'), isFalse);
      await _tick(5);
      expect(messages.last, '暂无可导出的点云');
      expect(fake.countOf('savePcd'), 0);

      fake.setStatus(_activeStatus());
      await c.refreshStatus();
      expect(await c.savePcd(' /data/map.pcd '), isTrue);
      await _tick(5);
      expect(fake.lastCall('savePcd')?.args, '/data/map.pcd');
      expect(messages.last, '已导出');
    });

    test(
      'captureViewerSnapshot forwards silently: no busy, message or error state',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        // 0.14: the embedded Capture PCD viewer's live snapshot is a silent
        // background read. A native failure must not surface as a SnackBar,
        // lastActionError, or a stuck busy flag.
        fake.failNext('snapshotPcd', '暂无可导出的点云或存储空间不足');
        expect(await c.captureViewerSnapshot('/cache/viewer.pcd'), isFalse);
        await _tick(5);
        expect(messages, isEmpty);
        expect(c.lastActionError, isNull);
        expect(c.isBusy, isFalse);
        expect(fake.countOf('snapshotPcd'), 1);

        // While a replay is active, snapshots run alongside the algorithm.
        fake.setStatus(_activeStatus());
        await c.refreshStatus();
        expect(c.status?.active, isTrue);
        expect(await c.captureViewerSnapshot(' /cache/viewer.pcd '), isTrue);
        expect(fake.lastCall('snapshotPcd')?.args, <String, dynamic>{
          'path': '/cache/viewer.pcd',
        });
        await _tick(5);
        expect(messages, isEmpty);
        expect(c.lastActionError, isNull);
        expect(c.isBusy, isFalse);
        expect(
          c.status?.active,
          isTrue,
          reason: 'snapshot does not stop or alter replay',
        );

        // Blank paths are rejected before touching the bridge.
        expect(await c.captureViewerSnapshot('   '), isFalse);
        expect(fake.countOf('snapshotPcd'), 2);
      },
    );

    test('exportSegment passes ids and confirms; cancel is silent', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.exportSegment('p1', 's1'), isTrue);
      await _tick(5);
      expect(fake.lastCall('exportSegment')?.args, <String, dynamic>{
        'projectId': 'p1',
        'segmentId': 's1',
      });
      expect(messages.last, '已导出分段 ZIP');

      fake.exportOutcome = ActionOutcome.cancelled;
      expect(await c.exportSegment('p1', 's1'), isFalse);
      await _tick(5);
      expect(c.lastActionError, isNull);
      expect(messages.last, '已导出分段 ZIP');
    });

    test(
      'exportQuality needs a target and refuses the active current segment',
      () async {
        final fake = FakePointTrailBridge(status: _activeStatus());
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        // Explicit ids for the active current segment → refused.
        expect(
          await c.exportQuality(projectId: 'project-1', segmentId: 'segment-1'),
          isFalse,
        );
        await _tick(5);
        expect(fake.countOf('exportQuality'), 0);
        expect(messages.last, '请先停止当前分段再导出质量记录');

        // A different saved segment is allowed even while another is active.
        expect(await c.exportQuality(projectId: 'p2', segmentId: 's2'), isTrue);
        await _tick(5);
        expect(fake.lastCall('exportQuality')?.args, <String, dynamic>{
          'projectId': 'p2',
          'segmentId': 's2',
        });
        expect(messages.last, '已导出质量 JSONL');

        // With no target at all → rejected.
        final fake2 = FakePointTrailBridge();
        final c2 = _controller(fake2);
        final messages2 = _listenMessages(c2);
        await _boot(c2);
        expect(await c2.exportQuality(), isFalse);
        await _tick(5);
        expect(messages2.last, '暂无可导出的质量记录');
      },
    );

    test('exportQuality without ids uses the loaded quality target', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      await _boot(c);
      // Load an explicit saved segment (not the active current one).
      await c.loadQuality(target: _segment('p9', 's9', hasQuality: true));
      await _tick();
      expect(c.qualityTarget?.id, 's9');
      expect(await c.exportQuality(), isTrue);
      await _tick(5);
      expect(fake.lastCall('exportQuality')?.args, <String, dynamic>{
        'projectId': 'p9',
        'segmentId': 's9',
      });
    });
  });

  group('projects', () {
    test('loadProjects populates the sorted list and selection', () async {
      final fake = FakePointTrailBridge();
      fake.projectListData = sampleProjects();
      final c = _controller(fake);
      await _boot(c);

      expect(await c.loadProjects(), isTrue);
      expect(c.projects, hasLength(2));
      expect(c.projects.first.name, 'A 区设备间巡检');
      expect(c.projects.last.name, 'B 区仓库巡检测试');
      expect(c.projects.first.segments, hasLength(2));
      expect(c.selectedProjectId, 'project-1');
      expect(c.selectedProjectName, 'A 区设备间巡检');
      expect(c.projectsError, isNull);
      expect(c.projectsLoading, isFalse);
    });

    test('loadProjects failure is stored for an inline retry', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('projects', '无法读取工程目录');
      expect(await c.loadProjects(), isFalse);
      await _tick(5);
      expect(c.projectsError, '无法读取工程目录');
      expect(c.lastActionError, '无法读取工程目录');
      expect(messages, isEmpty);

      fake.projectListData = sampleProjects();
      expect(await c.loadProjects(), isTrue);
      expect(c.projectsError, isNull);
      expect(c.projects, hasLength(2));
    });

    test('newProject validates the name before calling the bridge', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.newProject('   '), isFalse);
      await _tick(5);
      expect(fake.countOf('newProject'), 0);
      expect(messages.last, '请输入工程名称');

      expect(await c.newProject('x' * 81), isFalse);
      await _tick(5);
      expect(fake.countOf('newProject'), 0);
      expect(messages.last, '工程名称不能超过 80 个字符');
    });

    test('newProject trims, creates, reloads the list and confirms', () async {
      final fake = FakePointTrailBridge();
      fake.projectListData = sampleProjects();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.newProject('  C 区新工程  '), isTrue);
      await _tick();
      expect(fake.lastCall('newProject')?.args, 'C 区新工程');
      expect(messages, contains('已创建工程「C 区新工程」'));
      expect(c.projects, hasLength(3));
      expect(c.projects.first.name, 'C 区新工程');
      expect(c.projects.first.id, startsWith('project-new-'));
      expect(c.lastActionError, isNull);
    });

    test(
      'newProject failure surfaces the native error without reloading',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);
        fake.failNext('newProject', '无法创建工程目录');
        expect(await c.newProject('工程 X'), isFalse);
        await _tick(5);
        expect(messages, <String>['无法创建工程目录']);
        expect(fake.countOf('projects'), 0);
      },
    );

    test('selectProject updates the selection and confirms', () async {
      final fake = FakePointTrailBridge();
      fake.projectListData = sampleProjects();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      await c.loadProjects();

      expect(await c.selectProject('project-2'), isTrue);
      await _tick();
      expect(fake.lastCall('selectProject')?.args, 'project-2');
      expect(c.selectedProjectId, 'project-2');
      expect(c.selectedProjectName, 'B 区仓库巡检测试');
      expect(messages, contains('已设为采集工程'));
    });

    test('openSegment and rerunSegment require no active session', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      expect(await c.openSegment('p1', 's1'), isTrue);
      await _tick(5);
      expect(fake.lastCall('openSegment')?.args, <String, dynamic>{
        'projectId': 'p1',
        'segmentId': 's1',
      });
      expect(messages.last, '已打开分段点云');

      expect(await c.rerunSegment('p1', 's1'), isTrue);
      await _tick(5);
      expect(fake.lastCall('rerunSegment')?.args, <String, dynamic>{
        'projectId': 'p1',
        'segmentId': 's1',
      });
      expect(messages.last, '已开始重跑录包');

      fake.setStatus(_activeStatus());
      await c.refreshStatus();
      final openCount = fake.countOf('openSegment');
      final rerunCount = fake.countOf('rerunSegment');
      expect(await c.openSegment('p1', 's1'), isFalse);
      expect(await c.rerunSegment('p1', 's1'), isFalse);
      await _tick(5);
      expect(fake.countOf('openSegment'), openCount);
      expect(fake.countOf('rerunSegment'), rerunCount);
      expect(messages.last, '请先停止当前分段');
    });
  });

  group('quality', () {
    test(
      'loadQuality resolves the current segment and decodes events',
      () async {
        final fake = FakePointTrailBridge(status: _activeStatus());
        fake.qualityBySegment = {'project-1/segment-1': sampleQualityEvents()};
        final c = _controller(fake);
        await _boot(c);

        expect(await c.loadQuality(), isTrue);
        expect(fake.lastCall('quality')?.args, <String, dynamic>{
          'projectId': 'project-1',
          'segmentId': 'segment-1',
        });
        expect(c.qualityTarget?.id, 'segment-1');
        expect(c.qualityEvents, hasLength(3));
        expect(c.qualityError, isNull);
        expect(c.qualityLoading, isFalse);
      },
    );

    test(
      'loadQuality for a segment without a quality file skips the bridge',
      () async {
        final fake = FakePointTrailBridge(status: _activeStatus());
        final c = _controller(fake);
        await _boot(c);
        final target = _segment('p1', 's-no-quality', hasQuality: false);

        expect(await c.loadQuality(target: target), isTrue);
        expect(fake.countOf('quality'), 0);
        expect(c.qualityEvents, isEmpty);
        expect(c.qualityTarget?.id, 's-no-quality');
      },
    );

    test('loadQuality with no current segment clears the events', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      await _boot(c);
      expect(await c.loadQuality(), isTrue);
      expect(fake.countOf('quality'), 0);
      expect(c.qualityTarget, isNull);
      expect(c.qualityEvents, isEmpty);
    });

    test('loadQuality failure is stored for an inline retry', () async {
      final fake = FakePointTrailBridge(status: _activeStatus());
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);
      fake.failNext('quality', '无法读取质量日志');
      expect(await c.loadQuality(), isFalse);
      await _tick(5);
      expect(c.qualityError, '无法读取质量日志');
      expect(c.lastActionError, '无法读取质量日志');
      expect(messages, isEmpty);

      fake.qualityBySegment = {'project-1/segment-1': sampleQualityEvents()};
      expect(await c.loadQuality(), isTrue);
      expect(c.qualityError, isNull);
      expect(c.qualityEvents, hasLength(3));
    });
  });

  group('discover, live capture and notices', () {
    test('discover returns the host and peers', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      await _boot(c);

      final result = await c.discover(wifi: false, host: ' 192.168.1.23 ');
      expect(result, isNotNull);
      expect(result!.host, '192.168.1.23');
      expect(result.peers, <String>['192.168.1.100']);
      expect(fake.lastCall('discover')?.args, <String, dynamic>{
        'wifi': false,
        'host': '192.168.1.23',
      });
      expect(c.discoverResult, same(result));
      expect(c.discoverError, isNull);
      expect(c.discovering, isFalse);
    });

    test('discover failure is stored inline without a SnackBar', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      fake.failNext('discover', '未找到已连接的 Wi‑Fi IPv4 接口，请检查系统网络设置');
      expect(await c.discover(wifi: true), isNull);
      await _tick(5);
      expect(c.discoverError, '未找到已连接的 Wi‑Fi IPv4 接口，请检查系统网络设置');
      expect(c.lastActionError, '未找到已连接的 Wi‑Fi IPv4 接口，请检查系统网络设置');
      expect(messages, isEmpty);
    });

    test(
      'discover validates an optional host before calling the bridge',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        await _boot(c);
        expect(await c.discover(wifi: true, host: 'not-an-ip'), isNull);
        await _tick(5);
        expect(fake.countOf('discover'), 0);
        expect(c.discoverError, '请输入有效的 IPv4 地址，或留空自动选择');
      },
    );

    test(
      'discover surfaces an empty peer list as a successful result',
      () async {
        final fake = FakePointTrailBridge();
        fake.discoverResultValue = const DiscoverResult(
          host: '192.168.1.23',
          peers: <String>[],
        );
        final c = _controller(fake);
        await _boot(c);
        final result = await c.discover(wifi: true);
        expect(result?.peers, isEmpty);
        expect(c.discoverError, isNull);
      },
    );

    test(
      'startLive validates IPv4 input and passes the contract map',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);

        expect(await c.startLive(wifi: true, lidar: ''), isFalse);
        await _tick(5);
        expect(messages.last, '请输入雷达 IP');
        expect(await c.startLive(wifi: true, lidar: '300.1.1.1'), isFalse);
        await _tick(5);
        expect(messages.last, '请输入有效的 IPv4 地址，例如 192.168.1.100');
        expect(
          await c.startLive(wifi: true, host: 'abc', lidar: '192.168.1.50'),
          isFalse,
        );
        await _tick(5);
        expect(messages.last, '请输入有效的 IPv4 地址，或留空自动选择');
        expect(fake.countOf('startLive'), 0);

        expect(
          await c.startLive(wifi: false, host: '', lidar: ' 192.168.1.50 '),
          isTrue,
        );
        await _tick(5);
        expect(fake.lastCall('startLive')?.args, <String, dynamic>{
          'wifi': false,
          'host': '',
          'lidar': '192.168.1.50',
        });
        expect(messages.last, '正在连接 Mid-360…');
      },
    );

    test(
      'startLive is rejected while active and surfaces bridge failures',
      () async {
        final fake = FakePointTrailBridge(status: _activeStatus());
        final c = _controller(fake);
        final messages = _listenMessages(c);
        await _boot(c);
        expect(await c.startLive(wifi: true, lidar: '192.168.1.100'), isFalse);
        await _tick(5);
        expect(fake.countOf('startLive'), 0);
        expect(messages.last, '请先停止当前会话再连接雷达');

        final fake2 = FakePointTrailBridge();
        final c2 = _controller(fake2);
        final messages2 = _listenMessages(c2);
        await _boot(c2);
        fake2.failNext('startLive', '无法启动采集服务');
        expect(await c2.startLive(wifi: true, lidar: '192.168.1.100'), isFalse);
        await _tick(5);
        expect(messages2, <String>['无法启动采集服务']);
      },
    );

    test('loadNotices loads text and records errors for retry', () async {
      final fake = FakePointTrailBridge();
      final c = _controller(fake);
      final messages = _listenMessages(c);
      await _boot(c);

      fake.failNext('notices', '无法读取许可证');
      expect(await c.loadNotices(), isFalse);
      await _tick(5);
      expect(c.noticesError, '无法读取许可证');
      expect(c.lastActionError, '无法读取许可证');
      expect(messages, isEmpty);

      expect(await c.loadNotices(), isTrue);
      expect(c.noticesError, isNull);
      expect(c.noticesText, contains('开源软件许可'));
      expect(c.noticesLoading, isFalse);
    });
  });

  group('automation (autoPcap)', () {
    test(
      'runs engine → rate → importPcapPath in order after bootstrap',
      () async {
        final fake = FakePointTrailBridge(
          bootstrap: defaultBootstrap(
            autoPcap: '/sdcard/auto.zz',
            autoEngine: 'vtlio',
            autoRate: 1.5,
          ),
        );
        final c = _controller(fake);
        final messages = _listenMessages(c);

        await c.bootstrap();
        final run = c.autoRun;
        expect(run, isNotNull);
        await run;
        await _tick();

        final names = fake.methodNames;
        final engineIndex = names.indexOf('selectEngine');
        final rateIndex = names.indexOf('setReplayRate');
        final importIndex = names.indexOf('importPcapPath');
        expect(engineIndex, greaterThanOrEqualTo(0));
        expect(rateIndex, greaterThan(engineIndex));
        expect(importIndex, greaterThan(rateIndex));
        expect(fake.lastCall('selectEngine')?.args, 'vtlio');
        expect(fake.lastCall('setReplayRate')?.args, 1.5);
        expect(fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/sdcard/auto.zz',
        });
        expect(c.engineId, 'vtlio');
        expect(c.prefs.replayRate, 1.5);
        expect(messages, isEmpty);
      },
    );

    test('autoPcap accepts a .pcap path as well as .zz', () async {
      final fake = FakePointTrailBridge(
        bootstrap: defaultBootstrap(autoPcap: '/sdcard/auto.pcap'),
      );
      final c = _controller(fake);
      final messages = _listenMessages(c);

      await c.bootstrap();
      final run = c.autoRun;
      expect(run, isNotNull);
      await run;
      await _tick();

      expect(fake.lastCall('importPcapPath')?.args, <String, dynamic>{
        'path': '/sdcard/auto.pcap',
      });
      expect(messages, isEmpty);
    });

    test(
      'engine/rate failures are ignored silently; import still runs',
      () async {
        final fake = FakePointTrailBridge(
          bootstrap: defaultBootstrap(
            autoPcap: '/sdcard/auto.zz',
            autoEngine: 'missing',
            autoRate: 2.0,
          ),
        );
        fake.failNext('selectEngine', '引擎不可用');
        fake.failNext('setReplayRate', '速率保存失败');
        final c = _controller(fake);
        final messages = _listenMessages(c);

        await c.bootstrap();
        await c.autoRun;
        await _tick();
        expect(fake.countOf('selectEngine'), 1);
        expect(fake.countOf('setReplayRate'), 1);
        expect(fake.countOf('importPcapPath'), 1);
        expect(fake.lastCall('importPcapPath')?.args, <String, dynamic>{
          'path': '/sdcard/auto.zz',
        });
        expect(messages, isEmpty, reason: 'automation pre-steps are silent');
        expect(c.lastActionError, isNull);
      },
    );

    test('a failing auto import surfaces the normal SnackBar error', () async {
      final fake = FakePointTrailBridge(
        bootstrap: defaultBootstrap(autoPcap: '/sdcard/broken.zz'),
      );
      fake.failNext('importPcapPath', 'PCAP 回放失败：录包无法读取');
      final c = _controller(fake);
      final messages = _listenMessages(c);

      await c.bootstrap();
      await c.autoRun;
      await _tick(10);
      expect(fake.countOf('importPcapPath'), 1);
      expect(c.lastActionError, 'PCAP 回放失败：录包无法读取');
      expect(messages, <String>['PCAP 回放失败：录包无法读取']);
    });

    test('no automation is scheduled without autoPcap', () async {
      final fake = FakePointTrailBridge(
        bootstrap: defaultBootstrap(autoEngine: 'vtlio', autoRate: 2.0),
      );
      final c = _controller(fake);
      await _boot(c);
      expect(c.autoRun, isNull);
      expect(fake.countOf('selectEngine'), 0);
      expect(fake.countOf('setReplayRate'), 0);
      expect(fake.countOf('importPcapPath'), 0);
    });
  });

  group('events, lifecycle and disposal', () {
    test(
      'forwards onMapTap and onNewMap; a new map triggers a status refresh',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        await _boot(c);
        final taps = <void>[];
        final newMaps = <void>[];
        final tapSub = c.mapTaps.listen(taps.add);
        final newSub = c.newMaps.listen(newMaps.add);
        addTearDown(() async {
          await tapSub.cancel();
          await newSub.cancel();
        });
        final before = fake.countOf('status');

        fake.emitMapTap();
        await _tick(5);
        expect(taps, hasLength(1));
        expect(newMaps, isEmpty);

        fake.emitNewMap();
        await _tick(20);
        expect(newMaps, hasLength(1));
        expect(fake.countOf('status'), greaterThan(before));
      },
    );

    test('dispose cancels polling and closes streams', () async {
      final fake = FakePointTrailBridge();
      final c = TrailController(
        fake,
        pollInterval: const Duration(milliseconds: 25),
      );
      await _boot(c);
      final taps = <void>[];
      final messages = <String>[];
      c.mapTaps.listen(taps.add);
      c.messages.listen(messages.add);

      c.dispose();
      final afterDispose = fake.countOf('status');
      await _tick(90);
      expect(fake.countOf('status'), afterDispose);

      fake.emitMapTap();
      await _tick(5);
      expect(taps, isEmpty);
      fake.dispose();
    });

    test(
      'changing status triggers a notification and an unchanged one does not',
      () async {
        final fake = FakePointTrailBridge();
        final c = _controller(fake);
        await _boot(c);
        var notifications = 0;
        c.addListener(() => notifications++);

        await c.refreshStatus();
        expect(notifications, 0);

        fake.setStatus(_activeStatus());
        await c.refreshStatus();
        expect(notifications, 1);
        expect(c.status?.active, isTrue);
      },
    );
  });
}

/// Builds a [SegmentInfo] fixture with the given project/segment ids.
SegmentInfo _segment(
  String projectId,
  String segmentId, {
  bool hasQuality = true,
}) {
  return SegmentInfo.fromJson(
    segmentJson(
      projectId: projectId,
      segmentId: segmentId,
      hasQuality: hasQuality,
    ),
  );
}
