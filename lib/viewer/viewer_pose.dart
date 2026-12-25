import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

/// Device pose sample in the **source/PCD world frame** (the same frame as
/// `SlamResult::position`, `SlamResult::orientation` and PCD x/y/z).
///
/// * [position] — IMU/SLAM origin in world, metres.
/// * [orientation] — body(IMU) → world quaternion from the SLAM filter, or
///   null when the recording/sidecar has no attitude (old CSV / old data).
/// * [gravityWorld] — gravity **acceleration** vector in world, m/s², pointing
///   down (e.g. a z-up world gives ≈ (0, 0, -9.81)), or null when unknown.
///   Never derive it from a fixed axis here: FAST-LIO2's world is its initial
///   IMU frame and is not guaranteed z-up.
/// * [timestamp] — scan time in seconds.
class ViewerDevicePose {
  const ViewerDevicePose({
    required this.position,
    required this.orientation,
    required this.gravityWorld,
    required this.timestamp,
    this.tracked = true,
  });

  final vm.Vector3 position;
  final vm.Quaternion? orientation;
  final vm.Vector3? gravityWorld;
  final double timestamp;
  final bool tracked;

  bool get hasOrientation => orientation != null;
  bool get hasGravity => gravityWorld != null;

  /// A pose usable for the device-follow camera: tracked + finite position +
  /// finite unit-ish quaternion + valid gravity vector.
  bool get isValid {
    if (!tracked) return false;
    if (!_finite(position)) return false;
    final q = orientation;
    if (q == null) return false;
    if (!q.x.isFinite || !q.y.isFinite || !q.z.isFinite || !q.w.isFinite) {
      return false;
    }
    if (q.length2 < 0.25) return false;
    final g = gravityWorld;
    if (g == null) return false;
    if (!_finite(g)) return false;
    final n = g.length;
    return n > 0.5 && n < 50.0;
  }

  static bool _finite(vm.Vector3 v) =>
      v.x.isFinite && v.y.isFinite && v.z.isFinite;
}

/// Camera pose in **viewer axes** (`viewer = (source.x, source.z, -source.y)`).
///
/// [forward] is the horizontal viewing direction (strictly ⟂ [up]); [up] is
/// opposite to gravity; [right] = forward × up. The camera is orthographic in
/// pose-follow mode, so position is the view centre / distance-colour origin.
class ViewerCameraPose {
  const ViewerCameraPose({
    required this.position,
    required this.forward,
    required this.up,
    required this.right,
    required this.timestamp,
  });

  final vm.Vector3 position;
  final vm.Vector3 forward;
  final vm.Vector3 up;
  final vm.Vector3 right;
  final double timestamp;
}

/// Explicit fallback first-person orientation used only before any valid
/// attitude+gravity pose is known (first frames / no sidecar). It follows the
/// viewer's existing axis convention (viewer +Y up, looking along +Z) and is
/// NOT claimed to be a gravity-derived IMU vertical; once a valid pose with
/// gravity arrives it is replaced by the real attitude/gravity basis.
ViewerCameraPose viewerFirstPersonFallbackPose() => ViewerCameraPose(
  position: vm.Vector3.zero(),
  forward: vm.Vector3(0, 0, 1),
  up: vm.Vector3(0, 1, 0),
  right: vm.Vector3(-1, 0, 0),
  timestamp: 0,
);

/// Same camera orientation with the camera position moved to the world
/// origin (`0,0,0` viewer / source origin): the **origin first-person** state.
ViewerCameraPose viewerCameraPoseAtOrigin(ViewerCameraPose pose) =>
    ViewerCameraPose(
      position: vm.Vector3.zero(),
      forward: pose.forward,
      up: pose.up,
      right: pose.right,
      timestamp: pose.timestamp,
    );

/// Source/world → viewer axes (same mapping as `_toViewerAxes` in the viewer).
vm.Vector3 sourceToViewer(vm.Vector3 p) => vm.Vector3(p.x, p.z, -p.y);

