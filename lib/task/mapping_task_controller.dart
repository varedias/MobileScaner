import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../acquisition/capture_acquisition.dart';
import '../core/task_naming.dart';
import '../engine/engine_models.dart';
import '../engine/mapping_bridge.dart';
import '../files/file_manager_service.dart';
import '../viewer/pcd_file_parser.dart';
import '../viewer/point_cloud_viewer.dart';
import '../viewer/trajectory.dart';
import '../viewer/viewer_pose.dart';
import 'task_phase.dart';

/// Application-level state machine for one live acquisition / mapping task.
///
/// Responsibilities (kept in one place so the UI stays declarative):
///  * lifecycle: start → capture → stop → final PCD / `.zz` output;
///  * wiring: Capture's UDP receiver → loopback ingest → native SLAM → shared viewer;
///  * cadence: periodic telemetry polls (400 ms), live viewer snapshots (~1.5 s),
///    elapsed clock ticks and bounded retries on transient snapshot errors;
///  * naming & output: `L_<capture start timestamp>_H.pcd` or `..._H.zz`;
///  * status: exposes phase / mode / telemetry / audio-free capture stats / errors
///    for the optional floating task panel.
///
/// It is created once at app start and passed to the pages; switching tabs or
/// rebuilding the live page does not dispose it or interrupt capture.
class MappingTaskController extends ChangeNotifier {
  MappingTaskController({
    required MappingBridge bridge,
    required CaptureAcquisition acquisition,
    PointCloudViewerController? viewer,
    DateTime Function()? now,
    this.snapshotInterval = const Duration(milliseconds: 1500),
    this.pollInterval = const Duration(milliseconds: 400),
    this.tickInterval = const Duration(milliseconds: 1000),
    this.previewInterval = const Duration(milliseconds: 100),
    this.settleDelay = const Duration(milliseconds: 250),
    this.speedWindow = const Duration(seconds: 4),
    double replaySpeed = 0.75,
  }) : _bridge = bridge,
       _acquisition = acquisition,
       _now = now ?? DateTime.now,
       _replaySpeed = replaySpeed,
       _ownsViewer = viewer == null,
       _viewer = viewer ?? PointCloudViewerController(parser: PcdFileParser()) {
    // Manual camera drag leaves device-follow in the viewer; keep the task's
    // followPose flag/UI in sync (the viewer calls this with false).
    _viewer.onFollowEnabledChanged = _handleViewerFollowChanged;
    // v0.54: fresh real-time sessions grow their submitted point budget slowly
    // instead of dumping the whole first burst into one frame.
    _viewer.setLiveStartupRevealEnabled(true);
  }

  void _handleViewerFollowChanged(bool enabled) {
    if (_followPose == enabled) return;
    _followPose = enabled;
    notifyListeners();
  }

  final MappingBridge _bridge;
  final CaptureAcquisition _acquisition;
  final DateTime Function() _now;

  /// Cadence knobs (centralised for tests / tuning).
  final Duration snapshotInterval;
  final Duration pollInterval;
  final Duration tickInterval;

  /// Incremental preview polling cadence (native preview updates at ≤10 Hz).
  /// This is the smooth-render feeder; full-PCD snapshots are only a fallback.
  final Duration previewInterval;

  /// Time given to the loopback receiver + native reorder window to drain after
  /// the UDP receiver has been stopped and before the native pipeline is stopped.
  final Duration settleDelay;
  final Duration speedWindow;

  /// Selected import-test replay speed (0.5×–2×; default 1.0× = real time).
  /// Adjustable before start and on the fly via [setReplaySpeed].
  double _replaySpeed;
  double get replaySpeed => _replaySpeed;

  /// Speed options offered by the replay UI.
  static const List<double> replaySpeedOptions = <double>[
    0.5,
    0.75,
    1.0,
    1.5,
    2.0,
  ];

  /// Live pose-follow view (0.23): **default ON** for live mapping & replay.
  /// ON = camera/pivot follows the newest tracked pose with a local near-field
  /// window of ≈5 m radius (short side at default zoom), panning with the path;
  /// OFF = the previous 3× global overview (pivot origin). Resets to ON for
  /// each new task. Archive mode has no live viewer, so the UI hides it there.
  bool _followPose = true;
  bool get followPose => _followPose;

  /// Enables/disables the live follow view. During an active task this
  /// immediately changes the shared viewer (local 5 m around the latest pose
  /// vs global overview); when no pose has arrived yet, ON takes effect as
  /// soon as the first tracked pose is read.
  void setFollowPose(bool enabled) {
    if (_followPose == enabled) return;
    _followPose = enabled;
    _viewer.setFollowEnabled(enabled);
    notifyListeners();
  }

  /// Follow range mode (0.24): **室内 1m / 标准 5m / 室外 10m**. Default
  /// [ViewerFollowRange.standard] (the 0.23 default); the operator's choice
  /// **persists across new tasks** (unlike the follow ON preference which
  /// resets to ON), so an outdoor operator only picks 室外 10m once.
  ViewerFollowRange _followRange = ViewerFollowRange.standard;
  ViewerFollowRange get followRange => _followRange;

  /// Changes the local view range / rendered sphere / ring radius. While
  /// following, the camera returns to its default view around the latest pose
  /// at the chosen range (1 / 5 / 10 m short-side radius at 3.0×).
  void setFollowRange(ViewerFollowRange range) {
    if (_followRange == range) return;
    _followRange = range;
    _viewer.setFollowRange(range);
    notifyListeners();
  }

  // --- smooth preview / trajectory state -------------------------------------------------------
  int _taskSeq = 0;
  bool _previewInFlight = false;
  bool _previewStarted = false;
  bool _previewDisabled = false;
  int _previewSession = -1;
  int _previewRevision = -1;
  int _previewOffset = 0;
  int _previewPoints = 0;
  DateTime? _lastPreviewAt;
  int _previewErrors = 0;
  int _trajectoryPointCount = 0;
  bool _trajectoryReading = false;
  // P2-3: skip re-reading/re-parsing the trajectory CSV when its size+mtime
  // have not changed since the last successful read (live preview ticks are
  // 10 Hz; the file is often refreshed more slowly).
  int _trajectoryFileLength = -1;
  int _trajectoryFileModifiedUs = -1;

