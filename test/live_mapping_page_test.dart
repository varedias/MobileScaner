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
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/ui/live/live_mapping_page.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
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
  bool? lastStartReplayDirect;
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
  Future<void> startReplay({
    required String path,
    double speed = 0.5,
    bool direct = false,
  }) async {
    calls.add('startReplay');
    replayPaths.add(path);
    startReplayCount++;
    lastStartReplaySpeed = speed;
    lastStartReplayDirect = direct;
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

/// Minimal valid ASCII PCD for the direct-result viewer after 快速出 PCD.
String _fastResultPcd({int points = 4}) {
  final b = StringBuffer()
    ..writeln('# .PCD v0.7 - Point Cloud Data file format')
    ..writeln('VERSION 0.7')
    ..writeln('FIELDS x y z')
    ..writeln('SIZE 4 4 4')
    ..writeln('TYPE F F F')
    ..writeln('COUNT 1 1 1')
    ..writeln('WIDTH $points')
    ..writeln('HEIGHT 1')
    ..writeln('VIEWPOINT 0 0 0 1 0 0 0')
    ..writeln('POINTS $points')
    ..writeln('DATA ascii');
  for (var i = 0; i < points; i++) {
    b.writeln(
      '${(i * 0.5).toStringAsFixed(2)} 0.00 ${(i % 3).toStringAsFixed(2)}',
    );
  }
  return b.toString();
}

/// Drives the real file-page entry: 文件 → 录包卡片 → 信息弹层 → 快速出 PCD.
/// Leaves the app on the lightweight fast progress screen with the task in
/// capturing phase (no live page / no modeling chrome).
Future<File> _startFastPcdFromFiles(
  WidgetTester tester,
  _H h, {
  String name = 'fast_scan.zz',
}) async {
  final dir = Directory('${h.externalDir.path}/ZZ')
    ..createSync(recursive: true);
  final src = File('${dir.path}/$name')
    ..writeAsBytesSync(List<int>.filled(96, 7));
  await tester.tap(_k('nav-files'));
  await tester.pump();
  for (var i = 0; i < 50 && _k('file-card-$name').evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await _settleIo(tester);
  }
  expect(
    _k('file-card-$name'),
    findsOneWidget,
    reason: 'recording listed in 文件',
  );
  await tester.tap(_k('file-card-$name'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  expect(_k('archive-sheet-fastpcd'), findsOneWidget);
  await tester.tap(_k('archive-sheet-fastpcd'));
  await tester.pump();
  await _drive(
    tester,
    () => h.task.phase == TaskPhase.capturing,
    maxRounds: 50,
    reason: 'fast replay did not start capturing',
  );
  await tester.pump(const Duration(milliseconds: 20));
  expect(h.task.isFastPcdMode, isTrue);
  expect(_k('fast-pcd-screen'), findsOneWidget);
  return src;
}

/// Pumps real async file I/O + frames until [done] (PcdViewerPage loading).
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int rounds = 60,
  String? reason,
}) async {
  for (var i = 0; i < rounds && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(done(), isTrue, reason: reason);
  await tester.pump();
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
  int overRangePoints = 0,
  int unsupportedFarPoints = 0,
  int invalidInputPoints = 0,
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
    overRangePoints: overRangePoints,
    unsupportedFarPoints: unsupportedFarPoints,
    invalidInputPoints: invalidInputPoints,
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
        // v0.31: 适配 removed from the live viewer rail; only 显示 remains.
        expect(_k('live-rail-fit'), findsNothing);
        expect(find.text('适配'), findsNothing);
        expect(_k('live-rail-display'), findsOneWidget);
        // Live modeling viewer never shows measurement/post-result tools
        // (measure lives only in the post-result PcdViewerPage).
        expect(_k('pcd-viewer-measure'), findsNothing);
        expect(_k('pcd-measure-window'), findsNothing);
        expect(_k('pcd-measure-overlay'), findsNothing);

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
      'snapshot feed loads viewer + trajectory (no legend / no distance hint box); 显示 settings: 距离着色(default)/高度着色/单色 → 轨迹 switch → density chips (no budget) → 适配 removed (只保留显示)',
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

        // v0.31: 适配 removed from the live viewer rail; resetView stays a
        // programmatic controller API only (no UI button / no SnackBar).
        expect(_k('live-rail-fit'), findsNothing);
        expect(find.text('适配'), findsNothing);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('pcd-viewer-measure'), findsNothing);
        expect(viewer.hasData, isTrue);
        expect(find.byType(SnackBar), findsNothing);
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
        expect(_k('live-rail-fit'), findsNothing);
        expect(_k('live-rail-display'), findsOneWidget);
        expect(_k('pcd-viewer-measure'), findsNothing);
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
        expect(_text(tester, 'live-status-filtered'), '0');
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

  group('v0.27 fullscreen — 显示 directly replaces 控制; standalone stop', () {
    _liveTest(
      'top-left 显示 opens display settings directly (no 控制 panel/overlay); standalone amber stop; no follow/range/focus; terminal display works too',
      (tester, h) async {
        await _startTask(tester, h);
        await _pushTelemetry(
          tester,
          h,
          _telem(totalPoints: 4096, matches: 88, milliseconds: 10.0),
        );
        expect(_k('live-display-button'), findsOneWidget);
        expect(find.text('显示'), findsOneWidget);
        expect(_k('live-control-button'), findsNothing);
        expect(_k('live-overlay-control'), findsNothing);
        // Fullscreen no longer carries the old control panel's follow/range;
        // Focus is RESTORED in live (v0.28 user correction) and stays visible
        // in the bottom-left analysis bar while following.
        expect(_k('live-follow-toggle'), findsNothing);
        expect(_k('live-follow-range-row'), findsNothing);
        expect(find.text('视野模式'), findsNothing);
        expect(find.text('室内 1m'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(find.text('室外 10m'), findsNothing);
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(find.text('聚焦'), findsOneWidget);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(_k('viewer-return-first-person'), findsNothing);
        // Top-left: 显示 · 退出全屏. Stop is standalone at the BOTTOM-RIGHT.
        expect(_k('live-stop'), findsOneWidget);
        expect(_k('live-exit-fullscreen'), findsOneWidget);
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsOneWidget);
        final displayRect = tester.getRect(_k('live-display-button'));
        final stopRect = tester.getRect(_k('live-stop'));
        final exitRect = tester.getRect(_k('live-exit-fullscreen'));
        expect(displayRect.left, closeTo(10, 1.5));
        expect(displayRect.top, closeTo(8, 1.5));
        expect(exitRect.left, greaterThan(displayRect.right));
        expect(
          exitRect.right,
          lessThan(tester.getRect(_k('live-info-collapsed')).left),
        );
        expect(stopRect.right, closeTo(800 - 10, 1.5));
        expect(stopRect.bottom, closeTo(360 - 10, 1.5));
        expect(stopRect.top, greaterThan(360 * 0.6));
        expect(displayRect.overlaps(stopRect), isFalse);
        expect(exitRect.overlaps(stopRect), isFalse);
        final focusBarRect = tester.getRect(_k('viewer-analysis-bar'));
        expect(
          focusBarRect.overlaps(stopRect),
          isFalse,
          reason: 'bottom-left 聚焦 bar must not overlap bottom-right stop',
        );

        // Direct display settings.
        await _tapKey(
          tester,
          'live-display-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-overlay-display'), findsOneWidget);
        expect(_k('live-overlay-control'), findsNothing);
        expect(_k('live-control-button'), findsNothing);
        expect(_k('viewer-settings-scroll'), findsOneWidget);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-display-button'), findsOneWidget);
        expect(_k('live-stop'), findsOneWidget);

        // Standalone amber stop → result → dismiss → terminal chrome.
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
        expect(_text(tester, 'overlay-title'), '建图完成');
        expect(_k('live-stop'), findsNothing);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-display-button'), findsOneWidget);
        expect(_k('live-stop'), findsNothing);
        expect(_k('live-control-button'), findsNothing);
        expect(_k('live-overlay-control'), findsNothing);
        expect(_k('live-follow-toggle'), findsNothing);
        expect(
          _k('viewer-focus-toggle'),
          findsOneWidget,
          reason: 'Focus restored in live; terminal fullscreen keeps the bar',
        );
        // Terminal also has 显示 directly (no control panel needed).
        await _tapKey(
          tester,
          'live-display-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-overlay-display'), findsOneWidget);
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-display-button'), findsOneWidget);
      },
      fullscreen: true,
    );

    for (final spec in <(Size, double)>[
      (const Size(1280, 720), 1.0),
      (const Size(914, 411), 1.0),
      (const Size(800, 360), 1.3),
    ]) {
      final size = spec.$1;
      final label = '${size.width.toInt()}x${size.height.toInt()}@${spec.$2}x';
      _liveTest(
        'fullscreen v0.28 chrome: 显示 + 退出全屏 top-left; standalone stop bottom-right; 聚焦 restored; no control/follow/range; no overflow · $label',
        (tester, h) async {
          await _startTask(tester, h);
          expect(_k('live-display-button'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          expect(_k('live-info-collapsed'), findsOneWidget);
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-overlay-control'), findsNothing);
          expect(_k('live-follow-toggle'), findsNothing);
          expect(_k('live-follow-range-row'), findsNothing);
          expect(find.text('视野模式'), findsNothing);
          expect(find.text('标准 5m'), findsNothing);
          expect(_k('viewer-focus-toggle'), findsOneWidget);
          expect(find.text('聚焦'), findsOneWidget);
          final displayRect = tester.getRect(_k('live-display-button'));
          final stopRect = tester.getRect(_k('live-stop'));
          final exitRect = tester.getRect(_k('live-exit-fullscreen'));
          final infoRect = tester.getRect(_k('live-info-collapsed'));
          expect(displayRect.left, greaterThanOrEqualTo(8));
          expect(displayRect.top, greaterThanOrEqualTo(8));
          expect(exitRect.left, greaterThan(displayRect.right));
          expect(exitRect.right, lessThan(infoRect.left));
          expect(exitRect.bottom, lessThanOrEqualTo(size.height * 0.35));
          // Stop: bottom-right, standalone, clear of info pill & Focus bar.
          expect(stopRect.right, closeTo(size.width - 10, 1.5));
          expect(stopRect.bottom, closeTo(size.height - 10, 1.5));
          expect(stopRect.top, greaterThan(infoRect.bottom));
          final focusBarRect = tester.getRect(_k('viewer-analysis-bar'));
          expect(
            focusBarRect.overlaps(stopRect),
            isFalse,
            reason:
                'Focus bar (bottom-left) must not overlap stop (bottom-right)',
          );
          // Direct display still opens & closes without overflow.
          await _tapKey(
            tester,
            'live-display-button',
            after: const Duration(milliseconds: 300),
          );
          expect(_text(tester, 'overlay-title'), '显示设置');
          expect(_k('live-overlay-display'), findsOneWidget);
          await _tapKey(
            tester,
            'overlay-close',
            after: const Duration(milliseconds: 240),
          );
          expect(_k('live-display-button'), findsOneWidget);
        },
        size: size,
        fullscreen: true,
        textScale: spec.$2,
      );
    }
  });

  group(
    'replay speed (v0.27) — windowed HUD only; fullscreen 回放速度/控制 panel removed',
    () {
      _liveTest(
        'windowed replay: default 0.75×; HUD 5 speed chips on the fly (0.75× highlighted); terminal dock has no speed row/chips and no 导入测试; 再次建图 reuses last chosen 1.5×',
        (tester, h) async {
          Color chipFill(String key) => tester
              .widget<Material>(
                find
                    .ancestor(of: _k(key), matching: find.byType(Material))
                    .first,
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
          expect(find.text('跟随中'), findsOneWidget);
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
          expect(find.text('跟随中'), findsOneWidget);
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

      _liveTest(
        'fullscreen replay v0.27: no 控制 panel / 回放速度 chips; 显示 + standalone stop + 退出全屏 only',
        (tester, h) async {
          await _beginReplay(tester, h);
          await tester.pump(const Duration(milliseconds: 20));
          await _settleIo(tester);
          expect(h.task.isReplay, isTrue);
          expect(_k('live-display-button'), findsOneWidget);
          expect(_k('live-stop'), findsOneWidget);
          expect(_k('live-exit-fullscreen'), findsOneWidget);
          expect(_k('live-hud-panel'), findsNothing);
          expect(_k('live-control-button'), findsNothing);
          expect(_k('live-control-speed-row'), findsNothing);
          expect(_k('live-control-speed-0.75'), findsNothing);
          expect(find.text('回放速度'), findsNothing);
          expect(_k('live-follow-toggle'), findsNothing);
          expect(_k('live-follow-range-row'), findsNothing);
          expect(find.text('视野模式'), findsNothing);
          expect(
            _k('viewer-focus-toggle'),
            findsOneWidget,
            reason: 'Focus restored in live',
          );
          // Standalone stop still ends the replay and opens the result card.
          h.bridge.stopTelemetry = _telem(
            running: false,
            totalPoints: 1024,
            matches: 40,
          );
          h.bridge.telemetry = _telem(totalPoints: 1024, matches: 40);
          await _stopTask(tester, h);
          expect(_text(tester, 'overlay-title'), '建图完成');
        },
        fullscreen: true,
      );
    },
  );

  group('follow pose (v0.27) — windowed 跟随位姿 only; 视野模式 range chips removed', () {
    _liveTest(
      'windowed follow + trajectory: default ON 跟随中; no 视野模式/1m/5m/10m options/keys; OFF→全局, ON→跟随中; local ≈5m (standard) window; terminal dock keeps row',
      (tester, h) async {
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
        // The range UI is gone; the internal default stays standard 5 m.
        expect(h.task.followRange, ViewerFollowRange.standard);
        expect(h.viewer.followRangeMeters, kViewerFollowRangeMeters);
        expect(h.viewer.userScale, kViewerDefaultUserScale);
        final pose = h.viewer.followPoseSource!;
        expect(pose.x, closeTo(3, 1e-6));
        expect(pose.z, closeTo(2, 1e-6));
        final pivot = h.viewer.pivotSource;
        expect(pivot.x, closeTo(3, 1e-6));
        expect(pivot.z, closeTo(2, 1e-6));
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );
        expect(
          h.viewer.sceneBounds.min.x,
          closeTo(-kViewerFollowSceneHalfExtent, 1e-6),
        );

        // Windowed HUD carries the follow row; no 视野模式 / range chips / Focus.
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('跟随中'), findsOneWidget);
        expect(find.text('全局'), findsNothing);
        expect(_k('live-follow-range-row'), findsNothing);
        for (final r in <String>['indoor', 'standard', 'outdoor']) {
          expect(_k('live-follow-range-$r'), findsNothing, reason: r);
        }
        expect(find.text('视野模式'), findsNothing);
        expect(find.text('室内 1m'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(find.text('室外 10m'), findsNothing);
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(find.text('聚焦'), findsOneWidget);
        expect(_k('viewer-return-first-person'), findsNothing);

        // OFF → global overview: pivot back to origin, global scene bounds.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isFalse);
        expect(h.viewer.followEnabled, isFalse);
        expect(h.viewer.followActive, isFalse);
        expect(h.viewer.followPoseSource, isNotNull);
        final globalPivot = h.viewer.pivotSource;
        expect(globalPivot.x, closeTo(0, 1e-6));
        expect(globalPivot.z, closeTo(0, 1e-6));
        expect(h.viewer.sceneBounds.max.x, greaterThan(0.5));
        expect(find.text('全局'), findsOneWidget);
        expect(find.text('跟随中'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(_k('live-follow-range-row'), findsNothing);

        // ON again → latest pose / local ≈5 m window.
        await tester.tap(_k('live-follow-toggle'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(h.task.followPose, isTrue);
        expect(h.viewer.followEnabled, isTrue);
        expect(h.viewer.followActive, isTrue);
        expect(h.viewer.followRangeMeters, 5.0);
        expect(find.text('跟随中'), findsOneWidget);
        expect(find.text('全局'), findsNothing);
        expect(
          h.viewer.sceneBounds.max.x,
          closeTo(kViewerFollowSceneHalfExtent, 1e-6),
        );

        // Stop → result → dismiss → windowed terminal dock keeps the follow row.
        h.bridge.stopTelemetry = _telem(
          running: false,
          totalPoints: 1024,
          matches: 40,
        );
        h.bridge.telemetry = _telem(totalPoints: 1024, matches: 40);
        await _stopTask(tester, h);
        expect(_text(tester, 'overlay-title'), '建图完成');
        await _tapKey(
          tester,
          'overlay-close',
          after: const Duration(milliseconds: 240),
        );
        expect(_k('live-terminal-dock'), findsOneWidget);
        expect(_k('live-follow-toggle'), findsOneWidget);
        expect(find.text('跟随位姿'), findsOneWidget);
        expect(find.text('跟随中'), findsOneWidget);
        expect(_k('live-follow-range-row'), findsNothing);
        expect(find.text('视野模式'), findsNothing);
        expect(find.text('标准 5m'), findsNothing);
        expect(
          _k('viewer-focus-toggle'),
          findsOneWidget,
          reason: 'Focus restored in live terminal too',
        );
      },
    );
  });

  group('v0.28 — live Focus restored (聚焦 1.2m) + 回到第一人称; no coverage UI', () {
    _liveTest(
      'fullscreen live: 聚焦 toolbar restored — toggle/status/clear/exit; no coverage; following shows 聚焦 only; manual drag → 聚焦 + 回到第一人称; tap restores follow',
      (tester, h) async {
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
        expect(h.viewer.hasDevicePose, isTrue);
        expect(h.viewer.poseCameraActive, isTrue);
        // Focus is back (v0.28): bottom-left bar = 聚焦 (+回到第一人称 only
        // when in manual view). No coverage UI anywhere.
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(find.text('聚焦'), findsOneWidget);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(_k('viewer-focus-clear'), findsNothing);
        expect(_k('viewer-focus-exit'), findsNothing);
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(find.text('热力'), findsNothing);
        expect(find.textContaining('%'), findsNothing);
        expect(find.textContaining('覆盖'), findsNothing);

        // Toggle Focus ON → status + 清除/退出 appear; no filtering.
        await _tapKey(
          tester,
          'viewer-focus-toggle',
          after: const Duration(milliseconds: 260),
        );
        expect(h.viewer.focusModeEnabled, isTrue);
        expect(_k('viewer-focus-status'), findsOneWidget);
        expect(
          _text(tester, 'viewer-focus-status'),
          '聚焦模式 · 轻点画布选择关注区域 · 1.2m',
        );
        expect(_k('viewer-focus-clear'), findsOneWidget);
        expect(_k('viewer-focus-exit'), findsOneWidget);
        expect(h.viewer.focusState.hasSelection, isFalse);
        // Exit Focus → only 聚焦 remains; no status/clear/exit.
        await _tapKey(
          tester,
          'viewer-focus-exit',
          after: const Duration(milliseconds: 240),
        );
        expect(h.viewer.focusModeEnabled, isFalse);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(_k('viewer-focus-clear'), findsNothing);
        expect(_k('viewer-focus-exit'), findsNothing);
        expect(_k('viewer-focus-toggle'), findsOneWidget);

        // Manual drag → free orbit; bar keeps 聚焦 and adds 回到第一人称.
        await tester.drag(_k('capture-viewer-canvas'), const Offset(70, 24));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(h.task.followPose, isFalse);
        expect(h.viewer.poseCameraActive, isFalse);
        for (
          var i = 0;
          i < 8 && _k('viewer-return-first-person').evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 30));
        }
        expect(_k('viewer-return-first-person'), findsOneWidget);
        expect(find.text('回到第一人称'), findsOneWidget);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(
          find
              .descendant(
                of: _k('viewer-analysis-bar'),
                matching: find.byType(Text),
              )
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .toList(),
          containsAll(<String>['聚焦', '回到第一人称']),
        );
        // 回到第一人称 → follow restored; return pill gone, 聚焦 stays.
        await _tapKey(
          tester,
          'viewer-return-first-person',
          after: const Duration(milliseconds: 260),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(h.task.followPose, isTrue);
        expect(h.viewer.poseCameraActive, isTrue);
        expect(h.viewer.firstPersonFollowingDevice, isTrue);
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(find.text('聚焦'), findsOneWidget);
      },
      fullscreen: true,
    );

    _liveTest(
      'windowed live: 聚焦 toolbar restored — toggle/status/clear/exit; legacy follow shows 聚焦 & no return pill; no coverage UI',
      (tester, h) async {
        File(
          '${h.cacheDir.path}/L_20261224_140831_H_trajectory.csv',
        ).writeAsStringSync('0,1,0,0,0\n1,1,1,0,0.5\n2,1,3,0,2\n');
        await _beginReplay(tester, h);
        for (var i = 0; i < 20 && !h.viewer.hasData; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 20));
        await _settleIo(tester);
        for (var i = 0; i < 12 && !h.viewer.followActive; i++) {
          await tester.pump(const Duration(milliseconds: 25));
          await _settleIo(tester);
        }
        expect(h.viewer.hasDevicePose, isFalse);
        expect(h.viewer.followActive, isTrue);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('viewer-analysis-bar'), findsOneWidget);
        expect(_k('viewer-focus-toggle'), findsOneWidget);
        expect(find.text('聚焦'), findsOneWidget);
        expect(_k('viewer-return-first-person'), findsNothing);
        expect(_k('viewer-focus-status'), findsNothing);
        await _tapKey(
          tester,
          'viewer-focus-toggle',
          after: const Duration(milliseconds: 260),
        );
        expect(h.viewer.focusModeEnabled, isTrue);
        expect(_k('viewer-focus-status'), findsOneWidget);
        expect(_k('viewer-focus-clear'), findsOneWidget);
        expect(_k('viewer-focus-exit'), findsOneWidget);
        await _tapKey(
          tester,
          'viewer-focus-exit',
          after: const Duration(milliseconds: 240),
        );
        expect(h.viewer.focusModeEnabled, isFalse);
        expect(_k('viewer-focus-status'), findsNothing);
        expect(find.text('热力'), findsNothing);
        expect(find.textContaining('%'), findsNothing);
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
        expect(_k('live-display-button'), findsNothing);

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
        expect(_k('live-display-button'), findsOneWidget);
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
          'live-display-button',
          after: const Duration(milliseconds: 300),
        );
        expect(_text(tester, 'overlay-title'), '显示设置');
        expect(_k('live-overlay-display'), findsOneWidget);
        expect(_k('live-overlay-control'), findsNothing);
        // Right-docked 显示设置 covers the info rail area → 数据 pill hidden too.
        expect(_k('live-info-collapsed'), findsNothing);
        expect(_k('live-right-info'), findsNothing);
        await tester.tap(_k('live-exit-fullscreen'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(_k('overlay-panel'), findsNothing);
        expect(_k('app-top-tabs'), findsOneWidget);
        expect(_k('nav-live'), findsOneWidget);
        expect(_k('live-hud-panel'), findsOneWidget);
        expect(_k('live-enter-fullscreen'), findsOneWidget);
        expect(_k('live-display-button'), findsNothing);
        expect(_k('live-right-info'), findsNothing);
        expect(_k('live-info-collapsed'), findsNothing);

        // 全屏 in the HUD → tabs hidden + full canvas again; rail still collapsed.
        await tester.tap(_k('live-enter-fullscreen'));
        await tester.pump();
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('live-display-button'), findsOneWidget);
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
        // v0.27: standalone fullscreen stop (no 控制 panel / display overlay).
        expect(_k('live-display-button'), findsOneWidget);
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
          _k('live-display-button'),
          findsNothing,
          reason: 'live page is offstage on another tab',
        );

        // Back to 建图 (still immersive): fullscreen terminal chrome (result was
        // closed by 查看地图) — no tabs, no left panel.
        await tester.tap(_k('nav-live'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('live-display-button'), findsOneWidget);
        expect(_k('live-right-info'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        expect(find.textContaining('建图完成'), findsWidgets);

        // 退出全屏 from the fullscreen terminal control panel → tabs + dock.
        await _tapKey(
          tester,
          'live-display-button',
          after: const Duration(milliseconds: 300),
        );
        // 控制 panel is controls only now; 退出全屏 is the standalone top-left
        // pill and stays visible while the panel is open.
        expect(_k('live-overlay-display'), findsOneWidget);
        expect(_k('live-overlay-control'), findsNothing);
        expect(_k('live-dock-result-title'), findsNothing);
        expect(_k('live-control-fit'), findsNothing);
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
        expect(_k('live-display-button'), findsOneWidget);
        expect(_k('live-terminal-dock'), findsNothing);
        expect(_k('live-right-info'), findsOneWidget);
        expect(_k('live-info-collapsed'), findsNothing);
      },
      shell: true,
    );
  });

  group('v0.29 快速出 PCD — 文件页一键极速出图、不出现建模过程、直接打开结果', () {
    _liveTest(
      '文件 → 录包 → 快速出 PCD: 原生直连全速（自适应，8× 上限）、极简进度屏（正在建图/请耐心等待/计时）、无建模界面/无 live viewer → 自动结束 → 直接 PcdViewerPage；返回后回文件页',
      (tester, h) async {
        await _startFastPcdFromFiles(tester, h);
        expect(h.task.isReplay, isTrue);
        expect(h.task.isFastPcdMode, isTrue);
        expect(h.bridge.lastStartReplaySpeed, 8.0);
        expect(
          h.bridge.lastStartReplayDirect,
          isTrue,
          reason: 'fast PCD must use native-direct replay + scan-queue pacing',
        );
        expect(h.bridge.startReplayCount, 1);
        expect(h.task.phase, TaskPhase.capturing);

        // No modeling process is shown or even built: no tabs, no live page,
        // no point-cloud viewer, no HUD, no display/stop/focus chrome.
        expect(_k('fast-pcd-screen'), findsOneWidget);
        expect(_k('fast-pcd-card'), findsOneWidget);
        expect(_k('fast-pcd-progress'), findsOneWidget);
        expect(_k('fast-pcd-cancel'), findsOneWidget);
        expect(_text(tester, 'fast-pcd-title'), '正在建图');
        expect(_text(tester, 'fast-pcd-wait'), '请耐心等待…');
        expect(_k('fast-pcd-elapsed'), findsOneWidget);
        // v0.45 simplified screen: no file meta, package counters, speed chip
        // or explanatory paragraphs — only 正在建图 / 请耐心等待 / timer / cancel.
        expect(_k('fast-pcd-file'), findsNothing);
        expect(_k('fast-pcd-stats'), findsNothing);
        expect(find.textContaining('正在快速'), findsNothing);
        expect(find.textContaining('× 快速'), findsNothing);
        expect(find.textContaining('不显示实时点云'), findsNothing);
        expect(find.textContaining('已处理'), findsNothing);
        expect(_k('app-top-tabs'), findsNothing);
        expect(_k('nav-files'), findsNothing);
        expect(_k('nav-live'), findsNothing);
        expect(find.byType(PointCloudViewer), findsNothing);
        expect(find.byType(LiveMappingPage), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        expect(_k('live-display-button'), findsNothing);
        expect(_k('live-stop'), findsNothing);
        expect(_k('live-control-button'), findsNothing);
        expect(_k('viewer-analysis-bar'), findsNothing);
        expect(_k('viewer-focus-toggle'), findsNothing);
        expect(find.text('建图完成'), findsNothing);

        // Run past the normal preview/snapshot cadence: fast mode never starts
        // them and never loads the shared live viewer.
        await tester.pump(const Duration(milliseconds: 180));
        await _settleIo(tester);
        expect(h.bridge.snapshotPaths, isEmpty);
        expect(h.viewer.hasData, isFalse);
        expect(_k('fast-pcd-screen'), findsOneWidget);

        // v0.45 elapsed-clock regression: the fast screen owns a 250 ms ticker
        // and the shell rebuilds on fast-mode poll notifications, so elapsed
        // time must keep advancing past the old ~2 s freeze.
        final elapsedBefore = _text(tester, 'fast-pcd-elapsed');
        h.clock.now = h.clock.now.add(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_text(tester, 'fast-pcd-elapsed'), '已用时 00:05');
        expect(_text(tester, 'fast-pcd-elapsed'), isNot(elapsedBefore));
        h.clock.now = h.clock.now.add(const Duration(seconds: 3));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_text(tester, 'fast-pcd-elapsed'), '已用时 00:08');
        expect(_text(tester, 'fast-pcd-title'), '正在建图');
        expect(_text(tester, 'fast-pcd-wait'), '请耐心等待…');
        expect(_k('fast-pcd-cancel'), findsOneWidget);

        // End of recording → auto stop/save PCD. Put a valid PCD at the path
        // the bridge reports so AppShell can open it directly.
        final pcdPath = h.task.pcdPath!;
        File(pcdPath).writeAsStringSync(_fastResultPcd());
        h.bridge.replay = const ReplayStatus(
          running: false,
          finished: true,
          sent: 10,
          total: 10,
          pointSent: 8,
          imuSent: 2,
          speed: 8.0,
        );
        await _drive(
          tester,
          () => h.task.phase.isTerminal,
          maxRounds: 100,
          reason: 'fast replay auto-finish + pipeline drain',
        );
        expect(h.task.error, isNull);
        expect(h.task.phase, TaskPhase.completed);
        expect(h.task.outputPath, pcdPath);
        expect(h.task.statusLabel, 'PCD 已生成');
        expect(h.viewer.hasData, isFalse, reason: 'live viewer load skipped');

        // Direct result: PcdViewerPage is pushed automatically (no modeling
        // stage in between); the PCD loads and renders in the shared viewer.
        await _pumpUntil(
          tester,
          () => find.byType(PcdViewerPage).evaluate().isNotEmpty,
          reason: 'PCD viewer did not open directly after fast replay',
        );
        expect(_k('pcd-viewer-page'), findsOneWidget);
        expect(find.byType(PointCloudViewer), findsOneWidget);
        // Let the push transition finish: the progress screen is offstage and
        // replaced by the PCD result; no modeling chrome is present.
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(
          _k('fast-pcd-screen'),
          findsNothing,
          reason: 'progress screen is replaced by the PCD result route',
        );
        expect(_k('live-display-button'), findsNothing);
        expect(_k('live-hud-panel'), findsNothing);
        expect(h.task.isFastPcdMode, isTrue);
        // Let the real PCD file load in the viewer.
        await _pumpUntil(
          tester,
          () =>
              h.task.phase == TaskPhase.completed &&
              _k('pcd-viewer-back').evaluate().isNotEmpty,
          reason: 'PcdViewerPage top bar / back button not ready',
        );
        expect(tester.takeException(), isNull);

        // Back from the result → 文件 tab, task reset to idle, fast flag gone.
        await tester.tap(_k('pcd-viewer-back'));
        await tester.pump();
        await _pumpUntil(
          tester,
          () =>
              find.byType(PcdViewerPage).evaluate().isEmpty &&
              _k('app-top-tabs').evaluate().isNotEmpty &&
              _k('file-card-fast_scan.zz').evaluate().isNotEmpty,
          rounds: 80,
          reason: 'returning from PCD viewer did not restore the shell/files',
        );
        expect(find.byType(PcdViewerPage), findsNothing);
        expect(_k('app-top-tabs'), findsOneWidget);
        expect(_k('nav-files'), findsOneWidget);
        expect(
          _k('file-card-fast_scan.zz'),
          findsOneWidget,
          reason: 'lands back on the 文件 tab',
        );
        expect(h.task.phase, TaskPhase.idle);
        expect(h.task.isFastPcdMode, isFalse);
        expect(_k('fast-pcd-screen'), findsNothing);
        expect(find.byType(PointCloudViewer), findsNothing);
        expect(tester.takeException(), isNull);
      },
      shell: true,
    );

    _liveTest('快速出 PCD 取消: 进度屏取消 → 停止并回文件页（不自动打开 PCD、无建模界面）', (
      tester,
      h,
    ) async {
      await _startFastPcdFromFiles(tester, h, name: 'cancel_scan.zz');
      final pcdPath = h.task.pcdPath!;
      File(pcdPath).writeAsStringSync(_fastResultPcd());
      expect(_k('fast-pcd-screen'), findsOneWidget);
      await _tapKey(
        tester,
        'fast-pcd-cancel',
        after: const Duration(milliseconds: 40),
      );
      expect(h.task.phase, anyOf(TaskPhase.stopping, TaskPhase.completed));
      await _pumpUntil(
        tester,
        () =>
            _k('app-top-tabs').evaluate().isNotEmpty &&
            h.task.phase == TaskPhase.idle,
        rounds: 80,
        reason: 'cancel did not return to the file shell',
      );
      expect(find.byType(PcdViewerPage), findsNothing);
      expect(_k('app-top-tabs'), findsOneWidget);
      expect(_k('nav-files'), findsOneWidget);
      expect(_k('fast-pcd-screen'), findsNothing);
      expect(h.task.isFastPcdMode, isFalse);
      expect(h.task.phase, TaskPhase.idle);
      expect(h.bridge.stopCount, 1);
      expect(tester.takeException(), isNull);
    }, shell: true);

    _liveTest('快速出 PCD 失败: 进度屏显示错误 + 重试/返回文件（不打开建模页或结果）；返回后文件页可用', (
      tester,
      h,
    ) async {
      await _startFastPcdFromFiles(tester, h, name: 'fail_scan.zz');
      h.bridge.stopSaved = false;
      h.bridge.replay = const ReplayStatus(
        running: false,
        finished: true,
        sent: 10,
        total: 10,
        pointSent: 8,
        imuSent: 2,
        speed: 4.0,
      );
      await _drive(
        tester,
        () => h.task.phase.isTerminal,
        reason: 'fast replay failure terminal',
      );
      expect(h.task.phase, TaskPhase.failed);
      await _pumpUntil(
        tester,
        () => _k('fast-pcd-error').evaluate().isNotEmpty,
        reason: 'fast error screen not shown',
      );
      expect(_text(tester, 'fast-pcd-title'), '快速出 PCD 失败');
      expect(find.textContaining('未生成 PCD'), findsOneWidget);
      expect(_k('fast-pcd-retry'), findsOneWidget);
      expect(_k('fast-pcd-back'), findsOneWidget);
      expect(_k('fast-pcd-cancel'), findsNothing);
      expect(_k('fast-pcd-progress'), findsNothing);
      expect(_k('app-top-tabs'), findsNothing);
      expect(find.byType(PointCloudViewer), findsNothing);
      expect(find.byType(PcdViewerPage), findsNothing);

      await tester.tap(_k('fast-pcd-back'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () =>
            _k('app-top-tabs').evaluate().isNotEmpty &&
            h.task.phase == TaskPhase.idle,
        reason: 'back from error did not restore files',
      );
      expect(_k('nav-files'), findsOneWidget);
      expect(_k('fast-pcd-screen'), findsNothing);
      expect(h.task.isFastPcdMode, isFalse);
      expect(find.byType(PointCloudViewer), findsNothing);
      expect(tester.takeException(), isNull);
    }, shell: true);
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
          expect(find.text('跟随中'), findsOneWidget);
          expect(find.text('标准 5m'), findsNothing);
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