/// Viewer → source/world axes (inverse of [sourceToViewer]).
vm.Vector3 viewerToSource(vm.Vector3 p) => vm.Vector3(p.x, -p.z, p.y);

vm.Vector3 _rotateByQuaternion(vm.Quaternion q, vm.Vector3 v) {
  final qx = q.x, qy = q.y, qz = q.z, qw = q.w;
  final tx = 2.0 * (qy * v.z - qz * v.y);
  final ty = 2.0 * (qz * v.x - qx * v.z);
  final tz = 2.0 * (qx * v.y - qy * v.x);
  return vm.Vector3(
    v.x + qw * tx + (qy * tz - qz * ty),
    v.y + qw * ty + (qz * tx - qx * tz),
    v.z + qw * tz + (qx * ty - qy * tx),
  );
}

/// Default body axis treated as device forward (Mid-360 / FAST-LIO IMU frame:
/// +X). Kept in one place so calibration only needs to change this constant.
final vm.Vector3 kDeviceForwardBodyAxis = vm.Vector3(1, 0, 0);

/// Euler angles (degrees) for the existing orbit camera (`Rx·Ry·Rz`) that
/// reproduce the same view orientation as [pose]. Used only for a seamless
/// hand-off when the user drags the camera away from device-follow mode.
({double rotationX, double rotationY, double rotationZ})
orbitEulerFromCameraPose(ViewerCameraPose pose) {
  // Orbit rotation matrix rows = [right; up; -forward] (same basis as pose).
  final r00 = pose.right.x, r01 = pose.right.y, r02 = pose.right.z;
  final r12 = pose.up.z, r22 = -pose.forward.z;
  final ry = math.asin(r02.clamp(-1.0, 1.0));
  final cy = math.cos(ry);
  double rx, rz;
  if (cy.abs() > 1e-5) {
    rx = math.atan2(-r12, r22);
    rz = math.atan2(-r01, r00);
  } else {
    // Gimbal lock (e.g. looking along ±X with up = Y): choose rz = 0.
    // With rz=0: R11=cos(rx), R21=sin(rx)*sin(ry).
    final sy = math.sin(ry);
    rx = math.atan2(sy * (-pose.forward.y), pose.up.y);
    rz = 0.0;
  }
  const rad2deg = 180.0 / math.pi;
  return (
    rotationX: rx * rad2deg,
    rotationY: ry * rad2deg,
    rotationZ: rz * rad2deg,
  );
}

/// Tunables for [ViewerPoseTracker].
class ViewerPoseTrackerConfig {
  ViewerPoseTrackerConfig({
    this.positionTauSeconds = 0.09,
    this.headingTauSeconds = 0.12,
    this.gravityTauSeconds = 0.35,
    this.movingSpeedThresholdMps = 0.15,
    this.minMovementMeters = 0.03,
    vm.Vector3? forwardAxisBody,
    vm.Vector3? devicePositionOffsetSource,
  }) : forwardAxisBody = forwardAxisBody ?? kDeviceForwardBodyAxis,
       devicePositionOffsetSource =
           devicePositionOffsetSource ?? vm.Vector3.zero();

  /// Exponential smoothing time constants. Small enough to avoid visible
  /// follow lag while suppressing pose noise.
  final double positionTauSeconds;
  final double headingTauSeconds;
  final double gravityTauSeconds;

  /// Movement fallback (only used when the quaternion is missing/degenerate):
  /// horizontal speed above this threshold allows using movement direction as
  /// a temporary heading initialiser. Walking direction is NOT the primary
  /// heading source when attitude + gravity are valid.
  final double movingSpeedThresholdMps;
  final double minMovementMeters;

  /// Device body axis that points forward (body → world via orientation).
  final vm.Vector3 forwardAxisBody;

  /// Configurable device-centre offset relative to the IMU/SLAM origin, in
  /// **source/world** metres. Default zero (IMU origin approximation; the
  /// known LiDAR↔IMU translation is only a few cm).
  final vm.Vector3 devicePositionOffsetSource;

