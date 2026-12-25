import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/first_person_camera.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Camera pose used by the projection-math tests: viewer forward +X, up +Y,
/// right +Z (right = forward × up). The camera anchor is the origin of the
/// incoming relative vertices.
final _pose = ViewerCameraPose(
  position: vm.Vector3.zero(),
  forward: vm.Vector3(1, 0, 0),
  up: vm.Vector3(0, 1, 0),
  right: vm.Vector3(0, 0, 1),
  timestamp: 0,
);

const _viewport = Size(1200, 540); // logical px; half height = 270

double _focal({double fov = 65, double userScale = 3}) =>
    270 / math.tan((fov * math.pi / 180.0) / 2.0) * (userScale / 3.0);

vm.Matrix4 _matrix({
  Size viewport = _viewport,
  bool perspective = true,
  ViewerFirstPersonConfig config = const ViewerFirstPersonConfig(),
  double userScale = 3,
  ViewerCameraPose? pose,
}) => FirstPersonCameraProjection.buildMatrix(
  pose: pose ?? _pose,
  viewport: viewport,
  perspective: perspective,
  config: config,
  userScale: userScale,
);

vm.Vector3 _project(vm.Matrix4 m, double x, double y, double z) {
  final v = vm.Vector3(x, y, z);
  m.perspectiveTransform(v);
  return v;
}

