import 'dart:async';
import 'dart:collection';

import 'package:pointtrail_flutter/models/bootstrap.dart';
import 'package:pointtrail_flutter/models/discover.dart';
import 'package:pointtrail_flutter/models/engine.dart';
import 'package:pointtrail_flutter/models/prefs.dart';
import 'package:pointtrail_flutter/models/project.dart';
import 'package:pointtrail_flutter/models/quality.dart';
import 'package:pointtrail_flutter/models/status.dart';
import 'package:pointtrail_flutter/models/visual_settings.dart';
import 'package:pointtrail_flutter/services/point_trail_bridge.dart';

/// One recorded bridge invocation.
class FakeBridgeCall {
  const FakeBridgeCall(this.method, this.args);

  final String method;
  final Object? args;

  @override
  String toString() => '$method($args)';
}

/// In-memory [PointTrailBridge] used by controller and widget tests.
///
/// All calls are recorded in [calls]; failures can be queued per method with
/// [failNext]. Results are plain mutable fields so tests can tailor state
/// without touching any platform channel.
class FakePointTrailBridge implements PointTrailBridge {
  FakePointTrailBridge({BootstrapData? bootstrap, TrailStatus? status})
    : bootstrapData = bootstrap ?? defaultBootstrap(),
      statusValue = status ?? TrailStatus.fromJson(idleStatusJson()) {
    visualValue = bootstrapData.visual;
    if (statusValue.engineName.isEmpty) {
      statusValue = _withEngine(statusValue);
    }
  }

  /// Bootstrap payload returned by [bootstrap].
  BootstrapData bootstrapData;

  /// Snapshot returned by every [status] poll.
  TrailStatus statusValue;

  /// Current visual settings (updated by [setVisual] / [resetVisual]).
  late VisualSettings visualValue;

  /// Project list returned by [projects].
  ProjectListData projectListData = const ProjectListData();

  /// Quality events keyed by `"$projectId/$segmentId"`.
  Map<String, List<QualityEvent>> qualityBySegment =
      <String, List<QualityEvent>>{};

  /// Text returned by [notices].
  String noticeText =
      'PointTrail 开源软件许可\n\n本应用使用 Flutter（BSD-3-Clause）与若干开源组件。';

  /// Result returned by [discover] on success.
  DiscoverResult discoverResultValue = const DiscoverResult(
    host: '192.168.1.23',
    peers: <String>['192.168.1.100'],
  );

  /// Outcomes for cancellable actions.
  ActionOutcome pickPcapOutcome = ActionOutcome.completed;
  ActionOutcome importOutcome = ActionOutcome.completed;
  ActionOutcome exportOutcome = ActionOutcome.completed;

  /// Optional server-side transform for [setVisual] (e.g. forced orthographic).
  VisualSettings Function(VisualSettings input)? setVisualTransform;

  /// Optional async hook awaited after logging/failure checks and before the
  /// method returns. Tests use it to gate a call on a `Completer` (overlap and
  /// busy-state checks).
  Future<void> Function(String method, Object? args)? beforeReturn;

  /// Optional hook for [snapshotPcd] (e.g. to write a synthetic PCD file for a
  /// real-parser test). Not needed with the in-memory fake parser.
  Future<void> Function(String path)? onSnapshot;

  /// Every call in invocation order.
  final List<FakeBridgeCall> calls = <FakeBridgeCall>[];

  final Map<String, Queue<String>> _queuedFailures = <String, Queue<String>>{};
  final StreamController<void> _mapTapController =
      StreamController<void>.broadcast(sync: true);
  final StreamController<void> _newMapController =
      StreamController<void>.broadcast(sync: true);

  int _createdSeq = 0;
  bool _disposed = false;

  static const int _createdBase = 1770000000000;

  // ---------------------------------------------------------------------------
  // Test helpers
  // ---------------------------------------------------------------------------

  /// Makes the next call to [method] throw a [BridgeException] with [message].
  void failNext(String method, String message) {
    _queuedFailures.putIfAbsent(method, Queue<String>.new).add(message);
  }

