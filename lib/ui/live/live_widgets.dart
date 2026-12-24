import 'package:flutter/material.dart';

import '../../theme.dart';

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

/// Engine selector chip: current engine name + its match metric label.
///
/// Tappable when [enabled] (idle / completed); during an active capture it is
/// informational only (the controller refuses engine changes then).
class EngineChipButton extends StatelessWidget {
  const EngineChipButton({
    super.key,
    required this.name,
    required this.matchLabel,
    this.enabled = true,
    this.onTap,
  });

  final String name;
  final String matchLabel;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = enabled ? PtColors.accent : PtColors.muted;
    final match = matchLabel.trim();
    return Tooltip(
      message: enabled ? '切换 SLAM 引擎' : '采集中不可切换引擎',
      excludeFromSemantics: true,
      child: Semantics(
        button: enabled,
        enabled: enabled,
        label:
            'SLAM 引擎 $name${match.isNotEmpty ? '，$match' : ''}'
            '${enabled ? '，点按切换' : '，采集中不可切换'}',
        child: ExcludeSemantics(
          child: Material(
            color: enabled ? const Color(0xFFF4F8FC) : const Color(0xFFF8FAFC),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: PtColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey<String>('live-engine-chip'),
              onTap: enabled ? onTap : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 7, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.memory_rounded,
                      size: 14,
                      color: enabled ? PtColors.accent : PtColors.muted,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          color: fg,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                    if (match.isNotEmpty)
                      Flexible(
                        child: Text(
                          ' · $match',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                            color: PtColors.muted,
                          ),
                        ),
                      ),
                    if (enabled) ...<Widget>[
                      const SizedBox(width: 1),
                      const Icon(
                        Icons.expand_more_rounded,
                        size: 15,
                        color: PtColors.muted,
                      ),
                    ],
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

/// Small non-interactive mode badge used in the active panel for archive mode
/// (no SLAM engine chip there) and in the idle card's archive mode.
class LiveModeBadge extends StatelessWidget {
  const LiveModeBadge({super.key, required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('live-mode-badge'),
      padding: const EdgeInsets.fromLTRB(8, 6, 9, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: PtColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: PtColors.warningBright),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: PtColors.textSoft,
              ),
            ),
          ),
        ],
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

  /// Outlined blue secondary style (导入测试 / 查看地图 / 查看文件).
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
