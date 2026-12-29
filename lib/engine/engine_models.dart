/// Value objects exchanged with the native mapping bridge (`pointtrail/mapping`).
///
/// The Flutter side never talks to the native runtime directly: [MappingTaskController]
/// owns the lifecycle and the native layer only executes "start / stop / snapshot / status".
library;

import 'dart:typed_data';

int _int(Object? value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

double _double(Object? value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

bool _bool(Object? value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value == 'true' || value == '1';
  return fallback;
}

String _string(Object? value, [String fallback = '']) =>
    value == null ? fallback : value.toString();

Map<String, Object?> _map(Object? value) =>
    value is Map ? value.cast<String, Object?>() : const <String, Object?>{};

/// One SLAM engine advertised by the native runtime.
class EngineInfo {
  const EngineInfo({
    required this.id,
    required this.name,
    this.description = '',
    this.matchLabel = '有效匹配',
  });

  final String id;
  final String name;
  final String description;
  final String matchLabel;

  factory EngineInfo.fromJson(Object? raw) {
    final json = _map(raw);
    return EngineInfo(
      id: _string(json['id']).trim(),
      name: _string(json['name']).trim(),
      description: _string(json['description']).trim(),
      matchLabel: _string(json['matchLabel'], '有效匹配').trim().isEmpty
          ? '有效匹配'
          : _string(json['matchLabel']).trim(),
    );
  }

  @override
  bool operator ==(Object other) => other is EngineInfo && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Bootstrap payload of the mapping bridge.
class MappingBootstrap {
  const MappingBootstrap({
    required this.engines,
    required this.engineId,
    required this.cacheDir,
    required this.filesDir,
    required this.externalFilesDir,
    required this.version,
    required this.build,
    this.defaultPointPort = 56311,
    this.defaultImuPort = 56411,
  });

  final List<EngineInfo> engines;
  final String engineId;
  final String cacheDir;
  final String filesDir;
  final String externalFilesDir;
  final String version;
  final int build;
  final int defaultPointPort;
  final int defaultImuPort;

  factory MappingBootstrap.fromJson(Object? raw) {
    final json = _map(raw);
    final engines = <EngineInfo>[];
    final rawEngines = json['engines'];
    if (rawEngines is List) {
      for (final item in rawEngines) {
        final engine = EngineInfo.fromJson(item);
        if (engine.id.isNotEmpty) engines.add(engine);
      }
    }
    return MappingBootstrap(
      engines: List<EngineInfo>.unmodifiable(engines),
      engineId: _string(json['engineId']).trim(),
      cacheDir: _string(json['cacheDir']).trim(),
      filesDir: _string(json['filesDir']).trim(),
      externalFilesDir: _string(json['externalFilesDir']).trim(),
      version: _string(json['version'], '0.26.0').trim(),
      build: _int(json['build']),
      defaultPointPort: _int(json['defaultPointPort'], 56311),
      defaultImuPort: _int(json['defaultImuPort'], 56411),
    );
  }
}

/// Live SLAM telemetry from `NativeBridge.telemetry()` (see native/src/runtime.cpp).
class MappingTelemetry {
  const MappingTelemetry({
    this.running = false,
    this.tracked = false,
    this.stalled = false,
    this.error = '',
    this.status = '',
    this.engineId = '',
    this.totalPoints = 0,
    this.mapPoints = 0,
    this.matches = 0,
    this.processed = 0,
    this.milliseconds = 0,
    this.scanSeconds = 0,
    this.inputDropped = 0,
    this.overRangePoints = 0,
    this.unsupportedFarPoints = 0,
    this.invalidInputPoints = 0,
    this.queuedScans = 0,
    this.previewDropped = 0,
    this.pointAccepted = 0,
    this.imuAccepted = 0,
    this.pointReceived = 0,
    this.imuReceived = 0,
    this.receivedPayloadBytes = 0,
    this.invalid = 0,
    this.outOfOrder = 0,
    this.reordered = 0,
    this.pendingPackets = 0,
    this.imuGaps = 0,
    this.crcWarnings = 0,
    this.pointSilenceMs = 0,
    this.imuSilenceMs = 0,
    this.session = 0,
    this.position = const <double>[0, 0, 0],
    this.orientation = const <double>[],
    this.gravityWorld = const <double>[],
    this.gravityValid = false,
  });

  static const MappingTelemetry idle = MappingTelemetry();

  final bool running;
  final bool tracked;
  final bool stalled;
  final String error;
  final String status;
  final String engineId;

  /// Full registered cloud size (preview). This is the number exported to PCD.
  final int totalPoints;

  /// Points in the engine's internal map.
  final int mapPoints;

  /// Effective scan-registration matches (engine specific label).
  final int matches;
  final int processed;
  final double milliseconds;
  final double scanSeconds;

  /// Scans dropped before the engine (bounded input queue). Some loss is allowed.
  final int inputDropped;

  /// Sensor-domain point returns rejected before any SLAM engine:
  /// [overRangePoints] beyond the 70 m limits, [unsupportedFarPoints]
  /// isolated returns in 40–70 m, and [invalidInputPoints] non-finite entries.
  /// This is point filtering, not packet/scans dropping.
  final int overRangePoints;
  final int unsupportedFarPoints;
  final int invalidInputPoints;
  int get filteredPoints =>
      overRangePoints + unsupportedFarPoints + invalidInputPoints;
  final int queuedScans;
  final int previewDropped;

  /// Raw packets accepted by the runtime vs received by the acquisition layer.
  final int pointAccepted;
  final int imuAccepted;
  final int pointReceived;
  final int imuReceived;
  final int receivedPayloadBytes;
  final int invalid;
  final int outOfOrder;
  final int reordered;
  final int pendingPackets;
  final int imuGaps;
  final int crcWarnings;
  final int pointSilenceMs;
  final int imuSilenceMs;
  final int session;
  final List<double> position;

  /// 0.25: body(IMU) → world attitude `[qx,qy,qz,qw]` from the latest SLAM
  /// result; empty when the native bridge is old / has no result yet.
  final List<double> orientation;

  /// 0.25: world-frame gravity acceleration `[gx,gy,gz]` (m/s², pointing down);
  /// zero/empty when unavailable. Never assume a fixed axis for old data.
  final List<double> gravityWorld;
  final bool gravityValid;

  /// True when this telemetry snapshot carries a usable 4-component attitude
  /// and valid world gravity.
  bool get hasPoseAttitudeAndGravity {
    if (!tracked || !gravityValid) return false;
    if (orientation.length < 4 || gravityWorld.length < 3) return false;
    for (final v in orientation) {
      if (!v.isFinite) return false;
    }
    for (final v in gravityWorld) {
      if (!v.isFinite) return false;
    }
    return true;
  }

  bool get hasPoints => totalPoints > 0;
  bool get hasError => error.trim().isNotEmpty;
  bool get isReceivingData => pointSilenceMs < 3000 && imuSilenceMs < 3000;

  factory MappingTelemetry.fromJson(Object? raw) {
    final json = _map(raw);
    final rawPosition = json['position'];
    final position = <double>[];
    if (rawPosition is List) {
      for (final value in rawPosition) {
        position.add(_double(value));
      }
    }
    List<double> doubles(Object? raw) {
      final out = <double>[];
      if (raw is List) {
        for (final value in raw) {
          out.add(_double(value));
        }
      }
      return out;
    }

    final gravityRaw = doubles(json['gravityWorld']);
    final gravityValidRaw = json['gravityValid'];
    final gravityValid = gravityValidRaw is bool
        ? gravityValidRaw
        : (gravityRaw.length == 3 &&
              gravityRaw.every((v) => v.isFinite) &&
              gravityRaw[0] * gravityRaw[0] +
                      gravityRaw[1] * gravityRaw[1] +
                      gravityRaw[2] * gravityRaw[2] >
                  0.25);
    return MappingTelemetry(
      running: _bool(json['running']),
      tracked: _bool(json['tracked']),
      stalled: _bool(json['stalled']),
      error: _string(json['error']),
      status: _string(json['status']),
      engineId: _string(json['engineId']),
      totalPoints: _int(json['totalPoints']),
      mapPoints: _int(json['mapPoints']),
      matches: _int(json['matches']),
      processed: _int(json['processed']),
      milliseconds: _double(json['milliseconds']),
      scanSeconds: _double(json['scanSeconds']),
      inputDropped: _int(json['inputDropped']),
      overRangePoints: _int(json['overRangePoints']),
      unsupportedFarPoints: _int(json['unsupportedFarPoints']),
      invalidInputPoints: _int(json['invalidInputPoints']),
      queuedScans: _int(json['queuedScans']),
      previewDropped: _int(json['previewDropped']),
      pointAccepted: _int(json['pointAccepted']),
      imuAccepted: _int(json['imuAccepted']),
      pointReceived: _int(json['pointReceived']),
      imuReceived: _int(json['imuReceived']),
      receivedPayloadBytes: _int(json['receivedPayloadBytes']),
      invalid: _int(json['invalid']),
      outOfOrder: _int(json['outOfOrder']),
      reordered: _int(json['reordered']),
      pendingPackets: _int(json['pendingPackets']),
      imuGaps: _int(json['imuGaps']),
      crcWarnings: _int(json['crcWarnings']),
      pointSilenceMs: _int(json['pointSilenceMs']),
      imuSilenceMs: _int(json['imuSilenceMs']),
      session: _int(json['session']),
      position: List<double>.unmodifiable(position),
      orientation: List<double>.unmodifiable(doubles(json['orientation'])),
      gravityWorld: List<double>.unmodifiable(gravityRaw),
      gravityValid: gravityValid,
    );
  }
}

/// Reply of `status`: whether a mapping task is active plus the latest telemetry.
/// State of the optional in-app PCAP replay used by the "import test" flow.
///
/// The replay sends raw recorded Mid-360 payloads back into the device's radar
/// loopback ports, so it exercises the exact same Capture receiver → SLAM →
/// shared viewer path as a live sensor (no special-case algorithm code).
class ReplayStatus {
  const ReplayStatus({
    this.running = false,
    this.finished = false,
    this.error = '',
    this.sent = 0,
    this.total = 0,
    this.pointSent = 0,
    this.imuSent = 0,
    this.speed = 0.5,
  });

  static const ReplayStatus idle = ReplayStatus();

  final bool running;
  final bool finished;
  final String error;
  final int sent;
  final int total;
  final int pointSent;
  final int imuSent;
  final double speed;

  bool get hasError => error.trim().isNotEmpty;

  factory ReplayStatus.fromJson(Object? raw) {
    final json = _map(raw);
    return ReplayStatus(
      running: _bool(json['running']),
      finished: _bool(json['finished']),
      error: _string(json['error']).trim(),
      sent: _int(json['sent']),
      total: _int(json['total']),
      pointSent: _int(json['pointSent']),
      imuSent: _int(json['imuSent']),
      speed: _double(json['speed'], 0.5),
    );
  }
}

/// One incremental chunk of the native live-preview cloud.
///
/// Sent by `MappingBridge.readPreviewChunk` (raw Map, not JSON) so the
/// 16-byte-per-point [bytes] payload is transferred without base64 expansion.
/// `session`/`revision` identify the preview timeline; when either changes the
/// client restarts from `begin == 0`.
class PreviewChunk {
  PreviewChunk({
    this.session = 0,
    this.sequence = 0,
    this.count = 0,
    this.revision = 0,
    this.begin = 0,
    this.total = 0,
    Uint8List? bytes,
  }) : bytes = bytes ?? Uint8List(0);

  static final PreviewChunk empty = PreviewChunk();

  final int session;
  final int sequence;
  final int count;
  final int revision;
  final int begin;
  final int total;
  final Uint8List bytes;

  bool get isEmpty => count <= 0 || bytes.length < count * 16;

  factory PreviewChunk.fromMap(Map<Object?, Object?> raw) {
    final rawBytes = raw['points'];
    Uint8List bytes;
    if (rawBytes is Uint8List) {
      bytes = rawBytes;
    } else if (rawBytes is List) {
      bytes = Uint8List.fromList(rawBytes.whereType<int>().toList());
    } else {
      bytes = Uint8List(0);
    }
    return PreviewChunk(
      session: _int(raw['session'], -1),
      sequence: _int(raw['sequence']),
      count: _int(raw['count']),
      revision: _int(raw['revision'], -1),
      begin: _int(raw['begin']),
      total: _int(raw['total']),
      bytes: bytes,
    );
  }
}

class MappingStatus {
  const MappingStatus({
    this.active = false,
    this.engineId = '',
    this.telemetry = MappingTelemetry.idle,
    this.replay = ReplayStatus.idle,
  });

  final bool active;
  final String engineId;
  final MappingTelemetry telemetry;
  final ReplayStatus replay;

  factory MappingStatus.fromJson(Object? raw) {
    final json = _map(raw);
    return MappingStatus(
      active: _bool(json['active']),
      engineId: _string(json['engineId']),
      telemetry: MappingTelemetry.fromJson(json['telemetry']),
      replay: ReplayStatus.fromJson(json['replay']),
    );
  }
}

/// Result of stopping the native pipeline and saving the final map PCD.
class MappingStopResult {
  const MappingStopResult({
    required this.saved,
    required this.pcdPath,
    required this.bytes,
    required this.telemetry,
  });

  final bool saved;
  final String pcdPath;
  final int bytes;
  final MappingTelemetry telemetry;

  factory MappingStopResult.fromJson(Object? raw) {
    final json = _map(raw);
    return MappingStopResult(
      saved: _bool(json['saved']),
      pcdPath: _string(json['pcdPath']),
      bytes: _int(json['bytes']),
      telemetry: MappingTelemetry.fromJson(json['telemetry']),
    );
  }
}

/// Result of a silent live-viewer snapshot.
class MappingSnapshot {
  const MappingSnapshot({required this.path, required this.bytes});

  final String path;
  final int bytes;

  factory MappingSnapshot.fromJson(Object? raw) {
    final json = _map(raw);
    return MappingSnapshot(
      path: _string(json['path']),
      bytes: _int(json['bytes']),
    );
  }
}
