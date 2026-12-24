import 'package:flutter/material.dart';

import '../../acquisition/capture_acquisition.dart';
import '../../core/formatters.dart';
import '../../task/mapping_task_controller.dart';
import '../../task/task_phase.dart';
import '../../theme.dart';
import 'live_widgets.dart';

/// Top HUD shown while a task is starting / capturing / stopping and in the
/// terminal view after the result panel has been dismissed.
///
/// Layout:
///  * brand row: brand + "PointTrail", status button 「状态」;
///  * engine row (live mode): engine chip (current engine + match label),
///    tappable when idle/terminal but not during capture; archive mode shows a
///    「保存录包」 badge instead;
///  * three metrics: live → 注册点数 / `<matchLabel>` / 单帧耗时 from the SLAM
///    telemetry; archive → 点云包 / IMU 包 / 采集大小 from the acquisition stats;
///    values are `—` before any data arrives;
///  * elapsed clock + task base name (portrait: slim strip; landscape: compact
///    card beside the metrics);
///  * a calm hint while waiting for radar data.
///
/// On wide (landscape) screens the brand, engine chip, status pill and status
/// button share one row, and the elapsed/base-name card sits beside the metrics
/// so the HUD stays short and the cloud keeps most of the 360 px height.
class LiveHud extends StatelessWidget {
  const LiveHud({
    super.key,
    required this.task,
    required this.onStatusTap,
    required this.onEngineTap,
    this.compact = false,
  });

  final MappingTaskController task;
  final VoidCallback onStatusTap;
  final VoidCallback onEngineTap;

  /// Wide/short layout (landscape phone).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final live = task.mode == CaptureOutputMode.liveMapping;
    final phase = task.phase;
    final warn = phase == TaskPhase.failed;
    final active = task.isActive;

    final brand = const LiveBrand(size: 30, fontSize: 20);
    final statusButton = LivePillButton(
      key: const ValueKey<String>('live-status-button'),
      label: '状态',
      icon: Icons.article_outlined,
      semanticLabel: '打开任务状态面板',
      onTap: onStatusTap,
    );
    final statusPill = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 180 : 150),
      child: LiveStatusPill(
        label: task.statusLabel,
        active: active && phase == TaskPhase.capturing,
        warn: warn,
      ),
    );
    final engine = live
        ? EngineChipButton(
            name: task.engineName,
            matchLabel: task.matchLabel,
            enabled: !active,
            onTap: onEngineTap,
          )
        : const LiveModeBadge(
            label: '保存录包',
            icon: Icons.fiber_manual_record_rounded,
          );
    final metrics = _LiveMetrics(task: task);
    final session = _LiveSessionInfo(task: task);

    final waiting = task.waitingForRadar
        ? const Padding(
            padding: EdgeInsets.only(top: 6),
            child: _WaitingForRadarHint(),
          )
        : null;

    final Widget content;
    if (compact) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              // Brand and engine share the spare width in the compact HUD so
              // both can ellipsize safely under large text scales.
              Expanded(
                flex: 5,
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1.0,
                  child: brand,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1.0,
                  child: engine,
                ),
              ),
              const SizedBox(width: 8),
              statusPill,
              const SizedBox(width: 6),
              statusButton,
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(child: metrics),
              const SizedBox(width: 8),
              session,
            ],
          ),
          if (waiting != null) waiting,
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1.0,
                  child: LiveBrand(size: 30, fontSize: 20),
                ),
              ),
              const SizedBox(width: 6),
              statusButton,
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1.0,
                  child: engine,
                ),
              ),
              const SizedBox(width: 8),
              statusPill,
            ],
          ),
          const SizedBox(height: 6),
          metrics,
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: session,
            ),
          ),
          if (waiting != null) waiting,
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: content,
    );
  }
}

/// Calm (non-error) hint shown while live mapping has not received any radar
/// packet yet.
class _WaitingForRadarHint extends StatelessWidget {
  const _WaitingForRadarHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('live-waiting-radar'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: const Color(0xE6102836),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF24485C)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.wifi_tethering_rounded,
              size: 15,
              color: PtColors.info,
            ),
          ),
          SizedBox(width: 7),
          Expanded(
            child: Text(
              '等待雷达数据…请确认 Mid-360 已向本机推流',
              key: ValueKey<String>('live-waiting-radar-text'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                height: 1.35,
                color: PtColors.info,
              ),
            ),
          ),
        ],
      ),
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
        color: const Color(0xE6122331),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF21394A)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 9),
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
              padding: const EdgeInsets.only(left: 8),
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
              padding: const EdgeInsets.only(left: 8),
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
          style: PtText.metricLabel.copyWith(fontSize: 11),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            key: valueKey,
            maxLines: 1,
            style: PtText.metricValue.copyWith(fontSize: 21),
          ),
        ),
      ],
    );
  }
}

/// Elapsed clock + task base name (`L_<timestamp>_H`).
class _LiveSessionInfo extends StatelessWidget {
  const _LiveSessionInfo({required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    final elapsed = formatClock(task.elapsed);
    final base = task.baseName?.trim();
    final hasBase = base != null && base.isNotEmpty;
    // Wide/short layout is handled by the caller choosing this card variant via
    // the parent's compact flag; we render the slim pill by default and let the
    // compact HUD wrap it in a card through `_SessionCard` below.
    return _SessionStrip(elapsed: elapsed, baseName: hasBase ? base : null);
  }
}

class _SessionStrip extends StatelessWidget {
  const _SessionStrip({required this.elapsed, required this.baseName});

  final String elapsed;
  final String? baseName;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('live-hud-session'),
      padding: const EdgeInsets.fromLTRB(9, 5, 10, 5),
      decoration: BoxDecoration(
        color: const Color(0xCC0D1B27),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: PtColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.schedule_rounded, size: 13, color: PtColors.accent),
          const SizedBox(width: 5),
          Text(
            elapsed,
            key: const ValueKey<String>('live-hud-elapsed'),
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              height: 1.25,
              color: PtColors.text,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          if (baseName != null) ...<Widget>[
            const SizedBox(width: 6),
            const Text(
              '·',
              style: TextStyle(fontSize: 11.5, color: PtColors.faint),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                baseName!,
                key: const ValueKey<String>('live-hud-base-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                  color: PtColors.muted,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
