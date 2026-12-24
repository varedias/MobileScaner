import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import 'live_widgets.dart';

/// Left control card shown while a task is starting / capturing / stopping:
///
///  * status pill (`task.statusLabel`: 实时建图中 / 回放建图中 / 录包中) + 状态;
///  * engine chip (live mode; informational while active) or 保存录包 badge;
///  * replay block while `task.isReplay`: `回放测试 · <file>` + `sent / total 包`
///    progress from `task.replayStatus` (waiting-for-radar is hidden then);
///  * three metrics — live: 注册点数 / `<matchLabel>` / 单帧耗时;
///    archive: 点云包 / IMU 包 / 采集大小; `—` before data;
///  * elapsed + task base name, optional short 等待数据 chip;
///  * pinned amber stop button (`停止并保存 PCD` / `停止并保存录包`).
///
/// The upper part scrolls when the 1.3× text scale or a short 800×360 window
/// needs more room; the stop button always stays visible at the bottom.
class LiveHud extends StatelessWidget {
  const LiveHud({
    super.key,
    required this.task,
    required this.onStatusTap,
    required this.onEngineTap,
    required this.onStop,
  });

  final MappingTaskController task;
  final VoidCallback onStatusTap;
  final VoidCallback onEngineTap;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final phase = task.phase;
    final replay = task.isReplay;
    final stopping = phase == TaskPhase.stopping;
    final starting = phase == TaskPhase.starting;

    final LiveTone tone;
    if (phase == TaskPhase.failed) {
      tone = LiveTone.warn;
    } else if (phase == TaskPhase.completed) {
      tone = LiveTone.success;
    } else if (task.isActive) {
      tone = LiveTone.active;
    } else {
      tone = LiveTone.neutral;
    }

    final String stopLabel;
    final IconData stopIcon;
    if (stopping) {
      stopLabel = '正在收尾并保存…';
      stopIcon = Icons.hourglass_top_rounded;
    } else if (starting) {
      stopLabel = '准备中…';
      stopIcon = Icons.hourglass_empty_rounded;
    } else if (live) {
      stopLabel = '停止并保存 PCD';
      stopIcon = Icons.stop_circle_outlined;
    } else {
      stopLabel = '停止并保存录包';
      stopIcon = Icons.stop_circle_outlined;
    }
    final canStop = task.canStop && !stopping && !starting;

    final upper = <Widget>[
      Row(
        children: <Widget>[
          Flexible(
            child: LiveStatusPill(label: task.statusLabel, tone: tone),
          ),
          const Spacer(),
          const SizedBox(width: 6),
          LivePillButton(
            key: const ValueKey<String>('live-status-button'),
            label: '状态',
            icon: Icons.article_outlined,
            semanticLabel: '打开任务状态面板',
            onTap: onStatusTap,
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          if (live)
            Flexible(
              child: EngineChipButton(
                name: task.engineName,
                matchLabel: task.matchLabel,
                enabled: !task.isActive,
                onTap: onEngineTap,
              ),
            )
          else
            const LiveModeBadge(
              label: '保存录包',
              icon: Icons.fiber_manual_record_rounded,
            ),
        ],
      ),
      if (replay) ...<Widget>[
        const SizedBox(height: 8),
        _ReplayBlock(task: task),
      ],
      const SizedBox(height: 8),
      _LiveMetrics(task: task),
      const SizedBox(height: 7),
      _SessionLine(task: task),
      if (task.waitingForRadar) ...<Widget>[
        const SizedBox(height: 6),
        const _WaitingChip(),
      ],
    ];

    return Container(
      key: const ValueKey<String>('live-hud-panel'),
      decoration: liveCardDecoration(),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey<String>('live-hud-scroll'),
              physics: const ClampingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: upper,
              ),
            ),
          ),
          const SizedBox(height: 8),
          LiveActionButton(
            key: const ValueKey<String>('live-stop'),
            label: stopLabel,
            icon: stopIcon,
            warning: true,
            height: 44,
            onPressed: canStop ? onStop : null,
          ),
        ],
      ),
    );
  }
}