  /// All recorded calls to [method], in order.
  List<FakeBridgeCall> callsTo(String method) =>
      calls.where((c) => c.method == method).toList();

  /// The most recent recorded call to [method], if any.
  FakeBridgeCall? lastCall(String method) {
    for (var i = calls.length - 1; i >= 0; i--) {
      if (calls[i].method == method) return calls[i];
    }
    return null;
  }

  int countOf(String method) => calls.where((c) => c.method == method).length;

  List<String> get methodNames => calls.map((c) => c.method).toList();

  /// Simulates the native `onMapTap` callback (empty map area tapped).
  void emitMapTap() {
    if (!_disposed) _mapTapController.add(null);
  }

  /// Simulates the native `onNewMap` callback (new replay/demo/archive).
  void emitNewMap() {
    if (!_disposed) _newMapController.add(null);
  }

  /// Replaces the status returned by future polls and notifies nothing; the
  /// next status poll picks it up.
  void setStatus(TrailStatus next) {
    statusValue = _withEngine(next);
  }

  Future<void> _enter(String method, Object? args) async {
    calls.add(FakeBridgeCall(method, args));
    final queue = _queuedFailures[method];
    if (queue != null && queue.isNotEmpty) {
      throw BridgeException(queue.removeFirst());
    }
    final hook = beforeReturn;
    if (hook != null) await hook(method, args);
  }

  TrailStatus _withEngine(TrailStatus status, {String? forceId, Prefs? prefs}) {
    final engineId =
        forceId ??
        (status.engineId.isNotEmpty ? status.engineId : bootstrapData.engineId);
    EngineInfo? engine;
    for (final e in bootstrapData.engines) {
      if (e.id == engineId) engine = e;
    }
    // Like the native side, status reflects the selected engine and persisted
    // prefs. Everything else is preserved from the parsed snapshot.
    final useEngineInfo = forceId != null || status.engineName.isEmpty;
    final engineName = useEngineInfo
        ? (engine?.name ?? 'FAST-LIO2')
        : status.engineName;
    final matchLabel = useEngineInfo
        ? (engine?.matchLabel ?? '有效匹配')
        : status.matchLabel;
    final resolvedPrefs = prefs ?? status.prefs;
    return TrailStatus(
      engineId: engineId,
      engineName: engineName,
      matchLabel: matchLabel,
      active: status.active,
      busy: status.busy,
      hasPoints: status.hasPoints,
      archive: status.archive,
      sourceKind: status.sourceKind,
      sourceName: status.sourceName,
      error: status.error,
      importProgress: status.importProgress,
      telemetry: status.telemetry,
      metrics: status.metrics,
      replay: status.replay,
      segment: status.segment,
      trajectory: status.trajectory,
      map: status.map,
      prefs: resolvedPrefs,
      selectedProjectId: status.selectedProjectId,
      selectedProjectName: status.selectedProjectName,
      fingerprint: '${status.fingerprint}|$engineId|${resolvedPrefs.toJson()}',
    );
  }

  // ---------------------------------------------------------------------------
  // PointTrailBridge
  // ---------------------------------------------------------------------------

  @override
  Future<BootstrapData> bootstrap() async {
    await _enter('bootstrap', null);
    return bootstrapData;
  }

  @override
  Future<TrailStatus> status() async {
    await _enter('status', null);
    return statusValue;
  }

  @override
  Future<String> selectEngine(String id) async {
    await _enter('selectEngine', id);
    bootstrapData = BootstrapData(
      engines: bootstrapData.engines,
      engineId: id,
      visual: bootstrapData.visual,
      prefs: bootstrapData.prefs,
      app: bootstrapData.app,
      autoPcap: bootstrapData.autoPcap,
      autoEngine: bootstrapData.autoEngine,
      autoRate: bootstrapData.autoRate,
    );
    // Like the native side, subsequent status polls reflect the new engine.
    statusValue = _withEngine(statusValue, forceId: id);
    return id;
  }

  @override
  Future<void> startDemo() async {
    await _enter('startDemo', null);
  }

  @override
  Future<ActionOutcome> pickPcap() async {
    await _enter('pickPcap', null);
    return pickPcapOutcome;
  }