  final PointCloudViewerController _viewer;
  final bool _ownsViewer;

  /// The one PCD viewer used for both live preview and the saved map.
  PointCloudViewerController get viewer => _viewer;

  final StreamController<String> _messages =
      StreamController<String>.broadcast();
  final List<String> _debugMessages = <String>[];

  /// One-off user-facing notices (SnackBar) for start / completion / failure.
  Stream<String> get messages => _messages.stream;

  /// Synchronous log of [messages] for tests and diagnostics.
  List<String> get debugMessages => List<String>.unmodifiable(_debugMessages);

  // --- bootstrap -----------------------------------------------------------------------------
  bool _bootstrapped = false;
  bool _bootstrapping = false;
  String? _bootstrapError;
  MappingBootstrap? _bootstrap;
  List<EngineInfo> _engines = const <EngineInfo>[];
  String? _engineId;
  String? _outputDirectory;
  String? _cacheDirectory;
  String? _externalFilesDirectory;
  String _version = '0.26.0';
  int _build = 35;

  // --- import-test replay state -------------------------------------------------------------
  String? _lastReplayPath;
  String? _pendingReplayPath;
  String? _replayPath;
  String? _replayFileName;
  bool _isReplay = false;
  bool _pendingFastPcd = false;
  bool _fastPcd = false;
  bool _lastReplayFast = false;
  // v0.29-fix: fast replay drain-before-stop state. `replay.finished` only
  // means the PCAP sender has handed the last datagram to the radar loopback;
  // the reorder heap / loopback sockets / native ingest may still hold a tail
  // of scans+IMU. Stopping SLAM immediately truncates/mis-times that tail and
  // produces outlier points. Wait until native telemetry stops growing first.
  int _fastDrainTicks = 0;
  int _fastDrainStable = 0;
  int _fastDrainLastTotal = -1;
  int _fastDrainLastProcessed = -1;
  ReplayStatus _replayStatus = ReplayStatus.idle;

  bool get bootstrapped => _bootstrapped;
  bool get bootstrapping => _bootstrapping;
  String? get bootstrapError => _bootstrapError;
  List<EngineInfo> get engines => _engines;
  String? get engineId => _engineId;
  String get version => _version;
  int get build => _build;

  EngineInfo? get selectedEngine {
    for (final engine in _engines) {
      if (engine.id == _engineId) return engine;
    }
    return null;
  }

  String get engineName => selectedEngine?.name ?? 'SLAM 引擎';
  String get matchLabel => selectedEngine?.matchLabel ?? '有效匹配';

  /// Library directory for `.pcd` / `.zz` outputs (external app files / ZZ).
  String? get outputDirectory => _outputDirectory;
  String? get cacheDirectory => _cacheDirectory;
  String? get externalFilesDirectory => _externalFilesDirectory;

  // --- task state ----------------------------------------------------------------------------
  TaskPhase _phase = TaskPhase.idle;
  CaptureOutputMode _mode = CaptureOutputMode.liveMapping;
  DateTime? _startedAt;
  DateTime? _endedAt;
  String? _baseName;
  String? _outputPath;
  String? _pcdPath;
  String? _archivePath;
  String? _cacheArchivePath;
  String? _cacheTrajectoryPath;
  String? _cacheSnapshotPath;
  String? _error;
  String? _resultNote;
  String? _pendingAcquisitionError;
  MappingTelemetry _telemetry = MappingTelemetry.idle;
  CaptureStats _stats = CaptureStats.zero;
  final ListQueue<_SpeedSample> _speedSamples = ListQueue<_SpeedSample>();
  DateTime? _lastSnapshotAt;
  int _lastSnapshotPoints = 0;
  int _filesRevision = 0;
  bool _bridgeCleanupNeeded = false;

  TaskPhase get phase => _phase;
  CaptureOutputMode get mode => _mode;

  /// True from "准备中" until the stop flow finishes. Mutating controls and the
  /// mode switch are disabled in this window.
  bool get isActive => _phase.isActive;
  bool get isCapturing => _phase == TaskPhase.capturing;
  bool get canStart =>
      _bootstrapped && !isActive && !_bootstrapping && !_bootstrapping;
  bool get canStop => _phase == TaskPhase.capturing;

  /// Short label for the status pill: "实时建图中" / "回放建图中" / "录包中".
  String get statusLabel {
    if (_phase == TaskPhase.capturing || _phase == TaskPhase.stopping) {
      if (_fastPcd) return '快速出图中';
      if (_isReplay) return '回放建图中';
      return _mode == CaptureOutputMode.liveMapping ? '实时建图中' : '录包中';
    }
    if (_phase == TaskPhase.completed) {
      if (_fastPcd) return 'PCD 已生成';
      return _mode == CaptureOutputMode.liveMapping ? '建图完成' : '录包已保存';
    }
    return _phase.label;
  }

  /// True while the current/last task was fed by an imported PCAP replay.
  bool get isReplay => _isReplay;

  /// File name of the recording being replayed (null for live/archive tasks).
  String? get replayFileName => _replayFileName;

  /// Path of the recording being replayed (null for live/archive tasks).
  String? get replayPath => _replayPath;

  /// Last replay path used in this app session (kept for "retry" after a
  /// failed replay, even after [clearResult]).
  String? get lastReplayPath => _lastReplayPath;

  /// Latest replay progress / finish state polled from the bridge.
  ReplayStatus get replayStatus => _replayStatus;

