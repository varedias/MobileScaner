import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'chunk_manager.dart';
import 'dynamic_cloud_figure.dart';
import 'point_cloud_render_scheduler.dart';

/// Ditredi `Model3D` that writes ONLY the chunks in [plan] into the painter's
/// shared typed buffers (Phase 1).
///
/// Extends [DynamicPointCloud3D] so existing callers/tests that treat the
/// dynamic cloud as a `DynamicPointCloud3D` keep working; `points` is still
/// the complete active base list (aligned with display indices) — only the
/// *iteration* inside `paint` is restricted to the plan's visible chunks.
///
/// * `verticesCount = plan.submittedPointCount * 6` — exactly the points the
///   scheduler counted (visible chunks ∩ selection mask, with the same gesture
///   LOD stride). Axes / trajectory / ring are separate figures added by the
///   controller and are not counted here.
/// * `paint` iterates visible chunk indices in the same order as the scheduler;
///   skipped points (selection mask / stride) are not transformed and write no
///   vertices. Invisible points (`isVectorVisible == false`) write zero-area
///   vertices exactly like [DynamicPointCloud3D], and are NOT counted in
///   [lastVisiblePointCount].
/// * Colour lookup uses the **display index** into the controller's full
///   `Int32List` colour buffer (length = displayPointCount), or the base
///   point's own colour when no dynamic buffer is active.
/// * The figure never calls `drawVertices`; the painter still submits the whole
///   scene once from the reused buffers.
class ChunkedPointCloud3D extends DynamicPointCloud3D {
  ChunkedPointCloud3D({
    required super.points,
    required super.colorProvider,
    required this.chunks,
    required this.plan,
    this.selectedMask,
    this.onVisiblePointCount,
    this.colorModulator,
    this.outgoingIndices,
    this.outgoingAlphas,
  });

  /// `ChunkManager.chunks` (display index arrays + tight AABBs).
  final List<ViewerChunk> chunks;

  /// Reused plan filled by `PointCloudRenderScheduler.update`.
  final ViewerRenderPlan plan;

  /// Optional selection mask (one byte per display index, non-zero = selected).
  final Uint8List? selectedMask;

  /// Called at the end of every paint with the number of cloud points whose
  /// transformed position passed `viewPort.isVectorVisible` (point-level
  /// clipping; excludes axes/trajectory/ring; includes partially occluded
  /// points — NOT a count of distinguishable pixels).
  final void Function(int count)? onVisiblePointCount;

  /// P2.7/P2 visual smoothing: optional per-point colour transform applied to
  /// the resolved vertex colour (colour interpolation between anchor passes +
  /// per-point fade-in alpha). Input/output are ARGB ints.
  final int Function(int displayIndex, int baseColor)? colorModulator;

  /// P2.7/P2 fade-out transition overlay: display indices removed from the
  /// submitted plan recently. Drawn in the SAME drawVertices call as a bounded
  /// transient overlay (not part of submittedPointCount / budget and not
  /// counted in visiblePointCount); alphas align with [outgoingAlphas].
  final List<int>? outgoingIndices;
  final List<double>? outgoingAlphas;

  int get _outgoingCount =>
      plan.stableSampling ? (outgoingIndices?.length ?? 0) : 0;

  /// Result of the most recent [paint] (diagnostics/tests).
  int lastVisiblePointCount = 0;

  static final vm.Vector3 _p = vm.Vector3.zero();

  @override
  int verticesCount() => (plan.submittedPointCount + _outgoingCount) * 6;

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
    var submitted = 0;
    var visibleCount = 0;

