import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Ditredi-compatible cloud figure whose per-vertex colours come from a reused
/// ARGB buffer supplied by the viewer controller (0.25 dynamic colour path:
/// camera-distance gradient + Focus modulation).
///
/// Only used when dynamic colours are active. Existing static colour modes
/// keep the original `Group3D(Point3D)` path unchanged. The figure never
/// filters points: it paints every point in [points], exactly like ditredi's
/// Point3DPainter, but reads the colour from `colorProvider()[i]` instead of
/// the immutable `Point3D.color`.
class DynamicPointCloud3D implements Model3D<DynamicPointCloud3D> {
  DynamicPointCloud3D({required this.points, required this.colorProvider});

  final List<Point3D> points;

  /// Returns the current reused colour buffer (one ARGB int per point) or null
  /// when not ready (falls back to each Point3D's base colour).
  final Int32List? Function() colorProvider;

  static final vm.Vector3 _p = vm.Vector3.zero();

  @override
  int verticesCount() => points.length * 6;

  @override
  void paint(
    DiTreDiConfig config,
    DiTreDiController controller,
    PaintViewPort viewPort,
    Model3D model,
    vm.Matrix4 matrix,
    int vertexIndex,
    Float32List zIndices,
    Int32List colors,
    Float32List vertices,
  ) {
    final buffer = colorProvider();
    final hasBuffer = buffer != null && buffer.length == points.length;
    final fallback = config.defaultColorPoints.toARGB32();
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final p = _p..setFrom(point.position);
      matrix.perspectiveTransform(p);

      final zBase = vertexIndex ~/ 3;
      zIndices[zBase + 0] = p.z;
      zIndices[zBase + 1] = p.z;

      final base = (vertexIndex + i * 6) * 2;
      if (viewPort.isVectorVisible(p)) {
        final int vertexColor = hasBuffer
            ? buffer[i]
            : (point.color?.toARGB32() ?? fallback);
        for (var k = 0; k < 6; k++) {
          colors[vertexIndex + i * 6 + k] = vertexColor;
        }
        final dx = (point.width ?? config.defaultPointWidth) * 0.5;
        vertices[base + 00] = p.x - dx;
        vertices[base + 01] = p.y - dx;
        vertices[base + 02] = p.x - dx;
        vertices[base + 03] = p.y + dx;
        vertices[base + 04] = p.x + dx;
        vertices[base + 05] = p.y + dx;
        vertices[base + 06] = p.x + dx;
        vertices[base + 07] = p.y + dx;
        vertices[base + 08] = p.x + dx;
        vertices[base + 09] = p.y - dx;
        vertices[base + 10] = p.x - dx;
        vertices[base + 11] = p.y - dx;
      } else {
        for (var k = 0; k < 12; k++) {
          vertices[base + k] = 0;
        }
      }
    }
  }

  @override
  DynamicPointCloud3D clone() =>
      DynamicPointCloud3D(points: points, colorProvider: colorProvider);

  @override
  List<Point3D> toPoints() => points;

  @override
  List<Line3D> toLines() => const <Line3D>[];

  @override
  vm.Aabb3 getBounds() {
    if (points.isEmpty) {
      return vm.Aabb3.minMax(vm.Vector3.zero(), vm.Vector3.zero());
    }
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;
    var maxZ = double.negativeInfinity;
    for (final p in points) {
      final v = p.position;
      if (v.x < minX) minX = v.x;
      if (v.y < minY) minY = v.y;
      if (v.z < minZ) minZ = v.z;
      if (v.x > maxX) maxX = v.x;
      if (v.y > maxY) maxY = v.y;
      if (v.z > maxZ) maxZ = v.z;
    }
    return vm.Aabb3.minMax(
      vm.Vector3(minX, minY, minZ),
      vm.Vector3(maxX, maxY, maxZ),
    );
  }
}
