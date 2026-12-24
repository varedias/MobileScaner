import 'json_utils.dart';
import 'telemetry_data.dart';

/// One row from the segment's quality log (`quality.events[]`).
class QualityEvent {
  const QualityEvent({
    required this.type,
    required this.reason,
    required this.wallTimeMs,
    required this.telemetry,
  });

  /// `event` or `sample`.
  final String type;

  /// Raw reason string, e.g. `imuGaps +1 · tracking_lost`.
  final String reason;

  /// Wall-clock timestamp in milliseconds since epoch.
  final int wallTimeMs;

  /// Telemetry snapshot captured with the event (counts, scan time, position).
  final TelemetryData telemetry;

  DateTime get wallTime =>
      DateTime.fromMillisecondsSinceEpoch(wallTimeMs, isUtc: false);

  bool get isSample => type == 'sample';

  factory QualityEvent.fromJson(Object? value) {
    final json = jsonMap(value);
    return QualityEvent(
      type: jsonString(json['type'], fallback: 'event'),
      reason: jsonString(json['reason']),
      wallTimeMs: jsonInt(json['wallTimeMs']),
      telemetry: TelemetryData.fromJson(json['telemetry']),
    );
  }
}