    /// Writes one submitted point at the next vertex slot (identical vertex/
    /// z/colour math for the stable and legacy paths). [outgoingAlpha] is only
    /// used by the fade-out overlay; such points are not counted as visible
    /// cloud points.
    void emit(int index, {double? outgoingAlpha, bool countVisible = true}) {
      final point = points[index];
      final p = _p..setFrom(point.position);
      matrix.perspectiveTransform(p);
      final zBase = vertexIndex ~/ 3 + submitted * 2;
      zIndices[zBase] = p.z;
      zIndices[zBase + 1] = p.z;
      final base = (vertexIndex + submitted * 6) * 2;
      if (viewPort.isVectorVisible(p)) {
        if (countVisible) visibleCount++;
        final int baseColor = hasBuffer
            ? buffer[index]
            : (point.color?.toARGB32() ?? fallback);
        var vertexColor = colorModulator != null
            ? colorModulator!(index, baseColor)
            : baseColor;
        if (outgoingAlpha != null) {
          final a0 = (vertexColor >>> 24) & 0xFF;
          final a = (a0 * outgoingAlpha.clamp(0.0, 1.0)).round() & 0xFF;
          vertexColor = (vertexColor & 0x00FFFFFF) | (a << 24);
        }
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

    if (plan.stableSampling) {
      // P2.7: the scheduler already chose a stable world-cell submitted set
      // (mask applied there). Paint iterates ONLY those display indices — no
      // global ordinal/stride, no re-derivation. Order is chunk/staple order.
      final list = plan.submittedDisplayIndices;
      final n = plan.submittedIndexCount;
      for (var s = 0; s < n; s++) {
        emit(list[s]);
      }
      // P2: fade-out overlay (removed points fading to alpha 0 over ~180 ms).
      // Same single draw / same buffers; transient and explicitly bounded.
      final outgoing = outgoingIndices;
      if (outgoing != null && outgoing.isNotEmpty) {
        final alphas = outgoingAlphas;
        for (var k = 0; k < outgoing.length; k++) {
          final idx = outgoing[k];
          if (idx < 0 || idx >= points.length) continue;
          final a = (alphas != null && k < alphas.length) ? alphas[k] : 1.0;
          if (a <= 0) continue;
          emit(idx, outgoingAlpha: a, countVisible: false);
        }
      }
    } else {
      // Legacy / hand-built plans (and pre-P2.7 fallback tests): global
      // candidate-ordinal stride over visible chunks.
      final stride = plan.submittedStride > 0 ? plan.submittedStride : 1;
      final chunkIndices = plan.visibleChunkIndices;
      final visibleChunkCount = plan.visibleChunkCount;
      var candidateOrdinal = 0;
      for (var ci = 0; ci < visibleChunkCount; ci++) {
        final chunk = chunks[chunkIndices[ci]];
        final indices = chunk.displayIndices;
        for (var j = 0; j < indices.length; j++) {
          final index = indices[j];
          if (mask != null && mask[index] == 0) continue;
          final use = (candidateOrdinal % stride) == 0;
          candidateOrdinal++;
          if (!use) continue;
          emit(index);
        }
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

/// Static-colour (height / flat, Focus off) variant of the chunked cloud.
///
/// Extends [Group3D] so existing type checks (`isA<Group3D>`) and figure-count
/// tests keep their meaning; it delegates painting to a [ChunkedPointCloud3D]
/// with no dynamic colour buffer, so only the visible chunks are transformed
/// and written. The inherited empty `figures` list is never used for painting.
class ChunkedGroupCloud3D extends Group3D {
  ChunkedGroupCloud3D({
    required List<Point3D> points,
    required List<ViewerChunk> chunks,
    required ViewerRenderPlan plan,
    Uint8List? selectedMask,
    void Function(int count)? onVisiblePointCount,
  }) : _delegate = ChunkedPointCloud3D(
         points: points,
         chunks: chunks,
         plan: plan,
         colorProvider: () => null,
         selectedMask: selectedMask,
         onVisiblePointCount: onVisiblePointCount,
       ),
       super(const <Model3D>[]);

  final ChunkedPointCloud3D _delegate;

  int get lastVisiblePointCount => _delegate.lastVisiblePointCount;

  @override
  int verticesCount() => _delegate.verticesCount();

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
    _delegate.paint(
      config,
      controller,
      viewPort,
      model,
      matrix,
      vertexIndex,
      zIndices,
      colors,
      vertices,
    );
  }

  @override
  vm.Aabb3 getBounds() => _delegate.getBounds();
}
