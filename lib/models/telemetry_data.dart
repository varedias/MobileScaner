import 'json_utils.dart';

/// Raw native telemetry (`status.metrics`, `status.telemetry.data` and each
/// quality event's `telemetry`).
///
/// All counters default to `0`, optional values (`scanSeconds`, `tracked`,
/// `position`) stay nullable / empty when absent. [raw] keeps the original map
/// so future fields remain available to diagnostics without a parser change.
class TelemetryData {
  const TelemetryData({
    this.raw = const <String, dynamic>{},
    this.scanSeconds,
    this.tracked,
    this.processed = 0,
    this.inputDropped = 0,
    this.imuGaps = 0,
    this.crcWarnings = 0,
    this.previewDropped = 0,
    this.recordingDropped = 0,
    this.totalPoints = 0,
    this.pointReceived = 0,
    this.imuReceived = 0,
    this.invalid = 0,
    this.outOfOrder = 0,
    this.reordered = 0,
    this.pointDuplicatePackets = 0,
    this.imuDuplicateTimestamps = 0,
    this.recordingFailed = false,
    this.position = const <double>[],
    this.stalled,
  });

  /// Original decoded JSON map.
  final Map<String, dynamic> raw;

  /// Scan time in seconds; `null` when the native side did not report it.
  final double? scanSeconds;

  /// Last reported tracking state; `null` when the key was absent.
  final bool? tracked;

  /// Whether the raw map contained a `tracked` key (known telemetry).
  bool get hasTracked => tracked != null;

  final int processed;
  final int inputDropped;
  final int imuGaps;
  final int crcWarnings;
  final int previewDropped;
  final int recordingDropped;
  final int totalPoints;
  final int pointReceived;
  final int imuReceived;
  final int invalid;
  final int outOfOrder;
  final int reordered;
  final int pointDuplicatePackets;
  final int imuDuplicateTimestamps;
  final bool recordingFailed;

  /// `[x, y, z]` position at the time of the record; empty when absent.
  final List<double> position;

  /// Native stalled flag when reported on the telemetry data object.
  final bool? stalled;

  /// Whether a usable (finite, non-negative) scan time is available.
  ///
  /// Negative values are a native "not available" sentinel and must not be
  /// formatted as a scan time.
  bool get hasScanSeconds =>
      scanSeconds != null && scanSeconds!.isFinite && scanSeconds! >= 0;

  /// Whether a usable XYZ position is available.
  bool get hasPosition => position.length >= 3;

  /// Whether the telemetry contains any non-zero loss counter.
  bool get hasLosses =>
      inputDropped > 0 ||
      recordingDropped > 0 ||
      previewDropped > 0 ||
      crcWarnings > 0 ||
      invalid > 0 ||
      outOfOrder > 0;

  /// True when the raw map carries at least one key.
  bool get isEmpty => raw.isEmpty;

  factory TelemetryData.fromJson(Object? value) {
    final raw = jsonMap(value);
    final scan = jsonDoubleOrNull(raw['scanSeconds']);
    final trackedRaw = raw['tracked'];
    final tracked = trackedRaw == null ? null : jsonBool(trackedRaw);
    return TelemetryData(
      raw: raw,
      scanSeconds: scan,
      tracked: tracked,
      processed: jsonInt(raw['processed']),
      inputDropped: jsonInt(raw['inputDropped']),
      imuGaps: jsonInt(raw['imuGaps']),
      crcWarnings: jsonInt(raw['crcWarnings']),
      previewDropped: jsonInt(raw['previewDropped']),
      recordingDropped: jsonInt(raw['recordingDropped']),
      totalPoints: jsonInt(raw['totalPoints']),
      pointReceived: jsonInt(raw['pointReceived']),
      imuReceived: jsonInt(raw['imuReceived']),
      invalid: jsonInt(raw['invalid']),
      outOfOrder: jsonInt(raw['outOfOrder']),
      reordered: jsonInt(raw['reordered']),
      pointDuplicatePackets: jsonInt(raw['pointDuplicatePackets']),
      imuDuplicateTimestamps: jsonInt(raw['imuDuplicateTimestamps']),
      recordingFailed: jsonBool(raw['recordingFailed']),
      position: jsonDoubleList(raw['position']),
      stalled: raw['stalled'] == null ? null : jsonBool(raw['stalled']),
    );
  }
}
