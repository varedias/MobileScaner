import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Size;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'viewer_pose.dart';

/// Default **vertical** field of view for the 0.26 first-person camera.
///
/// On the phone's ~20:9 landscape viewport this is ≈109° horizontal; on 16:9
/// it is ≈96° horizontal. Chosen as a moderate first-person FOV: clearly wider
/// than a 60° horizontal view, without the strong edge stretch of a very wide
/// lens. Configurable via [ViewerFirstPersonConfig.fovDegrees] /
/// `PointCloudViewerController.setFirstPersonFov`.
const double kViewerFirstPersonFovDegrees = 65.0;
const double kViewerFirstPersonMinFovDegrees = 35.0;
const double kViewerFirstPersonMaxFovDegrees = 85.0;

/// Near/far planes for the first-person perspective camera (metres). They are
/// standard projection clipping planes: behind/nearer-than-near and
/// beyond-far points cannot be shown by a perspective camera. They are NOT a
/// data/visibility filter — source points, display points and the render list
/// are untouched (only the normal viewport/frustum cull applies, as before).
const double kViewerFirstPersonNearMeters = 0.08;
const double kViewerFirstPersonFarMeters = 300.0;

/// First-person zoom limits (multiplier on the base userScale=3.0). Pinch zoom
/// stays available; this only prevents degenerate zero/astronomical framing.
const double kViewerFirstPersonMinUserScale = 0.5;
const double kViewerFirstPersonMaxUserScale = 12.0;

/// Reference depth for the optional **orthographic** first-person projection:
/// an object at this distance appears the same size as under the perspective
/// FOV at the same zoom. Keeps toggling 透视→正交 from suddenly magnifying the
/// whole cloud (an orthographic focal in px/m would otherwise be ~5× larger
/// than the perspective focal for typical depths). Only the optional
/// orthographic first-person option uses this; free-orbit orthographic is
/// unchanged.
const double kViewerFirstPersonOrthoReferenceDepthMeters = 5.0;

/// Tunables for the first-person camera. Copy with [copyWith] to change FOV or
/// clipping planes; values are sanitised when used.
class ViewerFirstPersonConfig {
  const ViewerFirstPersonConfig({
    this.fovDegrees = kViewerFirstPersonFovDegrees,
    this.nearMeters = kViewerFirstPersonNearMeters,
    this.farMeters = kViewerFirstPersonFarMeters,
    this.minUserScale = kViewerFirstPersonMinUserScale,
    this.maxUserScale = kViewerFirstPersonMaxUserScale,
  });

  /// Vertical field of view in degrees (35–85 valid; clamped).
  final double fovDegrees;
  final double nearMeters;
  final double farMeters;
  final double minUserScale;
  final double maxUserScale;

  double get sanitizedFov => fovDegrees.isFinite
      ? fovDegrees.clamp(
          kViewerFirstPersonMinFovDegrees,
          kViewerFirstPersonMaxFovDegrees,
        )
      : kViewerFirstPersonFovDegrees;

  double get sanitizedNear => nearMeters.isFinite && nearMeters >= 0.01
      ? nearMeters
      : kViewerFirstPersonNearMeters;

  double get sanitizedFar {
    final n = sanitizedNear;
    return farMeters.isFinite && farMeters > n + 1.0
        ? farMeters
        : math.max(kViewerFirstPersonFarMeters, n + 2.0);
  }

  ViewerFirstPersonConfig copyWith({
    double? fovDegrees,
    double? nearMeters,
    double? farMeters,
    double? minUserScale,
    double? maxUserScale,
  }) => ViewerFirstPersonConfig(
    fovDegrees: fovDegrees ?? this.fovDegrees,
    nearMeters: nearMeters ?? this.nearMeters,
    farMeters: farMeters ?? this.farMeters,
    minUserScale: minUserScale ?? this.minUserScale,
    maxUserScale: maxUserScale ?? this.maxUserScale,
  );
}

