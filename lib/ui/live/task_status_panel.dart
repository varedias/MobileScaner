import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import '../widgets/panel_widgets.dart';
import 'live_widgets.dart';

/// Scrollable content of the optional floating 「任务状态」 panel.
///
/// Hidden by default; toggled by the HUD's 「状态」 button. Shows the task
/// phase/status, capture packet counters, live SLAM telemetry (live mode only),
/// viewer snapshot info and the output path. The overlay is non-modal — the
/// viewer stays visible around it and a tap on the map / back closes it.
class TaskStatusPanel extends StatelessWidget {
  const TaskStatusPanel({super.key, required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final t = task.telemetry;
    final s = task.stats;
    final v = task.viewer;
    final error = task.error?.trim() ?? '';
    final note = task.resultNote?.trim() ?? '';
    final failed = task.phase == TaskPhase.failed;

    final String trackingLabel;
    if (t.tracked) {
      trackingLabel = t.stalled ? '跟踪中（停滞）' : '跟踪中';
    } else if (t.hasPoints || t.processed > 0 || t.pointAccepted > 0) {
      trackingLabel = '未跟踪';
    } else {
      trackingLabel = '等待数据';
    }
    final snapshotAt = task.lastSnapshotAt;

    return PanelScrollBody(
      scrollKey: const ValueKey<String>('live-status-scroll'),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Row(
            children: <Widget>[
              Flexible(
                child: LiveStatusPill(
                  label: task.statusLabel,
                  tone: failed
                      ? LiveTone.warn
                      : (task.isActive ? LiveTone.active : LiveTone.success),
                ),
              ),
              const Spacer(),
              const SizedBox(width: 8),
              Text(
                'v${task.version} (${task.build})',
                style: const TextStyle(
                  fontSize: 11,
                  color: PtColors.faint,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        PanelSection(
          title: '任务',
          topGap: 12,
          children: <Widget>[
            LiveInfoRow(
              label: '阶段',
              value: task.phase.label,
              valueKey: const ValueKey<String>('live-status-phase'),
            ),
            LiveInfoRow(
              label: '状态',
              value: task.statusLabel,
              valueKey: const ValueKey<String>('live-status-label'),
            ),
            LiveInfoRow(
              label: '已用时',
              value: formatClock(task.elapsed),
              valueKey: const ValueKey<String>('live-status-elapsed'),
            ),
            LiveInfoRow(
              label: '模式',
              value: task.isReplay ? '回放测试' : task.mode.label,
              valueKey: const ValueKey<String>('live-status-mode'),
            ),
            if (task.isReplay)
              LiveInfoRow(
                label: '回放文件',
                value: task.replayFileName ?? '—',
                valueKey: const ValueKey<String>('live-status-replay-file'),
              ),
            LiveInfoRow(
              label: '任务名',
              value: task.baseName ?? '—',
              valueKey: const ValueKey<String>('live-status-base-name'),
            ),
            if (live)
              LiveInfoRow(
                label: '引擎',
                value: task.engineId == null
                    ? task.engineName
                    : '${task.engineName}（${task.engineId}）',
              ),
            if (error.isNotEmpty)
              LiveInfoRow(
                label: '错误',
                value: error,
                valueKey: const ValueKey<String>('live-status-error'),
                warn: true,
              ),
            if (note.isNotEmpty)
              LiveInfoRow(
                label: '备注',
                value: note,
                valueKey: const ValueKey<String>('live-status-note'),
              ),
          ],
        ),
        PanelSection(
          title: '采集',
          children: <Widget>[
            LiveInfoRow(
              label: '点云包',
              value: formatThousands(s.pointPackets),
              valueKey: const ValueKey<String>('live-status-point-packets'),
            ),
            LiveInfoRow(
              label: 'IMU 包',
              value: formatThousands(s.imuPackets),
              valueKey: const ValueKey<String>('live-status-imu-packets'),
            ),
            LiveInfoRow(
              label: '采集字节',
              value: formatBytes(s.totalBytes),
              valueKey: const ValueKey<String>('live-status-bytes'),
            ),
            LiveInfoRow(
              label: '采集速率',
              value: formatBytesPerSecond(task.captureSpeedBytesPerSec),
              valueKey: const ValueKey<String>('live-status-speed'),
            ),
            LiveInfoRow(
              label: '丢弃包',
              value: formatThousands(s.droppedPackets),
              valueKey: const ValueKey<String>('live-status-dropped'),
            ),
          ],
        ),
        if (live)
          PanelSection(
            title: '算法',
            children: <Widget>[
              LiveInfoRow(
                label: '注册点数',
                value: formatThousands(t.totalPoints),
                valueKey: const ValueKey<String>('live-status-registered'),
              ),
              LiveInfoRow(
                label: '地图点',
                value: formatThousands(t.mapPoints),
                valueKey: const ValueKey<String>('live-status-map-points'),
              ),
              LiveInfoRow(
                label: task.matchLabel,
                value: formatThousands(t.matches),
                valueKey: const ValueKey<String>('live-status-matches'),
              ),
              LiveInfoRow(
                label: '单帧耗时',
                value: formatMilliseconds(t.milliseconds),
                valueKey: const ValueKey<String>('live-status-ms'),
              ),
              LiveInfoRow(
                label: '已处理扫描',
                value: formatThousands(t.processed),
                valueKey: const ValueKey<String>('live-status-processed'),
              ),
              LiveInfoRow(
                label: '排队扫描',
                value: formatThousands(t.queuedScans),
                valueKey: const ValueKey<String>('live-status-queued'),
              ),
              LiveInfoRow(
                label: '输入丢弃',
                value: formatThousands(t.inputDropped),
                valueKey: const ValueKey<String>('live-status-input-dropped'),
              ),
              LiveInfoRow(
                label: '回波过滤',
                value: formatThousands(t.filteredPoints),
                valueKey: const ValueKey<String>('live-status-filtered'),
              ),
              LiveInfoRow(
                label: '无效 / 乱序',
                value:
                    '${formatThousands(t.invalid)} / '
                    '${formatThousands(t.outOfOrder)}',
                valueKey: const ValueKey<String>('live-status-invalid'),
              ),
              LiveInfoRow(
                label: '跟踪状态',
                value: trackingLabel,
                valueKey: const ValueKey<String>('live-status-tracked'),
              ),
              LiveInfoRow(
                label: '点云静默',
                value: '${formatThousands(t.pointSilenceMs)} ms',
                valueKey: const ValueKey<String>('live-status-point-silence'),
              ),
              LiveInfoRow(
                label: 'IMU 静默',
                value: '${formatThousands(t.imuSilenceMs)} ms',
                valueKey: const ValueKey<String>('live-status-imu-silence'),
              ),
            ],
          ),
        PanelSection(
          title: '查看',
          children: <Widget>[
            LiveInfoRow(
              label: '点云密度',
              value: v.settings.density.chipLabel,
              valueKey: const ValueKey<String>('live-status-density'),
            ),
            LiveInfoRow(
              label: '显示点数',
              value: formatThousands(v.displayPointCount),
              valueKey: const ValueKey<String>('live-status-display-points'),
            ),
            LiveInfoRow(
              label: '提交点数',
              value: formatThousands(v.submittedPointCount),
              valueKey: const ValueKey<String>('live-status-render-points'),
            ),
            LiveInfoRow(
              label: '最近快照',
              value: snapshotAt == null ? '—' : formatLocalTime(snapshotAt),
              valueKey: const ValueKey<String>('live-status-snapshot-time'),
            ),
            LiveInfoRow(
              label: '快照点数',
              value: task.lastSnapshotPoints > 0
                  ? formatThousands(task.lastSnapshotPoints)
                  : '—',
              valueKey: const ValueKey<String>('live-status-snapshot-points'),
            ),
            if (v.hasSelection)
              LiveInfoRow(
                label: '选区筛选',
                value:
                    '显示 ${formatThousands(v.selectedCount)} / '
                    '${formatThousands(v.displayPointCount)} 点',
                valueKey: const ValueKey<String>('live-status-selection'),
              ),
          ],
        ),
        PanelSection(
          title: '输出',
          children: <Widget>[
            LiveInfoRow(
              label: '输出路径',
              value: task.outputPath ?? '—',
              valueKey: const ValueKey<String>('live-status-output'),
            ),
            LiveInfoRow(
              label: '输出目录',
              value: task.outputDirectory ?? '—',
              valueKey: const ValueKey<String>('live-status-output-dir'),
            ),
          ],
        ),
      ],
    );
  }
}
