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
      surfaceCandidates: const <SurfaceCandidate>[],
      model: null,
      residualMeters: null,
      confidence: _validateConfidence(confidence),
      label: label,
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
