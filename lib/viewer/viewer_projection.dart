import 'dart:math' as math;

import 'package:ditredi/ditredi.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Shared Orbit view-projection builder (Phase 1).
///
/// This is the **single source** of the legacy free-orbit / pose-fallback
/// matrix used by:
/// * `PointCloudScenePainter.paint` (actual drawing),
/// * `PointCloudViewerController._buildProjectionMatrix` (picking / selection),
/// * `ViewerFrustum` / `VisibilityManager` (AABB culling — same matrix + same
///   clip semantics as the painter).
///
/// It reproduces the original inline matrix composition exactly (same order,
/// same double precision, same perspective entry) so existing projection,
/// selection and picking behaviour is unchanged. First-person projection is
/// separate and shared through `FirstPersonCameraProjection.buildMatrix`.
///
/// Result: x/y are pixel offsets relative to the canvas centre; z is the
/// legacy orbit depth (only `z <= [kViewerOrbitMaxDepth]` is used by the
/// painter; there is **no near plane** in Orbit mode).
vm.Matrix4 composeOrbitViewMatrix(
  DiTreDiController camera,
  vm.Aabb3 bounds, {
  required bool perspective,
}) {
  final scale = camera.scale;
  final dx = bounds.center.x;
  final dy = bounds.center.y;
  final dz = bounds.center.z;
  final rotationX = camera.rotationX * (math.pi / 180.0);
  final rotationY = camera.rotationY * (math.pi / 180.0);
  final rotationZ = camera.rotationZ * (math.pi / 180.0);
  final matrix = vm.Matrix4.identity();
  if (perspective) {
    matrix.setEntry(3, 2, -0.001);
  }
  matrix
    ..translateByDouble(camera.translation.dx, camera.translation.dy, 0, 1.0)
    ..translateByDouble(-dx * scale, dy * scale, dz * scale, 1.0)
    ..scaleByDouble(scale, -scale, -scale, 1.0)
    ..translateByDouble(dx, dy, dz, 1.0)
    ..rotateX(rotationX)
    ..rotateY(rotationY)
    ..rotateZ(rotationZ)
    ..translateByDouble(-dx, -dy, -dz, 1.0);
  return matrix;
}

/// Clip-space semantics shared by Painter and ViewerFrustum (Phase 1).
///
/// Painter results are compared against:
/// * Orbit (orthographic and perspective): x/y in `[-halfW, halfW]` /
///   `[-halfH, halfH]`; `z <= [maxDepth]` (no lower bound / no near plane).
/// * First-person (perspective and orthographic): x/y in `[-halfW, halfW]` /
///   `[-halfH, halfH]`; z in `[-1, 1]` (NDC near..far).
///
/// `halfW/halfH` are half the logical viewport size; the same values the
/// painter uses for `_viewPortWidth/_viewPortHeight`.
class ViewerClipSpec {
  const ViewerClipSpec({
    required this.halfWidth,
    required this.halfHeight,
    required this.depthClip,
    this.maxDepth = kViewerOrbitMaxDepth,
  });

  final double halfWidth;
  final double halfHeight;

  /// True = first-person: z ∈ [-1, 1] (near/far). False = orbit: z ≤ maxDepth
  /// only (no near plane — orthographic orbit draws points on both sides).
  final bool depthClip;
  final double maxDepth;

  bool get isValid => halfWidth > 0 && halfHeight > 0;
}

/// Shared keeper of the legacy orbit depth limit (`PointCloudScenePainter`'s
/// former private `_maxDepth`). Kept in this shared file so culling and
/// drawing cannot drift apart.
const double kViewerOrbitMaxDepth = 5000.0;

/// Updates the painter-derived `camera.modelScale/viewScale` from the current
/// scene bounds + logical viewport size. Used by BOTH `PointCloudScenePainter`
/// (drawing) and `PointCloudViewerController` (picking/selection matrix +
/// ViewerFrustum planning) so `camera.scale` and the orbit matrix are the same
/// everywhere — culling and drawing cannot see different projections.
void prepareViewerCameraScale(
  DiTreDiController camera,
  vm.Aabb3 bounds, {
  required double viewportWidth,
  required double viewportHeight,
}) {
  final halfW = viewportWidth / 2;
  final halfH = viewportHeight / 2;
  if (halfW <= 0 || halfH <= 0) return;
  final spreadX = bounds.max.x - bounds.min.x;
  final spreadY = bounds.max.y - bounds.min.y;
  final spreadZ = bounds.max.z - bounds.min.z;
  final maxSpread = math.max(spreadX, math.max(spreadY, spreadZ));
  if (maxSpread > 0) camera.modelScale = 1 / maxSpread;
  camera.viewScale = math.min(halfW, halfH);
}
