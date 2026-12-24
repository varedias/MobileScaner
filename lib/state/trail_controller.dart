import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/bootstrap.dart';
import '../models/discover.dart';
import '../models/engine.dart';
import '../models/prefs.dart';
import '../models/project.dart';
import '../models/quality.dart';
import '../models/segment.dart';
import '../models/status.dart';
import '../models/visual_settings.dart';
import '../services/point_trail_bridge.dart';
import '../util/formatters.dart';
import '../util/validators.dart';

/// Application state for PointTrail's map-first UI.
///
/// Owns the single [PointTrailBridge], polls `status` while the app is in the
/// foreground, runs one-shot actions, and surfaces their failures through
/// [lastActionError] plus the [messages] stream (SnackBars). All methods are
/// safe to call from the UI: expected bridge failures are caught and turned
/// into Chinese messages, never unhandled exceptions.
///
/// Public surface (see README for the full table):
/// * lifecycle — [bootstrap], [startPolling], [stopPolling], [refreshStatus]
/// * session — [selectEngine], [startDemo], [pickPcap], [importPcapPath],
///   [stop], [startLive]
/// * display — [setVisual], [resetVisual], [setReplayRate], [setPreviewPaused],
///   [fit], [focusMainCloud], [resetCamera]
/// * export — [exportPcd], [savePcd]
/// * projects — [loadProjects], [newProject], [selectProject], [openSegment],
///   [rerunSegment], [exportSegment]
/// * quality — [loadQuality], [exportQuality]
/// * misc — [discover], [loadNotices]
class TrailController extends ChangeNotifier {
  TrailController(
    this._bridge, {
    this.pollInterval = const Duration(milliseconds: 350),
  }) {
    _mapTapSub = _bridge.onMapTap.listen((_) {
      if (!_disposed) _mapTaps.add(null);
    });
    _newMapSub = _bridge.onNewMap.listen((_) {
      if (_disposed) return;
      _newMaps.add(null);
      unawaited(refreshStatus());
    });
  }

  final PointTrailBridge _bridge;

  /// Status poll interval (≈350 ms per the contract).
  final Duration pollInterval;

  Timer? _pollTimer;
  StreamSubscription<void>? _mapTapSub;
  StreamSubscription<void>? _newMapSub;
  final StreamController<void> _mapTaps = StreamController<void>.broadcast();
  final StreamController<void> _newMaps = StreamController<void>.broadcast();
  final StreamController<String> _messages =
      StreamController<String>.broadcast();

  bool _disposed = false;
  bool _polling = false;

  /// Number of one-shot actions currently in flight (picker, export, …).
  int _pendingActions = 0;
  int _selectionEpoch = 0;
  int _prefsEpoch = 0;
  int _qualityRequestId = 0;

  // ---------------------------------------------------------------------------
  // Core state
  // ---------------------------------------------------------------------------

  TrailStatus? _status;
  List<EngineInfo> _engines = const <EngineInfo>[];
  String? _engineId;
  VisualSettings? _visual;
  Prefs _prefs = const Prefs();
  AppInfo _app = const AppInfo();
  String _cacheDir = '';
  bool _bootstrapped = false;
  bool _bootstrapping = false;
  String? _bootstrapError;
  String? _lastActionError;
  String? _pollError;

  /// Latest status snapshot; `null` until the first successful poll.
  TrailStatus? get status => _status;

  /// Engines advertised by `bootstrap.engines`.
  List<EngineInfo> get engines => _engines;

  /// Id of the selected engine (from bootstrap, `selectEngine` or `status`).
  String? get engineId => _engineId;

  /// The selected engine model, when advertised by the native side.
  EngineInfo? get selectedEngine {
    final id = _engineId;
    if (id == null || id.isEmpty) return null;
    for (final engine in _engines) {
      if (engine.id == id) return engine;
    }
    return null;
  }

  /// Display name of the selected engine.
  String get engineName {
    final engine = selectedEngine;
    if (engine != null) return engine.name;
    final fromStatus = _status?.engineName.trim() ?? '';
    if (fromStatus.isNotEmpty) return fromStatus;
    return 'SLAM 引擎';
  }

  /// Metric label for matches (from `status.matchLabel`, then the engine).
  String get matchLabel {
    final fromStatus = _status?.matchLabel.trim() ?? '';
    if (fromStatus.isNotEmpty) return fromStatus;
    return selectedEngine?.matchLabel ?? '有效匹配';
  }

