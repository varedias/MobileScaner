import 'package:flutter/material.dart';

import '../../theme.dart';
import 'pt_buttons.dart';

/// Shared non-modal overlay surface used by the two overlays of the simplified
/// home screen: display settings and the engine chooser.
///
/// The host positions this widget inside the home `Stack` (bottom sheet in
/// portrait, right-docked in landscape for display settings; bottom card for
/// the engine chooser). There is **no modal barrier**: the uncovered map stays
/// interactive, `onMapTap` closes the overlay and the system back button is
/// intercepted by the host. Both the back arrow and the close button dismiss.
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

  /// True for the right-docked landscape display-settings panel (the column
  /// fills the available height and the entrance slides in from the right).
  final bool side;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 6, 2),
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
              style: PtText.panelTitle.copyWith(fontSize: 20),
            ),
          ),
          PtIconButton(
            key: const ValueKey<String>('overlay-close'),
            icon: Icons.close_rounded,
            tooltip: '关闭',
            semanticLabel: '关闭',
            onPressed: onClose,
            size: 38,
            iconSize: 22,
            color: PtColors.textSoft,
          ),
        ],
      ),
    );

    final surface = Semantics(
      container: true,
      child: Container(
        key: const ValueKey<String>('overlay-panel'),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xF7142634), Color(0xF60A151F)],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF2A4456)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.52),
              blurRadius: 42,
              spreadRadius: 2,
              offset: const Offset(0, 18),
            ),
            BoxShadow(
              color: PtColors.accent.withValues(alpha: 0.04),
              blurRadius: 26,
              spreadRadius: 1,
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
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        final eased = t.clamp(0.0, 1.0);
        return Opacity(
          opacity: eased,
          child: Transform.translate(
            offset: Offset(
              side ? 26 * (1 - eased) : 0,
              side ? 0 : 26 * (1 - eased),
            ),
            child: child,
          ),
        );
      },
      child: surface,
    );
  }
}
