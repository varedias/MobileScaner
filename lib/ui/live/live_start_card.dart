import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../task/mapping_task_controller.dart';
import '../../theme.dart';
import 'live_widgets.dart';

/// Idle card of the live page: choose live mapping or save-archive, pick the
/// SLAM engine (live only), then start the task.
///
/// It is intentionally the only content over the black viewer backdrop while
/// idle — there is no PCAP import here (the map library / files pages handle
/// saved PCAP / `.zz` / `.pcd` inputs).
class LiveStartCard extends StatelessWidget {
  const LiveStartCard({
    super.key,
    required this.task,
    required this.onModeSelected,
    required this.onStart,
    required this.onEngineTap,
    this.compact = false,
  });

  final MappingTaskController task;
  final ValueChanged<CaptureOutputMode> onModeSelected;
  final VoidCallback onStart;
  final VoidCallback onEngineTap;

  /// Short (landscape) layout: slightly tighter paddings/gaps.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final title = live ? '实时采集建图' : '保存录包';
    final description = live
        ? '雷达数据直接进入 SLAM，配准点云实时显示在这里；结束后保存 '
              'L_<采集开始时间>_H.pcd（地图库）。'
        : '仅保存为 .zz 录包（classic PCAP），不启动 SLAM；结束后保存 '
              'L_<采集开始时间>_H.zz（文件库）。';
    final canStart = task.canStart && !task.bootstrapping;

    return Container(
      key: const ValueKey<String>('live-start-card'),
      constraints: const BoxConstraints(maxWidth: 400),
      decoration: liveGlassDecoration(radius: 22, strong: true),
      padding: EdgeInsets.fromLTRB(
        18,
        compact ? 14 : 16,
        18,
        compact ? 14 : 16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF17343E),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: const Color(0xFF234653)),
                ),
                child: Icon(
                  live
                      ? Icons.radar_rounded
                      : Icons.fiber_manual_record_rounded,
                  size: 20,
                  color: PtColors.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  key: const ValueKey<String>('live-start-title'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    letterSpacing: -0.2,
                    color: PtColors.text,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 10 : 12),
          LiveModeSwitch(
            mode: task.mode,
            enabled: !task.isActive,
            onSelected: onModeSelected,
          ),
          SizedBox(height: compact ? 8 : 10),
          Text(
            description,
            key: const ValueKey<String>('live-start-description'),
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              fontWeight: FontWeight.w500,
              color: PtColors.textSoft,
            ),
          ),
          if (live) ...<Widget>[
            SizedBox(height: compact ? 8 : 10),
            Row(
              children: <Widget>[
                const Text(
                  'SLAM 引擎',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: PtColors.muted,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    heightFactor: 1.0,
                    child: EngineChipButton(
                      name: task.engineName,
                      matchLabel: task.matchLabel,
                      enabled: !task.isActive,
                      onTap: onEngineTap,
                    ),
                  ),
                ),
              ],
            ),
          ] else ...<Widget>[
            const SizedBox(height: 8),
            const Row(
              children: <Widget>[
                Icon(Icons.block_rounded, size: 13, color: PtColors.faint),
                SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'SLAM 不启动 · 仅采集落盘为录包',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: PtColors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(height: compact ? 8 : 10),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.only(top: 1.5),
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 13,
                  color: PtColors.faint,
                ),
              ),
              SizedBox(width: 5),
              Expanded(
                child: Text(
                  '采集带缓冲，允许少量丢包；丢包 / 无效计数见「状态」面板。',
                  key: ValueKey<String>('live-start-note'),
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: PtColors.faint,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 10 : 12),
          LiveActionButton(
            key: const ValueKey<String>('live-start'),
            label: live ? '开始建图' : '开始录包',
            icon: live
                ? Icons.play_arrow_rounded
                : Icons.fiber_manual_record_rounded,
            height: compact ? 46 : 50,
            onPressed: canStart ? onStart : null,
          ),
        ],
      ),
    );
  }
}

/// Two-option segmented control: 实时建图 (default) / 保存录包.
class LiveModeSwitch extends StatelessWidget {
  const LiveModeSwitch({
    super.key,
    required this.mode,
    required this.enabled,
    required this.onSelected,
  });

  final CaptureOutputMode mode;
  final bool enabled;
  final ValueChanged<CaptureOutputMode> onSelected;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0A1620),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: PtColors.border),
        ),
        padding: const EdgeInsets.all(3),
        child: Row(
          children: <Widget>[
            Expanded(
              child: _ModeSegment(
                buttonKey: const ValueKey<String>('live-mode-live'),
                label: CaptureOutputMode.liveMapping.label,
                icon: Icons.radar_rounded,
                selected: mode == CaptureOutputMode.liveMapping,
                enabled: enabled,
                onTap: () => onSelected(CaptureOutputMode.liveMapping),
              ),
            ),
            const SizedBox(width: 3),
            Expanded(
              child: _ModeSegment(
                buttonKey: const ValueKey<String>('live-mode-archive'),
                label: CaptureOutputMode.saveArchive.label,
                icon: Icons.fiber_manual_record_rounded,
                selected: mode == CaptureOutputMode.saveArchive,
                enabled: enabled,
                onTap: () => onSelected(CaptureOutputMode.saveArchive),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.buttonKey,
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final Key buttonKey;
  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? PtColors.accent : PtColors.muted;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? const Color(0xFF16363B) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? const Color(0xFF2F6B66) : Colors.transparent,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: buttonKey,
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(icon, size: 14, color: fg),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown while the task controller bootstraps (loading) or after a bootstrap
/// error (with a retry button).
class LiveBootstrapCard extends StatelessWidget {
  const LiveBootstrapCard({
    super.key,
    required this.task,
    required this.onRetry,
  });

  final MappingTaskController task;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final error = task.bootstrapError;
    final hasError = error != null && error.trim().isNotEmpty;
    final busy = task.bootstrapping;
    return Container(
      key: const ValueKey<String>('live-bootstrap-card'),
      constraints: const BoxConstraints(maxWidth: 380),
      decoration: liveGlassDecoration(radius: 22, strong: true),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: hasError
                      ? PtColors.warningSurface
                      : const Color(0xFF17343E),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: hasError
                        ? PtColors.warningBorder
                        : const Color(0xFF234653),
                  ),
                ),
                child: Icon(
                  hasError ? Icons.cloud_off_rounded : Icons.sensors_rounded,
                  size: 21,
                  color: hasError ? PtColors.warning : PtColors.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hasError ? '实时建图服务未就绪' : '正在启动实时建图服务…',
                  key: const ValueKey<String>('live-bootstrap-title'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: PtColors.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (hasError) ...<Widget>[
            Text(
              error,
              key: const ValueKey<String>('live-bootstrap-error'),
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.5,
                fontWeight: FontWeight.w500,
                color: PtColors.warningBright,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '请确认原生引擎已就绪；若刚安装应用，请检查存储 / 网络权限后重试。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: PtColors.faint,
              ),
            ),
            const SizedBox(height: 12),
            LiveActionButton(
              key: const ValueKey<String>('live-bootstrap-retry'),
              label: '重试',
              icon: Icons.refresh_rounded,
              onPressed: busy ? null : onRetry,
            ),
          ] else ...<Widget>[
            const SizedBox(height: 2),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: const LinearProgressIndicator(
                minHeight: 3,
                semanticsLabel: '正在初始化',
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '正在读取引擎列表与输出目录…',
              style: TextStyle(fontSize: 12, color: PtColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}
