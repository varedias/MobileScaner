import 'package:flutter/material.dart';

import '../../theme.dart';
import 'pt_buttons.dart';

/// Shared non-modal overlay surface used by the live page's floating panels
/// (display settings, engine chooser, task status, result).
///
/// The host positions this widget inside the page `Stack` (right-docked in
/// landscape). There is **no modal barrier**: the uncovered map stays
/// interactive, a tap on it closes the overlay and the system back button is
/// intercepted by the host. Both the back arrow and the close button dismiss.
///
/// Styled after Capture: white card, light border, soft shadow, dark title.
class OverlayPanel extends StatelessWidget {
  const OverlayPanel({
    super.key,
    required this.title,
    required this.onBack,
    required this.onClose,
    required this.child,
    this.side = false,
  });

  final String title;
  final VoidCallback onBack;
  final VoidCallback onClose;
  final Widget child;

  /// True for full-height side panels (display settings / task status): the
  /// column fills the available height and the entrance slides in from the
  /// right.
  final bool side;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 6, 4),
      child: Row(
        children: <Widget>[
          PtIconButton(
            key: const ValueKey<String>('overlay-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: '返回地图',
            semanticLabel: '返回地图',
            onPressed: onBack,
            size: 38,
            iconSize: 21,
            color: PtColors.textSoft,
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              title,
              key: const ValueKey<String>('overlay-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PtText.panelTitle.copyWith(fontSize: 18),
            ),
          ),
          PtIconButton(
            key: const ValueKey<String>('overlay-close'),
            icon: Icons.close_rounded,
            tooltip: '关闭',
            semanticLabel: '关闭',
            onPressed: onClose,
            size: 38,
            iconSize: 21,
            color: PtColors.muted,
          ),
        ],
      ),
    );

    final surface = Semantics(
      container: true,
      child: Container(
        key: const ValueKey<String>('overlay-panel'),
        decoration: BoxDecoration(
          color: PtColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: PtColors.border),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 30,
              offset: const Offset(0, 12),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: side ? MainAxisSize.max : MainAxisSize.min,
            children: <Widget>[
              header,
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );

    if (reduceMotion) return surface;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        final eased = t.clamp(0.0, 1.0);
        return Opacity(
          opacity: eased,
          child: Transform.translate(
            offset: Offset(
              side ? 22 * (1 - eased) : 0,
              side ? 0 : 18 * (1 - eased),
            ),
            child: child,
          ),
        );
      },
      child: surface,
    );
  }
}
