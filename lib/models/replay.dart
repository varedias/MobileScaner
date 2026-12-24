import 'json_utils.dart';

/// `status.replay` — PCAP replay state (non-null while a replay is attached).
class ReplayInfo {
  const ReplayInfo({
    this.rate = 0.25,
    this.finished = false,
    this.failed = false,
    this.elapsedSeconds = 0.0,
    this.summary = '',
  });

  /// Current replay speed (0.10–10.00).
  final double rate;
  final bool finished;
  final bool failed;

  /// Replay elapsed seconds.
  final double elapsedSeconds;

  /// Native summary, e.g. "PCAP 0.25× · 回放中 · 3.2 s · 412 包".
  final String summary;

  bool get isRunning => !finished && !failed;

  factory ReplayInfo.fromJson(Object? value) {
    final json = jsonMap(value);
    return ReplayInfo(
      rate: jsonDouble(json['rate'], fallback: 0.25),
      finished: jsonBool(json['finished']),
      failed: jsonBool(json['failed']),
      elapsedSeconds: jsonDouble(json['elapsedSeconds']),
      summary: jsonString(json['summary']),
    );
  }
}