  /// Requested replay speed for 「快速出 PCD」 (bridge ceiling, 8×).
  ///
  /// History: v0.29 first used 8× open-loop UDP and lost/mis-timed packets on
  /// device (sparse outliers); it was lowered to 2×. v0.45 raised it to 4×
  /// with the same open-loop chain and data loss persisted. v0.46 fixes the
  /// root cause instead of a magic multiplier: fast output now uses the
  /// **native-direct path with closed-loop scan-queue backpressure**
  /// (`startReplay(..., direct: true)`): it bypasses the UDP/Dart/Java
  /// receiver chain, feeds `NativeBridge.ingest` directly, pauses whenever the
  /// native SLAM scan queue has a pending scan, and drains the tail. Effective
  /// speed = the SLAM engine's real processing rate (could be below or above
  /// the reported 8×; direct mode ignores wall pacing), never a blind
  /// wall-clock rate; the map is complete because the 3-scan native queue
  /// cannot overflow. [fastReplaySpeed] is the requested/reported value for
  /// bridge compatibility, not a hard cap in direct mode. Normal replay is
  /// unchanged.
  static const double fastReplaySpeed = 8.0;

  /// True while the current/last task is a 「快速出 PCD」 recording run: v0.46
  /// uses native-direct replay paced by the native SLAM scan queue (requested
  /// ceiling [fastReplaySpeed]; effective speed = SLAM processing rate), with
  /// **no live preview, no snapshot polling, no viewer updates and no modeling
  /// UI**. The task still saves a normal `.pcd` (+ trajectory sidecar) and can
  /// be retried.
  bool get isFastPcdMode => _fastPcd;

  DateTime? get startedAt => _startedAt;
  DateTime? get endedAt => _endedAt;

  Duration get elapsed {
    final start = _startedAt;
    if (start == null) return Duration.zero;
    final end = _endedAt ?? _now();
    final value = end.difference(start);
    return value.isNegative ? Duration.zero : value;
  }

  /// Base name (`L_<timestamp>_H`) of the current / last task.
  String? get baseName => _baseName;

  /// The file written by the task (PCD in live-mapping mode, ZZ in archive mode).
  /// `null` while starting/running or when nothing valid was produced.
  String? get outputPath => _outputPath;
  String? get pcdPath => _pcdPath;
  String? get archivePath => _archivePath;

  /// Latest error of the current/last task (start failure, capture failure, ...).
  String? get error => _error;

  /// Non-fatal remark shown after completion (e.g. partial cloud saved).
  String? get resultNote => _resultNote;

  MappingTelemetry get telemetry => _telemetry;
  CaptureStats get stats => _stats;
  DateTime? get lastSnapshotAt => _lastSnapshotAt;
  int get lastSnapshotPoints => _lastSnapshotPoints;

  /// Points received through the incremental preview stream (0 when the
  /// fallback PCD-snapshot feeder is used).
  int get previewPointCount => _previewPoints;
  bool get previewStreaming => _previewStarted && _previewPoints > 0;

  /// Trajectory samples currently shown (tracked poses read from the CSV).
  int get trajectoryPointCount => _trajectoryPointCount;

  /// Incremented whenever an output file is written or a task ends; file /
  /// library pages use it to refresh while they are visible.
  int get filesRevision => _filesRevision;

  /// True while in live mapping and no radar packet has reached the engine yet.
  /// Uses engine telemetry (not the acquisition's own count) so the hint clears
  /// as soon as the native runtime accepts real packets.
  bool get waitingForRadar =>
      _phase == TaskPhase.capturing &&
      !_isReplay &&
      _mode == CaptureOutputMode.liveMapping &&
      _telemetry.pointAccepted == 0 &&
      _telemetry.totalPoints == 0;

  /// Rolling capture throughput in bytes/second (same 4 s window as Capture).
  double get captureSpeedBytesPerSec {
    if (_speedSamples.length < 2) return 0;
    final first = _speedSamples.first;
    final last = _speedSamples.last;
    final elapsedUs = last.at.difference(first.at).inMicroseconds;
    final delta = last.totalBytes - first.totalBytes;
    if (elapsedUs <= 0 || delta <= 0) return 0;
    return delta * 1000000.0 / elapsedUs;
  }

  // --- bootstrap -----------------------------------------------------------------------------

  /// Reads engines/directories from the native bridge and prepares the library
  /// directory. Safe to call again after a failure.
  Future<void> bootstrap() async {
    if (_bootstrapping || _bootstrapped) return;
    _bootstrapping = true;
    _bootstrapError = null;
    notifyListeners();
    try {
      final data = await _bridge.bootstrap();
      final external = data.externalFilesDir.isNotEmpty
          ? data.externalFilesDir
          : data.filesDir;
      final outputDir = _join(_join(external, 'ZZ'), '');
      await Directory(outputDir).create(recursive: true);
      _bootstrap = data;
      _engines = data.engines;
      _engineId = data.engines.any((engine) => engine.id == data.engineId)
          ? data.engineId
          : (data.engines.isNotEmpty ? data.engines.first.id : null);
      _externalFilesDirectory = external;
      _outputDirectory = outputDir;
      _cacheDirectory = data.cacheDir.isNotEmpty
          ? data.cacheDir
          : Directory.systemTemp.path;
      _version = data.version;
      _build = data.build;
      _bootstrapped = true;
      _bootstrapError = null;
      _viewer.clear();
    } on MappingBridgeException catch (error) {
      _bootstrapError = error.message;
    } catch (_) {
      _bootstrapError = '原生引擎初始化失败，请稍后重试';
    } finally {
      _bootstrapping = false;
      notifyListeners();
    }
  }

  // --- user commands -------------------------------------------------------------------------

  /// Switches the next task between live mapping (default) and saving a `.zz`
  /// archive. Disabled while a task is active.
  bool setMode(CaptureOutputMode next) {
    if (isActive || _mode == next) return !isActive;
    _mode = next;
    _error = null;
    _resultNote = null;
    _outputPath = null;
    _pcdPath = null;
    _archivePath = null;
    notifyListeners();
    return true;
  }

