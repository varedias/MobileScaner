import 'package:flutter/material.dart';

/// The app brand mark: the same blue radar-reticle logo as the user's Capture
/// app (`LoGo.jpg`, also used as the Android launcher icon since v0.21).
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40, this.showGlow = true});

  final double size;

  /// Soft outer glow; disable for compact hero/panel variants if needed.
  final bool showGlow;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.22);
    return Semantics(
      label: 'MobileScaner 标志',
      image: true,
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: showGlow
                ? const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x33005B8F),
                      blurRadius: 14,
                      offset: Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Image.asset(
            'assets/branding/capture_logo.jpg',
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    );
  }
}
