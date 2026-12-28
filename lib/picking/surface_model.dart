// v0.39 picking architecture — phase 1: local geometric surface models.
//
// Pure value/interface layer for the new geometric picking architecture. It is
// deliberately NOT wired into the existing point-picking path yet: v0.38
// `ViewerPickCandidate` / `pickCandidatesAt` / page confirmation remain the
// only runtime path. Phase 1 only models explicit analytic geometry; there is
// no plane fitting, RANSAC, clustering or automatic surface inference here.
import 'package:vector_math/vector_math_64.dart' as vm;

/// A local geometric model that can relate a measurement position to a
/// modelled surface.
///
/// Phase 1 provides only [PlaneModel]. Future phases may add models for edges
/// or corners without changing how [SurfaceCandidate] / [GeometricPickResult]
/// reference a model.
abstract interface class SurfaceModel {
  /// Unit normal of the modelled surface (defensive copy; callers must not
  /// mutate the returned vector).
  vm.Vector3 get normal;

  /// Signed distance in source metres from [point] to the modelled surface.
  /// Positive means on the normal side; negative means behind it.
  double signedDistanceTo(vm.Vector3 point);

  /// Closest point on the modelled surface to [point], in source metres.
  vm.Vector3 project(vm.Vector3 point);
}

/// Immutable analytic plane in source world coordinates (metres).
///
/// The plane is defined by an explicit [pointOnPlane] and [normal]; the normal
/// is normalised to unit length on construction. No fitting is performed here
/// — callers (future phases) are responsible for producing a reliable plane
/// from surface points before constructing a [PlaneModel].
class PlaneModel implements SurfaceModel {
  factory PlaneModel({
    required vm.Vector3 pointOnPlane,
    required vm.Vector3 normal,
  }) {
    if (!_isFinite(pointOnPlane)) {
      throw ArgumentError.value(
        pointOnPlane,
        'pointOnPlane',
        'must contain only finite coordinates',
      );
    }
    if (!_isFinite(normal) || normal.length2 < 1e-24) {
      throw ArgumentError.value(
        normal,
        'normal',
        'must be a finite, non-zero vector',
      );
    }
    return PlaneModel._(
      vm.Vector3.copy(pointOnPlane),
      vm.Vector3.copy(normal)..normalize(),
    );
  }

  PlaneModel._(this._pointOnPlane, this._normal);

  final vm.Vector3 _pointOnPlane;
  final vm.Vector3 _normal;

  /// A point lying on the plane (source metres). Defensive copy; mutating the
  /// returned vector does not affect this model.
  vm.Vector3 get pointOnPlane => vm.Vector3.copy(_pointOnPlane);

  /// Unit normal (source world axes). Defensive copy; mutating the returned
  /// vector does not affect this model.
  @override
  vm.Vector3 get normal => vm.Vector3.copy(_normal);

  /// Plane offset: `normal · pointOnPlane`. A point `p` has signed distance
  /// `normal · p - offset`.
  double get offset => _normal.dot(_pointOnPlane);

  @override
  double signedDistanceTo(vm.Vector3 point) => _normal.dot(point) - offset;

  @override
  vm.Vector3 project(vm.Vector3 point) =>
      point - _normal * signedDistanceTo(point);

  static bool _isFinite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  @override
  String toString() =>
      'PlaneModel(pointOnPlane: $_pointOnPlane, normal: $_normal, offset: $offset)';
}
