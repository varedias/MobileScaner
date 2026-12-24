import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../acquisition/capture_acquisition.dart';
import '../core/task_naming.dart';
import '../engine/engine_models.dart';
import '../engine/mapping_bridge.dart';
import '../files/file_manager_service.dart';
import '../viewer/pcd_file_parser.dart';
import '../viewer/point_cloud_viewer.dart';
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
    this.settleDelay = const Duration(milliseconds: 250),
    this.speedWindow = const Duration(seconds: 4),
    this.replaySpeed = 0.5,
  }) : _bridge = bridge,
       _acquisition = acquisition,
       _now = now ?? DateTime.now,
       _ownsViewer = viewer == null,
       _viewer = viewer ?? PointCloudViewerController(parser: PcdFileParser());

  final MappingBridge _bridge;
  final CaptureAcquisition _acquisition;
  final DateTime Function() _now;

  /// Cadence knobs (centralised for tests / tuning).
  final Duration snapshotInterval;
  final Duration pollInterval;
  final Duration tickInterval;

  /// Time given to the loopback receiver + native reorder window to drain after
  /// the UDP receiver has been stopped and before the native pipeline is stopped.
  final Duration settleDelay;
  final Duration speedWindow;

  /// Playback speed for the import-test replay (0.5× = half real-time; keeps
  /// the emulated / slower test devices comfortably inside SLAM's budget).
  final double replaySpeed;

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
  String _version = '0.17.0';
  int _build = 25;

  // --- import-test replay state -------------------------------------------------------------
  String? _lastReplayPath;
  String? _pendingReplayPath;
  String? _replayPath;
  String? _replayFileName;
  bool _isReplay = false;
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
      if (_isReplay) return '回放建图中';
      return _mode == CaptureOutputMode.liveMapping ? '实时建图中' : '录包中';
    }
    if (_phase == TaskPhase.completed) {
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
    _isReplay = replay;
    _replayPath = replayPath;
    _replayFileName = replay ? _fileName(replayPath) : null;
    _replayStatus = ReplayStatus.idle;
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
    _viewer.clear();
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
          await _bridge.startReplay(path: replayPath, speed: replaySpeed);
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
        replay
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
      _phase = TaskPhase.failed;
      _error = '启动失败：${_describe(error)}';
      _endedAt = _now();
      notifyListeners();
      _emit(_error!);
    }
  }

  /// Starts a live-mapping task fed by an imported classic PCAP recording.
  ///
  /// The recording is replayed into the radar loopback at [replaySpeed]; the
  /// task then runs exactly like a live one (real-time viewer, stop & save PCD,
  /// auto-stop at end of recording). Returns false when it cannot start.
  Future<bool> startReplay(String pcapPath) async {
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
    await startTask();
    return true;
  }

  /// Retries the last replay (used by the failure result's retry button).
  Future<void> retryReplay() async {
    final path = _lastReplayPath;
    if (path == null || isActive) return;
    await startReplay(path);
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
          try {
            await _viewer.loadSnapshot(saved);
          } catch (_) {}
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
        '${_mode == CaptureOutputMode.liveMapping ? '建图完成' : '录包已保存'}：'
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
    _replayPath = null;
    _replayFileName = null;
    _replayStatus = ReplayStatus.idle;
    notifyListeners();
  }

  // --- timers & feeder ------------------------------------------------------------------------

  Timer? _tickTimer;
  Timer? _pollTimer;
  Timer? _snapshotTimer;
  StreamSubscription<CaptureStats>? _statsSub;
  StreamSubscription<String>? _errorSub;
  bool _polling = false;
  bool _snapshotInFlight = false;
  bool _disposed = false;

  void _startTimers() {
    _tickTimer = Timer.periodic(tickInterval, (_) {
      if (!_disposed && isActive) notifyListeners();
    });
    if (_mode != CaptureOutputMode.liveMapping) return;
    _pollTimer = Timer.periodic(pollInterval, (_) => _pollOnce());
    _snapshotTimer = Timer.periodic(snapshotInterval, (_) => _snapshotOnce());
  }

  void _cancelDataTimers() {
    _tickTimer?.cancel();
    _pollTimer?.cancel();
    _snapshotTimer?.cancel();
    _tickTimer = null;
    _pollTimer = null;
    _snapshotTimer = null;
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
        if (_isReplay) {
          _replayStatus = status.replay;
          notifyListeners();
          if (status.replay.hasError) {
            unawaited(finishActiveTask(failure: '回放失败：${status.replay.error}'));
            return;
          }
          if (status.replay.finished) {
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
