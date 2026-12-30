// v0.39 picking architecture — phase 1: final geometric pick result.
//
// Relationship to the existing picking model:
//   raw point candidate : ViewerPickCandidate (existing, untouched)
//   surface group       : SurfaceCandidate (surface_candidate.dart)
//   final computed pick : GeometricPickResult (this file)
//
// A GeometricPickResult is the source-world measurement position that a
// future surface-aware picker would hand to the measurement tools, together
// with its provenance (anchor raw candidate, surface groups, model, residual,
// confidence). Phase 1 is additive only: the current page still confirms
// ViewerPickCandidate.sourcePosition directly, so no runtime behaviour changes.
import 'package:vector_math/vector_math_64.dart' as vm;

import '../viewer/point_cloud_viewer.dart' show ViewerPickCandidate;
import 'surface_candidate.dart';
import 'surface_model.dart';

/// How the final [GeometricPickResult.position] was produced.
enum GeometricPickKind {
  /// Directly an existing raw point candidate (v0.38 behaviour; no geometry
  /// inference). Created with [GeometricPickResult.rawPoint].
  rawPoint,

  /// A representative point of a [SurfaceCandidate] group (e.g. centroid in
  /// later phases; phase 1 can carry an explicit position + surface group).
  surfacePoint,

  /// Orthogonal projection of an anchor point onto a modelled plane.
  planeProjection,

  /// A point constrained by / computed on an edge or line model.
  edgePoint,

  /// A point computed at a corner / junction of surfaces.
  cornerPoint,

  /// Any other computed geometric pick not covered above.
  custom,
}

/// v0.43 phase 5: how the final result was snapped (more specific than
/// [GeometricPickKind], which stays the geometric kind).
enum GeometricSnapType {
  /// Legacy / explicit raw point without surface geometry.
  rawPoint,

  /// Raw point chosen as a surface anchor (AUTO recommendation / manual target).
  surfacePoint,

  /// Local plane geometry ray intersection on the locked surface (phase 5).
  planeSnap,

  /// v0.52 plane-first selection: nearest real point on the selected plane
  /// region to the current crosshair ray (the result position is that point).
  planeMemberSnap,

  /// Full-plane ray projection of the locked constraint (phase 4 path).
  planeProjection,

  /// Geometry snap failed/unreliable → fell back to a raw candidate of the
  /// CURRENT locked surface (never another surface).
  lockedRawFallback,
}

extension GeometricSnapTypeLabels on GeometricSnapType {
  String get label => switch (this) {
    GeometricSnapType.rawPoint => '原始点',
    GeometricSnapType.surfacePoint => '表面锚点',
    GeometricSnapType.planeSnap => '几何吸附',
    GeometricSnapType.planeMemberSnap => '面内点吸附',
    GeometricSnapType.planeProjection => '平面投影',
    GeometricSnapType.lockedRawFallback => '原始点回退',
  };
}

/// Display labels for [GeometricPickKind] (diagnostics / future UI).
extension GeometricPickKindLabels on GeometricPickKind {
  String get label => switch (this) {
    GeometricPickKind.rawPoint => '原始点',
    GeometricPickKind.surfacePoint => '表面点',
    GeometricPickKind.planeProjection => '平面投影',
    GeometricPickKind.edgePoint => '边线点',
    GeometricPickKind.cornerPoint => '角点',
    GeometricPickKind.custom => '自定义',
  };
}