  ViewerPoseTrackerConfig copyWith({
    double? positionTauSeconds,
    double? headingTauSeconds,
    double? gravityTauSeconds,
    double? movingSpeedThresholdMps,
    double? minMovementMeters,
    vm.Vector3? forwardAxisBody,
    vm.Vector3? devicePositionOffsetSource,
  }) => ViewerPoseTrackerConfig(
    positionTauSeconds: positionTauSeconds ?? this.positionTauSeconds,
    headingTauSeconds: headingTauSeconds ?? this.headingTauSeconds,
    gravityTauSeconds: gravityTauSeconds ?? this.gravityTauSeconds,
    movingSpeedThresholdMps:
        movingSpeedThresholdMps ?? this.movingSpeedThresholdMps,
    minMovementMeters: minMovementMeters ?? this.minMovementMeters,
    forwardAxisBody: forwardAxisBody ?? this.forwardAxisBody,
    devicePositionOffsetSource:
        devicePositionOffsetSource ?? this.devicePositionOffsetSource,
  );
}

/// Converts device poses (quaternion + world gravity) into a smoothed
/// horizontal-forward camera pose.
///
/// Priority (per user requirement):
/// 1. valid quaternion + gravity → camera forward from the body forward axis
///    rotated by the quaternion and projected onto the gravity-horizontal plane;
/// 2. temporarily missing data → hold the last valid pose;
/// 3. no valid attitude but moving → movement direction (horizontal) as a
///    temporary heading initialiser;
/// 4. no usable data at all → null (caller falls back to the free orbit view).
///
/// Walking direction is never the primary heading when attitude is valid.
/// The camera stays horizon-level (up = −gravity); roll is ignored.
class ViewerPoseTracker {
  ViewerPoseTracker({ViewerPoseTrackerConfig? config})
    : _config = config ?? ViewerPoseTrackerConfig();

  ViewerPoseTrackerConfig _config;
  ViewerPoseTrackerConfig get config => _config;

  ViewerCameraPose? _lastValid;
  ViewerCameraPose? _lastRaw;
  vm.Vector3? _lastRawPositionViewer;
  double? _lastRawTimestamp;

  bool get hasPose => _lastValid != null;
  ViewerCameraPose? get lastValidPose => _lastValid;
  ViewerCameraPose? get lastRawPose => _lastRaw;

  void updateConfig(ViewerPoseTrackerConfig config) => _config = config;

  void reset() {
    _lastValid = null;
    _lastRaw = null;
    _lastRawPositionViewer = null;
    _lastRawTimestamp = null;
  }

  /// Snaps directly to [sample] without smoothing (post-viewer initial pose /
  /// tests). Returns null when the sample is not a valid pose.
  ViewerCameraPose? snap(ViewerDevicePose sample) {
    if (!sample.isValid) return null;
    final pose = _rawCameraPose(sample);
    if (pose == null) return null;
    _lastRaw = pose;
    _lastValid = pose;
    _lastRawPositionViewer = pose.position;
    _lastRawTimestamp = sample.timestamp;
    return pose;
  }