  /// Current visual settings (contract defaults before bootstrap).
  VisualSettings get visual => _visual ?? VisualSettings.defaults;

  /// Preferences (replay rate, last radar IP, Wi‑Fi/Ethernet).
  Prefs get prefs => _prefs;

  /// App metadata from `bootstrap.app`.
  AppInfo get app => _app;

  /// App-private cache directory from `bootstrap.cacheDir` ('' when unknown).
  /// Used for the embedded PCD viewer's live snapshot file.
  String get cacheDir => _cacheDir;

  /// Whether `bootstrap` has completed successfully at least once.
  bool get bootstrapped => _bootstrapped;

  /// Whether `bootstrap` is currently running.
  bool get bootstrapping => _bootstrapping;

  /// Chinese error from the last failed bootstrap, else `null`.
  String? get bootstrapError => _bootstrapError;

  /// Chinese error from the last failed one-shot action (read or write).
  String? get lastActionError => _lastActionError;

  /// Chinese error from the last failed status poll, cleared on success.
  String? get connectionError => _pollError;

  /// True while the native side reports `busy` or a one-shot action is in
  /// flight. Mutating controls should be disabled in this state.
  bool get isBusy => _pendingActions > 0 || (_status?.busy ?? false);

  /// True while the native side reports an active session.
  bool get isActive => _status?.active ?? false;

  /// True when the app can render live state (bootstrap done + status loaded).
  bool get isReady => _bootstrapped && _status != null;

  /// Current replay rate (0.10–10.00) from preferences.
  double get replayRate => _prefs.replayRate;

  /// Current selected capture project id (best known value).
  String? get selectedProjectId =>
      _selectedProjectId ?? _status?.selectedProjectId;

  /// Display name of the selected capture project.
  String get selectedProjectName {
    final id = selectedProjectId;
    if (id != null) {
      for (final project in _projects) {
        if (project.id == id) return project.name;
      }
    }
    final fromStatus = _status?.selectedProjectName ?? '';
    return fromStatus;
  }

  // ---------------------------------------------------------------------------
  // Streams
  // ---------------------------------------------------------------------------

  /// Emits when the native map is tapped on an empty area (close the panel).
  Stream<void> get mapTaps => _mapTaps.stream;

  /// Emits when the native side starts a new replay/demo/archive (reset UI).
  Stream<void> get newMaps => _newMaps.stream;

  /// User-facing SnackBar messages (errors + confirmations).
  Stream<String> get messages => _messages.stream;

  // ---------------------------------------------------------------------------
  // Projects state
  // ---------------------------------------------------------------------------

  List<ProjectInfo> _projects = const <ProjectInfo>[];
  bool _projectsLoading = false;
  String? _projectsError;
  String? _selectedProjectId;

  /// Projects from the last successful `projects` call (newest first).
  List<ProjectInfo> get projects => _projects;

  /// Whether `loadProjects` is in flight.
  bool get projectsLoading => _projectsLoading;

  /// Chinese error from the last failed `loadProjects`, else `null`.
  String? get projectsError => _projectsError;

  // ---------------------------------------------------------------------------
  // Quality state
  // ---------------------------------------------------------------------------

  List<QualityEvent> _qualityEvents = const <QualityEvent>[];
  SegmentInfo? _qualityTarget;
  bool _qualityLoading = false;
  String? _qualityError;

  /// Events from the last successful `loadQuality` (newest first).
  List<QualityEvent> get qualityEvents => _qualityEvents;

  /// Segment the loaded quality events belong to.
  SegmentInfo? get qualityTarget => _qualityTarget;

  /// Whether `loadQuality` is in flight.
  bool get qualityLoading => _qualityLoading;

  /// Chinese error from the last failed `loadQuality`, else `null`.
  String? get qualityError => _qualityError;

  // ---------------------------------------------------------------------------
  // Notices state
  // ---------------------------------------------------------------------------

  String _noticesText = '';
  bool _noticesLoading = false;
  String? _noticesError;

  /// Open-source notices text from the bridge.
  String get noticesText => _noticesText;

  /// Whether `loadNotices` is in flight.
  bool get noticesLoading => _noticesLoading;

  /// Chinese error from the last failed `loadNotices`, else `null`.
  String? get noticesError => _noticesError;

  // ---------------------------------------------------------------------------
  // Discover / automation state
  // ---------------------------------------------------------------------------