  /// Selects the SLAM engine for the next live-mapping task.
  Future<bool> selectEngine(String id) async {
    if (!_bootstrapped || _bootstrapping) return false;
    if (isActive) {
      _emit('正在采集中，停止后才能切换引擎');
      return false;
    }
    if (_engineId == id && _engines.any((engine) => engine.id == id)) {
      return true;
    }
    if (!_engines.any((engine) => engine.id == id)) {
      _emit('不可用的 SLAM 引擎');
      return false;
    }
    try {
      final applied = await _bridge.selectEngine(id);
      _engineId = applied;
      notifyListeners();
      return true;
    } on MappingBridgeException catch (error) {
      _emit(error.message);
      return false;
    } catch (_) {
      _emit('切换引擎失败，请稍后重试');
      return false;
    }
  }

  /// Starts a task with the current [mode]. Live mapping is the default.
  ///
  /// When a replay was queued with [startReplay] the task runs in live-mapping
  /// mode (same SLAM / viewer / PCD save path) but consumes the imported PCAP
  /// instead of a real sensor.
  Future<void> startTask() async {
    if (!_bootstrapped || isActive || _bootstrapping) return;
    final replayPath = _pendingReplayPath;
    _pendingReplayPath = null;
    final replay = replayPath != null;
    final fast = replay && _pendingFastPcd;
    _pendingFastPcd = false;
    _fastPcd = fast;
    _lastReplayFast = fast;
    _isReplay = replay;
    _replayPath = replayPath;
    _replayFileName = replay ? _fileName(replayPath) : null;
    _replayStatus = ReplayStatus(speed: fast ? fastReplaySpeed : _replaySpeed);
    if (replay) {
      _mode = CaptureOutputMode.liveMapping;
    } else {
      _lastReplayPath = null;
    }
    final startedAt = _now();
    final base = taskBaseName(startedAt);
    _mode = _mode; // keep current selection
    _phase = TaskPhase.starting;
    _error = null;
    _resultNote = null;
    _pendingAcquisitionError = null;
    _startedAt = startedAt;
    _endedAt = null;
    _baseName = base;
    _outputPath = null;
    _pcdPath = null;
    _archivePath = null;
    _cacheArchivePath = null;
    _cacheTrajectoryPath = null;
    _telemetry = MappingTelemetry.idle;
    _stats = CaptureStats.zero;
    _speedSamples.clear();
    _lastSnapshotAt = null;
    _lastSnapshotPoints = 0;
    _fastDrainTicks = 0;
    _fastDrainStable = 0;
    _fastDrainLastTotal = -1;
    _fastDrainLastProcessed = -1;
    _taskSeq++;
    _resetPreviewState();
    _trajectoryPointCount = 0;
    _followPose = true;
    _viewer.clear();
    _viewer.setFollowRange(_followRange);
    _viewer.setFollowEnabled(_followPose);
    notifyListeners();

    final dir = _outputDirectory!;
    final cache = _cacheDirectory!;
    try {
      await Directory(dir).create(recursive: true);
      if (_mode == CaptureOutputMode.liveMapping) {
        if (_engineId == null || _engineId!.isEmpty) {
          throw StateError('没有可用的 SLAM 引擎');
        }
        _cacheArchivePath = _join(cache, archiveCacheFileName(startedAt));
        _cacheTrajectoryPath = _join(cache, trajectoryCacheFileName(startedAt));
        _cacheSnapshotPath = _join(cache, kLiveSnapshotCacheName);
        _pcdPath = _join(dir, pcdFileName(startedAt));
        await _bridge.startMapping(
          engine: _engineId!,
          archivePath: _cacheArchivePath!,
          trajectoryPath: _cacheTrajectoryPath!,
          pointPort: _bootstrap!.defaultPointPort,
          imuPort: _bootstrap!.defaultImuPort,
        );
        _bridgeCleanupNeeded = true;
        _subscribeAcquisition();
        await _acquisition.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.liveMapping,
            pointPort: kRadarPointPort,
            imuPort: kRadarImuPort,
            forwardPointPort: _bootstrap!.defaultPointPort,
            forwardImuPort: _bootstrap!.defaultImuPort,
          ),
        );
        if (replayPath != null) {
          // The radar receiver is listening and SLAM is active: feed the
          // imported recording back through the device's radar loopback.
          // v0.46: fast output = native-direct ingest + scan-queue pacing;
          // normal replay keeps the UDP loopback path.
          await _bridge.startReplay(
            path: replayPath,
            speed: fast ? fastReplaySpeed : _replaySpeed,
            direct: fast,
          );
        }
      } else {
        _archivePath = _join(dir, archiveFileName(startedAt));
        _subscribeAcquisition();
        await _acquisition.start(
          CaptureStartConfig(
            mode: CaptureOutputMode.saveArchive,
            archivePath: _archivePath,
          ),
        );
      }
      _phase = TaskPhase.capturing;
      _startTimers();
      notifyListeners();
      _emit(
        fast
            ? '开始快速出 PCD'
            : replay
            ? '开始回放测试'
            : (_mode == CaptureOutputMode.liveMapping ? '开始实时建图' : '开始保存录包'),
      );
      final pending = _pendingAcquisitionError;
      _pendingAcquisitionError = null;
      if (pending != null) {
        unawaited(finishActiveTask(failure: '采集中断：$pending'));
      }
    } catch (error) {
      _cancelDataTimers();
      _unsubscribeAcquisition();
      try {
        await _acquisition.stop();
      } catch (_) {}
      if (_bridgeCleanupNeeded) {
        try {
          await _bridge.stopMapping(pcdPath: null);
        } catch (_) {}
        _bridgeCleanupNeeded = false;
      }
      _isReplay = false;
      _replayPath = null;
      _replayFileName = null;
      _replayStatus = ReplayStatus.idle;
      _fastPcd = false;
      _phase = TaskPhase.failed;
      _error = '启动失败：${_describe(error)}';
      _endedAt = _now();
      notifyListeners();
      _emit(_error!);
    }
  }

  /// Changes the import-test replay speed. Before/after a task it selects the
  /// speed for the next replay; during an active replay it re-paces the running
  /// recorder on the fly (native anchor-preserving setSpeed).
  Future<void> setReplaySpeed(double speed) async {
    final next = speed.isFinite
        ? speed.clamp(0.25, 4.0).toDouble()
        : _replaySpeed;
    if ((next - _replaySpeed).abs() < 1e-9) return;
    _replaySpeed = next;
    if (isActive && _isReplay) {
      try {
        await _bridge.setReplaySpeed(next);
        _replayStatus = ReplayStatus(
          running: _replayStatus.running,
          finished: _replayStatus.finished,
          error: _replayStatus.error,
          sent: _replayStatus.sent,
          total: _replayStatus.total,
          pointSent: _replayStatus.pointSent,
          imuSent: _replayStatus.imuSent,
          speed: next,
        );
      } catch (_) {
        _emit('调整回放速度失败');
      }
    }
    notifyListeners();
  }

  /// Starts a live-mapping task fed by an imported classic PCAP recording.
  ///
  /// The recording is replayed into the radar loopback at [replaySpeed]; the
  /// task then runs exactly like a live one (real-time viewer, stop & save PCD,
  /// auto-stop at end of recording). Returns false when it cannot start.
  ///
  /// With [fast] true this becomes 「快速出 PCD」: the same SLAM pipeline and
  /// PCD save run (v0.46: native-direct + scan-queue backpressure; fastReplaySpeed is the 8× ceiling) with **no live preview / snapshot /
  /// viewer updates**, no modeling UI, fast status polling, and the caller
  /// (AppShell) opens the result directly. Auto-stop at end of recording.
  Future<bool> startReplay(String pcapPath, {bool fast = false}) async {
    if (!_bootstrapped || isActive || _bootstrapping) return false;
    final path = pcapPath.trim();
    final lower = path.toLowerCase();
    if (path.isEmpty || !(lower.endsWith('.zz') || lower.endsWith('.pcap'))) {
      _emit('仅支持 .zz / .pcap 回放测试文件');
      return false;
    }
    try {
      if (!await File(path).exists()) {
        _emit('回放文件不存在');
        return false;
      }
    } catch (_) {
      _emit('无法读取回放文件');
      return false;
    }
    _lastReplayPath = path;
    _pendingReplayPath = path;
    _pendingFastPcd = fast;
    await startTask();
    return true;
  }

  /// 「快速出 PCD」: imported `.zz` / `.pcap` → SLAM at the fastest supported
  /// replay speed, no modeling process shown; AppShell shows a minimal
  /// progress screen and opens the saved PCD directly when this completes.
  Future<bool> startFastPcd(String pcapPath) =>
      startReplay(pcapPath, fast: true);

  /// Retries the last replay (used by the failure result's retry button).
  /// Preserves whether the failed run was a 「快速出 PCD」 task.
  Future<void> retryReplay() async {
    final path = _lastReplayPath;
    if (path == null || isActive) return;
    await startReplay(path, fast: _lastReplayFast);
  }

  /// Copies the picked `.zz` / `.pcap` file(s) into the file library and starts
  /// replaying the first imported one. Non-recording picks are skipped.
  Future<FileImportResult> importAndStartReplay(
    List<String> sourcePaths,
  ) async {
    final dir = _outputDirectory;
    bool isRecording(String p) {
      final lower = p.trim().toLowerCase();
      return lower.endsWith('.zz') || lower.endsWith('.pcap');
    }

    final candidates = sourcePaths.where(isRecording).toList(growable: false);
    final nonRecording = sourcePaths.length - candidates.length;
    if (dir == null || candidates.isEmpty) {
      return FileImportResult(
        importedCount: 0,
        skippedCount: sourcePaths.isEmpty ? 0 : sourcePaths.length,
        failedPaths: const <String>[],
      );
    }
    final result = await FileManagerService(dir).importFiles(candidates);
    if (result.importedNames.isNotEmpty) {
      await startReplay(_join(dir, result.importedNames.first));
    }
    if (nonRecording == 0) return result;
    return FileImportResult(
      importedCount: result.importedCount,
      skippedCount: result.skippedCount + nonRecording,
      failedPaths: result.failedPaths,
      importedNames: result.importedNames,
    );
  }

  /// Normal stop: flush capture, stop SLAM, save the final file, refresh viewer.
  Future<void> stopTask() => finishActiveTask();

  /// Stops the active task. When [failure] is non-null the task is marked as
  /// failed, but still tries to save whatever map has been registered so far.
  Future<void> finishActiveTask({String? failure}) async {
    if (_phase != TaskPhase.capturing) return;
    _phase = TaskPhase.stopping;
    _cancelDataTimers();
    _unsubscribeAcquisition();
    notifyListeners();

    String? error = failure;
    if (_isReplay) {
      // Stop feeding the loopback before draining the capture receiver.
      try {
        await _bridge.cancelReplay();
      } catch (_) {}
    }
    try {
      final finalStats = await _acquisition.stop();
      _stats = finalStats;
    } catch (e) {
      error ??= '采集收尾失败：${_describe(e)}';
    }

    if (_mode == CaptureOutputMode.liveMapping && _bridgeCleanupNeeded) {
      // Give the loopback ingest thread and the native reorder window a moment
      // to consume the last forwarded packets before the pipeline stops.
      await Future<void>.delayed(settleDelay);
      try {
        final result = await _bridge.stopMapping(pcdPath: _pcdPath);
        _bridgeCleanupNeeded = false;
        _telemetry = result.telemetry;
        if (result.saved) {
          final saved = result.pcdPath.isNotEmpty ? result.pcdPath : _pcdPath!;
          _outputPath = saved;
          // 快速出 PCD: skip the shared live viewer load entirely; the result
          // PCD is opened directly in PcdViewerPage by AppShell.
          if (!_fastPcd) {
            try {
              await _viewer.loadSnapshot(saved);
            } catch (_) {}
          }
        } else {
          error ??= _isReplay
              ? '回放结束，但未生成 PCD（可能没有有效点云）'
              : '建图结束，但未生成 PCD（可能未收到有效的雷达数据）';
        }
      } catch (e) {
        error ??= '停止算法失败：${_describe(e)}';
        _bridgeCleanupNeeded = false;
      }
    } else if (_mode == CaptureOutputMode.saveArchive) {
      final path = _archivePath;
      if (error == null) {
        try {
          final file = path == null ? null : File(path);
          final length = file != null && await file.exists()
              ? await file.length()
              : 0;
          if (file != null && length > 24) {
            _outputPath = path;
          } else {
            error = '录包为空或写入失败';
          }
        } catch (_) {
          error = '录包写入检查失败';
        }
      }
      // A failed archive is not a usable `.zz`; remove the partial file so the
      // file manager / PCD library never present a corrupt recording.
      if (error != null && path != null) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }

    if (_mode == CaptureOutputMode.liveMapping) {
      // Native closed the trajectory CSV during stopMapping: refresh the path
      // overlay once more and copy the sidecar next to the saved PCD so the
      // post-viewer can show the same trajectory.
      await _finalizeTrajectory();
    }

    _endedAt = _now();
    _error = error;
    if (error != null && _outputPath != null) {
      _resultNote = '失败前已保存：${_fileName(_outputPath!)}';
    } else if (error == null && _mode == CaptureOutputMode.liveMapping) {
      _resultNote = _telemetry.hasPoints
          ? '完整点云 ${_telemetry.totalPoints} 点'
          : null;
    }
    _phase = error == null ? TaskPhase.completed : TaskPhase.failed;
    _filesRevision++;
    notifyListeners();
    if (error == null) {
      _emit(
        '${_fastPcd ? 'PCD 已生成' : (_mode == CaptureOutputMode.liveMapping ? '建图完成' : '录包已保存')}：'
        '${_fileName(_outputPath ?? '')}',
      );
    } else {
      _emit('任务失败：$error');
    }
  }

  /// Clears the completed/failed result and returns to idle (keeps viewer and
  /// settings untouched until the next start).
  void clearResult() {
    if (isActive) return;
    _phase = TaskPhase.idle;
    _error = null;
    _resultNote = null;
    _endedAt = null;
    _startedAt = null;
    _baseName = null;
    _outputPath = null;
    _pcdPath = null;
    _archivePath = null;
    _isReplay = false;
    _fastPcd = false;
    _fastDrainTicks = 0;
    _fastDrainStable = 0;
    _fastDrainLastTotal = -1;
    _fastDrainLastProcessed = -1;
    _replayPath = null;
    _replayFileName = null;
    _replayStatus = ReplayStatus(speed: _replaySpeed);
    _resetPreviewState();
    _trajectoryPointCount = 0;
    notifyListeners();
  }

  // --- timers & feeder ------------------------------------------------------------------------

  Timer? _tickTimer;
  Timer? _pollTimer;
  Timer? _snapshotTimer;
  Timer? _previewTimer;
  StreamSubscription<CaptureStats>? _statsSub;
  StreamSubscription<String>? _errorSub;
  bool _polling = false;
  bool _snapshotInFlight = false;
  bool _disposed = false;

  void _startTimers() {
    if (_mode == CaptureOutputMode.liveMapping && _fastPcd) {
      // 快速出 PCD: only a lightweight 100 ms status poll — no UI tick timer,
      // no preview timer, no snapshot timer — so SLAM keeps the CPU. The
      // dedicated progress screen rebuilds from the poll notifications.
      _pollTimer = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => _pollOnce(),
      );
      return;
    }
    _tickTimer = Timer.periodic(tickInterval, (_) {
      if (!_disposed && isActive) notifyListeners();
    });
    if (_mode != CaptureOutputMode.liveMapping) return;
    _pollTimer = Timer.periodic(pollInterval, (_) => _pollOnce());
    _snapshotTimer = Timer.periodic(snapshotInterval, (_) => _snapshotOnce());
    _previewTimer = Timer.periodic(previewInterval, (_) => _previewOnce());
  }

  void _cancelDataTimers() {
    _tickTimer?.cancel();
    _pollTimer?.cancel();
    _snapshotTimer?.cancel();
    _previewTimer?.cancel();
    _tickTimer = null;
    _pollTimer = null;
    _snapshotTimer = null;
    _previewTimer = null;
  }

  void _resetPreviewState() {
    _previewStarted = false;
    _previewDisabled = false;
    _previewInFlight = false;
    _previewSession = -1;
    _previewRevision = -1;
    _previewOffset = 0;
    _previewPoints = 0;
    _lastPreviewAt = null;
    _previewErrors = 0;
    _trajectoryReading = false;
    _trajectoryFileLength = -1;
    _trajectoryFileModifiedUs = -1;
  }

  /// Smooth live feed: polls incremental native preview chunks (~10 Hz) and
  /// appends them to the shared viewer. Full PCD snapshots in [_snapshotOnce]
  /// are skipped while this stream is delivering; they remain a fallback when
  /// preview is unavailable/disabled.
  Future<void> _previewOnce() async {
    if (_previewDisabled ||
        _previewInFlight ||
        _disposed ||
        _phase != TaskPhase.capturing ||
        _mode != CaptureOutputMode.liveMapping) {
      return;
    }
    final seq = _taskSeq;
    _previewInFlight = true;
    try {
      // P2-3 — collect all preview chunks drained in THIS tick and append them
      // to the viewer in ONE call. Previously up to 4 rounds (8,192 raw points
      // each) each ran append/chunk-update/colour/plan/notify separately, so a
      // backlog tick could do 4× the bookkeeping and 4 repaint notifications
      // for the same displayed frame. Raw bytes are concatenated (only copies
      // the newly received bytes once) and the viewer appends once; emitted
      // display points/chunks/colours are identical.
      final builder = BytesBuilder(copy: false);
      var pendingCount = 0;
      var pendingTotal = 0;
      for (var round = 0; round < 4; round++) {
        final chunk = await _bridge.readPreviewChunk(
          session: _previewSession,
          revision: _previewRevision,
          offset: _previewOffset,
          // Small chunks (128 KB) keep the channel + allocations cheap; a
          // backlog is drained by up to four rounds in this same tick.
          maxPoints: 8192,
        );
        if (_disposed || seq != _taskSeq || _phase != TaskPhase.capturing) {
          return;
        }
        final reset =
            !_previewStarted ||
            chunk.session != _previewSession ||
            chunk.revision != _previewRevision;
        if (reset) {
          _previewStarted = true;
          _previewSession = chunk.session;
          _previewRevision = chunk.revision;
          _previewOffset = 0;
          _previewPoints = 0;
          builder.clear();
          pendingCount = 0;
          pendingTotal = 0;
          if (chunk.total > 0 || chunk.count > 0) {
            _viewer.beginLivePreview();
          }
        }
        if (chunk.count > 0 && chunk.bytes.length >= chunk.count * 16) {
          builder.add(Uint8List.sublistView(chunk.bytes, 0, chunk.count * 16));
          pendingCount += chunk.count;
          pendingTotal = chunk.total;
          _previewOffset = chunk.begin + chunk.count;
          _previewPoints = _previewOffset;
          _previewErrors = 0;
        }
        if (chunk.count == 0) break;
        if (chunk.begin + chunk.count >= chunk.total) break;
      }
      if (pendingCount > 0) {
        _viewer.appendLivePreviewPoints(
          builder.takeBytes(),
          totalPoints: pendingTotal,
        );
        _lastPreviewAt = _now();
        _lastSnapshotAt = _lastPreviewAt;
        _lastSnapshotPoints = _viewer.displayPointCount;
        notifyListeners();
      }
      await _readTrajectory(seq);
    } catch (_) {
      _previewErrors++;
      if (_previewErrors >= 3) _previewDisabled = true;
    } finally {
      _previewInFlight = false;
    }
  }

  /// Reads the native trajectory CSV (tracked poses) and updates the viewer
  /// path overlay. Called on every preview tick and once more at stop.
  Future<void> _readTrajectory(int seq, {bool force = false}) async {
    if (_trajectoryReading || _disposed || seq != _taskSeq) return;
    if (!force && _phase != TaskPhase.capturing) return;
    final path = _cacheTrajectoryPath;
    if (path == null || path.isEmpty) return;
    _trajectoryReading = true;
    try {
      // P2-3: if the CSV has not grown/changed since the last successful read,
      // skip both I/O and parsing. A pending live colour cadence timer/settle
      // still converges colours; no new pose exists to apply. `force` (stop /
      // finalize) always reads.
      int stampLength = _trajectoryFileLength;
      int stampModified = _trajectoryFileModifiedUs;
      try {
        final stat = await File(path).stat();
        stampLength = stat.size;
        stampModified = stat.modified.microsecondsSinceEpoch;
      } catch (_) {
        stampLength = -1;
        stampModified = -1;
      }
      if (!force &&
          stampLength >= 0 &&
          stampLength == _trajectoryFileLength &&
          stampModified == _trajectoryFileModifiedUs) {
        return;
      }
      // 0.25: full pose rows (position + optional qx..qw + optional gravity).
      // Old CSVs still parse — rows without attitude/gravity simply fall back
      // to the legacy position-only follow.
      final poses = await TrajectoryCsv.readPosesFile(path);
      if (_disposed || seq != _taskSeq) return;
      _trajectoryFileLength = stampLength;
      _trajectoryFileModifiedUs = stampModified;
      final points = <vm.Vector3>[for (final pose in poses) pose.position];
      if (poses.isNotEmpty) {
        final last = poses.last;
        if (last.hasDevicePose) {
          // P2-3: 15-col full pose — go straight to the pose camera. Calling
          // updateLivePose first while first-person is not yet active used to
          // run a legacy orbit follow refresh, then updateDevicePose activated
          // the pose camera and refreshed again (double work on the first
          // pose). Legacy 12-col rows without attitude/gravity still use
          // updateLivePose only.
          _viewer.updateDevicePose(
            ViewerDevicePose(
              position: last.position,
              orientation: last.orientation,
              gravityWorld: last.gravityWorld,
              timestamp: last.time,
            ),
          );
        } else {
          _viewer.updateLivePose(last.position);
        }
      }
      if (poses.length != _trajectoryPointCount) {
        _trajectoryPointCount = poses.length;
        if (poses.length >= 2) {
          _viewer.setTrajectory(points);
          notifyListeners();
        }
      }
    } finally {
      _trajectoryReading = false;
    }
  }

  Future<void> _finalizeTrajectory() async {
    await _readTrajectory(_taskSeq, force: true);
    final cachePath = _cacheTrajectoryPath;
    final startedAt = _startedAt;
    final dir = _outputDirectory;
    if (cachePath == null || startedAt == null || dir == null) return;
    try {
      final source = File(cachePath);
      if (!await source.exists()) return;
      if (await source.length() <= 0) return;
      await source.copy(_join(dir, trajectoryCacheFileName(startedAt)));
    } catch (_) {
      // Trajectory sidecar is best-effort; the map itself is already saved.
    }
  }

  void _subscribeAcquisition() {
    _unsubscribeAcquisition();
    _statsSub = _acquisition.statsStream.listen(_onStats);
    _errorSub = _acquisition.errorStream.listen(_onAcquisitionError);
  }

  void _unsubscribeAcquisition() {
    _statsSub?.cancel();
    _errorSub?.cancel();
    _statsSub = null;
    _errorSub = null;
  }

  void _onStats(CaptureStats stats) {
    if (_disposed || !isActive) return;
    _stats = stats;
    final now = _now();
    _speedSamples.addLast(_SpeedSample(now, stats.totalBytes));
    while (_speedSamples.length > 1 &&
        now.difference(_speedSamples.first.at) > speedWindow) {
      _speedSamples.removeFirst();
    }
    notifyListeners();
  }

  void _onAcquisitionError(String message) {
    if (_disposed) return;
    final failure = message.startsWith('采集中断') ? message : '采集中断：$message';
    if (_phase == TaskPhase.capturing) {
      unawaited(finishActiveTask(failure: failure));
    } else {
      _pendingAcquisitionError = message;
    }
  }

  Future<void> _pollOnce() async {
    if (_polling ||
        _disposed ||
        _phase != TaskPhase.capturing ||
        _mode != CaptureOutputMode.liveMapping) {
      return;
    }
    _polling = true;
    try {
      final status = await _bridge.status();
      if (!_disposed && _phase == TaskPhase.capturing) {
        _telemetry = status.telemetry;
        if (!_fastPcd) {
          await _readTrajectory(_taskSeq);
          if (_disposed || _phase != TaskPhase.capturing) return;
        }
        if (_isReplay) {
          _replayStatus = status.replay;
          notifyListeners();
          if (status.replay.hasError) {
            unawaited(finishActiveTask(failure: '回放失败：${status.replay.error}'));
            return;
          }
          if (status.replay.finished) {
            if (_fastPcd) {
              // v0.29-fix: drain the pipeline tail before stopping SLAM.
              // `finished` = the PCAP sender finished *sending*; captured
              // packets may still sit in the reorder heap / loopback / native
              // ingest. Wait until native telemetry (registered points /
              // processed frames) stops changing for at least 2 consecutive
              // polls and at least 3 polls total (≈300 ms), or a 5 s cap.
              // Only then stop; this avoids truncated/mis-timed tail points.
              _fastDrainTicks++;
              final total = status.telemetry.totalPoints;
              final processed = status.telemetry.processed;
              if (total == _fastDrainLastTotal &&
                  processed == _fastDrainLastProcessed) {
                _fastDrainStable++;
              } else {
                _fastDrainStable = 0;
                _fastDrainLastTotal = total;
                _fastDrainLastProcessed = processed;
              }
              if (_fastDrainTicks >= 3 && _fastDrainStable >= 2) {
                unawaited(finishActiveTask());
              } else if (_fastDrainTicks >= 50) {
                // 100 ms poll × 50 = 5 s cap: never hang on a stuck tail.
                unawaited(finishActiveTask());
              }
              return;
            }
            // End of recording → normal stop/save flow (saves the final PCD).
            unawaited(finishActiveTask());
            return;
          }
        } else {
          notifyListeners();
        }
      }
    } catch (_) {
      // Poll failures are transient; the next tick retries. The task only fails
      // when the acquisition layer reports a fatal error.
    } finally {
      _polling = false;
    }
  }

  /// Silent live preview: native registered cloud → PCD cache snapshot → the
  /// SAME PointCloudViewer used by the map library. Failures are swallowed and
  /// retried on the next cadence tick; the previous frame stays visible.
  Future<void> _snapshotOnce() async {
    if (_snapshotInFlight ||
        _disposed ||
        _phase != TaskPhase.capturing ||
        _mode != CaptureOutputMode.liveMapping) {
      return;
    }
    final path = _cacheSnapshotPath;
    if (path == null) return;
    // Smooth preview streaming is delivering new points: skip the heavy full
    // PCD snapshot write/parse. If preview stops delivering (fallback / error),
    // snapshots resume on the next tick.
    final lastPreview = _lastPreviewAt;
    if (_previewPoints > 0 &&
        lastPreview != null &&
        _now().difference(lastPreview) < const Duration(seconds: 2)) {
      return;
    }
    // Start trying as soon as either the telemetry poll or the capture stats
    // show that data is flowing; a too-early snapshot simply fails silently
    // and the next tick retries.
    if (_telemetry.totalPoints <= 0 &&
        !_viewer.hasData &&
        _stats.totalPackets == 0) {
      return;
    }
    _snapshotInFlight = true;
    try {
      await _bridge.snapshotPcd(path);
      if (_disposed || _phase != TaskPhase.capturing) return;
      final loaded = await _viewer.loadSnapshot(path);
      if (loaded) {
        _lastSnapshotAt = _now();
        _lastSnapshotPoints = _viewer.displayPointCount;
        notifyListeners();
      }
    } catch (_) {
      // Kept silent on purpose: next tick retries, old cloud remains visible.
    } finally {
      _snapshotInFlight = false;
    }
  }

  // --- helpers -------------------------------------------------------------------------------

  void _emit(String message) {
    _debugMessages.add(message);
    if (!_messages.isClosed) _messages.add(message);
  }

  String _describe(Object error) {
    if (error is MappingBridgeException) return error.message;
    if (error is StateError) return error.message;
    if (error is FileSystemException) {
      final message = error.message.trim();
      return message.isNotEmpty ? message : '文件操作失败';
    }
    final text = error.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  static String _join(String dir, String name) {
    if (name.isEmpty) return dir;
    if (dir.endsWith('/') || dir.endsWith('\\')) return '$dir$name';
    return '$dir/$name';
  }

  static String _fileName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index < 0 ? normalized : normalized.substring(index + 1);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelDataTimers();
    _unsubscribeAcquisition();
    if (_bridgeCleanupNeeded) {
      _bridgeCleanupNeeded = false;
      if (_isReplay) {
        unawaited(_bridge.cancelReplay().then<void>((_) {}, onError: (_) {}));
      }
      unawaited(
        _bridge.stopMapping(pcdPath: null).then<void>((_) {}, onError: (_) {}),
      );
    }
    unawaited(_acquisition.dispose());
    _messages.close();
    if (_ownsViewer) _viewer.dispose();
    super.dispose();
  }
}

class _SpeedSample {
  const _SpeedSample(this.at, this.totalBytes);

  final DateTime at;
  final int totalBytes;
}