void main() {
  group('first-person camera constants', () {
    test(
      'defaults: vertical FOV 65° (35–85), near 0.08 m, far 300 m, zoom 0.5–12× base 3.0',
      () {
        expect(kViewerFirstPersonFovDegrees, 65.0);
        expect(kViewerFirstPersonMinFovDegrees, 35.0);
        expect(kViewerFirstPersonMaxFovDegrees, 85.0);
        expect(kViewerFirstPersonNearMeters, 0.08);
        expect(kViewerFirstPersonFarMeters, 300.0);
        expect(kViewerFirstPersonMinUserScale, 0.5);
        expect(kViewerFirstPersonMaxUserScale, 12.0);
        const config = ViewerFirstPersonConfig();
        expect(config.fovDegrees, 65.0);
        expect(config.nearMeters, 0.08);
        expect(config.farMeters, 300.0);
        expect(config.minUserScale, 0.5);
        expect(config.maxUserScale, 12.0);
        expect(config.sanitizedFov, 65.0);
        expect(config.sanitizedNear, 0.08);
        expect(config.sanitizedFar, 300.0);
        // copyWith only changes what is passed.
        final wider = config.copyWith(fovDegrees: 80, farMeters: 120);
        expect(wider.fovDegrees, 80);
        expect(wider.nearMeters, 0.08);
        expect(wider.farMeters, 120);
        expect(wider.minUserScale, 0.5);
        expect(wider.maxUserScale, 12.0);
      },
    );

    test(
      'config sanitisation: FOV clamps to 35–85, non-finite FOV falls back to 65; bad near/far are repaired',
      () {
        expect(const ViewerFirstPersonConfig(fovDegrees: 1).sanitizedFov, 35.0);
        expect(
          const ViewerFirstPersonConfig(fovDegrees: -20).sanitizedFov,
          35.0,
        );
        expect(
          const ViewerFirstPersonConfig(fovDegrees: 120).sanitizedFov,
          85.0,
        );
        expect(
          const ViewerFirstPersonConfig(fovDegrees: double.nan).sanitizedFov,
          65.0,
        );
        expect(
          const ViewerFirstPersonConfig(
            fovDegrees: double.infinity,
          ).sanitizedFov,
          65.0,
        );
        // near must be finite and >= 0.01; otherwise the default 0.08 is used.
        expect(
          const ViewerFirstPersonConfig(nearMeters: 0.0).sanitizedNear,
          0.08,
        );
        expect(
          const ViewerFirstPersonConfig(nearMeters: -2).sanitizedNear,
          0.08,
        );
        expect(
          const ViewerFirstPersonConfig(nearMeters: double.nan).sanitizedNear,
          0.08,
        );
        // far must be finite and > near + 1 m; otherwise it is repaired.
        expect(
          const ViewerFirstPersonConfig(farMeters: 0.2).sanitizedFar,
          300.0,
        );
        expect(
          const ViewerFirstPersonConfig(
            farMeters: double.infinity,
          ).sanitizedFar,
          300.0,
        );
        expect(
          const ViewerFirstPersonConfig(
            nearMeters: 2,
            farMeters: 2.5,
          ).sanitizedFar,
          300.0,
        );
        // Valid custom planes are kept.
        const custom = ViewerFirstPersonConfig(
          fovDegrees: 50,
          nearMeters: 0.5,
          farMeters: 80,
        );
        expect(custom.sanitizedFov, 50.0);
        expect(custom.sanitizedNear, 0.5);
        expect(custom.sanitizedFar, 80.0);
      },
    );
  });

  group('FirstPersonCameraProjection.focalPixels', () {
    test(
      'focal = (H/2) / tan(vFov/2) at neutral userScale 3.0: 270 / tan(32.5°) ≈ 423.55 px',
      () {
        final f = FirstPersonCameraProjection.focalPixels(
          viewport: _viewport,
          fovDegrees: kViewerFirstPersonFovDegrees,
          userScale: 3.0,
        );
        final expected = 270.0 / math.tan(32.5 * math.pi / 180.0);
        expect(f, closeTo(expected, 1e-9));
        // (≈423.82 px; the task's 423.55 is a rounded rule-of-thumb value.)
        expect(f, closeTo(423.82, 0.01));
      },
    );

    test(
      'pinch zoom scales the focal linearly: 2× userScale doubles it, 0.5× halves it',
      () {
        final f3 = FirstPersonCameraProjection.focalPixels(
          viewport: _viewport,
          fovDegrees: 65,
          userScale: 3.0,
        );
        final f6 = FirstPersonCameraProjection.focalPixels(
          viewport: _viewport,
          fovDegrees: 65,
          userScale: 6.0,
        );
        final f15 = FirstPersonCameraProjection.focalPixels(
          viewport: _viewport,
          fovDegrees: 65,
          userScale: 1.5,
        );
        expect(f6, closeTo(f3 * 2.0, 1e-9));
        expect(f15, closeTo(f3 / 2.0, 1e-9));
        // An explicit baseUserScale only changes the neutral reference.
        expect(
          FirstPersonCameraProjection.focalPixels(
            viewport: _viewport,
            fovDegrees: 65,
            userScale: 6.0,
            baseUserScale: 1.5,
          ),
          closeTo(f3 * 4.0, 1e-9),
          reason: 'neutral reference 1.5 → userScale 6 is 4× the focal',
        );
      },
    );

    test(
      'wider FOV → smaller focal; focal depends on viewport HEIGHT only',
      () {
        double f(double fov) => FirstPersonCameraProjection.focalPixels(
          viewport: _viewport,
          fovDegrees: fov,
          userScale: 3.0,
        );
        expect(f(85), lessThan(f(65)));
        expect(f(65), lessThan(f(35)));
        // Same height, wider viewport → same focal (vertical FOV).
        final wide = FirstPersonCameraProjection.focalPixels(
          viewport: const Size(1600, 540),
          fovDegrees: 65,
          userScale: 3.0,
        );
        expect(wide, closeTo(f(65), 1e-9));
        // Taller viewport → proportional focal.
        final tall = FirstPersonCameraProjection.focalPixels(
          viewport: const Size(1200, 1080),
          fovDegrees: 65,
          userScale: 3.0,
        );
        expect(tall, closeTo(f(65) * 2, 1e-9));
        // Degenerate viewport → 0 (caller falls back / draws nothing).
        expect(
          FirstPersonCameraProjection.focalPixels(
            viewport: Size.zero,
            fovDegrees: 65,
            userScale: 3.0,
          ),
          0,
        );
        expect(
          FirstPersonCameraProjection.focalPixels(
            viewport: const Size(1200, 0),
            fovDegrees: 65,
            userScale: 3.0,
          ),
          0,
        );
      },
    );
  });

  group('FirstPersonCameraProjection.horizontalFovDegrees', () {
    test(
      '20:9 viewport (1200×540) at vertical FOV 65° → ≈109.5° horizontal; wider aspect → wider horizontal FOV',
      () {
        final h = FirstPersonCameraProjection.horizontalFovDegrees(
          viewport: _viewport,
          fovDegrees: 65,
        );
        expect(h, closeTo(109.52, 0.05));
        // 16:9 (1200×675) is narrower horizontally than 20:9.
        final h169 = FirstPersonCameraProjection.horizontalFovDegrees(
          viewport: const Size(1200, 675),
          fovDegrees: 65,
        );
        expect(h169, closeTo(97.11, 0.05));
        expect(h, greaterThan(h169));
        expect(
          h169,
          greaterThan(65),
          reason: 'landscape horizontal FOV > vertical',
        );
        // Square viewport: horizontal == vertical.
        final square = FirstPersonCameraProjection.horizontalFovDegrees(
          viewport: const Size(540, 540),
          fovDegrees: 65,
        );
        expect(square, closeTo(65.0, 1e-9));
        // Wider vertical FOV → wider horizontal FOV.
        final wider = FirstPersonCameraProjection.horizontalFovDegrees(
          viewport: _viewport,
          fovDegrees: 85,
        );
        expect(wider, greaterThan(h));
        // Degenerate viewport → 0.
        expect(
          FirstPersonCameraProjection.horizontalFovDegrees(
            viewport: Size.zero,
            fovDegrees: 65,
          ),
          0,
        );
      },
    );
  });

  group('FirstPersonCameraProjection.buildMatrix — true perspective', () {
    test(
      'camera-space (right 3, up 1, depth 10) → focal-scaled screen offset (127.065, −42.355) px before the viewport centre',
      () {
        // forward +X / up +Y / right +Z: anchor-relative viewer vector
        // q = (10, 1, 3) has x_cam = right·q = 3, y_cam = up·q = 1, d = forward·q = 10.
        final f = _focal();
        final p = _project(_matrix(), 10, 1, 3);
        expect(p.x, closeTo(f * 3 / 10, 1e-9));
        expect(p.y, closeTo(-f * 1 / 10, 1e-9));
        // With the controller's viewport-centre offset: (727.14, 227.62).
        expect(p.x + 600, closeTo(727.14, 0.01));
        expect(p.y + 270, closeTo(227.62, 0.01));
        // Depth is mapped into NDC (−1..1) and this point is inside near..far.
        expect(p.z, greaterThan(-1));
        expect(p.z, lessThan(1));
      },
    );

    test(
      'perspective divide: same lateral offset projects smaller as depth grows (farther points converge)',
      () {
        final m = _matrix();
        final near = _project(m, 10, 1, 3); // depth 10
        final far = _project(m, 20, 1, 3); // depth 20, same x_cam/y_cam
        final f = _focal();
        expect(near.x, closeTo(f * 3 / 10, 1e-9));
        expect(far.x, closeTo(f * 3 / 20, 1e-9));
        expect(far.x, closeTo(near.x / 2, 1e-9));
        expect(far.y, closeTo(near.y / 2, 1e-9));
        // A point twice as far on the same ray (same x_cam/d) keeps its angle.
        final onRay = _project(m, 20, 2, 6);
        expect(onRay.x, closeTo(near.x, 1e-9));
        expect(onRay.y, closeTo(near.y, 1e-9));
        // ...but its NDC depth is closer to the far plane.
        expect(onRay.z, greaterThan(near.z));
        expect(onRay.z, lessThan(1));
      },
    );

    test(
      'near 0.08 / far 300 map to NDC z = −1 / +1; closer than near, at the camera, behind and beyond far are outside (clipped)',
      () {
        final m = _matrix();
        final atNear = _project(m, 0.08, 0, 0);
        final atFar = _project(m, 300.0, 0, 0);
        expect(atNear.z, closeTo(-1.0, 1e-9));
        expect(atFar.z, closeTo(1.0, 1e-9));

        // Closer than near → z < −1.
        expect(_project(m, 0.04, 0, 0).z, lessThan(-1.0));
        expect(_project(m, 0.0, 0, 0).z, lessThan(-1.0));
        // Beyond far → z > +1.
        expect(_project(m, 300.5, 0, 0).z, greaterThan(1.0));
        expect(_project(m, 1000.0, 0, 0).z, greaterThan(1.0));
        // Behind the camera (forward·q < 0): the NDC z leaves [−1, 1] as well.
        final behind = _project(m, -5, 0, 0);
        expect(5 * 1.0, greaterThan(0)); // forward·q = −5 < 0
        expect(behind.z, greaterThan(1.0));
        expect(behind.z.isFinite, isTrue);
        // The camera plane itself has w = 0 → no finite projection.
        final atCamera = _project(m, 0, 1, 0);
        expect(atCamera.z.isFinite, isFalse);
        // Points exactly on the near/far planes remain inside with tolerance.
        for (final d in <double>[0.09, 1.0, 10.0, 299.0]) {
          final z = _project(m, d, 0, 0).z;
          expect(z, inInclusiveRange(-1.0, 1.0));
        }
      },
    );

    test('custom near/far config drives the NDC mapping and the matrix', () {
      const config = ViewerFirstPersonConfig(
        fovDegrees: 50,
        nearMeters: 0.5,
        farMeters: 50,
      );
      final m = _matrix(config: config);
      expect(_project(m, 0.5, 0, 0).z, closeTo(-1.0, 1e-9));
      expect(_project(m, 50.0, 0, 0).z, closeTo(1.0, 1e-9));
      expect(_project(m, 0.2, 0, 0).z, lessThan(-1.0));
      expect(_project(m, 60.0, 0, 0).z, greaterThan(1.0));
      // FOV 50° → a different focal than the 65° default.
      final f50 = 270.0 / math.tan(25 * math.pi / 180.0);
      final p = _project(m, 10, 1, 3);
      expect(p.x, closeTo(f50 * 3 / 10, 1e-9));
      expect(p.y, closeTo(-f50 * 1 / 10, 1e-9));
      // The full default config uses the default planes.
      final d = _matrix();
      expect(_project(d, 0.08, 0, 0).z, closeTo(-1.0, 1e-9));
      expect(_project(d, 300.0, 0, 0).z, closeTo(1.0, 1e-9));
    });

    test(
      'userScale 2× doubles the focal → screen offsets double; rotation of the camera changes which direction is depth',
      () {
        final f = _focal();
        final base = _project(_matrix(), 10, 1, 3);
        final zoomed = _project(_matrix(userScale: 6.0), 10, 1, 3);
        expect(zoomed.x, closeTo(base.x * 2.0, 1e-9));
        expect(zoomed.y, closeTo(base.y * 2.0, 1e-9));
        expect(
          zoomed.z,
          closeTo(base.z, 1e-9),
          reason: 'zoom is focal-only; depth unchanged',
        );

        // Yaw the camera 90° so it looks along the old right axis (+Z) with
        // forward=(0,0,1), up=(0,1,0), right=forward×up=(-1,0,0).
        final yawed = ViewerCameraPose(
          position: vm.Vector3.zero(),
          forward: vm.Vector3(0, 0, 1),
          up: vm.Vector3(0, 1, 0),
          right: vm.Vector3(-1, 0, 0),
          timestamp: 0,
        );
        final rotated = _project(_matrix(pose: yawed), 10, 1, 3);
        // x_cam = right·q = −10, y_cam = 1, d = forward·q = 3.
        expect(rotated.x, closeTo(f * (-10) / 3, 1e-9));
        expect(rotated.y, closeTo(-f * 1 / 3, 1e-9));
        // A point that was 10 m in front (+X) is now 5 m behind the camera: clipped.
        expect(_project(_matrix(pose: yawed), 10, 0, -5).z, greaterThan(1.0));
      },
    );

    test(
      'viewport height sets the focal (1200×540 vs 1200×1080) and centre is applied by the caller',
      () {
        final f = _focal();
        final small = _project(
          _matrix(viewport: const Size(1200, 540)),
          10,
          1,
          3,
        );
        final tall = _project(
          _matrix(viewport: const Size(1200, 1080)),
          10,
          1,
          3,
        );
        expect(small.x, closeTo(f * 3 / 10, 1e-9));
        expect(tall.x, closeTo(small.x * 2, 1e-9));
        expect(tall.y, closeTo(small.y * 2, 1e-9));
      },
    );
  });

  group(
    'FirstPersonCameraProjection.buildMatrix — orthographic first-person option',
    () {
      test(
        'orthographic pixels-per-metre = focal / 5 m reference depth: x/y = (f/5)·camera coords, no divide',
        () {
          expect(kViewerFirstPersonOrthoReferenceDepthMeters, 5.0);
          final m = _matrix(perspective: false);
          final f = _focal();
          final of = f / kViewerFirstPersonOrthoReferenceDepthMeters;
          final near = _project(m, 10, 1, 3);
          final far = _project(m, 40, 1, 3);
          // x_cam = 3, y_cam = 1 for both; no /d, and the reference depth is 5 m
          // (so an object at 5 m looks the same size as in perspective).
          expect(near.x, closeTo(of * 3, 1e-9));
          expect(near.y, closeTo(-of * 1, 1e-9));
          expect(far.x, closeTo(of * 3, 1e-9));
          expect(far.y, closeTo(-of * 1, 1e-9));
          expect(near.x, closeTo(far.x, 1e-9));
          expect(near.y, closeTo(far.y, 1e-9));
          // The same point at the 5 m reference depth projects to the SAME pixel in
          // perspective and orthographic first-person (no 5× zoom jump).
          final persp5m = _project(_matrix(), 5, 1, 3);
          expect(near.x, closeTo(persp5m.x, 1e-9));
          expect(near.y, closeTo(persp5m.y, 1e-9));
          // Pixels-per-metre is f/5, not f: a 10 m point is NOT f·x_cam.
          expect(near.x, closeTo(f * 3 / 5, 1e-9));
          expect(near.x, isNot(closeTo(f * 3, 1e-6)));
          // Focal still scales with userScale and FOV.
          final zoomed = _project(
            _matrix(perspective: false, userScale: 6),
            10,
            1,
            3,
          );
          expect(zoomed.x, closeTo(near.x * 2, 1e-9));
          // Wider FOV → smaller focal → smaller orthographic pixels-per-metre.
          const wider = ViewerFirstPersonConfig(fovDegrees: 85);
          final widerX = _project(
            _matrix(perspective: false, config: wider),
            10,
            1,
            3,
          ).x;
          expect(widerX, lessThan(near.x));
          expect(widerX, closeTo(_focal(fov: 85) / 5 * 3, 1e-9));
        },
      );

      test(
        'linear depth mapping: near → −1, far → +1, behind/beyond clipped',
        () {
          final m = _matrix(perspective: false);
          expect(_project(m, 0.08, 0, 0).z, closeTo(-1.0, 1e-9));
          expect(_project(m, 300.0, 0, 0).z, closeTo(1.0, 1e-9));
          // Linear: midpoint in depth maps to midpoint in NDC.
          expect(_project(m, 150.04, 0, 0).z, closeTo(0.0, 0.01));
          expect(_project(m, 0.0, 0, 0).z, lessThan(-1.0));
          expect(_project(m, 301.0, 0, 0).z, greaterThan(1.0));
          expect(_project(m, -50.0, 0, 0).z, lessThan(-1.0));
        },
      );
    },
  );

  group('viewer pose helpers', () {
    test(
      'viewerCameraPoseAtOrigin keeps the orientation and moves the camera to (0,0,0)',
      () {
        final device = ViewerCameraPose(
          position: vm.Vector3(4, 1, 0),
          forward: vm.Vector3(0, 0, -1),
          up: vm.Vector3(0, 1, 0),
          right: vm.Vector3(-1, 0, 0),
          timestamp: 1.5,
        );
        final origin = viewerCameraPoseAtOrigin(device);
        expect(origin.position, vm.Vector3.zero());
        expect(origin.forward, device.forward);
        expect(origin.up, device.up);
        expect(origin.right, device.right);
        expect(origin.timestamp, device.timestamp);
        // The original device pose is untouched (camera position is not lost).
        expect(device.position, vm.Vector3(4, 1, 0));
      },
    );

    test(
      'fallback first-person pose looks along +Z with +Y up and a right-handed basis',
      () {
        final p = viewerFirstPersonFallbackPose();
        expect(p.position, vm.Vector3.zero());
        expect(p.forward, vm.Vector3(0, 0, 1));
        expect(p.up, vm.Vector3(0, 1, 0));
        expect(p.right, vm.Vector3(-1, 0, 0));
        expect(p.forward.dot(p.up), closeTo(0, 1e-12));
        expect(p.forward.cross(p.up), p.right);
        expect(p.forward.length, closeTo(1, 1e-12));
      },
    );
  });
}
