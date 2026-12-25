import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'coverage_palette.dart';
import 'point_cloud_viewer.dart';

/// Independent Coverage Heatmap overlay layer (0.25).
///
/// Draws semi-transparent horizontal cell squares (from `CoverageResult`) in
/// the same projection as the point cloud, **on top of** the cloud with a low
/// fill alpha + outlines so the original points stay visible. It never changes
/// point colours/data and can be toggled off. Cells are only drawn while the
/// controller's coverage layer is enabled; the assessment itself is a local
/// evidence heuristic (not a completion percentage).
class ViewerCoverageOverlayPainter extends CustomPainter {
  ViewerCoverageOverlayPainter({
    required this.controller,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final PointCloudViewerController controller;

  static const double fillAlpha = 0.20;
  static const double strokeAlpha = 0.72;

  @override
  void paint(Canvas canvas, Size size) {
    if (!controller.coverageEnabled) return;
    final result = controller.coverageResult;
    if (result == null || !result.available || result.cells.isEmpty) return;

    final fill = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..isAntiAlias = true;

    for (final cell in result.cells) {
      final c = cell.center;
      final ux = cell.axisU.x * cell.halfExtent;
      final uy = cell.axisU.y * cell.halfExtent;
      final uz = cell.axisU.z * cell.halfExtent;
      final vx = cell.axisV.x * cell.halfExtent;
      final vy = cell.axisV.y * cell.halfExtent;
      final vz = cell.axisV.z * cell.halfExtent;
      final a = controller.projectToScreen(
        vm.Vector3(c.x - ux - vx, c.y - uy - vy, c.z - uz - vz),
      );
      final b = controller.projectToScreen(
        vm.Vector3(c.x + ux - vx, c.y + uy - vy, c.z + uz - vz),
      );
      final d = controller.projectToScreen(
        vm.Vector3(c.x + ux + vx, c.y + uy + vy, c.z + uz + vz),
      );
      final e = controller.projectToScreen(
        vm.Vector3(c.x - ux + vx, c.y - uy + vy, c.z - uz + vz),
      );
      if (a == null || b == null || d == null || e == null) continue;
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy)
        ..lineTo(d.dx, d.dy)
        ..lineTo(e.dx, e.dy)
        ..close();
      final rgb = CoveragePalette.solidArgb(cell.coverage) & 0x00FFFFFF;
      fill.color = Color((((fillAlpha * 255).round()) << 24) | rgb);
      stroke.color = Color((((strokeAlpha * 255).round()) << 24) | rgb);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, stroke);
    }
  }

  @override
  bool shouldRepaint(covariant ViewerCoverageOverlayPainter oldDelegate) =>
      oldDelegate.controller != controller;
}
