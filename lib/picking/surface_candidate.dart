// v0.39 picking architecture — phase 1: local spatial surface candidate group.
//
// Relationship to the existing picking model:
//   raw point candidate : ViewerPickCandidate (existing, untouched)
//   surface group       : SurfaceCandidate (this file) — groups raw candidates
//                         that are believed to belong to one local surface
//   final computed pick : GeometricPickResult (geometric_pick_result.dart)
//
// Phase 1 defined the data shape only. Phase 2 adds optional group metrics
// (representativeDepthMeters / geometricQuality), filled by the independent
// depth-layering + local-spatial-clustering service. SurfaceCandidate still
// performs no fitting/clustering itself; existing v0.38 picking behaviour is
// unchanged.
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import '../viewer/point_cloud_viewer.dart' show ViewerPickCandidate;
import 'surface_model.dart';
import 'surface_quality.dart';

/// Semantic kind of a local surface candidate group.
enum SurfaceKind {
  /// Not classified yet (phase 1 default when no geometry is inferred).
  unknown,

  /// Points on one local planar surface.
  plane,

  /// Points along an edge / line feature.
  edge,

  /// Points around a corner / junction of surfaces.
  corner,
}

/// Display labels for [SurfaceKind] (diagnostics / future UI).
extension SurfaceKindLabels on SurfaceKind {
  String get label => switch (this) {
    SurfaceKind.unknown => '未知',
    SurfaceKind.plane => '平面',
    SurfaceKind.edge => '边',
    SurfaceKind.corner => '角点',
  };
}

/// A local spatial surface candidate group.
///
/// A group wraps one or more **existing raw point candidates**
/// ([ViewerPickCandidate]) that belong to the same local surface hypothesis.
/// The model is intentionally nullable: phase 1 does not fit planes, so a group
/// may have `model == null`; later phases can attach an explicit [PlaneModel]
/// (or another [SurfaceModel]) when geometry has been fitted.
///
/// This class is a validated, immutable value object (the raw list is copied
/// and exposed unmodifiable). It does not capture camera/screen state, does not
/// reorder its members and does not decide the final measurement position —
/// that is [GeometricPickResult]'s role.
///
/// Phase 2 grouping output additionally carries [representativeDepthMeters]
/// (camera-space depth in metres along the camera forward direction) and
/// [geometricQuality] (support/spread/noise quality). Both are optional and
/// remain `null` for manually constructed phase-1 groups.
class SurfaceCandidate {
  SurfaceCandidate({
    required String id,
    required List<ViewerPickCandidate> rawCandidates,
    this.kind = SurfaceKind.unknown,
    this.model,
    this.label,
    double? confidence,
    double? representativeDepthMeters,
    this.geometricQuality,
  }) : id = _validateId(id),
       rawCandidates = List<ViewerPickCandidate>.unmodifiable(rawCandidates),
       confidence = _validateConfidence(confidence),
       representativeDepthMeters = _validateDepth(representativeDepthMeters) {
    if (rawCandidates.isEmpty) {
      throw ArgumentError.value(
        rawCandidates,
        'rawCandidates',
        'a surface candidate group must contain at least one raw candidate',
      );
    }
    for (var i = 0; i < rawCandidates.length; i++) {
      final p = rawCandidates[i].sourcePosition;
      if (!_isFinite(p)) {
        throw ArgumentError.value(
          p,
          'rawCandidates[$i].sourcePosition',
          'raw candidate source positions must be finite',
        );
      }
    }
  }

  /// Stable identifier of this group within a picking operation
  /// (e.g. `surface-1`). Used by [GeometricPickResult] to reference it.
  final String id;

  /// What kind of local surface this group is believed to represent.
  /// Phase 1 does not infer it automatically; callers may pass an explicit kind.
  final SurfaceKind kind;

  /// The existing raw point candidates that form this group, in their original
  /// order. Unmodifiable; may be a subset of the full raw candidate list.
  final List<ViewerPickCandidate> rawCandidates;

  /// Optional geometric model associated with this group. Phase 1 leaves this
  /// `null` unless the caller supplies an explicit model (e.g. [PlaneModel]);
  /// no fitting is performed here.
  final SurfaceModel? model;

  /// Optional short label for diagnostics / future UI (e.g. `左侧平面`).
  final String? label;

