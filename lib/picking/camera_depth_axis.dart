// v0.40 picking architecture — phase 2: camera-space depth frame for grouping.
//
// A camera-space depth frame in **source world coordinates** (metres):
//   depth(p) = forwardSource · (p − originSource)
//
// `originSource` is the real camera eye position in source coords and
// `forwardSource` is the unit viewing direction. The controller exposes
// `cameraWorldPositionSource` and `cameraForwardSource` for this purpose
// (first-person/free-fly: actual eye + pose forward; orbit: the same orbit-rig
// eye + orbit view forward used by distance colouring / projection).
//
// This frame is deliberately independent of the legacy `ViewerPickCandidate.depth`
// field, which is an NDC / legacy orbit depth (not metres) and is only used for
// existing ordering. Clustering/layering thresholds are computed in metres.
import 'package:vector_math/vector_math_64.dart' as vm;

class CameraDepthAxis {
  factory CameraDepthAxis({
    required vm.Vector3 originSource,
    required vm.Vector3 forwardSource,
  }) {
    if (!_isFinite(originSource)) {
      throw ArgumentError.value(
        originSource,
        'originSource',
        'must contain only finite coordinates',
      );
    }
    if (!_isFinite(forwardSource) || forwardSource.length2 < 1e-24) {
      throw ArgumentError.value(
        forwardSource,
        'forwardSource',
        'must be a finite, non-zero vector',
      );
    }
    return CameraDepthAxis._(
      vm.Vector3.copy(originSource),
      vm.Vector3.copy(forwardSource)..normalize(),
    );
  }

  CameraDepthAxis._(this._originSource, this._forwardSource);

  final vm.Vector3 _originSource;
  final vm.Vector3 _forwardSource;

  /// Camera eye position in source metres (defensive copy).
  vm.Vector3 get originSource => vm.Vector3.copy(_originSource);

  /// Unit camera viewing direction in source axes (defensive copy).
  vm.Vector3 get forwardSource => vm.Vector3.copy(_forwardSource);

  /// `forwardSource · originSource` (constant part of the depth formula).
  double get offset => _forwardSource.dot(_originSource);

  /// Camera-space depth of [sourcePoint] in metres along the viewing direction.
  /// Positive = in front of the camera eye; larger = farther along the view.
  double depthOf(vm.Vector3 sourcePoint) =>
      _forwardSource.dot(sourcePoint) - offset;

  static bool _isFinite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;

  @override
  String toString() =>
      'CameraDepthAxis(origin: $_originSource, forward: $_forwardSource)';
}
