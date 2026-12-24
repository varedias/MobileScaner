import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/bootstrap.dart';
import '../models/discover.dart';
import '../models/prefs.dart';
import '../models/project.dart';
import '../models/quality.dart';
import '../models/status.dart';
import '../models/visual_settings.dart';

/// Outcome of a bridge action that the user can cancel (file picker / export).
enum ActionOutcome {
  /// The native side finished the action.
  completed,

  /// The user dismissed the picker; this is not an error.
  cancelled,
}

/// A bridge failure carrying a user-presentable Simplified Chinese message.
///
/// Raised for transport errors (`PlatformException`, `MissingPluginException`,
/// malformed JSON) and for `{"ok": false, "error": "..."}` replies. The
/// controller catches it into `lastActionError` + a SnackBar; polls never let
/// it escape. Cancelled actions are *not* represented by this exception.
class BridgeException implements Exception {
  const BridgeException(this.message, {this.code});

  /// Chinese message shown to the user (never empty).
  final String message;

  /// Optional native error code (e.g. `TimeoutException`).
  final String? code;

  @override
  String toString() => message;
}

/// Dart-side contract for the PointTrail Android bridge (v1).
///
/// Every method returns typed models parsed from the JSON reply. Implementations
/// must not throw raw platform errors: failures surface as [BridgeException]
/// with a Chinese message. [FakePointTrailBridge] in tests implements this
/// interface in memory.
abstract class PointTrailBridge {
  /// Loads engines, visual settings, preferences, app info and optional
  /// automation fields (`autoPcap`, `autoEngine`, `autoRate`).
  Future<BootstrapData> bootstrap();

  /// Polls the status snapshot.
  Future<TrailStatus> status();

  /// Selects a SLAM engine by id and returns the effective engine id.
  Future<String> selectEngine(String id);

  /// Starts the synthetic room demo and resolves once it has started.
  Future<void> startDemo();

  /// Opens the system PCAP picker then imports;
  /// returns [ActionOutcome.cancelled] when the picker is dismissed.
  Future<ActionOutcome> pickPcap();

  /// Imports a PCAP by absolute [path] (automation / direct file import).
  Future<ActionOutcome> importPcapPath(String path, {String? name});

  /// Stops the current session (also stops the live-capture service).
  Future<void> stop();

  /// Sets the PCAP replay rate (0.10–10.00) and returns the applied rate.
  Future<double> setReplayRate(double rate);

  /// Returns the current visual settings from the native side.
  Future<VisualSettings> visual();

  /// Sends the full visual map and returns the validated map.
  Future<VisualSettings> setVisual(VisualSettings visual);

  /// Restores the native default visual settings.
  Future<VisualSettings> resetVisual();

  /// Fits the camera to the visible cloud.
  Future<void> fit();

  /// Focuses the main (densest) cloud region.
  Future<void> focusMainCloud();

  /// Resets the camera to the mapping origin.
  Future<void> resetCamera();

  /// Pauses/resumes preview rendering (processing keeps running).
  Future<bool> setPreviewPaused(bool paused);

  /// Opens the system "save as" flow for a PCD export.
  Future<ActionOutcome> exportPcd();

  /// Exports a PCD directly to a writable [path] (automation).
  Future<void> savePcd(String path);

  /// Silent live-viewer snapshot: writes the current registered cloud as a PCD
  /// file to [path] without touching the export flow, busy flag, or snackbars.
  /// Used by the embedded Capture PCD viewer to refresh during replay.
  Future<void> snapshotPcd(String path);

  /// Lists projects (newest first) with their segments.
  Future<ProjectListData> projects();

  /// Creates a project and returns its id.
  Future<String> newProject(String name);

  /// Sets the capture project used for subsequent segments.
  Future<void> selectProject(String projectId);

  /// Opens a segment's saved point cloud for viewing (no active session).
  Future<void> openSegment(String projectId, String segmentId);

  /// Starts a new replay segment from the saved raw PCAP.
  Future<void> rerunSegment(String projectId, String segmentId);

  /// Loads up to the latest 30 quality events for a segment (newest first).
  Future<List<QualityEvent>> quality(String projectId, String segmentId);

  /// Opens the system "save as" flow for a segment ZIP export.
  Future<ActionOutcome> exportSegment(String projectId, String segmentId);

  /// Opens the system "save as" flow for a quality JSONL export.
  Future<ActionOutcome> exportQuality(String projectId, String segmentId);

  /// Scans the LAN for Mid-360 peers. [host] is the optional phone IPv4
  /// (empty = auto). Returns the effective phone host and discovered peers.
  Future<DiscoverResult> discover({required bool wifi, String host = ''});