  /// Feeds a new sample. Returns the smoothed camera pose (or the held last
  /// valid pose when this sample is temporarily incomplete).
  ViewerCameraPose? update(ViewerDevicePose sample) {
    if (!sample.tracked) return _lastValid;

    // Position is usable even when attitude/gravity is temporarily missing:
    // keep the previous valid orientation and only move the camera.
    final positionViewer = _viewerPosition(sample.position);
    final dt = _dtFor(sample.timestamp);
    final prevRawPos = _lastRawPositionViewer;
    final prevRawTime = _lastRawTimestamp;

    var target = _lastValid;
    var primarySucceeded = false;
    final gravity = sample.gravityWorld;
    final quat = sample.orientation;
    final hasGravity =
        gravity != null && gravity.length > 0.5 && gravity.length < 50;
    final hasQuat =
        quat != null &&
        quat.x.isFinite &&
        quat.y.isFinite &&
        quat.z.isFinite &&
        quat.w.isFinite &&
        quat.length2 > 0.25;

    // Temporary heading from movement when no valid attitude is available.
    vm.Vector3? movementHeading;
    if (prevRawPos != null && prevRawTime != null) {
      final move = positionViewer - prevRawPos;
      final moveDt = sample.timestamp - prevRawTime;
      final speed = moveDt > 0.005 ? move.length / moveDt : double.infinity;
      if (move.length >= _config.minMovementMeters &&
          speed >= _config.movingSpeedThresholdMps) {
        movementHeading = move;
      }
    }

    if (hasGravity && hasQuat) {
      // Primary path: attitude quaternion + gravity.
      final gViewer = sourceToViewer(gravity);
      final up = -gViewer.normalized();
      if (up.length > 0.5) {
        final bodyForwardWorld = _rotateByQuaternion(
          quat.normalized(),
          _config.forwardAxisBody,
        );
        final forwardViewer = sourceToViewer(bodyForwardWorld);
        final heading = _horizontalComponent(forwardViewer, up);
        if (heading != null) {
          target = _lastValid == null
              ? ViewerCameraPose(
                  position: positionViewer,
                  forward: heading,
                  up: up,
                  right: heading.cross(up).normalized(),
                  timestamp: sample.timestamp,
                )
              : _smoothPose(
                  previous: _lastValid!,
                  targetPosition: positionViewer,
                  targetForward: heading,
                  targetUp: up,
                  timestamp: sample.timestamp,
                  dt: dt,
                );
          _lastRaw = ViewerCameraPose(
            position: positionViewer,
            forward: heading,
            up: up,
            right: heading.cross(up).normalized(),
            timestamp: sample.timestamp,
          );
          primarySucceeded = true;
        }
      }
    }

    if (!primarySucceeded) {
      // Secondary paths: no usable attitude/gravity this frame.
      final up = hasGravity
          ? -sourceToViewer(gravity).normalized()
          : _lastValid?.up;
      if (up != null && up.length > 0.5) {
        final candidate = movementHeading != null
            ? _horizontalComponent(movementHeading, up)
            : _lastValid?.forward;
        if (candidate != null) {
          target = _lastValid == null
              ? ViewerCameraPose(
                  position: positionViewer,
                  forward: candidate,
                  up: up,
                  right: candidate.cross(up).normalized(),
                  timestamp: sample.timestamp,
                )
              : _smoothPose(
                  previous: _lastValid!,
                  targetPosition: positionViewer,
                  targetForward: candidate,
                  targetUp: up,
                  timestamp: sample.timestamp,
                  dt: dt,
                );
        }
      }
      if (target != null) {
        _lastRaw = ViewerCameraPose(
          position: target.position,
          forward: target.forward,
          up: target.up,
          right: target.right,
          timestamp: sample.timestamp,
        );
      }
    }

    _lastRawPositionViewer = positionViewer;
    _lastRawTimestamp = sample.timestamp;
    if (target != null) _lastValid = target;
    return target;
  }

  /// Free orbit eye position for distance colouring: a real camera rig point
  /// behind the pivot along the orbit camera's viewing direction. Orthographic
  /// projection has no unique eye point, so the rig is defined consistently:
  /// `eye = pivot − viewForward × max(3, maxSpread × factor)`.
  static vm.Vector3 orbitEyePosition({
    required vm.Vector3 pivot,
    required double rotationXDeg,
    required double rotationYDeg,
    required double rotationZDeg,
    required double orbitDistanceMeters,
  }) {
    final forward = orbitViewForward(
      rotationXDeg: rotationXDeg,
      rotationYDeg: rotationYDeg,
      rotationZDeg: rotationZDeg,
    );
    return pivot - forward * orbitDistanceMeters;
  }

