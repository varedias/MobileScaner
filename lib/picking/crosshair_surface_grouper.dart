// v0.40 picking architecture — phase 2: crosshair grouping facade.
//
// Thin composition service for future wiring (no UI is changed in phase 2):
//   1. collect the phase-2 raw candidate pool near the crosshair with the
//      controller's shared projection/mask/pose-clip path (not the legacy 12
//      cap, no mutation of the display set);
//   2. build the camera-space depth frame in source metres;
//   3. run the independent SurfaceGroupingService.
//
// This does NOT touch _confirmMeasurePoint / measurement drafts / HUD; the
// existing v0.38 confirmation path stays exactly as before.
import 'dart:ui' show Offset;

import '../viewer/point_cloud_viewer.dart' show PointCloudViewerController;
import 'camera_depth_axis.dart';
import 'surface_grouping_result.dart';
import 'surface_grouping_service.dart';

class CrosshairSurfaceGrouper {
  const CrosshairSurfaceGrouper({
    this.poolRadius = 16.0,
    this.maxPoolCandidates = 512,
    this.maxScanPoints = 500000,
    this.service = const SurfaceGroupingService(),
  });

  /// Screen-pixel radius around the crosshair for raw pool collection; use the
  /// measurement "吸附" radius (8 / 16 / 26 px) when wiring future UI.
  final double poolRadius;

  /// Cap for the raw pool returned by `collectPickCandidatesAt` (default 512,
  /// never the legacy 12).
  final int maxPoolCandidates;

  /// Display-scan budget passed to `collectPickCandidatesAt` (default 500000).
  final int maxScanPoints;

  /// Layering/clustering service (independent, testable on its own).
  final SurfaceGroupingService service;

  /// Groups the raw candidates around [center] (defaults to canvas centre = the
  /// measurement crosshair) into independent SurfaceCandidate groups.
  ///
  /// Statistics in the returned result refer to the **pool passed to the
  /// service** (i.e. after collector cap/scan budget); the collector cap is
  /// applied before service's own `maxInputCandidates` cap. Read-only with
  /// respect to the controller (no camera/selection/display changes).
  SurfaceGroupingResult group(
    PointCloudViewerController controller, {
    Offset? center,
  }) {
    final c = center ?? controller.viewerSize.center(Offset.zero);
    final pool = controller.collectPickCandidatesAt(
      c,
      radius: poolRadius,
      maxCandidates: maxPoolCandidates,
      maxScanPoints: maxScanPoints,
    );
    final axis = CameraDepthAxis(
      originSource: controller.cameraWorldPositionSource,
      forwardSource: controller.cameraForwardSource,
    );
    return service.analyze(pool, camera: axis);
  }
}
