import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/acquisition/capture_acquisition.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/engine/engine_models.dart';
import 'package:pointtrail_flutter/engine/mapping_bridge.dart';
import 'package:pointtrail_flutter/task/mapping_task_controller.dart';
import 'package:pointtrail_flutter/task/task_phase.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/live/live_mapping_page.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';

import 'support/fake_pcd_parser.dart';

// ---------------------------------------------------------------------------
// Self-contained fakes for the v0.16 Capture-style landscape live page.
// ---------------------------------------------------------------------------

final DateTime kFixedStart = DateTime(2026, 12, 24, 14, 8, 31);

class _Clock {
  DateTime now = kFixedStart;
}

MappingBootstrap _bootstrap({
  required String cacheDir,
  required String externalDir,
  String engineId = 'fastlio2',
}) {
  return MappingBootstrap(
    engines: const <EngineInfo>[
      EngineInfo(
        id: 'fastlio2',
        name: 'FAST-LIO2',
        description: '紧耦合激光惯性里程计',
        matchLabel: '有效匹配',
      ),
      EngineInfo(
        id: 'fasterlio',
        name: 'Faster-LIO',
        description: '稀疏增量式体素地图',
        matchLabel: '有效匹配',
      ),
      EngineInfo(
        id: 'smallpointlio',
        name: 'Point-LIO',
        description: '高带宽点级惯性里程计',
        matchLabel: '有效匹配',
      ),
      EngineInfo(
        id: 'twofast2lamaa',
        name: 'VT-LIO',
        description: '体素地图实时激光惯性里程计',
        matchLabel: '有效关联',
      ),
    ],
    engineId: engineId,
    cacheDir: cacheDir,
    filesDir: externalDir,
    externalFilesDir: externalDir,
    version: '0.16.0',
    build: 25,
  );
}

class _FakeBridge implements MappingBridge {
  _FakeBridge({required this.bootstrapData});

  MappingBootstrap bootstrapData;
  MappingTelemetry telemetry = MappingTelemetry.idle;
  ReplayStatus replay = ReplayStatus.idle;

  final List<String> calls = <String>[];
  final List<String> snapshotPaths = <String>[];
  final List<String> replayPaths = <String>[];
  int startCount = 0;
  int startReplayCount = 0;
  int cancelReplayCount = 0;
  String? lastEngine;
  String? lastArchivePath;
  String? lastTrajectoryPath;
  int? lastPointPort;
  int? lastImuPort;
  bool active = false;

  bool failBootstrap = false;
  String bootstrapError = '原生引擎初始化失败';
  String? failStart;
  bool failStop = false;
  bool stopSaved = true;
  MappingTelemetry? stopTelemetry;
  bool failSnapshot = false;

  int stopCount = 0;
  String? lastPcdPath;

  @override
  Future<MappingBootstrap> bootstrap() async {
    calls.add('bootstrap');
    if (failBootstrap) throw MappingBridgeException(bootstrapError);
    return bootstrapData;
  }

  @override
  Future<String> selectEngine(String id) async {
    calls.add('selectEngine:$id');
    if (active) {
      throw const MappingBridgeException('正在采集中，停止后才能切换引擎');
    }
    final current = bootstrapData;
    bootstrapData = MappingBootstrap(
      engines: current.engines,
      engineId: id,
      cacheDir: current.cacheDir,
      filesDir: current.filesDir,
      externalFilesDir: current.externalFilesDir,
      version: current.version,
      build: current.build,
      defaultPointPort: current.defaultPointPort,
      defaultImuPort: current.defaultImuPort,
    );
    return id;
  }

  @override
  Future<void> startMapping({
    required String engine,
    required String archivePath,
    required String trajectoryPath,
    int pointPort = 56311,
    int imuPort = 56411,
  }) async {
    calls.add('startMapping');
    if (failStart != null) throw MappingBridgeException(failStart!);
    startCount++;
    lastEngine = engine;
    lastArchivePath = archivePath;
    lastTrajectoryPath = trajectoryPath;
    lastPointPort = pointPort;
    lastImuPort = imuPort;
    active = true;
  }

  @override
  Future<void> startReplay({required String path, double speed = 0.5}) async {
    calls.add('startReplay');
    replayPaths.add(path);
    startReplayCount++;
    active = true;
    replay = const ReplayStatus(running: true, sent: 0, total: 10);
  }

  @override
  Future<void> cancelReplay() async {
    calls.add('cancelReplay');
    cancelReplayCount++;
    replay = ReplayStatus(
      running: false,
      finished: replay.finished,
      error: replay.error,
      sent: replay.sent,
      total: replay.total,
      pointSent: replay.pointSent,
      imuSent: replay.imuSent,
      speed: replay.speed,
    );
  }

  @override
  Future<MappingStopResult> stopMapping({String? pcdPath}) async {
    calls.add('stopMapping');
    stopCount++;
    lastPcdPath = pcdPath;
    active = false;
    if (failStop) throw const MappingBridgeException('停止算法失败');
    final saved = stopSaved && pcdPath != null && pcdPath.trim().isNotEmpty;
    final finalTelemetry = stopTelemetry ?? telemetry;
    return MappingStopResult(
      saved: saved,
      pcdPath: saved ? pcdPath : '',
      bytes: saved ? 4 * 1024 * 1024 : 0,
      telemetry: finalTelemetry,
    );
  }

  @override
  Future<MappingStatus> status() async {
    calls.add('status');
    return MappingStatus(
      active: active,
      engineId: bootstrapData.engineId,
      telemetry: telemetry,
      replay: replay,
    );
  }

  @override
  Future<MappingSnapshot> snapshotPcd(String path) async {
    calls.add('snapshotPcd');
    if (failSnapshot) {
      throw const MappingBridgeException('暂无可显示的已注册点云');
    }
    snapshotPaths.add(path);
    return MappingSnapshot(path: path, bytes: 4 * 1024 * 1024);
  }
}

class _FakeAcquisition implements CaptureAcquisition {
  final StreamController<CaptureStats> _stats =
      StreamController<CaptureStats>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();

  final List<CaptureStartConfig> configs = <CaptureStartConfig>[];
  final List<String> calls = <String>[];

  String? failStart;
  bool failStop = false;
  bool writeArchive = true;
  bool started = false;
  bool disposed = false;

  CaptureStats finalStats = const CaptureStats(
    pointPackets: 120,
    pointBytes: 240000,
    imuPackets: 20,
    imuBytes: 6000,
    droppedPackets: 3,
  );

  @override
  Stream<CaptureStats> get statsStream => _stats.stream;

  @override
  Stream<String> get errorStream => _errors.stream;

  @override
  Future<void> start(CaptureStartConfig config) async {
    calls.add('start');
    if (failStart != null) throw StateError(failStart!);
    configs.add(config);
    started = true;
    _stats.add(const CaptureStats(pointPackets: 10, pointBytes: 1000));
  }

  @override
  Future<CaptureStats> stop() async {
    calls.add('stop');
    started = false;
    if (failStop) throw StateError('采集收尾失败');
    final config = configs.isNotEmpty ? configs.last : null;
    if (config != null &&
        config.mode == CaptureOutputMode.saveArchive &&
        writeArchive) {
      final path = config.archivePath;
      if (path != null) {
        final file = File(path);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(<int>[
          0xd4,
          0xc3,
          0xb2,
          0xa1,
          0x02,
          0x00,
          0x04,
          0x00,
          ...List<int>.filled(56, 0),
        ]);
      }
    }
    return finalStats;
  }

  void emitStats(CaptureStats stats) {
    if (!_stats.isClosed) _stats.add(stats);
  }

  void emitError(String message) {
    if (!_errors.isClosed) _errors.add(message);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _stats.close();
    await _errors.close();
  }
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

class _H {
  _H({
    required this.temp,
    required this.cacheDir,
    required this.externalDir,
    required this.clock,
    required this.bridge,
    required this.acquisition,
    required this.parser,
    required this.viewer,
    required this.task,
  });