  @override
  Future<ActionOutcome> importPcapPath(String path, {String? name}) async {
    await _enter('importPcapPath', <String, dynamic>{
      'path': path,
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
    });
    return importOutcome;
  }

  @override
  Future<void> stop() async {
    await _enter('stop', null);
  }

  @override
  Future<double> setReplayRate(double rate) async {
    await _enter('setReplayRate', rate);
    final applied = Prefs.clampRate(rate);
    // Mirror native persistence: later status polls report the new rate.
    bootstrapData = BootstrapData(
      engines: bootstrapData.engines,
      engineId: bootstrapData.engineId,
      visual: bootstrapData.visual,
      prefs: bootstrapData.prefs.copyWith(replayRate: applied),
      app: bootstrapData.app,
      autoPcap: bootstrapData.autoPcap,
      autoEngine: bootstrapData.autoEngine,
      autoRate: bootstrapData.autoRate,
    );
    statusValue = _withEngine(
      statusValue,
      prefs: statusValue.prefs.copyWith(replayRate: applied),
    );
    return applied;
  }

  @override
  Future<VisualSettings> visual() async {
    await _enter('visual', null);
    return visualValue;
  }

  @override
  Future<VisualSettings> setVisual(VisualSettings visual) async {
    await _enter('setVisual', visual.toJson());
    visualValue = setVisualTransform?.call(visual) ?? visual;
    return visualValue;
  }

  @override
  Future<VisualSettings> resetVisual() async {
    await _enter('resetVisual', null);
    visualValue = VisualSettings.defaults;
    return visualValue;
  }

  @override
  Future<void> fit() async {
    await _enter('fit', null);
  }

  @override
  Future<void> focusMainCloud() async {
    await _enter('focusMainCloud', null);
  }

  @override
  Future<void> resetCamera() async {
    await _enter('resetCamera', null);
  }

  @override
  Future<bool> setPreviewPaused(bool paused) async {
    await _enter('setPreviewPaused', paused);
    return paused;
  }

  @override
  Future<ActionOutcome> exportPcd() async {
    await _enter('exportPcd', null);
    return exportOutcome;
  }

  @override
  Future<void> savePcd(String path) async {
    await _enter('savePcd', path);
  }

  /// Silent live-viewer snapshot: mirrors native `snapshotPcd(path)` which
  /// writes the current registered cloud as a PCD file. Tests either use a
  /// fake parser (no file is read) or install [onSnapshot] to inspect/write
  /// the path. Failures are injected with [failNext] like any other method.
  @override
  Future<void> snapshotPcd(String path) async {
    await _enter('snapshotPcd', <String, dynamic>{'path': path});
    final hook = onSnapshot;
    if (hook != null) await hook(path);
  }

  @override
  Future<ProjectListData> projects() async {
    await _enter('projects', null);
    return projectListData;
  }

  @override
  Future<String> newProject(String name) async {
    await _enter('newProject', name);
    _createdSeq++;
    final project = ProjectInfo(
      id: 'project-new-$_createdSeq',
      name: name,
      createdMs: _createdBase + _createdSeq * 1000,
    );
    projectListData = ProjectListData(
      selectedProjectId: projectListData.selectedProjectId,
      projects: <ProjectInfo>[project, ...projectListData.projects],
    );
    return project.id;
  }

  @override
  Future<void> selectProject(String projectId) async {
    await _enter('selectProject', projectId);
    projectListData = ProjectListData(
      selectedProjectId: projectId,
      projects: projectListData.projects,
    );
  }

