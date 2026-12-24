import 'dart:async';

import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import 'live_widgets.dart';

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

/// Title of the result overlay / terminal state:
/// 「建图完成」 (live completed) · 「录包已保存」 (archive completed) ·
/// 「任务失败」 (failed).
String taskResultTitle(MappingTaskController task) {
  if (task.phase == TaskPhase.failed) return '任务失败';
  return task.mode == CaptureOutputMode.liveMapping ? '建图完成' : '录包已保存';
}

/// Left control card for the terminal state after the result overlay has been
/// dismissed (or when it could not be shown): compact outcome, clean stat
/// rows, and the next actions (再次建图/再次录包/重试, 查看地图/查看文件, 导入测试,
/// 切换模式). White card, no explanatory prose.
class LiveTerminalDock extends StatelessWidget {
  const LiveTerminalDock({
    super.key,
    required this.task,
    required this.onAgain,
    required this.onOpen,
    required this.onChangeMode,
    required this.onImportTest,
    required this.onStatusTap,
    this.onEnterFullscreen,
    this.importing = false,
  });

  final MappingTaskController task;

  /// 再次建图 / 再次录包 / 重试 → restart (replay uses `retryReplay`).
  final VoidCallback onAgain;

  /// 查看地图 / 查看文件; only shown when the host provided a callback and
  /// there is an output to open.
  final VoidCallback? onOpen;

  /// 切换模式 → `task.clearResult()` back to the idle start card.
  final VoidCallback onChangeMode;

  /// 导入测试 → pick .zz/.pcap and start a replay.
  final VoidCallback onImportTest;
  final VoidCallback onStatusTap;

  /// 全屏 — shown when the host supports fullscreen (AppShell) and the user
  /// pressed 退出全屏 while the task was running / showing a result.
  final VoidCallback? onEnterFullscreen;
  final bool importing;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final failed = task.phase == TaskPhase.failed;
    final title = taskResultTitle(task);
    final againLabel = failed ? '重试' : (live ? '再次建图' : '再次录包');
    final openLabel = live ? '查看地图' : '查看文件';
    final file = taskFileName(task);
    final error = task.error?.trim() ?? '';
    final note = task.resultNote?.trim() ?? '';
    final t = task.telemetry;
    final s = task.stats;
    final elapsed = formatClock(task.elapsed);

    return Container(
      key: const ValueKey<String>('live-terminal-dock'),
      decoration: liveCardDecoration(),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey<String>('live-terminal-scroll'),
              physics: const ClampingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        failed
                            ? Icons.error_outline_rounded
                            : Icons.check_circle_rounded,
                        size: 19,
                        color: failed ? PtColors.warning : PtColors.success,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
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
                      ),
                      if (onEnterFullscreen != null) ...<Widget>[
                        const SizedBox(width: 5),
                        LivePillButton(
                          key: const ValueKey<String>('live-enter-fullscreen'),
                          label: '全屏',
                          icon: Icons.fullscreen_rounded,
                          semanticLabel: '进入全屏',
                          onTap: onEnterFullscreen,
                        ),
                      ],
                      const SizedBox(width: 4),
                      LivePillButton(
                        key: const ValueKey<String>('live-status-button'),
                        label: '状态',
                        icon: Icons.article_outlined,
                        semanticLabel: '打开任务状态面板',
                        onTap: onStatusTap,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    file,
                    key: const ValueKey<String>('live-dock-result-file'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: PtColors.muted,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                  if (error.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    Container(
                      key: const ValueKey<String>('live-dock-result-error-box'),
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                      decoration: BoxDecoration(
                        color: PtColors.dangerSurface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Text(
                        error,
                        key: const ValueKey<String>('live-dock-result-error'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          height: 1.4,
                          color: PtColors.danger,
                        ),
                      ),
                    ),
                  ],
                  if (note.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      note,
                      key: const ValueKey<String>('live-dock-result-note'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                        color: PtColors.info,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  if (live) ...<Widget>[
                    LiveInfoRow(
                      label: '注册点数',
                      value: formatThousands(t.totalPoints),
                      valueKey: const ValueKey<String>('live-dock-points'),
                    ),
                    LiveInfoRow(
                      label: task.matchLabel,
                      value: formatThousands(t.matches),
                      valueKey: const ValueKey<String>('live-dock-matches'),
                    ),
                    LiveInfoRow(
                      label: '单帧耗时',
                      value: formatMilliseconds(t.milliseconds),
                      valueKey: const ValueKey<String>('live-dock-ms'),
                    ),
                  ] else ...<Widget>[
                    LiveInfoRow(
                      label: '点云包',
                      value: formatThousands(s.pointPackets),
                      valueKey: const ValueKey<String>('live-dock-packets'),
                    ),
                    LiveInfoRow(
                      label: 'IMU 包',
                      value: formatThousands(s.imuPackets),
                      valueKey: const ValueKey<String>('live-dock-imu'),
                    ),
                    LiveInfoRow(
                      label: '采集大小',
                      value: formatBytes(s.totalBytes),
                      valueKey: const ValueKey<String>('live-dock-bytes'),
                    ),
                  ],
                  LiveInfoRow(
                    label: '已用时',
                    value: elapsed,
                    valueKey: const ValueKey<String>('live-dock-elapsed'),
                  ),
                  if (task.isReplay) ...<Widget>[
                    const SizedBox(height: 8),
                    // Windowed terminal replay: choose the speed for 再次建图/重试.
                    ReplaySpeedRow(
                      keyPrefix: 'live-dock-speed-',
                      selected: task.replaySpeed,
                      onSelected: (speed) =>
                          unawaited(task.setReplaySpeed(speed)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              LiveActionButton(
                key: const ValueKey<String>('live-dock-again'),
                label: againLabel,
                icon: failed
                    ? Icons.refresh_rounded
                    : (live
                          ? Icons.restart_alt_rounded
                          : Icons.fiber_manual_record_rounded),
                warning: failed,
                height: 42,
                expand: false,
                onPressed: onAgain,
              ),
              if (onOpen != null)
                LiveActionButton(
                  key: const ValueKey<String>('live-dock-open'),
                  label: openLabel,
                  icon: live ? Icons.map_outlined : Icons.folder_open_rounded,
                  outline: true,
                  height: 42,
                  expand: false,
                  onPressed: onOpen,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: LiveActionButton(
                  key: const ValueKey<String>('live-import-test'),
                  label: importing ? '导入中…' : '导入测试',
                  icon: Icons.file_open_outlined,
                  outline: true,
                  height: 36,
                  onPressed: (importing || task.isActive || !task.bootstrapped)
                      ? null
                      : onImportTest,
                ),
              ),
              const SizedBox(width: 6),
              LivePillButton(
                key: const ValueKey<String>('live-dock-change-mode'),
                label: '切换模式',
                icon: Icons.swap_horiz_rounded,
                onTap: onChangeMode,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