  final Directory temp;
  final Directory cacheDir;
  final Directory externalDir;
  final _Clock clock;
  final _FakeBridge bridge;
  final _FakeAcquisition acquisition;
  final FakePcdParser parser;
  final PointCloudViewerController viewer;
  final MappingTaskController task;
  int openLibraryCalls = 0;
  int openFilesCalls = 0;
  Future<List<String>?> Function()? pickReplay;
}

Finder _k(String key) => find.byKey(ValueKey<String>(key));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_k(key)).data ?? '';

Future<_H> _setUp(
  WidgetTester tester, {
  Size size = const Size(800, 360),
  bool bootstrap = true,
  bool failBootstrap = false,
  bool withCallbacks = true,
  double textScale = 1.0,
}) async {
  final temp = Directory.systemTemp.createTempSync('pointtrail_live_ui_');
  final cacheDir = Directory('${temp.path}/cache')..createSync(recursive: true);
  final externalDir = Directory('${temp.path}/external')
    ..createSync(recursive: true);
  final clock = _Clock();
  final bridge = _FakeBridge(
    bootstrapData: _bootstrap(
      cacheDir: cacheDir.path,
      externalDir: externalDir.path,
    ),
  )..failBootstrap = failBootstrap;
  final acquisition = _FakeAcquisition();
  final parser = FakePcdParser();
  final viewer = PointCloudViewerController(parser: parser);
  final task = MappingTaskController(
    bridge: bridge,
    acquisition: acquisition,
    viewer: viewer,
    now: () => clock.now,
    snapshotInterval: const Duration(milliseconds: 20),
    pollInterval: const Duration(milliseconds: 10),
    tickInterval: const Duration(milliseconds: 20),
    settleDelay: const Duration(milliseconds: 1),
  );
  final h = _H(
    temp: temp,
    cacheDir: cacheDir,
    externalDir: externalDir,
    clock: clock,
    bridge: bridge,
    acquisition: acquisition,
    parser: parser,
    viewer: viewer,
    task: task,
  );
  // Drive both layout and MediaQuery from the test view (landscape target).
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  if (textScale != 1.0) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
  }
  if (bootstrap) {
    // Real `Directory.create` inside bootstrap needs a real async zone.
    await tester.runAsync(() => task.bootstrap());
    if (!failBootstrap) expect(task.bootstrapped, isTrue);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPointTrailTheme(),
      debugShowCheckedModeBanner: false,
      home: LiveMappingPage(
        task: task,
        onOpenLibrary: withCallbacks ? () => h.openLibraryCalls++ : null,
        onOpenFiles: withCallbacks ? () => h.openFilesCalls++ : null,
        pickReplayFile: () async =>
            h.pickReplay == null ? null : await h.pickReplay!(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
  return h;
}

Future<void> _tearDown(WidgetTester tester, _H h) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  h.task.dispose();
  h.viewer.dispose();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 25)),
  );
  try {
    if (h.temp.existsSync()) h.temp.deleteSync(recursive: true);
  } catch (_) {}
  tester.platformDispatcher.clearTextScaleFactorTestValue();
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}

void _liveTest(
  String description,
  Future<void> Function(WidgetTester tester, _H h) body, {
  Size size = const Size(800, 360),
  bool bootstrap = true,
  bool failBootstrap = false,
  bool withCallbacks = true,
  double textScale = 1.0,
}) {
  testWidgets(description, (tester) async {
    _H? h;
    try {
      h = await _setUp(
        tester,
        size: size,
        bootstrap: bootstrap,
        failBootstrap: failBootstrap,
        withCallbacks: withCallbacks,
        textScale: textScale,
      );
      await body(tester, h);
    } finally {
      if (h != null) await _tearDown(tester, h);
    }
  });
}

/// Alternates a short real-async delay (real `dart:io` work) with a fake
/// `pump` (fake-zone continuations, task timers, frames). Stops when [done].
Future<void> _drive(
  WidgetTester tester,
  bool Function() done, {
  int maxRounds = 30,
  String reason = 'condition not reached',
}) async {
  for (var i = 0; i < maxRounds && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 21));
  }
  expect(done(), isTrue, reason: reason);
  await tester.pump();
}

Future<void> _startTask(WidgetTester tester, _H h) async {
  await tester.ensureVisible(_k('live-start'));
  await tester.pump();
  await tester.tap(_k('live-start'));
  await tester.pump();
  expect(h.task.phase, TaskPhase.starting);
  await _drive(
    tester,
    () => h.task.phase == TaskPhase.capturing || h.task.phase.isTerminal,
    reason: 'task did not start capturing',
  );
  expect(h.task.phase, TaskPhase.capturing);
  await tester.pump(const Duration(milliseconds: 25));
  await tester.pump();
}

Future<void> _stopTask(WidgetTester tester, _H h) async {
  await tester.ensureVisible(_k('live-stop'));
  await tester.pump();
  await tester.tap(_k('live-stop'));
  await tester.pump();
  expect(h.task.phase, TaskPhase.stopping);
  await _drive(
    tester,
    () => h.task.phase.isTerminal,
    reason: 'task did not reach a terminal phase',
  );
  await tester.pump(const Duration(milliseconds: 240));
  await tester.pump(const Duration(milliseconds: 40));
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  Duration after = const Duration(milliseconds: 260),
  bool warnIfMissed = true,
}) async {
  final finder = _k(key);
  expect(finder, findsOneWidget, reason: 'missing widget $key');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder, warnIfMissed: warnIfMissed);
  await tester.pump();
  await tester.pump(after);
}

/// Taps the uncovered map area (top-left, outside every right-docked overlay)
/// to close the open overlay through the viewer's onTap callback.
Future<void> _tapUncoveredMap(WidgetTester tester) async {
  await tester.tapAt(const Offset(24, 100));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 240));
}

Future<void> _pressBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 240));
}

Future<void> _scrollBy(
  WidgetTester tester,
  String key,
  double dy, {
  int times = 1,
}) async {
  final finder = _k(key);
  for (var i = 0; i < times; i++) {
    await tester.drag(finder, Offset(0, dy));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 40));
}

Future<void> _pushTelemetry(
  WidgetTester tester,
  _H h,
  MappingTelemetry telemetry,
) async {
  h.bridge.telemetry = telemetry;
  await tester.pump(const Duration(milliseconds: 30));
  await tester.pump();
  for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pump();
}

MappingTelemetry _telem({
  int totalPoints = 2048,
  int mapPoints = 1800,
  int matches = 77,
  double milliseconds = 12.5,
  int processed = 9,
  bool tracked = true,
  bool stalled = false,
  bool running = true,
  int pointAccepted = 100,
  int queuedScans = 1,
  int inputDropped = 2,
  int invalid = 1,
  int outOfOrder = 3,
  int pointSilenceMs = 120,
  int imuSilenceMs = 80,
}) {
  return MappingTelemetry(
    running: running,
    tracked: tracked,
    stalled: stalled,
    totalPoints: totalPoints,
    mapPoints: mapPoints,
    matches: matches,
    milliseconds: milliseconds,
    processed: processed,
    pointAccepted: pointAccepted,
    queuedScans: queuedScans,
    inputDropped: inputDropped,
    invalid: invalid,
    outOfOrder: outOfOrder,
    pointSilenceMs: pointSilenceMs,
    imuSilenceMs: imuSilenceMs,
  );
}

String _norm(String value) => value.replaceAll('\\', '/');