  /// Optional confidence in [0, 1] that the members form this surface; `null`
  /// when not assessed. Phase 2 grouping sets this to the same value as
  /// `geometricQuality.score`.
  final double? confidence;

  /// Optional representative camera-space depth of the group in metres, measured
  /// along the camera forward direction from the camera origin (median of the
  /// member depths). `null` for manually constructed groups. The camera frame
  /// used is the one passed to the grouping service.
  final double? representativeDepthMeters;

  /// Optional geometric quality of the group (support / compactness / noise).
  /// `null` until assessed; the phase-2 grouping service fills it. No plane fit
  /// is implied (`SurfaceQuality.planeResidualMeters` stays null in phase 2).
  final SurfaceQuality? geometricQuality;

  /// Number of raw point candidates in this group.
  int get memberCount => rawCandidates.length;

  /// Display indices of the raw candidates, in member order.
  List<int> get displayIndices => List<int>.unmodifiable(<int>[
    for (final c in rawCandidates) c.displayIndex,
  ]);

  /// Source positions (metres) of the raw candidates, in member order.
  /// Vectors are copies; mutating them does not affect this group.
  List<vm.Vector3> get sourcePoints =>
      List<vm.Vector3>.unmodifiable(<vm.Vector3>[
        for (final c in rawCandidates) vm.Vector3.copy(c.sourcePosition),
      ]);

  /// Mean of member source positions, in source metres.
  vm.Vector3 get centroid {
    final sum = vm.Vector3.zero();
    for (final c in rawCandidates) {
      sum.add(c.sourcePosition);
    }
    return sum..scale(1.0 / rawCandidates.length);
  }

  /// Component-wise minimum source position of the members.
  vm.Vector3 get boundsMin {
    final first = rawCandidates.first.sourcePosition;
    var x = first.x, y = first.y, z = first.z;
    for (var i = 1; i < rawCandidates.length; i++) {
      final p = rawCandidates[i].sourcePosition;
      if (p.x < x) x = p.x;
      if (p.y < y) y = p.y;
      if (p.z < z) z = p.z;
    }
    return vm.Vector3(x, y, z);
  }

  /// Component-wise maximum source position of the members.
  vm.Vector3 get boundsMax {
    final first = rawCandidates.first.sourcePosition;
    var x = first.x, y = first.y, z = first.z;
    for (var i = 1; i < rawCandidates.length; i++) {
      final p = rawCandidates[i].sourcePosition;
      if (p.x > x) x = p.x;
      if (p.y > y) y = p.y;
      if (p.z > z) z = p.z;
    }
    return vm.Vector3(x, y, z);
  }

  /// Maximum source distance (metres) of any member from [centroid]; 0 for a
  /// single-member group. Describes the local spatial extent of the group.
  double get radiusMeters {
    final c = centroid;
    var maxD2 = 0.0;
    for (final raw in rawCandidates) {
      final d2 = (raw.sourcePosition - c).length2;
      if (d2 > maxD2) maxD2 = d2;
    }
    return math.sqrt(maxD2);
  }

  /// Convenience view of [model] when it is a [PlaneModel]; `null` otherwise.
  PlaneModel? get planeModel {
    final m = model;
    return m is PlaneModel ? m : null;
  }

  /// Surface normal when [model] provides one; `null` without a model.
  vm.Vector3? get normal => model?.normal;

  /// Human-readable label: explicit [label] if given, otherwise the kind label.
  String get displayLabel => label ?? kind.label;

  static String _validateId(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(id, 'id', 'must not be empty');
    }
    return trimmed;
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

  static double? _validateDepth(double? value) {
    if (value == null) return null;
    if (!value.isFinite) {
      throw ArgumentError.value(
        value,
        'representativeDepthMeters',
        'must be finite when provided',
      );
    }
    return value;
  }

  static bool _isFinite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  @override
  String toString() =>
      'SurfaceCandidate(id: $id, kind: ${kind.name}, members: $memberCount, '
      'model: ${model == null ? 'none' : model.runtimeType}, confidence: $confidence, '
      'representativeDepthMeters: $representativeDepthMeters, '
      'geometricQuality: ${geometricQuality == null ? 'none' : geometricQuality!.score})';
}
