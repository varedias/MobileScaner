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
// Self-contained fakes (no shared test-support imports except the in-memory
// PCD parser, which mirrors the real parser without touching files).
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
    version: '0.15.0',
    build: 24,
  );
}

class _FakeBridge implements MappingBridge {
  _FakeBridge({required this.bootstrapData});

  MappingBootstrap bootstrapData;
  MappingTelemetry telemetry = MappingTelemetry.idle;

  final List<String> calls = <String>[];
  final List<String> snapshotPaths = <String>[];
  int startCount = 0;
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
}

Finder _k(String key) => find.byKey(ValueKey<String>(key));

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_k(key)).data ?? '';

Future<_H> _setUp(
  WidgetTester tester, {
  Size size = const Size(360, 800),
  bool bootstrap = true,
  bool failBootstrap = false,
  bool withCallbacks = true,
  double textScale = 1.0,
  bool shell = false,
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
  await tester.binding.setSurfaceSize(size);
  if (textScale != 1.0) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
  }
  if (bootstrap) {
    // Real `Directory.create` inside bootstrap needs a real async zone; fake
    // async alone would never complete dart:io futures in testWidgets.
    await tester.runAsync(() => task.bootstrap());
    if (!failBootstrap) expect(task.bootstrapped, isTrue);
  }
  final page = LiveMappingPage(
    task: task,
    onOpenLibrary: withCallbacks ? () => h.openLibraryCalls++ : null,
    onOpenFiles: withCallbacks ? () => h.openFilesCalls++ : null,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPointTrailTheme(),
      debugShowCheckedModeBanner: false,
      // When [shell] is true, reproduce AppShell's structure: one root
      // Scaffold with a bottom navigation bar + SafeArea wrapping the page
      // (which has its own Scaffold). Used to verify single SnackBar
      // presentation in the root Scaffold and the dock/nav geometry.
      home: shell
          ? Scaffold(
              backgroundColor: Colors.black,
              body: SafeArea(bottom: false, child: page),
              bottomNavigationBar: const SizedBox(
                key: ValueKey<String>('fake-nav'),
                height: 64,
                child: ColoredBox(color: Color(0xFF0B1721)),
              ),
            )
          : page,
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
  await tester.binding.setSurfaceSize(null);
}

void _liveTest(
  String description,
  Future<void> Function(WidgetTester tester, _H h) body, {
  Size size = const Size(360, 800),
  bool bootstrap = true,
  bool failBootstrap = false,
  bool withCallbacks = true,
  double textScale = 1.0,
  bool shell = false,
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
        shell: shell,
      );
      await body(tester, h);
    } finally {
      if (h != null) await _tearDown(tester, h);
    }
  });
}

/// Alternates a short real-async delay (so real `dart:io` directory/file work
/// started by the controller can complete) with a fake `pump` (so the fake-zone
/// continuations, task timers and frames run). Stops as soon as [done] holds.
Future<void> _drive(
  WidgetTester tester,
  bool Function() done, {
  int maxRounds = 24,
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

/// Taps the start button and drives the task to `capturing`.
Future<void> _startTask(WidgetTester tester, _H h) async {
  await tester.ensureVisible(_k('live-start'));
  await tester.pump();
  await tester.tap(_k('live-start'));
  await tester.pump();
  expect(h.task.phase, TaskPhase.starting, reason: 'starts immediately');
  await _drive(
    tester,
    () => h.task.phase == TaskPhase.capturing || h.task.phase.isTerminal,
    reason: 'task did not start capturing',
  );
  expect(h.task.phase, TaskPhase.capturing);
  await tester.pump(const Duration(milliseconds: 25));
  await tester.pump();
}

/// Taps the stop button and drives the task to a terminal phase.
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
  await tester.pump(const Duration(milliseconds: 260));
  await tester.pump(const Duration(milliseconds: 40));
}

/// Lets a tap land and the 220 ms overlay entrance animation finish.
Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  Duration after = const Duration(milliseconds: 280),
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

/// Taps the uncovered map area (top-left, above every bottom/right overlay) to
/// dismiss the open overlay through the viewer's onTap callback.
Future<void> _tapUncoveredMap(WidgetTester tester) async {
  await tester.tapAt(const Offset(24, 100));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 260));
}

Future<void> _pressBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 260));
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

/// Pushes telemetry through the poll timer and waits for the snapshot timer to
/// load the fake cloud into the shared viewer.
Future<void> _pushTelemetry(
  WidgetTester tester,
  _H h,
  MappingTelemetry telemetry, {
  bool waitForCloud = true,
}) async {
  h.bridge.telemetry = telemetry;
  await tester.pump(const Duration(milliseconds: 30));
  await tester.pump();
  if (waitForCloud) {
    for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump();
  }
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

/// Lets a visible SnackBar finish its entrance, fire its 3 s timer and animate
/// out. Uses several short pumps because a single long `pump` only ticks an
/// animation once (the auto-dismiss timer starts when the entrance completes).
Future<void> _flushSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 150));
  for (var i = 0; i < 16 && find.byType(SnackBar).evaluate().isNotEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump();
}

