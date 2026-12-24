import 'package:flutter/material.dart';

import '../../task/mapping_task_controller.dart';
import '../../theme.dart';
import '../../viewer/point_cloud_viewer.dart';

/// Shared visual primitives for the live capture / mapping page (Capture-style
/// light UI: white cards, light borders, blue accents, green primary, amber
/// stop). Kept local to the live feature so the page can be composed without
/// legacy home widgets.

/// White card surface used by the side panels and floating overlays.
BoxDecoration liveCardDecoration({double radius = PtRadii.card}) {
  return BoxDecoration(
    color: PtColors.surface,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: PtColors.border),
    boxShadow: <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.06),
        blurRadius: 14,
        offset: const Offset(0, 4),
      ),
    ],
  );
}

/// Semantic tone of [LiveStatusPill].
enum LiveTone { neutral, active, success, warn }

/// Compact status pill (`task.statusLabel`): light-blue while active, green on
/// success, amber on failure, neutral grey in idle.
class LiveStatusPill extends StatelessWidget {
  const LiveStatusPill({
    super.key,
    required this.label,
    this.tone = LiveTone.neutral,
  });

  final String label;
  final LiveTone tone;

  @override
  Widget build(BuildContext context) {
    final Color fg;
    final Color bg;
    final Color border;
    switch (tone) {
      case LiveTone.active:
        fg = PtColors.accent;
        bg = PtColors.accentSurface;
        border = const Color(0xFFBBD9F5);
      case LiveTone.success:
        fg = PtColors.successBright;
        bg = PtColors.successSurface;
        border = PtColors.successBorder;
      case LiveTone.warn:
        fg = PtColors.warningBright;
        bg = PtColors.warningSurface;
        border = PtColors.warningBorder;
      case LiveTone.neutral:
        fg = PtColors.textSoft;
        bg = const Color(0xFFEEF3F8);
        border = PtColors.border;
    }
    return Semantics(
      container: true,
      label: '任务状态：$label',
      child: ExcludeSemantics(
        child: Container(
          key: const ValueKey<String>('live-status-pill'),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: border),
          ),
          padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (tone == LiveTone.warn)
                Icon(Icons.error_outline_rounded, size: 13, color: fg)
              else if (tone == LiveTone.success)
                Icon(Icons.check_circle_rounded, size: 13, color: fg)
              else
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
                ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    letterSpacing: 0.1,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small ghost pill button used for 「状态」 / 「切换模式」.
class LivePillButton extends StatelessWidget {
  const LivePillButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.semanticLabel,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticLabel ?? label,
      child: ExcludeSemantics(
        child: Material(
          color: PtColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: const BorderSide(color: PtColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 9, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    icon,
                    size: 14,
                    color: enabled ? PtColors.textSoft : PtColors.faint,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: enabled ? PtColors.textSoft : PtColors.faint,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Large action button: green primary (start / again), amber stop / retry
/// (`warning`), or an outlined blue secondary (`outline`). Disabled state is a
/// neutral grey surface with faint text.
class LiveActionButton extends StatelessWidget {
  const LiveActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.warning = false,
    this.outline = false,
    this.height = 44,
    this.expand = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// Amber "stop and save" / "retry" style instead of the green primary style.
  final bool warning;

  /// Outlined blue secondary style (查看地图 / 查看文件 / 切换模式).
  final bool outline;
  final double height;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final Color bg;
    final Color fg;
    final Color border;
    if (!enabled) {
      bg = const Color(0xFFE2E8F0);
      fg = PtColors.faint;
      border = const Color(0xFFE2E8F0);
    } else if (outline) {
      bg = PtColors.surface;
      fg = PtColors.accent;
      border = const Color(0xFFBBD9F5);
    } else if (warning) {
      bg = PtColors.warning;
      fg = Colors.white;
      border = PtColors.warning;
    } else {
      bg = PtColors.success;
      fg = Colors.white;
      border = PtColors.success;
    }
    final radius = BorderRadius.circular(PtRadii.button);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: SizedBox(
          height: height,
          width: expand ? double.infinity : null,
          child: Material(
            color: bg,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(icon, size: 18, color: fg),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          letterSpacing: 0.1,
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

/// Key/value row for the task status panel and result details (light).
class LiveInfoRow extends StatelessWidget {
  const LiveInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.valueKey,
    this.warn = false,
  });

  final String label;
  final String value;
  final Key? valueKey;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: PtColors.muted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 6,
            child: Text(
              value,
              key: valueKey,
              textAlign: TextAlign.right,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: warn ? PtColors.danger : PtColors.text,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Light "waiting for data" placeholder shown instead of the black viewer
/// whenever there is no cloud yet: idle without data, starting / capturing /
/// replay / archive before the first snapshot. Text is exactly `等待数据输入`
/// (key `live-waiting-radar`); root key `live-empty-placeholder`. No prose.
///
/// [onTap] is wired while an overlay is open so tapping the uncovered canvas
/// (which is this placeholder) still closes the overlay.
class LiveEmptyCanvas extends StatelessWidget {
  const LiveEmptyCanvas({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      key: const ValueKey<String>('live-empty-placeholder'),
      color: const Color(0xFFF8FAFC),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(
              color: Color(0xFFEEF3F8),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.radar_rounded,
              size: 24,
              color: PtColors.faint,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '等待数据输入',
            key: ValueKey<String>('live-waiting-radar'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: PtColors.muted,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: content,
    );
  }
}

/// Formats a replay speed for the speed chips / right-rail readout:
/// `0.5` → `0.5×`, `0.75` → `0.75×`, `1.0` → `1×`, `1.5` → `1.5×`, `2.0` → `2×`.
String replaySpeedLabel(double speed) {
  final whole = (speed - speed.roundToDouble()).abs() < 1e-9;
  if (whole) return '${speed.round()}×';
  final tenth = speed * 10;
  if ((tenth - tenth.roundToDouble()).abs() < 1e-9) {
    return '${speed.toStringAsFixed(1)}×';
  }
  return '${speed.toStringAsFixed(2)}×';
}

/// Key suffix for a speed option: `0.5`, `0.75`, `1.0`, `1.5`, `2.0` — integers
/// keep one decimal (`1.0`, `2.0`); fractional values drop trailing zeros.
String _replaySpeedKey(double speed) {
  if ((speed - speed.roundToDouble()).abs() < 1e-9) {
    return speed.toStringAsFixed(1);
  }
  var s = speed.toStringAsFixed(2);
  if (s.endsWith('0')) s = s.substring(0, s.length - 1);
  return s;
}

/// Compact `回放速度` row: label + 5 small chips (0.5× / 0.75× / 1× / 1.5× /
/// 2×). Selected chip = light-blue fill + bold blue text. No prose / no toast.
///
/// Only shown while an active replay is capturing: in the fullscreen `控制`
/// panel (`live-control-speed-*`) and the windowed HUD (`live-hud-speed-*`).
/// Never in idle / terminal states.
///
/// Keys: `<keyPrefix><value>`, e.g. `live-control-speed-0.5`,
/// `live-hud-speed-1.5`; the row itself is `<keyPrefix>row`.
class ReplaySpeedRow extends StatelessWidget {
  const ReplaySpeedRow({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.keyPrefix,
    this.enabled = true,
    this.label = '回放速度',
  });

  final double selected;
  final ValueChanged<double> onSelected;
  final String keyPrefix;
  final bool enabled;
  final String label;

  @override
  Widget build(BuildContext context) {
    final options = MappingTaskController.replaySpeedOptions;
    return Row(
      key: ValueKey<String>('${keyPrefix}row'),
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            height: 1.2,
            color: PtColors.muted,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Opacity(
            opacity: enabled ? 1 : 0.6,
            child: Row(
              children: <Widget>[
                for (var i = 0; i < options.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: _SpeedChip(
                      speed: options[i],
                      selected: (options[i] - selected).abs() < 1e-9,
                      onTap: enabled ? () => onSelected(options[i]) : null,
                      buttonKey: ValueKey<String>(
                        '$keyPrefix${_replaySpeedKey(options[i])}',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SpeedChip extends StatelessWidget {
  const _SpeedChip({
    required this.speed,
    required this.selected,
    required this.onTap,
    required this.buttonKey,
  });

  final double speed;
  final bool selected;
  final VoidCallback? onTap;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    final label = replaySpeedLabel(speed);
    return Semantics(
      button: true,
      selected: selected,
      label: '回放速度 $label',
      child: Material(
        color: selected ? PtColors.accentSurface : PtColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? const Color(0xFFBBD9F5) : PtColors.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: buttonKey,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 28),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      height: 1.15,
                      color: selected ? PtColors.accent : PtColors.textSoft,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact `跟随位姿` switch row for live-mapping tasks (Capture light style):
/// pin icon + label + trailing small state value (`约5m` while following the
/// current pose / `全局` for the global overview) + a small switch. Whole row
/// is the tap target (`live-follow-toggle`); the switch itself is decorative
/// (pointer-ignored) so one tap toggles exactly once. No prose.
///
/// Shown in the fullscreen 控制 panel (active + terminal), the windowed HUD
/// and the windowed terminal dock — live-mapping (real capture + replay) only;
/// hidden for 保存录包 (archive) tasks and idle. Semantics: `跟随当前位姿（局部约5m）`
/// when on / `切换为全局视角` when off.
class FollowPoseRow extends StatelessWidget {
  const FollowPoseRow({
    super.key,
    required this.following,
    required this.onChanged,
    this.rangeLabel = '',
  });

  final bool following;
  final ValueChanged<bool> onChanged;

  /// Current follow-range label (e.g. `标准 5m`), shown as the trailing value
  /// while following is ON. Empty → generic `约5m`.
  final String rangeLabel;

  @override
  Widget build(BuildContext context) {
    final range = rangeLabel.isEmpty ? '约5m' : rangeLabel;
    final value = following ? range : '全局';
    return Semantics(
      key: const ValueKey<String>('live-follow-row'),
      container: true,
      toggled: following,
      label: following ? '跟随当前位姿（局部$range）' : '切换为全局视角',
      child: ExcludeSemantics(
        child: InkWell(
          key: const ValueKey<String>('live-follow-toggle'),
          onTap: () => onChanged(!following),
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.near_me_outlined,
                    size: 15,
                    color: PtColors.accent,
                  ),
                  const SizedBox(width: 5),
                  const Expanded(
                    child: Text(
                      '跟随位姿',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                        color: PtColors.textSoft,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: following ? PtColors.accent : PtColors.muted,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IgnorePointer(
                    child: SizedBox(
                      width: 36,
                      height: 22,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: Switch(
                          value: following,
                          onChanged: onChanged,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Label for a live follow range: `室内 1m` / `标准 5m` / `室外 10m`.
String followRangeLabel(ViewerFollowRange range) =>
    '${range.label} ${range.meters.toStringAsFixed(0)}m';

/// Compact `视野模式` chips row (live-mapping only): 室内 1m / 标准 5m / 室外 10m.
/// Shown directly under [FollowPoseRow] while following is ON; when following
/// is OFF the view is the 全局 overview and this row is hidden. Whole chip is
/// the tap target; selected = light-blue fill + bold accent text.
///
/// Keys: `live-follow-range-indoor`, `live-follow-range-standard`,
/// `live-follow-range-outdoor`; row key `live-follow-range-row`.
class FollowRangeRow extends StatelessWidget {
  const FollowRangeRow({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final ViewerFollowRange selected;
  final ValueChanged<ViewerFollowRange> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = ViewerFollowRange.values;
    return Row(
      key: const ValueKey<String>('live-follow-range-row'),
      children: <Widget>[
        const Text(
          '视野模式',
          maxLines: 1,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            height: 1.2,
            color: PtColors.muted,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Row(
            children: <Widget>[
              for (var i = 0; i < options.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: _RangeChip(
                    range: options[i],
                    selected: options[i] == selected,
                    onTap: () => onSelected(options[i]),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
    required this.range,
    required this.selected,
    required this.onTap,
  });

  final ViewerFollowRange range;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = followRangeLabel(range);
    return Semantics(
      button: true,
      selected: selected,
      label: '视野模式 $label',
      child: ExcludeSemantics(
        child: Material(
          color: selected ? PtColors.accentSurface : PtColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: selected ? const Color(0xFFBBD9F5) : PtColors.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey<String>('live-follow-range-${range.name}'),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 26),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        height: 1.15,
                        color: selected ? PtColors.accent : PtColors.textSoft,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Follow pose row + (while ON) the 视野模式 range chips. Used in the fullscreen
/// 控制 panel (active + terminal), the windowed HUD and the windowed terminal
/// dock for live-mapping tasks only. Hidden entirely for archive tasks.
///
/// `跟随位姿` OFF → only the `全局` row is shown (range chips hidden); ON again
/// reveals the chips with the remembered range. The range persists across new
/// tasks; followPose resets to ON.
class FollowControls extends StatelessWidget {
  const FollowControls({super.key, required this.task});

  final MappingTaskController task;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        FollowPoseRow(
          following: task.followPose,
          rangeLabel: followRangeLabel(task.followRange),
          onChanged: task.setFollowPose,
        ),
        if (task.followPose) ...<Widget>[
          const SizedBox(height: 3),
          FollowRangeRow(
            selected: task.followRange,
            onSelected: task.setFollowRange,
          ),
        ],
      ],
    );
  }
}
