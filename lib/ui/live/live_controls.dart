import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import '../widgets/pt_buttons.dart';
import 'live_widgets.dart';

/// Bottom dock while a task is active (starting / capturing / stopping):
/// `模式 · 已用时`, capture packet/byte/speed line and the large primary
/// 「停止并保存 PCD」（live）/「停止并保存录包」（archive）button.
///
/// While `stopping` the button is disabled and reads 「正在收尾并保存…」.
/// The dock is compact (single row: info left, button right) on wide screens.
class LiveControls extends StatelessWidget {
  const LiveControls({
    super.key,
    required this.task,
    required this.onStop,
    this.compact = false,
  });

  final MappingTaskController task;
  final VoidCallback onStop;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final phase = task.phase;
    final stopping = phase == TaskPhase.stopping;
    final starting = phase == TaskPhase.starting;
    final canStop = task.canStop && !stopping && !starting;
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
    final modeLine = '${task.mode.label} · ${formatClock(task.elapsed)}';

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: stopping || starting
                    ? PtColors.warning
                    : (live ? PtColors.accent : PtColors.warning),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                modeLine,
                key: const ValueKey<String>('live-dock-mode'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: PtColors.text,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (stopping || starting) ...<Widget>[
              const SizedBox(width: 8),
              Text(
                stopping ? '正在收尾并保存…' : '正在准备采集…',
                key: const ValueKey<String>('live-dock-state'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: PtColors.warningBright,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 5),
        _CaptureStatsLine(task: task, compact: compact),
      ],
    );

    final stopButton = LiveActionButton(
      key: const ValueKey<String>('live-stop'),
      label: stopLabel,
      icon: stopIcon,
      warning: true,
      height: 48,
      expand: !compact,
      onPressed: canStop ? onStop : null,
    );

    return Container(
      key: const ValueKey<String>('live-controls'),
      decoration: liveGlassDecoration(radius: 20),
      padding: EdgeInsets.fromLTRB(12, compact ? 8 : 10, 12, compact ? 8 : 10),
      child: compact
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(child: info),
                const SizedBox(width: 12),
                stopButton,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[info, const SizedBox(height: 8), stopButton],
            ),
    );
  }
}

/// Small capture stats line: packets / bytes / rolling speed (wrapping).
class _CaptureStatsLine extends StatelessWidget {
  const _CaptureStatsLine({required this.task, required this.compact});

  final MappingTaskController task;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = task.stats;
    final items = <String>[
      '点云包 ${formatThousands(s.pointPackets)}',
      'IMU 包 ${formatThousands(s.imuPackets)}',
      formatBytes(s.totalBytes),
      formatBytesPerSecond(task.captureSpeedBytesPerSec),
    ];
    return Wrap(
      key: const ValueKey<String>('live-stats'),
      spacing: compact ? 10 : 9,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        for (var i = 0; i < items.length; i++) ...<Widget>[
          if (i > 0)
            const Text(
              '·',
              style: TextStyle(fontSize: 11, color: PtColors.faint),
            ),
          Text(
            items[i],
            maxLines: 1,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: PtColors.muted,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

/// Compact dock shown in the terminal state after the result panel was
/// dismissed: the final cloud stays inspectable with 适配 / 显示, while the
/// core result actions stay one tap away.
class LiveTerminalDock extends StatelessWidget {
  const LiveTerminalDock({
    super.key,
    required this.task,
    required this.onAgain,
    required this.onOpen,
    required this.onChangeMode,
    this.compact = false,
  });

  final MappingTaskController task;

  /// 再次建图 / 再次录包 / 重试 → clears the result and starts the same mode.
  final VoidCallback onAgain;

  /// 查看地图 / 查看文件; only shown when the host provided a callback.
  final VoidCallback? onOpen;

  /// 切换模式 → `task.clearResult()` back to the idle start card.
  final VoidCallback onChangeMode;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final failed = task.phase == TaskPhase.failed;
    final title = failed ? '任务失败' : (live ? '建图完成' : '录包已保存');
    final againLabel = failed ? '重试' : (live ? '再次建图' : '再次录包');
    final openLabel = live ? '查看地图' : '查看文件';
    final file = taskFileName(task);
    final icon = failed
        ? Icons.error_outline_rounded
        : Icons.check_circle_rounded;
    final tone = failed ? PtColors.warning : PtColors.accent;

    final info = Row(
      children: <Widget>[
        Icon(icon, size: 22, color: tone),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                key: const ValueKey<String>('live-dock-result-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: PtColors.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                file,
                key: const ValueKey<String>('live-dock-result-file'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                  color: PtColors.muted,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: compact ? WrapAlignment.end : WrapAlignment.start,
      children: <Widget>[
        LiveActionButton(
          key: const ValueKey<String>('live-dock-again'),
          label: againLabel,
          icon: failed
              ? Icons.refresh_rounded
              : (live
                    ? Icons.restart_alt_rounded
                    : Icons.fiber_manual_record_rounded),
          height: 42,
          expand: false,
          onPressed: onAgain,
        ),
        if (onOpen != null)
          PtSecondaryButton(
            key: const ValueKey<String>('live-dock-open'),
            label: openLabel,
            icon: live ? Icons.map_outlined : Icons.folder_open_rounded,
            expand: false,
            dense: true,
            height: 42,
            onPressed: onOpen,
          ),
        PtSecondaryButton(
          key: const ValueKey<String>('live-dock-change-mode'),
          label: '切换模式',
          icon: Icons.swap_horiz_rounded,
          expand: false,
          dense: true,
          height: 42,
          onPressed: onChangeMode,
        ),
      ],
    );

    return Container(
      key: const ValueKey<String>('live-terminal-dock'),
      decoration: liveGlassDecoration(radius: 20),
      padding: EdgeInsets.fromLTRB(12, compact ? 8 : 10, 12, compact ? 8 : 10),
      child: compact
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(flex: 4, child: info),
                const SizedBox(width: 10),
                Flexible(flex: 5, child: buttons),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[info, const SizedBox(height: 8), buttons],
            ),
    );
  }
}

/// File name of the task output (last path segment), or a placeholder for a
/// failed task that produced nothing.
String taskFileName(MappingTaskController task) {
  final path = task.outputPath?.trim() ?? '';
  if (path.isNotEmpty) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index < 0 ? normalized : normalized.substring(index + 1);
  }
  // A failed task that saved nothing has no file to name.
  if (task.phase == TaskPhase.failed) return '未生成文件';
  final base = task.baseName?.trim() ?? '';
  if (base.isNotEmpty) {
    return task.mode == CaptureOutputMode.liveMapping
        ? '$base.pcd'
        : '$base.zz';
  }
  return '未生成文件';
}

/// One-line summary of the task outcome shared by the result overlay and the
/// compact terminal dock.
String taskResultSummary(MappingTaskController task) {
  final t = task.telemetry;
  final s = task.stats;
  if (task.mode == CaptureOutputMode.liveMapping) {
    return '注册点数 ${formatThousands(t.totalPoints)} · ${task.matchLabel} '
        '${formatThousands(t.matches)} · 单帧 ${formatMilliseconds(t.milliseconds)}';
  }
  return '点云包 ${formatThousands(s.pointPackets)} · IMU 包 '
      '${formatThousands(s.imuPackets)} · ${formatBytes(s.totalBytes)}';
}