  /// Unit viewing direction of the existing orbit/Euler camera in viewer axes.
  /// Orbit rotation order is Rx(rx)·Ry(ry)·Rz(rz); the camera looks along the
  /// inverse-rotated −Z axis.
  static vm.Vector3 orbitViewForward({
    required double rotationXDeg,
    required double rotationYDeg,
    required double rotationZDeg,
  }) {
    final rx = rotationXDeg * (math.pi / 180.0);
    final ry = rotationYDeg * (math.pi / 180.0);
    final rz = rotationZDeg * (math.pi / 180.0);
    final sx = math.sin(rx), cx = math.cos(rx);
    final sy = math.sin(ry), cy = math.cos(ry);
    final sz = math.sin(rz), cz = math.cos(rz);
    // Orbit rotation R = Rx·Ry·Rz maps viewer-relative q to camera coords
    // (x=right, y=up, z=back). A point in front has z_cam < 0; the viewing
    // direction is forward = −row2(R) = (−R20, −R21, −R22).
    final r20 = sx * sz - cx * sy * cz;
    final r21 = sx * cz + cx * sy * sz;
    final r22 = cx * cy;
    return vm.Vector3(-r20, -r21, -r22);
  }

  vm.Vector3 _viewerPosition(vm.Vector3 worldPosition) {
    final p = worldPosition + _config.devicePositionOffsetSource;
    return sourceToViewer(p);
  }

  double _dtFor(double timestamp) {
    final prev = _lastRawTimestamp;
    if (prev == null) return 0.1;
    final dt = timestamp - prev;
    if (!dt.isFinite || dt <= 0) return 0.05;
    return dt.clamp(0.02, 0.4);
  }

  ViewerCameraPose? _rawCameraPose(ViewerDevicePose sample) {
    final gravity = sample.gravityWorld!;
    final up = -sourceToViewer(gravity).normalized();
    final q = sample.orientation!.normalized();
    final worldForward = _rotateByQuaternion(q, _config.forwardAxisBody);
    final heading = _horizontalComponent(sourceToViewer(worldForward), up);
    if (heading == null) return null;
    return ViewerCameraPose(
      position: _viewerPosition(sample.position),
      forward: heading,
      up: up,
      right: heading.cross(up).normalized(),
      timestamp: sample.timestamp,
    );
  }

  static vm.Vector3? _horizontalComponent(vm.Vector3 v, vm.Vector3 up) {
    final projected = v - up * v.dot(up);
    final len = projected.length;
    if (!len.isFinite || len < 1e-4) return null;
    return projected / len;
  }

  ViewerCameraPose _smoothPose({
    required ViewerCameraPose previous,
    required vm.Vector3 targetPosition,
    required vm.Vector3 targetForward,
    required vm.Vector3 targetUp,
    required double timestamp,
    required double dt,
  }) {
    final aPos = _alpha(_config.positionTauSeconds, dt);
    final aHead = _alpha(_config.headingTauSeconds, dt);
    final aGrav = _alpha(_config.gravityTauSeconds, dt);

    var up = previous.up * (1.0 - aGrav) + targetUp * aGrav;
    if (up.length < 1e-6) up = targetUp;
    up = up.normalized();

    var forward = previous.forward * (1.0 - aHead) + targetForward * aHead;
    forward = _horizontalComponent(forward, up) ?? targetForward;
    var pos = previous.position * (1.0 - aPos) + targetPosition * aPos;

    // If the target is far away (relocalisation/new session), snap position so
    // the camera does not fly across the map with visible lag.
    if ((targetPosition - previous.position).length > 3.0) pos = targetPosition;

    final right = forward.cross(up).normalized();
    return ViewerCameraPose(
      position: pos,
      forward: forward,
      up: up,
      right: right,
      timestamp: timestamp,
    );
  }

  static double _alpha(double tau, double dt) {
    if (tau <= 0) return 1.0;
    return (1.0 - math.exp(-dt / tau)).clamp(0.0, 1.0);
  }
}