  @override
  Future<void> openSegment(String projectId, String segmentId) async {
    await _enter('openSegment', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
  }

  @override
  Future<void> rerunSegment(String projectId, String segmentId) async {
    await _enter('rerunSegment', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
  }

  @override
  Future<List<QualityEvent>> quality(String projectId, String segmentId) async {
    await _enter('quality', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
    return qualityBySegment['$projectId/$segmentId'] ?? const <QualityEvent>[];
  }

  @override
  Future<ActionOutcome> exportSegment(
    String projectId,
    String segmentId,
  ) async {
    await _enter('exportSegment', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
    return exportOutcome;
  }

  @override
  Future<ActionOutcome> exportQuality(
    String projectId,
    String segmentId,
  ) async {
    await _enter('exportQuality', <String, dynamic>{
      'projectId': projectId,
      'segmentId': segmentId,
    });
    return exportOutcome;
  }

  @override
  Future<DiscoverResult> discover({
    required bool wifi,
    String host = '',
  }) async {
    await _enter('discover', <String, dynamic>{'wifi': wifi, 'host': host});
    return discoverResultValue;
  }

  @override
  Future<void> startLive({
    required bool wifi,
    required String host,
    required String lidar,
  }) async {
    await _enter('startLive', <String, dynamic>{
      'wifi': wifi,
      'host': host,
      'lidar': lidar,
    });
  }

  @override
  Future<String> notices() async {
    await _enter('notices', null);
    return noticeText;
  }

  @override
  Stream<void> get onMapTap => _mapTapController.stream;

  @override
  Stream<void> get onNewMap => _newMapController.stream;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _mapTapController.close();
    _newMapController.close();
  }
}

// -----------------------------------------------------------------------------
// Fixtures
// -----------------------------------------------------------------------------

/// JSON for the four engines advertised by the reference app.
List<Map<String, dynamic>> enginesJson() => <Map<String, dynamic>>[
  <String, dynamic>{
    'id': 'fastlio2',
    'name': 'FAST-LIO2',
    'description': '紧耦合激光惯性里程计，适合手持快速建图与回放。',
    'matchLabel': '有效匹配',
  },
  <String, dynamic>{
    'id': 'pointlio',
    'name': 'Point-LIO',
    'description': '逐点更新状态，面向剧烈运动与高频率退化场景。',
    'matchLabel': '有效匹配',
  },
  <String, dynamic>{
    'id': 'vtlio',
    'name': 'VT-LIO',
    'description': '基于体素地图的激光惯性里程计，适合大范围场景。',
    'matchLabel': '有效关联',
  },
  <String, dynamic>{
    'id': 'liorf',
    'name': 'LIO-SAM / LIO-RAF',
    'description': '因子图优化后端，适合需要回环与全局一致性的场景。',
    'matchLabel': '有效关联',
  },
];

/// Bootstrap payload: four engines, default visuals/prefs/app info.
BootstrapData defaultBootstrap({
  String? autoPcap,
  String? autoEngine,
  double? autoRate,
  VisualSettings? visual,
  String cacheDir = '',
  String filesDir = '',
}) {
  return BootstrapData.fromJson(<String, dynamic>{
    'ok': true,
    'engines': enginesJson(),
    'engineId': 'fastlio2',
    'visual': (visual ?? VisualSettings.defaults).toJson(),
    'prefs': <String, dynamic>{
      'replayRate': 0.25,
      'lidar': '192.168.1.100',
      'wifi': true,
    },
    'app': <String, dynamic>{
      'name': '点迹 · PointTrail',
      'version': '0.14.0',
      'platform': 'android',
      'build': 23,
    },
    'cacheDir': cacheDir,
    'filesDir': filesDir,
    if (autoPcap != null) 'autoPcap': autoPcap,
    if (autoEngine != null) 'autoEngine': autoEngine,
    if (autoRate != null) 'autoRate': autoRate,
  });
}

/// Base status map matching the contract; tests override keys as needed.
Map<String, dynamic> baseStatusJson() => <String, dynamic>{
  'ok': true,
  'engineId': 'fastlio2',
  'engineName': 'FAST-LIO2',
  'matchLabel': '有效匹配',
  'active': false,
  'busy': false,
  'hasPoints': false,
  'archive': false,
  'sourceKind': '',
  'sourceName': '',
  'error': '',
  'importProgress': null,
  'telemetry': <String, dynamic>{
    'running': false,
    'tracked': false,
    'stalled': false,
    'error': '',
    'diagnostics': '尚未开始\n原生诊断占位',
    'totalPoints': 0,
    'mapPoints': 0,
    'matches': -1,
    'milliseconds': 0.0,
    'processed': 0,
    'imuGaps': 0,
    'crcWarnings': 0,
    'previewDropped': 0,
    'session': 0,
    'data': <String, dynamic>{},
  },
  'metrics': <String, dynamic>{},
  'replay': null,
  'segment': null,
  'trajectory': <String, dynamic>{
    'available': false,
    'count': 0,
    'lastTime': 0.0,
    'status': '',
  },
  'map': <String, dynamic>{
    'legend': '',
    'loaded': 0,
    'rendered': 0,
    'total': 0,
    'paused': false,
    'softwareRenderer': true,
  },
  'prefs': <String, dynamic>{
    'replayRate': 0.25,
    'lidar': '192.168.1.100',
    'wifi': true,
  },
  'selectedProjectId': null,
  'selectedProjectName': '',
};

/// Idle status: no points, no session.
Map<String, dynamic> idleStatusJson() => baseStatusJson();

/// Active PCAP replay with points, metrics, replay summary and a segment.
Map<String, dynamic> activePcapStatusJson({
  bool stalled = false,
  bool tracked = true,
  int inputDropped = 0,
  int imuGaps = 0,
  String error = '',
  String sourceName = 'recording.zz',
  double rate = 0.25,
  int processed = 155,
  double milliseconds = 18.2,
  int matches = 155,
  int totalPoints = 1541504,
}) {
  final json = baseStatusJson();
  json
    ..['active'] = true
    ..['hasPoints'] = true
    ..['sourceKind'] = 'pcap'
    ..['sourceName'] = sourceName
    ..['error'] = error
    ..['replay'] = <String, dynamic>{
      'rate': rate,
      'finished': false,
      'failed': false,
      'elapsedSeconds': 3.2,
      'summary': 'PCAP ${rate.toStringAsFixed(2)}× · 回放中 · 3.2 s · 412 包',
    }
    ..['telemetry'] = <String, dynamic>{
      'running': true,
      'tracked': tracked,
      'stalled': stalled,
      'error': '',
      'diagnostics': 'PCAP 回放诊断\n已处理 $processed 帧\n有效匹配 $matches',
      'totalPoints': totalPoints,
      'mapPoints': totalPoints,
      'matches': matches,
      'milliseconds': milliseconds,
      'processed': processed,
      'imuGaps': imuGaps,
      'crcWarnings': 0,
      'previewDropped': 0,
      'session': 3,
      'data': <String, dynamic>{
        'scanSeconds': 18.2,
        'tracked': tracked,
        'processed': processed,
        'inputDropped': inputDropped,
        'imuGaps': imuGaps,
        'position': <double>[1.0, 2.0, 3.0],
      },
    }
    ..['metrics'] = <String, dynamic>{
      'scanSeconds': 18.2,
      'tracked': tracked,
      'processed': processed,
      'inputDropped': inputDropped,
      'imuGaps': imuGaps,
      'position': <double>[1.0, 2.0, 3.0],
    }
    ..['trajectory'] = <String, dynamic>{
      'available': true,
      'count': processed,
      'lastTime': 18.2,
      'status': '轨迹 $processed 个位姿 · 已记录路程 42.10 m',
    }
    ..['map'] = <String, dynamic>{
      'legend':
          'Z 高度 · -4.46 ~ 37.91 m · 已载入 ${_thousands(totalPoints)} / ${_thousands(totalPoints)} 点',
      'loaded': totalPoints,
      'rendered': totalPoints,
      'total': totalPoints,
      'paused': false,
      'softwareRenderer': true,
    }
    ..['segment'] = segmentJson();
  return json;
}

/// Archive status: idle viewing of a saved segment; metrics use trajectory.
Map<String, dynamic> archiveStatusJson() {
  final json = activePcapStatusJson();
  json
    ..['active'] = false
    ..['archive'] = true
    ..['sourceKind'] = 'archive'
    ..['sourceName'] = 'recording.zz'
    ..['replay'] = null
    ..['trajectory'] = <String, dynamic>{
      'available': true,
      'count': 155,
      'lastTime': 18.2,
      'status': '轨迹 155 个位姿 · 已记录路程 42.10 m',
    }
    ..['segment'] = segmentJson(current: true, canOpen: false);
  return json;
}

Map<String, dynamic> segmentJson({
  String projectId = 'project-1',
  String projectName = 'A 区设备间巡检',
  String segmentId = 'segment-1',
  String source = 'recording.zz',
  String kind = 'pcap',
  String engine = 'fastlio2',
  String state = 'complete',
  String? stateLabel,
  int created = 1770000000000,
  bool hasMap = true,
  bool hasRaw = true,
  bool hasQuality = true,
  bool canOpen = false,
  bool canRerun = false,
  bool current = false,
}) => <String, dynamic>{
  'projectId': projectId,
  'projectName': projectName,
  'segmentId': segmentId,
  'id': segmentId,
  'source': source,
  'kind': kind,
  'engine': engine,
  'state': state,
  if (stateLabel != null) 'stateLabel': stateLabel,
  'created': created,
  'hasMap': hasMap,
  'hasRaw': hasRaw,
  'hasQuality': hasQuality,
  'canOpen': canOpen,
  'canRerun': canRerun,
  'current': current,
};

/// Project list with two projects and several segments in different states.
ProjectListData sampleProjects() {
  return ProjectListData.fromJson(<String, dynamic>{
    'ok': true,
    'selectedProjectId': 'project-1',
    'projects': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'project-1',
        'name': 'A 区设备间巡检',
        'created': 1770000000000,
        'segments': <Map<String, dynamic>>[
          segmentJson(
            segmentId: 'segment-complete',
            source: 'recording.zz',
            state: 'complete',
            created: 1770000200000,
            current: true,
          ),
          segmentJson(
            segmentId: 'segment-interrupted',
            source: 'corridor-b.zz',
            state: 'interrupted',
            created: 1770000100000,
            hasQuality: false,
            canOpen: true,
          ),
        ],
      },
      <String, dynamic>{
        'id': 'project-2',
        'name': 'B 区仓库巡检测试',
        'created': 1769990000000,
        'segments': <Map<String, dynamic>>[
          segmentJson(
            projectId: 'project-2',
            projectName: 'B 区仓库巡检测试',
            segmentId: 'segment-failed',
            source: 'warehouse.zz',
            state: 'failed',
            created: 1769990500000,
            hasMap: false,
            hasRaw: false,
            hasQuality: false,
          ),
        ],
      },
    ],
  });
}

/// Sample quality events for the current segment.
List<Map<String, dynamic>> sampleQualityEventsJson() => <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'event',
    'reason': 'imuGaps +1 · tracking_lost',
    'wallTimeMs': 1770000300000,
    'telemetry': <String, dynamic>{
      'scanSeconds': 18.2,
      'tracked': false,
      'pointReceived': 1541504,
      'imuReceived': 91234,
      'invalid': 2,
      'outOfOrder': 1,
      'reordered': 1,
      'pointDuplicatePackets': 0,
      'imuDuplicateTimestamps': 0,
      'crcWarnings': 1,
      'imuGaps': 1,
      'inputDropped': 0,
      'recordingDropped': 0,
      'previewDropped': 3,
      'totalPoints': 1541504,
      'position': <double>[1.25, -2.5, 0.5],
    },
  },
  <String, dynamic>{
    'type': 'event',
    'reason': 'tracking_acquired',
    'wallTimeMs': 1770000290000,
    'telemetry': <String, dynamic>{
      'scanSeconds': 17.8,
      'tracked': true,
      'pointReceived': 1500000,
      'imuReceived': 90000,
      'inputDropped': 0,
      'imuGaps': 0,
      'position': <double>[0.0, 0.0, 0.0],
    },
  },
  <String, dynamic>{
    'type': 'sample',
    'reason': '',
    'wallTimeMs': 1770000280000,
    'telemetry': <String, dynamic>{
      'tracked': true,
      'pointReceived': 1400000,
      'imuReceived': 85000,
    },
  },
];

List<QualityEvent> sampleQualityEvents() =>
    sampleQualityEventsJson().map(QualityEvent.fromJson).toList();

String _thousands(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