  DiscoverResult? _discoverResult;
  String? _discoverError;
  bool _discovering = false;
  Future<void>? _autoRun;
  bool _autoStarted = false;

  /// Visual map reported by `bootstrap` (may be defaults if the native
  /// platform view did not exist yet at bootstrap time).
  VisualSettings? _bootVisual;

  /// Number of `setVisual` / `resetVisual` calls currently in flight.
  int _visualEdits = 0;

  /// Bumped whenever a local visual edit completes, so an older
  /// [refreshVisual] reply cannot overwrite a newer local edit.
  int _visualEpoch = 0;

  Timer? _visualSyncTimer;
  int _visualSyncAttempts = 0;

  /// Latest LAN discovery result (peers + phone IPv4).
  DiscoverResult? get discoverResult => _discoverResult;

  /// Chinese error from the last failed `discover`, else `null`.
  String? get discoverError => _discoverError;

  /// Whether `discover` is in flight.
  bool get discovering => _discovering;

  /// Future of the optional bootstrap automation (`autoPcap` etc.), if any.
  Future<void>? get autoRun => _autoRun;

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  void _emit(String message) {
    if (_disposed || message.trim().isEmpty) return;
    if (!_messages.isClosed) _messages.add(message);
  }

  bool _reject(String message, {bool notify = true}) {
    _lastActionError = message;
    if (notify) _emit(message);
    if (!_disposed) notifyListeners();
    return false;
  }

  String _engineNameFor(String id) {
    for (final engine in _engines) {
      if (engine.id == id) return engine.name;
    }
    return id;
  }

  /// Runs a one-shot bridge action with busy tracking, error capture and an
  /// optional status refresh. Returns `null` on failure (and emits a message
  /// unless `notifyError` is false); otherwise returns the action's result.
  Future<T?> _perform<T>(
    Future<T> Function() action, {
    String? successMessage,
    String? Function(T result)? successMessageFor,
    bool Function(T result)? isCancelled,
    bool notifyError = true,
    bool refresh = true,
  }) async {
    if (_disposed) return null;
    _pendingActions++;
    _lastActionError = null;
    notifyListeners();
    try {
      final result = await action();
      if (_disposed) return null;
      final cancelled = isCancelled?.call(result) ?? false;
      if (!cancelled) {
        final message = successMessageFor?.call(result) ?? successMessage;
        if (message != null && message.isNotEmpty) _emit(message);
      }
      return result;
    } on BridgeException catch (error) {
      if (_disposed) return null;
      _lastActionError = error.message;
      if (notifyError) _emit(error.message);
      return null;
    } catch (_) {
      if (_disposed) return null;
      const message = '操作失败，请稍后重试';
      _lastActionError = message;
      if (notifyError) _emit(message);
      return null;
    } finally {
      _pendingActions = math.max(0, _pendingActions - 1);
      if (!_disposed) {
        notifyListeners();
        if (refresh) unawaited(refreshStatus());
      }
    }
  }

  /// Guard for starting a new session (import / demo / live capture).
  String? _guardStart(String activeMessage) {
    final current = _status;
    if (current == null) return null;
    if (current.active) return activeMessage;
    if (current.importProgress != null) return '正在导入录包，请稍候';
    if (isBusy) return '当前正在处理，请稍候';
    return null;
  }

  // ---------------------------------------------------------------------------
  // Bootstrap & polling
  // ---------------------------------------------------------------------------

