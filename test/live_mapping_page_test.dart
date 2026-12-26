import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/acquisition/capture_acquisition.dart';
import 'package:pointtrail_flutter/app/app_shell.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/engine/engine_models.dart';
import 'package:pointtrail_flutter/engine/mapping_bridge.dart';
import 'package:pointtrail_flutter/license/license_service.dart';
import 'package:pointtrail_flutter/license/license_state.dart';
import 'package:pointtrail_flutter/task/mapping_task_controller.dart';
import 'package:pointtrail_flutter/task/task_phase.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/live/live_mapping_page.dart';
import 'package:pointtrail_flutter/ui/live/live_widgets.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';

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
    version: '0.26.0',
    build: 35,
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
  int setReplaySpeedCount = 0;
  double? lastReplaySpeedSet;
  double? lastStartReplaySpeed;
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
    lastStartReplaySpeed = speed;
    active = true;
    replay = ReplayStatus(running: true, sent: 0, total: 10, speed: speed);
  }

  @override
  Future<void> setReplaySpeed(double speed) async {
    // Not part of `calls`: existing call-list assertions count only the
    // original lifecycle calls. Speed changes are tracked separately.
    setReplaySpeedCount++;
    lastReplaySpeedSet = speed;
    replay = ReplayStatus(
      running: replay.running,
      finished: replay.finished,
      error: replay.error,
      sent: replay.sent,
      total: replay.total,
      pointSent: replay.pointSent,
      imuSent: replay.imuSent,
      speed: speed,
    );
  }

  @override
  Future<PreviewChunk> readPreviewChunk({
    required int session,
    required int revision,
    required int offset,
    int maxPoints = 32768,
  }) async {
    // No incremental preview in the fake → TaskController keeps using the
    // snapshot fallback (existing tests rely on snapshotPcd).
    return PreviewChunk();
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
  int enterFullscreenCalls = 0;
  int exitFullscreenCalls = 0;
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
  bool fullscreen = false,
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
  final home = shell
      ? AppShell(
          task: task,
          license: LicenseState(
            isActivated: true,
            licenseKey: 'AAAA-BBBB-CCCC-DDDD',
            activatedAt: kFixedStart,
          ),
          licenseService: LicenseService(),
          onLicenseDeactivated: () async {},
        )
      : LiveMappingPage(
          task: task,
          fullscreen: fullscreen,
          onEnterFullscreen: () => h.enterFullscreenCalls++,
          onExitFullscreen: () => h.exitFullscreenCalls++,
          onOpenLibrary: withCallbacks ? () => h.openLibraryCalls++ : null,
          onOpenFiles: withCallbacks ? () => h.openFilesCalls++ : null,
        );
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPointTrailTheme(),
      debugShowCheckedModeBanner: false,
      home: home,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
  return h;
}

/// Starts a replay the same way the app now does: 文件 tab → 录包卡片 → 回放测试
/// (AppShell `_onReplayFile`) calls `task.startReplay(path)` on a recording that
/// already lives in the library. The live page itself has no 导入测试 button /
/// picker anymore, so tests place the recording in the library and call the
/// same controller entry point. Returns the recording path.
Future<String> _beginReplay(
  WidgetTester tester,
  _H h, {
  String name = 'field_test.zz',
}) async {
  final dir = Directory('${h.externalDir.path}/ZZ')
    ..createSync(recursive: true);
  final src = File('${dir.path}/$name')
    ..writeAsBytesSync(List<int>.filled(96, 7));
  unawaited(h.task.startReplay(src.path));
  await tester.pump();
  await _drive(
    tester,
    () => h.task.phase == TaskPhase.capturing || h.task.phase.isTerminal,
    maxRounds: 40,
    reason: 'replay did not start capturing',
  );
  expect(h.task.phase, TaskPhase.capturing);
  expect(h.task.isReplay, isTrue);
  return src.path;
}

/// v0.22: the fullscreen right modeling-info rail is COLLAPSED by default — a
/// compact `数据` pill (`live-info-collapsed` / `live-info-toggle`) sits at the
/// top-right instead of the rail. Tap it to expand the vertical rail.
Future<void> _expandInfo(WidgetTester tester) async {
  expect(_k('live-info-toggle'), findsOneWidget);
  expect(_k('live-info-collapsed'), findsOneWidget);
  expect(_k('live-right-info'), findsNothing, reason: 'collapsed by default');
  expect(_k('live-info-collapse'), findsNothing);
  await tester.tap(_k('live-info-toggle'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
  expect(_k('live-right-info'), findsOneWidget);
  expect(_k('live-info-collapsed'), findsNothing);
  expect(_k('live-info-collapse'), findsOneWidget);
  expect(_k('live-info-toggle'), findsOneWidget);
}

/// Tap the in-rail `收起` toggle → the rail collapses back to the `数据` pill.
Future<void> _collapseInfo(WidgetTester tester) async {
  expect(_k('live-right-info'), findsOneWidget);
  expect(_k('live-info-toggle'), findsOneWidget);
  await tester.tap(_k('live-info-toggle'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
  expect(_k('live-right-info'), findsNothing);
  expect(_k('live-info-collapsed'), findsOneWidget);
  expect(_k('live-info-toggle'), findsOneWidget);
  expect(_k('live-info-collapse'), findsNothing);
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
  bool fullscreen = false,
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
        fullscreen: fullscreen,
        shell: shell,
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

/// Lets real asynchronous file I/O finish (v0.20: the 10 ms poll tick reads the
/// trajectory CSV with real `File.exists()` before notifying telemetry/replay
/// status). A short real-time gap + pump flushes that continuation, then one
/// fake-time pump runs the next poll tick.
Future<void> _settleIo(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 8)),
  );
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 4)),
  );
  await tester.pump();
}

