import 'package:flutter/material.dart';

import '../theme.dart';
import '../viewer/point_cloud_viewer.dart';

/// Shared lightweight analysis toolbar over a point-cloud canvas (v0.26+).
///
/// PCD viewer keeps **Focus** + 回到第一人称. Live mapping (v0.27) passes
/// `showFocus: false`: 聚焦 was removed from live mapping; only 回到第一人称 is
/// rendered when the camera has left first-person, and the bar collapses to
/// nothing otherwise.
///
/// 0.26 removes the Coverage Heatmap completely: there is no heat/coverage
/// toggle, legend, analyzer/grid input or percentage anywhere in the viewer.
///
///  * **聚焦** (`viewer-focus-toggle`) — Focus Mode toggle. While enabled a
///    status hint (`viewer-focus-status`) explains the current state, plus
///    `清除` (`viewer-focus-clear`, enabled once a region is picked) and `退出`
///    (`viewer-focus-exit`). Focus only highlights the 1.2 m world-space
///    neighbourhood in vivid cyan and lowers the weight of the rest while
///    keeping the underlying distance colours — it never filters points.
///  * **回到第一人称** (`viewer-return-first-person`) — shown only when a valid
///    device pose exists and the camera has left the first-person view (manual
///    drag / manual free orbit); calls [onReturnToFirstPerson] (live:
///    `task.setFollowPose(true)`), or `controller.setFollowEnabled(true)` when
///    no callback is supplied (live → device-follow first-person; post →
///    origin first-person).
///
/// Intended placement: bottom-left floating over the viewer canvas. The caller
/// constrains the width (Wrap handles narrow / 1.3× text without overflow).
///
/// Keys: `viewer-analysis-bar`, `viewer-focus-toggle`, `viewer-focus-status`,
/// `viewer-focus-clear`, `viewer-focus-exit`, `viewer-return-first-person`.
class ViewerAnalysisBar extends StatelessWidget {
  const ViewerAnalysisBar({
    super.key,
    required this.controller,
    this.onReturnToFirstPerson,
    this.compact = false,
    this.showFocus = true,
  });

  final PointCloudViewerController controller;

  /// Called by `回到第一人称`. Live passes `() => task.setFollowPose(true)`.
  /// When omitted the widget calls `controller.setFollowEnabled(true)`.
  final VoidCallback? onReturnToFirstPerson;

  /// Tighter paddings/fonts for narrow placements (all controls and the focus
  /// status remain present).
  final bool compact;

  /// Live mapping removes Focus entirely (the 聚焦 toolbar + status are not
  /// shown); the PCD viewer keeps the default Focus toolbar. When false the
  /// bar only renders 回到第一人称 (if applicable) and collapses to nothing
  /// when that is not available either.
  final bool showFocus;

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
        // 0.26: return to first-person is offered only when a valid device
        // pose can drive it and the camera is currently in manual free view.
        final showReturn =
            controller.hasDevicePose && !controller.poseCameraActive;
        // Live mapping hides Focus; if there is also nothing to return from,
        // render nothing at all (no empty toolbar card / key).
        if (!showFocus && !showReturn) return const SizedBox.shrink();
        final focusVisible = showFocus && focus.enabled;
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
                if (showFocus)
                  _AnalysisPill(
                    buttonKey: const ValueKey<String>('viewer-focus-toggle'),
                    icon: Icons.center_focus_weak_rounded,
                    label: '聚焦',
                    selected: focus.enabled,
                    compact: compact,
                    onTap: () =>
                        controller.setFocusMode(!controller.focusModeEnabled),
                  ),
                if (focusVisible) ...<Widget>[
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
                if (showReturn)
                  _AnalysisPill(
                    buttonKey: const ValueKey<String>(
                      'viewer-return-first-person',
                    ),
                    icon: Icons.my_location_rounded,
                    label: '回到第一人称',
                    selected: false,
                    highlighted: true,
                    compact: compact,
                    onTap:
                        onReturnToFirstPerson ??
                        () => controller.setFollowEnabled(true),
                  ),
              ],
            ),
            if (focusVisible) ...<Widget>[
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

  /// Accent-coloured white pill for the `回到第一人称` action.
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