  /// Loads bootstrap data, starts status polling and runs the optional
  /// `autoPcap` automation (emulator acceptance runs). Safe to retry after a
  /// failure.
  Future<void> bootstrap() async {
    if (_disposed || _bootstrapping) return;
    _bootstrapping = true;
    _bootstrapError = null;
    _autoStarted = false;
    _autoRun = null;
    notifyListeners();
    try {
      final data = await _bridge.bootstrap();
      if (_disposed) return;
      _engines = data.engines;
      _engineId = data.engineId.isNotEmpty
          ? data.engineId
          : (data.engines.isNotEmpty ? data.engines.first.id : null);
      _visual = data.visual;
      _bootVisual = data.visual;
      _prefs = data.prefs;
      _app = data.app;
      _cacheDir = data.cacheDir;
      _bootstrapped = true;
      _bootstrapError = null;
      _selectionEpoch++;
      _prefsEpoch++;
      _bootstrapping = false;
      notifyListeners();
      startPolling();
      // `bootstrap` is issued from initState, before the AndroidView exists on
      // the native side. If the native bridge reports defaults until its
      // CloudView is attached, re-read the real visual map shortly after.
      _scheduleVisualSync();
      if (data.hasAutoRun && !_autoStarted) {
        _autoStarted = true;
        final run = _runAuto(data);
        _autoRun = run;
        unawaited(run);
      }
    } on BridgeException catch (error) {
      _bootstrapError = error.message;
      _bootstrapped = false;
    } catch (_) {
      _bootstrapError = '启动失败，请稍后重试';
      _bootstrapped = false;
    } finally {
      _bootstrapping = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Automation hook: optional `autoEngine` / `autoRate`, then replay the
  /// `autoPcap` path through the normal import flow (errors → SnackBar).
  Future<void> _runAuto(BootstrapData data) async {
    final requestedEngine = data.autoEngine;
    if (!_disposed &&
        requestedEngine != null &&
        requestedEngine.isNotEmpty &&
        requestedEngine != _engineId) {
      await selectEngine(requestedEngine, silent: true);
    }
    final requestedRate = data.autoRate;
    if (!_disposed && requestedRate != null) {
      await setReplayRate(requestedRate, silent: true);
    }
    final pcap = data.autoPcap;
    if (!_disposed && pcap != null && pcap.isNotEmpty) {
      await importPcapPath(pcap);
    }
  }

  /// Starts (or restarts) the ~350 ms status poll timer and polls immediately.
  /// The host page calls this on `AppLifecycleState.resumed`.
  void startPolling() {
    if (_disposed || !_bootstrapped) return;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) {
      unawaited(refreshStatus());
    });
    unawaited(refreshStatus());
  }

