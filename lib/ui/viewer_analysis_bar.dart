import 'package:flutter/material.dart';

import '../theme.dart';
import '../viewer/coverage_analyzer.dart';
import '../viewer/coverage_palette.dart';
import '../viewer/point_cloud_viewer.dart';

/// Shared lightweight analysis toolbar over a point-cloud canvas (v0.25).
///
///  * **聚焦** (`viewer-focus-toggle`) — Focus Mode toggle. While enabled a
///    status hint (`viewer-focus-status`) explains the current state, plus
///    `清除` (`viewer-focus-clear`, enabled once a region is picked) and `退出`
///    (`viewer-focus-exit`). Focus only highlights/dims colours around the
///    picked region — it never filters points.
///  * **热力** (`viewer-coverage-toggle`) — Coverage Heatmap toggle with a
///    legend card (`viewer-coverage-legend`): 4 class counts from
///    [CoveragePalette] when available, or a grey `无法判断：<原因>` state for
///    legacy recordings without gravity/trajectory. Never a percentage.
///  * **回到设备视角** (`viewer-return-device-view`) — shown only when a valid
///    device pose exists and the camera has left pose-follow (manual drag);
///    calls [onReturnToDeviceView] (live: `task.setFollowPose(true)`), or
///    `controller.setFollowEnabled(true)` when no callback is supplied.
///
/// Intended placement: bottom-left floating over the viewer canvas. The caller
/// constrains the width (Wrap handles narrow / 1.3× text without overflow).
/// Separate from the live 控制 panel, which stays controls-only / zero-data.
///
/// Keys: `viewer-analysis-bar`, `viewer-focus-toggle`, `viewer-focus-status`,
/// `viewer-focus-clear`, `viewer-focus-exit`, `viewer-coverage-toggle`,
/// `viewer-coverage-legend`, `viewer-coverage-unavailable`,
/// `viewer-coverage-legend-sufficient|weak|noEvidence|unknown`,
/// `viewer-coverage-note`, `viewer-coverage-radius`,
/// `viewer-return-device-view`.
class ViewerAnalysisBar extends StatelessWidget {
  const ViewerAnalysisBar({
    super.key,
    required this.controller,
    this.onReturnToDeviceView,
    this.compact = false,
  });

  final PointCloudViewerController controller;

  /// Called by `回到设备视角`. Live passes `() => task.setFollowPose(true)`.
  /// When omitted the widget calls `controller.setFollowEnabled(true)`.
  final VoidCallback? onReturnToDeviceView;

  /// Tighter paddings/fonts and no radius caption (narrow placements). All
  /// controls + required texts remain present.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final focus = controller.focusState;
        final radius = focus.radiusMeters.toStringAsFixed(1);
        final focusText = focus.hasSelection
            ? '聚焦中 · ${radius}m · 已选中 ${focus.selectedCount} 点 · 轻点画布重新选择'
            : '聚焦模式 · 轻点画布选择关注区域 · ${radius}m';
        final showReturn =
            controller.hasDevicePose && !controller.followEnabled;
        return Column(
          key: const ValueKey<String>('viewer-analysis-bar'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                _AnalysisPill(
                  buttonKey: const ValueKey<String>('viewer-focus-toggle'),
                  icon: Icons.center_focus_weak_rounded,
                  label: '聚焦',
                  selected: focus.enabled,
                  compact: compact,
                  onTap: () =>
                      controller.setFocusMode(!controller.focusModeEnabled),
                ),
                if (focus.enabled) ...<Widget>[
                  _AnalysisPill(
                    buttonKey: const ValueKey<String>('viewer-focus-clear'),
                    icon: Icons.backspace_outlined,
                    label: '清除',
                    selected: false,
                    compact: compact,
                    onTap: focus.hasSelection ? controller.clearFocus : null,
                  ),
                  _AnalysisPill(
                    buttonKey: const ValueKey<String>('viewer-focus-exit'),
                    icon: Icons.close_rounded,
                    label: '退出',
                    selected: false,
                    compact: compact,
                    onTap: () => controller.setFocusMode(false),
                  ),
                ],
                _AnalysisPill(
                  buttonKey: const ValueKey<String>('viewer-coverage-toggle'),
                  icon: Icons.grid_on_rounded,
                  label: '热力',
                  selected: controller.coverageEnabled,
                  compact: compact,
                  onTap: () => controller.setCoverageEnabled(
                    !controller.coverageEnabled,
                  ),
                ),
                if (showReturn)
                  _AnalysisPill(
                    buttonKey: const ValueKey<String>(
                      'viewer-return-device-view',
                    ),
                    icon: Icons.my_location_rounded,
                    label: '回到设备视角',
                    selected: false,
                    highlighted: true,
                    compact: compact,
                    onTap:
                        onReturnToDeviceView ??
                        () => controller.setFollowEnabled(true),
                  ),
              ],
            ),
            if (focus.enabled) ...<Widget>[
              const SizedBox(height: 5),
              _AnalysisCard(
                padding: compact
                    ? const EdgeInsets.fromLTRB(8, 5, 8, 5)
                    : const EdgeInsets.fromLTRB(9, 6, 10, 6),
                child: Text(
                  focusText,
                  key: const ValueKey<String>('viewer-focus-status'),
                  softWrap: true,
                  style: TextStyle(
                    fontSize: compact ? 10.5 : 11,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                    color: PtColors.textSoft,
                  ),
                ),
              ),
            ],
            if (controller.coverageEnabled) ...<Widget>[
              const SizedBox(height: 5),
              _CoverageLegendCard(
                result: controller.coverageResult,
                compact: compact,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// White rounded card over the dark canvas; bounded to 420 logical px so the
/// contents wrap instead of overflowing in narrow / 1.3× placements.
class _AnalysisCard extends StatelessWidget {
  const _AnalysisCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(9, 6, 10, 6),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xF7FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: PtColors.border),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        padding: padding,
        child: child,
      ),
    );
  }
}

