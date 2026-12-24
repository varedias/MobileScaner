import 'dart:convert';

import 'json_utils.dart';
import 'labels.dart';
import 'prefs.dart';
import 'replay.dart';
import 'segment.dart';
import 'telemetry_data.dart';

/// Top-level `status.telemetry` object.
class Telemetry {
  const Telemetry({
    this.running = false,
    this.tracked = false,
    this.stalled = false,
    this.error = '',
    this.diagnostics = '',
    this.totalPoints = 0,
    this.mapPoints = 0,
    this.matches = -1,
    this.milliseconds = 0.0,
    this.processed = 0,
    this.imuGaps = 0,
    this.crcWarnings = 0,
    this.previewDropped = 0,
    this.session = 0,
    this.raw = const <String, dynamic>{},
    this.rawData = const TelemetryData(),
  });

  final bool running;
  final bool tracked;
  final bool stalled;
  final String error;
  final String diagnostics;

  /// Registered points (whole map).
  final int totalPoints;

  /// Points currently rendered / in the main cloud, when reported.
  final int mapPoints;

  /// Matches for the current frame; `-1` when not reported.
  final int matches;

  /// Per-frame processing time in milliseconds.
  final double milliseconds;
  final int processed;
  final int imuGaps;
  final int crcWarnings;
  final int previewDropped;
  final int session;

  /// Original `telemetry` JSON map.
  final Map<String, dynamic> raw;

  /// `telemetry.data` (raw native telemetry).
  final TelemetryData rawData;

  factory Telemetry.fromJson(Object? value) {
    final json = jsonMap(value);
    return Telemetry(
      running: jsonBool(json['running']),
      tracked: jsonBool(json['tracked']),
      stalled: jsonBool(json['stalled']),
      error: jsonString(json['error']),
      diagnostics: jsonString(json['diagnostics']),
      totalPoints: jsonInt(json['totalPoints']),
      mapPoints: jsonInt(json['mapPoints']),
      matches: jsonIntOrNull(json['matches']) ?? -1,
      milliseconds: jsonDouble(json['milliseconds']),
      processed: jsonInt(json['processed']),
      imuGaps: jsonInt(json['imuGaps']),
      crcWarnings: jsonInt(json['crcWarnings']),
      previewDropped: jsonInt(json['previewDropped']),
      session: jsonInt(json['session']),
      raw: json,
      rawData: TelemetryData.fromJson(json['data']),
    );
  }
}

/// `status.trajectory` — pose count and last valid timestamp.
class TrajectoryInfo {
  const TrajectoryInfo({
    this.available = false,
    this.count = 0,
    this.lastTime = 0.0,
    this.status = '',
  });

  final bool available;
  final int count;

  /// Scan time of the most recent valid pose, in seconds.
  final double lastTime;

  /// Human summary (e.g. "轨迹 155 个位姿 · 已记录路程 42.10 m").
  final String status;

  factory TrajectoryInfo.fromJson(Object? value) {
    final json = jsonMap(value);
    final count = jsonInt(json['count']);
    return TrajectoryInfo(
      available: jsonBool(json['available'], fallback: count > 0),
      count: count,
      lastTime: jsonDouble(json['lastTime']),
      status: jsonString(json['status']),
    );
  }
}

/// `status.map` — preview/render state and the native legend text.
class MapInfo {
  const MapInfo({
    this.legend = '',
    this.loaded = 0,
    this.rendered = 0,
    this.total = 0,
    this.paused = false,
    this.softwareRenderer = false,
  });

  final String legend;
  final int loaded;
  final int rendered;
  final int total;
  final bool paused;
  final bool softwareRenderer;

  factory MapInfo.fromJson(Object? value) {
    final json = jsonMap(value);
    return MapInfo(
      legend: jsonString(json['legend']),
      loaded: jsonInt(json['loaded']),
      rendered: jsonInt(json['rendered']),
      total: jsonInt(json['total']),
      paused: jsonBool(json['paused']),
      softwareRenderer: jsonBool(json['softwareRenderer']),
    );
  }
}

/// One `status` snapshot, decoded defensively from the bridge JSON.
class TrailStatus {
  const TrailStatus({
    this.engineId = '',
    this.engineName = '',
    this.matchLabel = '有效匹配',
    this.active = false,
    this.busy = false,
    this.hasPoints = false,
    this.archive = false,
    this.sourceKind = '',
    this.sourceName = '',
    this.error = '',
    this.importProgress,
    this.telemetry = const Telemetry(),
    this.metrics = const TelemetryData(),
    this.replay,
    this.segment,
    this.trajectory = const TrajectoryInfo(),
    this.map = const MapInfo(),
    this.prefs = const Prefs(),
    this.selectedProjectId,
    this.selectedProjectName = '',
    this.fingerprint = '',
  });

  final String engineId;
  final String engineName;

  /// Label for the matches metric (e.g. "有效匹配").
  final String matchLabel;

  final bool active;
  final bool busy;
  final bool hasPoints;
  final bool archive;
  final String sourceKind;
  final String sourceName;

  /// Merged session / telemetry error from the native side.
  final String error;

  /// Import progress label while reading/importing a PCAP, else `null`.
  ///
  /// The contract sends a plain string such as "正在读取 · 12.3 / 68.3 MB".
  /// Numeric / map shapes are accepted defensively and converted to a label.
  final String? importProgress;

  final Telemetry telemetry;

