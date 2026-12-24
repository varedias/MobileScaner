import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import '../widgets/pt_buttons.dart';
import 'live_controls.dart';
import 'live_widgets.dart';

/// Title of the result overlay / terminal state:
/// 「建图完成」 (live completed) · 「录包已保存」 (archive completed) ·
/// 「任务失败」 (failed).
String taskResultTitle(MappingTaskController task) {
  if (task.phase == TaskPhase.failed) return '任务失败';
  return task.mode == CaptureOutputMode.liveMapping ? '建图完成' : '录包已保存';
}

/// Content of the compact, non-modal result overlay shown when a task reaches
/// a terminal state. The overlay title (owned by the page's `OverlayPanel`) is
/// [taskResultTitle]; this widget shows the output file, outcome stats,
/// output path and the next actions.
///
/// Dismissing the overlay (X / back / tapping the uncovered map) reveals the
/// terminal view with the same actions in the compact terminal dock, so the
/// final cloud can be inspected with 适配 / 显示 without losing the result.
class LiveResultPanel extends StatelessWidget {
  const LiveResultPanel({
    super.key,
    required this.task,
    required this.onPrimary,
    this.onOpenLibrary,
    this.onOpenFiles,
  });

  final MappingTaskController task;

  /// 再次建图 / 再次录包 / 重试 → clears the result and starts the same mode.
  final VoidCallback onPrimary;

  /// 查看地图 — only shown for live results when the host provided it.
  final VoidCallback? onOpenLibrary;

  /// 查看文件 — only shown for archive results when the host provided it.
  final VoidCallback? onOpenFiles;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final failed = task.phase == TaskPhase.failed;
    final completed = task.phase == TaskPhase.completed;
    final file = taskFileName(task);
    final error = task.error?.trim() ?? '';
    final note = task.resultNote?.trim() ?? '';
    final t = task.telemetry;
    final s = task.stats;
    final outPath = task.outputPath?.trim() ?? '';
    final openCallback = live ? onOpenLibrary : onOpenFiles;
    final showOpen = openCallback != null && (completed || outPath.isNotEmpty);
    final openLabel = live ? '查看地图' : '查看文件';
    final elapsed = formatClock(task.elapsed);

    final tone = failed ? PtColors.warning : PtColors.accent;
    final toneSurface = failed
        ? PtColors.warningSurface
        : PtColors.accentSurface;
    final toneBorder = failed
        ? PtColors.warningBorder
        : const Color(0xFF234653);

    return SingleChildScrollView(
      key: const ValueKey<String>('live-result-scroll'),
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 16),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: toneSurface,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: toneBorder),
                ),
                child: Icon(
                  failed
                      ? Icons.error_outline_rounded
                      : Icons.check_circle_rounded,
                  size: 23,
                  color: tone,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      file,
                      key: const ValueKey<String>('live-result-file'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: failed ? PtColors.text : PtColors.accent,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      completed
                          ? (live
                                ? '已保存到地图库 · 最终点云已载入查看器'
                                : '已保存到文件库 · classic PCAP 录包')
                          : (failed ? '任务未完成；已尽可能保留已保存的数据' : ''),
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: PtColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (error.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: const Color(0xF23A2A1E),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: PtColors.warningBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.error_outline_rounded,
                      size: 15,
                      color: PtColors.warning,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      error,
                      key: const ValueKey<String>('live-result-error'),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        height: 1.45,
                        color: PtColors.warningBright,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (note.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: PtColors.info,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    note,
                    key: const ValueKey<String>('live-result-note'),
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                      color: PtColors.textSoft,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(11, 4, 11, 5),
            decoration: BoxDecoration(
              color: const Color(0x9908121B),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: const Color(0xFF1E3442)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (live) ...<Widget>[
                  LiveInfoRow(
                    label: '注册点数',
                    value: formatThousands(t.totalPoints),
                    valueKey: const ValueKey<String>('live-result-points'),
                  ),
                  LiveInfoRow(
                    label: task.matchLabel,
                    value: formatThousands(t.matches),
                    valueKey: const ValueKey<String>('live-result-matches'),
                  ),
                  LiveInfoRow(
                    label: '单帧耗时',
                    value: formatMilliseconds(t.milliseconds),
                    valueKey: const ValueKey<String>('live-result-ms'),
                  ),
                ] else ...<Widget>[
                  LiveInfoRow(
                    label: '点云包',
                    value: formatThousands(s.pointPackets),
                    valueKey: const ValueKey<String>('live-result-packets'),
                  ),
                  LiveInfoRow(
                    label: 'IMU 包',
                    value: formatThousands(s.imuPackets),
                    valueKey: const ValueKey<String>('live-result-imu'),
                  ),
                  LiveInfoRow(
                    label: '采集大小',
                    value: formatBytes(s.totalBytes),
                    valueKey: const ValueKey<String>('live-result-bytes'),
                  ),
                ],
                LiveInfoRow(
                  label: '已用时',
                  value: elapsed,
                  valueKey: const ValueKey<String>('live-result-elapsed'),
                ),
                if (outPath.isEmpty)
                  const LiveInfoRow(
                    label: '输出文件',
                    value: '未生成',
                    valueKey: ValueKey<String>('live-result-path'),
                  )
                else
                  LiveInfoRow(
                    label: '输出路径',
                    value: outPath,
                    valueKey: const ValueKey<String>('live-result-path'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          LiveActionButton(
            key: ValueKey<String>(failed ? 'live-retry' : 'live-again'),
            label: failed ? '重试' : (live ? '再次建图' : '再次录包'),
            icon: failed
                ? Icons.refresh_rounded
                : (live
                      ? Icons.restart_alt_rounded
                      : Icons.fiber_manual_record_rounded),
            warning: failed,
            height: 48,
            onPressed: onPrimary,
          ),
          if (showOpen) ...<Widget>[
            const SizedBox(height: 8),
            PtSecondaryButton(
              key: ValueKey<String>(
                live ? 'live-open-library' : 'live-open-files',
              ),
              label: openLabel,
              icon: live ? Icons.map_outlined : Icons.folder_open_rounded,
              expand: true,
              height: 44,
              onPressed: openCallback,
            ),
          ],
          const SizedBox(height: 6),
          const Text(
            '关闭结果后可继续用右侧「适配」「显示」查看最终点云；再次建图会自动开始新任务。',
            style: TextStyle(fontSize: 11, height: 1.4, color: PtColors.faint),
          ),
        ],
      ),
    );
  }
}
