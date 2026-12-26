import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'chunk_manager.dart';
import 'point_cloud_render_scheduler.dart';

/// Ditredi `Model3D` that writes ONLY the chunks in [plan] into the painter's
/// shared typed buffers (Phase 1).
///
/// * `verticesCount = plan.submittedPointCount * 6` — exactly the points the
///   scheduler counted (visible chunks ∩ selection mask, with the same gesture
///   LOD stride). Axes / trajectory / ring are separate figures added by the
///   controller and are not counted here.
/// * `paint` iterates visible chunk indices in the same order as the scheduler;
///   skipped points (selection mask / stride) are not transformed and write no
///   vertices. Invisible points (point-level `isVectorVisible == false`) write
///   zero-area vertices exactly like `DynamicPointCloud3D`, and are NOT counted
///   in `lastVisiblePointCount`.
/// * Colour lookup uses the **display index** into the controller's full
///   `Int32List` colour buffer (length = displayPointCount), or the base
///   point's own colour when no dynamic buffer is active (height/flat/Focus
///   off). No per-point `Point3D` copies are made here.
/// * The figure never calls `drawVertices`; the single painter call still
///   submits the whole scene from the reused buffers (one draw per paint).
class ChunkedPointCloud3D implements Model3D<ChunkedPointCloud3D> {
  ChunkedPointCloud3D({
    required this.points,
    required this.chunks,
    required this.plan,
    required this.colorProvider,
    this.selectedMask,
    this.onVisiblePointCount,
  });

  /// Active base colour list aligned with the display indices
  /// (`_displayPoints` in distance mode, `_heightPoints`/`_flatPoints` for
  /// static modes; all built in display order).
  final List<Point3D> points;

  /// `ChunkManager.chunks` (display index arrays + tight AABBs).
  final List<ViewerChunk> chunks;

  /// Reused plan filled by `PointCloudRenderScheduler.update`.
  final ViewerRenderPlan plan;

  /// Full-display ARGB buffer (indexed by display index) or null when the
  /// mode uses each base point's static colour.
  final Int32List? Function() colorProvider;

  /// Optional selection mask (one byte per display index, non-zero = selected).
  final Uint8List? selectedMask;

  /// Called at the end of every paint with the number of cloud points whose
  /// transformed position passed `viewPort.isVectorVisible` (point-level
  /// clipping; excludes axes/trajectory/ring; includes partially occluded
  /// points — NOT a count of distinguishable pixels).
  final void Function(int count)? onVisiblePointCount;

  /// Result of the most recent [paint] (diagnostics/tests).
  int lastVisiblePointCount = 0;

  static final vm.Vector3 _p = vm.Vector3.zero();

  @override
  int verticesCount() => plan.submittedPointCount * 6;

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
    final hasBuffer = buffer != null && buffer.length >= points.length;
    final fallback = config.defaultColorPoints.toARGB32();
    final mask = selectedMask;
    final stride = plan.submittedStride > 0 ? plan.submittedStride : 1;
    final chunkIndices = plan.visibleChunkIndices;
    final visibleChunkCount = plan.visibleChunkCount;
    var candidateOrdinal = 0;
    var submitted = 0;
    var visibleCount = 0;
    for (var ci = 0; ci < visibleChunkCount; ci++) {
      final chunk = chunks[chunkIndices[ci]];
      final indices = chunk.displayIndices;
      for (var j = 0; j < indices.length; j++) {
        final index = indices[j];
        if (mask != null && mask[index] == 0) continue;
        final use = (candidateOrdinal % stride) == 0;
        candidateOrdinal++;
        if (!use) continue;
        // `submitted` must stay within verticesCount()/6; plan is computed
        // with the identical filters/order by PointCloudRenderScheduler.
        final point = points[index];
        final p = _p..setFrom(point.position);
        matrix.perspectiveTransform(p);
        final zBase = vertexIndex ~/ 3 + submitted * 2;
        zIndices[zBase] = p.z;
        zIndices[zBase + 1] = p.z;
        final base = (vertexIndex + submitted * 6) * 2;
        if (viewPort.isVectorVisible(p)) {
          visibleCount++;
          final int vertexColor = hasBuffer
              ? buffer[index]
              : (point.color?.toARGB32() ?? fallback);
          final colorBase = vertexIndex + submitted * 6;
          colors[colorBase] = vertexColor;
          colors[colorBase + 1] = vertexColor;
          colors[colorBase + 2] = vertexColor;
          colors[colorBase + 3] = vertexColor;
          colors[colorBase + 4] = vertexColor;
          colors[colorBase + 5] = vertexColor;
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
        submitted++;
      }
    }
    lastVisiblePointCount = visibleCount;
    onVisiblePointCount?.call(visibleCount);
  }

  @override
  ChunkedPointCloud3D clone() => ChunkedPointCloud3D(
    points: points,
    chunks: chunks,
    plan: plan,
    colorProvider: colorProvider,
    selectedMask: selectedMask,
    onVisiblePointCount: onVisiblePointCount,
  );

  @override
  List<Point3D> toPoints() => points;

  @override
  List<Line3D> toLines() => const <Line3D>[];

  @override
  vm.Aabb3 getBounds() {
    final n = plan.visibleChunkCount;
    if (n <= 0) return vm.Aabb3.minMax(vm.Vector3.zero(), vm.Vector3.zero());
    final idx = plan.visibleChunkIndices;
    var b = chunks[idx[0]].bounds;
    var minX = b.minX, minY = b.minY, minZ = b.minZ;
    var maxX = b.maxX, maxY = b.maxY, maxZ = b.maxZ;
    for (var i = 1; i < n; i++) {
      b = chunks[idx[i]].bounds;
      if (b.minX < minX) minX = b.minX;
      if (b.minY < minY) minY = b.minY;
      if (b.minZ < minZ) minZ = b.minZ;
      if (b.maxX > maxX) maxX = b.maxX;
      if (b.maxY > maxY) maxY = b.maxY;
      if (b.maxZ > maxZ) maxZ = b.maxZ;
    }
    return vm.Aabb3.minMax(
      vm.Vector3(minX, minY, minZ),
      vm.Vector3(maxX, maxY, maxZ),
    );
  }
}