void main() {
  group('idle & mode', () {
    _liveTest(
      'idle live mode: start card content, engine chip, wording, 状态 button; rail hidden without data',
      (tester, h) async {
        expect(find.text('PointTrail'), findsOneWidget);
        expect(_k('live-start-card'), findsOneWidget);
        expect(_text(tester, 'live-start-title'), '实时采集建图');
        final description = _text(tester, 'live-start-description');
        expect(description, contains('SLAM'));
        expect(description, contains('L_<采集开始时间>_H.pcd'));
        expect(description, contains('雷达数据直接进入 SLAM'));
        expect(_k('live-mode-live'), findsOneWidget);
        expect(_k('live-mode-archive'), findsOneWidget);
        expect(find.text('实时建图'), findsOneWidget);
        expect(find.text('保存录包'), findsOneWidget);
        expect(_k('live-engine-chip'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('FAST-LIO2'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text(' · 有效匹配'),
          ),
          findsOneWidget,
        );
        expect(find.text('SLAM 引擎'), findsOneWidget);
        expect(_k('live-start-note'), findsOneWidget);
        expect(find.textContaining('允许少量丢包'), findsOneWidget);
        // Primary start button text is exactly 开始建图 and enabled.
        expect(find.text('开始建图'), findsOneWidget);
        expect(_k('live-start'), findsOneWidget);
        // No active HUD / dock / rail while idle without data.
        expect(_k('live-status-pill'), findsNothing);
        expect(_k('live-controls'), findsNothing);
        expect(_k('live-rail-fit'), findsNothing);
        expect(_k('live-rail-display'), findsNothing);
        // 状态 button exists in the top row and opens the task panel.
        expect(_k('live-status-button'), findsOneWidget);
        expect(find.text('状态'), findsOneWidget);
        expect(h.task.mode, CaptureOutputMode.liveMapping);
        expect(h.task.phase, TaskPhase.idle);
        expect(h.task.viewer.hasData, isFalse);
      },
    );

    _liveTest(
      'idle: mode switch to 保存录包 updates title/description/start button & hides engine; switch back',
      (tester, h) async {
        await _tapKey(tester, 'live-mode-archive');
        expect(h.task.mode, CaptureOutputMode.saveArchive);
        expect(_text(tester, 'live-start-title'), '保存录包');
        final description = _text(tester, 'live-start-description');
        expect(description, contains('L_<采集开始时间>_H.zz'));
        expect(description, contains('classic PCAP'));
        expect(description, contains('不启动 SLAM'));
        expect(find.text('SLAM 不启动 · 仅采集落盘为录包'), findsOneWidget);
        expect(_k('live-engine-chip'), findsNothing);
        expect(find.text('开始录包'), findsOneWidget);
        expect(find.text('开始建图'), findsNothing);

        await _tapKey(tester, 'live-mode-live');
        expect(h.task.mode, CaptureOutputMode.liveMapping);
        expect(_text(tester, 'live-start-title'), '实时采集建图');
        expect(find.text('开始建图'), findsOneWidget);
        expect(_k('live-engine-chip'), findsOneWidget);
      },
    );
  });

  group('live mapping', () {
    _liveTest(
      'start live → bridge + acquisition wired, HUD waiting hint & placeholders, elapsed/name, SnackBar above dock',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final bridge = h.bridge;
        final acq = h.acquisition;

        // Native SLAM started with cache archive/trajectory + loopback ports.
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
        // Capture acquisition in live mode: radar ports → loopback forward ports.
        expect(acq.configs, hasLength(1));
        final cfg = acq.configs.single;
        expect(cfg.mode, CaptureOutputMode.liveMapping);
        expect(cfg.archivePath, isNull);
        expect(cfg.pointPort, kRadarPointPort);
        expect(cfg.imuPort, kRadarImuPort);
        expect(cfg.forwardPointPort, kEnginePointPort);
        expect(cfg.forwardImuPort, kEngineImuPort);
        expect(task.baseName, 'L_20261224_140831_H');

        // Active HUD: status pill, engine chip (informational), metrics placeholders.
        expect(
          find.descendant(
            of: _k('live-status-pill'),
            matching: find.text('实时建图中'),
          ),
          findsOneWidget,
        );
        expect(_k('live-engine-chip'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('FAST-LIO2'),
          ),
          findsOneWidget,
        );
        expect(find.text('注册点数'), findsOneWidget);
        expect(find.text('有效匹配'), findsOneWidget);
        expect(find.text('单帧耗时'), findsOneWidget);
        expect(_text(tester, 'live-metric-a'), '—');
        expect(_text(tester, 'live-metric-b'), '—');
        expect(_text(tester, 'live-metric-c'), '—');
        expect(find.text('停止并保存 PCD'), findsOneWidget);
        expect(_k('live-dock-mode'), findsOneWidget);

        // Waiting-for-radar hint: calm text, not an error.
        expect(_k('live-waiting-radar'), findsOneWidget);
        expect(find.text('等待雷达数据…请确认 Mid-360 已向本机推流'), findsOneWidget);
        expect(find.text('开始建图'), findsNothing);

        // Elapsed + task name in the HUD; bottom dock shows `模式 · 用时`.
        expect(_text(tester, 'live-hud-elapsed'), '00:00');
        expect(_text(tester, 'live-hud-base-name'), 'L_20261224_140831_H');
        expect(_text(tester, 'live-dock-mode'), '实时建图 · 00:00');
        h.clock.now = h.clock.now.add(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump();
        expect(_text(tester, 'live-hud-elapsed'), '00:05');
        expect(_text(tester, 'live-dock-mode'), '实时建图 · 00:05');

        // Start SnackBar is visible above the bottom dock (not covering it).
        await tester.pump(const Duration(milliseconds: 360));
        final snack = find.text('开始实时建图');
        expect(snack, findsOneWidget);
        final snackRect = tester.getRect(snack);
        final controlsRect = tester.getRect(_k('live-controls'));
        expect(
          controlsRect.top - snackRect.bottom,
          greaterThan(6),
          reason: 'SnackBar should float above the stop dock',
        );
        expect(snackRect.top, greaterThanOrEqualTo(0));

        // Telemetry arrives: metrics fill in, waiting hint disappears.
        await _pushTelemetry(tester, h, _telem());
        expect(_text(tester, 'live-metric-a'), '2,048');
        expect(_text(tester, 'live-metric-b'), '77');
        expect(_text(tester, 'live-metric-c'), '12.5 ms');
        expect(_k('live-waiting-radar'), findsNothing);

        // Capture stats line: packets / bytes / speed.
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
        final statsText = tester
            .widgetList<Text>(
              find.descendant(
                of: _k('live-stats'),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data ?? '')
            .join(' ');
        expect(statsText, contains('点云包 60'));
        expect(statsText, contains('IMU 包 10'));
        expect(statsText, contains(formatBytes(7000)));
        expect(
          statsText,
          contains(formatBytesPerSecond(h.task.captureSpeedBytesPerSec)),
        );
        expect(h.task.captureSpeedBytesPerSec, greaterThan(0));
        expect(h.task.stats.droppedPackets, 4);
      },
    );

    _liveTest(
      'snapshot feed loads the shared viewer cloud + legend; display settings overlay (density), adapt reset',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final viewer = h.viewer;
        final parser = h.parser;
        // Acquisition stats are already flowing (the fake emits an initial
        // stats snapshot at start), so the controller's snapshot timer loads a
        // first cloud even before the first telemetry poll.
        for (var i = 0; i < 20 && !viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump();
        expect(viewer.hasData, isTrue);
        expect(h.bridge.snapshotPaths, isNotEmpty);
        final snapshotPath = h.bridge.snapshotPaths.last;
        expect(_norm(snapshotPath), endsWith('/cache/live_view_snapshot.pcd'));
        expect(parser.paths, contains(snapshotPath));
        expect(viewer.displayPointCount, 12);
        expect(task.lastSnapshotAt, isNotNull);
        expect(task.lastSnapshotPoints, 12);

        // Viewer-driven legend above the dock.
        expect(_k('legend-card'), findsOneWidget);
        expect(_text(tester, 'legend-text'), '距离着色 · 1.41 ~ 12.82 m');
        expect(find.text('近 1.41 m'), findsOneWidget);
        expect(find.text('远 12.82 m'), findsOneWidget);

        // Telemetry poll fills the HUD and keeps the viewer cloud.
        await _pushTelemetry(tester, h, _telem(totalPoints: 2048, matches: 77));
        expect(_text(tester, 'live-metric-a'), '2,048');
        expect(_text(tester, 'live-metric-b'), '77');
        expect(_text(tester, 'live-metric-c'), '12.5 ms');
        expect(viewer.hasData, isTrue);
        expect(_k('live-waiting-radar'), findsNothing);
        // Right rail is available once there is data.
        expect(_k('live-rail-fit'), findsOneWidget);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(find.text('适配'), findsOneWidget);
        expect(find.text('显示'), findsOneWidget);

        // 显示 opens the shared viewer settings; HUD/dock/rail are hidden while
        // the overlay is open and the map stays visible / tappable.
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 320),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-controls'), findsNothing);
        expect(_k('live-status-button'), findsNothing);
        expect(_k('live-rail-display'), findsNothing);
        expect(_k('viewer-point-width-slider'), findsOneWidget);
        expect(_k('viewer-budget-25000'), findsOneWidget);

        // Density: switch the display budget to 5万 → budget stored + snapshot
        // reloaded with maxPoints 50000, camera/viewer data kept.
        final callsBefore = parser.calls.length;
        await _tapKey(
          tester,
          'viewer-budget-50000',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.displayBudget, 50000);
        expect(parser.calls.length, greaterThan(callsBefore));
        expect(parser.calls.last.maxPoints, 50000);
        expect(viewer.hasData, isTrue);
        expect(viewer.displayPointCount, 12);

        // Close via the overlay's close button → HUD + dock + legend are back.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-controls'), findsOneWidget);
        expect(_k('legend-card'), findsOneWidget);

        // Let the start SnackBar expire so the "适配 is silent" assertion below
        // is about the fit action and not about an earlier message.
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.byType(SnackBar), findsNothing);

        // 适配 = viewer.resetView: reset a rotated/zoomed camera and a picked pivot.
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
        expect(viewer.hasData, isTrue, reason: '适配 keeps the cloud');
        expect(find.byType(SnackBar), findsNothing, reason: '适配 is silent');
        expect(h.bridge.calls, isNot(contains('fit')));
      },
    );

    _liveTest(
      'stop live → stopping state → 建图完成 result (file, stats) → 查看地图 → terminal dock → 再次建图 starts a new task',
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

        // Tap stop: immediately enters stopping; button disabled & relabelled.
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        expect(task.phase, TaskPhase.stopping);
        expect(find.text('停止并保存 PCD'), findsNothing);
        expect(find.text('正在收尾并保存…'), findsWidgets);
        expect(
          _k('live-controls'),
          findsOneWidget,
          reason: 'viewer/HUD/dock stay visible while stopping',
        );
        expect(h.viewer.hasData, isTrue);
        // A second tap on the disabled stop button must not call the bridge twice.
        await tester.tap(_k('live-stop'), warnIfMissed: false);
        await tester.pump();

        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.completed);
        expect(task.error, isNull);
        expect(bridge.stopCount, 1);
        expect(h.acquisition.calls, contains('stop'));
        final pcd = _norm(task.pcdPath!);
        expect(pcd, endsWith('/external/ZZ/L_20261224_140831_H.pcd'));
        expect(_norm(bridge.lastPcdPath!), pcd);
        expect(_norm(task.outputPath!), pcd);
        expect(
          _norm(h.parser.paths.last),
          pcd,
          reason: 'final cloud reloaded into the shared viewer',
        );
        expect(h.viewer.hasData, isTrue);

        // Result overlay auto-opens; it is non-modal and dismissible.
        await tester.pump(const Duration(milliseconds: 260));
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
        expect(find.text('建图完成：L_20261224_140831_H.pcd'), findsOneWidget);

        // 查看地图 calls the host callback and closes the overlay.
        await _tapKey(
          tester,
          'live-open-library',
          after: const Duration(milliseconds: 260),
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
        expect(_k('live-dock-again'), findsOneWidget);
        expect(_k('live-dock-open'), findsOneWidget);
        expect(_k('live-dock-change-mode'), findsOneWidget);
        expect(_k('live-controls'), findsNothing);
        expect(_k('live-rail-fit'), findsOneWidget);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('legend-card'), findsOneWidget);
        expect(_k('live-status-button'), findsOneWidget);

        // 再次建图: clears the result and immediately starts a new task; the new
        // base name comes from the new start clock. The native runtime starts
        // from idle telemetry for the new session, so reset the fake bridge too.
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
        expect(_k('live-controls'), findsOneWidget);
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
      'dismiss result with X → inspect final cloud (显示/状态) → 切换模式 returns to idle start card',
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
          after: const Duration(milliseconds: 260),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(h.viewer.hasData, isTrue);
        expect(_k('legend-card'), findsOneWidget);

        // 显示 works in the terminal view (final cloud inspection).
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 320),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('viewer-info-display'), findsOneWidget);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);

        // 状态 opens the task panel in the terminal state; it reports 已完成.
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 320),
        );
        expect(_text(tester, 'overlay-title'), '任务状态');
        expect(_text(tester, 'live-status-phase'), '已完成');
        expect(_text(tester, 'live-status-label'), '建图完成');
        expect(_text(tester, 'live-status-output'), h.task.outputPath);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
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
        expect(
          h.viewer.hasData,
          isTrue,
          reason: 'clearResult keeps the viewer cloud',
        );
        expect(
          _k('legend-card'),
          findsOneWidget,
          reason: 'legend stays while the cleared cloud is shown',
        );
        expect(
          _k('live-rail-display'),
          findsOneWidget,
          reason: 'rail available when idle with data',
        );
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-controls'), findsNothing);

        // The cloud can still be inspected in idle-with-data (显示).
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 320),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('live-start-card'), findsOneWidget);
      },
    );

    _liveTest(
      'status panel: hidden by default; 状态 opens it; live values + live updates; scroll; map tap / back / close dismiss',
      (tester, h) async {
        await _startTask(tester, h);
        final task = h.task;
        final viewer = h.viewer;
        expect(_k('overlay-panel'), findsNothing);

        // Advance the clock so elapsed is non-zero, push telemetry + stats.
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

        await tester.ensureVisible(_k('live-status-button'));
        await tester.pump();
        await tester.tap(_k('live-status-button'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), '任务状态');
        // Overlay hides the HUD / dock / rail; the viewer stays visible around it.
        expect(_k('live-controls'), findsNothing);
        expect(_k('live-status-button'), findsNothing);
        expect(_k('live-rail-display'), findsNothing);

        // 任务 section.
        expect(_text(tester, 'live-status-phase'), '进行中');
        expect(_text(tester, 'live-status-label'), '实时建图中');
        expect(_text(tester, 'live-status-mode'), '实时建图');
        expect(_text(tester, 'live-status-base-name'), 'L_20261224_140831_H');
        expect(_text(tester, 'live-status-elapsed'), '00:08');
        // 采集 section.
        expect(_text(tester, 'live-status-point-packets'), '60');
        expect(_text(tester, 'live-status-imu-packets'), '10');
        expect(_text(tester, 'live-status-bytes'), formatBytes(7000));
        expect(_text(tester, 'live-status-dropped'), '4');
        expect(
          _text(tester, 'live-status-speed'),
          formatBytesPerSecond(task.captureSpeedBytesPerSec),
        );
        // 算法 section.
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

        // Scroll to the 查看 / 输出 sections.
        await _scrollBy(tester, 'live-status-scroll', -360, times: 3);
        expect(_k('live-status-budget'), findsOneWidget);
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

        // The panel updates live while it stays open: new telemetry polled.
        h.bridge.telemetry = _telem(totalPoints: 4096, matches: 123);
        await tester.pump(const Duration(milliseconds: 40));
        await tester.pump();
        await _scrollBy(tester, 'live-status-scroll', 360, times: 3);
        expect(_text(tester, 'live-status-registered'), '4,096');
        expect(_text(tester, 'live-status-matches'), '123');
        expect(_k('overlay-panel'), findsOneWidget);

        // Tap on the uncovered map closes it; HUD/dock return.
        await _tapUncoveredMap(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-controls'), findsOneWidget);
        expect(_k('live-status-button'), findsOneWidget);

        // System back also closes the overlay (and only the overlay).
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 320),
        );
        expect(_k('overlay-panel'), findsOneWidget);
        await _pressBack(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-controls'), findsOneWidget);

        // The back arrow and the X both dismiss.
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 320),
        );
        await _tapKey(
          tester,
          'overlay-back',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('overlay-panel'), findsNothing);
        await _tapKey(
          tester,
          'live-status-button',
          after: const Duration(milliseconds: 320),
        );
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-controls'), findsOneWidget);
      },
    );
  });

  group('archive mode', () {
    _liveTest(
      'start archive → only acquisition (no SLAM), HUD archive counters, stop saves .zz → 录包已保存 result → 查看文件',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;
        final acq = h.acquisition;
        await _tapKey(tester, 'live-mode-archive');
        await _startTask(tester, h);

        // SLAM is never started; acquisition writes the .zz directly.
        expect(bridge.startCount, 0);
        expect(bridge.calls, isNot(contains('startMapping')));
        expect(acq.configs, hasLength(1));
        expect(acq.configs.single.mode, CaptureOutputMode.saveArchive);
        final zzPath = _norm(acq.configs.single.archivePath!);
        expect(zzPath, endsWith('/external/ZZ/L_20261224_140831_H.zz'));
        expect(
          acq.configs.single.forwardPointPort,
          kEnginePointPort,
          reason: 'unused default kept',
        );
        expect(task.pcdPath, isNull);

        // Archive HUD: 录包中 pill, mode badge instead of engine chip, capture
        // counters instead of SLAM metrics, no waiting-for-radar hint.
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
        expect(_text(tester, 'live-dock-mode'), '保存录包 · 00:00');
        // Acquisition emitted an initial stats snapshot (10 packets / 1000 B).
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump();
        expect(_text(tester, 'live-metric-a'), '10');
        expect(_text(tester, 'live-metric-b'), '0');
        expect(_text(tester, 'live-metric-c'), formatBytes(1000));

        // Final stats are reflected after stop; stopping label for archive.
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
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.completed);
        expect(task.error, isNull);
        expect(bridge.startCount, 0);
        expect(bridge.stopCount, 0);
        final out = _norm(task.outputPath!);
        expect(out, endsWith('/external/ZZ/L_20261224_140831_H.zz'));
        expect(File(out).existsSync(), isTrue);
        expect(task.pcdPath, isNull);

        // Result overlay (auto-opened) for the saved archive.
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
        expect(
          await tester.textContainingAsync('录包已保存：L_20261224_140831_H.zz'),
          isNotNull,
        );
        // No live-mapping labels in the archive result.
        expect(find.text('注册点数'), findsNothing);
        expect(_k('live-result-points'), findsNothing);

        // 查看文件 calls the host callback and closes the overlay → terminal dock.
        await _tapKey(
          tester,
          'live-open-files',
          after: const Duration(milliseconds: 260),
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
        expect(
          _k('legend-card'),
          findsNothing,
          reason: 'archive mode never loads the viewer',
        );
        expect(h.viewer.hasData, isFalse);
      },
    );
  });

  group('engine chooser', () {
    _liveTest(
      'idle chip opens the chooser (4 engines, current badge); selecting Point-LIO closes & updates; VT-LIO drives the match label; active chip is informational',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;

        await tester.ensureVisible(_k('live-engine-chip'));
        await tester.pump();
        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(_k('overlay-panel'), findsOneWidget);
        expect(_text(tester, 'overlay-title'), 'SLAM 引擎');
        expect(find.byType(BottomSheet), findsNothing);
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
        expect(
          find.descendant(
            of: _k('live-engine-fastlio2'),
            matching: find.byIcon(Icons.check_circle_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text('当前'), findsOneWidget);

        // Tapping the uncovered map closes the chooser.
        await _tapUncoveredMap(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(find.text('开始建图'), findsOneWidget);

        // A failing bridge switch keeps the chooser open and surfaces the
        // controller's message as a SnackBar; the selection does not change.
        h.bridge.active = true;
        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        await _tapKey(
          tester,
          'live-engine-fasterlio',
          after: const Duration(milliseconds: 320),
        );
        expect(
          _k('overlay-panel'),
          findsOneWidget,
          reason: 'failed switch keeps the chooser open',
        );
        expect(task.engineId, 'fastlio2');
        expect(find.text('正在采集中，停止后才能切换引擎'), findsOneWidget);
        h.bridge.active = false;

        // Re-open and select Point-LIO: bridge called once, overlay closes, chip updates.
        await _tapKey(
          tester,
          'live-engine-smallpointlio',
          after: const Duration(milliseconds: 260),
        );
        expect(
          bridge.calls.where((c) => c == 'selectEngine:smallpointlio').length,
          1,
        );
        expect(task.engineId, 'smallpointlio');
        expect(task.engineName, 'Point-LIO');
        expect(task.matchLabel, '有效匹配');
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-start-card'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('Point-LIO'),
          ),
          findsOneWidget,
        );

        // Re-open: Point-LIO is current; tapping it again only closes.
        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        expect(
          find.descendant(
            of: _k('live-engine-smallpointlio'),
            matching: find.byIcon(Icons.check_circle_rounded),
          ),
          findsOneWidget,
        );
        final selectCallsBefore = bridge.calls
            .where((c) => c.startsWith('selectEngine:'))
            .length;
        await _tapKey(
          tester,
          'live-engine-smallpointlio',
          after: const Duration(milliseconds: 260),
        );
        expect(
          bridge.calls.where((c) => c.startsWith('selectEngine:')).length,
          selectCallsBefore,
        );
        expect(_k('overlay-panel'), findsNothing);

        // Choose VT-LIO (matchLabel 有效关联) → chip shows name + match label.
        await tester.tap(_k('live-engine-chip'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        await _tapKey(
          tester,
          'live-engine-twofast2lamaa',
          after: const Duration(milliseconds: 260),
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
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text(' · 有效关联'),
          ),
          findsOneWidget,
        );

        // Start live: HUD engine chip + metric label follow the selected engine.
        await _startTask(tester, h);
        expect(bridge.lastEngine, 'twofast2lamaa');
        expect(
          find.descendant(
            of: _k('live-engine-chip'),
            matching: find.text('VT-LIO'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _k('live-metrics-card'),
            matching: find.text('有效关联'),
          ),
          findsOneWidget,
        );
        expect(find.text('有效匹配'), findsNothing);
        // Active chip is informational only (disabled): tapping opens no overlay.
        await tester.tap(_k('live-engine-chip'), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(_k('overlay-panel'), findsNothing);
        expect(task.isActive, isTrue);
        expect(bridge.startCount, 1);
      },
    );
  });

  group('failures & bootstrap', () {
    _liveTest(
      'bootstrap: loading card → error card with retry → retry succeeds and reveals the start card',
      (tester, h) async {
        final task = h.task;
        expect(_k('live-bootstrap-card'), findsOneWidget);
        expect(find.text('正在启动实时建图服务…'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(_k('live-start-card'), findsNothing);

        // First bootstrap fails (bridge is configured to fail).
        await tester.runAsync(() => task.bootstrap());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(task.bootstrapped, isFalse);
        expect(task.bootstrapError, '原生引擎初始化失败');
        expect(_k('live-bootstrap-card'), findsOneWidget);
        expect(find.text('实时建图服务未就绪'), findsOneWidget);
        expect(_text(tester, 'live-bootstrap-error'), '原生引擎初始化失败');
        expect(_k('live-bootstrap-retry'), findsOneWidget);
        expect(_k('live-start-card'), findsNothing);

        // Retry (now succeeding): tap → bootstrapping → start card.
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
      'start failure → 任务失败 result (error + no file + 重试); 重试 starts the task again',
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
        await tester.pump(const Duration(milliseconds: 260));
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
        expect(_text(tester, 'live-result-elapsed'), '00:00');
        expect(find.text('重试'), findsOneWidget);
        expect(_k('live-retry'), findsOneWidget);
        expect(_k('live-again'), findsNothing);
        expect(_k('live-open-library'), findsNothing);
        expect(find.text('再次建图'), findsNothing);

        // 重试 → clearResult + startTask with the same mode; now it succeeds.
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
        expect(_k('live-controls'), findsOneWidget);
        expect(_k('live-waiting-radar'), findsOneWidget);
      },
    );

    _liveTest(
      'acquisition error mid-capture → 任务失败 with partial file note (失败前已保存) + 重试',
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

        // A fatal acquisition error makes the controller finish and save what it can.
        h.acquisition.emitError('socket_read:56301 broken');
        await _drive(
          tester,
          () => task.phase.isTerminal,
          reason: 'acquisition error did not fail the task',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump(const Duration(milliseconds: 40));

        expect(task.phase, TaskPhase.failed);
        expect(task.error, contains('采集中断'));
        expect(task.error, contains('socket_read:56301 broken'));
        final out = _norm(task.outputPath!);
        expect(out, endsWith('/external/ZZ/L_20261224_140831_H.pcd'));
        expect(task.pcdPath, isNotNull);
        expect(task.resultNote, '失败前已保存：L_20261224_140831_H.pcd');
        expect(bridge.stopCount, 1);
        expect(task.telemetry.totalPoints, 1024);

        // Result overlay: failure + error + partial output + 重试 + 查看地图.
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
        expect(_text(tester, 'live-result-matches'), '40');
        expect(_norm(_text(tester, 'live-result-path')), out);
        expect(find.text('重试'), findsOneWidget);
        expect(_k('live-retry'), findsOneWidget);
        expect(_k('live-again'), findsNothing);
        expect(_k('live-open-library'), findsOneWidget);

        // Dismissing the failed result reveals the terminal dock with 重试 / 查看地图.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_text(tester, 'live-dock-result-title'), '任务失败');
        expect(
          _text(tester, 'live-dock-result-file'),
          'L_20261224_140831_H.pcd',
        );
        expect(find.text('重试'), findsOneWidget);
        expect(_k('live-dock-open'), findsOneWidget);
        // 查看地图 still works from the terminal dock (partial cloud).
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

  group('viewer settings selection (live)', () {
    _liveTest(
      'display overlay selection: 开始选区 → draw on the live view → filter applies; 清除选区 restores the full cloud',
      (tester, h) async {
        final viewer = h.viewer;
        await _startTask(tester, h);
        await _pushTelemetry(tester, h, _telem());
        expect(viewer.hasData, isTrue);
        expect(viewer.displayPointCount, 12);
        expect(_k('live-rail-display'), findsOneWidget);

        // Open display settings from the rail, enable selection, close.
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 320),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('viewer-selection-clear'), findsNothing);
        await _tapKey(tester, 'viewer-selection-toggle');
        expect(viewer.selectionModeEnabled, isTrue);
        await tester.pump(const Duration(milliseconds: 360));
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-controls'), findsOneWidget);
        expect(viewer.selectionModeEnabled, isTrue);

        // Draw a small closed polygon around the projected centre-most point.
        final selected = await _drawSelectionBox(tester, h);
        // The viewer's SnackBar replaces the earlier selection-mode message;
        // let the old one animate out and the new one animate in.
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 100));
        expect(selected, greaterThan(0));
        expect(selected, lessThan(12));
        expect(viewer.hasSelection, isTrue);
        expect(viewer.renderedPointCount, selected);
        expect(viewer.selectionModeEnabled, isFalse);
        expect(find.text('选区完成：显示 $selected / 12 个点'), findsOneWidget);
        expect(_k('legend-card'), findsOneWidget);

        // Re-open display: clear button + summary appear, render count reflects the filter.
        // Let the selection SnackBar's 3 s timer fire, its exit animation run,
        // and the removal frame render (the SnackBar floats over the rail while
        // visible, so it must be gone before tapping the rail).
        await _flushSnackBars(tester);
        expect(find.byType(SnackBar), findsNothing);
        await _tapKey(
          tester,
          'live-rail-display',
          after: const Duration(milliseconds: 320),
        );
        await tester.ensureVisible(_k('viewer-selection-clear'));
        await tester.pump(const Duration(milliseconds: 80));
        expect(_k('viewer-selection-clear'), findsOneWidget);
        expect(_k('viewer-selection-summary'), findsOneWidget);
        expect(find.text('已筛选：显示 $selected / 12 点'), findsOneWidget);
        await tester.ensureVisible(_k('viewer-info-render'));
        await tester.pump(const Duration(milliseconds: 80));
        expect(_text(tester, 'viewer-info-display'), '12');
        expect(_text(tester, 'viewer-info-render'), '$selected');

        await _tapKey(
          tester,
          'viewer-selection-clear',
          after: const Duration(milliseconds: 380),
        );
        expect(viewer.hasSelection, isFalse);
        expect(viewer.renderedPointCount, 12);
        expect(_k('viewer-selection-clear'), findsNothing);
        expect(find.text('已取消选中，恢复全量显示'), findsOneWidget);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 260),
        );
        expect(_k('live-controls'), findsOneWidget);
        expect(viewer.renderedPointCount, 12);
      },
    );
  });

  group('AppShell integration', () {
    _liveTest(
      'inside AppShell structure (root Scaffold + SafeArea + bottom nav): single root SnackBar, dock above nav, result actions tappable',
      (tester, h) async {
        final task = h.task;
        await _startTask(tester, h);
        // The page uses its own Scaffold, nested in AppShell's root Scaffold;
        // ScaffoldMessenger must present the SnackBar only in the root one.
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text('开始实时建图'), findsOneWidget);
        final navRect = tester.getRect(_k('fake-nav'));
        // Measure the visible SnackBar content (the SnackBar widget's own rect
        // includes its bottom margin, which now spans up to the dock).
        final snackTextRect = tester.getRect(find.text('开始实时建图'));
        final controlsRect = tester.getRect(_k('live-controls'));
        expect(snackTextRect.bottom, lessThanOrEqualTo(navRect.top + 1));
        expect(
          controlsRect.bottom,
          lessThanOrEqualTo(navRect.top + 1),
          reason: 'stop dock stays above the bottom navigation bar',
        );
        expect(
          navRect.top - controlsRect.bottom,
          greaterThanOrEqualTo(8),
          reason: 'stop dock must not be covered by the nav bar',
        );
        expect(
          controlsRect.top - snackTextRect.bottom,
          greaterThanOrEqualTo(4),
          reason:
              'Start SnackBar floats above the stop dock (not over the stop button)',
        );

        // Stop from the shell layout → result overlay; its actions must be
        // hittable (not covered by the SnackBar rendered in the root Scaffold).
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
        expect(task.phase, TaskPhase.completed);
        expect(_text(tester, 'overlay-title'), '建图完成');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 150));
        final snackTexts = find.descendant(
          of: find.byType(SnackBar),
          matching: find.byType(Text),
        );
        if (snackTexts.evaluate().isNotEmpty) {
          final snack2 = tester.getRect(snackTexts.first);
          final panel = tester.getRect(_k('overlay-panel'));
          expect(
            snack2.bottom,
            lessThanOrEqualTo(panel.top + 1),
            reason:
                'completion SnackBar floats above the result panel, not over its buttons',
          );
        }
        final openRect = tester.getRect(_k('live-open-library'));
        final panelRect = tester.getRect(_k('overlay-panel'));
        expect(openRect.bottom, lessThanOrEqualTo(panelRect.bottom));
        await tester.tap(_k('live-open-library'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(
          h.openLibraryCalls,
          1,
          reason: 'result action tappable in AppShell layout',
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(
          tester.getRect(_k('live-terminal-dock')).bottom,
          lessThanOrEqualTo(navRect.top + 1),
        );
      },
      shell: true,
    );

    _liveTest(
      'inside AppShell structure: idle start card is fully visible above the nav bar and starts a live task',
      (tester, h) async {
        final navRect = tester.getRect(_k('fake-nav'));
        final cardRect = tester.getRect(_k('live-start-card'));
        expect(cardRect.top, greaterThanOrEqualTo(0));
        expect(cardRect.bottom, lessThanOrEqualTo(navRect.top + 1));
        expect(_k('live-start'), findsOneWidget);
        await _startTask(tester, h);
        expect(h.task.phase, TaskPhase.capturing);
        expect(_k('live-controls'), findsOneWidget);
      },
      shell: true,
    );
  });

  group('responsive layouts (1.3× text scale, no overflow)', () {
    for (final size in <Size>[const Size(360, 800), const Size(800, 360)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      _liveTest(
        '1.3x idle page + engine chooser + status panel fit at $label',
        (tester, h) async {
          expect(_k('live-start-card'), findsOneWidget);
          expect(find.text('开始建图'), findsOneWidget);
          // Mode switch still readable & tappable at 1.3×.
          await _tapKey(tester, 'live-mode-archive');
          expect(h.task.mode, CaptureOutputMode.saveArchive);
          expect(find.text('开始录包'), findsOneWidget);
          await _tapKey(tester, 'live-mode-live');

          // Engine chooser (from the idle card's engine row).
          await tester.ensureVisible(_k('live-engine-chip'));
          await tester.pump();
          await tester.tap(_k('live-engine-chip'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 320));
          expect(_text(tester, 'overlay-title'), 'SLAM 引擎');
          await _scrollBy(tester, 'live-engine-scroll', -220, times: 2);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 260),
          );
          expect(_k('live-start-card'), findsOneWidget);

          // Task status panel in idle: full content, scroll to the bottom.
          await _tapKey(
            tester,
            'live-status-button',
            after: const Duration(milliseconds: 320),
          );
          expect(_text(tester, 'overlay-title'), '任务状态');
          expect(_text(tester, 'live-status-phase'), '待机');
          await _scrollBy(tester, 'live-status-scroll', -320, times: 6);
          expect(_k('live-status-output-dir'), findsOneWidget);
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 260),
          );
          expect(_k('live-start-card'), findsOneWidget);
        },
        size: size,
        textScale: 1.3,
      );

      _liveTest(
        '1.3x active capture (waiting hint + legend + dock) + display/status overlays fit at $label',
        (tester, h) async {
          await _startTask(tester, h);
          expect(_k('live-controls'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
          // Waiting-for-radar state at 1.3× (before telemetry arrives).
          expect(_k('live-waiting-radar'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 30));

          await _pushTelemetry(tester, h, _telem());
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-waiting-radar'), findsNothing);
          expect(_k('legend-card'), findsOneWidget);
          expect(_k('live-rail-display'), findsOneWidget);

          // Display settings overlay: scroll through every section.
          await _tapKey(
            tester,
            'live-rail-display',
            after: const Duration(milliseconds: 320),
          );
          expect(_text(tester, 'overlay-title'), '显示设置');
          await _scrollBy(tester, 'viewer-settings-scroll', -340, times: 5);
          expect(_k('viewer-info-source'), findsOneWidget);
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 260),
          );
          expect(_k('live-controls'), findsOneWidget);

          // Task status overlay: scroll to the output section.
          await _tapKey(
            tester,
            'live-status-button',
            after: const Duration(milliseconds: 320),
          );
          expect(_text(tester, 'overlay-title'), '任务状态');
          await _scrollBy(tester, 'live-status-scroll', -340, times: 7);
          expect(_k('live-status-output'), findsOneWidget);
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 260),
          );
          expect(_k('live-controls'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
        },
        size: size,
        textScale: 1.3,
      );

      _liveTest(
        '1.3x result overlay + terminal dock (after dismissal) + terminal overlays fit at $label',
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
          expect(_k('overlay-panel'), findsOneWidget);
          expect(_text(tester, 'overlay-title'), '建图完成');
          expect(_k('live-again'), findsOneWidget);
          expect(_k('live-open-library'), findsOneWidget);
          // Scroll the result content to the end.
          await _scrollBy(tester, 'live-result-scroll', -280, times: 3);
          expect(find.text('再次建图'), findsOneWidget);

          // Dismiss the result overlay (X) → terminal view with the final cloud,
          // rail and terminal dock.
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await tester.tap(_k('overlay-close'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 260));
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-terminal-dock'), findsOneWidget);
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-rail-fit'), findsOneWidget);
          expect(_k('live-rail-display'), findsOneWidget);
          expect(_k('live-dock-again'), findsOneWidget);
          expect(_k('live-dock-change-mode'), findsOneWidget);

          // Terminal view: status panel + display overlay scroll without overflow.
          await _tapKey(
            tester,
            'live-status-button',
            after: const Duration(milliseconds: 320),
          );
          expect(_text(tester, 'live-status-phase'), '已完成');
          await _scrollBy(tester, 'live-status-scroll', -340, times: 7);
          expect(_k('live-status-output'), findsOneWidget);
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 260),
          );
          expect(_k('live-terminal-dock'), findsOneWidget);

          await _tapKey(
            tester,
            'live-rail-display',
            after: const Duration(milliseconds: 320),
          );
          expect(_text(tester, 'overlay-title'), '显示设置');
          await _scrollBy(tester, 'viewer-settings-scroll', -340, times: 5);
          expect(_k('viewer-info-source'), findsOneWidget);
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 260),
          );
          expect(_k('live-terminal-dock'), findsOneWidget);
        },
        size: size,
        textScale: 1.3,
      );
    }
  });
}

/// Draws a small closed selection polygon around the projected centre-most
/// rendered point (single-finger Capture gesture) and returns the selected count.
Future<int> _drawSelectionBox(
  WidgetTester tester,
  _H h, {
  double half = 24,
}) async {
  final v = h.viewer;
  final center = Offset(v.viewerSize.width / 2, v.viewerSize.height / 2);
  Offset? target;
  var best = double.infinity;
  for (final p in v.renderedPoints) {
    final o = v.projectToScreen(p.position);
    if (o == null) continue;
    final d = (o - center).distanceSquared;
    if (d < best) {
      best = d;
      target = o;
    }
  }
  expect(target, isNotNull, reason: 'viewer must be painted before selecting');
  final t = target!;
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
  await g.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return v.selectedCount;
}

extension on WidgetTester {
  /// Small helper: finds a text containing [needle] (used for SnackBars whose
  /// content is the completion message) and returns it when present.
  Future<Finder?> textContainingAsync(String needle) async {
    await pump();
    final f = find.textContaining(needle);
    return f.evaluate().isEmpty ? null : f;
  }
}
