import 'status.dart';

/// Where tapping the status pill should navigate.
enum StatusDestination { quality, diagnostics }

/// Result of applying the contract's status-label precedence rules.
class StatusDescriptor {
  const StatusDescriptor({
    required this.label,
    required this.warn,
    this.destination = StatusDestination.diagnostics,
  });

  /// Chinese pill text (e.g. "跟踪中", "IMU 间隙 9", "处理失败").
  final String label;

  /// Warning tone (amber pill) vs. normal mint/neutral tone.
  final bool warn;

  /// Page opened when the pill is tapped: warn states go to the quality log
  /// when a segment is available, failures and normal states go to
  /// diagnostics.
  final StatusDestination destination;

  @override
  bool operator ==(Object other) =>
      other is StatusDescriptor &&
      other.label == label &&
      other.warn == warn &&
      other.destination == destination;

  @override
  int get hashCode => Object.hash(label, warn, destination);

  @override
  String toString() => 'StatusDescriptor($label, warn: $warn)';
}

/// Pure status-label logic, exactly following the bridge contract's order:
///
/// 1. importing → 正在导入
/// 2. error / telemetry.error / replay failed → 处理失败 (warn)
/// 3. active && stalled → 数据中断 (warn)
/// 4. hasPoints && tracked == false && processed > 0 →
///    暂未跟踪 (active) / 末帧未跟踪 (warn)
/// 5. inputDropped > 0 → 处理丢弃 N (warn)
/// 6. !active && imuGaps > 0 → IMU 间隙 N (warn)
/// 7. !active && segment.state in (failed, interrupted) → 分段失败/分段中断 (warn)
/// 8. !active && archive → 工程已打开
/// 9. !active && hasPoints → 已停止 / 分段已保存
/// 10. active && tracked → 合成演示 (demo) / 跟踪中
/// 11. active → 初始化中
/// 12. otherwise → engine name
///
/// The counters come from `status.metrics` (`status.metrics ?? telemetry.data`),
/// matching the original Android app for archive sessions.
StatusDescriptor describeStatus(TrailStatus status) {
  final metrics = status.metrics;
  final dropped = metrics.inputDropped;
  final tracked = metrics.tracked ?? false;
  final knownTracking = metrics.hasTracked && metrics.processed > 0;
  final segment = status.segment;

  if (status.importProgress != null) {
    return const StatusDescriptor(label: '正在导入', warn: false);
  }
  if (status.hasFailure) {
    return const StatusDescriptor(label: '处理失败', warn: true);
  }
  if (status.active && status.telemetry.stalled) {
    return const StatusDescriptor(
      label: '数据中断',
      warn: true,
      destination: StatusDestination.quality,
    );
  }
  if (status.hasPoints && knownTracking && !tracked) {
    return StatusDescriptor(
      label: status.active ? '暂未跟踪' : '末帧未跟踪',
      warn: true,
      destination: StatusDestination.quality,
    );
  }
  if (dropped > 0) {
    return StatusDescriptor(
      label: '处理丢弃 $dropped',
      warn: true,
      destination: StatusDestination.quality,
    );
  }
  if (!status.active && metrics.imuGaps > 0) {
    return StatusDescriptor(
      label: 'IMU 间隙 ${metrics.imuGaps}',
      warn: true,
      destination: StatusDestination.quality,
    );
  }
  if (!status.active &&
      segment != null &&
      (segment.state == 'failed' || segment.state == 'interrupted')) {
    return StatusDescriptor(
      label: segment.state == 'failed' ? '分段失败' : '分段中断',
      warn: true,
      destination: StatusDestination.quality,
    );
  }
  if (!status.active && status.archive) {
    return const StatusDescriptor(label: '工程已打开', warn: false);
  }
  if (!status.active && status.hasPoints) {
    return StatusDescriptor(
      label: segment == null ? '已停止' : '分段已保存',
      warn: false,
    );
  }
  if (status.active && status.telemetry.tracked) {
    return StatusDescriptor(label: status.isDemo ? '合成演示' : '跟踪中', warn: false);
  }
  if (status.active) {
    return const StatusDescriptor(label: '初始化中', warn: false);
  }
  final engine = status.engineName.trim();
  return StatusDescriptor(
    label: engine.isNotEmpty ? engine : '就绪',
    warn: false,
  );
}