/// True-perspective / first-person projection for one camera pose.
///
/// Geometry convention (same as [ViewerCameraPose] / the 0.25 pose camera):
/// vertices arrive **relative to the camera anchor** (world point − anchor;
/// the controller's `-pivot` transform is the anchor). For a relative point
/// `q`:
///
///   x_cam = right · q      (screen right)
///   y_cam = up · q         (screen up)
///   d     = forward · q    (depth in front of the camera, > 0 in front)
///
/// Focal length in logical pixels is derived from the vertical FOV and the
/// viewport height: `f = (H/2) / tan(vFov/2) · (userScale / 3.0)`.
/// `userScale = 3.0` is the neutral first-person zoom (FOV as configured);
/// pinching to 6.0 doubles the focal length (2× zoom), etc.
///
/// The returned homogeneous matrix is consumed by `Matrix4.perspectiveTransform`
/// (ditredi / DynamicPointCloud3D / picking all call it):
///   screen = (f · x_cam / d, −f · y_cam / d)         (perspective)
///   screen = (f/5 · x_cam, −f/5 · y_cam)              (orthographic option)
/// and z is mapped to NDC [−1, 1] for depth in [near, far]. The painter uses
/// that z range as the near/far clip; behind-camera points fall outside it.
class FirstPersonCameraProjection {
  const FirstPersonCameraProjection._();

  /// Focal length in logical pixels for the given viewport/FOV/userScale.
  static double focalPixels({
    required Size viewport,
    required double fovDegrees,
    required double userScale,
    double baseUserScale = 3.0,
  }) {
    if (viewport.width <= 0 || viewport.height <= 0) return 0;
    final v = fovDegrees.isFinite ? fovDegrees : kViewerFirstPersonFovDegrees;
    final half = (v.clamp(5.0, 170.0) * math.pi / 180.0) / 2.0;
    final tanHalf = math.tan(half);
    if (!(tanHalf > 1e-6)) return 0;
    final zoom = baseUserScale > 1e-6 ? userScale / baseUserScale : 1.0;
    return (viewport.height / 2.0) / tanHalf * zoom;
  }

  /// Horizontal FOV (degrees) for the given viewport/FOV; diagnostic/tests.
  static double horizontalFovDegrees({
    required Size viewport,
    required double fovDegrees,
  }) {
    if (viewport.width <= 0 || viewport.height <= 0) return 0;
    final v = fovDegrees.isFinite ? fovDegrees : kViewerFirstPersonFovDegrees;
    final tanV = math.tan((v * math.pi / 180.0) / 2.0);
    final tanH = tanV * (viewport.width / viewport.height);
    return math.atan(tanH) * 2.0 * 180.0 / math.pi;
  }

  /// Builds the projection matrix for [pose] (only its orientation basis is
  /// used; the camera anchor must already be the origin of the incoming
  /// relative vertices). [perspective] false gives an orthographic
  /// first-person view using the same FOV-derived framing.
  static vm.Matrix4 buildMatrix({
    required ViewerCameraPose pose,
    required Size viewport,
    required bool perspective,
    required ViewerFirstPersonConfig config,
    required double userScale,
    double baseUserScale = 3.0,
  }) {
    final fov = config.sanitizedFov;
    final near = config.sanitizedNear;
    final far = config.sanitizedFar;
    final f = focalPixels(
      viewport: viewport,
      fovDegrees: fov,
      userScale: userScale,
      baseUserScale: baseUserScale,
    );
    final r = pose.right;
    final u = pose.up;
    final fw = pose.forward;
    final m = vm.Matrix4.identity();
    if (perspective) {
      // z_ndc = ((far+near)/(far−near)) + ((−2·far·near)/(far−near)) / d
      // (numerator: A·(forward·q) + C; denominator d = forward·q).
      final a = (far + near) / (far - near);
      final c = -2.0 * far * near / (far - near);
      m.setRow(0, vm.Vector4(f * r.x, f * r.y, f * r.z, 0));
      m.setRow(1, vm.Vector4(-f * u.x, -f * u.y, -f * u.z, 0));
      m.setRow(2, vm.Vector4(a * fw.x, a * fw.y, a * fw.z, c));
      m.setRow(3, vm.Vector4(fw.x, fw.y, fw.z, 0));
    } else {
      // Orthographic first-person: pixels-per-metre chosen so an object at
      // [kViewerFirstPersonOrthoReferenceDepthMeters] looks the same size as
      // under the FOV perspective; depth mapped linearly to NDC for the near/
      // far clip. This avoids a sudden 5× zoom when toggling 透视→正交.
      final of = f / kViewerFirstPersonOrthoReferenceDepthMeters;
      final a = 2.0 / (far - near);
      final c = -(far + near) / (far - near);
      m.setRow(0, vm.Vector4(of * r.x, of * r.y, of * r.z, 0));
      m.setRow(1, vm.Vector4(-of * u.x, -of * u.y, -of * u.z, 0));
      m.setRow(2, vm.Vector4(a * fw.x, a * fw.y, a * fw.z, c));
      m.setRow(3, vm.Vector4(0, 0, 0, 1));
    }
    return m;
  }
}