/// Final computed measurement position (source world coordinates, metres) and
/// its provenance.
///
/// Distinct from:
/// * [ViewerPickCandidate] — one raw point candidate near the crosshair;
/// * [SurfaceCandidate] — a local group of raw candidates on one surface.
///
/// The position is finite source metres. [anchorRawCandidate] is the raw point
/// that anchored the calculation (required for [GeometricPickKind.rawPoint],
/// optional for computed results). [surfaceCandidates] are the surface groups
/// involved, primary group first. [model] is the explicit geometric model used
/// to compute the final position (e.g. a [PlaneModel] for plane projection),
/// and [residualMeters] records an optional non-negative fit/projection error.
///
/// Immutable value object: lists are copied and unmodifiable; vectors are
/// copied on construction and must be treated as read-only by callers.
class GeometricPickResult {
  /// Wraps an existing raw point candidate unchanged: the final position is
  /// exactly `rawCandidate.sourcePosition` (the behaviour of v0.38 picking).
  ///
  /// No surface group / model / residual is attached: a raw-point pick uses no
  /// geometry inference. This is the compatibility bridge between the old raw
  /// candidate model and the new result model (not wired into the page yet).
  factory GeometricPickResult.rawPoint(
    ViewerPickCandidate rawCandidate, {
    String? label,
    double? confidence,
    String? surfaceId,
    GeometricSnapType snapType = GeometricSnapType.rawPoint,
    List<SurfaceCandidate> surfaceCandidates = const <SurfaceCandidate>[],
    double? fittingError,
    int? supportPointCount,
  }) {
    final p = rawCandidate.sourcePosition;
    if (!_isFinite(p)) {
      throw ArgumentError.value(
        p,
        'rawCandidate.sourcePosition',
        'must contain only finite coordinates',
      );
    }
    return GeometricPickResult._(
      position: vm.Vector3.copy(p),
      kind: GeometricPickKind.rawPoint,
      anchorRawCandidate: rawCandidate,
      surfaceCandidates: List<SurfaceCandidate>.unmodifiable(surfaceCandidates),
      model: null,
      residualMeters: null,
      confidence: _validateConfidence(confidence),
      label: label,
      surfaceId:
          surfaceId ??
          (surfaceCandidates.isEmpty ? null : surfaceCandidates.first.id),
      snapType: snapType,
      fittingError: _validateFittingError(fittingError),
      supportPointCount: _validateSupportCount(supportPointCount),
    );
  }

  /// Creates a result whose [position] was computed by future geometry logic
  /// (surface representative point, plane projection, edge/corner point…).
  ///
  /// [kind] must not be [GeometricPickKind.rawPoint]; use the [rawPoint]
  /// factory for direct raw candidates. Phase 1 only stores the values — no
  /// computation / fitting is performed here.
  factory GeometricPickResult.computed({
    required vm.Vector3 position,
    required GeometricPickKind kind,
    List<SurfaceCandidate> surfaceCandidates = const <SurfaceCandidate>[],
    ViewerPickCandidate? anchorRawCandidate,
    SurfaceModel? model,
    double? residualMeters,
    double? confidence,
    String? label,
    String? surfaceId,
    GeometricSnapType? snapType,
    double? fittingError,
    int? supportPointCount,
  }) {
    if (kind == GeometricPickKind.rawPoint) {
      throw ArgumentError.value(
        kind,
        'kind',
        'use GeometricPickResult.rawPoint(...) for direct raw point picks',
      );
    }
    if (!_isFinite(position)) {
      throw ArgumentError.value(
        position,
        'position',
        'must contain only finite coordinates',
      );
    }
    return GeometricPickResult._(
      position: vm.Vector3.copy(position),
      kind: kind,
      anchorRawCandidate: anchorRawCandidate,
      surfaceCandidates: List<SurfaceCandidate>.unmodifiable(surfaceCandidates),
      model: model,
      residualMeters: _validateResidual(residualMeters),
      confidence: _validateConfidence(confidence),
      label: label,
      surfaceId:
          surfaceId ??
          (surfaceCandidates.isEmpty ? null : surfaceCandidates.first.id),
      snapType:
          snapType ??
          (kind == GeometricPickKind.planeProjection
              ? GeometricSnapType.planeProjection
              : GeometricSnapType.surfacePoint),
      fittingError: _validateFittingError(fittingError),
      supportPointCount: _validateSupportCount(supportPointCount),
    );
  }

  GeometricPickResult._({
    required vm.Vector3 position,
    required this.kind,
    required this.anchorRawCandidate,
    required this.surfaceCandidates,
    required this.model,
    required this.residualMeters,
    required this.confidence,
    required this.label,
    required this.surfaceId,
    required this.snapType,
    required this.fittingError,
    required this.supportPointCount,
  }) : _position = position;

  final vm.Vector3 _position;

  /// Final measurement position in source world coordinates (metres).
  /// Defensive copy; mutating the returned vector does not affect this result.
  vm.Vector3 get position => vm.Vector3.copy(_position);

  /// How [position] was produced.
  final GeometricPickKind kind;

  /// Raw point candidate that anchored this pick, if any. Always non-null for
  /// [GeometricPickKind.rawPoint] (and equal to the wrapped candidate).
  final ViewerPickCandidate? anchorRawCandidate;