  /// Effective metrics object (`status.metrics ?? telemetry.data`) used for
  /// status labels, quality captions and the archive summary.
  final TelemetryData metrics;

  final ReplayInfo? replay;
  final SegmentInfo? segment;
  final TrajectoryInfo trajectory;
  final MapInfo map;
  final Prefs prefs;
  final String? selectedProjectId;
  final String selectedProjectName;

  /// Stable canonical JSON of the raw snapshot; the controller uses it to skip
  /// rebuilds when two consecutive polls return identical state.
  final String fingerprint;

  bool get isImporting => importProgress != null;

  bool get isDemo => sourceKind == 'demo';
  bool get isLive => sourceKind == 'live';
  bool get isPcap => sourceKind == 'pcap';

  /// True when a failure is reported by any of the three failure channels.
  bool get hasFailure =>
      error.trim().isNotEmpty ||
      telemetry.error.trim().isNotEmpty ||
      (replay?.failed ?? false);

  /// Idle/empty state: nothing to show yet and no import in progress.
  bool get isIdleEmpty =>
      !active && !hasPoints && importProgress == null && !archive;

  /// Human label for the current source (e.g. "本地录包").
  String get sourceKindLabelText => sourceKindLabel(sourceKind);

  /// Short source summary, e.g. "本地录包 · recording.zz".
  String get sourceSummary {
    final kind = sourceKindLabel(sourceKind);
    final name = sourceName.trim();
    if (name.isEmpty) return kind;
    return '$kind · $name';
  }

  /// Parses a `status` result map. Never throws on missing/malformed fields.
  factory TrailStatus.fromJson(Object? value) {
    final json = jsonMap(value);
    final telemetry = Telemetry.fromJson(json['telemetry']);
    final metricsRaw = json['metrics'] is Map
        ? json['metrics']
        : telemetry.rawData.raw;
    final metrics = TelemetryData.fromJson(metricsRaw);
    final replayRaw = json['replay'];
    final segmentRaw = json['segment'];
    final selectedProjectId = jsonString(json['selectedProjectId']).trim();
    final matchLabel = jsonString(json['matchLabel']).trim();
    final engineName = jsonString(json['engineName']).trim();

    return TrailStatus(
      engineId: jsonString(json['engineId']),
      engineName: engineName.isNotEmpty ? engineName : 'SLAM 引擎',
      matchLabel: matchLabel.isNotEmpty ? matchLabel : '有效匹配',
      active: jsonBool(json['active']),
      busy: jsonBool(json['busy']),
      hasPoints: jsonBool(
        json['hasPoints'],
        fallback: telemetry.totalPoints > 0,
      ),
      archive: jsonBool(json['archive']),
      sourceKind: jsonString(json['sourceKind']),
      sourceName: jsonString(json['sourceName']),
      error: jsonString(json['error']),
      importProgress: _parseImportProgress(json['importProgress']),
      telemetry: telemetry,
      metrics: metrics,
      replay: replayRaw is Map ? ReplayInfo.fromJson(replayRaw) : null,
      segment: segmentRaw is Map ? SegmentInfo.fromJson(segmentRaw) : null,
      trajectory: TrajectoryInfo.fromJson(json['trajectory']),
      map: MapInfo.fromJson(json['map']),
      prefs: Prefs.fromJson(json['prefs']),
      selectedProjectId: selectedProjectId.isEmpty ? null : selectedProjectId,
      selectedProjectName: jsonString(json['selectedProjectName']),
      fingerprint: jsonEncode(json),
    );
  }
}

/// Normalises `importProgress` to a display label (or `null`).
///
/// The bridge sends `null` or a plain String label. Numbers and maps are
/// accepted defensively so a future/older native build still renders a
/// sensible banner.
String? _parseImportProgress(Object? value) {
  if (value == null) return null;
  if (value is String) {
    final text = value.trim();
    return text.isEmpty ? null : text.replaceAll('\n', ' ');
  }
  if (value is num) {
    if (!value.isFinite) return '正在导入…';
    if (value >= 0 && value <= 1) {
      return '正在导入 · ${(value * 100).round()}%';
    }
    if (value > 1 && value <= 100) return '正在导入 · ${value.round()}%';
    return '正在导入…';
  }
  if (value is Map) {
    final map = jsonMap(value);
    for (final key in const <String>['label', 'message', 'text', 'name']) {
      final label = jsonString(map[key]).trim();
      if (label.isNotEmpty) return label.replaceAll('\n', ' ');
    }
    final read =
        jsonDoubleOrNull(map['read']) ??
        jsonDoubleOrNull(map['readBytes']) ??
        jsonDoubleOrNull(map['bytesRead']) ??
        jsonDoubleOrNull(map['done']);
    final total =
        jsonDoubleOrNull(map['total']) ??
        jsonDoubleOrNull(map['totalBytes']) ??
        jsonDoubleOrNull(map['size']);
    if (read != null && total != null && total > 0) {
      final percent = (read / total * 100).clamp(0, 100).round();
      return '正在导入 · $percent%';
    }
    final progress =
        jsonDoubleOrNull(map['fraction']) ??
        jsonDoubleOrNull(map['progress']) ??
        jsonDoubleOrNull(map['percent']);
    if (progress != null) {
      final percent = progress <= 1
          ? (progress * 100).round()
          : progress.round();
      return '正在导入 · ${percent.clamp(0, 100)}%';
    }
    return '正在导入…';
  }
  if (value == true) return '正在导入…';
  return null;
}
