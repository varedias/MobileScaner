import 'dart:async';

import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import 'live_controls.dart';
import 'live_hud.dart';
import 'live_widgets.dart';

/// Fullscreen floating control panel — active state (starting / capturing /
/// stopping, live, archive or replay).
///
/// Everything the operator needs while the canvas owns the screen:
///  * replay progress block (replay only) / metrics strip (control-* keys while
///    the right rail keeps the canonical live-metric-* keys) / elapsed + task name;
///  * prominent amber 停止并保存 PCD / 停止并保存录包 (disabled with progress
///    labels while starting / stopping);
///  * compact secondary actions: 状态 · 显示 · 适配 · 退出全屏.
///
/// Scrolls inside the right-docked overlay at 800×360 / 1.3× text; at
/// 2400×1080 (~914×411 logical) and 1280×720 everything fits without scrolling.
class LiveActiveControlPanel extends StatelessWidget {
  const LiveActiveControlPanel({
    super.key,
    required this.task,
    required this.onStop,
    required this.onStatus,
    required this.onDisplay,
    required this.onFit,
    required this.onExitFullscreen,
  });

  final MappingTaskController task;
  final VoidCallback onStop;
  final VoidCallback onStatus;
  final VoidCallback onDisplay;
  final VoidCallback onFit;
  final VoidCallback onExitFullscreen;

  @override
  Widget build(BuildContext context) {
    final canStop = liveCanStop(task);
    return SingleChildScrollView(
      key: const ValueKey<String>('live-control-scroll'),
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (task.isReplay) ...<Widget>[
            LiveReplayBlock(task: task),
            // On-the-fly playback speed — ONLY while the replay is actively
            // capturing (hidden while starting / stopping / terminal, and for
            // live/archive tasks).
            if (task.phase == TaskPhase.capturing) ...<Widget>[
              const SizedBox(height: 6),
              ReplaySpeedRow(
                keyPrefix: 'live-control-speed-',
                selected: task.replaySpeed,
                onSelected: (speed) => unawaited(task.setReplaySpeed(speed)),
              ),
            ],
            const SizedBox(height: 8),
          ],
          LiveMetricsStrip(task: task, keyPrefix: 'control-'),
          const SizedBox(height: 7),
          LiveSessionLine(task: task),
          // 跟随位姿 — live-mapping tasks only (real capture + replay); hidden
          // for 保存录包 archive tasks. Default ON: camera follows the current
          // pose with a local ~5m near-field view; OFF = global overview.
          if (task.mode == CaptureOutputMode.liveMapping) ...<Widget>[
            const SizedBox(height: 5),
            FollowPoseRow(
              following: task.followPose,
              onChanged: task.setFollowPose,
            ),
          ],
          const SizedBox(height: 8),
          LiveActionButton(
            key: const ValueKey<String>('live-stop'),
            label: liveStopLabel(task),
            icon: liveStopIcon(task),
            warning: true,
            height: 44,
            onPressed: canStop ? onStop : null,
          ),
          const SizedBox(height: 10),
          ControlActions(
            onStatus: onStatus,
            onDisplay: onDisplay,
            onFit: onFit,
            onExitFullscreen: onExitFullscreen,
          ),
        ],
      ),
    );
  }
}

/// Fullscreen floating control panel — terminal state after the result overlay
/// was dismissed (or when it could not be shown): compact outcome + metrics,
/// then the action set (再次建图/再次录包/重试, 查看地图/查看文件, 切换模式, 状态,
/// 显示, 适配, 退出全屏). No 导入测试 (replay starts from 文件 → 回放测试) and no
/// 回放速度 row (speed is only adjustable while playback is active). No prose.
class LiveTerminalControlPanel extends StatelessWidget {
  const LiveTerminalControlPanel({
    super.key,
    required this.task,
    required this.onAgain,
    required this.onOpen,
    required this.onChangeMode,
    required this.onStatus,
    required this.onDisplay,
    required this.onFit,
    required this.onExitFullscreen,
  });

  final MappingTaskController task;
  final VoidCallback onAgain;
  final VoidCallback? onOpen;
  final VoidCallback onChangeMode;
  final VoidCallback onStatus;
  final VoidCallback onDisplay;
  final VoidCallback onFit;
  final VoidCallback onExitFullscreen;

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

    return SingleChildScrollView(
      key: const ValueKey<String>('live-control-scroll'),
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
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
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: PtColors.info,
              ),
            ),
          ],
          const SizedBox(height: 8),
          LiveMetricsStrip(task: task, keyPrefix: 'control-'),
          const SizedBox(height: 7),
          LiveSessionLine(task: task),
          // Terminal live-mapping task: switch between 跟随位姿 (约5m local) and
          // the 全局 overview to inspect the whole map. Hidden for archive.
          if (task.mode == CaptureOutputMode.liveMapping) ...<Widget>[
            const SizedBox(height: 5),
            FollowPoseRow(
              following: task.followPose,
              onChanged: task.setFollowPose,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: LiveActionButton(
                  key: const ValueKey<String>('live-dock-again'),
                  label: againLabel,
                  icon: failed
                      ? Icons.refresh_rounded
                      : (live
                            ? Icons.restart_alt_rounded
                            : Icons.fiber_manual_record_rounded),
                  warning: failed,
                  height: 42,
                  onPressed: onAgain,
                ),
              ),
              if (onOpen != null) ...<Widget>[
                const SizedBox(width: 8),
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
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: LivePillButton(
              key: const ValueKey<String>('live-dock-change-mode'),
              label: '切换模式',
              icon: Icons.swap_horiz_rounded,
              onTap: onChangeMode,
            ),
          ),
          const SizedBox(height: 8),
          ControlActions(
            onStatus: onStatus,
            onDisplay: onDisplay,
            onFit: onFit,
            onExitFullscreen: onExitFullscreen,
          ),
        ],
      ),
    );
  }
}

/// Compact secondary action row of the fullscreen control panel:
/// 状态 · 显示 · 适配 · 退出全屏. Wraps into two rows when needed (1.3×).
class ControlActions extends StatelessWidget {
  const ControlActions({
    super.key,
    required this.onStatus,
    required this.onDisplay,
    required this.onFit,
    required this.onExitFullscreen,
  });

  final VoidCallback onStatus;
  final VoidCallback onDisplay;
  final VoidCallback onFit;
  final VoidCallback onExitFullscreen;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: const ValueKey<String>('live-control-actions'),
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        LivePillButton(
          key: const ValueKey<String>('live-control-status'),
          label: '状态',
          icon: Icons.article_outlined,
          semanticLabel: '打开任务状态面板',
          onTap: onStatus,
        ),
        LivePillButton(
          key: const ValueKey<String>('live-control-display'),
          label: '显示',
          icon: Icons.tune_rounded,
          semanticLabel: '打开显示设置',
          onTap: onDisplay,
        ),
        LivePillButton(
          key: const ValueKey<String>('live-control-fit'),
          label: '适配',
          icon: Icons.center_focus_strong_rounded,
          semanticLabel: '适配视角：重置相机并将旋转中心归零',
          onTap: onFit,
        ),
        LivePillButton(
          key: const ValueKey<String>('live-exit-fullscreen'),
          label: '退出全屏',
          icon: Icons.fullscreen_exit_rounded,
          semanticLabel: '退出全屏，显示标签栏和侧边控制面板',
          onTap: onExitFullscreen,
        ),
      ],
    );
  }
}