  /// Stops the status poll timer (app paused / inactive / hidden).
  void stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Fetches one status snapshot. Overlapping polls are skipped; unchanged
  /// snapshots do not notify listeners. Poll failures never throw: they are
  /// recorded in [connectionError] and shown as a banner.
  Future<void> refreshStatus() async {
    if (_disposed || _polling) return;
    _polling = true;
    final selectionEpoch = _selectionEpoch;
    final prefsEpoch = _prefsEpoch;
    try {
      final next = await _bridge.status();
      if (_disposed) return;
      final previous = _status;
      final previousPrefs = _prefs;
      _status = next;
      _pollError = null;
      if (selectionEpoch == _selectionEpoch && next.engineId.isNotEmpty) {
        _engineId = next.engineId;
      }
      if (prefsEpoch == _prefsEpoch) {
        _prefs = next.prefs;
      }
      final changed =
          previous == null ||
          previous.fingerprint != next.fingerprint ||
          previousPrefs != _prefs;
      if (changed) notifyListeners();
    } on BridgeException catch (error) {
      if (_disposed) return;
      if (_pollError != error.message) {
        _pollError = error.message;
        notifyListeners();
      }
    } catch (_) {
      if (_disposed) return;
      const message = '状态刷新失败，请检查原生服务';
      if (_pollError != message) {
        _pollError = message;
        notifyListeners();
      }
    } finally {
      _polling = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Session actions
  // ---------------------------------------------------------------------------

  /// Switches the SLAM engine (idle only). While active this emits
  /// "请先停止当前会话再切换引擎". [silent] suppresses SnackBars (auto-run).
  Future<bool> selectEngine(String id, {bool silent = false}) async {
    if (_disposed) return false;
    final current = _status;
    if (current?.active ?? false) {
      return _reject('请先停止当前会话再切换引擎', notify: !silent);
    }
    if (isBusy) return _reject('当前正在处理，请稍候再切换引擎', notify: !silent);
    final result = await _perform<String>(
      () async {
        final engineId = await _bridge.selectEngine(id);
        return engineId.isEmpty ? id : engineId;
      },
      notifyError: !silent,
      refresh: false,
      successMessageFor: silent
          ? null
          : (engineId) => '已切换引擎：${_engineNameFor(engineId)}',
    );
    if (result == null) return false;
    _engineId = result;
    _selectionEpoch++;
    if (!_disposed) {
      notifyListeners();
      unawaited(refreshStatus());
    }
    return true;
  }

  /// Starts the synthetic room demo.
  Future<bool> startDemo() async {
    if (_disposed) return false;
    final guard = _guardStart('请先停止当前会话再开始合成演示');
    if (guard != null) return _reject(guard);
    final result = await _perform<bool>(() async {
      await _bridge.startDemo();
      return true;
    }, successMessage: '已开始合成演示');
    return result == true;
  }

  /// Opens the system PCAP picker then imports the chosen file.
  /// Cancelling the picker is not an error.
  Future<bool> pickPcap() async {
    if (_disposed) return false;
    final guard = _guardStart('请先停止当前会话再导入录包');
    if (guard != null) return _reject(guard);
    final result = await _perform<ActionOutcome>(
      _bridge.pickPcap,
      isCancelled: (outcome) => outcome == ActionOutcome.cancelled,
    );
    return result == ActionOutcome.completed;
  }

  /// Imports a PCAP by absolute [path] (automation / direct import).
  Future<bool> importPcapPath(String path, {String? name}) async {
    if (_disposed) return false;
    final trimmed = path.trim();
    if (trimmed.isEmpty) return _reject('录包路径不能为空');
    final guard = _guardStart('请先停止当前会话再导入录包');
    if (guard != null) return _reject(guard);
    final cleanName = name?.trim();
    final result = await _perform<ActionOutcome>(
      () => _bridge.importPcapPath(
        trimmed,
        name: cleanName == null || cleanName.isEmpty ? null : cleanName,
      ),
      isCancelled: (outcome) => outcome == ActionOutcome.cancelled,
    );
    return result == ActionOutcome.completed;
  }

  /// Stops the current session / live capture. No-op (returns false) when
  /// nothing is active.
  Future<bool> stop() async {
    if (_disposed) return false;
    if (!(_status?.active ?? false)) return false;
    final result = await _perform<bool>(
      () async {
        await _bridge.stop();
        return true;
      },
      successMessage: '已停止，点云可继续查看或导出',
      refresh: false,
    );
    if (result != true) return false;
    unawaited(refreshStatus());
    return true;
  }

  /// Validates and starts live Mid-360 capture. Connection errors surface via
  /// later `status.error` and the HUD error banner.
  Future<bool> startLive({
    required bool wifi,
    String host = '',
    required String lidar,
  }) async {
    if (_disposed) return false;
    final guard = _guardStart('请先停止当前会话再连接雷达');
    if (guard != null) return _reject(guard);
    final hostError = validateOptionalHostIp(host);
    if (hostError != null) return _reject(hostError);
    final lidarError = validateLidarIp(lidar);
    if (lidarError != null) return _reject(lidarError);
    final result = await _perform<bool>(() async {
      await _bridge.startLive(
        wifi: wifi,
        host: host.trim(),
        lidar: lidar.trim(),
      );
      return true;
    }, successMessage: '正在连接 Mid-360…');
    return result == true;
  }

  // ---------------------------------------------------------------------------
  // Display / camera actions
  // ---------------------------------------------------------------------------

  /// Sends the full visual map; the returned validated map becomes the new
  /// [visual]. On failure the previous visual is kept and a message is emitted.
  Future<bool> setVisual(VisualSettings next) async {
    if (_disposed) return false;
    _visualEdits++;
    try {
      final result = await _perform<VisualSettings>(
        () => _bridge.setVisual(next),
        refresh: false,
      );
      if (result == null) return false;
      _visual = result;
      _visualEpoch++;
      if (!_disposed) notifyListeners();
      return true;
    } finally {
      _visualEdits = math.max(0, _visualEdits - 1);
    }
  }

  /// Restores the native default visual settings.
  Future<bool> resetVisual() async {
    if (_disposed) return false;
    _visualEdits++;
    try {
      final result = await _perform<VisualSettings>(
        () => _bridge.resetVisual(),
        successMessage: '已恢复默认显示设置',
        refresh: false,
      );
      if (result == null) return false;
      _visual = result;
      _visualEpoch++;
      if (!_disposed) notifyListeners();
      return true;
    } finally {
      _visualEdits = math.max(0, _visualEdits - 1);
    }
  }

  /// Re-reads the native visual map (`visual`) and adopts it when it differs
  /// from [visual].
  ///
  /// Used to self-heal the bootstrap race where `bootstrap` runs before the
  /// Android platform view exists and may therefore report defaults while the
  /// native side has persisted or restored different settings (flat colour,
  /// palette, background, …). Returns `true` when the native map was read;
  /// skipped while a local `setVisual` / `resetVisual` is in flight. This is a
  /// background read: errors are swallowed and never produce SnackBars.
  Future<bool> refreshVisual() async {
    if (_disposed || _visualEdits > 0) return false;
    final epoch = _visualEpoch;
    try {
      final next = await _bridge.visual();
      if (_disposed || _visualEdits > 0 || epoch != _visualEpoch) return false;
      if (next != _visual) {
        _visual = next;
        notifyListeners();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Schedules a few short retries of [refreshVisual] after bootstrap. Stops
  /// as soon as the native map differs from what bootstrap reported.
  void _scheduleVisualSync() {
    _visualSyncTimer?.cancel();
    _visualSyncAttempts = 0;
    _queueVisualSync();
  }

  void _queueVisualSync() {
    if (_disposed) return;
    _visualSyncTimer = Timer(const Duration(milliseconds: 280), () async {
      await refreshVisual();
      if (_disposed) return;
      _visualSyncAttempts++;
      // If the reply still equals the bootstrap map, the platform view may
      // not have been attached yet — try again (up to 3 attempts total).
      if (_visualSyncAttempts < 3 && _visual == _bootVisual) {
        _queueVisualSync();
      }
    });
  }

  /// Sets the PCAP replay rate; clamps to 0.10–10.00 and persists natively.
  /// [silent] suppresses error SnackBars (auto-run).
  Future<bool> setReplayRate(double rate, {bool silent = false}) async {
    if (_disposed) return false;
    final safe = Prefs.clampRate(rate);
    final result = await _perform<double>(
      () => _bridge.setReplayRate(safe),
      notifyError: !silent,
      refresh: false,
    );
    if (result == null) return false;
    final applied = Prefs.clampRate(result);
    _prefs = _prefs.copyWith(replayRate: applied);
    _prefsEpoch++;
    if (!_disposed) {
      notifyListeners();
      unawaited(refreshStatus());
    }
    return true;
  }

  /// Pauses or resumes preview rendering without stopping processing.
  Future<bool> setPreviewPaused(bool paused) async {
    if (_disposed) return false;
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<bool>(() => _bridge.setPreviewPaused(paused));
    return result ?? false;
  }

  /// Fits the camera to the visible cloud.
  Future<bool> fit() async {
    if (_disposed) return false;
    if (!(_status?.hasPoints ?? false)) return _reject('暂无可适配的点云');
    final result = await _perform<bool>(() async {
      await _bridge.fit();
      return true;
    });
    return result == true;
  }

  /// Focuses the densest/main cloud region (long-press on 适配).
  Future<bool> focusMainCloud() async {
    if (_disposed) return false;
    if (!(_status?.hasPoints ?? false)) return _reject('暂无可聚焦的点云');
    final result = await _perform<bool>(() async {
      await _bridge.focusMainCloud();
      return true;
    });
    return result == true;
  }

  /// Resets the camera to the mapping origin.
  Future<bool> resetCamera() async {
    if (_disposed) return false;
    final result = await _perform<bool>(() async {
      await _bridge.resetCamera();
      return true;
    });
    return result == true;
  }

  // ---------------------------------------------------------------------------
  // Export actions
  // ---------------------------------------------------------------------------

  /// Opens the system "save as" flow for the map PCD. Returns `true` only when
  /// a file was actually written (cancel returns `false` silently).
  Future<bool> exportPcd() async {
    if (_disposed) return false;
    if (!(_status?.hasPoints ?? false)) return _reject('暂无可导出的点云');
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<ActionOutcome>(
      _bridge.exportPcd,
      isCancelled: (outcome) => outcome == ActionOutcome.cancelled,
      successMessage: '已导出',
    );
    return result == ActionOutcome.completed;
  }

  /// Exports the map PCD directly to a writable [path] (automation).
  Future<bool> savePcd(String path) async {
    if (_disposed) return false;
    final trimmed = path.trim();
    if (trimmed.isEmpty) return _reject('导出路径不能为空');
    if (!(_status?.hasPoints ?? false)) return _reject('暂无可导出的点云');
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<bool>(() async {
      await _bridge.savePcd(trimmed);
      return true;
    }, successMessage: '已导出');
    return result == true;
  }

  /// Writes the current registered cloud snapshot to [path] for the embedded
  /// Capture PCD viewer. This is a silent background read: it never touches
  /// `busy`, `lastActionError`, `messages`, or `status` and does not start an
  /// export flow. Returns `true` when the snapshot file was written.
  Future<bool> captureViewerSnapshot(String path) async {
    if (_disposed) return false;
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    try {
      await _bridge.snapshotPcd(trimmed);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Projects
  // ---------------------------------------------------------------------------

  /// Loads the project list (newest first). Errors are stored in
  /// [projectsError] and [lastActionError] for an inline retry state.
  Future<bool> loadProjects() async {
    if (_disposed || _projectsLoading) return false;
    _projectsLoading = true;
    _projectsError = null;
    notifyListeners();
    try {
      final data = await _bridge.projects();
      if (_disposed) return false;
      _projects = data.projects;
      _selectedProjectId = data.selectedProjectId;
      return true;
    } on BridgeException catch (error) {
      if (_disposed) return false;
      _projectsError = error.message;
      _lastActionError = error.message;
      return false;
    } catch (_) {
      if (_disposed) return false;
      const message = '读取工程列表失败，请稍后重试';
      _projectsError = message;
      _lastActionError = message;
      return false;
    } finally {
      _projectsLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Creates a project (1–80 characters after trimming), refreshes the list
  /// and confirms via SnackBar.
  Future<bool> newProject(String name) async {
    if (_disposed) return false;
    final trimmed = name.trim();
    final validation = validateProjectName(trimmed);
    if (validation != null) return _reject(validation);
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<String>(
      () => _bridge.newProject(trimmed),
      refresh: false,
    );
    if (result == null) return false;
    _emit('已创建工程「$trimmed」');
    await loadProjects();
    unawaited(refreshStatus());
    return true;
  }

  /// Selects the capture project used for subsequent segments.
  Future<bool> selectProject(String projectId) async {
    if (_disposed) return false;
    if (projectId.trim().isEmpty) return _reject('请选择工程');
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<bool>(() async {
      await _bridge.selectProject(projectId);
      return true;
    }, refresh: false);
    if (result != true) return false;
    await loadProjects();
    unawaited(refreshStatus());
    _emit('已设为采集工程');
    return true;
  }

  /// Opens a saved segment's point cloud for viewing. Requires no active
  /// session. Emits a confirmation; callers may close the panel on `true`.
  Future<bool> openSegment(String projectId, String segmentId) async {
    if (_disposed) return false;
    if (_status?.active ?? false) return _reject('请先停止当前分段');
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<bool>(() async {
      await _bridge.openSegment(projectId, segmentId);
      return true;
    }, successMessage: '已打开分段点云');
    return result == true;
  }

  /// Starts a new replay segment from a saved raw PCAP.
  Future<bool> rerunSegment(String projectId, String segmentId) async {
    if (_disposed) return false;
    if (_status?.active ?? false) return _reject('请先停止当前分段');
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<bool>(() async {
      await _bridge.rerunSegment(projectId, segmentId);
      return true;
    }, successMessage: '已开始重跑录包');
    return result == true;
  }

  /// Opens the system "save as" flow for a segment ZIP export.
  Future<bool> exportSegment(String projectId, String segmentId) async {
    if (_disposed) return false;
    if (isBusy) return _reject('当前正在处理，请稍候');
    final result = await _perform<ActionOutcome>(
      () => _bridge.exportSegment(projectId, segmentId),
      isCancelled: (outcome) => outcome == ActionOutcome.cancelled,
      successMessage: '已导出分段 ZIP',
    );
    return result == ActionOutcome.completed;
  }

  // ---------------------------------------------------------------------------
  // Quality
  // ---------------------------------------------------------------------------

  /// Loads the latest quality events for [target], or the current session
  /// segment (`status.segment`) when [target] is omitted. Segments without a
  /// quality file resolve to an empty list without calling the bridge.
  Future<bool> loadQuality({SegmentInfo? target}) async {
    if (_disposed) return false;
    final resolved = target ?? _status?.segment;
    final requestId = ++_qualityRequestId;
    final targetChanged =
        _qualityTarget?.projectId != resolved?.projectId ||
        _qualityTarget?.id != resolved?.id;
    _qualityTarget = resolved;
    _qualityError = null;
    if (resolved == null || resolved.id.isEmpty) {
      _qualityEvents = const <QualityEvent>[];
      _qualityLoading = false;
      if (!_disposed) notifyListeners();
      return true;
    }
    if (!resolved.hasQuality) {
      _qualityEvents = const <QualityEvent>[];
      _qualityLoading = false;
      if (!_disposed) notifyListeners();
      return true;
    }
    if (targetChanged) _qualityEvents = const <QualityEvent>[];
    _qualityLoading = true;
    notifyListeners();
    try {
      final events = await _bridge.quality(resolved.projectId, resolved.id);
      if (_disposed || requestId != _qualityRequestId) return false;
      _qualityEvents = events;
      return true;
    } on BridgeException catch (error) {
      if (_disposed || requestId != _qualityRequestId) return false;
      _qualityError = error.message;
      _lastActionError = error.message;
      return false;
    } catch (_) {
      if (_disposed || requestId != _qualityRequestId) return false;
      const message = '读取质量记录失败，请稍后重试';
      _qualityError = message;
      _lastActionError = message;
      return false;
    } finally {
      if (requestId == _qualityRequestId) {
        _qualityLoading = false;
        if (!_disposed) notifyListeners();
      }
    }
  }

  /// Opens the system "save as" flow for the quality JSONL. When ids are
  /// omitted, the loaded quality target (or current segment) is used.
  Future<bool> exportQuality({String? projectId, String? segmentId}) async {
    if (_disposed) return false;
    if (isBusy) return _reject('当前正在处理，请稍候');
    String? pid = projectId;
    String? sid = segmentId;
    if (pid == null || sid == null) {
      final target = _qualityTarget ?? _status?.segment;
      pid ??= target?.projectId;
      sid ??= target?.id;
    }
    if (pid == null || pid.isEmpty || sid == null || sid.isEmpty) {
      return _reject('暂无可导出的质量记录');
    }
    final current = _status?.segment;
    final isCurrent =
        current != null && current.projectId == pid && current.id == sid;
    if (isCurrent && (_status?.active ?? false)) {
      return _reject('请先停止当前分段再导出质量记录');
    }
    final result = await _perform<ActionOutcome>(
      () => _bridge.exportQuality(pid!, sid!),
      isCancelled: (outcome) => outcome == ActionOutcome.cancelled,
      successMessage: '已导出质量 JSONL',
    );
    return result == ActionOutcome.completed;
  }

  // ---------------------------------------------------------------------------
  // Discovery, notices
  // ---------------------------------------------------------------------------

  /// Scans the LAN for Mid-360 peers. Returns `null` and sets [discoverError]
  /// on failure; the connection page shows it inline.
  Future<DiscoverResult?> discover({
    required bool wifi,
    String host = '',
  }) async {
    if (_disposed || _discovering) return null;
    final hostText = host.trim();
    final validation = validateOptionalHostIp(hostText);
    if (validation != null) {
      _discoverError = validation;
      _lastActionError = validation;
      notifyListeners();
      return null;
    }
    _discovering = true;
    _discoverError = null;
    notifyListeners();
    try {
      final result = await _bridge.discover(wifi: wifi, host: hostText);
      if (_disposed) return null;
      _discoverResult = result;
      return result;
    } on BridgeException catch (error) {
      if (_disposed) return null;
      _discoverError = error.message;
      _lastActionError = error.message;
      return null;
    } catch (_) {
      if (_disposed) return null;
      const message = '搜索局域网失败，请稍后重试';
      _discoverError = message;
      _lastActionError = message;
      return null;
    } finally {
      _discovering = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Loads the open-source notices text. Errors are stored in [noticesError]
  /// for an inline retry state.
  Future<bool> loadNotices() async {
    if (_disposed || _noticesLoading) return false;
    _noticesLoading = true;
    _noticesError = null;
    notifyListeners();
    try {
      final text = await _bridge.notices();
      if (_disposed) return false;
      _noticesText = text;
      return true;
    } on BridgeException catch (error) {
      if (_disposed) return false;
      _noticesError = error.message;
      _lastActionError = error.message;
      return false;
    } catch (_) {
      if (_disposed) return false;
      const message = '读取开源许可失败，请稍后重试';
      _noticesError = message;
      _lastActionError = message;
      return false;
    } finally {
      _noticesLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Builds a short confirmation for a successful replay-rate change.
  String get replayRateLabel => formatRate(_prefs.replayRate);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    _visualSyncTimer?.cancel();
    _visualSyncTimer = null;
    _mapTapSub?.cancel();
    _newMapSub?.cancel();
    _mapTaps.close();
    _newMaps.close();
    _messages.close();
    super.dispose();
  }
}
