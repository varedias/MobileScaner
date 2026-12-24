import 'package:flutter/material.dart';

import '../../theme.dart';

/// Capture-style green filled primary action button. Disabled when
/// [onPressed] is `null`.
class PtPrimaryButton extends StatelessWidget {
  const PtPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.expand = true,
    this.height = 46,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(
              icon,
              size: 18,
              color: enabled ? Colors.white : PtColors.faint,
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PtText.button.copyWith(
                color: enabled ? Colors.white : PtColors.faint,
              ),
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: 1,
          child: Material(
            color: enabled ? PtColors.success : const Color(0xFFE2E8F0),
            borderRadius: BorderRadius.circular(PtRadii.button),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: SizedBox(
                height: height,
                width: expand ? double.infinity : null,
                child: expand
                    ? Center(child: content)
                    : Align(
                        alignment: Alignment.center,
                        widthFactor: 1.0,
                        child: content,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Surface-filled secondary action button with a subtle border.
class PtSecondaryButton extends StatelessWidget {
  const PtSecondaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.expand = true,
    this.height = 46,
    this.tone = PtButtonTone.neutral,
    this.dense = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;
  final double height;
  final PtButtonTone tone;

  /// Compact metrics for tight rows such as the bottom dock (smaller padding,
  /// icon and label text; the 42–44 px touch height is unchanged).
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final (Color fg, Color bg, Color border) = switch (tone) {
      PtButtonTone.neutral => (
        PtColors.textSoft,
        PtColors.surface,
        PtColors.borderStrong,
      ),
      PtButtonTone.accent => (
        PtColors.accent,
        PtColors.accentSurface,
        const Color(0xFFBBD9F5),
      ),
      PtButtonTone.danger => (
        PtColors.warningBright,
        PtColors.warningSurface,
        PtColors.warningBorder,
      ),
    };
    final double pad = dense ? 9 : 12;
    final double iconSize = dense ? 16 : 18;
    final double gap = dense ? 6 : 8;
    final double fontSize = dense ? 13.5 : 14.5;
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: pad),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: iconSize, color: fg),
            SizedBox(width: gap),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PtText.button.copyWith(color: fg, fontSize: fontSize),
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: enabled ? 1 : 0.38,
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(PtRadii.button),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(PtRadii.button),
                  border: Border.all(color: border),
                ),
                child: SizedBox(
                  height: height,
                  width: expand ? double.infinity : null,
                  child: expand
                      ? Center(child: content)
                      : Align(
                          alignment: Alignment.center,
                          widthFactor: 1.0,
                          child: content,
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

/// Colour tone for [PtSecondaryButton].
enum PtButtonTone { neutral, accent, danger }

/// Compact pill used for per-segment and inline actions.
class PtSmallButton extends StatelessWidget {
  const PtSmallButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.tone = PtButtonTone.neutral,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final PtButtonTone tone;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final (Color fg, Color bg, Color border) = switch (tone) {
      PtButtonTone.accent => (Colors.white, PtColors.accent, PtColors.accent),
      PtButtonTone.danger => (
        PtColors.warningBright,
        PtColors.warningSurface,
        PtColors.warningBorder,
      ),
      PtButtonTone.neutral => (
        PtColors.textSoft,
        PtColors.surface,
        PtColors.borderStrong,
      ),
    };
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: enabled ? 1 : 0.36,
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(PtRadii.chip),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(PtRadii.chip),
                  border: Border.all(color: border),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 9,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (icon != null) ...<Widget>[
                        Icon(icon, size: 15, color: fg),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PtText.chip.copyWith(
                          color: fg,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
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

/// Rounded translucent icon button with a tooltip + semantic label.
class PtIconButton extends StatelessWidget {
  const PtIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.size = 40,
    this.iconSize = 20,
    this.color = PtColors.text,
    this.background,
    this.borderColor,
    this.semanticLabel,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final Color color;
  final Color? background;
  final Color? borderColor;

  /// Optional explicit semantic label; defaults to [tooltip].
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: semanticLabel ?? tooltip,
        child: ExcludeSemantics(
          child: Opacity(
            opacity: enabled ? 1 : 0.36,
            child: Material(
              color: background ?? Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: borderColor ?? Colors.transparent),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onPressed,
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Icon(icon, size: iconSize, color: color),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
