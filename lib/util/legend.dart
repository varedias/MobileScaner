import '../models/status.dart';
import 'formatters.dart';

/// Text for the small status strip shown above the bottom dock while a
/// session/replay is running.
///
/// Prefers the native replay summary ("PCAP 0.25× · 回放中 · 3.2 s · 412 包"),
/// otherwise composes a concise source + processed-frames line. Returns `null`
/// when there is nothing to show (idle, never replayed).
///
/// (The legend itself is now driven by the embedded Capture PCD viewer — see
/// `lib/capture_viewer/viewer_settings.dart`; the old native VisualSettings
/// legend helpers were removed with the GLES CloudView.)
String? sessionStripText(TrailStatus status) {
  final replay = status.replay;
  if (replay != null) {
    final summary = replay.summary.trim();
    if (summary.isNotEmpty) return summary;
    final state = replay.failed
        ? '回放失败'
        : replay.finished
        ? '回放结束'
        : '回放中';
    return 'PCAP ${formatRate(replay.rate)} · $state · ${formatSeconds(replay.elapsedSeconds)}';
  }
  if (!status.active) return null;
  final frames = '已处理 ${formatThousands(status.telemetry.processed)} 帧';
  final kind = status.isDemo
      ? '合成演示'
      : status.isLive
      ? '实时采集'
      : status.isPcap
      ? 'PCAP 回放'
      : '处理中';
  final name = status.sourceName.trim();
  return name.isEmpty ? '$kind · $frames' : '$kind · $name · $frames';
}