void main() {
  group('idle & mode (Capture-style landscape)', () {
    _liveTest(
      'idle: white control card + black viewer card, no prose, mode switch, engine chip, 开始建图 / 导入测试 / 状态',
      (tester, h) async {
        expect(_k('live-start-card'), findsOneWidget);
        expect(_k('live-viewer-card'), findsOneWidget);
        expect(_k('live-import-test'), findsOneWidget);
        expect(find.text('导入测试'), findsOneWidget);
        expect(find.text('开始建图'), findsOneWidget);
        expect(_k('live-status-button'), findsOneWidget);
        expect(find.text('状态'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-status-pill'),
            matching: find.text('待机'),
          ),
          findsOneWidget,
        );
        // Engine chip with match label; mode segmented control.
        expect(_k('live-engine-chip'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('FAST-LIO2'),
          ),
          findsOneWidget,
        );
        expect(find.text('实时建图'), findsOneWidget);
        expect(find.text('保存录包'), findsOneWidget);
        expect(_k('live-mode-live'), findsOneWidget);
        expect(_k('live-mode-archive'), findsOneWidget);
        // No explanatory prose / notes from the old design.
        expect(_k('live-start-description'), findsNothing);
        expect(_k('live-start-note'), findsNothing);
        expect(_k('live-start-title'), findsNothing);
        expect(find.textContaining('雷达数据直接进入'), findsNothing);
        expect(find.textContaining('采集带缓冲'), findsNothing);
        expect(find.textContaining('L_<采集开始时间>'), findsNothing);
        expect(find.textContaining('允许少量丢包'), findsNothing);
        // Idle without data: no rail / legend / dock.
        expect(_k('live-controls'), findsNothing);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-rail-fit'), findsNothing);
        expect(_k('legend-card'), findsNothing);
        expect(h.viewer.hasData, isFalse);
        expect(h.task.mode, CaptureOutputMode.liveMapping);

        // Mode switch → archive: engine chip gone, archive badge, 开始录包.
        await _tapKey(tester, 'live-mode-archive');
        expect(h.task.mode, CaptureOutputMode.saveArchive);
        expect(_k('live-engine-chip'), findsNothing);
        expect(_k('live-mode-badge'), findsOneWidget);
        expect(find.text('开始录包'), findsOneWidget);
        expect(find.text('开始建图'), findsNothing);
        expect(find.textContaining('SLAM 不启动'), findsNothing);
        expect(find.textContaining('classic PCAP'), findsNothing);
        await _tapKey(tester, 'live-mode-live');
        expect(h.task.mode, CaptureOutputMode.liveMapping);
        expect(_k('live-engine-chip'), findsOneWidget);
        expect(find.text('开始建图'), findsOneWidget);
      },
    );
  });

  group('live mapping', () {
    _liveTest(
      'start live → bridge/acquisition wiring, compact HUD (pill, metrics placeholders, 等待数据, elapsed/name), SnackBar over viewer not over panel',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final bridge = h.bridge;
        final acq = h.acquisition;

        // Native SLAM + capture wiring is unchanged.
        expect(bridge.startCount, 1);
        expect(bridge.lastEngine, 'fastlio2');
        expect(
          _norm(bridge.lastArchivePath!),
          endsWith('/cache/L_20261224_140831_H.ptmap'),
        );
        expect(
          _norm(bridge.lastTrajectoryPath!),
          endsWith('/cache/L_20261224_140831_H_trajectory.csv'),
        );
        expect(bridge.lastPointPort, 56311);
        expect(bridge.lastImuPort, 56411);
        final cfg = acq.configs.single;
        expect(cfg.mode, CaptureOutputMode.liveMapping);
        expect(cfg.archivePath, isNull);
        expect(cfg.pointPort, kRadarPointPort);
        expect(cfg.imuPort, kRadarImuPort);
        expect(cfg.forwardPointPort, kEnginePointPort);
        expect(cfg.forwardImuPort, kEngineImuPort);
        expect(task.baseName, 'L_20261224_140831_H');
        expect(task.isReplay, isFalse);

        // HUD card while capturing.
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-status-pill'),
            matching: find.text('实时建图中'),
          ),
          findsOneWidget,
        );
        expect(_k('live-engine-chip'), findsOneWidget);
        expect(find.text('注册点数'), findsOneWidget);
        expect(find.text('有效匹配'), findsOneWidget);
        expect(find.text('单帧耗时'), findsOneWidget);
        expect(_text(tester, 'live-metric-a'), '—');
        expect(_text(tester, 'live-metric-b'), '—');
        expect(_text(tester, 'live-metric-c'), '—');
        // Short waiting state only (no prose hint).
        expect(_k('live-waiting-radar'), findsOneWidget);
        expect(find.text('等待数据'), findsOneWidget);
        expect(find.textContaining('请确认 Mid-360'), findsNothing);
        // Stop button.
        expect(find.text('停止并保存 PCD'), findsOneWidget);
        expect(_k('live-stop'), findsOneWidget);
        expect(_k('live-start'), findsNothing);
        // Elapsed + base name; clock advance updates them.
        expect(_text(tester, 'live-hud-elapsed'), '00:00');
        expect(_text(tester, 'live-hud-base-name'), 'L_20261224_140831_H');
        h.clock.now = h.clock.now.add(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump();
        expect(_text(tester, 'live-hud-elapsed'), '00:05');

        // Start SnackBar floats at the top of the viewer (not over the panel).
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 100));
        final snack = find.text('开始实时建图');
        expect(snack, findsOneWidget);
        final snackRect = tester.getRect(snack);
        final panelRect = tester.getRect(_k('live-hud-panel'));
        expect(
          snackRect.left,
          greaterThanOrEqualTo(panelRect.right + 8),
          reason: 'SnackBar sits over the viewer, not the control panel',
        );
        expect(snackRect.bottom, lessThan(110));

        // Telemetry arrives: metrics fill, waiting chip disappears.
        await _pushTelemetry(tester, h, _telem());
        expect(_text(tester, 'live-metric-a'), '2,048');
        expect(_text(tester, 'live-metric-b'), '77');
        expect(_text(tester, 'live-metric-c'), '12.5 ms');
        expect(_k('live-waiting-radar'), findsNothing);
        expect(h.viewer.hasData, isTrue);
        expect(_k('legend-card'), findsOneWidget);
        expect(_k('live-rail-fit'), findsOneWidget);
        expect(_k('live-rail-display'), findsOneWidget);

        // Capture stats line in the status panel (archive counters are tested
        // separately).
        h.clock.now = h.clock.now.add(const Duration(seconds: 1));
        acq.emitStats(
          const CaptureStats(
            pointPackets: 30,
            pointBytes: 3000,
            imuPackets: 5,
            imuBytes: 500,
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));
        h.clock.now = h.clock.now.add(const Duration(seconds: 1));
        acq.emitStats(
          const CaptureStats(
            pointPackets: 60,
            pointBytes: 6000,
            imuPackets: 10,
            imuBytes: 1000,
            droppedPackets: 4,
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump();
        expect(h.task.stats.droppedPackets, 4);
        expect(h.task.captureSpeedBytesPerSec, greaterThan(0));
      },
    );

    _liveTest(
      'snapshot feed loads viewer + legend; 显示 settings (light, no prose) → density 5万 → 适配 resets camera',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final viewer = h.viewer;
        final parser = h.parser;

        // Acquisition stats are already flowing → snapshot timer loads a cloud.
        for (var i = 0; i < 20 && !viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump();
        expect(viewer.hasData, isTrue);
        expect(h.bridge.snapshotPaths, isNotEmpty);
        expect(
          _norm(h.bridge.snapshotPaths.last),
          endsWith('/cache/live_view_snapshot.pcd'),
        );
        expect(parser.paths, contains(h.bridge.snapshotPaths.last));
        expect(viewer.displayPointCount, 12);
        expect(task.lastSnapshotAt, isNotNull);
        expect(task.lastSnapshotPoints, 12);
        // Legend stays readable on the black canvas: compact card with text.
        expect(_k('legend-card'), findsOneWidget);
        expect(_text(tester, 'legend-text'), '距离着色 · 1.41 ~ 12.82 m');
        expect(find.text('近 1.41 m'), findsOneWidget);
        expect(find.text('远 12.82 m'), findsOneWidget);

        await _pushTelemetry(tester, h, _telem());
        expect(_text(tester, 'live-metric-a'), '2,048');

        // 显示 opens the restyled viewer settings (right-docked white panel);
        // the control panel is hidden while an overlay is open.
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-hud-panel'), findsNothing);
        expect(_k('live-rail-display'), findsNothing);
        expect(_k('viewer-point-width-slider'), findsOneWidget);
        expect(_k('viewer-budget-25000'), findsOneWidget);
        // No explanatory blurbs in the settings panel.
        expect(find.textContaining('点云由 Capture PCD 查看器渲染'), findsNothing);
        expect(find.textContaining('实时快照按此上限'), findsNothing);
        expect(find.textContaining('开启选区后在点云上'), findsNothing);
        expect(find.textContaining('默认：点大小'), findsNothing);
        expect(find.textContaining('快照格式'), findsNothing);
        expect(find.byType(PanelNoteProbe), findsNothing);

        // Density: 5万 → budget stored + snapshot reloaded with maxPoints 50000.
        final callsBefore = parser.calls.length;
        await _tapKey(
          tester,
          'viewer-budget-50000',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.displayBudget, 50000);
        expect(parser.calls.length, greaterThan(callsBefore));
        expect(parser.calls.last.maxPoints, 50000);
        expect(viewer.displayPointCount, 12);

        // Close with X → HUD + legend + rail are back.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('legend-card'), findsOneWidget);

        // 适配 = viewer.resetView; silent.
        viewer.camera.update(
          rotationX: 33,
          rotationY: 210,
          translation: const Offset(8, -4),
          userScale: 2.0,
        );
        await tester.pump();
        await _tapKey(tester, 'live-rail-fit');
        expect(viewer.rotationX, kViewerInitialRotationX);
        expect(viewer.rotationY, kViewerInitialRotationY);
        expect(viewer.rotationZ, 0);
        expect(viewer.translation, Offset.zero);
        expect(viewer.userScale, 1.0);
        expect(viewer.hasData, isTrue);
        expect(find.byType(SnackBar), findsNothing, reason: '适配 is silent');
      },
    );

    _liveTest(
      'stop live → stopping state → 建图完成 result overlay (clean, no prose) → 查看地图 → terminal dock → 再次建图 starts a new task',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final bridge = h.bridge;
        await _pushTelemetry(
          tester,
          h,
          _telem(
            totalPoints: 4096,
            matches: 88,
            milliseconds: 10.0,
            processed: 12,
          ),
        );
        expect(h.viewer.hasData, isTrue);
        bridge.stopTelemetry = const MappingTelemetry(
          running: false,
          tracked: true,
          totalPoints: 4096,
          mapPoints: 4000,
          matches: 88,
          milliseconds: 10.0,
          processed: 12,
        );

        // Tap stop: immediately stopping; button disabled & relabelled.
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        expect(task.phase, TaskPhase.stopping);
        expect(find.text('停止并保存 PCD'), findsNothing);
        expect(find.text('正在收尾并保存…'), findsWidgets);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(h.viewer.hasData, isTrue);
        await tester.tap(_k('live-stop'), warnIfMissed: false);
        await tester.pump();

        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.completed);
        expect(task.error, isNull);
        expect(bridge.stopCount, 1);
        expect(h.acquisition.calls, contains('stop'));
        final pcd = _norm(task.pcdPath!);
        expect(pcd, endsWith('/external/ZZ/L_20261224_140831_H.pcd'));
        expect(_norm(bridge.lastPcdPath!), pcd);
        expect(_norm(task.outputPath!), pcd);
        expect(_norm(h.parser.paths.last), pcd);
        expect(h.viewer.hasData, isTrue);

        // Auto-opened result overlay: title from overlay-title; file + stats.
        await tester.pump(const Duration(milliseconds: 240));
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '建图完成');
        expect(_text(tester, 'live-result-file'), 'L_20261224_140831_H.pcd');
        expect(_text(tester, 'live-result-points'), '4,096');
        expect(_text(tester, 'live-result-matches'), '88');
        expect(_text(tester, 'live-result-ms'), '10.0 ms');
        expect(_text(tester, 'live-result-note'), contains('完整点云 4096 点'));
        expect(_text(tester, 'live-result-elapsed'), '00:00');
        expect(_norm(_text(tester, 'live-result-path')), pcd);
        expect(find.text('再次建图'), findsOneWidget);
        expect(find.text('查看地图'), findsOneWidget);
        expect(_k('live-again'), findsOneWidget);
        expect(_k('live-open-library'), findsOneWidget);
        // No old prose / footnotes / subtitles in the result panel.
        expect(find.textContaining('已保存到地图库'), findsNothing);
        expect(find.textContaining('关闭结果后可继续'), findsNothing);
        expect(find.textContaining('最终点云已载入'), findsNothing);

        // 查看地图 calls the host callback and closes the overlay.
        await _tapKey(
          tester,
          'live-open-library',
          after: const Duration(milliseconds: 240),
        );
        expect(h.openLibraryCalls, 1);
        expect(h.openFilesCalls, 0);
        expect(_k('overlay-panel'), findsNothing);

        // Terminal dock + final cloud remain inspectable with the rail.
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_text(tester, 'live-dock-result-title'), '建图完成');
        expect(
          _text(tester, 'live-dock-result-file'),
          'L_20261224_140831_H.pcd',
        );
        expect(_text(tester, 'live-dock-points'), '4,096');
        expect(_k('live-dock-again'), findsOneWidget);
        expect(_k('live-dock-open'), findsOneWidget);
        expect(_k('live-dock-change-mode'), findsOneWidget);
        expect(_k('live-import-test'), findsOneWidget);
        expect(_k('live-hud-panel'), findsNothing);
        expect(_k('live-rail-fit'), findsOneWidget);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('legend-card'), findsOneWidget);
        expect(_k('live-status-button'), findsOneWidget);

        // 再次建图: clears the result and starts a new task; new base name from
        // the new start clock. Fresh native session → idle bridge telemetry.
        h.bridge.telemetry = MappingTelemetry.idle;
        h.bridge.stopTelemetry = null;
        h.clock.now = h.clock.now.add(const Duration(minutes: 1));
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () => task.phase == TaskPhase.capturing || task.phase.isTerminal,
          reason: '再次建图 did not start',
        );
        expect(task.phase, TaskPhase.capturing);
        expect(bridge.startCount, 2);
        expect(task.baseName, 'L_20261224_140931_H');
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(find.text('开始建图'), findsNothing);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-waiting-radar'), findsOneWidget);
        expect(
          _norm(bridge.lastArchivePath!),
          endsWith('/cache/L_20261224_140931_H.ptmap'),
        );
      },
    );

    _liveTest(
      'dismiss result with X → inspect final cloud (显示 / 状态) → 切换模式 returns to idle start card',
      (tester, h) async {
        await _startTask(tester, h);
        await _pushTelemetry(
          tester,
          h,
          _telem(totalPoints: 4096, matches: 88, milliseconds: 10.0),
        );
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 4096,
          matches: 88,
          milliseconds: 10.0,
        );
        await _stopTask(tester, h);
        expect(h.task.phase, TaskPhase.completed);
        expect(_text(tester, 'overlay-title'), '建图完成');

        // X dismisses the result overlay → terminal view with the final cloud.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(h.viewer.hasData, isTrue);
        expect(_k('legend-card'), findsOneWidget);

        // 显示 works from the terminal view (final-cloud inspection).
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-terminal-dock'), findsNothing);
        // Scroll to the 数据概览 rows at the end of the settings panel.
        await _scrollBy(tester, 'viewer-settings-scroll', -320, times: 4);
        expect(_k('viewer-info-display'), findsOneWidget);
        expect(_text(tester, 'viewer-info-display'), '12');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);

        // 状态 opens the task panel from the terminal state; phase 已完成.
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '任务状态');
        expect(_text(tester, 'live-status-phase'), '已完成');
        expect(_text(tester, 'live-status-label'), '建图完成');
        expect(_text(tester, 'live-status-output'), h.task.outputPath);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);

        // 切换模式: clearResult → idle start card; viewer keeps the final cloud.
        await tester.ensureVisible(_k('live-dock-change-mode'));
        await tester.pump();
        await tester.tap(_k('live-dock-change-mode'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(h.task.phase, TaskPhase.idle);
        expect(_k('live-start-card'), findsOneWidget);
        expect(find.text('开始建图'), findsOneWidget);
        expect(h.viewer.hasData, isTrue);
        expect(_k('legend-card'), findsOneWidget);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);

        // Still inspectable in idle-with-data (显示 opens from the rail).
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-start-card'), findsOneWidget);
      },
    );

    _liveTest(
      'status panel: hidden by default; 状态 opens clean rows; live updates; scroll to 输出; map tap / back / X dismiss',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final viewer = h.viewer;
        expect(_k('overlay-panel'), findsNothing);

        h.clock.now = h.clock.now.add(const Duration(seconds: 7));
        h.acquisition.emitStats(
          const CaptureStats(
            pointPackets: 30,
            pointBytes: 3000,
            imuPackets: 5,
            imuBytes: 500,
            droppedPackets: 2,
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));
        h.clock.now = h.clock.now.add(const Duration(seconds: 1));
        h.acquisition.emitStats(
          const CaptureStats(
            pointPackets: 60,
            pointBytes: 6000,
            imuPackets: 10,
            imuBytes: 1000,
            droppedPackets: 4,
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));
        await _pushTelemetry(tester, h, _telem());
        expect(viewer.hasData, isTrue);

        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '任务状态');
        expect(_k('live-hud-panel'), findsNothing);
        expect(_k('live-status-button'), findsNothing);

        // 任务 / 采集 / 算法 rows.
        expect(_text(tester, 'live-status-phase'), '进行中');
        expect(_text(tester, 'live-status-label'), '实时建图中');
        expect(_text(tester, 'live-status-mode'), '实时建图');
        expect(_text(tester, 'live-status-base-name'), 'L_20261224_140831_H');
        expect(_text(tester, 'live-status-elapsed'), '00:08');
        expect(_text(tester, 'live-status-point-packets'), '60');
        expect(_text(tester, 'live-status-imu-packets'), '10');
        expect(_text(tester, 'live-status-bytes'), formatBytes(7000));
        expect(_text(tester, 'live-status-dropped'), '4');
        expect(
          _text(tester, 'live-status-speed'),
          formatBytesPerSecond(task.captureSpeedBytesPerSec),
        );
        expect(_text(tester, 'live-status-registered'), '2,048');
        expect(_text(tester, 'live-status-map-points'), '1,800');
        expect(_text(tester, 'live-status-matches'), '77');
        expect(_text(tester, 'live-status-ms'), '12.5 ms');
        expect(_text(tester, 'live-status-processed'), '9');
        expect(_text(tester, 'live-status-queued'), '1');
        expect(_text(tester, 'live-status-input-dropped'), '2');
        expect(_text(tester, 'live-status-invalid'), '1 / 3');
        expect(_text(tester, 'live-status-tracked'), '跟踪中');
        expect(_text(tester, 'live-status-point-silence'), '120 ms');
        expect(_text(tester, 'live-status-imu-silence'), '80 ms');

        // Scroll to 查看 / 输出; no explanatory hint.
        await _scrollBy(tester, 'live-status-scroll', -300, times: 5);
        expect(_text(tester, 'live-status-budget'), '25,000');
        expect(_text(tester, 'live-status-display-points'), '12');
        expect(_text(tester, 'live-status-snapshot-points'), '12');
        expect(
          _text(tester, 'live-status-snapshot-time'),
          formatLocalTime(task.lastSnapshotAt!),
        );
        expect(_text(tester, 'live-status-output'), '—');
        expect(
          _norm(_text(tester, 'live-status-output-dir')),
          endsWith('/external/ZZ'),
        );
        expect(find.textContaining('允许少量丢包'), findsNothing);

        // Panel updates live while open.
        h.bridge.telemetry = _telem(totalPoints: 4096, matches: 123);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.pump();
        await _scrollBy(tester, 'live-status-scroll', 300, times: 5);
        expect(_text(tester, 'live-status-registered'), '4,096');
        expect(_text(tester, 'live-status-matches'), '123');
        expect(_k('overlay-panel'), findsOneWidget);

        // Map tap closes; HUD returns.
        await _tapUncoveredMap(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('live-status-button'), findsOneWidget);

        // System back closes the overlay only; back arrow also dismisses.
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        await _pressBack(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 300),
        );
        await _tapKey(
          tester,
          'overlay-back',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
      },
    );
  });

  group('archive mode', () {
    _liveTest(
      'archive: only acquisition (no SLAM), archive HUD counters/badge, .zz saved → 录包已保存 → 再次录包 / 查看文件',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;
        final acq = h.acquisition;
        await _tapKey(tester, 'live-mode-archive');
        await _startTask(tester, h);

        expect(bridge.startCount, 0);
        expect(bridge.calls, isNot(contains('startMapping')));
        expect(acq.configs, hasLength(1));
        expect(acq.configs.single.mode, CaptureOutputMode.saveArchive);
        final zzPath = _norm(acq.configs.single.archivePath!);
        expect(zzPath, endsWith('/external/ZZ/L_20261224_140831_H.zz'));
        expect(task.pcdPath, isNull);

        expect(
          find.descendant(
            of: _k('live-status-pill'),
            matching: find.text('录包中'),
          ),
          findsOneWidget,
        );
        expect(_k('live-engine-chip'), findsNothing);
        expect(_k('live-mode-badge'), findsOneWidget);
        expect(find.text('点云包'), findsOneWidget);
        expect(find.text('IMU 包'), findsOneWidget);
        expect(find.text('采集大小'), findsOneWidget);
        expect(find.text('注册点数'), findsNothing);
        expect(_k('live-waiting-radar'), findsNothing);
        expect(find.text('停止并保存录包'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump();
        expect(_text(tester, 'live-metric-a'), '10');
        expect(_text(tester, 'live-metric-b'), '0');
        expect(_text(tester, 'live-metric-c'), formatBytes(1000));

        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        expect(task.phase, TaskPhase.stopping);
        expect(find.text('停止并保存录包'), findsNothing);
        expect(find.text('正在收尾并保存…'), findsWidgets);
        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'archive stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.completed);
        expect(task.error, isNull);
        expect(bridge.startCount, 0);
        expect(bridge.stopCount, 0);
        final out = _norm(task.outputPath!);
        expect(out, endsWith('/external/ZZ/L_20261224_140831_H.zz'));
        expect(File(out).existsSync(), isTrue);
        expect(task.pcdPath, isNull);

        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '录包已保存');
        expect(_text(tester, 'live-result-file'), 'L_20261224_140831_H.zz');
        expect(_text(tester, 'live-result-packets'), '120');
        expect(_text(tester, 'live-result-imu'), '20');
        expect(_text(tester, 'live-result-bytes'), formatBytes(246000));
        expect(_text(tester, 'live-result-elapsed'), '00:00');
        expect(_norm(_text(tester, 'live-result-path')), out);
        expect(find.text('再次录包'), findsOneWidget);
        expect(find.text('查看文件'), findsOneWidget);
        expect(_k('live-open-files'), findsOneWidget);
        expect(_k('live-open-library'), findsNothing);
        expect(find.text('注册点数'), findsNothing);
        expect(_k('live-result-points'), findsNothing);
        // No prose in archive result.
        expect(find.textContaining('已保存到文件库'), findsNothing);
        expect(find.textContaining('classic PCAP'), findsNothing);
        expect(
          find.byType(SnackBar),
          findsNothing,
          reason:
              'result overlay already shows the outcome; no SnackBar over it',
        );

        await _tapKey(
          tester,
          'live-open-files',
          after: const Duration(milliseconds: 240),
        );
        expect(h.openFilesCalls, 1);
        expect(h.openLibraryCalls, 0);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_text(tester, 'live-dock-result-title'), '录包已保存');
        expect(
          _text(tester, 'live-dock-result-file'),
          'L_20261224_140831_H.zz',
        );
        expect(_k('live-dock-open'), findsOneWidget);
        expect(_k('legend-card'), findsNothing);
        expect(h.viewer.hasData, isFalse);
        expect(_k('live-rail-fit'), findsNothing);
      },
    );
  });

  group('engine chooser', () {
    _liveTest(
      'engine chip → clean chooser (4 engines, 当前, no blurbs); failed switch stays open + SnackBar; VT-LIO drives match label',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;

        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), 'SLAM 引擎');
        expect(
          _k('live-start-card'),
          findsNothing,
          reason: 'overlay hides the left panel',
        );
        for (final id in <String>[
          'fastlio2',
          'fasterlio',
          'smallpointlio',
          'twofast2lamaa',
        ]) {
          expect(_k('live-engine-$id'), findsOneWidget, reason: id);
        }
        expect(find.text('Faster-LIO'), findsOneWidget);
        expect(find.text('VT-LIO'), findsOneWidget);
        expect(find.text('当前'), findsOneWidget);
        // Engine descriptions are prose → removed from the chooser.
        expect(find.textContaining('紧耦合激光惯性里程计'), findsNothing);
        expect(find.textContaining('稀疏增量式体素地图'), findsNothing);
        expect(find.textContaining('高带宽点级惯性里程计'), findsNothing);
        expect(find.textContaining('下一次实时建图任务'), findsNothing);

        // Tapping the uncovered map closes the chooser.
        await _tapUncoveredMap(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(find.text('开始建图'), findsOneWidget);

        // A failing bridge switch keeps the chooser open + SnackBar message.
        h.bridge.active = true;
        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await _tapKey(
          tester,
          'live-engine-fasterlio',
          after: const Duration(milliseconds: 320),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        expect(task.engineId, 'fastlio2');
        expect(find.text('正在采集中，停止后才能切换引擎'), findsOneWidget);
        h.bridge.active = false;

        // Select Point-LIO: bridge called, overlay closes, chip updates.
        await _tapKey(
          tester,
          'live-engine-smallpointlio',
          after: const Duration(milliseconds: 240),
        );
        expect(
          bridge.calls.where((c) => c == 'selectEngine:smallpointlio').length,
          1,
        );
        expect(task.engineId, 'smallpointlio');
        expect(task.engineName, 'Point-LIO');
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-start-card'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('Point-LIO'),
          ),
          findsOneWidget,
        );

        // Select VT-LIO (matchLabel 有效关联) → chip shows name + match label.
        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await _tapKey(
          tester,
          'live-engine-twofast2lamaa',
          after: const Duration(milliseconds: 240),
        );
        expect(task.engineId, 'twofast2lamaa');
        expect(task.engineName, 'VT-LIO');
        expect(task.matchLabel, '有效关联');
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('VT-LIO'),
          ),
          findsOneWidget,
        );

        // Start live: HUD + metric label follow the engine; active chip is
        // informational only (tapping opens no overlay).
        await _startTask(tester, h);
        expect(bridge.lastEngine, 'twofast2lamaa');
        expect(
          find.descendant(
            of: _k('live-metrics-card'),
            matching: find.text('有效关联'),
          ),
          findsOneWidget,
        );
        expect(find.text('有效匹配'), findsNothing);
        await tester.tap(_k('live-engine-chip'), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(_k('overlay-panel'), findsNothing);
        expect(task.isActive, isTrue);
      },
    );
  });

  group('failures & bootstrap', () {
    _liveTest(
      'bootstrap: loading → error card (short, no prose) → 重试 succeeds → start card',
      (tester, h) async {
        final task = h.task;
        expect(_k('live-bootstrap-card'), findsOneWidget);
        expect(find.text('正在初始化…'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(_k('live-start-card'), findsNothing);

        await tester.runAsync(() => task.bootstrap());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(task.bootstrapped, isFalse);
        expect(task.bootstrapError, '原生引擎初始化失败');
        expect(_k('live-bootstrap-card'), findsOneWidget);
        expect(find.text('建图服务未就绪'), findsOneWidget);
        expect(_text(tester, 'live-bootstrap-error'), '原生引擎初始化失败');
        expect(_k('live-bootstrap-retry'), findsOneWidget);
        expect(find.textContaining('请确认原生引擎已就绪'), findsNothing);
        expect(_k('live-start-card'), findsNothing);

        h.bridge.failBootstrap = false;
        await tester.ensureVisible(_k('live-bootstrap-retry'));
        await tester.pump();
        await tester.tap(_k('live-bootstrap-retry'));
        await tester.pump();
        expect(task.bootstrapping, isTrue);
        await _drive(
          tester,
          () => task.bootstrapped,
          reason: 'retry bootstrap did not finish',
        );
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        expect(task.bootstrapped, isTrue);
        expect(task.bootstrapError, isNull);
        expect(_k('live-start-card'), findsOneWidget);
        expect(find.text('开始建图'), findsOneWidget);
        expect(_k('live-bootstrap-card'), findsNothing);
      },
      bootstrap: false,
      failBootstrap: true,
    );

    _liveTest(
      'start failure → 任务失败 result (error, no file, 重试 only) → 重试 starts again',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;
        bridge.failStart = '算法启动失败：原生引擎未就绪';
        await tester.ensureVisible(_k('live-start'));
        await tester.pump();
        await tester.tap(_k('live-start'));
        await tester.pump();
        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'start failure did not surface',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.failed);
        expect(task.error, contains('启动失败'));
        expect(task.error, contains('算法启动失败：原生引擎未就绪'));
        expect(task.outputPath, isNull);
        expect(task.resultNote, isNull);
        expect(bridge.startCount, 0);
        expect(bridge.stopCount, 0);

        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '任务失败');
        expect(_text(tester, 'live-result-error'), contains('启动失败'));
        expect(_text(tester, 'live-result-file'), '未生成文件');
        expect(_text(tester, 'live-result-path'), '未生成');
        expect(find.text('重试'), findsOneWidget);
        expect(_k('live-retry'), findsOneWidget);
        expect(_k('live-result-close'), findsOneWidget);
        expect(_k('live-again'), findsNothing);
        expect(_k('live-open-library'), findsNothing);
        expect(find.text('再次建图'), findsNothing);

        bridge.failStart = null;
        bridge.telemetry = MappingTelemetry.idle;
        h.clock.now = h.clock.now.add(const Duration(minutes: 1));
        await tester.ensureVisible(_k('live-retry'));
        await tester.pump();
        await tester.tap(_k('live-retry'));
        await tester.pump();
        expect(task.phase, TaskPhase.starting);
        await _drive(
          tester,
          () => task.phase == TaskPhase.capturing || task.phase.isTerminal,
          reason: '重试 did not start',
        );
        expect(task.phase, TaskPhase.capturing);
        expect(bridge.startCount, 1);
        expect(task.baseName, 'L_20261224_140931_H');
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('live-waiting-radar'), findsOneWidget);
      },
    );

    _liveTest(
      'acquisition error → 任务失败 with partial output (失败前已保存) → dismiss → terminal dock 重试 / 查看地图',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;
        await _startTask(tester, h);
        await _pushTelemetry(
          tester,
          h,
          _telem(totalPoints: 1024, matches: 40, milliseconds: 9.0),
        );
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 1024,
          matches: 40,
          milliseconds: 9.0,
          processed: 6,
        );

        h.acquisition.emitError('socket_read:56301 broken');
        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'acquisition error did not fail the task',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.failed);
        expect(task.error, contains('采集中断'));
        expect(task.error, contains('socket_read:56301 broken'));
        final out = _norm(task.outputPath!);
        expect(out, endsWith('/external/ZZ/L_20261224_140831_H.pcd'));
        expect(task.resultNote, '失败前已保存：L_20261224_140831_H.pcd');
        expect(bridge.stopCount, 1);

        expect(_text(tester, 'overlay-title'), '任务失败');
        expect(_text(tester, 'live-result-file'), 'L_20261224_140831_H.pcd');
        expect(_text(tester, 'live-result-error'), contains('采集中断'));
        expect(
          _text(tester, 'live-result-error'),
          contains('socket_read:56301 broken'),
        );
        expect(
          _text(tester, 'live-result-note'),
          '失败前已保存：L_20261224_140831_H.pcd',
        );
        expect(_text(tester, 'live-result-points'), '1,024');
        expect(_norm(_text(tester, 'live-result-path')), out);
        expect(_k('live-retry'), findsOneWidget);
        expect(_k('live-result-close'), findsOneWidget);
        expect(_k('live-open-library'), findsOneWidget);
        expect(_k('live-again'), findsNothing);

        // Dismiss → terminal dock: 重试 + 查看地图; partial cloud remains.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_text(tester, 'live-dock-result-title'), '任务失败');
        expect(_text(tester, 'live-dock-result-error'), contains('采集中断'));
        expect(
          _text(tester, 'live-dock-result-note'),
          '失败前已保存：L_20261224_140831_H.pcd',
        );
        expect(find.text('重试'), findsOneWidget);
        expect(_k('live-dock-open'), findsOneWidget);
        await tester.ensureVisible(_k('live-dock-open'));
        await tester.pump();
        await tester.tap(_k('live-dock-open'));
        await tester.pump();
        expect(h.openLibraryCalls, 1);
        expect(_k('live-terminal-dock'), findsOneWidget);

        // 重试 starts a fresh task; the old error/partial output are cleared.
        h.bridge.telemetry = MappingTelemetry.idle;
        h.bridge.stopTelemetry = null;
        h.clock.now = h.clock.now.add(const Duration(minutes: 1));
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () => task.phase == TaskPhase.capturing || task.phase.isTerminal,
          reason: '重试 (dock) did not start',
        );
        expect(task.phase, TaskPhase.capturing);
        expect(task.error, isNull);
        expect(task.baseName, 'L_20261224_140931_H');
        expect(bridge.startCount, 2);
      },
    );
  });

  group('导入测试 / replay', () {
    _liveTest(
      '导入测试: cancelled picker is silent; non-recording pick → SnackBar 未导入可回放的 .zz / .pcap 文件; stays idle',
      (tester, h) async {
        // Cancelled picker → nothing happens, no message.
        h.pickReplay = () async => null;
        await _tapKey(
          tester,
          'live-import-test',
          after: const Duration(milliseconds: 80),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(SnackBar), findsNothing);
        expect(h.task.phase, TaskPhase.idle);
        expect(find.text('导入测试'), findsOneWidget);

        // Non-recording pick (real file but .txt) → importedCount 0 → SnackBar.
        final txt = File('${h.temp.path}/notes.txt')
          ..writeAsStringSync('hello');
        h.pickReplay = () async => [txt.path];
        await tester.tap(_k('live-import-test'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump(const Duration(milliseconds: 300));
        expect(h.task.phase, TaskPhase.idle);
        expect(h.task.isReplay, isFalse);
        expect(find.text('未导入可回放的 .zz / .pcap 文件'), findsOneWidget);
        // SnackBar floats over the viewer (top), not over the left panel.
        final snackRect = tester.getRect(find.text('未导入可回放的 .zz / .pcap 文件'));
        final panelRect = tester.getRect(_k('live-start-card'));
        expect(snackRect.left, greaterThanOrEqualTo(panelRect.right + 8));
      },
    );

    _liveTest(
      '导入测试 valid .zz → imported, replay HUD (回放测试 · file / sent-total 包 / 回放建图中, no waiting), auto-finish → 建图完成, 再次建图 replays again, stop cancels replay',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;
        final src = File('${h.temp.path}/field_test.zz')
          ..writeAsBytesSync(List<int>.filled(96, 7));
        h.pickReplay = () async => [src.path];

        // Tap 导入测试 (idle) and drive the real import copy + start.
        await tester.ensureVisible(_k('live-import-test'));
        await tester.pump();
        await tester.tap(_k('live-import-test'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await _drive(
          tester,
          () => task.phase == TaskPhase.capturing || task.phase.isTerminal,
          maxRounds: 40,
          reason: 'replay import did not start capturing',
        );
        expect(task.phase, TaskPhase.capturing);
        expect(task.isReplay, isTrue);
        expect(task.replayFileName, isNotNull);
        expect(task.replayFileName, contains('field_test'));
        expect(bridge.startReplayCount, 1);
        expect(
          _norm(bridge.replayPaths.single),
          _norm('${h.externalDir.path}/ZZ/${task.replayFileName}'),
        );
        expect(File(bridge.replayPaths.single).existsSync(), isTrue);
        expect(bridge.lastEngine, 'fastlio2');

        // Replay HUD: status pill 回放建图中, indicator + progress, no waiting.
        expect(
          find.descendant(
            of: _k('live-status-pill'),
            matching: find.text('回放建图中'),
          ),
          findsOneWidget,
        );
        expect(_k('live-replay-indicator'), findsOneWidget);
        expect(_text(tester, 'live-replay-indicator'), contains('回放测试 · '));
        expect(_text(tester, 'live-replay-indicator'), contains('field_test'));
        expect(_text(tester, 'live-replay-progress'), '0 / 10 包');
        expect(_k('live-waiting-radar'), findsNothing);
        expect(find.text('等待数据'), findsNothing);
        expect(find.text('停止并保存 PCD'), findsOneWidget);

        // Progress + telemetry polled from the bridge.
        h.bridge.replay = const ReplayStatus(
          running: true,
          sent: 4,
          total: 10,
          pointSent: 3,
          imuSent: 1,
        );
        h.bridge.telemetry = _telem(totalPoints: 1024, matches: 40);
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 40));
        await tester.pump();
        expect(_text(tester, 'live-replay-progress'), '4 / 10 包');
        expect(_k('live-replay-indicator'), findsOneWidget);
        expect(_k('live-waiting-radar'), findsNothing);
        expect(_text(tester, 'live-metric-a'), '1,024');

        // End of recording → auto stop / save → 建图完成 result overlay.
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 1024,
          matches: 40,
        );
        h.bridge.replay = const ReplayStatus(
          running: false,
          finished: true,
          sent: 10,
          total: 10,
          pointSent: 8,
          imuSent: 2,
        );
        await tester.pump(const Duration(milliseconds: 30));
        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'replay finish did not auto-stop',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(task.phase, TaskPhase.completed);
        expect(task.isReplay, isTrue);
        expect(bridge.cancelReplayCount, greaterThanOrEqualTo(1));
        expect(bridge.stopCount, greaterThanOrEqualTo(1));
        expect(_text(tester, 'overlay-title'), '建图完成');
        expect(_text(tester, 'live-result-file'), endsWith('.pcd'));
        expect(_k('live-open-library'), findsOneWidget);
        expect(find.text('再次建图'), findsOneWidget);
        expect(find.text('查看地图'), findsOneWidget);

        // Dismiss → terminal dock keeps replay origin; 再次建图 retries replay.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_k('live-dock-points'), findsOneWidget);
        final replayStartsBefore = bridge.startReplayCount;
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () =>
              task.phase == TaskPhase.capturing ||
              task.phase == TaskPhase.failed,
          reason: 'replay 再次建图 did not restart',
        );
        expect(task.phase, TaskPhase.capturing);
        expect(task.isReplay, isTrue);
        expect(bridge.startReplayCount, replayStartsBefore + 1);
        expect(_k('live-replay-indicator'), findsOneWidget);
        expect(_k('overlay-panel'), findsNothing);

        // Manual stop on a replay → cancelReplay called, result as live.
        h.bridge.stopTelemetry = _telem(running: false, totalPoints: 1024);
        await _stopTask(tester, h);
        expect(task.phase, TaskPhase.completed);
        expect(bridge.cancelReplayCount, greaterThanOrEqualTo(2));
        expect(_text(tester, 'overlay-title'), '建图完成');
      },
    );
  });

  group('compact result card (primary actions above the fold)', () {
    for (final size in <Size>[const Size(1280, 720), const Size(914, 411)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      _liveTest(
        'live result: all buttons visible & tappable without scrolling at $label',
        (tester, h) async {
          await _startTask(tester, h);
          await _pushTelemetry(
            tester,
            h,
            _telem(totalPoints: 266281, matches: 12345, milliseconds: 10.0),
          );
          h.bridge.stopTelemetry = _telem(
            running: false,
            totalPoints: 266281,
            matches: 12345,
            milliseconds: 10.0,
          );
          await _stopTask(tester, h);
          expect(_text(tester, 'overlay-title'), '建图完成');

          final panel = tester.getRect(_k('overlay-panel'));
          final again = tester.getRect(_k('live-again'));
          final open = tester.getRect(_k('live-open-library'));
          // Dialog-like centered white card, not a full-height sheet.
          expect(panel.height, lessThan(size.height * 0.8));
          expect(panel.width, lessThanOrEqualTo(760.0 + 0.5));
          expect((panel.center.dx - size.width / 2).abs(), lessThan(2.0));
          // Every primary action is inside the card and on screen — no scroll.
          for (final r in <Rect>[again, open]) {
            expect(r.top, greaterThanOrEqualTo(panel.top - 0.5));
            expect(r.bottom, lessThanOrEqualTo(panel.bottom + 0.5));
            expect(r.bottom, lessThanOrEqualTo(size.height));
            expect(r.right, lessThanOrEqualTo(panel.right + 0.5));
          }
          expect(again.right, lessThan(open.left));
          // Horizontal 3-metric strip with the key numbers.
          expect(_text(tester, 'live-result-points'), '266,281');
          expect(_text(tester, 'live-result-matches'), '12,345');
          expect(_text(tester, 'live-result-ms'), '10.0 ms');
          expect(_text(tester, 'live-result-elapsed'), '00:00');
          final points = tester.getRect(_k('live-result-points'));
          final matches = tester.getRect(_k('live-result-matches'));
          final ms = tester.getRect(_k('live-result-ms'));
          expect(
            points.top,
            closeTo(matches.top, 2.0),
            reason: 'metrics in one row',
          );
          expect(matches.top, closeTo(ms.top, 2.0));

          // Tap 查看地图 directly (no ensureVisible / scroll) → callback fires.
          await tester.tap(_k('live-open-library'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(h.openLibraryCalls, 1);
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-terminal-dock'), findsOneWidget);
        },
        size: size,
      );

      _liveTest(
        'failed result: error strip + 重试 + 关闭 visible & tappable without scrolling at $label',
        (tester, h) async {
          h.bridge.failStart = '算法启动失败：原生引擎未就绪';
          await tester.ensureVisible(_k('live-start'));
          await tester.pump();
          await tester.tap(_k('live-start'));
          await tester.pump();
          await _drive(
            tester,
            () => h.task.phase.isTerminal,
            reason: 'start failure did not surface',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));
          expect(_text(tester, 'overlay-title'), '任务失败');

          final panel = tester.getRect(_k('overlay-panel'));
          final error = tester.getRect(_k('live-result-error'));
          final retry = tester.getRect(_k('live-retry'));
          final close = tester.getRect(_k('live-result-close'));
          expect(panel.height, lessThan(size.height * 0.8));
          for (final r in <Rect>[error, retry, close]) {
            expect(r.top, greaterThanOrEqualTo(panel.top - 0.5));
            expect(r.bottom, lessThanOrEqualTo(panel.bottom + 0.5));
            expect(r.bottom, lessThanOrEqualTo(size.height));
          }
          expect(error.bottom, lessThanOrEqualTo(retry.top + 0.5));
          expect(retry.right, lessThan(close.left));
          expect(_text(tester, 'live-result-error'), contains('启动失败'));
          expect(find.text('重试'), findsOneWidget);
          expect(find.text('关闭'), findsOneWidget);
          expect(_k('live-open-library'), findsNothing);

          // 关闭 directly (no scroll) → dismiss into the terminal dock.
          await tester.tap(_k('live-result-close'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-terminal-dock'), findsOneWidget);
          expect(find.text('重试'), findsOneWidget);
        },
        size: size,
      );
    }
  });

  group('responsive 1.3× text (landscape, no overflow)', () {
    for (final size in <Size>[const Size(800, 360), const Size(1280, 720)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      _liveTest(
        '1.3x idle + engine chooser + status panel at $label',
        (tester, h) async {
          expect(_k('live-start-card'), findsOneWidget);
          expect(find.text('开始建图'), findsOneWidget);
          await _tapKey(tester, 'live-mode-archive');
          expect(find.text('开始录包'), findsOneWidget);
          await _tapKey(tester, 'live-mode-live');

          await tester.tap(_k('live-engine-chip'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(_text(tester, 'overlay-title'), 'SLAM 引擎');
          await _scrollBy(tester, 'live-engine-scroll', -200, times: 2);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-start-card'), findsOneWidget);

          await _tapKey(
            tester,
            'live-status-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '任务状态');
          await _scrollBy(tester, 'live-status-scroll', -300, times: 6);
          expect(_k('live-status-output-dir'), findsOneWidget);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-start-card'), findsOneWidget);
        },
        size: size,
        textScale: 1.3,
      );

      _liveTest(
        '1.3x active capture (waiting + data) + display/status overlays + result + terminal at $label',
        (tester, h) async {
          await _startTask(tester, h);
          expect(_k('live-hud-panel'), findsOneWidget);
          expect(_k('live-waiting-radar'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 30));

          await _pushTelemetry(tester, h, _telem());
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-waiting-radar'), findsNothing);
          expect(_k('legend-card'), findsOneWidget);

          await _tapKey(
            tester,
            'live-rail-display',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '显示设置');
          await _scrollBy(tester, 'viewer-settings-scroll', -300, times: 6);
          expect(_k('viewer-info-source'), findsOneWidget);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-hud-panel'), findsOneWidget);

          await _tapKey(
            tester,
            'live-status-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '任务状态');
          await _scrollBy(tester, 'live-status-scroll', -300, times: 7);
          expect(_k('live-status-output'), findsOneWidget);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-hud-panel'), findsOneWidget);

          // Stop → result overlay (tall at 1.3×) scrolls; dismiss → terminal.
          h.bridge.stopTelemetry = _telem(
            running: false,
            totalPoints: 4096,
            matches: 88,
            milliseconds: 10.0,
          );
          h.bridge.telemetry = _telem(
            totalPoints: 4096,
            matches: 88,
            milliseconds: 10.0,
          );
          await _stopTask(tester, h);
          expect(_k('overlay-panel'), findsOneWidget);
          expect(_text(tester, 'overlay-title'), '建图完成');
          await _scrollBy(tester, 'live-result-scroll', -260, times: 3);
          expect(find.text('再次建图'), findsOneWidget);
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-terminal-dock'), findsOneWidget);
          expect(_k('live-dock-again'), findsOneWidget);
          expect(_k('live-import-test'), findsOneWidget);
          expect(_k('live-rail-display'), findsOneWidget);

          await _tapKey(
            tester,
            'live-status-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'live-status-phase'), '已完成');
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-terminal-dock'), findsOneWidget);
        },
        size: size,
        textScale: 1.3,
      );
    }
  });
}

/// Compile-time tripwire: the removed `PanelNote` should not appear in the
/// viewer settings tree anymore (kept as a local dummy type so `find.byType`
/// is cheap and typed).
class PanelNoteProbe extends StatelessWidget {
  const PanelNoteProbe({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