  /// Surface candidate groups used to compute [position], primary group first.
  /// May be empty (e.g. [GeometricPickKind.rawPoint] or a projection from an
  /// anchor only). Unmodifiable.
  final List<SurfaceCandidate> surfaceCandidates;

  /// Explicit geometric model used for the computation (e.g. [PlaneModel] for
  /// [GeometricPickKind.planeProjection]); `null` when no model was involved.
  final SurfaceModel? model;

  /// Optional non-negative residual / fit error in metres (e.g. distance
  /// between anchor and projected position); `null` when not applicable.
  final double? residualMeters;

  /// Optional confidence in [0, 1]; `null` when not assessed.
  final double? confidence;

  /// Optional short label for diagnostics / future UI.
  final String? label;

  /// Stable surface identity for this result (phase 5). For LOCKED/SWITCH
  /// geometry and locked raw fallback this is the lock's world-geometry-derived
  /// stable key (not a dynamic candidate-list id); AUTO uses the active
  /// option's surface id. Null for pure raw/legacy picks.
  final String? surfaceId;

  /// How the position was snapped (geometry vs raw fallback etc.).
  final GeometricSnapType snapType;

  /// RMS plane-fit error in source metres for geometry snaps; null for raw /
  /// anchor / fallback results (not applicable).
  final double? fittingError;

  /// Number of local support points used for a geometry snap; 1 for a raw
  /// fallback anchor; null when not applicable (legacy raw/AUTO anchors).
  final int? supportPointCount;

  /// `true` for [GeometricPickKind.rawPoint] (direct existing raw point).
  bool get isRawPoint => kind == GeometricPickKind.rawPoint;

  /// `true` when [position] was computed from geometry rather than being a
  /// direct raw point.
  bool get isComputed => !isRawPoint;

  /// First surface group (primary) when [surfaceCandidates] is non-empty.
  SurfaceCandidate? get primarySurface =>
      surfaceCandidates.isEmpty ? null : surfaceCandidates.first;

  /// Raw point candidates referenced by this result: the [anchorRawCandidate]
  /// first, then members of each surface group in order. Actual candidates
  /// (displayIndex >= 0) are de-duplicated by display index; synthetic raw
  /// candidates (displayIndex < 0) are kept. Unmodifiable.
  List<ViewerPickCandidate> get referencedRawCandidates {
    final out = <ViewerPickCandidate>[];
    final seen = <int>{};
    void add(ViewerPickCandidate c) {
      if (c.displayIndex < 0 || seen.add(c.displayIndex)) out.add(c);
    }

    final anchor = anchorRawCandidate;
    if (anchor != null) add(anchor);
    for (final surface in surfaceCandidates) {
      for (final raw in surface.rawCandidates) {
        add(raw);
      }
    }
    return List<ViewerPickCandidate>.unmodifiable(out);
  }

  /// Human-readable label: explicit [label] if given, otherwise kind label.
  String get displayLabel => label ?? kind.label;

  static double? _validateFittingError(double? value) {
    if (value == null) return null;
    if (!value.isFinite || value < 0) {
      throw ArgumentError.value(
        value,
        'fittingError',
        'must be finite and non-negative',
      );
    }
    return value;
  }

  static int? _validateSupportCount(int? value) {
    if (value == null) return null;
    if (value < 0) {
      throw ArgumentError.value(
        value,
        'supportPointCount',
        'must be non-negative',
      );
    }
    return value;
  }

  static double? _validateResidual(double? value) {
    if (value == null) return null;
    if (!value.isFinite || value < 0) {
      throw ArgumentError.value(
        value,
        'residualMeters',
        'must be finite and non-negative',
      );
    }
    return value;
  }

  static double? _validateConfidence(double? value) {
    if (value == null) return null;
    if (!value.isFinite || value < 0 || value > 1) {
      throw ArgumentError.value(
        value,
        'confidence',
        'must be finite and in [0, 1]',
      );
    }
    return value;
  }

  static bool _isFinite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  @override
  String toString() =>
      'GeometricPickResult(kind: ${kind.name}, position: $_position, '
      'anchor: ${anchorRawCandidate?.displayIndex}, '
      'surfaces: ${surfaceCandidates.length}, model: '
      '${model == null ? 'none' : model.runtimeType}, residual: $residualMeters, '
      'confidence: $confidence)';
}
