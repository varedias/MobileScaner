// v0.39 picking architecture — phase 1 public surface.
//
// New data structures for the future surface-aware picking pipeline:
//   * SurfaceModel / PlaneModel        — explicit local geometric models
//   * SurfaceCandidate                 — a local group of raw candidates
//   * GeometricPickResult              — final computed measurement position
//   * CameraDepthAxis                  — source-metre camera depth frame
//   * SurfaceQuality                   — per-group geometric quality
//   * SurfaceGroupingService           — depth layering + local clustering
//   * CrosshairSurfaceGrouper          — collector + axis + service facade
//   * SurfacePickService               — phase-3 auto recommendation + manual target
//   * SurfaceSnapService               — phase-4 lock state machine (AUTO/LOCKED/SWITCH)
//   * SurfaceLockConstraint / CameraRay — world-space lock constraint + crosshair ray
//   * SurfaceGeometrySnapper / SurfaceGeometryAttempt — phase-5 local plane snap + confidence
//   * DepthLayer / SurfaceGroupingResult / SurfaceGroupingStats
//
// Raw point candidates remain the existing ViewerPickCandidate in
// lib/viewer/point_cloud_viewer.dart. Phase 1 is additive: nothing in the
// current point-picking path imports this barrel yet, so v0.38 selection
// behaviour (ordering, snap radius, 90 ms debounce, candidate cap, confirm,
// measurement flows) is unchanged.
export 'camera_depth_axis.dart';
export 'crosshair_surface_grouper.dart';
export 'geometric_pick_result.dart';
export 'robust_plane_fit.dart';
export 'surface_candidate.dart';
export 'surface_grouping_result.dart';
export 'surface_grouping_service.dart';
export 'surface_model.dart';
export 'surface_geometry_snap.dart';
export 'surface_lock.dart';
export 'surface_pick_service.dart';
export 'surface_snap_service.dart';
export 'surface_quality.dart';