class _AnalysisPill extends StatelessWidget {
  const _AnalysisPill({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.highlighted = false,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool compact;

  /// Accent-coloured white pill for the `回到设备视角` action.
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    final Color fg = disabled
        ? PtColors.faint
        : (selected || highlighted ? PtColors.accent : PtColors.accentDeep);
    final Color bg = selected
        ? PtColors.accentSurface
        : const Color(0xF7FFFFFF);
    return Semantics(
      button: true,
      selected: selected,
      enabled: !disabled,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? const Color(0xFFBBD9F5) : PtColors.border,
            ),
          ),
          elevation: 2,
          shadowColor: Colors.black.withValues(alpha: 0.35),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: buttonKey,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: compact ? 28 : 32),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 7 : 9,
                  compact ? 5 : 7,
                  compact ? 8 : 10,
                  compact ? 5 : 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon, size: compact ? 14 : 15, color: fg),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: compact ? 11 : 11.5,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        color: fg,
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

/// Coverage legend card: unavailable (grey + reason) or the 4 evidence classes
/// with counts + the `局部覆盖评估 · 非完成率` caption. No percentage anywhere.
class _CoverageLegendCard extends StatelessWidget {
  const _CoverageLegendCard({required this.result, required this.compact});

  final CoverageResult? result;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final available = r != null && r.available;
    final padding = compact
        ? const EdgeInsets.fromLTRB(8, 6, 8, 6)
        : const EdgeInsets.fromLTRB(9, 7, 10, 7);
    return _AnalysisCard(
      key: const ValueKey<String>('viewer-coverage-legend'),
      padding: padding,
      child: available ? _available(r) : _unavailable(r),
    );
  }

  Widget _unavailable(CoverageResult? r) {
    final reason = r?.reason.trim();
    final text =
        '无法判断：${(reason == null || reason.isEmpty) ? '缺少重力/轨迹数据' : reason}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _swatch(const Color(CoveragePalette.unknownArgb)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            key: const ValueKey<String>('viewer-coverage-unavailable'),
            softWrap: true,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: PtColors.muted,
            ),
          ),
        ),
      ],
    );
  }

  Widget _available(CoverageResult r) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _row(
          const ValueKey<String>('viewer-coverage-legend-sufficient'),
          CoverageClass.sufficient,
          r.sufficientCount,
        ),
        const SizedBox(height: 2),
        _row(
          const ValueKey<String>('viewer-coverage-legend-weak'),
          CoverageClass.weak,
          r.weakCount,
        ),
        const SizedBox(height: 2),
        _row(
          const ValueKey<String>('viewer-coverage-legend-noEvidence'),
          CoverageClass.noEvidence,
          r.noEvidenceCount,
        ),
        const SizedBox(height: 2),
        _row(
          const ValueKey<String>('viewer-coverage-legend-unknown'),
          CoverageClass.unknown,
          r.unknownCount,
        ),
        const SizedBox(height: 4),
        const Text(
          '局部覆盖评估 · 非完成率',
          key: ValueKey<String>('viewer-coverage-note'),
          softWrap: true,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            height: 1.25,
            color: PtColors.info,
          ),
        ),
        if (!compact) ...<Widget>[
          const SizedBox(height: 1),
          Text(
            'R≈${r.evaluationRangeMeters.toStringAsFixed(1)}m · '
            '${r.cellMeters.toStringAsFixed(1)}m 网格',
            key: const ValueKey<String>('viewer-coverage-radius'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              height: 1.25,
              color: PtColors.muted,
            ),
          ),
        ],
      ],
    );
  }

  Widget _swatch(Color color) => Container(
    width: 9,
    height: 9,
    margin: const EdgeInsets.only(top: 1),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(2),
      border: Border.all(color: Colors.black.withValues(alpha: 0.18)),
    ),
  );

  Widget _row(Key rowKey, CoverageClass cls, int count) {
    return Row(
      key: rowKey,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _swatch(Color(CoveragePalette.solidArgb(cls))),
        const SizedBox(width: 6),
        Text(
          '${CoveragePalette.label(cls)} $count',
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            height: 1.25,
            color: PtColors.textSoft,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