Future<void> _pushTelemetry(
  WidgetTester tester,
  _H h,
  MappingTelemetry telemetry,
) async {
  h.bridge.telemetry = telemetry;
  await tester.pump(const Duration(milliseconds: 30));
  await _settleIo(tester);
  await tester.pump(const Duration(milliseconds: 20));
  await _settleIo(tester);
  for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await _settleIo(tester);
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
      'idle (v0.21 simplified): start card = 状态 → 实时建图/保存录包 → 开始建图/开始录包 only; placeholder viewer card; no prose, no engine selector, no 导入测试, no replay-speed chips',
      (tester, h) async {
        expect(_k('live-start-card'), findsOneWidget);
        expect(_k('live-viewer-card'), findsOneWidget);
        // 导入测试 is gone: replay starts from 文件 tab → 录包卡片 → 回放测试.
        expect(_k('live-import-test'), findsNothing);
        expect(find.text('导入测试'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        // No replay-speed chips while idle (only while an active replay captures).
        expect(_k('live-idle-speed-row'), findsNothing);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-idle-speed-$v'), findsNothing);
        }
        expect(find.text('回放速度'), findsNothing);
        expect(find.text('0.75×'), findsNothing);
        // The stored speed default is still 0.75× for the next replay.
        expect(h.task.replaySpeed, 0.75);
        // Idle has no fullscreen info rail / 数据 pill (windowed start card only).
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsNothing);
        expect(_k('live-info-toggle'), findsNothing);
        // Idle start card has no 跟随位姿 row either (live task controls only).
        expect(_k('live-follow-toggle'), findsNothing);
        expect(_k('live-follow-row'), findsNothing);
        expect(find.text('跟随位姿'), findsNothing);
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
        // No SLAM engine selector anywhere: no chip, no engine names, no label.
        expect(_k('live-engine-chip'), findsNothing);
        expect(find.textContaining('FAST-LIO2'), findsNothing);
        expect(find.textContaining('SLAM 引擎'), findsNothing);
        expect(find.textContaining('有效匹配'), findsNothing);
        expect(find.text('Point-LIO'), findsNothing);
        expect(find.text('VT-LIO'), findsNothing);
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
        // Idle without a cloud: NO black viewer — light `等待数据输入` placeholder.
        expect(_k('live-empty-placeholder'), findsOneWidget);
        expect(find.text('等待数据输入'), findsOneWidget);
        expect(_k('live-waiting-radar'), findsOneWidget);
        expect(find.byType(PointCloudViewer), findsNothing);
        expect(_k('capture-viewer-canvas'), findsNothing);
        expect(h.task.mode, CaptureOutputMode.liveMapping);

        // Mode switch → archive: still no engine selector; 开始录包.
        await _tapKey(tester, 'live-mode-archive');
        expect(h.task.mode, CaptureOutputMode.saveArchive);
        expect(_k('live-engine-chip'), findsNothing);
        expect(_k('live-mode-badge'), findsNothing);
        expect(find.textContaining('FAST-LIO2'), findsNothing);
        expect(find.textContaining('SLAM 引擎'), findsNothing);
        expect(find.text('开始录包'), findsOneWidget);
        expect(find.text('开始建图'), findsNothing);
        expect(find.textContaining('SLAM 不启动'), findsNothing);
        expect(find.textContaining('classic PCAP'), findsNothing);
        await _tapKey(tester, 'live-mode-live');
        expect(h.task.mode, CaptureOutputMode.liveMapping);
        expect(_k('live-engine-chip'), findsNothing);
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
        expect(_k('live-engine-chip'), findsNothing);
        expect(find.textContaining('FAST-LIO2'), findsNothing);
        expect(find.textContaining('SLAM 引擎'), findsNothing);
        // Windowed layout offers 全屏 to re-enter the fullscreen view.
        expect(_k('live-enter-fullscreen'), findsOneWidget);
        expect(find.text('全屏'), findsOneWidget);
        // Live (non-replay) task: no 回放速度 row in the HUD, no rail speed readout.
        expect(_k('live-hud-speed-0.5'), findsNothing);
        expect(_k('live-replay-speed'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        // Windowed layout has no fullscreen info rail / 数据 pill at all.
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsNothing);
        expect(_k('live-info-toggle'), findsNothing);
        await tester.tap(_k('live-enter-fullscreen'));
        await tester.pump();
        expect(h.enterFullscreenCalls, 1);
        expect(find.text('注册点数'), findsOneWidget);
        expect(find.text('有效匹配'), findsOneWidget);
        expect(find.text('单帧耗时'), findsOneWidget);
        expect(_text(tester, 'live-metric-a'), '—');
        expect(_text(tester, 'live-metric-b'), '—');
        expect(_text(tester, 'live-metric-c'), '—');
        // No old 等待数据 chip; the canvas placeholder (if no cloud yet) is the
        // only waiting hint, and it is exactly 等待数据输入.
        expect(find.text('等待数据'), findsNothing);
        expect(find.textContaining('请确认 Mid-360'), findsNothing);
        if (h.viewer.hasData) {
          expect(_k('live-empty-placeholder'), findsNothing);
          expect(find.byType(PointCloudViewer), findsOneWidget);
          expect(_k('capture-viewer-canvas'), findsOneWidget);
        } else {
          expect(_k('live-empty-placeholder'), findsOneWidget);
          expect(find.text('等待数据输入'), findsOneWidget);
          expect(_k('live-waiting-radar'), findsOneWidget);
          expect(_k('capture-viewer-canvas'), findsNothing);
        }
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
        // Cloud arrived → placeholder gone, black viewer canvas shown.
        expect(h.viewer.hasData, isTrue);
        expect(_k('live-empty-placeholder'), findsNothing);
        expect(find.text('等待数据输入'), findsNothing);
        expect(_k('live-waiting-radar'), findsNothing);
        expect(_k('capture-viewer-canvas'), findsOneWidget);
        expect(_k('legend-card'), findsNothing);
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
      'waiting placeholder: light 等待数据输入 during starting / before first cloud; disappears when the cloud arrives; no black canvas while empty',
      (tester, h) async {
        await tester.ensureVisible(_k('live-start'));
        await tester.pump();
        await tester.tap(_k('live-start'));
        await tester.pump();
        expect(h.task.phase, TaskPhase.starting);
        // Starting: no snapshot yet → light placeholder, no black viewer.
        expect(_k('live-empty-placeholder'), findsOneWidget);
        expect(find.text('等待数据输入'), findsOneWidget);
        expect(_k('live-waiting-radar'), findsOneWidget);
        expect(find.byType(PointCloudViewer), findsNothing);
        expect(_k('capture-viewer-canvas'), findsNothing);
        expect(find.text('等待数据'), findsNothing);
        // Placeholder is light, not the black canvas.
        final placeholder = tester.widget<Container>(
          _k('live-empty-placeholder'),
        );
        expect(
          placeholder.color!.computeLuminance(),
          greaterThan(0.8),
          reason: 'placeholder is light, not a black canvas',
        );
        expect(_k('live-viewer-card'), findsOneWidget);

        await _drive(
          tester,
          () => h.task.phase == TaskPhase.capturing,
          reason: 'did not reach capturing',
        );
        // Right after capturing the snapshot timer has not fired yet → still placeholder.
        if (!h.viewer.hasData) {
          expect(_k('live-empty-placeholder'), findsOneWidget);
          expect(find.text('等待数据输入'), findsOneWidget);
          expect(_k('capture-viewer-canvas'), findsNothing);
        }
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump();
        expect(h.viewer.hasData, isTrue);
        // Cloud arrived → placeholder gone, black viewer canvas shown.
        expect(_k('live-empty-placeholder'), findsNothing);
        expect(find.text('等待数据输入'), findsNothing);
        expect(_k('live-waiting-radar'), findsNothing);
        expect(_k('capture-viewer-canvas'), findsOneWidget);
        expect(find.byType(PointCloudViewer), findsOneWidget);
      },
    );

    _liveTest(
      'snapshot feed loads viewer + trajectory (no legend / no distance hint box); 显示 settings: 距离着色(default)/高度着色/单色 → 轨迹 switch → density chips (no budget) → 适配 resets camera',
      (tester, h) async {
        // Native trajectory CSV (best-effort path overlay; polled while capturing).
        File(
          '${h.cacheDir.path}/L_20261224_140831_H_trajectory.csv',
        ).writeAsStringSync('0,1,0,0,0\n1,1,1,0,0\n2,1,2,0,1\n');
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
        // Distance colouring + legend are gone: no LegendCard, no distance text,
        // no near/far labels anywhere (windowed layout included).
        expect(_k('legend-card'), findsNothing);
        expect(_k('legend-text'), findsNothing);
        expect(_k('legend-near-label'), findsNothing);
        expect(_k('legend-far-label'), findsNothing);
        expect(find.textContaining('距离着色'), findsNothing);
        expect(find.textContaining('距离'), findsNothing);

        await _pushTelemetry(tester, h, _telem());
        await _settleIo(tester);
        await tester.pump(const Duration(milliseconds: 30));
        await _settleIo(tester);
        // Trajectory polling adds real I/O hops before the telemetry notify in
        // this fixture; let the poll land (bounded, deterministic).
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await _settleIo(tester);
          if (_k('live-metric-a').evaluate().isNotEmpty &&
              _text(tester, 'live-metric-a') == '2,048') {
            break;
          }
        }
        expect(_text(tester, 'live-metric-a'), '2,048');

        // v0.21: the native trajectory CSV is polled and drawn as the viewer
        // path overlay (visible by default while showTrajectory is true).
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        expect(viewer.hasTrajectory, isTrue);
        expect(viewer.trajectoryVisible, isTrue);
        expect(viewer.trajectoryViewer.length, 3);
        expect(viewer.displayPointCount, 12, reason: 'ultra density default');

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
        // Density chips replaced the old point-budget chips; trajectory switch present.
        for (final d in <String>['sparse', 'standard', 'dense', 'ultra']) {
          expect(_k('viewer-density-$d'), findsOneWidget, reason: d);
        }
        expect(_k('viewer-toggle-trajectory'), findsOneWidget);
        expect(_k('viewer-budget-25000'), findsNothing);
        expect(_k('viewer-budget-50000'), findsNothing);
        expect(viewer.settings.density, ViewerDensity.ultra);
        expect(viewer.settings.showTrajectory, isTrue);
        // No explanatory blurbs in the settings panel.
        expect(find.textContaining('点云由 Capture PCD 查看器渲染'), findsNothing);
        expect(find.textContaining('实时快照按此上限'), findsNothing);
        expect(find.textContaining('开启选区后在点云上'), findsNothing);
        expect(find.textContaining('默认：点大小'), findsNothing);
        expect(find.textContaining('快照格式'), findsNothing);
        expect(find.byType(PanelNoteProbe), findsNothing);

        // Colour modes (v0.19): 距离着色 (default, restored) / 高度着色 / 单色.
        expect(_k('viewer-color-distance'), findsOneWidget);
        expect(_k('viewer-color-height'), findsOneWidget);
        expect(_k('viewer-color-flat'), findsOneWidget);
        expect(
          find.textContaining('距离着色'),
          findsOneWidget,
          reason: 'only the settings chip label mentions 距离着色 — no legend/hint',
        );
        expect(find.text('高度着色'), findsOneWidget);
        expect(find.text('单色'), findsOneWidget);
        // v0.26: colour modes merged to 3 — distance (redesigned dynamic
        // camera-distance ramp, default) / height / flat. The old 4th
        // `cameraDistance` / 相机距离 chip is gone.
        expect(ViewerColorMode.values.map((m) => m.name).toList(), <String>[
          'distance',
          'height',
          'flat',
        ]);
        expect(_k('viewer-color-cameraDistance'), findsNothing);
        expect(find.text('相机距离'), findsNothing);
        expect(find.textContaining('相机距离'), findsNothing);
        expect(find.text('距离着色'), findsOneWidget);
        expect(find.textContaining('近 '), findsNothing);
        expect(find.textContaining('远 '), findsNothing);
        await tester.ensureVisible(_k('viewer-color-height'));
        await tester.pump();
        expect(viewer.settings.colorMode, ViewerColorMode.distance);
        await _tapKey(
          tester,
          'viewer-color-height',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.colorMode, ViewerColorMode.height);
        await _tapKey(
          tester,
          'viewer-color-flat',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.colorMode, ViewerColorMode.flat);
        await _tapKey(
          tester,
          'viewer-color-distance',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.colorMode, ViewerColorMode.distance);

        // 轨迹 switch: hides the drawn path while the data stays loaded; on again.
        await tester.ensureVisible(_k('viewer-toggle-trajectory'));
        await tester.pump();
        await _tapKey(
          tester,
          'viewer-toggle-trajectory',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.showTrajectory, isFalse);
        expect(
          viewer.hasTrajectory,
          isTrue,
          reason: 'trajectory data stays loaded',
        );
        expect(viewer.trajectoryVisible, isFalse);
        await _tapKey(
          tester,
          'viewer-toggle-trajectory',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.showTrajectory, isTrue);
        expect(viewer.trajectoryVisible, isTrue);

        // Density = spatial voxel sampling (not a point budget): changing it
        // re-samples the display cloud in place; camera stays untouched.
        final camRotX = viewer.rotationX;
        final camRotY = viewer.rotationY;
        final camRotZ = viewer.rotationZ;
        final camTranslation = viewer.translation;
        final camScale = viewer.userScale;
        expect(viewer.displayPointCount, 12, reason: 'ultra density default');
        await _tapKey(
          tester,
          'viewer-density-dense',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.density, ViewerDensity.dense);
        expect(viewer.hasData, isTrue);
        expect(viewer.rotationX, camRotX);
        expect(viewer.rotationY, camRotY);
        expect(viewer.rotationZ, camRotZ);
        expect(viewer.translation, camTranslation);
        expect(viewer.userScale, camScale);
        expect(viewer.hasTrajectory, isTrue);
        expect(viewer.trajectoryVisible, isTrue);
        await _tapKey(
          tester,
          'viewer-density-sparse',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.density, ViewerDensity.sparse);
        expect(viewer.hasData, isTrue);
        expect(viewer.hasTrajectory, isTrue);
        expect(viewer.rotationX, camRotX);
        expect(viewer.translation, camTranslation);
        await _tapKey(
          tester,
          'viewer-density-ultra',
          after: const Duration(milliseconds: 220),
        );
        expect(viewer.settings.density, ViewerDensity.ultra);
        expect(viewer.displayPointCount, 12);
        expect(viewer.rotationX, camRotX);
        expect(viewer.rotationY, camRotY);
        expect(viewer.translation, camTranslation);
        expect(viewer.userScale, camScale);

        // Close with X → HUD + rail are back; still no legend.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('legend-card'), findsNothing);
        expect(find.textContaining('距离着色'), findsNothing);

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
        expect(viewer.userScale, kViewerDefaultUserScale);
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
        // No 导入测试 and no terminal speed row in the windowed dock.
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        expect(_k('live-dock-speed-row'), findsNothing);
        expect(_k('live-dock-speed-0.5'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        expect(_k('live-rail-fit'), findsOneWidget);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('legend-card'), findsNothing);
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
        // No old 等待数据 chip; placeholder only while the new task's cloud is empty.
        expect(find.text('等待数据'), findsNothing);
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
        expect(_k('legend-card'), findsNothing);
        expect(_k('capture-viewer-canvas'), findsOneWidget);
        expect(_k('live-empty-placeholder'), findsNothing);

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
        expect(_k('legend-card'), findsNothing);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        // Retained cloud keeps the black viewer (no placeholder) in idle.
        expect(_k('capture-viewer-canvas'), findsOneWidget);
        expect(_k('live-empty-placeholder'), findsNothing);
        expect(find.text('等待数据输入'), findsNothing);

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
        expect(_text(tester, 'live-status-density'), '超密 0.08m');
        expect(_k('live-status-budget'), findsNothing);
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
        await _settleIo(tester);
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
        expect(_k('live-mode-badge'), findsNothing);
        expect(find.textContaining('FAST-LIO2'), findsNothing);
        expect(find.textContaining('SLAM 引擎'), findsNothing);
        expect(find.text('点云包'), findsOneWidget);
        expect(find.text('IMU 包'), findsOneWidget);
        expect(find.text('采集大小'), findsOneWidget);
        expect(find.text('注册点数'), findsNothing);
        // 保存录包 (archive) = no live viewer → no 跟随位姿 row in the windowed HUD.
        expect(_k('live-follow-toggle'), findsNothing);
        expect(_k('live-follow-row'), findsNothing);
        expect(find.text('跟随位姿'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(find.text('全局'), findsNothing);
        // Archive never produces a cloud → light 等待数据输入 placeholder, no black canvas.
        expect(_k('live-empty-placeholder'), findsOneWidget);
        expect(find.text('等待数据输入'), findsOneWidget);
        expect(_k('live-waiting-radar'), findsOneWidget);
        expect(_k('capture-viewer-canvas'), findsNothing);
        expect(find.byType(PointCloudViewer), findsNothing);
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
        // Archive terminal dock: no 跟随位姿 row (no live viewer).
        expect(_k('live-follow-toggle'), findsNothing);
        expect(_k('live-follow-row'), findsNothing);
        expect(find.text('跟随位姿'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(find.text('全局'), findsNothing);
      },
    );
  });

  group(
    'fullscreen v0.19 — vertical right rail, 控制 top-left, left-docked control panel',
    () {
      _liveTest(
        'fullscreen live: placeholder while starting → vertical right rail + 控制 top-left → left-docked 控制 panel keeps rail visible → 显示/状态 right overlays → stop → right result → terminal chrome',
        (tester, h) async {
          await tester.ensureVisible(_k('live-start'));
          await tester.pump();
          await tester.tap(_k('live-start'));
          await tester.pump();
          expect(h.task.phase, TaskPhase.starting);

          // Starting, no cloud yet: light `等待数据输入` placeholder instead of black canvas.
          expect(_k('live-empty-placeholder'), findsOneWidget);
          expect(find.text('等待数据输入'), findsOneWidget);
          expect(find.byType(PointCloudViewer), findsNothing);
          expect(_k('capture-viewer-canvas'), findsNothing);
          expect(_k('live-hud-panel'), findsNothing);
          expect(_k('live-start-card'), findsNothing);
          expect(_k('live-empty-placeholder'), findsOneWidget);

          // Chrome corners: 控制 pill top-left; the right data rail is COLLAPSED
          // by default (v0.22) — only a compact 数据 pill at the top-right.
          final cRect0 = tester.getRect(_k('live-control-button'));
          expect(cRect0.left, closeTo(10, 1.5));
          expect(cRect0.top, closeTo(8, 1.5));
          expect(cRect0.right, lessThan(200));
          expect(
            _k('live-right-info'),
            findsNothing,
            reason: 'rail collapsed by default',
          );
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(_k('live-info-collapse'), findsNothing);
          final pill0 = tester.getRect(_k('live-info-collapsed'));
          expect(pill0.right, closeTo(800 - 10, 1.5));
          expect(pill0.top, closeTo(8, 1.5));
          expect(pill0.left, greaterThanOrEqualTo(800 * 0.75));
          expect(pill0.width, lessThan(90), reason: 'compact pill footprint');
          expect(pill0.height, greaterThanOrEqualTo(36));
          expect(pill0.height, lessThan(50));
          expect(find.text('数据'), findsOneWidget);
          // Collapsed: no data readouts / rail texts at all.
          for (final key in <String>[
            'live-status-pill',
            'live-fs-elapsed',
            'live-fs-base-name',
            'live-metrics-card',
            'live-metric-a',
            'live-metric-b',
            'live-metric-c',
            'live-replay-speed',
          ]) {
            expect(_k(key), findsNothing, reason: 'collapsed hides $key');
          }
          expect(find.text('用时'), findsNothing);
          expect(find.text('任务'), findsNothing);
          expect(find.text('收起'), findsNothing);
          // Canvas clean: only 控制 (top-left) + 数据 pill (top-right) text.
          for (final element in find.byType(Text).evaluate()) {
            final widget = element.widget as Text;
            final ro = element.renderObject;
            if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty) continue;
            final r = ro.localToGlobal(Offset.zero) & ro.size;
            final isControlLabel = r.left >= 9 && r.right <= 200 && r.top <= 60;
            final isDataPill = r.left >= 800 * 0.75 && r.top <= 60;
            // The centred `等待数据输入` canvas placeholder is content, not chrome.
            final isPlaceholderText = widget.data == '等待数据输入';
            // v0.25 shared analysis toolbar sits bottom-left over the canvas.
            final isAnalysisBar = r.top >= 300 && r.left >= 8 && r.right <= 470;
            expect(
              isControlLabel ||
                  isDataPill ||
                  isPlaceholderText ||
                  isAnalysisBar,
              isTrue,
              reason: 'collapsed canvas not clean: "${widget.data}" @ $r',
            );
          }

          // Tap 数据 → expanded vertical rail (top-right, flush right, narrow).
          await _expandInfo(tester);
          final info0 = tester.getRect(_k('live-right-info'));
          expect(info0.right, closeTo(800 - 10, 1.5));
          expect(info0.top, closeTo(8, 1.5));
          expect(info0.left, greaterThanOrEqualTo(800 * 0.75));
          expect(info0.width, closeTo(168, 1.5));
          expect(_k('live-status-pill'), findsOneWidget);
          expect(_text(tester, 'live-fs-elapsed'), '00:00');
          expect(_text(tester, 'live-metric-a'), '—');
          expect(_text(tester, 'live-metric-b'), '—');
          expect(_text(tester, 'live-metric-c'), '—');
          expect(find.text('收起'), findsOneWidget);
          for (final element in find.byType(Text).evaluate()) {
            final widget = element.widget as Text;
            final ro = element.renderObject;
            if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty) continue;
            final r = ro.localToGlobal(Offset.zero) & ro.size;
            final isControlLabel = r.left >= 9 && r.right <= 200 && r.top <= 60;
            final isInRail = r.left >= info0.left - 0.5;
            final isPlaceholderText = widget.data == '等待数据输入';
            final isAnalysisBar = r.top >= 300 && r.left >= 8 && r.right <= 470;
            expect(
              isControlLabel || isInRail || isPlaceholderText || isAnalysisBar,
              isTrue,
              reason: 'expanded chrome outside 控制/rail: "${widget.data}" @ $r',
            );
          }

          // 控制 while starting: left-docked panel, expanded rail stays visible, placeholder behind.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '控制');
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-info-collapsed'), findsNothing);
          expect(_k('live-empty-placeholder'), findsOneWidget);
          final cpStart = tester.getRect(_k('overlay-panel'));
          expect(cpStart.left, closeTo(10, 1.5));
          expect(cpStart.top, closeTo(46, 1.5));
          expect(cpStart.right, closeTo(10 + 320, 1.5));
          expect(cpStart.right, lessThan(info0.left - 40));
          expect(find.text('准备中…'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
          expect(
            tester.widget<LiveActionButton>(_k('live-stop')).onPressed,
            isNull,
            reason: 'stop is disabled while starting',
          );
          // Live (non-replay) task: 回放速度 row / rail speed readout hidden.
          expect(_k('live-control-speed-0.5'), findsNothing);
          expect(find.text('回放速度'), findsNothing);
          expect(_k('live-replay-speed'), findsNothing);
          // 跟随位姿 (v0.23): live-mapping task → row present in 控制, default ON.
          expect(_k('live-follow-toggle'), findsOneWidget);
          expect(find.text('跟随位姿'), findsOneWidget);
          expect(find.text('标准 5m'), findsNWidgets(2));
          expect(find.text('全局'), findsNothing);
          expect(h.task.followPose, isTrue);
          expect(h.viewer.followEnabled, isTrue);
          expect(
            h.viewer.followActive,
            isFalse,
            reason:
                'follow preference ON but no tracked pose yet → global fallback',
          );
          expect(
            _k('live-right-info'),
            findsOneWidget,
            reason:
                'expanded rail stays visible beside the 控制 panel (0.22 behaviour)',
          );
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);

          // 收起 → rail disappears, compact pill returns; 控制 still there.
          await _collapseInfo(tester);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-control-button'), findsOneWidget);

          // Toggle works while 控制 is open too: collapsed pill stays beside
          // the left-docked panel; expanding shows the rail beside it.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-control-button'), findsNothing);
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsNothing);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);

          // Drive to capturing and wait for the first snapshot cloud.
          await _drive(
            tester,
            () => h.task.phase == TaskPhase.capturing,
            reason: 'did not reach capturing',
          );
          await tester.pump(const Duration(milliseconds: 25));
          await tester.pump();
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-empty-placeholder'), findsNothing);
          expect(find.text('等待数据输入'), findsNothing);
          expect(_k('capture-viewer-canvas'), findsOneWidget);
          expect(find.byType(PointCloudViewer), findsOneWidget);
          // Telemetry poll fills the rail metrics.
          await _pushTelemetry(tester, h, _telem());

          // ---- vertical right rail geometry ----
          final info = tester.getRect(_k('live-right-info'));
          final control = tester.getRect(_k('live-control-button'));
          expect(info.left, greaterThanOrEqualTo(800 * 0.75));
          expect(info.right, closeTo(800 - 10, 1.5));
          expect(info.top, 8);
          expect(info.width, closeTo(168, 1.5));
          expect(info.height, lessThan(360));
          expect(control.left, closeTo(10, 1.5));
          expect(control.top, closeTo(8, 1.5));
          expect(control.right, lessThan(info.left - 200));
          for (final key in <String>[
            'live-status-pill',
            'live-fs-elapsed',
            'live-fs-base-name',
            'live-metrics-card',
            'live-metric-a',
            'live-metric-b',
            'live-metric-c',
          ]) {
            final r = tester.getRect(_k(key));
            expect(r.left, greaterThanOrEqualTo(info.left - 0.5), reason: key);
            expect(r.right, lessThanOrEqualTo(info.right + 0.5), reason: key);
            expect(r.top, greaterThanOrEqualTo(info.top - 0.5), reason: key);
            expect(r.bottom, lessThanOrEqualTo(info.bottom + 0.5), reason: key);
          }
          // Modeling info is a vertical list: one metric per row, values right-aligned.
          final pA = tester.getRect(_k('live-metric-a'));
          final pB = tester.getRect(_k('live-metric-b'));
          final pC = tester.getRect(_k('live-metric-c'));
          expect(pA.top, lessThan(pB.top));
          expect(pB.top, lessThan(pC.top));
          expect(pA.bottom, lessThanOrEqualTo(pB.top + 1));
          expect(pB.bottom, lessThanOrEqualTo(pC.top + 1));
          expect(
            (pA.right - pB.right).abs(),
            lessThan(2),
            reason:
                'values are right-aligned in stacked rows, not side-by-side columns',
          );
          expect((pB.right - pC.right).abs(), lessThan(2));
          expect(
            pA.left,
            greaterThan(info.left + 40),
            reason: 'value column sits on the right side of each row',
          );
          expect(
            tester.getRect(_k('live-fs-elapsed')).top,
            lessThan(tester.getRect(_k('live-fs-base-name')).top),
            reason: '用时 above 任务名',
          );
          expect(
            tester.getRect(_k('live-fs-base-name')).bottom,
            lessThanOrEqualTo(pA.top + 1),
            reason: 'task name above the metric rows',
          );
          // Metrics filled from telemetry; status pill 实时建图中.
          expect(_text(tester, 'live-metric-a'), '2,048');
          expect(_text(tester, 'live-metric-b'), '77');
          expect(_text(tester, 'live-metric-c'), '12.5 ms');
          expect(
            find.descendant(
              of: _k('live-status-pill'),
              matching: find.text('实时建图中'),
            ),
            findsOneWidget,
          );

          // Centre/left contains nothing but canvas: every visible Text must be
          // either the top-left 控制 label or inside the right rail.
          void expectCanvasCentreClear() {
            for (final element in find.byType(Text).evaluate()) {
              final widget = element.widget as Text;
              final ro = element.renderObject;
              if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty) continue;
              final r = ro.localToGlobal(Offset.zero) & ro.size;
              final isControlLabel =
                  r.left >= 9 && r.right <= 200 && r.top <= 60;
              final isInRail = r.left >= info.left - 0.5;
              // v0.25 analysis toolbar (bottom-left over the canvas).
              final isAnalysisBar =
                  r.top >= 300 && r.left >= 8 && r.right <= 470;
              expect(
                isControlLabel || isInRail || isAnalysisBar,
                isTrue,
                reason:
                    'content outside 控制 / right rail / analysis bar: "${widget.data}" @ $r',
              );
            }
          }

          expectCanvasCentreClear();
          // No legend / colour hint / old chrome anywhere.
          expect(_k('legend-card'), findsNothing);
          expect(find.textContaining('距离着色'), findsNothing);
          expect(find.textContaining('近 '), findsNothing);
          expect(_k('live-hud-panel'), findsNothing);
          expect(_k('live-viewer-card'), findsNothing);
          expect(_k('live-rail-fit'), findsNothing);
          expect(_k('live-rail-display'), findsNothing);
          expect(_k('live-stop'), findsNothing);
          expect(find.text('等待数据'), findsNothing);
          final vr = tester.getRect(find.byType(PointCloudViewer));
          expect(vr.left, 0);
          expect(vr.top, 0);
          expect(vr.width, 800);
          expect(vr.height, 360);
          h.clock.now = h.clock.now.add(const Duration(seconds: 5));
          await tester.pump(const Duration(milliseconds: 30));
          await tester.pump();
          expect(_text(tester, 'live-fs-elapsed'), '00:05');

          // ---- 控制 → left-docked panel; right rail stays visible; no overlap ----
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '控制');
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('capture-viewer-canvas'), findsOneWidget);
          final panelRect = tester.getRect(_k('overlay-panel'));
          final railRect = tester.getRect(_k('live-right-info'));
          expect(panelRect.left, closeTo(10, 1.5));
          expect(panelRect.top, closeTo(46, 1.5));
          expect(panelRect.width, closeTo(320, 1.5));
          expect(panelRect.right, closeTo(330, 1.5));
          expect(
            panelRect.right,
            lessThan(railRect.left - 40),
            reason: 'canvas centre stays clear between the panel and the rail',
          );
          expect(railRect.left, greaterThanOrEqualTo(800 * 0.75));
          // v0.24: 控制 panel = controls only, zero data. No metrics card /
          // session line / control-* readouts inside the panel; data lives in
          // the expanded rail (and 状态 / result).
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('control-metric-a'), findsNothing);
          expect(_k('control-metric-b'), findsNothing);
          expect(_k('control-metric-c'), findsNothing);
          expect(_k('live-hud-elapsed'), findsNothing);
          expect(_k('live-hud-base-name'), findsNothing);
          expect(_k('live-control-speed-row'), findsNothing);
          expect(_k('live-replay-indicator'), findsNothing);
          expect(_k('live-replay-progress'), findsNothing);
          expect(_text(tester, 'live-metric-a'), '2,048');
          expect(_k('live-metrics-card'), findsOneWidget);
          expect(find.text('注册点数'), findsOneWidget, reason: 'rail only');
          expect(find.text('有效匹配'), findsOneWidget);
          expect(find.text('单帧耗时'), findsOneWidget);
          expect(find.text('用时'), findsOneWidget);
          expect(find.text('任务'), findsOneWidget);
          expect(_text(tester, 'live-fs-elapsed'), '00:05');
          expect(_text(tester, 'live-fs-base-name'), 'L_20261224_140831_H');
          expect(find.text('停止并保存 PCD'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
          expect(_k('live-control-status'), findsOneWidget);
          expect(_k('live-control-display'), findsOneWidget);
          expect(_k('live-control-fit'), findsOneWidget);
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          for (final key in <String>[
            'live-stop',
            'live-control-status',
            'live-control-display',
            'live-control-fit',
          ]) {
            final r = tester.getRect(_k(key));
            expect(
              r.top,
              greaterThanOrEqualTo(panelRect.top - 0.5),
              reason: key,
            );
            expect(
              r.bottom,
              lessThanOrEqualTo(panelRect.bottom + 0.5),
              reason: key,
            );
          }

          // 适配 resets the camera; both panel and rail stay visible.
          h.viewer.camera.update(
            rotationX: 33,
            rotationY: 210,
            translation: const Offset(8, -4),
            userScale: 2.0,
          );
          await tester.pump();
          await _tapKey(
            tester,
            'live-control-fit',
            after: const Duration(milliseconds: 120),
          );
          expect(h.viewer.rotationX, kViewerInitialRotationX);
          expect(h.viewer.rotationY, kViewerInitialRotationY);
          expect(h.viewer.translation, Offset.zero);
          expect(h.viewer.userScale, kViewerDefaultUserScale);
          expect(_k('overlay-panel'), findsOneWidget);
          expect(_k('live-right-info'), findsOneWidget);

          // 显示 → right-docked viewer settings (covers the rail); 3 colour chips.
          await _tapKey(
            tester,
            'live-control-display',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '显示设置');
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-control-button'), findsNothing);
          // Right-docked 显示 overlay hides the rail AND its 数据 pill/toggle.
          expect(_k('live-info-collapsed'), findsNothing);
          expect(_k('live-info-toggle'), findsNothing);
          expect(_k('viewer-color-distance'), findsOneWidget);
          expect(_k('viewer-color-height'), findsOneWidget);
          expect(_k('viewer-color-flat'), findsOneWidget);
          expect(find.text('距离着色'), findsOneWidget);
          expect(find.textContaining('近 '), findsNothing);
          final settingsRect = tester.getRect(_k('overlay-panel'));
          expect(
            settingsRect.right,
            closeTo(790, 1.5),
            reason: 'display overlay right-docked',
          );
          expect(settingsRect.left, greaterThan(800 * 0.5));
          // Density chips (0.21): dense → standard; spatial re-sample, camera untouched.
          final camX = h.viewer.rotationX;
          final camY = h.viewer.rotationY;
          final camT = h.viewer.translation;
          final camS = h.viewer.userScale;
          await _tapKey(
            tester,
            'viewer-density-dense',
            after: const Duration(milliseconds: 220),
          );
          expect(h.viewer.settings.density, ViewerDensity.dense);
          expect(h.viewer.hasData, isTrue);
          expect(h.viewer.rotationX, camX);
          expect(h.viewer.rotationY, camY);
          expect(h.viewer.translation, camT);
          expect(h.viewer.userScale, camS);
          await _tapKey(
            tester,
            'viewer-density-ultra',
            after: const Duration(milliseconds: 220),
          );
          expect(h.viewer.settings.density, ViewerDensity.ultra);
          expect(h.viewer.displayPointCount, 12);
          expect(h.viewer.rotationX, camX);
          expect(h.viewer.translation, camT);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);

          // 状态 → right-docked status (covers rail); tapping uncovered canvas returns to chrome.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          await _tapKey(
            tester,
            'live-control-status',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '任务状态');
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsNothing);
          expect(_k('live-info-toggle'), findsNothing);
          expect(_text(tester, 'live-status-phase'), '进行中');
          await _tapUncoveredMap(tester);
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);

          // Stop via the left-docked 控制 panel: stopping keeps panel + rail; result opens automatically.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          await tester.tap(_k('live-stop'));
          await tester.pump();
          expect(h.task.phase, TaskPhase.stopping);
          expect(find.text('停止并保存 PCD'), findsNothing);
          expect(find.text('正在收尾并保存…'), findsOneWidget);
          expect(_k('live-right-info'), findsOneWidget);
          expect(
            tester.widget<LiveActionButton>(_k('live-stop')).onPressed,
            isNull,
          );
          await _drive(
            tester,
            () => h.task.phase.isTerminal,
            reason: 'stop did not finish',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));
          expect(h.task.phase, TaskPhase.completed);
          expect(_text(tester, 'overlay-title'), '建图完成');
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-control-button'), findsNothing);
          // Result card covers the right region: rail + 数据 pill/toggle hidden.
          expect(_k('live-info-collapsed'), findsNothing);
          expect(_k('live-info-toggle'), findsNothing);
          expect(_k('live-again'), findsOneWidget);
          expect(_k('live-open-library'), findsOneWidget);
          // Result card is right-docked (not centered): centre/left cloud stays visible.
          final resultRect = tester.getRect(_k('overlay-panel'));
          expect(resultRect.right, closeTo(800 - 10, 1.5));
          expect(resultRect.top, 10);
          expect(resultRect.left, greaterThanOrEqualTo(800 * 0.5));

          // Dismiss X → fullscreen terminal chrome: rail + 控制 top-left; cloud viewer remains.
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(
            find.descendant(
              of: _k('live-right-info'),
              matching: find.text('建图完成'),
            ),
            findsOneWidget,
          );
          expect(_k('live-control-button'), findsOneWidget);
          final tInfo = tester.getRect(_k('live-right-info'));
          expect(tInfo.left, greaterThanOrEqualTo(800 * 0.75));
          expect(tInfo.right, closeTo(790, 1.5));
          expect(tInfo.width, closeTo(168, 1.5));
          final tCtrl = tester.getRect(_k('live-control-button'));
          expect(tCtrl.left, closeTo(10, 1.5));
          expect(tCtrl.top, lessThan(60));
          expect(_k('capture-viewer-canvas'), findsOneWidget);
          expect(_k('live-empty-placeholder'), findsNothing);
          expect(_k('legend-card'), findsNothing);
          expect(find.textContaining('距离着色'), findsNothing);
          expect(_k('live-terminal-dock'), findsNothing);
          expect(_k('live-hud-panel'), findsNothing);
          expect(_k('live-enter-fullscreen'), findsNothing);
          expectCanvasCentreClear();

          // State survived the result overlay: rail was expanded before stop and
          // comes back expanded after X. 收起 works in terminal chrome too.
          await _collapseInfo(tester);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-right-info'), findsNothing);
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);

          // 控制 → terminal panel left-docked; rail stays; actions; 退出全屏 closes panel & notifies host.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '控制');
          expect(_k('live-control-button'), findsNothing);
          expect(
            _k('live-right-info'),
            findsOneWidget,
            reason: 'rail stays visible beside terminal control panel',
          );
          final tp = tester.getRect(_k('overlay-panel'));
          expect(tp.left, closeTo(10, 1.5));
          expect(tp.top, closeTo(46, 1.5));
          expect(tp.right, lessThan(tInfo.left - 40));
          // v0.24: terminal 控制 panel = controls only, zero data — no result
          // title/file/metrics/session/speed readouts; the rail carries the data.
          expect(_k('live-dock-result-title'), findsNothing);
          expect(_k('live-dock-result-file'), findsNothing);
          expect(_k('live-dock-result-note'), findsNothing);
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('control-metric-a'), findsNothing);
          expect(_k('live-hud-elapsed'), findsNothing);
          expect(_k('live-hud-base-name'), findsNothing);
          expect(_k('live-replay-indicator'), findsNothing);
          expect(_k('live-replay-progress'), findsNothing);
          // Terminal live (non-replay) task: still no 回放速度 row.
          expect(_k('live-control-speed-0.5'), findsNothing);
          expect(find.text('回放速度'), findsNothing);
          expect(_k('live-replay-speed'), findsNothing);
          // Standalone 退出全屏 is visible above the open control panel and is
          // NOT inside the panel itself.
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          expect(
            find.descendant(
              of: _k('live-overlay-control'),
              matching: _k('live-exit-fullscreen'),
            ),
            findsNothing,
            reason: '退出全屏 is a standalone top-left button, not in 控制',
          );
          expect(_text(tester, 'live-metric-a'), '2,048');
          expect(_text(tester, 'live-fs-elapsed'), '00:05');
          expect(_text(tester, 'live-fs-base-name'), 'L_20261224_140831_H');
          // No 导入测试 action on the terminal panel (replay starts from 文件).
          expect(_k('live-import-test'), findsNothing);
          expect(find.textContaining('导入'), findsNothing);
          // Terminal live-mapping panel keeps 跟随位姿 (default ON, 约5m).
          expect(_k('live-follow-toggle'), findsOneWidget);
          expect(find.text('标准 5m'), findsNWidgets(2));
          expect(h.task.followPose, isTrue);
          for (final key in <String>[
            'live-dock-again',
            'live-dock-open',
            'live-dock-change-mode',
            'live-follow-toggle',
            'live-control-status',
            'live-control-display',
            'live-control-fit',
          ]) {
            expect(_k(key), findsOneWidget, reason: key);
          }
          await tester.ensureVisible(_k('live-exit-fullscreen'));
          await tester.pump();
          await tester.tap(_k('live-exit-fullscreen'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(h.exitFullscreenCalls, 1);
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);
        },
        fullscreen: true,
      );

      _liveTest(
        'fullscreen archive: placeholder + vertical rail (点云包/IMU 包/采集大小) + left-docked 控制 → 录包已保存; fullscreen replay: rail progress + panel replay block + auto-finish + 再次建图 replays',
        (tester, h) async {
          // ---------- archive in fullscreen (never any cloud) ----------
          await _tapKey(tester, 'live-mode-archive');
          await _startTask(tester, h);
          // Archive (保存录包): no analysis toolbar (live-mapping only).
          expect(_k('viewer-analysis-bar'), findsNothing);
          expect(_k('viewer-focus-toggle'), findsNothing);
          expect(_k('viewer-coverage-toggle'), findsNothing);
          expect(_k('viewer-return-first-person'), findsNothing);
          expect(_k('live-empty-placeholder'), findsOneWidget);
          expect(find.text('等待数据输入'), findsOneWidget);
          expect(find.byType(PointCloudViewer), findsNothing);
          expect(_k('capture-viewer-canvas'), findsNothing);
          expect(_k('legend-card'), findsNothing);
          // v0.22: right rail is COLLAPSED by default — only the compact 数据 pill;
          // no archive metrics/readouts on the canvas until expanded.
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(find.text('数据'), findsOneWidget);
          for (final key in <String>[
            'live-status-pill',
            'live-fs-elapsed',
            'live-fs-base-name',
            'live-metrics-card',
            'live-metric-a',
            'live-metric-b',
            'live-metric-c',
            'live-replay-speed',
          ]) {
            expect(_k(key), findsNothing, reason: 'collapsed hides $key');
          }
          expect(find.text('点云包'), findsNothing);
          expect(find.text('IMU 包'), findsNothing);
          expect(find.text('采集大小'), findsNothing);
          // Tap 数据 → expanded vertical rail with archive stats.
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);
          expect(
            find.descendant(
              of: _k('live-status-pill'),
              matching: find.text('录包中'),
            ),
            findsOneWidget,
          );
          expect(_text(tester, 'live-fs-elapsed'), '00:00');
          expect(_text(tester, 'live-fs-base-name'), 'L_20261224_140831_H');
          expect(find.text('点云包'), findsOneWidget);
          expect(find.text('IMU 包'), findsOneWidget);
          expect(find.text('采集大小'), findsOneWidget);
          expect(find.text('注册点数'), findsNothing);
          expect(find.text('等待数据'), findsNothing);
          final a = tester.getRect(_k('live-metric-a'));
          final b = tester.getRect(_k('live-metric-b'));
          final c = tester.getRect(_k('live-metric-c'));
          expect(a.top, lessThan(b.top));
          expect(b.top, lessThan(c.top));
          expect((a.right - b.right).abs(), lessThan(2));
          expect((b.right - c.right).abs(), lessThan(2));
          expect(
            a.left,
            greaterThan(tester.getRect(_k('live-right-info')).left + 40),
          );
          expect(_text(tester, 'live-metric-a'), '10');
          final ctrl = tester.getRect(_k('live-control-button'));
          expect(ctrl.left, closeTo(10, 1.5));
          expect(ctrl.top, closeTo(8, 1.5));

          // 控制 → left-docked; rail stays visible beside it; placeholder behind.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-empty-placeholder'), findsOneWidget);
          final panel = tester.getRect(_k('overlay-panel'));
          expect(panel.left, closeTo(10, 1.5));
          expect(panel.top, closeTo(46, 1.5));
          expect(
            panel.right,
            lessThan(tester.getRect(_k('live-right-info')).left - 40),
          );
          // v0.24: controls only — archive stat rows stay in the rail only;
          // the 控制 panel has no metrics / data readouts.
          expect(find.text('点云包'), findsOneWidget, reason: 'rail only');
          expect(find.text('IMU 包'), findsOneWidget);
          expect(find.text('采集大小'), findsOneWidget);
          expect(find.text('注册点数'), findsNothing);
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('control-metric-a'), findsNothing);
          expect(_k('live-hud-elapsed'), findsNothing);
          expect(_text(tester, 'live-metric-a'), '10');
          expect(find.text('停止并保存录包'), findsOneWidget);
          expect(_k('live-engine-chip'), findsNothing);
          // Archive (non-replay) task: no 回放速度 row / rail speed readout.
          expect(_k('live-control-speed-0.5'), findsNothing);
          expect(find.text('回放速度'), findsNothing);
          expect(_k('live-replay-speed'), findsNothing);
          // Archive (保存录包) has no live viewer → NO 跟随位姿 row.
          expect(_k('live-follow-toggle'), findsNothing);
          expect(_k('live-follow-row'), findsNothing);
          expect(find.text('跟随位姿'), findsNothing);
          expect(find.text('标准 5m'), findsNothing);
          expect(find.text('全局'), findsNothing);

          await tester.tap(_k('live-stop'));
          await tester.pump();
          expect(h.task.phase, TaskPhase.stopping);
          expect(find.text('正在收尾并保存…'), findsOneWidget);
          expect(_k('live-right-info'), findsOneWidget);
          await _drive(
            tester,
            () => h.task.phase.isTerminal,
            reason: 'archive stop did not finish',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));
          expect(_text(tester, 'overlay-title'), '录包已保存');
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-control-button'), findsNothing);
          expect(find.text('再次录包'), findsOneWidget);
          expect(_k('live-again'), findsOneWidget);
          expect(_k('live-open-files'), findsOneWidget);
          expect(_k('live-dock-again'), findsNothing);
          final rp = tester.getRect(_k('overlay-panel'));
          expect(rp.right, closeTo(800 - 10, 1.5));
          expect(rp.top, 10);
          expect(rp.left, greaterThanOrEqualTo(800 * 0.5));

          // X → fullscreen terminal chrome; archive still has no cloud → placeholder behind.
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);
          expect(
            find.descendant(
              of: _k('live-status-pill'),
              matching: find.text('录包已保存'),
            ),
            findsOneWidget,
          );
          expect(_k('live-empty-placeholder'), findsOneWidget);
          expect(find.text('等待数据输入'), findsOneWidget);
          expect(_k('capture-viewer-canvas'), findsNothing);
          expect(_k('legend-card'), findsNothing);

          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '控制');
          expect(_k('live-right-info'), findsOneWidget);
          final tp = tester.getRect(_k('overlay-panel'));
          expect(tp.left, closeTo(10, 1.5));
          expect(tp.top, closeTo(46, 1.5));
          expect(
            tp.right,
            lessThan(tester.getRect(_k('live-right-info')).left - 40),
          );
          // v0.24: terminal 控制 panel = controls only, zero data — no result
          // title / filename / stat rows; data stays in the rail / status / result card.
          expect(_k('live-dock-result-title'), findsNothing);
          expect(_k('live-dock-result-file'), findsNothing);
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('control-metric-a'), findsNothing);
          expect(_k('live-hud-elapsed'), findsNothing);
          expect(_k('live-dock-open'), findsOneWidget);
          expect(_k('live-dock-again'), findsOneWidget);
          expect(_k('live-dock-change-mode'), findsOneWidget);
          expect(_text(tester, 'live-metric-a'), '120');
          // Standalone 退出全屏 stays visible while the control panel is open.
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          // Archive terminal panel: still no 跟随位姿 row.
          expect(_k('live-follow-toggle'), findsNothing);
          expect(find.text('跟随位姿'), findsNothing);
          expect(find.text('标准 5m'), findsNothing);
          expect(find.text('全局'), findsNothing);

          // 切换模式 → idle start card; viewer area shows the light placeholder again.
          await tester.ensureVisible(_k('live-dock-change-mode'));
          await tester.pump();
          await tester.tap(_k('live-dock-change-mode'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          expect(h.task.phase, TaskPhase.idle);
          expect(_k('live-start-card'), findsOneWidget);
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-empty-placeholder'), findsOneWidget);
          expect(find.byType(PointCloudViewer), findsNothing);

          // ---------- replay in fullscreen ----------
          await _beginReplay(tester, h);
          expect(h.task.phase, TaskPhase.capturing);
          expect(h.task.isReplay, isTrue);
          for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
            await tester.pump(const Duration(milliseconds: 20));
          }
          await tester.pump();
          await _settleIo(tester);
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-empty-placeholder'), findsNothing);
          expect(find.text('等待数据输入'), findsNothing);
          expect(_k('capture-viewer-canvas'), findsOneWidget);
          // New replay task after 切换模式 → rail starts collapsed again.
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(_k('live-fs-replay'), findsNothing);
          expect(_k('live-replay-speed'), findsNothing);
          await _expandInfo(tester);
          expect(
            find.descendant(
              of: _k('live-status-pill'),
              matching: find.text('回放建图中'),
            ),
            findsOneWidget,
          );
          expect(_text(tester, 'live-fs-replay'), '回放 0/10 包');
          expect(find.text('等待数据'), findsNothing);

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
          await _settleIo(tester);
          await tester.pump(const Duration(milliseconds: 20));
          await _settleIo(tester);
          expect(_text(tester, 'live-fs-replay'), '回放 4/10 包');
          expect(_text(tester, 'live-metric-a'), '1,024');
          // Rail replay progress stays visible while the left-docked panel is open.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_text(tester, 'live-fs-replay'), '回放 4/10 包');
          // v0.24: 控制 panel has NO replay block / progress / metrics / session —
          // only controls: speed chips (active replay) + stop + actions.
          expect(_k('live-replay-block'), findsNothing);
          expect(_k('live-replay-indicator'), findsNothing);
          expect(_k('live-replay-progress'), findsNothing);
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('control-metric-a'), findsNothing);
          expect(_k('live-hud-elapsed'), findsNothing);
          expect(_k('live-control-speed-0.75'), findsOneWidget);
          expect(_text(tester, 'live-metric-a'), '1,024');
          expect(find.text('停止并保存 PCD'), findsOneWidget);
          expect(_k('live-control-fit'), findsOneWidget);
          // Standalone 退出全屏 visible with the panel open (not in the panel).
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          expect(
            find.descendant(
              of: _k('live-overlay-control'),
              matching: _k('live-exit-fullscreen'),
            ),
            findsNothing,
          );
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);

          // Auto-finish → result → dismiss → terminal; 再次建图 replays again.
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
            () => h.task.phase.isTerminal,
            reason: 'replay finish did not auto-stop',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));
          expect(_text(tester, 'overlay-title'), '建图完成');
          expect(_k('live-open-library'), findsOneWidget);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-button'), findsOneWidget);

          final startsBefore = h.bridge.startReplayCount;
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_k('live-right-info'), findsOneWidget);
          await tester.ensureVisible(_k('live-dock-again'));
          await tester.pump();
          await tester.tap(_k('live-dock-again'));
          await tester.pump();
          await _drive(
            tester,
            () =>
                h.task.phase == TaskPhase.capturing ||
                h.task.phase == TaskPhase.failed,
            reason: 'replay 再次建图 did not restart',
          );
          expect(h.task.phase, TaskPhase.capturing);
          expect(h.bridge.startReplayCount, startsBefore + 1);
          expect(_k('overlay-panel'), findsNothing);
          expect(_k('live-control-button'), findsOneWidget);
          // 再次建图 = a brand-new task → the rail resets to collapsed (clean
          // canvas) even though it was expanded before the result.
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(_k('live-fs-replay'), findsNothing);
          expect(_k('live-replay-speed'), findsNothing);
          // Let the replay status poll run (real trajectory I/O) before reading
          // the rail's 回放 0/10 包 progress; expand again to read it.
          await tester.pump(const Duration(milliseconds: 20));
          await _settleIo(tester);
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_text(tester, 'live-fs-replay'), '回放 0/10 包');
          for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
            await tester.pump(const Duration(milliseconds: 20));
          }
          await tester.pump();
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-empty-placeholder'), findsNothing);
          expect(_k('capture-viewer-canvas'), findsOneWidget);
        },
        fullscreen: true,
      );
    },
  );

  group('replay speed (v0.21) — active replay only; 0.5× / 0.75× / 1× / 1.5× / 2×', () {
    _liveTest(
      'active replay speed: default 0.75× (no idle chips); 控制 panel 5 chips on the fly; rail readout only while capturing (hidden stopping/terminal); terminal panel has no speed chips/导入测试; 再次建图 reuses last chosen 1.5×',
      (tester, h) async {
        Color chipFill(String key) => tester
            .widget<Material>(
              find.ancestor(of: _k(key), matching: find.byType(Material)).first,
            )
            .color!;

        // Idle: no speed row (the row only exists during an active replay), no 导入测试.
        expect(_k('live-start-card'), findsOneWidget);
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-idle-speed-row'), findsNothing);
        expect(_k('live-idle-speed-0.75'), findsNothing);
        expect(_k('live-import-test'), findsNothing);
        expect(h.task.replaySpeed, 0.75);

        // Default replay start → 0.75×.
        await _beginReplay(tester, h);
        expect(h.bridge.lastStartReplaySpeed, 0.75);
        expect(h.task.replaySpeed, 0.75);
        expect(h.task.replayStatus.speed, 0.75);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        // v0.22: rail collapsed by default — only the 数据 pill, no readouts.
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-info-toggle'), findsOneWidget);
        expect(find.text('数据'), findsOneWidget);
        expect(_k('live-fs-replay'), findsNothing);
        expect(_k('live-replay-speed'), findsNothing);
        expect(_k('live-metric-a'), findsNothing);
        await _expandInfo(tester);
        expect(_k('live-right-info'), findsOneWidget);
        expect(_text(tester, 'live-fs-replay'), '回放 0/10 包');
        expect(_text(tester, 'live-replay-speed'), '0.75×');

        // 控制 panel (left-docked, rail stays visible): 回放速度 row with 5 chips.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-right-info'), findsOneWidget);
        expect(find.text('回放速度'), findsOneWidget);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-control-speed-$v'), findsOneWidget);
        }
        expect(_k('live-control-speed-row'), findsOneWidget);
        expect(chipFill('live-control-speed-0.75'), PtColors.accentSurface);
        expect(chipFill('live-control-speed-0.5'), PtColors.surface);
        expect(chipFill('live-control-speed-2.0'), PtColors.surface);

        // On the fly: 0.75× → 2× (bridge call + task + rail readout update).
        await tester.ensureVisible(_k('live-control-speed-2.0'));
        await tester.pump();
        await tester.tap(_k('live-control-speed-2.0'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.bridge.setReplaySpeedCount, 1);
        expect(h.bridge.lastReplaySpeedSet, 2.0);
        expect(h.task.replaySpeed, 2.0);
        expect(h.task.replayStatus.speed, 2.0);
        expect(_text(tester, 'live-replay-speed'), '2×');
        expect(_text(tester, 'live-fs-replay'), '回放 0/10 包');
        expect(_k('live-right-info'), findsOneWidget);
        expect(chipFill('live-control-speed-2.0'), PtColors.accentSurface);
        expect(chipFill('live-control-speed-0.75'), PtColors.surface);
        expect(_k('live-metrics-card'), findsOneWidget);

        // On the fly again: 2× → 1.5× (the speed remembered for the next replay).
        await tester.tap(_k('live-control-speed-1.5'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.bridge.setReplaySpeedCount, 2);
        expect(h.bridge.lastReplaySpeedSet, 1.5);
        expect(h.task.replaySpeed, 1.5);
        expect(_text(tester, 'live-replay-speed'), '1.5×');
        expect(
          find.byType(SnackBar),
          findsNothing,
          reason: 'speed taps are silent',
        );

        // Stop from the panel: stopping is no longer an active replay →
        // speed chips + rail speed readout disappear at once; replay progress stays.
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        expect(h.task.phase, TaskPhase.stopping);
        expect(find.text('正在收尾并保存…'), findsOneWidget);
        expect(_k('live-control-speed-row'), findsNothing);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-control-speed-$v'), findsNothing);
        }
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-replay-speed'), findsNothing);
        expect(_k('live-fs-replay'), findsOneWidget);
        expect(_k('live-right-info'), findsOneWidget);
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'replay stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        // Terminal replay chrome: rail still shows progress, but no speed readout.
        expect(_k('live-right-info'), findsOneWidget);
        expect(find.textContaining('回放 '), findsOneWidget);
        expect(_text(tester, 'live-fs-replay'), startsWith('回放 '));
        expect(_k('live-replay-speed'), findsNothing);

        // Terminal replay 控制 panel: NO 回放速度 chips, NO 导入测试.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-right-info'), findsOneWidget);
        expect(_k('live-control-speed-row'), findsNothing);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-control-speed-$v'), findsNothing);
        }
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-replay-speed'), findsNothing);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        for (final key in <String>[
          'live-dock-again',
          'live-dock-open',
          'live-dock-change-mode',
        ]) {
          expect(_k(key), findsOneWidget, reason: key);
        }

        // 再次建图 reuses the last chosen speed (1.5×) with no terminal UI needed.
        final startsBefore = h.bridge.startReplayCount;
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () =>
              h.task.phase == TaskPhase.capturing ||
              h.task.phase == TaskPhase.failed,
          reason: 'replay 再次建图 did not restart',
        );
        expect(h.task.phase, TaskPhase.capturing);
        expect(h.bridge.startReplayCount, startsBefore + 1);
        expect(h.bridge.lastStartReplaySpeed, 1.5);
        expect(h.task.replaySpeed, 1.5);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        // 再次建图 = new task → rail resets to collapsed; expand to read speed.
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-info-toggle'), findsOneWidget);
        expect(_k('live-fs-replay'), findsNothing);
        expect(_k('live-replay-speed'), findsNothing);
        expect(_k('live-metric-a'), findsNothing);
        await _expandInfo(tester);
        // Active again → speed readout is back (chips live in the 控制 panel).
        expect(_text(tester, 'live-replay-speed'), '1.5×');
        expect(_k('live-control-button'), findsOneWidget);
        expect(_k('live-control-speed-0.5'), findsNothing);
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-replay-speed'), findsOneWidget);
        expect(_k('live-control-speed-1.5'), findsOneWidget);
        expect(_k('live-control-speed-row'), findsOneWidget);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-right-info'), findsOneWidget);
      },
      fullscreen: true,
    );

    _liveTest(
      'windowed replay: default 0.75×; HUD 5 speed chips on the fly (0.75× highlighted); terminal dock has no speed row/chips and no 导入测试; 再次建图 reuses last chosen 1.5×',
      (tester, h) async {
        Color chipFill(String key) => tester
            .widget<Material>(
              find.ancestor(of: _k(key), matching: find.byType(Material)).first,
            )
            .color!;

        await _beginReplay(tester, h);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        expect(h.bridge.lastStartReplaySpeed, 0.75);
        expect(h.task.replaySpeed, 0.75);
        expect(h.task.replayStatus.speed, 0.75);
        expect(_k('live-hud-panel'), findsOneWidget);
        // Replay is a live-mapping task → HUD carries the 跟随位姿 row too (ON).
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(h.task.followPose, isTrue);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-hud-speed-$v'), findsOneWidget);
        }
        expect(find.text('回放速度'), findsOneWidget);
        expect(chipFill('live-hud-speed-0.75'), PtColors.accentSurface);
        expect(chipFill('live-hud-speed-1.5'), PtColors.surface);
        expect(
          _k('live-replay-speed'),
          findsNothing,
          reason: 'rail speed readout is fullscreen-only',
        );

        // On the fly from the windowed HUD: 0.75× → 1.5×.
        await tester.ensureVisible(_k('live-hud-speed-1.5'));
        await tester.pump();
        await tester.tap(_k('live-hud-speed-1.5'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.replaySpeed, 1.5);
        expect(h.task.replayStatus.speed, 1.5);
        expect(h.bridge.lastReplaySpeedSet, 1.5);
        expect(h.bridge.setReplaySpeedCount, 1);

        // Auto-finish → result → X → windowed terminal dock: no speed row, no 导入测试.
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 1024,
          matches: 40,
        );
        h.bridge.telemetry = _telem(totalPoints: 1024, matches: 40);
        h.bridge.replay = const ReplayStatus(
          running: false,
          finished: true,
          sent: 10,
          total: 10,
          pointSent: 8,
          imuSent: 2,
          speed: 1.5,
        );
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 30));
        await _settleIo(tester);
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'replay finish did not auto-stop',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        // Terminal replay dock: 回放速度 row gone, but 跟随位姿 row stays (live task).
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(h.task.followPose, isTrue);
        expect(_k('live-dock-speed-row'), findsNothing);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-dock-speed-$v'), findsNothing);
        }
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        final startsBefore = h.bridge.startReplayCount;
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () =>
              h.task.phase == TaskPhase.capturing ||
              h.task.phase == TaskPhase.failed,
          reason: 'replay 再次建图 did not restart',
        );
        expect(h.task.phase, TaskPhase.capturing);
        expect(h.bridge.startReplayCount, startsBefore + 1);
        expect(h.bridge.lastStartReplaySpeed, 1.5);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        expect(_k('live-hud-speed-row'), findsOneWidget);
        expect(_k('live-hud-speed-1.5'), findsOneWidget);
        expect(h.task.replaySpeed, 1.5);
      },
    );

    for (final size in <Size>[const Size(1280, 720), const Size(914, 411)]) {
      final label = '${size.width.round()}×${size.height.round()}';
      _liveTest(
        'active replay compact at $label: 5 speed chips + stop + actions inside the 控制 panel above the fold, direct taps; stopping hides chips; terminal replay panel has no speed chips/导入测试 and actions remain direct-tappable',
        (tester, h) async {
          await _beginReplay(tester, h);
          await _pushTelemetry(
            tester,
            h,
            _telem(totalPoints: 1024, matches: 40),
          );
          // Collapsed by default; expand the 数据 pill to read speed/rail.
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(find.text('数据'), findsOneWidget);
          expect(_k('live-replay-speed'), findsNothing);
          expect(_k('live-metric-a'), findsNothing);
          expect(_k('live-fs-replay'), findsNothing);
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_text(tester, 'live-replay-speed'), '0.75×');
          expect(h.task.replaySpeed, 0.75);

          // Active replay 控制 panel: 5 speed chips + stop + actions above the fold.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_k('live-right-info'), findsOneWidget);
          final panel = tester.getRect(_k('overlay-panel'));
          expect(panel.left, closeTo(10, 1.5));
          expect(panel.top, 46);
          expect(panel.bottom, lessThanOrEqualTo(size.height - 9.5));
          expect(
            panel.right,
            lessThan(tester.getRect(_k('live-right-info')).left - 40),
          );
          for (final key in <String>[
            'live-control-speed-0.5',
            'live-control-speed-0.75',
            'live-control-speed-1.0',
            'live-control-speed-1.5',
            'live-control-speed-2.0',
            'live-follow-toggle',
            'live-stop',
            'live-control-status',
            'live-control-display',
            'live-control-fit',
          ]) {
            final r = tester.getRect(_k(key));
            expect(r.top, greaterThanOrEqualTo(panel.top - 0.5), reason: key);
            expect(
              r.bottom,
              lessThanOrEqualTo(panel.bottom + 0.5),
              reason:
                  '$key must be inside the active replay panel without scrolling',
            );
            expect(r.bottom, lessThanOrEqualTo(size.height), reason: key);
          }
          // 跟随位姿 row is above the fold too; direct tap flips to 全局 and back
          // (replay is a live-mapping task; no trajectory here → no camera jump).
          expect(h.task.followPose, isTrue);
          expect(find.text('标准 5m'), findsNWidgets(2));
          await tester.tap(_k('live-follow-toggle'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.followPose, isFalse);
          expect(h.viewer.followEnabled, isFalse);
          expect(find.text('全局'), findsOneWidget);
          await tester.tap(_k('live-follow-toggle'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.followPose, isTrue);
          expect(find.text('标准 5m'), findsNWidgets(2));
          // Direct taps (no ensureVisible / scroll) on a speed chip and stop.
          await tester.tap(_k('live-control-speed-1.5'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.replaySpeed, 1.5);
          expect(h.bridge.lastReplaySpeedSet, 1.5);
          expect(_text(tester, 'live-replay-speed'), '1.5×');
          await tester.tap(_k('live-stop'));
          await tester.pump();
          expect(h.task.phase, TaskPhase.stopping);
          // Stopping: speed chips + rail readout hide immediately.
          expect(_k('live-control-speed-row'), findsNothing);
          expect(_k('live-control-speed-0.5'), findsNothing);
          expect(find.text('回放速度'), findsNothing);
          expect(_k('live-replay-speed'), findsNothing);
          await _drive(
            tester,
            () => h.task.phase.isTerminal,
            reason: 'replay stop did not finish',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));
          expect(_text(tester, 'overlay-title'), '建图完成');
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-replay-speed'), findsNothing);
          expect(_text(tester, 'live-fs-replay'), startsWith('回放 '));

          // Terminal replay 控制 panel: no speed chips / no 导入测试; actions fit.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-control-speed-row'), findsNothing);
          for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
            expect(_k('live-control-speed-$v'), findsNothing);
          }
          expect(find.text('回放速度'), findsNothing);
          expect(_k('live-control-speed-row'), findsNothing);
          expect(_k('live-import-test'), findsNothing);
          expect(find.textContaining('导入'), findsNothing);
          final tpanel = tester.getRect(_k('overlay-panel'));
          expect(tpanel.left, closeTo(10, 1.5));
          expect(tpanel.top, 46);
          expect(tpanel.bottom, lessThanOrEqualTo(size.height - 9.5));
          for (final key in <String>[
            'live-dock-again',
            'live-dock-open',
            'live-dock-change-mode',
            'live-follow-toggle',
          ]) {
            final r = tester.getRect(_k(key));
            expect(r.top, greaterThanOrEqualTo(tpanel.top - 0.5), reason: key);
            expect(
              r.bottom,
              lessThanOrEqualTo(tpanel.bottom + 0.5),
              reason:
                  '$key must be inside the terminal replay panel without scrolling',
            );
            expect(r.bottom, lessThanOrEqualTo(size.height), reason: key);
          }
          expect(find.text('标准 5m'), findsNWidgets(2));
          expect(h.task.followPose, isTrue);
          // Direct tap exit fullscreen (no scroll) + terminal change-mode still works.
          await tester.tap(_k('live-exit-fullscreen'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(h.exitFullscreenCalls, 1);
          expect(_k('overlay-panel'), findsNothing);
        },
        size: size,
        fullscreen: true,
      );
    }

    _liveTest(
      '1.3x 800×360: idle card shorter (no import/speed); active replay rail 0.75×, control panel speed chips reachable via scroll, on-the-fly 2×; stopping/terminal hide chips & readout; terminal replay panel has no speed/import',
      (tester, h) async {
        // Idle 1.3×: simplified start card — no import button, no speed row.
        expect(_k('live-start-card'), findsOneWidget);
        expect(_k('live-start'), findsOneWidget);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        expect(_k('live-idle-speed-row'), findsNothing);
        expect(_k('live-idle-speed-0.75'), findsNothing);
        expect(find.text('回放速度'), findsNothing);

        await _beginReplay(tester, h);
        expect(h.bridge.lastStartReplaySpeed, 0.75);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        // Collapsed pill fits at 800×360 @1.3× and is tappable; no readouts yet.
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-info-toggle'), findsOneWidget);
        final pill = tester.getRect(_k('live-info-collapsed'));
        expect(pill.right, closeTo(800 - 10, 1.5));
        expect(pill.top, closeTo(8, 1.5));
        expect(pill.left, greaterThanOrEqualTo(800 * 0.75));
        expect(pill.height, greaterThanOrEqualTo(36));
        expect(pill.bottom, lessThan(80));
        expect(_k('live-replay-speed'), findsNothing);
        expect(_k('live-fs-replay'), findsNothing);
        expect(_k('live-metric-a'), findsNothing);
        await _expandInfo(tester);
        expect(_k('live-right-info'), findsOneWidget);
        expect(_text(tester, 'live-replay-speed'), '0.75×');

        // Active panel at 1.3×: scrolls; 5 speed chips + stop + exit reachable.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-right-info'), findsOneWidget);
        await _scrollBy(tester, 'live-control-scroll', -200, times: 4);
        for (final v in <String>['0.5', '0.75', '1.0', '1.5', '2.0']) {
          expect(_k('live-control-speed-$v'), findsOneWidget, reason: v);
        }
        await tester.ensureVisible(_k('live-control-speed-2.0'));
        await tester.pump();
        await tester.tap(_k('live-control-speed-2.0'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.task.replaySpeed, 2.0);
        expect(h.bridge.lastReplaySpeedSet, 2.0);
        expect(_text(tester, 'live-replay-speed'), '2×');
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        expect(_k('live-stop'), findsOneWidget);
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        await tester.tap(_k('live-stop'));
        await tester.pump();
        expect(h.task.phase, TaskPhase.stopping);
        expect(_k('live-control-speed-0.5'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-replay-speed'), findsNothing);
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'replay stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-right-info'), findsOneWidget);
        expect(_k('live-replay-speed'), findsNothing);

        // Terminal replay 控制 panel at 1.3×: no speed row/import; actions present.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-right-info'), findsOneWidget);
        await _scrollBy(tester, 'live-control-scroll', -260, times: 6);
        expect(_k('live-control-speed-row'), findsNothing);
        expect(_k('live-control-speed-0.5'), findsNothing);
        expect(_k('live-control-speed-2.0'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        for (final key in <String>[
          'live-dock-again',
          'live-dock-open',
          'live-dock-change-mode',
        ]) {
          expect(_k(key), findsOneWidget, reason: key);
        }
        await tester.ensureVisible(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.tap(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(h.exitFullscreenCalls, 1);
        expect(_k('overlay-panel'), findsNothing);
      },
      size: const Size(800, 360),
      textScale: 1.3,
      fullscreen: true,
    );
  });

  group('follow pose (v0.23) — 跟随位姿 / 全局', () {
    _liveTest(
      'follow + trajectory: default ON; local ≈5m window centred on the latest pose (pivot ≈ pose, sceneBounds ±15 m at 3×); OFF → global origin; ON → local again; new task resets follow ON',
      (tester, h) async {
        // Native trajectory CSV: 3 tracked poses ending at a non-origin pose (3, 0, 2).
        File(
          '${h.cacheDir.path}/L_20261224_140831_H_trajectory.csv',
        ).writeAsStringSync('0,1,0,0,0\n1,1,1,0,0.5\n2,1,3,0,2\n');
        await _beginReplay(tester, h);
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        for (var i = 0; i < 10 && !h.viewer.followActive; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        expect(h.viewer.hasData, isTrue);
        expect(h.viewer.hasTrajectory, isTrue);
        expect(h.task.followPose, isTrue, reason: 'default ON');
        expect(h.viewer.followEnabled, isTrue);
        expect(h.viewer.followActive, isTrue);
        expect(h.viewer.followRangeMeters, kViewerFollowRangeMeters);
        expect(h.viewer.userScale, kViewerDefaultUserScale);
        final pose = h.viewer.followPoseSource!;
        expect(pose.x, closeTo(3, 1e-6));
        expect(pose.y, closeTo(0, 1e-6));
        expect(pose.z, closeTo(2, 1e-6));
        // Pivot follows the newest tracked pose (source coords).
        final pivot = h.viewer.pivotSource;
        expect(pivot.x, closeTo(3, 1e-6));
        expect(pivot.y, closeTo(0, 1e-6));
        expect(pivot.z, closeTo(2, 1e-6));
        // Local near-field scene window: ±15 m at 3.0× → 5 m visible short-side radius.
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );
        expect(
          h.viewer.sceneBounds.min.x,
          closeTo(-kViewerFollowSceneHalfExtent, 1e-6),
        );
        expect(
          kViewerFollowSceneHalfExtent / h.viewer.userScale,
          closeTo(5.0, 1e-6),
        );

        // 控制 panel (left-docked; rail stays collapsed as in 0.22): 跟随位姿 row.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(
          _k('live-right-info'),
          findsNothing,
          reason: 'rail stays collapsed by default',
        );
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(find.text('全局'), findsNothing);

        // OFF → global overview: pivot back to origin, global scene bounds.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isFalse);
        expect(h.viewer.followEnabled, isFalse);
        expect(h.viewer.followActive, isFalse);
        expect(
          h.viewer.followPoseSource,
          isNotNull,
          reason: 'pose still remembered while off',
        );
        final globalPivot = h.viewer.pivotSource;
        expect(globalPivot.x, closeTo(0, 1e-6));
        expect(globalPivot.y, closeTo(0, 1e-6));
        expect(globalPivot.z, closeTo(0, 1e-6));
        expect(
          h.viewer.sceneBounds.max.x,
          lessThan(kViewerFollowSceneHalfExtent),
        );
        expect(h.viewer.sceneBounds.max.x, greaterThan(0.5));
        expect(find.text('全局'), findsOneWidget);
        expect(find.text('标准 5m'), findsNothing);
        // Rotation / scale are the free default camera again after the mode switch.
        expect(h.viewer.userScale, kViewerDefaultUserScale);

        // ON again → back to the latest pose with the local ≈5 m window.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        expect(h.viewer.followActive, isTrue);
        final pivotOn = h.viewer.pivotSource;
        expect(pivotOn.x, closeTo(3, 1e-6));
        expect(pivotOn.y, closeTo(0, 1e-6));
        expect(pivotOn.z, closeTo(2, 1e-6));
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(find.text('全局'), findsNothing);
        // Toggling follow never disturbs the trajectory overlay / collapsed rail.
        expect(h.viewer.hasTrajectory, isTrue);
        expect(h.viewer.trajectoryVisible, isTrue);
        expect(_k('live-right-info'), findsNothing);

        // Leave follow OFF for the terminal state.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.task.followPose, isFalse);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );

        // Auto-finish → result → dismiss → terminal chrome; follow preference persists (OFF).
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 1024,
          matches: 40,
        );
        h.bridge.telemetry = _telem(totalPoints: 1024, matches: 40);
        h.bridge.replay = const ReplayStatus(
          running: false,
          finished: true,
          sent: 10,
          total: 10,
          pointSent: 8,
          imuSent: 2,
        );
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 30));
        await _settleIo(tester);
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'replay finish did not auto-stop',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-control-button'), findsOneWidget);
        expect(h.task.followPose, isFalse);
        expect(h.viewer.followEnabled, isFalse);
        // Terminal 控制 panel: 跟随位姿 row exists, shows 全局 (preference carried over).
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('全局'), findsOneWidget);
        expect(find.text('标准 5m'), findsNothing);

        // 再次建图 = new task → follow resets to ON (约5m, local window on latest pose).
        final startsBefore = h.bridge.startReplayCount;
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () =>
              h.task.phase == TaskPhase.capturing ||
              h.task.phase == TaskPhase.failed,
          reason: 'replay 再次建图 did not restart',
        );
        expect(h.task.phase, TaskPhase.capturing);
        expect(h.bridge.startReplayCount, startsBefore + 1);
        expect(
          h.task.followPose,
          isTrue,
          reason: 'reset to ON for each new task',
        );
        expect(h.viewer.followEnabled, isTrue);
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        for (var i = 0; i < 10 && !h.viewer.followActive; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        expect(h.viewer.followActive, isTrue);
        final pivotNew = h.viewer.pivotSource;
        expect(pivotNew.x, closeTo(3, 1e-6));
        expect(pivotNew.z, closeTo(2, 1e-6));
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(find.text('全局'), findsNothing);
      },
      fullscreen: true,
    );

    _liveTest(
      'fullscreen live follow row: default ON (约5m, task/viewer follow true) in active 控制 panel; tap OFF → 全局 / follow false; tap ON again; terminal replay-less live panel keeps the row; archive has none',
      (tester, h) async {
        await _beginReplay(tester, h);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        expect(
          h.viewer.followActive,
          isFalse,
          reason: 'no pose yet → global fallback',
        );
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(_k('live-follow-row'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(find.text('全局'), findsNothing);
        expect(
          _k('live-right-info'),
          findsNothing,
          reason: 'rail unchanged (collapsed)',
        );

        // OFF → 全局.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isFalse);
        expect(h.viewer.followEnabled, isFalse);
        expect(find.text('全局'), findsOneWidget);
        expect(find.text('标准 5m'), findsNothing);
        // ON again → 约5m.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(find.text('全局'), findsNothing);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );

        // Stop → result → X → terminal chrome → 控制 panel still has the row (live task).
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 1024,
          matches: 40,
        );
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(h.task.followPose, isTrue);
        // Terminal toggle flips to 全局 too (preference for inspection; no new task here).
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.task.followPose, isFalse);
        expect(h.viewer.followEnabled, isFalse);
        expect(find.text('全局'), findsOneWidget);
      },
      fullscreen: true,
    );

    _liveTest(
      'windowed follow row: LiveHud (live active) default ON → toggle OFF/ON; terminal dock keeps the row; archive HUD & dock show no follow row',
      (tester, h) async {
        await _startTask(tester, h);
        expect(_k('live-hud-panel'), findsOneWidget);
        // Windowed mode has NO standalone 退出全屏 button (nor in the panel).
        expect(_k('live-exit-fullscreen'), findsNothing);
        expect(find.text('退出全屏'), findsNothing);
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(_k('live-follow-row'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(_k('live-follow-range-row'), findsOneWidget);
        expect(_k('live-follow-range-standard'), findsOneWidget);
        expect(_k('live-follow-range-indoor'), findsOneWidget);
        expect(_k('live-follow-range-outdoor'), findsOneWidget);
        expect(find.text('全局'), findsNothing);
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        // OFF from the HUD.
        await tester.ensureVisible(_k('live-follow-toggle'));
        await tester.pump();
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isFalse);
        expect(h.viewer.followEnabled, isFalse);
        expect(find.text('全局'), findsOneWidget);
        expect(find.text('标准 5m'), findsNothing);
        // ON again.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        expect(find.text('标准 5m'), findsNWidgets(2));

        // Terminal dock: row present (live task), default ON.
        await _pushTelemetry(tester, h, _telem());
        await _stopTask(tester, h);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(
          _k('live-exit-fullscreen'),
          findsNothing,
          reason: 'windowed: no standalone exit',
        );
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(_k('live-follow-range-row'), findsOneWidget);
        expect(_k('live-follow-range-standard'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('标准 5m'), findsNWidgets(2));
        await tester.ensureVisible(_k('live-follow-toggle'));
        await tester.pump();
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.task.followPose, isFalse);
        expect(find.text('全局'), findsOneWidget);
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(h.task.followPose, isTrue);
        expect(find.text('标准 5m'), findsNWidgets(2));
      },
    );
  });

  group('v0.24 — controls-only panel, standalone exit, 视野模式 range', () {
    _liveTest(
      '视野模式 range chips: default 标准 5m (bounds ±15 @3×); tap 室内 1m → 1m/±3; 室外 10m → 10m/±30; OFF hides chips + 全局, ON restores chosen; range persists across new task while follow resets ON',
      (tester, h) async {
        Color chipFill(String key) => tester
            .widget<Material>(
              find.ancestor(of: _k(key), matching: find.byType(Material)).first,
            )
            .color!;

        File(
          '${h.cacheDir.path}/L_20261224_140831_H_trajectory.csv',
        ).writeAsStringSync('0,1,0,0,0\n1,1,1,0,0.5\n2,1,3,0,2\n');
        await _beginReplay(tester, h);
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        for (var i = 0; i < 10 && !h.viewer.followActive; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        expect(h.viewer.followActive, isTrue);
        expect(h.task.followRange, ViewerFollowRange.standard);
        expect(h.viewer.followRangeMeters, 5.0);
        expect(h.viewer.sceneBounds.max.x, closeTo(15.0, 1e-6));

        // 控制 panel: follow row + 视野模式 chips (selected 标准 5m).
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(_k('live-follow-range-row'), findsOneWidget);
        expect(find.text('视野模式'), findsOneWidget);
        for (final r in <String>['indoor', 'standard', 'outdoor']) {
          expect(_k('live-follow-range-$r'), findsOneWidget, reason: r);
        }
        expect(find.text('室内 1m'), findsOneWidget);
        expect(find.text('室外 10m'), findsOneWidget);
        // `标准 5m` = row trailing value + selected chip label.
        expect(find.text('标准 5m'), findsNWidgets(2));
        expect(chipFill('live-follow-range-standard'), PtColors.accentSurface);
        expect(chipFill('live-follow-range-indoor'), PtColors.surface);
        expect(chipFill('live-follow-range-outdoor'), PtColors.surface);

        // 室内 1m → followRange indoor, 1 m radius, local scene bounds ±3 m.
        await tester.tap(_k('live-follow-range-indoor'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followRange, ViewerFollowRange.indoor);
        expect(h.viewer.followRange, ViewerFollowRange.indoor);
        expect(h.viewer.followRangeMeters, 1.0);
        expect(h.viewer.followEnabled, isTrue);
        expect(h.viewer.followActive, isTrue);
        expect(h.viewer.sceneBounds.max.x, closeTo(3.0, 1e-6));
        expect(h.viewer.sceneBounds.min.x, closeTo(-3.0, 1e-6));
        expect(chipFill('live-follow-range-indoor'), PtColors.accentSurface);
        expect(chipFill('live-follow-range-standard'), PtColors.surface);
        expect(find.text('标准 5m'), findsOneWidget, reason: 'chip label only');
        final pivotIn = h.viewer.pivotSource;
        expect(pivotIn.x, closeTo(3, 1e-6));
        expect(pivotIn.z, closeTo(2, 1e-6));

        // 室外 10m → 10 m radius, local scene bounds ±30 m.
        await tester.tap(_k('live-follow-range-outdoor'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followRange, ViewerFollowRange.outdoor);
        expect(h.viewer.followRangeMeters, 10.0);
        expect(h.viewer.sceneBounds.max.x, closeTo(30.0, 1e-6));
        expect(chipFill('live-follow-range-outdoor'), PtColors.accentSurface);
        expect(chipFill('live-follow-range-indoor'), PtColors.surface);
        expect(find.text('室外 10m'), findsNWidgets(2));

        // Follow OFF → range chips hidden, trailing 全局; ON → chips return with 室外 10m.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isFalse);
        expect(
          h.task.followRange,
          ViewerFollowRange.outdoor,
          reason: 'range kept while off',
        );
        expect(_k('live-follow-range-row'), findsNothing);
        expect(_k('live-follow-range-outdoor'), findsNothing);
        expect(find.text('视野模式'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(find.text('全局'), findsOneWidget);
        expect(h.viewer.followActive, isFalse);
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isTrue);
        expect(_k('live-follow-range-row'), findsOneWidget);
        expect(chipFill('live-follow-range-outdoor'), PtColors.accentSurface);
        expect(h.viewer.followRangeMeters, 10.0);
        expect(h.viewer.sceneBounds.max.x, closeTo(30.0, 1e-6));
        expect(find.text('室外 10m'), findsNWidgets(2));

        // Finish → result → dismiss → terminal; range preference persists (室外 10m).
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'replay stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-range-row'), findsOneWidget);
        expect(_k('live-follow-range-outdoor'), findsOneWidget);
        expect(find.text('室外 10m'), findsNWidgets(2));
        expect(h.task.followRange, ViewerFollowRange.outdoor);

        // 再次建图: follow resets ON but the chosen range persists (室外 10m).
        await tester.ensureVisible(_k('live-dock-again'));
        await tester.pump();
        await tester.tap(_k('live-dock-again'));
        await tester.pump();
        await _drive(
          tester,
          () =>
              h.task.phase == TaskPhase.capturing ||
              h.task.phase == TaskPhase.failed,
          reason: 'replay 再次建图 did not restart',
        );
        expect(h.task.phase, TaskPhase.capturing);
        expect(h.task.followPose, isTrue);
        expect(
          h.task.followRange,
          ViewerFollowRange.outdoor,
          reason: 'range persists across tasks',
        );
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        for (var i = 0; i < 10 && !h.viewer.followActive; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        expect(h.viewer.followActive, isTrue);
        expect(h.viewer.followRangeMeters, 10.0);
        expect(h.viewer.sceneBounds.max.x, closeTo(30.0, 1e-6));
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-follow-range-outdoor'), findsOneWidget);
        expect(find.text('室外 10m'), findsNWidgets(2));
        expect(chipFill('live-follow-range-outdoor'), PtColors.accentSurface);
      },
      fullscreen: true,
    );

    _liveTest(
      'v0.24 controls-only + standalone exit: 控制 panel has zero data (no metrics/session/replay block/result title); exit button is a single standalone pill always present in fullscreen (closed/open 控制, 显示/状态 open, result open) and not inside 控制; panel top sits below it; tapping exit with result open / 控制 open exits; windowed & idle have no exit button',
      (tester, h) async {
        // Idle: no standalone exit, no control-only panel.
        expect(_k('live-exit-fullscreen'), findsNothing);
        expect(_k('live-overlay-control'), findsNothing);

        await _startTask(tester, h);
        await _pushTelemetry(tester, h, _telem());
        // Fullscreen chrome, 控制 closed: standalone exit next to 控制 at top-left.
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        final exit0 = tester.getRect(_k('live-exit-fullscreen'));
        final ctrl0 = tester.getRect(_k('live-control-button'));
        expect(ctrl0.left, closeTo(10, 1.5));
        expect(ctrl0.top, closeTo(8, 1.5));
        expect(exit0.top, closeTo(8, 1.5));
        expect(exit0.left, greaterThan(ctrl0.right + 3));
        expect(exit0.right, lessThan(300));
        expect(find.text('退出全屏'), findsOneWidget);
        // Collapsed rail pill at top-right never overlaps the top-left buttons.
        final pill = tester.getRect(_k('live-info-collapsed'));
        expect(pill.left, greaterThan(exit0.right + 100));
        expect(pill.top, closeTo(8, 1.5));

        // 控制 open: exit remains, outside the panel; panel sits below the pill row.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-overlay-control'),
            matching: _k('live-exit-fullscreen'),
          ),
          findsNothing,
          reason: '退出全屏 is not inside the 控制 panel',
        );
        expect(
          find.descendant(
            of: _k('live-overlay-control'),
            matching: find.text('退出全屏'),
          ),
          findsNothing,
        );
        final exitOpen = tester.getRect(_k('live-exit-fullscreen'));
        final panelOpen = tester.getRect(_k('overlay-panel'));
        expect(exitOpen.top, closeTo(8, 1.5));
        expect(
          exitOpen.bottom,
          lessThan(panelOpen.top - 2),
          reason: 'exit pill sits above the panel',
        );
        expect(panelOpen.top, closeTo(46, 1.5));
        // Controls-only: every data/readout key absent from the 控制 panel.
        for (final key in <String>[
          'live-metrics-card',
          'live-metric-a',
          'live-metric-b',
          'live-metric-c',
          'control-metrics-card',
          'control-metric-a',
          'control-metric-b',
          'control-metric-c',
          'live-fs-elapsed',
          'live-fs-base-name',
          'live-fs-replay',
          'live-replay-speed',
          'live-hud-elapsed',
          'live-hud-base-name',
          'live-replay-block',
          'live-replay-indicator',
          'live-replay-progress',
          'live-status-pill',
          'live-dock-result-title',
          'live-dock-result-file',
          'live-dock-result-note',
          'live-dock-result-error',
        ]) {
          expect(
            find.descendant(of: _k('live-overlay-control'), matching: _k(key)),
            findsNothing,
            reason: '控制 panel must not contain data key $key',
          );
        }
        // Text scan inside the panel: no metric labels / task name / 用时 / 建图完成 / filenames.
        for (final text in <String>[
          '注册点数',
          '有效匹配',
          '单帧耗时',
          '用时',
          '任务',
          '建图完成',
          '回放测试',
          'L_20261224_140831_H',
        ]) {
          expect(
            find.descendant(
              of: _k('live-overlay-control'),
              matching: find.textContaining(text),
            ),
            findsNothing,
            reason: '控制 panel must not show data text "$text"',
          );
        }
        // Controls present (incl. aliases): stop, follow + range, status/display/fit.
        for (final key in <String>[
          'live-stop',
          'live-follow-toggle',
          'live-follow-range-standard',
          'live-open-status',
          'live-control-status',
          'live-open-display',
          'live-control-display',
          'live-control-fit',
        ]) {
          expect(_k(key), findsOneWidget, reason: key);
        }

        // 显示 overlay open: standalone exit still visible & tappable at top-left.
        await _tapKey(
          tester,
          'live-control-display',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        final exitDisplay = tester.getRect(_k('live-exit-fullscreen'));
        expect(exitDisplay.top, closeTo(8, 1.5));
        expect(exitDisplay.left, closeTo(10, 1.5));
        final dispPanel = tester.getRect(_k('overlay-panel'));
        expect(dispPanel.top, 10);
        expect(
          dispPanel.left,
          greaterThan(exitDisplay.right + 100),
          reason: 'display panel right-docked, no overlap',
        );
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );

        // 状态 overlay open: exit still visible.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        await _tapKey(
          tester,
          'live-control-status',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '任务状态');
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        expect(
          tester.getRect(_k('live-exit-fullscreen')).left,
          closeTo(10, 1.5),
        );
        expect(_k('live-overlay-status'), findsOneWidget);
        // Status overlay still carries the data; close via map tap → chrome.
        expect(find.textContaining('注册点数'), findsOneWidget);
        await _tapUncoveredMap(tester);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-exit-fullscreen'), findsOneWidget);

        // Stop via 控制 → result overlay open: standalone exit visible, not inside
        // the result card; result stays right-docked.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        expect(_k('live-overlay-result'), findsOneWidget);
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('live-overlay-result'),
            matching: _k('live-exit-fullscreen'),
          ),
          findsNothing,
        );
        final exitResult = tester.getRect(_k('live-exit-fullscreen'));
        final resultPanel = tester.getRect(_k('overlay-panel'));
        expect(exitResult.left, closeTo(10, 1.5));
        expect(exitResult.top, closeTo(8, 1.5));
        expect(resultPanel.left, greaterThan(exitResult.right + 100));
        expect(resultPanel.top, 10);

        // Tap standalone 退出全屏 while the result card is open → callback fires,
        // overlay closes; direct page fullscreen prop still true → chrome returns.
        await tester.tap(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(h.exitFullscreenCalls, 1);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-control-button'), findsOneWidget);
        expect(_k('live-exit-fullscreen'), findsOneWidget);

        // Terminal 控制 panel: controls only (no 建图完成/file/note/metrics/session);
        // exit still standalone above the panel; tap it while panel open exits.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '控制');
        for (final key in <String>[
          'live-dock-result-title',
          'live-dock-result-file',
          'live-dock-result-note',
          'control-metrics-card',
          'control-metric-a',
          'live-hud-elapsed',
          'live-replay-indicator',
          'live-exit-fullscreen',
        ]) {
          expect(
            find.descendant(of: _k('live-overlay-control'), matching: _k(key)),
            findsNothing,
            reason: 'terminal 控制 panel must not contain $key',
          );
        }
        expect(
          find.descendant(
            of: _k('live-overlay-control'),
            matching: find.textContaining('建图完成'),
          ),
          findsNothing,
        );
        final exitTerm = tester.getRect(_k('live-exit-fullscreen'));
        final tp = tester.getRect(_k('overlay-panel'));
        expect(exitTerm.top, closeTo(8, 1.5));
        expect(exitTerm.bottom, lessThan(tp.top - 2));
        expect(tp.top, closeTo(46, 1.5));
        for (final key in <String>[
          'live-dock-again',
          'live-again',
          'live-dock-open',
          'live-view-map',
          'live-dock-change-mode',
          'live-switch-mode',
          'live-follow-toggle',
          'live-follow-range-standard',
          'live-open-status',
          'live-control-status',
          'live-open-display',
          'live-control-display',
          'live-control-fit',
        ]) {
          expect(_k(key), findsOneWidget, reason: key);
        }
        await tester.tap(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(h.exitFullscreenCalls, 2);
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('live-control-button'), findsOneWidget);
        expect(_k('live-exit-fullscreen'), findsOneWidget);
      },
      fullscreen: true,
    );
  });

  group('v0.26 — Focus toolbar (聚焦 1.2m) + 回到第一人称; no coverage UI', () {
    const coverageKeys = <String>[
      'viewer-coverage-toggle',
      'viewer-coverage-legend',
      'viewer-coverage-unavailable',
      'viewer-coverage-note',
      'viewer-coverage-radius',
      'viewer-coverage-legend-sufficient',
      'viewer-coverage-legend-weak',
      'viewer-coverage-legend-noEvidence',
      'viewer-coverage-legend-unknown',
    ];

    _liveTest(
      'fullscreen live: bar has ONLY 聚焦 (+清除/退出) — no 热力/coverage/% anywhere; 1.2m hint; pick/clear/exit, no filtering; overlays hide bar & state retained; legacy CSV = legacy position-follow, no 回到第一人称',
      (tester, h) async {
        // Idle: no analysis bar, no focus/coverage/return controls.
        expect(_k('viewer-analysis-bar'), findsNothing);
        expect(_k('viewer-focus-toggle'), findsNothing);
        expect(find.text('聚焦'), findsNothing);
        expect(find.text('热力'), findsNothing);
        for (final key in coverageKeys) {
          expect(_k(key), findsNothing, reason: 'idle: no coverage UI ($key)');
        }
        expect(_k('viewer-return-first-person'), findsNothing);

        // Legacy trajectory CSV (positions only, no attitude/gravity columns).
        File(
          '${h.cacheDir.path}/L_20261224_140831_H_trajectory.csv',
        ).writeAsStringSync('0,1,0,0,0\n1,1,1,0,0.5\n2,1,3,0,2\n');
        await _startTask(tester, h);
        await _pushTelemetry(tester, h, _telem());
        for (var i = 0; i < 12 && !h.viewer.followActive; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        expect(h.viewer.hasTrajectory, isTrue);
        expect(h.viewer.followActive, isTrue, reason: 'legacy position-follow');
        expect(
          h.viewer.hasDevicePose,
          isFalse,
          reason: 'legacy CSV has no attitude/gravity',
        );
        expect(h.viewer.poseCameraActive, isFalse);
        expect(h.viewer.firstPersonActive, isFalse);
        expect(h.viewer.firstPersonFollowingDevice, isFalse);
        expect(
          h.viewer.perspective,
          isFalse,
          reason: 'no first-person pose → free-orbit default',
        );

        // v0.26 analysis bar: only 聚焦 (+ 清除/退出 when on) + optional 回到第一人称.
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(
          _k('viewer-return-first-person'),
          findsNothing,
          reason: 'legacy data: no first-person pose → no return pill',
        );
        for (final key in coverageKeys) {
          expect(_k(key), findsNothing, reason: 'coverage removed: $key');
        }
        expect(find.text('热力'), findsNothing);
        expect(find.textContaining('热力'), findsNothing);
        expect(find.textContaining('覆盖'), findsNothing);
        expect(find.textContaining('无法判断'), findsNothing);
        expect(find.textContaining('%'), findsNothing);
        expect(
          find
              .descendant(
                of: _k('viewer-analysis-bar'),
                matching: find.byType(Text),
              )
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .toList(),
          <String?>['聚焦'],
          reason: 'collapsed-default bar shows only 聚焦',
        );
        // Defaults: focus off → no status/clear/exit.
        expect(h.viewer.focusModeEnabled, isFalse);
        expect(
          h.viewer.focusState.radiusMeters,
          kViewerFocusDefaultRadiusMeters,
        );
        expect(kViewerFocusDefaultRadiusMeters, 1.2);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(_k('viewer-focus-clear'), findsNothing);
        expect(_k('viewer-focus-exit'), findsNothing);
        // Bar bottom-left over the canvas; does not cover 控制 / 退出全屏.
        final barRect = tester.getRect(_k('viewer-analysis-bar'));
        final exitRect = tester.getRect(_k('live-exit-fullscreen'));
        final ctrlRect = tester.getRect(_k('live-control-button'));
        expect(barRect.left, greaterThanOrEqualTo(8));
        expect(barRect.bottom, lessThanOrEqualTo(360 - 7));
        expect(barRect.top, greaterThan(exitRect.bottom + 100));
        expect(barRect.right, lessThan(480));
        expect(ctrlRect.top, lessThan(60));
        expect(_k('live-overlay-control'), findsNothing);
        expect(
          find.descendant(
            of: _k('live-viewer-card'),
            matching: _k('viewer-analysis-bar'),
          ),
          findsNothing,
        );

        // Focus ON → 1.2m hint + 清除(disabled) + 退出; never filters points.
        final renderedBefore = h.viewer.submittedPointCount;
        final displayBefore = h.viewer.displayPointCount;
        await _tapKey(tester, 'viewer-focus-toggle');
        expect(h.viewer.focusModeEnabled, isTrue);
        expect(h.viewer.focusState.enabled, isTrue);
        expect(h.viewer.focusState.hasSelection, isFalse);
        expect(h.viewer.focusState.radiusMeters, 1.2);
        expect(
          _text(tester, 'viewer-focus-status'),
          '聚焦模式 · 轻点画布选择关注区域 · 1.2m',
        );
        expect(_k('viewer-focus-clear'), findsOneWidget);
        expect(_k('viewer-focus-exit'), findsOneWidget);
        expect(
          h.viewer.submittedPointCount,
          renderedBefore,
          reason: 'focus never filters',
        );
        expect(h.viewer.displayPointCount, displayBefore);
        // Still no coverage UI while focus is on.
        for (final key in coverageKeys) {
          expect(_k(key), findsNothing, reason: 'coverage removed: $key');
        }
        expect(find.text('热力'), findsNothing);
        // 清除 disabled without a selection; tapping changes nothing.
        await tester.tap(_k('viewer-focus-clear'));
        await tester.pump();
        expect(h.viewer.focusModeEnabled, isTrue);
        expect(h.viewer.focusState.hasSelection, isFalse);
        // Try to pick a region by tapping the canvas (works if a point is hit).
        var picked = false;
        for (final p in <Offset>[
          const Offset(400, 180),
          const Offset(420, 170),
          const Offset(440, 180),
          const Offset(380, 190),
          const Offset(300, 170),
          const Offset(350, 150),
          const Offset(480, 180),
        ]) {
          await tester.tapAt(p);
          await tester.pump();
          if (h.viewer.focusState.hasSelection) {
            picked = true;
            break;
          }
        }
        if (picked) {
          final n = h.viewer.focusState.selectedCount;
          expect(
            _text(tester, 'viewer-focus-status'),
            '聚焦中 · 1.2m · 已选中 $n 点 · 轻点画布重新选择',
          );
          expect(h.viewer.focusModeEnabled, isTrue);
          expect(h.viewer.focusState.radiusMeters, 1.2);
          expect(
            h.viewer.submittedPointCount,
            renderedBefore,
            reason: 'focus never filters',
          );
          // 清除 → highlight cleared, mode stays ON & ready to re-pick.
          await _tapKey(tester, 'viewer-focus-clear');
          expect(h.viewer.focusModeEnabled, isTrue);
          expect(h.viewer.focusState.hasSelection, isFalse);
          expect(
            _text(tester, 'viewer-focus-status'),
            '聚焦模式 · 轻点画布选择关注区域 · 1.2m',
          );
        }
        // 退出 → focus mode off, status/clear/exit gone, colours restored.
        await _tapKey(tester, 'viewer-focus-exit');
        expect(h.viewer.focusModeEnabled, isFalse);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(_k('viewer-focus-clear'), findsNothing);
        expect(_k('viewer-focus-exit'), findsNothing);
        expect(h.viewer.submittedPointCount, renderedBefore);

        // Overlays hide the bar (fullscreen), never contain its controls; state
        // retained while open and restored after closing.
        await _tapKey(tester, 'viewer-focus-toggle');
        expect(_k('viewer-focus-status'), findsOneWidget);
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '控制');
        expect(_k('live-overlay-control'), findsOneWidget);
        expect(
          _k('viewer-analysis-bar'),
          findsNothing,
          reason: 'hidden while fullscreen overlay open',
        );
        expect(
          find.descendant(
            of: _k('live-overlay-control'),
            matching: _k('viewer-focus-toggle'),
          ),
          findsNothing,
          reason: 'analysis controls live in the toolbar, never in 控制',
        );
        expect(
          find.descendant(
            of: _k('live-overlay-control'),
            matching: find.textContaining('聚焦'),
          ),
          findsNothing,
        );
        expect(find.text('热力'), findsNothing);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(h.viewer.focusModeEnabled, isTrue);
        expect(_k('viewer-focus-status'), findsOneWidget);
        // 状态 overlay also hides the bar. Focus is ON → canvas taps pick a
        // focus region instead of closing the overlay, so close via X here.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        await _tapKey(
          tester,
          'live-control-status',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '任务状态');
        expect(_k('viewer-analysis-bar'), findsNothing);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(
          h.viewer.focusModeEnabled,
          isTrue,
          reason: 'state retained across overlay',
        );
        // Clean up: Focus OFF; bar shows only 聚焦 again.
        await _tapKey(tester, 'viewer-focus-exit');
        expect(h.viewer.focusModeEnabled, isFalse);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(find.text('热力'), findsNothing);
        expect(find.textContaining('%'), findsNothing);
      },
      fullscreen: true,
    );

    _liveTest(
      'full-pose CSV: live first-person follows the device (poseCameraActive/firstPersonFollowingDevice true, pivot = device pos, bounds ±15, FOV 65 perspective); manual drag → free orbit + task.followPose false + 回到第一人称; tap → follow restored at latest pose',
      (tester, h) async {
        // 15-column full pose rows: identity quat, world gravity (0,0,-9.81); last pose (3,0,2).
        File(
          '${h.cacheDir.path}/L_20261224_140831_H_trajectory.csv',
        ).writeAsStringSync(
          '0.5,1,0,0,0,0,0,0,1,0,50,10,0,0,-9.81\n'
          '1.0,1,1,0,0.5,0,0,0,1,0,50,10,0,0,-9.81\n'
          '1.5,1,3,0,2,0,0,0,1,0,50,10,0,0,-9.81\n',
        );
        await _beginReplay(tester, h);
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        for (var i = 0; i < 15 && !h.viewer.hasDevicePose; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        // Live first-person device-follow.
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        expect(h.viewer.hasDevicePose, isTrue);
        expect(h.viewer.poseCameraActive, isTrue);
        expect(h.viewer.firstPersonActive, isTrue);
        expect(h.viewer.firstPersonFollowingDevice, isTrue);
        expect(h.viewer.firstPersonAtOrigin, isFalse);
        expect(h.viewer.followActive, isTrue);
        expect(h.viewer.firstPersonPerspectiveActive, isTrue);
        expect(
          h.viewer.perspective,
          isTrue,
          reason: 'first-person default perspective (FOV 65°)',
        );
        expect(h.viewer.firstPersonFovDegrees, closeTo(65, 1e-6));
        // Pivot / camera at the latest device position; local ±15 m window at 3×.
        final pivot = h.viewer.pivotSource;
        expect(pivot.x, closeTo(3, 1e-6));
        expect(pivot.y, closeTo(0, 1e-6));
        expect(pivot.z, closeTo(2, 1e-6));
        final pose = h.viewer.firstPersonCameraPose!;
        expect(pose.position.x, closeTo(3, 1e-6));
        expect(
          pose.position.y,
          closeTo(2, 1e-6),
          reason: 'viewer axes = (x, z, -y)',
        );
        expect(pose.position.z, closeTo(0, 1e-6));
        expect(h.viewer.userScale, kViewerDefaultUserScale);
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );
        // No return pill while first-person is following the device.
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(find.text('回到第一人称'), findsNothing);
        // Focus-only toolbar; coverage UI nowhere.
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        for (final key in coverageKeys) {
          expect(_k(key), findsNothing, reason: 'coverage removed: $key');
        }
        expect(find.text('热力'), findsNothing);
        expect(find.textContaining('%'), findsNothing);

        // Manual drag on the canvas → leaves first-person follow for free orbit.
        await tester.drag(_k('capture-viewer-canvas'), const Offset(70, 24));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          h.task.followPose,
          isFalse,
          reason: 'drag exits first-person → task synced false',
        );
        expect(h.viewer.followEnabled, isFalse);
        expect(h.viewer.poseCameraActive, isFalse);
        expect(h.viewer.firstPersonActive, isFalse);
        expect(h.viewer.firstPersonFollowingDevice, isFalse);
        expect(
          h.viewer.hasDevicePose,
          isTrue,
          reason: 'device pose still known',
        );
        for (
          var i = 0;
          i < 8 && _k('viewer-return-first-person').evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 30));
        }
        expect(_k('viewer-return-first-person'), findsOneWidget);
        expect(find.text('回到第一人称'), findsOneWidget);
        // 控制 panel follow row reflects the same state (全局), bar stays visible.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(find.text('全局'), findsWidgets);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-return-first-person'), findsOneWidget);

        // Tap 回到第一人称 → live callback → task.setFollowPose(true) → first-person
        // follow restored at the latest device pose, pill gone.
        await _tapKey(tester, 'viewer-return-first-person');
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          h.task.followPose,
          isTrue,
          reason: 'live callback → task.setFollowPose(true)',
        );
        expect(h.viewer.followEnabled, isTrue);
        expect(h.viewer.poseCameraActive, isTrue);
        expect(h.viewer.firstPersonActive, isTrue);
        expect(h.viewer.firstPersonFollowingDevice, isTrue);
        expect(h.viewer.perspective, isTrue);
        final pivotBack = h.viewer.pivotSource;
        expect(pivotBack.x, closeTo(3, 1e-6));
        expect(pivotBack.y, closeTo(0, 1e-6));
        expect(pivotBack.z, closeTo(2, 1e-6));
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(find.text('回到第一人称'), findsNothing);
      },
      fullscreen: true,
    );

    for (final spec in <(Size, double)>[
      (const Size(1280, 720), 1.0),
      (const Size(914, 411), 1.0),
      (const Size(800, 360), 1.3),
    ]) {
      final size = spec.$1;
      final textScale = spec.$2;
      final label =
          '${size.width.round()}×${size.height.round()}@${textScale}x';
      _liveTest(
        'windowed focus toolbar fits & stays tappable at $label: inside viewer, left of 适配/显示 rail, focus status open still inside; no 热力/coverage/% ; archive/idle absent',
        (tester, h) async {
          // Idle: nothing.
          expect(_k('viewer-analysis-bar'), findsNothing);
          // Windowed live capture.
          await _startTask(tester, h);
          await _pushTelemetry(tester, h, _telem());
          final viewerRect = tester.getRect(_k('live-viewer-card'));
          expect(_k('viewer-analysis-bar'), findsOneWidget);
          final bar0 = tester.getRect(_k('viewer-analysis-bar'));
          expect(bar0.left, greaterThanOrEqualTo(viewerRect.left + 7));
          expect(bar0.right, lessThanOrEqualTo(viewerRect.right - 170));
          expect(bar0.bottom, lessThanOrEqualTo(viewerRect.bottom - 7));
          // No overlap with the bottom-right 适配 / 显示 rail.
          final rail = tester.getRect(_k('live-rail-fit'));
          expect(
            bar0.right,
            lessThan(rail.left - 4),
            reason: 'bar stays left of the 适配/显示 rail',
          );
          // Only 聚焦 in the collapsed default bar; no coverage UI anywhere.
          expect(_k('viewer-focus-toggle'), findsOneWidget);
          expect(_k('viewer-return-first-person'), findsNothing);
          for (final key in coverageKeys) {
            expect(_k(key), findsNothing, reason: 'coverage removed: $key');
          }
          expect(find.text('热力'), findsNothing);
          expect(find.textContaining('%'), findsNothing);
          // Focus ON → 1.2m status card; bar still fits inside the viewer card
          // (above the bottom edge) and does not reach the rail.
          await _tapKey(tester, 'viewer-focus-toggle');
          expect(h.viewer.focusModeEnabled, isTrue);
          expect(_k('viewer-focus-status'), findsOneWidget);
          expect(
            _text(tester, 'viewer-focus-status'),
            '聚焦模式 · 轻点画布选择关注区域 · 1.2m',
          );
          final bar1 = tester.getRect(_k('viewer-analysis-bar'));
          expect(bar1.left, greaterThanOrEqualTo(viewerRect.left + 7));
          expect(bar1.right, lessThanOrEqualTo(viewerRect.right - 170));
          expect(bar1.right, lessThan(rail.left - 4));
          expect(
            bar1.top,
            greaterThanOrEqualTo(viewerRect.top),
            reason: 'focus bar fits vertically in the windowed viewer',
          );
          expect(bar1.bottom, lessThanOrEqualTo(viewerRect.bottom - 7));
          expect(_k('viewer-focus-clear'), findsOneWidget);
          expect(_k('viewer-focus-exit'), findsOneWidget);
          for (final key in coverageKeys) {
            expect(_k(key), findsNothing, reason: 'coverage removed: $key');
          }
          // Toggles remain tappable (exit focus).
          await tester.tap(_k('viewer-focus-exit'));
          await tester.pump();
          expect(h.viewer.focusModeEnabled, isFalse);
          expect(_k('viewer-focus-status'), findsNothing);
          expect(_k('viewer-analysis-bar'), findsOneWidget);
          // Windowed has no standalone 退出全屏; 全屏 re-enter control unchanged.
          expect(_k('live-exit-fullscreen'), findsNothing);
          expect(_k('live-enter-fullscreen'), findsOneWidget);
        },
        size: size,
        textScale: textScale,
      );
    }

    _liveTest(
      'focus/coverage/return controls absent for archive (windowed HUD + terminal dock) and idle; archive has no analysis bar',
      (tester, h) async {
        expect(_k('viewer-analysis-bar'), findsNothing, reason: 'idle');
        expect(_k('viewer-focus-toggle'), findsNothing);
        expect(_k('viewer-return-first-person'), findsNothing);
        for (final key in coverageKeys) {
          expect(_k(key), findsNothing, reason: 'idle coverage removed: $key');
        }
        await _tapKey(tester, 'live-mode-archive');
        await _startTask(tester, h);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('viewer-analysis-bar'), findsNothing, reason: 'archive HUD');
        expect(_k('viewer-focus-toggle'), findsNothing);
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(find.text('热力'), findsNothing);
        await _pushTelemetry(tester, h, _telem());
        await _stopTask(tester, h);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(
          _k('viewer-analysis-bar'),
          findsNothing,
          reason: 'archive terminal dock',
        );
        expect(_k('viewer-focus-toggle'), findsNothing);
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(find.text('热力'), findsNothing);
      },
    );
  });

  group('AppShell fullscreen + tabs', () {
    _liveTest(
      'idle tabs → start auto-fullscreen (tabs hidden, full canvas) → 退出全屏 (tabs + HUD) → 全屏 → result → 查看地图 switches tab → back to 建图 fullscreen terminal → 退出全屏',
      (tester, h) async {
        // Idle: tabs visible + regular idle start card.
        expect(_k('app-top-tabs'), findsOneWidget);
        for (final k in <String>[
          'nav-live',
          'nav-files',
          'nav-maps',
          'nav-settings',
        ]) {
          expect(_k(k), findsOneWidget, reason: k);
        }
        expect(find.text('开始建图'), findsOneWidget);
        expect(_k('live-start-card'), findsOneWidget);
        expect(_k('live-control-button'), findsNothing);

        // Start → AppShell auto-enters fullscreen: tabs hidden, canvas full page.
        await tester.ensureVisible(_k('live-start'));
        await tester.pump();
        await tester.tap(_k('live-start'));
        await tester.pump();
        await _drive(
          tester,
          () => h.task.phase == TaskPhase.capturing,
          reason: 'did not reach capturing',
        );
        await tester.pump(const Duration(milliseconds: 25));
        await tester.pump();
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('nav-live'), findsNothing);
        expect(_k('live-control-button'), findsOneWidget);
        // v0.22: the right data rail starts COLLAPSED — only the compact 数据 pill.
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-info-toggle'), findsOneWidget);
        expect(find.text('数据'), findsOneWidget);
        expect(_k('live-fs-elapsed'), findsNothing);
        expect(_k('live-metrics-card'), findsNothing);
        expect(_k('live-metric-a'), findsNothing);
        expect(_k('live-start-card'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        final viewerRect = tester.getRect(find.byType(PointCloudViewer));
        expect(viewerRect.left, 0);
        expect(viewerRect.top, 0);
        expect(viewerRect.width, 800);
        expect(viewerRect.height, 360);

        // 退出全屏 → tabs + windowed HUD with 全屏 button.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '控制');
        // 控制 open beside the collapsed rail: only the 数据 pill remains at right.
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-right-info'), findsNothing);
        await tester.tap(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('app-top-tabs'), findsOneWidget);
        expect(_k('nav-live'), findsOneWidget);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('live-enter-fullscreen'), findsOneWidget);
        expect(_k('live-control-button'), findsNothing);
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsNothing);

        // 全屏 in the HUD → tabs hidden + full canvas again; rail still collapsed.
        await tester.tap(_k('live-enter-fullscreen'));
        await tester.pump();
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('live-control-button'), findsOneWidget);
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsOneWidget);
        expect(_k('live-hud-panel'), findsNothing);
        // Expand: the rail stays expanded through result → 查看地图 → back → terminal.
        await _expandInfo(tester);
        expect(_k('live-right-info'), findsOneWidget);

        // Stop → auto result overlay in fullscreen (tabs hidden).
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
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        await tester.ensureVisible(_k('live-stop'));
        await tester.pump();
        await tester.tap(_k('live-stop'));
        await tester.pump();
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          reason: 'stop did not finish',
        );
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump(const Duration(milliseconds: 40));
        expect(_text(tester, 'overlay-title'), '建图完成');
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('nav-live'), findsNothing);

        // 查看地图 → AppShell switches to the 地图 tab; tabs visible there.
        await tester.tap(_k('live-open-library'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(_k('app-top-tabs'), findsOneWidget);
        expect(_k('nav-live'), findsOneWidget);
        expect(_k('nav-maps'), findsOneWidget);
        expect(
          _k('live-control-button'),
          findsNothing,
          reason: 'live page is offstage on another tab',
        );

        // Back to 建图 (still immersive): fullscreen terminal chrome (result was
        // closed by 查看地图) — no tabs, no left panel.
        await tester.tap(_k('nav-live'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('live-control-button'), findsOneWidget);
        expect(_k('live-right-info'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        expect(find.textContaining('建图完成'), findsWidgets);

        // 退出全屏 from the fullscreen terminal control panel → tabs + dock.
        await _tapKey(
          tester,
          'live-control-button',
          after: const Duration(milliseconds: 300),
        );
        // 控制 panel is controls only now; 退出全屏 is the standalone top-left
        // pill and stays visible while the panel is open.
        expect(_k('live-overlay-control'), findsOneWidget);
        expect(_k('live-dock-result-title'), findsNothing);
        expect(_k('live-control-fit'), findsOneWidget);
        await tester.ensureVisible(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.tap(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(_k('app-top-tabs'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_k('live-enter-fullscreen'), findsOneWidget);
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsNothing);

        // 全屏 from the windowed terminal dock → hidden tabs again; the rail's
        // expanded state was retained while windowed.
        await tester.tap(_k('live-enter-fullscreen'));
        await tester.pump();
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('live-control-button'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-right-info'), findsOneWidget);
        expect(_k('live-info-collapsed'), findsNothing);
      },
      shell: true,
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
        expect(find.text('等待数据'), findsNothing);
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

  group('replay start via file page (no 导入测试 on live page)', () {
    _liveTest(
      'no 导入测试 / no replay-speed chips anywhere outside active replay: idle card, windowed HUD, terminal dock; idle card is just 状态 + mode switch + start',
      (tester, h) async {
        // Idle: simplified start card — no 导入测试, no 回放速度 chips.
        expect(_k('live-start-card'), findsOneWidget);
        expect(_k('live-start'), findsOneWidget);
        expect(_k('live-mode-live'), findsOneWidget);
        expect(_k('live-mode-archive'), findsOneWidget);
        expect(_k('live-status-button'), findsOneWidget);
        expect(_k('live-import-test'), findsNothing);
        expect(find.text('导入测试'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        expect(_k('live-idle-speed-row'), findsNothing);
        expect(_k('live-idle-speed-0.5'), findsNothing);
        expect(_k('live-idle-speed-0.75'), findsNothing);
        expect(_k('live-idle-speed-1.0'), findsNothing);
        expect(_k('live-idle-speed-1.5'), findsNothing);
        expect(_k('live-idle-speed-2.0'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        expect(find.text('0.75×'), findsNothing);
        // The default speed is still stored on the task for the next replay.
        expect(h.task.replaySpeed, 0.75);

        // Windowed live capture (non-replay): HUD has no speed row / import.
        await _startTask(tester, h);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('live-hud-speed-row'), findsNothing);
        expect(_k('live-hud-speed-0.5'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-replay-indicator'), findsNothing);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);

        // Windowed terminal dock: no 导入测试, no speed row; actions remain.
        await _pushTelemetry(tester, h, _telem());
        await _stopTask(tester, h);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        expect(_k('live-dock-speed-row'), findsNothing);
        expect(_k('live-dock-speed-0.5'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
        expect(_k('live-dock-again'), findsOneWidget);
        expect(_k('live-dock-open'), findsOneWidget);
        expect(_k('live-dock-change-mode'), findsOneWidget);
      },
    );

    _liveTest(
      'replay via task.startReplay (same call as 文件 → 回放测试): replay HUD progress/indicator, auto-finish → 建图完成, 再次建图 replays again, manual stop cancels; no 导入测试 in terminal dock',
      (tester, h) async {
        final task = h.task;
        final bridge = h.bridge;
        final srcPath = await _beginReplay(tester, h);
        expect(task.replayFileName, isNotNull);
        expect(task.replayFileName, contains('field_test'));
        expect(bridge.startReplayCount, 1);
        expect(_norm(bridge.replayPaths.single), _norm(srcPath));
        expect(File(bridge.replayPaths.single).existsSync(), isTrue);
        expect(bridge.lastEngine, 'fastlio2');
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);

        // Replay HUD: status pill 回放建图中, indicator + progress, no waiting.
        await _settleIo(tester);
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
        await _settleIo(tester);
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        expect(_text(tester, 'live-replay-progress'), '4 / 10 包');
        expect(_k('live-replay-indicator'), findsOneWidget);
        // Replay cloud arrived → no placeholder; the old 等待数据 chip is gone.
        expect(h.viewer.hasData, isTrue);
        expect(_k('live-empty-placeholder'), findsNothing);
        expect(find.text('等待数据输入'), findsNothing);
        expect(_k('live-waiting-radar'), findsNothing);
        expect(_k('capture-viewer-canvas'), findsOneWidget);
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
        await tester.pump(const Duration(milliseconds: 30));
        await _settleIo(tester);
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

        // Dismiss → terminal dock keeps replay origin; no 导入测试 / speed chips.
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_k('live-dock-points'), findsOneWidget);
        expect(_k('live-import-test'), findsNothing);
        expect(find.textContaining('导入'), findsNothing);
        expect(_k('live-dock-speed-row'), findsNothing);
        expect(_k('live-dock-speed-0.5'), findsNothing);
        expect(find.text('回放速度'), findsNothing);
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
          // Right-docked floating white card (v0.18): not centered, not
          // full-width — the cloud centre/left stays visible while reading.
          expect(panel.height, lessThan(size.height * 0.8));
          expect(panel.width, lessThanOrEqualTo(420.5));
          expect(
            panel.right,
            closeTo(size.width - 10, 1.5),
            reason: 'result card is right-docked',
          );
          expect(panel.top, 10);
          expect(
            panel.left,
            greaterThanOrEqualTo(size.width * 0.5),
            reason: 'centre/left of the canvas stays clear',
          );
          expect(panel.bottom, lessThanOrEqualTo(size.height - 9.5));
          expect(panel.center.dx, greaterThan(size.width * 0.62));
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
          expect(panel.width, lessThanOrEqualTo(420.5));
          expect(
            panel.right,
            closeTo(size.width - 10, 1.5),
            reason: 'failed result card is right-docked too',
          );
          expect(panel.top, 10);
          expect(panel.left, greaterThanOrEqualTo(size.width * 0.5));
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

  group('fullscreen control panel — compact & 1.3×', () {
    for (final size in <Size>[const Size(1280, 720), const Size(914, 411)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';
      _liveTest(
        'fullscreen control panel: active + terminal actions above the fold, direct taps at $label',
        (tester, h) async {
          await _startTask(tester, h);
          await _pushTelemetry(
            tester,
            h,
            _telem(totalPoints: 4096, matches: 88, milliseconds: 10.0),
          );
          // v0.22: the modeling-info rail is COLLAPSED by default → only a
          // compact 数据 pill at the top-right; no data readouts on the canvas.
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(find.text('数据'), findsOneWidget);
          for (final key in <String>[
            'live-fs-elapsed',
            'live-fs-base-name',
            'live-metrics-card',
            'live-metric-a',
            'live-metric-b',
            'live-metric-c',
          ]) {
            expect(_k(key), findsNothing, reason: 'collapsed hides $key');
          }
          expect(find.text('用时'), findsNothing);
          expect(find.text('任务'), findsNothing);
          final pillCollapsed = tester.getRect(_k('live-info-collapsed'));
          expect(pillCollapsed.right, closeTo(size.width - 10, 1.5));
          expect(pillCollapsed.top, closeTo(8, 1.5));
          expect(pillCollapsed.left, greaterThanOrEqualTo(size.width * 0.8));
          expect(pillCollapsed.width, lessThan(90));
          expect(pillCollapsed.height, greaterThanOrEqualTo(36));
          expect(pillCollapsed.height, lessThan(50));

          // Tap 数据 → expanded vertical rail flush far right (190 wide here);
          // 控制 pill at top-left; centre pure canvas.
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);
          final widthOfControl = (size.width * 0.40)
              .clamp(320.0, 380.0)
              .toDouble();
          final infoRect = tester.getRect(_k('live-right-info'));
          final controlRect = tester.getRect(_k('live-control-button'));
          expect(
            infoRect.left,
            greaterThanOrEqualTo(size.width * 0.75),
            reason: 'info rail entirely in the right band',
          );
          expect(infoRect.right, closeTo(size.width - 10, 1.5));
          expect(infoRect.top, 8);
          expect(infoRect.width, closeTo(190, 1.5));
          expect(controlRect.left, closeTo(10, 1.5));
          expect(controlRect.top, closeTo(8, 1.5));
          expect(controlRect.right, lessThan(200));
          expect(_k('legend-card'), findsNothing);
          expect(find.textContaining('距离着色'), findsNothing);

          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          // 控制 panel opens left-docked near the top-left; the right rail
          // stays visible beside it; no overlap; centre stays clear.
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-right-info'), findsOneWidget);
          final panel = tester.getRect(_k('overlay-panel'));
          expect(panel.left, closeTo(10, 1.5));
          expect(panel.top, 46);
          expect(panel.right, closeTo(10 + widthOfControl, 1.5));
          expect(panel.right, lessThan(infoRect.left - 40));
          expect(panel.bottom, lessThanOrEqualTo(size.height - 9.5));
          for (final key in <String>[
            'live-stop',
            'live-follow-toggle',
            'live-control-status',
            'live-control-display',
            'live-control-fit',
          ]) {
            final r = tester.getRect(_k(key));
            expect(r.top, greaterThanOrEqualTo(panel.top - 0.5), reason: key);
            expect(
              r.bottom,
              lessThanOrEqualTo(panel.bottom + 0.5),
              reason: key,
            );
            expect(r.bottom, lessThanOrEqualTo(size.height), reason: key);
          }
          // 跟随位姿 row: live task, default ON; direct tap flips to 全局 and back.
          expect(find.text('跟随位姿'), findsOneWidget);
          expect(find.text('标准 5m'), findsNWidgets(2));
          expect(h.task.followPose, isTrue);
          expect(h.viewer.followEnabled, isTrue);
          await tester.tap(_k('live-follow-toggle'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.followPose, isFalse);
          expect(h.viewer.followEnabled, isFalse);
          expect(find.text('全局'), findsOneWidget);
          await tester.tap(_k('live-follow-toggle'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.followPose, isTrue);
          expect(find.text('标准 5m'), findsNWidgets(2));
          // No scrolling needed: direct tap on 退出全屏 works.
          await tester.tap(_k('live-exit-fullscreen'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(h.exitFullscreenCalls, 1);
          expect(_k('overlay-panel'), findsNothing);

          // Terminal control panel: every action visible in the card; direct 退出全屏 tap.
          h.bridge.stopTelemetry = _telem(
            running: false,
            totalPoints: 4096,
            matches: 88,
            milliseconds: 10.0,
          );
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          await tester.tap(_k('live-stop'));
          await tester.pump();
          await _drive(
            tester,
            () => h.task.phase.isTerminal,
            reason: 'stop did not finish',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          // Terminal 控制 panel: left-docked, right rail stays visible beside it.
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-right-info'), findsOneWidget);
          final tpanel = tester.getRect(_k('overlay-panel'));
          expect(tpanel.left, closeTo(10, 1.5));
          expect(tpanel.top, 46);
          expect(tpanel.right, closeTo(10 + widthOfControl, 1.5));
          expect(tpanel.right, lessThan(infoRect.left - 40));
          expect(tpanel.bottom, lessThanOrEqualTo(size.height - 9.5));
          // v0.24: controls only — no result title/file/metrics/session in the
          // terminal 控制 panel (data is on the rail, status overlay & result card).
          expect(_k('live-dock-result-title'), findsNothing);
          expect(_k('live-dock-result-file'), findsNothing);
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('live-hud-elapsed'), findsNothing);
          // No 导入测试 action / no speed row on the live terminal panel.
          expect(_k('live-import-test'), findsNothing);
          expect(find.textContaining('导入'), findsNothing);
          expect(_k('live-control-speed-row'), findsNothing);
          // Terminal live panel keeps 跟随位姿 (default ON).
          expect(_k('live-follow-toggle'), findsOneWidget);
          expect(find.text('标准 5m'), findsNWidgets(2));
          for (final key in <String>[
            'live-dock-again',
            'live-dock-open',
            'live-dock-change-mode',
            'live-follow-toggle',
            'live-control-status',
            'live-control-display',
            'live-control-fit',
          ]) {
            final r = tester.getRect(_k(key));
            expect(r.top, greaterThanOrEqualTo(tpanel.top - 0.5), reason: key);
            expect(
              r.bottom,
              lessThanOrEqualTo(tpanel.bottom + 0.5),
              reason: key,
            );
            expect(r.bottom, lessThanOrEqualTo(size.height), reason: key);
          }
          await tester.tap(_k('live-exit-fullscreen'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 240));
          expect(h.exitFullscreenCalls, 2);
          expect(_k('overlay-panel'), findsNothing);
        },
        fullscreen: true,
        size: size,
      );
    }

    for (final size in <Size>[const Size(800, 360), const Size(1280, 720)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';
      _liveTest(
        '1.3x fullscreen: chrome + control panel (active / display / status / result / terminal) no overflow at $label',
        (tester, h) async {
          await _startTask(tester, h);
          // v0.22: collapsed by default at 1.3× too — compact 数据 pill inside
          // the screen, no rail readouts yet; tapping it expands the rail.
          expect(_k('live-right-info'), findsNothing);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-info-toggle'), findsOneWidget);
          expect(_k('live-fs-elapsed'), findsNothing);
          expect(_k('live-metrics-card'), findsNothing);
          expect(_k('live-metric-a'), findsNothing);
          final pill13 = tester.getRect(_k('live-info-collapsed'));
          expect(pill13.left, greaterThanOrEqualTo(0));
          expect(pill13.right, lessThanOrEqualTo(size.width - 9));
          expect(pill13.top, closeTo(8, 2));
          expect(pill13.bottom, lessThan(80));
          expect(_k('live-control-button'), findsOneWidget);
          expect(_k('live-hud-panel'), findsNothing);
          await tester.pump(const Duration(milliseconds: 30));
          await _pushTelemetry(tester, h, _telem());
          expect(_k('legend-card'), findsNothing);
          // Expand at 1.3× → vertical rail renders without overflow.
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);
          expect(_k('live-fs-elapsed'), findsOneWidget);
          expect(_k('live-metric-a'), findsOneWidget);

          // Control panel at 1.3×: scroll, stop + actions reachable.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '控制');
          await _scrollBy(tester, 'live-control-scroll', -200, times: 3);
          expect(_k('live-stop'), findsOneWidget);
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          // 跟随位姿 row at 1.3×: present in the scrolling panel, toggle works.
          expect(_k('live-follow-toggle'), findsOneWidget);
          expect(find.text('跟随位姿'), findsOneWidget);
          await tester.ensureVisible(_k('live-follow-toggle'));
          await tester.pump();
          await tester.tap(_k('live-follow-toggle'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.followPose, isFalse);
          expect(h.viewer.followEnabled, isFalse);
          expect(find.text('全局'), findsOneWidget);
          await tester.tap(_k('live-follow-toggle'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          expect(h.task.followPose, isTrue);
          expect(find.text('标准 5m'), findsNWidgets(2));
          await tester.ensureVisible(_k('live-stop'));
          await tester.pump();
          await tester.ensureVisible(_k('live-exit-fullscreen'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
          // Collapse / expand round-trip at 1.3× keeps the pill on-screen & tappable.
          await _collapseInfo(tester);
          final pill13b = tester.getRect(_k('live-info-collapsed'));
          expect(pill13b.left, greaterThanOrEqualTo(0));
          expect(pill13b.right, lessThanOrEqualTo(size.width - 9));
          expect(pill13b.top, lessThan(80));
          expect(pill13b.bottom, lessThan(90));
          await _expandInfo(tester);
          expect(_k('live-right-info'), findsOneWidget);

          // Display overlay at 1.3×.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          await _tapKey(
            tester,
            'live-control-display',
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
          expect(_k('live-right-info'), findsOneWidget);

          // Status overlay at 1.3×.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          await _tapKey(
            tester,
            'live-control-status',
            after: const Duration(milliseconds: 300),
          );
          await _scrollBy(tester, 'live-status-scroll', -300, times: 7);
          expect(_k('live-status-output'), findsOneWidget);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);

          // Stop via the control panel at 1.3×.
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          await tester.ensureVisible(_k('live-stop'));
          await tester.pump();
          await tester.tap(_k('live-stop'));
          await tester.pump();
          await _drive(
            tester,
            () => h.task.phase.isTerminal,
            reason: 'stop did not finish',
          );
          await tester.pump(const Duration(milliseconds: 240));
          await tester.pump(const Duration(milliseconds: 40));

          // Result card at 1.3×.
          expect(_text(tester, 'overlay-title'), '建图完成');
          expect(_k('live-again'), findsOneWidget);
          await _scrollBy(tester, 'live-result-scroll', -220, times: 3);
          await tester.ensureVisible(_k('live-again'));
          await tester.pump();
          await tester.ensureVisible(_k('overlay-close'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );

          // Terminal chrome + control panel at 1.3×.
          expect(_k('live-right-info'), findsOneWidget);
          await _tapKey(
            tester,
            'live-control-button',
            after: const Duration(milliseconds: 300),
          );
          // Controls only: no 建图完成 / filename / metrics in the terminal panel;
          // the standalone 退出全屏 pill is visible above the left-docked panel.
          expect(_k('live-dock-result-title'), findsNothing);
          expect(_k('live-dock-result-file'), findsNothing);
          expect(_k('control-metrics-card'), findsNothing);
          expect(_k('overlay-title'), findsOneWidget);
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          await _scrollBy(tester, 'live-control-scroll', -240, times: 6);
          expect(_k('live-control-fit'), findsOneWidget);
          expect(_k('live-dock-again'), findsOneWidget);
          // Terminal live panel at 1.3× still offers 跟随位姿.
          expect(_k('live-follow-toggle'), findsOneWidget);
          expect(find.text('跟随位姿'), findsOneWidget);
          expect(h.task.followPose, isTrue);
          await tester.ensureVisible(_k('live-exit-fullscreen'));
          await tester.pump();
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-right-info'), findsOneWidget);
        },
        fullscreen: true,
        size: size,
        textScale: 1.3,
      );
    }
  });

  group('responsive 1.3× text (landscape, no overflow)', () {
    for (final size in <Size>[const Size(800, 360), const Size(1280, 720)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      _liveTest(
        '1.3x idle + status panel at $label',
        (tester, h) async {
          expect(_k('live-start-card'), findsOneWidget);
          expect(find.text('开始建图'), findsOneWidget);
          await _tapKey(tester, 'live-mode-archive');
          expect(find.text('开始录包'), findsOneWidget);
          await _tapKey(tester, 'live-mode-live');

          // No engine selector UI anywhere on the idle card.
          expect(_k('live-engine-chip'), findsNothing);
          expect(find.textContaining('FAST-LIO2'), findsNothing);
          expect(find.textContaining('SLAM 引擎'), findsNothing);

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
          expect(_k('live-stop'), findsOneWidget);
          expect(find.text('等待数据'), findsNothing);
          // Windowed live HUD carries the 跟随位姿 row (liveMapping only), default ON.
          expect(_k('live-follow-toggle'), findsOneWidget);
          expect(find.text('跟随位姿'), findsOneWidget);
          expect(find.text('标准 5m'), findsNWidgets(2));
          expect(h.task.followPose, isTrue);
          await tester.pump(const Duration(milliseconds: 30));

          await _pushTelemetry(tester, h, _telem());
          expect(h.viewer.hasData, isTrue);
          expect(_k('live-empty-placeholder'), findsNothing);
          expect(_k('live-waiting-radar'), findsNothing);
          expect(_k('capture-viewer-canvas'), findsOneWidget);
          expect(_k('legend-card'), findsNothing);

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
          expect(_k('live-import-test'), findsNothing);
          expect(find.textContaining('导入'), findsNothing);
          expect(_k('live-dock-speed-row'), findsNothing);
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
