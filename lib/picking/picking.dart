// v0.39 picking architecture — phase 1 public surface.
//
// New data structures for the future surface-aware picking pipeline:
//   * SurfaceModel / PlaneModel        — explicit local geometric models
//   * SurfaceCandidate                 — a local group of raw candidates
//   * GeometricPickResult              — final computed measurement position
//
// Raw point candidates remain the existing ViewerPickCandidate in
// lib/viewer/point_cloud_viewer.dart. Phase 1 is additive: nothing in the
// current point-picking path imports this barrel yet, so v0.38 selection
// behaviour (ordering, snap radius, 90 ms debounce, candidate cap, confirm,
// measurement flows) is unchanged.
export 'geometric_pick_result.dart';
export 'surface_candidate.dart';
export 'surface_model.dart';
