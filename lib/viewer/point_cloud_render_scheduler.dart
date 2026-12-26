import 'dart:typed_data';

import 'chunk_manager.dart';
import 'viewer_settings.dart';
import 'visibility_manager.dart';

/// Snapshot of what the renderer should draw this frame (Phase 1).
///
/// Metric semantics (never mix these):
/// * [visibleChunkPointCount] — Σ pointCount of chunks passing the AABB /
///   frustum test. Before point-level clipping, selection mask and gesture
///   stride; ignores them.
/// * [submittedPointCount] — points the cloud figure will actually iterate and
///   write into the vertex buffers: visible-chunk points, filtered by the
///   selection mask when active, sampled by [submittedStride] while the
///   gesture LOD is active (the same stride the figure applies). Excludes
///   axes/trajectory/ring.
/// * `visiblePointCount` is NOT stored here: it can only be known after each
///   point is transformed and passed through `viewPort.isVectorVisible` during
///   the paint (ChunkedPointCloud3D callback → controller).
///
/// [allVisible] is true when culling is unavailable/unusable (null frustum,
/// zero viewport, no chunks) — metrics fall back to the full display/chunk
/// counts and nothing may be hidden on such a frame.
class ViewerRenderPlan {
  int generation = 0;
  bool usesChunkPath = false;
  bool allVisible = true;
  int visibleChunkCount = 0;
  int visibleChunkPointCount = 0;
  int submittedPointCount = 0;
  int submittedStride = 1;

  /// Point budget applied on this frame: the interaction budget while
  /// [interacting], otherwise the persistent render-only quality budget
  /// ([kViewerStaticRenderPointLimit]). 0 when no chunk path exists.
  int pointBudget = 0;

  /// True when this plan came from an active camera gesture (interaction LOD
  /// budget); false for static / live-follow persistent-budget frames.
  bool interacting = false;

  Uint32List _visibleChunkIndices = Uint32List(0);

  /// The first [visibleChunkCount] entries are indices into
  /// `ChunkManager.chunks` (in ascending chunk order).
  Uint32List get visibleChunkIndices => _visibleChunkIndices;
}

/// Phase 1 render scheduler: ChunkManager + frustum → ViewerRenderPlan.
///
/// Responsibilities deliberately limited to:
/// 1. cull chunks through [VisibilityManager],
/// 2. compute the three counter inputs owned by the plan
///    (`visibleChunkPointCount`, `submittedPointCount`, stride),
/// 3. reuse its typed buffers (no per-frame chunk/box/Vector allocations).
///
/// Preload, LODManager and ChunkCache arrive in later phases and will extend
/// this coordinator; it never touches raw points, picking or selection data.
class PointCloudRenderScheduler {
  final VisibilityManager _visibility = VisibilityManager();
  final ViewerRenderPlan plan = ViewerRenderPlan();
  int _lastVisibleChunkCapacity = 0;

  VisibilityManager get visibility => _visibility;

  /// Recomputes [plan] in place and returns it.
  ///
  /// * [chunkManager] null / no chunks → `usesChunkPath=false` (controller
  ///   keeps the legacy full-list rendering path + fallback metrics);
  /// * [frustum] null / unusable → all chunks visible (fallback, no culling);
  /// * [selectedMask] (one entry per display index, non-zero = selected) is
  ///   optional; when present it filters submitted points (selection active);
  ///   selection *computation* stays on the full display set in the controller;
  /// * [interacting] applies the existing temporary gesture LOD using
  ///   [interactionPointLimit] (same stride rule as the old
  ///   `_downsamplePoints`: `ceil(candidateCount / limit)`).
  ViewerRenderPlan update({
    required ChunkManager? chunkManager,
    required ViewerFrustum? frustum,
    bool interacting = false,
    int interactionPointLimit = kViewerInteractionPointLimit,
    int staticPointLimit = kViewerStaticRenderPointLimit,
    Uint8List? selectedMask,
  }) {
    plan.generation++;
    if (chunkManager == null || chunkManager.chunks.isEmpty) {
      plan
        ..usesChunkPath = false
        ..allVisible = true
        ..visibleChunkCount = 0
        ..visibleChunkPointCount = 0
        ..submittedPointCount = 0
        ..submittedStride = 1
        ..pointBudget = 0
        ..interacting = false;
      return plan;
    }
    final chunks = chunkManager.chunks;
    final visCount = _visibility.selectVisible(
      frustum: frustum,
      boxes: chunkManager.boxes,
    );
    plan.usesChunkPath = true;
    plan.allVisible = frustum == null || !frustum.isUsable;
    plan.visibleChunkCount = visCount;
    if (_lastVisibleChunkCapacity < visCount) {
      _lastVisibleChunkCapacity = visCount;
      plan._visibleChunkIndices = Uint32List(visCount);
    }
    var visiblePoints = 0;
    var candidates = 0;
    final mask = selectedMask;
    final visBuffer = _visibility.buffer;
    final out = plan._visibleChunkIndices;
    for (var k = 0; k < visCount; k++) {
      final chunkIndex = visBuffer[k];
      out[k] = chunkIndex;
      final chunk = chunks[chunkIndex];
      visiblePoints += chunk.pointCount;
      if (mask == null) {
        candidates += chunk.pointCount;
      } else {
        final indices = chunk.displayIndices;
        for (var j = 0; j < indices.length; j++) {
          if (mask[indices[j]] != 0) candidates++;
        }
      }
    }
    // Phase 2 / P2-2: the render-only point budget applies on EVERY frame,
    // not just while a touch gesture is active. Interaction uses the
    // interaction budget; static / live-follow frames use the persistent
    // quality budget. Only the submitted set is strided — data, display,
    // picking, selection and Focus remain full-display. Stride rule is the
    // existing deterministic ceil(candidates / budget).
    final int limit;
    if (interacting) {
      limit = interactionPointLimit > 0
          ? interactionPointLimit
          : kViewerInteractionPointLimit;
    } else {
      limit = staticPointLimit > 0
          ? staticPointLimit
          : kViewerStaticRenderPointLimit;
    }
    final stride = candidates > limit ? (candidates / limit).ceil() : 1;
    plan
      ..interacting = interacting
      ..pointBudget = limit
      ..visibleChunkPointCount = visiblePoints
      ..submittedStride = stride
      ..submittedPointCount = candidates == 0
          ? 0
          : ((candidates - 1) ~/ stride) + 1;
    return plan;
  }

  void clear() {
    _visibility.clear();
    plan
      ..usesChunkPath = false
      ..allVisible = true
      ..visibleChunkCount = 0
      ..visibleChunkPointCount = 0
      ..submittedPointCount = 0
      ..submittedStride = 1
      ..pointBudget = 0
      ..interacting = false;
  }
}
