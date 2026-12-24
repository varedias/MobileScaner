import 'dart:async';

import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import 'live_hud.dart';
import 'live_widgets.dart';

/// Fullscreen floating 控制 panel — active state (starting / capturing /
/// stopping; live, archive or replay). **Controls only, zero data** (v0.24):
/// no metrics / elapsed / task name / replay progress readouts — those live in
/// the 状态 overlay and the right 数据 rail.
///
///  * replay speed chips (replay only, while actively capturing);
///  * 跟随位姿 + 视野模式 chips (live-mapping only; hidden for archive);
///  * amber 停止并保存 PCD / 停止并保存录包 (disabled with progress labels while
///    starting / stopping);
///  * secondary actions: 状态 · 显示 · 适配. 退出全屏 is now a standalone
///    top-left floating button (`live-exit-fullscreen`), never in this panel.
class LiveActiveControlPanel extends StatelessWidget {
  const LiveActiveControlPanel({
    super.key,
    required this.task,
    required this.onStop,
    required this.onStatus,
    required this.onDisplay,
    required this.onFit,
  });

  final MappingTaskController task;
  final VoidCallback onStop;
  final VoidCallback onStatus;
  final VoidCallback onDisplay;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final canStop = liveCanStop(task);
    final live = task.mode == CaptureOutputMode.liveMapping;
    return SingleChildScrollView(
      key: const ValueKey<String>('live-control-scroll'),
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (task.isReplay) ...<Widget>[
            // On-the-fly playback speed — ONLY while the replay is actively
            // capturing (hidden while starting / stopping / terminal, and for
            // live/archive tasks).
            if (task.phase == TaskPhase.capturing) ...<Widget>[
              ReplaySpeedRow(
                keyPrefix: 'live-control-speed-',
                selected: task.replaySpeed,
                onSelected: (speed) => unawaited(task.setReplaySpeed(speed)),
              ),
              const SizedBox(height: 8),
            ],
          ],
          // 跟随位姿 + 视野模式 (室内 1m / 标准 5m / 室外 10m) — live-mapping
          // tasks only (real capture + replay); hidden for 保存录包 archive.
          if (live) ...<Widget>[
            FollowControls(task: task),
            const SizedBox(height: 8),
          ],
          LiveActionButton(
            key: const ValueKey<String>('live-stop'),
            label: liveStopLabel(task),
            icon: liveStopIcon(task),
            warning: true,
            height: 44,
            onPressed: canStop ? onStop : null,
          ),
          const SizedBox(height: 8),
          ControlActions(
            onStatus: onStatus,
            onDisplay: onDisplay,
            onFit: onFit,
          ),
        ],
      ),
    );
  }
}

/// Fullscreen floating 控制 panel — terminal state after the result overlay
/// was dismissed (or when it could not be shown). **Controls only, zero data**
/// (v0.24): no 建图完成 title / filename / result note / metrics / session —
/// the result card, 状态 overlay and 数据 rail carry the readouts.
///
/// Actions: 再次建图/再次录包/重试 (`live-dock-again`), 查看地图/查看文件
/// (`live-dock-open`), 切换模式 (`live-dock-change-mode`), 状态 · 显示 · 适配;
/// live-mapping tasks also get 跟随位姿 + 视野模式 chips. 退出全屏 is a
/// standalone top-left floating button, never inside this panel.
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
  });

  final MappingTaskController task;
  final VoidCallback onAgain;
  final VoidCallback? onOpen;
  final VoidCallback onChangeMode;
  final VoidCallback onStatus;
  final VoidCallback onDisplay;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final failed = task.phase == TaskPhase.failed;
    final againLabel = failed ? '重试' : (live ? '再次建图' : '再次录包');
    final openLabel = live ? '查看地图' : '查看文件';

    return SingleChildScrollView(
      key: const ValueKey<String>('live-control-scroll'),
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (live) ...<Widget>[
            // Terminal live-mapping task: switch between 跟随位姿 (local range)
            // and the 全局 overview, and pick 室内 1m / 标准 5m / 室外 10m.
            FollowControls(task: task),
            const SizedBox(height: 10),
          ],
          Row(
            children: <Widget>[
              Expanded(
                child: KeyedSubtree(
                  key: const ValueKey<String>('live-again'),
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
              ),
              if (onOpen != null) ...<Widget>[
                const SizedBox(width: 8),
                KeyedSubtree(
                  key: const ValueKey<String>('live-view-map'),
                  child: LiveActionButton(
                    key: const ValueKey<String>('live-dock-open'),
                    label: openLabel,
                    icon: live ? Icons.map_outlined : Icons.folder_open_rounded,
                    outline: true,
                    height: 42,
                    expand: false,
                    onPressed: onOpen,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: KeyedSubtree(
              key: const ValueKey<String>('live-switch-mode'),
              child: LivePillButton(
                key: const ValueKey<String>('live-dock-change-mode'),
                label: '切换模式',
                icon: Icons.swap_horiz_rounded,
                onTap: onChangeMode,
              ),
            ),
          ),
          const SizedBox(height: 8),
          ControlActions(
            onStatus: onStatus,
            onDisplay: onDisplay,
            onFit: onFit,
          ),
        ],
      ),
    );
  }
}

/// Compact secondary action row of the fullscreen control panel:
/// 状态 · 显示 · 适配. (退出全屏 is a standalone top-left button now.)
///
/// Alias keys for integration/tests: `live-open-status` wraps
/// `live-control-status`, `live-open-display` wraps `live-control-display`.
class ControlActions extends StatelessWidget {
  const ControlActions({
    super.key,
    required this.onStatus,
    required this.onDisplay,
    required this.onFit,
  });

  final VoidCallback onStatus;
  final VoidCallback onDisplay;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: const ValueKey<String>('live-control-actions'),
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        KeyedSubtree(
          key: const ValueKey<String>('live-open-status'),
          child: LivePillButton(
            key: const ValueKey<String>('live-control-status'),
            label: '状态',
            icon: Icons.article_outlined,
            semanticLabel: '打开任务状态面板',
            onTap: onStatus,
          ),
        ),
        KeyedSubtree(
          key: const ValueKey<String>('live-open-display'),
          child: LivePillButton(
            key: const ValueKey<String>('live-control-display'),
            label: '显示',
            icon: Icons.tune_rounded,
            semanticLabel: '打开显示设置',
            onTap: onDisplay,
          ),
        ),
        LivePillButton(
          key: const ValueKey<String>('live-control-fit'),
          label: '适配',
          icon: Icons.center_focus_strong_rounded,
          semanticLabel: '适配视角：重置相机并将旋转中心归零',
          onTap: onFit,
        ),
      ],
    );
  }
}
