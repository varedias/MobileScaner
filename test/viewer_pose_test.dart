import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

final _gDownZ = vm.Vector3(0, 0, -9.81);

ViewerDevicePose _pose({
  double x = 0,
  double y = 0,
  double z = 0,
  vm.Quaternion? q,
  bool noQuat = false,
  vm.Vector3? gravity,
  bool noGravity = false,
  double t = 0,
  bool tracked = true,
}) => ViewerDevicePose(
  position: vm.Vector3(x, y, z),
  orientation: noQuat ? null : (q ?? vm.Quaternion.identity()),
  gravityWorld: noGravity ? null : (gravity ?? _gDownZ),
  timestamp: t,
  tracked: tracked,
);

void main() {
  group('ViewerPoseTracker — attitude + gravity → camera', () {
    test(
      'identity attitude in z-up world: camera at device, horizontal forward +X, up = −gravity, right-handed basis',
      () {
        final tracker = ViewerPoseTracker();
        final pose = tracker.snap(_pose(x: 1, y: 2, z: 3, t: 4.5))!;
        // source (1,2,3) → viewer (1,3,-2)
        expect(pose.position, vm.Vector3(1, 3, -2));
        expect(pose.up, vm.Vector3(0, 1, 0));
        expect(pose.forward, vm.Vector3(1, 0, 0));
        expect(pose.right, vm.Vector3(0, 0, 1));
        expect(pose.timestamp, 4.5);
        expect(pose.forward.dot(pose.up), closeTo(0, 1e-12));
        expect(pose.forward.length, closeTo(1, 1e-12));
        expect(pose.right.dot(pose.forward), closeTo(0, 1e-12));
        expect(pose.right.dot(pose.up), closeTo(0, 1e-12));
        expect(tracker.hasPose, isTrue);
        expect(tracker.lastValidPose!.forward, pose.forward);
      },
    );

    test(
      'yaw 90° from quaternion rotates camera forward/right (device turning is followed)',
      () {
        final q = vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), math.pi / 2);
        final pose = ViewerPoseTracker().snap(_pose(x: 0, y: 0, z: 0, q: q))!;
        // body +X rotated +90° about world Z → world +Y → viewer (0, 0, -1).
        expect(pose.forward.x, closeTo(0, 1e-9));
        expect(pose.forward.y, closeTo(0, 1e-9));
        expect(pose.forward.z, closeTo(-1, 1e-9));
        expect(pose.right.x, closeTo(1, 1e-9));
        expect(pose.up, vm.Vector3(0, 1, 0));
        expect(pose.forward.dot(pose.up), closeTo(0, 1e-9));
      },
    );

    test(
      'tilted world gravity defines up/horizontal plane — no z-up assumption; forward stays strictly horizontal',
      () {
        // World is tilted: gravity points down-left in world (still world frame).
        final tiltedGravity = vm.Vector3(3.0, 0.5, -9.0);
        // A yaw-90+roll attitude so forward before horizontal projection is not
        // already horizontal.
        final roll = vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), 0.35);
        final yaw = vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), 1.2);
        final q = yaw * roll;
        final pose = ViewerPoseTracker().snap(
          _pose(x: 2, y: -1, z: 4, q: q, gravity: tiltedGravity),
        )!;
        // Gravity is a world/source vector; convert to viewer axes before up.
        final expectedUp = -sourceToViewer(tiltedGravity).normalized();
        expect((pose.up - expectedUp).length, closeTo(0, 1e-9));
        expect(pose.forward.dot(pose.up), closeTo(0, 1e-9));
        expect(pose.forward.length, closeTo(1, 1e-9));
        expect(pose.right.dot(pose.up), closeTo(0, 1e-9));
        expect(pose.right.dot(pose.forward), closeTo(0, 1e-9));
        // Device camera is exactly at the device position (source → viewer).
        expect(pose.position, vm.Vector3(2, 4, 1));
      },
    );

    test(
      'no valid attitude+gravity initially → null (free-view fallback, no fabricated up)',
      () {
        final tracker = ViewerPoseTracker();
        expect(
          tracker.update(_pose(noGravity: true, q: vm.Quaternion.identity())),
          isNull,
        );
        expect(tracker.hasPose, isFalse);
        // Quaternion missing, gravity only, not moving yet → nothing to init from.
        final t2 = ViewerPoseTracker();
        expect(t2.update(_pose(x: 0, t: 0, noQuat: true)), isNull);
      },
    );

    test(
      'movement direction is a temporary heading initialiser only when attitude is missing (gravity valid)',
      () {
        final tracker = ViewerPoseTracker();
        // t0: at origin, no attitude, no movement yet → cannot init.
        expect(tracker.update(_pose(x: 0, t: 10.0, noQuat: true)), isNull);
        // t1: moved +0.25 m in 0.1 s (+X) → movement heading initialises camera.
        final p = tracker.update(_pose(x: 0.25, t: 10.1, noQuat: true))!;
        expect(p.forward.x, closeTo(1, 1e-6));
        expect(p.forward.dot(p.up), closeTo(0, 1e-9));
        expect(p.up, vm.Vector3(0, 1, 0));
        // t2: moves +Y (viewer −Z): heading follows movement smoothly.
        final p2 = tracker.update(
          _pose(x: 0.25, y: 0.25, t: 10.2, noQuat: true),
        )!;
        expect(p2.forward.dot(p2.up), closeTo(0, 1e-9));
        expect(p2.forward.z, lessThan(0));
      },
    );

    test(
      'temporarily missing attitude keeps the last valid pose/heading while position still follows',
      () {
        final tracker = ViewerPoseTracker();
        final first = tracker.update(_pose(x: 0, y: 0, z: 0, t: 0))!;
        expect(first.forward, vm.Vector3(1, 0, 0));
        // Same heading, no attitude (q null) and only tiny motion; gravity valid.
        final held = tracker.update(
          _pose(x: 0.05, y: 0, z: 0, t: 0.1, noQuat: true),
        );
        expect(held, isNotNull);
        expect(held!.forward.x, closeTo(1, 1e-6));
        expect(held.forward.dot(held.up), closeTo(0, 1e-9));
        // Position moves toward the new pose (not frozen at origin).
        expect(held.position.x, greaterThan(0));
        expect(held.position.x, lessThanOrEqualTo(0.05));
        // Non-tracked sample: hold exactly.
        final held2 = tracker.update(
          _pose(x: 9, t: 0.2, tracked: false, noQuat: true),
        );
        expect(held2, isNotNull);
        expect(held2!.forward.x, closeTo(1, 1e-6));
        expect(held2.position, held.position);
      },
    );

    test(
      'smoothing: bounded per-sample position change (no jump), heading follows turns, big reposition snaps',
      () {
        final tracker = ViewerPoseTracker();
        final first = tracker.update(_pose(x: 0, t: 0))!;
        // Step +0.3 m per 0.1 s → smoothed x should lag behind raw, not jump ahead.
        final second = tracker.update(_pose(x: 0.3, t: 0.1))!;
        expect(second.position.x, greaterThan(first.position.x));
        expect(second.position.x, lessThan(0.3));
        expect(second.position.x, lessThan(0.26));
        // A large jump (> 3 m) snaps position (no long fly-by).
        final jumped = tracker.update(_pose(x: 5.0, t: 0.2))!;
        expect(jumped.position.x, closeTo(5.0, 1e-9));
        // Yaw slowly rotates; smoothed heading stays between old and new, and
        // forward remains horizontal.
        final t2 = ViewerPoseTracker();
        t2.update(_pose(t: 0));
        final q30 = vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), math.pi / 6);
        final q60 = vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), math.pi / 3);
        final a = t2.update(_pose(q: q30, t: 0.1))!;
        final b = t2.update(_pose(q: q60, t: 0.2))!;
        // In viewer coords a yaw to +30° has forward.z negative.
        expect(a.forward.z, lessThan(0));
        expect(a.forward.dot(a.up), closeTo(0, 1e-9));
        expect(b.forward.dot(b.up), closeTo(0, 1e-9));
        // Heading moves monotonically toward the target.
        expect(b.forward.z, lessThanOrEqualTo(a.forward.z + 1e-9));
      },
    );

    test(
      'configurable device-centre offset is applied in source/world coordinates',
      () {
        final tracker = ViewerPoseTracker(
          config: ViewerPoseTrackerConfig(
            devicePositionOffsetSource: vm.Vector3(0.5, 0, 0),
          ),
        );
        final pose = tracker.snap(_pose(x: 1, y: 2, z: 3))!;
        // source (1.5, 2, 3) → viewer (1.5, 3, -2)
        expect(pose.position, vm.Vector3(1.5, 3, -2));
      },
    );

    test(
      'invalid / non-finite poses are rejected by snap and never produce a camera',
      () {
        final tracker = ViewerPoseTracker();
        expect(tracker.snap(_pose(gravity: vm.Vector3.zero())), isNull);
        expect(tracker.snap(_pose(x: double.nan)), isNull);
        expect(tracker.snap(_pose(q: vm.Quaternion(0, 0, 0, 0))), isNull);
        expect(tracker.hasPose, isFalse);
      },
    );
  });

  group('Orbit camera rig helpers', () {
    test(
      'orbit eye is a real position behind the pivot along the viewing direction (never the pivot itself)',
      () {
        final forward = ViewerPoseTracker.orbitViewForward(
          rotationXDeg: -8,
          rotationYDeg: 180,
          rotationZDeg: 0,
        );
        // Default orbit mostly looks along +Z with a small +Y tilt.
        expect(forward.x, closeTo(0, 1e-9));
        expect(forward.y, closeTo(math.sin(8 * math.pi / 180), 1e-9));
        expect(forward.z, closeTo(math.cos(8 * math.pi / 180), 1e-9));
        final pivot = vm.Vector3(3, 4, -2);
        final eye = ViewerPoseTracker.orbitEyePosition(
          pivot: pivot,
          rotationXDeg: -8,
          rotationYDeg: 180,
          rotationZDeg: 0,
          orbitDistanceMeters: 10,
        );
        expect((eye - pivot).length, closeTo(10, 1e-9));
        expect(eye, isNot(pivot));
        // Eye is behind the pivot along −forward.
        expect((eye - pivot - (forward * -10)).length, closeTo(0, 1e-9));
        // Different yaw → different real eye position.
        final eye2 = ViewerPoseTracker.orbitEyePosition(
          pivot: pivot,
          rotationXDeg: -8,
          rotationYDeg: 90,
          rotationZDeg: 0,
          orbitDistanceMeters: 10,
        );
        expect((eye2 - eye).length, greaterThan(1.0));
      },
    );

    test(
      'pose basis → orbit Euler hand-off reproduces the same view direction (incl. gimbal case forward +X)',
      () {
        final poses = <ViewerCameraPose>[
          ViewerPoseTracker().snap(
            _pose(),
          )!, // forward viewer +X (gimbal: right.z=1)
          ViewerPoseTracker().snap(
            _pose(q: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), math.pi / 2)),
          )!, // forward viewer −Z
          ViewerPoseTracker().snap(
            _pose(q: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), -0.8)),
          )!,
          ViewerPoseTracker().snap(
            _pose(q: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), 2.0)),
          )!,
        ];
        for (final pose in poses) {
          final e = orbitEulerFromCameraPose(pose);
          final f = ViewerPoseTracker.orbitViewForward(
            rotationXDeg: e.rotationX,
            rotationYDeg: e.rotationY,
            rotationZDeg: e.rotationZ,
          );
          expect(
            (f - pose.forward).length,
            lessThan(2e-3),
            reason: 'handoff Euler must keep the same view direction',
          );
        }
      },
    );
  });
}
