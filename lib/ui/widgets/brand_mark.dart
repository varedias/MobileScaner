import 'package:flutter/material.dart';

import '../../theme.dart';

/// The PointTrail brand mark: a mint isometric cube inside a rounded square.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40, this.showGlow = true});

  final double size;

  /// Soft outer glow; disable for the compact hero/panel variants if needed.
  final bool showGlow;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.29);
    return Semantics(
      label: '点迹 PointTrail 标志',
      image: true,
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF1D4B48), Color(0xFF12313A)],
            ),
            border: Border.all(color: const Color(0xFF2F6059), width: 1),
            boxShadow: showGlow
                ? <BoxShadow>[
                    BoxShadow(
                      color: PtColors.accent.withValues(alpha: 0.10),
                      blurRadius: size * 0.6,
                      spreadRadius: 1,
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.36),
                      blurRadius: size * 0.35,
                      offset: Offset(0, size * 0.12),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: CustomPaint(
              size: Size.square(size * 0.62),
              painter: const CubeGlyphPainter(
                color: PtColors.accent,
                strokeWidth: 1.8,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the wireframe isometric cube used by [BrandMark] and the idle hero.
class CubeGlyphPainter extends CustomPainter {
  const CubeGlyphPainter({required this.color, this.strokeWidth = 1.8});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    Offset p(double x, double y) => Offset(x * w, y * h);
    final top = p(0.5, 0.045);
    final upperRight = p(0.945, 0.275);
    final lowerRight = p(0.945, 0.725);
    final bottom = p(0.5, 0.955);
    final lowerLeft = p(0.055, 0.725);
    final upperLeft = p(0.055, 0.275);
    final center = p(0.5, 0.5);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final hexagon = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..lineTo(lowerRight.dx, lowerRight.dy)
      ..lineTo(bottom.dx, bottom.dy)
      ..lineTo(lowerLeft.dx, lowerLeft.dy)
      ..lineTo(upperLeft.dx, upperLeft.dy)
      ..close();
    canvas.drawPath(hexagon, paint);

    final spokes = Path()
      ..moveTo(center.dx, center.dy)
      ..lineTo(upperLeft.dx, upperLeft.dy)
      ..moveTo(center.dx, center.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..moveTo(center.dx, center.dy)
      ..lineTo(bottom.dx, bottom.dy);
    canvas.drawPath(spokes, paint);

    // A faint highlight on the top face gives the glyph some depth.
    final face = Path()
      ..moveTo(top.dx, top.dy)
      ..lineTo(upperRight.dx, upperRight.dy)
      ..lineTo(center.dx, center.dy)
      ..lineTo(upperLeft.dx, upperLeft.dy)
      ..close();
    canvas.drawPath(face, Paint()..color = color.withValues(alpha: 0.16));
  }

  @override
  bool shouldRepaint(covariant CubeGlyphPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}

/// Paints the cube glyph at an arbitrary size (used by the hero illustration).
class CubeGlyph extends StatelessWidget {
  const CubeGlyph({super.key, this.size = 36, this.color = PtColors.accent});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: CubeGlyphPainter(color: color, strokeWidth: size * 0.05),
    );
  }
}
