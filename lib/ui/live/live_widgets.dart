import 'package:flutter/material.dart';

import '../../theme.dart';
import '../widgets/brand_mark.dart';

/// Shared visual primitives for the live capture / mapping page.
///
/// Kept deliberately small and dependency-light: the live page only uses the
/// app theme, the shared brand mark and these local building blocks so it can
/// be composed into the app shell without pulling in the legacy home widgets.

/// Glass surface used by the dock, cards and result panels on top of the
/// point-cloud viewer.
BoxDecoration liveGlassDecoration({double radius = 20, bool strong = false}) {
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: strong
          ? const <Color>[Color(0xF7142634), Color(0xF60A151F)]
          : const <Color>[Color(0xF2142533), Color(0xF60B1721)],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: strong ? const Color(0xFF2A4456) : const Color(0xFF2A4456),
    ),
    boxShadow: <BoxShadow>[
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.38),
        blurRadius: 26,
        spreadRadius: 1,
        offset: const Offset(0, 12),
      ),
    ],
  );
}

/// Brand mark + "PointTrail" wordmark, compact enough for the live HUD.
class LiveBrand extends StatelessWidget {
  const LiveBrand({super.key, this.size = 30, this.fontSize = 20});

  final double size;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        BrandMark(size: size, showGlow: false),
        const SizedBox(width: 8),
        // Flexible so the wordmark ellipsizes instead of overflowing when the
        // brand row is tight (e.g. 1.3× text scale on a 360 px-wide phone).
        // All call sites give the brand a bounded width.
        Flexible(
          child: Text(
            'PointTrail',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PtText.brand.copyWith(
              fontSize: fontSize,
              height: 1.1,
              letterSpacing: -0.3,
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact status pill ("实时建图中" / "录包中" / "建图完成" / "失败" ...).
///
/// Shows a live dot while a task is active and turns amber with an error glyph
/// for a failed task. Text is `task.statusLabel`.
class LiveStatusPill extends StatelessWidget {
  const LiveStatusPill({
    super.key,
    required this.label,
    this.active = false,
    this.warn = false,
  });

  final String label;
  final bool active;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final Color fg = warn ? PtColors.warningBright : PtColors.accent;
    final Color bg = warn ? PtColors.warningSurface : const Color(0xF0152D3C);
    final Color border = warn ? PtColors.warningBorder : PtColors.borderStrong;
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
          padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (warn)
                Icon(Icons.error_outline_rounded, size: 13, color: fg)
              else
                _LiveDot(active: active, color: fg),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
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

class _LiveDot extends StatelessWidget {
  const _LiveDot({required this.active, required this.color});

  final bool active;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (!active) {
      return Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
    }
    return Container(
      width: 12,
      height: 12,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.18),
      ),
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

/// Small status/ghost pill button ("状态").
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
          color: const Color(0xD9122432),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: PtColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(9, 7, 10, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    icon,
                    size: 15,
                    color: enabled ? PtColors.textSoft : PtColors.faint,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: enabled ? PtColors.text : PtColors.faint,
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
            color: const Color(0xE6152D3B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: PtColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey<String>('live-engine-chip'),
              onTap: enabled ? onTap : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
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
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: fg,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ),
                    if (match.isNotEmpty) ...<Widget>[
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
                    ],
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

/// Small non-interactive mode badge used in the HUD (archive mode has no SLAM
/// engine chip, so this keeps the row balanced).
class LiveModeBadge extends StatelessWidget {
  const LiveModeBadge({super.key, required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey<String>('live-mode-badge'),
      padding: const EdgeInsets.fromLTRB(9, 7, 10, 7),
      decoration: BoxDecoration(
        color: const Color(0xC8142533),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PtColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: PtColors.textSoft),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              height: 1.2,
              color: PtColors.textSoft,
            ),
          ),
        ],
      ),
    );
  }
}

/// Large primary action used by the start card, stop dock and result panels.
///
/// [tone] `accent` = mint (start / again), `warning` = amber (stop and save /
/// retry). Disabled state is an explicit muted surface; the label stays
/// readable and callers can change it (e.g. "正在收尾并保存…").
class LiveActionButton extends StatelessWidget {
  const LiveActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.warning = false,
    this.height = 50,
    this.expand = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// Amber "stop and save" style instead of the mint primary style.
  final bool warning;
  final double height;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final Color bg;
    final Color fg;
    if (!enabled) {
      bg = const Color(0xFF142734);
      fg = PtColors.faint;
    } else if (warning) {
      bg = PtColors.warning;
      fg = const Color(0xFF2A1B0E);
    } else {
      bg = PtColors.accent;
      fg = PtColors.accentInk;
    }
    final radius = BorderRadius.circular(16);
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
              side: BorderSide(
                color: enabled
                    ? (warning
                          ? const Color(0x33FFFFFF)
                          : const Color(0x22042A25))
                    : PtColors.border,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(icon, size: 20, color: fg),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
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

/// Key/value row for the task status panel and result details.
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
                color: warn ? PtColors.warningBright : PtColors.text,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
