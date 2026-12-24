import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import 'live_controls.dart';
import 'live_widgets.dart';

/// Compact, Capture-style result card shown when a task reaches a terminal
/// state (auto-opened, non-modal; the page centers it as a dialog-like white
/// card and the uncovered map stays tappable).
///
/// Fits without scrolling on 2400×1080 (~914×411 logical) and 1280×720:
///  * file name + elapsed inline, one-line output path;
///  * failure: red error strip + partial-save note;
///  * three key metrics in a horizontal strip
///    (live: 注册点数 / `<matchLabel>` / 单帧耗时;
///     archive: 点云包 / IMU 包 / 采集大小);
///  * one action row: 再次建图/再次录包/重试 (green primary) + 查看地图/查看文件
///    (outlined blue) + 关闭 (failed variant only). X / back in the overlay
///    header also dismiss.
///
/// No explanatory prose, subtitles or footnotes.
class LiveResultPanel extends StatelessWidget {
  const LiveResultPanel({
    super.key,
    required this.task,
    required this.onPrimary,
    required this.onClose,
    this.onOpenLibrary,
    this.onOpenFiles,
  });

  final MappingTaskController task;

  /// 再次建图 / 再次录包 / 重试 → restart (replay uses `retryReplay`).
  final VoidCallback onPrimary;

  /// 关闭 (failed variant) → dismiss the overlay into the terminal view.
  final VoidCallback onClose;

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

    final tone = failed ? PtColors.warning : PtColors.success;
    final toneSurface = failed
        ? PtColors.warningSurface
        : PtColors.successSurface;
    final toneBorder = failed ? PtColors.warningBorder : PtColors.successBorder;

    return SingleChildScrollView(
      key: const ValueKey<String>('live-result-scroll'),
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: toneSurface,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: toneBorder),
                ),
                child: Icon(
                  failed
                      ? Icons.error_outline_rounded
                      : Icons.check_circle_rounded,
                  size: 19,
                  color: tone,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  file,
                  key: const ValueKey<String>('live-result-file'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: PtColors.text,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '用时 ',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.2,
                  color: PtColors.muted,
                ),
              ),
              Text(
                elapsed,
                key: const ValueKey<String>('live-result-elapsed'),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: PtColors.textSoft,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            outPath.isEmpty ? '未生成' : outPath,
            key: const ValueKey<String>('live-result-path'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              height: 1.3,
              color: PtColors.muted,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          if (error.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: const ValueKey<String>('live-result-error-box'),
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
              decoration: BoxDecoration(
                color: PtColors.dangerSurface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.error_outline_rounded,
                      size: 14,
                      color: PtColors.danger,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      error,
                      key: const ValueKey<String>('live-result-error'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                        color: PtColors.danger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (note.isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                const Icon(
                  Icons.info_outline_rounded,
                  size: 13,
                  color: PtColors.info,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    note,
                    key: const ValueKey<String>('live-result-note'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: PtColors.info,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 9),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 7),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFEEF2F6)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (live) ...<Widget>[
                  Expanded(
                    flex: 13,
                    child: _ResultMetric(
                      label: '注册点数',
                      value: formatThousands(t.totalPoints),
                      valueKey: const ValueKey<String>('live-result-points'),
                    ),
                  ),
                  Expanded(
                    flex: 10,
                    child: _ResultMetric(
                      label: task.matchLabel,
                      value: formatThousands(t.matches),
                      valueKey: const ValueKey<String>('live-result-matches'),
                    ),
                  ),
                  Expanded(
                    flex: 10,
                    child: _ResultMetric(
                      label: '单帧耗时',
                      value: formatMilliseconds(t.milliseconds),
                      valueKey: const ValueKey<String>('live-result-ms'),
                    ),
                  ),
                ] else ...<Widget>[
                  Expanded(
                    flex: 11,
                    child: _ResultMetric(
                      label: '点云包',
                      value: formatThousands(s.pointPackets),
                      valueKey: const ValueKey<String>('live-result-packets'),
                    ),
                  ),
                  Expanded(
                    flex: 10,
                    child: _ResultMetric(
                      label: 'IMU 包',
                      value: formatThousands(s.imuPackets),
                      valueKey: const ValueKey<String>('live-result-imu'),
                    ),
                  ),
                  Expanded(
                    flex: 11,
                    child: _ResultMetric(
                      label: '采集大小',
                      value: formatBytes(s.totalBytes),
                      valueKey: const ValueKey<String>('live-result-bytes'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: LiveActionButton(
                  key: ValueKey<String>(failed ? 'live-retry' : 'live-again'),
                  label: failed ? '重试' : (live ? '再次建图' : '再次录包'),
                  icon: failed
                      ? Icons.refresh_rounded
                      : (live
                            ? Icons.restart_alt_rounded
                            : Icons.fiber_manual_record_rounded),
                  height: 42,
                  onPressed: onPrimary,
                ),
              ),
              if (showOpen) ...<Widget>[
                const SizedBox(width: 8),
                LiveActionButton(
                  key: ValueKey<String>(
                    live ? 'live-open-library' : 'live-open-files',
                  ),
                  label: openLabel,
                  icon: live ? Icons.map_outlined : Icons.folder_open_rounded,
                  outline: true,
                  height: 42,
                  expand: false,
                  onPressed: openCallback,
                ),
              ],
              if (failed) ...<Widget>[
                const SizedBox(width: 8),
                LiveActionButton(
                  key: const ValueKey<String>('live-result-close'),
                  label: '关闭',
                  icon: Icons.close_rounded,
                  outline: true,
                  height: 42,
                  expand: false,
                  onPressed: onClose,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// One metric cell of the compact result strip.
class _ResultMetric extends StatelessWidget {
  const _ResultMetric({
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
            style: PtText.metricValue.copyWith(fontSize: 18),
          ),
        ),
      ],
    );
  }
}