/// Compact `等待数据` state while live capture has no radar packets yet.
/// Hidden for replay (`task.waitingForRadar` is already false then).
class _WaitingChip extends StatelessWidget {
  const _WaitingChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('live-waiting-radar'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F9FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFBAE6FD)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.hourglass_top_rounded, size: 13, color: PtColors.info),
          SizedBox(width: 5),
          Flexible(
            child: Text(
              '等待数据',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: PtColors.info,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Replay progress block: `回放测试 · <file>` and `sent / total 包` + bar.
class _ReplayBlock extends StatelessWidget {
  const _ReplayBlock({required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    final status = task.replayStatus;
    final total = status.total;
    final sent = status.sent;
    final progress = total > 0
        ? (sent / total).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final file = task.replayFileName ?? '';
    return Container(
      key: const ValueKey<String>('live-replay-block'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F8FC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: PtColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.replay_rounded,
                size: 13,
                color: PtColors.accent,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '回放测试 · $file',
                  key: const ValueKey<String>('live-replay-indicator'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                    color: PtColors.textSoft,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    backgroundColor: const Color(0xFFE2E8F0),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$sent / $total 包',
                key: const ValueKey<String>('live-replay-progress'),
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: PtColors.muted,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Elapsed clock + task base name (`L_<timestamp>_H`).
class _SessionLine extends StatelessWidget {
  const _SessionLine({required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    final base = task.baseName?.trim();
    final hasBase = base != null && base.isNotEmpty;
    return Row(
      key: const ValueKey<String>('live-hud-session'),
      children: <Widget>[
        const Icon(Icons.schedule_rounded, size: 13, color: PtColors.muted),
        const SizedBox(width: 5),
        Text(
          formatClock(task.elapsed),
          key: const ValueKey<String>('live-hud-elapsed'),
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            height: 1.25,
            color: PtColors.textSoft,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        if (hasBase) ...<Widget>[
          const SizedBox(width: 6),
          const Text(
            '·',
            style: TextStyle(fontSize: 11.5, color: PtColors.faint),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              base,
              key: const ValueKey<String>('live-hud-base-name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                height: 1.25,
                color: PtColors.muted,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Three live metrics / capture counters, with `—` placeholders until data
/// arrives.
class _LiveMetrics extends StatelessWidget {
  const _LiveMetrics({required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final String labelA;
    final String labelB;
    final String labelC;
    final String valueA;
    final String valueB;
    final String valueC;
    if (live) {
      final t = task.telemetry;
      final hasTelemetry =
          t.running ||
          t.totalPoints > 0 ||
          t.matches > 0 ||
          t.milliseconds > 0 ||
          t.processed > 0 ||
          t.pointAccepted > 0 ||
          t.pointSilenceMs > 0 ||
          t.imuSilenceMs > 0;
      labelA = '注册点数';
      labelB = task.matchLabel;
      labelC = '单帧耗时';
      valueA = hasTelemetry ? formatThousands(t.totalPoints) : '—';
      valueB = hasTelemetry ? formatThousands(t.matches) : '—';
      valueC = hasTelemetry ? formatMilliseconds(t.milliseconds) : '—';
    } else {
      final s = task.stats;
      final hasStats = s.totalPackets > 0 || s.totalBytes > 0;
      labelA = '点云包';
      labelB = 'IMU 包';
      labelC = '采集大小';
      valueA = hasStats ? formatThousands(s.pointPackets) : '—';
      valueB = hasStats ? formatThousands(s.imuPackets) : '—';
      valueC = hasStats ? formatBytes(s.totalBytes) : '—';
    }
    return Container(
      key: const ValueKey<String>('live-metrics-card'),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFEEF2F6)),
      ),
      padding: const EdgeInsets.fromLTRB(9, 6, 7, 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 13,
            child: _MetricCell(
              label: labelA,
              value: valueA,
              valueKey: const ValueKey<String>('live-metric-a'),
            ),
          ),
          Expanded(
            flex: 10,
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _MetricCell(
                label: labelB,
                value: valueB,
                valueKey: const ValueKey<String>('live-metric-b'),
              ),
            ),
          ),
          Expanded(
            flex: 10,
            child: Padding(
              padding: const EdgeInsets.only(left: 6),
              child: _MetricCell(
                label: labelC,
                value: valueC,
                valueKey: const ValueKey<String>('live-metric-c'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricCell extends StatelessWidget {
  const _MetricCell({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: PtText.metricLabel.copyWith(fontSize: 10.5),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            key: valueKey,
            maxLines: 1,
            style: PtText.metricValue.copyWith(fontSize: 19),
          ),
        ),
      ],
    );
  }
}