  /// Starts live capture (validates IPv4 input synchronously on the native
  /// side; connection errors surface through later `status.error`).
  Future<void> startLive({
    required bool wifi,
    required String host,
    required String lidar,
  });

  /// Returns the open-source notices text.
  Future<String> notices();

  /// Android → Dart: the native map was tapped on an empty area.
  Stream<void> get onMapTap;

  /// Android → Dart: a new replay/demo/archive has been started; the UI should
  /// close the panel and reset its transient state.
  Stream<void> get onNewMap;

  /// Releases the method-call handler and stream controllers.
  void dispose();
}

/// [PointTrailBridge] backed by `MethodChannel('com.pointtrail/bridge')`.
///
/// Request shapes follow `docs/BRIDGE_CONTRACT.md`: single-value methods pass
/// primitives, multi-value methods pass a `Map<String, dynamic>`. Android →
/// Dart callbacks (`onMapTap`, `onNewMap`) arrive through the same channel's
/// method-call handler.
class MethodChannelPointTrailBridge implements PointTrailBridge {
  MethodChannelPointTrailBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  /// Channel name shared with the Android side.
  static const String channelName = 'com.pointtrail/bridge';

  final MethodChannel _channel;
  final StreamController<void> _mapTapController =
      StreamController<void>.broadcast(sync: true);
  final StreamController<void> _newMapController =
      StreamController<void>.broadcast(sync: true);
  bool _disposed = false;

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'onMapTap':
        if (!_mapTapController.isClosed) _mapTapController.add(null);
      case 'onNewMap':
        if (!_newMapController.isClosed) _newMapController.add(null);
    }
    return null;
  }

  /// Human-readable Chinese error for transport-level failures.
  static String _transportMessage(Object error) {
    if (error is MissingPluginException) {
      return '当前平台未接入点迹原生服务（仅 Android 可用）';
    }
    if (error is PlatformException) {
      final detail = (error.message ?? '').trim();
      if (detail.isNotEmpty) return '原生服务调用失败：$detail';
      return '原生服务调用失败（${error.code}）';
    }
    return '原生服务调用失败，请稍后重试';
  }

  /// Invokes [method] and decodes the JSON-string reply into a map.
  ///
  /// Transport errors become [BridgeException]; `ok:false` is handled by the
  /// callers ([_invoke] / [_invokeCancellable]) without leaking raw platform
  /// exceptions.
  Future<Map<String, dynamic>> _call(String method, [Object? args]) async {
    String? raw;
    try {
      raw = await _channel.invokeMethod<String>(method, args);
    } on MissingPluginException catch (error) {
      throw BridgeException(_transportMessage(error));
    } on PlatformException catch (error) {
      throw BridgeException(_transportMessage(error), code: error.code);
    } catch (_) {
      throw const BridgeException('原生服务调用失败，请稍后重试');
    }
    if (raw == null || raw.trim().isEmpty) {
      throw const BridgeException('原生服务未返回数据，请稍后重试');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const BridgeException('原生服务返回的数据格式异常');
    }
    if (decoded is! Map) {
      throw const BridgeException('原生服务返回的数据格式异常');
    }
    return Map<String, dynamic>.from(decoded);
  }

  static String _errorOf(Map<String, dynamic> map) {
    final error = map['error'];
    final text = error is String ? error.trim() : '';
    return text.isNotEmpty ? text : '操作失败，请稍后重试';
  }

  /// Calls [method] and requires `ok == true`; otherwise throws a Chinese
  /// [BridgeException] carrying the native `error` text.
  Future<Map<String, dynamic>> _invoke(String method, [Object? args]) async {
    final map = await _call(method, args);
    if (map['ok'] == true) return map;
    throw BridgeException(_errorOf(map));
  }

  /// Calls a cancellable action. `{"ok": false, "cancelled": true}` is a
  /// normal cancellation; only real failures throw.
  Future<ActionOutcome> _invokeCancellable(
    String method, [
    Object? args,
  ]) async {
    final map = await _call(method, args);
    if (map['ok'] == true) return ActionOutcome.completed;
    if (map['cancelled'] == true) return ActionOutcome.cancelled;
    throw BridgeException(_errorOf(map));
  }

  @override
  Future<BootstrapData> bootstrap() async {
    final map = await _invoke('bootstrap');
    return BootstrapData.fromJson(map);
  }

  @override
  Future<TrailStatus> status() async {
    final map = await _invoke('status');
    return TrailStatus.fromJson(map);
  }

  @override
  Future<String> selectEngine(String id) async {
    final map = await _invoke('selectEngine', id);
    final engineId = map['engineId'];
    return engineId is String && engineId.isNotEmpty ? engineId : id;
  }

  @override
  Future<void> startDemo() async {
    await _invoke('startDemo');
  }

  @override
  Future<ActionOutcome> pickPcap() => _invokeCancellable('pickPcap');

  @override
  Future<ActionOutcome> importPcapPath(String path, {String? name}) {
    final args = <String, dynamic>{'path': path};
    if (name != null && name.trim().isNotEmpty) args['name'] = name.trim();
    return _invokeCancellable('importPcapPath', args);
  }

  @override
  Future<void> stop() async {
    await _invoke('stop');
  }

  @override
  Future<double> setReplayRate(double rate) async {
    final map = await _invoke('setReplayRate', rate);
    final applied = map['rate'];
    if (applied is num && applied.isFinite) {
      return Prefs.clampRate(applied.toDouble());
    }
    return Prefs.clampRate(rate);
  }

  @override
  Future<VisualSettings> visual() async {
    final map = await _invoke('visual');
    return VisualSettings.fromJson(map['visual']);
  }

  @override
  Future<VisualSettings> setVisual(VisualSettings visual) async {
    final map = await _invoke('setVisual', visual.toJson());
    return VisualSettings.fromJson(map['visual'] ?? visual.toJson());
  }

  @override
  Future<VisualSettings> resetVisual() async {
    final map = await _invoke('resetVisual');
    return VisualSettings.fromJson(map['visual']);
  }

  @override
  Future<void> fit() async {
    await _invoke('fit');
  }

  @override
  Future<void> focusMainCloud() async {
    await _invoke('focusMainCloud');
  }

  @override
  Future<void> resetCamera() async {
    await _invoke('resetCamera');
  }

  @override
  Future<bool> setPreviewPaused(bool paused) async {
    final map = await _invoke('setPreviewPaused', paused);
    final applied = map['paused'];
    return applied is bool ? applied : paused;
  }

  @override
  Future<ActionOutcome> exportPcd() => _invokeCancellable('exportPcd');

  @override
  Future<void> savePcd(String path) async {
    await _invoke('savePcd', path);
  }

  @override
  Future<void> snapshotPcd(String path) async {
    await _invoke('snapshotPcd', <String, dynamic>{'path': path});
  }

  @override
  Future<ProjectListData> projects() async {
    final map = await _invoke('projects');
    return ProjectListData.fromJson(map);
  }

  @override
  Future<String> newProject(String name) async {
    final map = await _invoke('newProject', name);
    final id = map['projectId'];
    if (id is String && id.isNotEmpty) return id;
    throw const BridgeException('创建工程失败：原生服务未返回工程 ID');
  }

  @override
  Future<void> selectProject(String projectId) async {
    await _invoke('selectProject', projectId);
  }

  @override
  Future<void> openSegment(String projectId, String segmentId) async {
    await _invoke('openSegment', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
  }

  @override
  Future<void> rerunSegment(String projectId, String segmentId) async {
    await _invoke('rerunSegment', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
  }

  @override
  Future<List<QualityEvent>> quality(String projectId, String segmentId) async {
    final map = await _invoke('quality', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
    final events = <QualityEvent>[];
    final rawEvents = map['events'];
    if (rawEvents is List) {
      for (final raw in rawEvents) {
        if (raw is Map) events.add(QualityEvent.fromJson(raw));
      }
    }
    return events;
  }

  @override
  Future<ActionOutcome> exportSegment(String projectId, String segmentId) {
    return _invokeCancellable('exportSegment', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
  }

  @override
  Future<ActionOutcome> exportQuality(String projectId, String segmentId) {
    return _invokeCancellable('exportQuality', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
  }

  @override
  Future<DiscoverResult> discover({
    required bool wifi,
    String host = '',
  }) async {
    final map = await _invoke('discover', <String, dynamic>{
      'wifi': wifi,
      'host': host,
    });
    return DiscoverResult.fromJson(map);
  }

  @override
  Future<void> startLive({
    required bool wifi,
    required String host,
    required String lidar,
  }) async {
    await _invoke('startLive', <String, dynamic>{
      'wifi': wifi,
      'host': host,
      'lidar': lidar,
    });
  }

  @override
  Future<String> notices() async {
    final map = await _invoke('notices');
    final text = map['text'];
    return text is String ? text : '';
  }

  @override
  Stream<void> get onMapTap => _mapTapController.stream;

  @override
  Stream<void> get onNewMap => _newMapController.stream;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    _mapTapController.close();
    _newMapController.close();
  }
}
