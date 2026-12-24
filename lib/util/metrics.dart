import '../models/status.dart';
import 'formatters.dart';

/// One column of the HUD metrics card.
class MetricReading {
  const MetricReading({required this.label, required this.value});

  final String label;
  final String value;

  @override
  bool operator ==(Object other) =>
      other is MetricReading && other.label == label && other.value == value;

  @override
  int get hashCode => Object.hash(label, value);

  @override
  String toString() => '$label: $value';
}

/// Builds the three HUD metric columns for [status].
///
/// * Live/demo/PCAP: 注册点数 / `<engine matchLabel>` / 单帧耗时 (ms)
/// * Archive (`status.archive`): 注册点数 / 有效位姿 / 最近有效 (s)
///
/// Idle values are rendered as an em dash ("—"). Integers use thousands
/// separators. [engineMatchLabel] is only a fallback when the status itself
/// does not carry a `matchLabel`.
List<MetricReading> metricsForStatus(
  TrailStatus status, {
  String? engineMatchLabel,
}) {
  final hasPoints = status.hasPoints;
  final registered = hasPoints
      ? formatThousands(status.telemetry.totalPoints)
      : '—';

  if (status.archive) {
    final trajectory = status.trajectory;
    return <MetricReading>[
      MetricReading(label: '注册点数', value: registered),
      MetricReading(
        label: '有效位姿',
        value: trajectory.available ? formatThousands(trajectory.count) : '—',
      ),
      MetricReading(
        label: '最近有效',
        value: trajectory.available ? formatSeconds(trajectory.lastTime) : '—',
      ),
    ];
  }

  final matchLabel = status.matchLabel.trim().isNotEmpty
      ? status.matchLabel.trim()
      : (engineMatchLabel?.trim().isNotEmpty ?? false
            ? engineMatchLabel!.trim()
            : '有效匹配');
  final matches = status.telemetry.matches;
  final milliseconds = status.telemetry.milliseconds;
  return <MetricReading>[
    MetricReading(label: '注册点数', value: registered),
    MetricReading(
      label: matchLabel,
      value: hasPoints && matches >= 0 ? formatThousands(matches) : '—',
    ),
    MetricReading(
      label: '单帧耗时',
      value: hasPoints ? formatMilliseconds(milliseconds) : '—',
    ),
  ];
}
