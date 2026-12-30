import 'dart:math' as math;
import 'dart:ui';

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

/// Test-only controller whose crosshair pool can be emptied after locking to
/// exercise the locked-region local-support fallback deterministically.
class _HidePoolController extends PointCloudViewerController {
  _HidePoolController({required super.parser});

  bool hidePool = false;

  @override
  List<ViewerPickCandidate> collectPickCandidatesAt(
    Offset center, {
    double radius = 16.0,
    int maxCandidates = 12,
    int maxScanPoints = 500000,
  }) {
    if (hidePool) return const <ViewerPickCandidate>[];
    return super.collectPickCandidatesAt(
      center,
      radius: radius,
      maxCandidates: maxCandidates,
      maxScanPoints: maxScanPoints,
    );
  }
}

void _aimFreeFlyAt(PointCloudViewerController c, vm.Vector3 sourceTarget) {
  final pose = c.freeFlyPose!;
  final targetViewer = sourceToViewer(sourceTarget);
  final direction = targetViewer - pose.position;
  final desiredYaw = math.atan2(direction.x, direction.z) * 180.0 / math.pi;
  final desiredPitch =
      math.asin(direction.normalized().y.clamp(-1.0, 1.0)) * 180.0 / math.pi;
  var yawDelta = (desiredYaw - c.freeFlyYawDegrees) % 360.0;
  if (yawDelta > 180) yawDelta -= 360;
  if (yawDelta < -180) yawDelta += 360;
  c.freeFlyLookBy(yawDelta, desiredPitch - c.freeFlyPitchDegrees);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'locked region picks a real member via local support even when the 16px pool is empty',
    () async {
      const spacing = 0.2;
      final points = <Point3D>[
        for (var iz = 0; iz < 17; iz++)
          for (var ix = 0; ix < 17; ix++)
            Point3D(
              vm.Vector3((ix - 4) * spacing, 0, (iz - 4) * spacing),
              width: 1.2,
            ),
      ];
      final c = _HidePoolController(parser: FakePcdParser(points: points));
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/locked-region.pcd');
      c.updateViewerSize(const Size(800, 360));
      final originScreen = c.projectSourceToScreen(vm.Vector3.zero());
      expect(originScreen, isNotNull);
      c.pickPivotAt(originScreen!);
      final center = c.viewerSize.center(Offset.zero);
      final svc = SurfaceSnapService();
      var st = svc.updateFromController(
        c,
        center: center,
        poolRadius: 35,
        maxPoolCandidates: 512,
        force: true,
      );
      expect(st.options, isNotEmpty);
      final lock = svc.lockSurface();
      expect(lock.success, isTrue, reason: lock.message);
      st = svc.state;
      final constraint = st.lockedConstraint!;
      final region = constraint.region!;
      expect(region.inputPointCount, c.displayPointCount);
      expect(region.memberCount, greaterThan(200));
      final maxLocalRawX = constraint.surface.rawCandidates
          .map((candidate) => candidate.sourcePosition.x)
          .reduce(math.max);

      // Move the crosshair to a cell centre far from the locking neighborhood
      // and force the normal crosshair pool to be empty. The locked plane is
      // still visible/continuous there, and its real grid members must remain
      // pickable through the local support query.
      c.hidePool = true;
      expect(c.beginFreeFly(), isTrue);
      final target = vm.Vector3(1.3, 0, 0);
      _aimFreeFlyAt(c, target);
      expect(c.collectPickCandidatesAt(center, radius: 8), isEmpty);
      st = svc.updateFromController(
        c,
        center: center,
        poolRadius: 8,
        maxPoolCandidates: 512,
        force: true,
      );
      expect(st.mode, SurfaceSnapMode.locked);
      expect(st.preview, isNotNull, reason: st.previewErrorMessage);
      expect(st.previewIssue, isNull);
      final picked = st.preview!.result.position;
      expect(picked.x, inInclusiveRange(0.9, 1.6));
      expect(
        picked.x,
        greaterThan(maxLocalRawX + 0.5),
        reason: 'picked member must come from the extended connected region',
      );
      expect(picked.y.abs(), lessThan(1e-6));
      expect(
        region.containsDisplayIndex(st.anchorRawCandidate!.displayIndex),
        isTrue,
      );
    },
  );

  test(
    'locked pick after orbit pan uses the crosshair ray, not the pivot/axis origin',
    () async {
      const spacing = 0.2;
      final points = <Point3D>[
        for (var iz = 0; iz < 17; iz++)
          for (var ix = 0; ix < 17; ix++)
            Point3D(
              vm.Vector3((ix - 4) * spacing, 0, (iz - 4) * spacing),
              width: 1.2,
            ),
      ];
      final c = PointCloudViewerController(
        parser: FakePcdParser(points: points),
      );
      addTearDown(c.dispose);
      await c.loadSnapshot('/fake/orbit-locked-pick.pcd');
      c.updateViewerSize(const Size(800, 360));
      final originScreen = c.projectSourceToScreen(vm.Vector3.zero());
      expect(originScreen, isNotNull);
      c.pickPivotAt(originScreen!);
      final center = c.viewerSize.center(Offset.zero);
      final svc = SurfaceSnapService();
      var st = svc.updateFromController(
        c,
        center: center,
        poolRadius: 35,
        maxPoolCandidates: 512,
        force: true,
      );
      expect(st.options, isNotEmpty);
      expect(svc.lockSurface().success, isTrue);

      final target = vm.Vector3(0.5, 0, 0.5);
      final targetScreen = c.projectSourceToScreen(target);
      expect(targetScreen, isNotNull);
      c.camera.update(
        translation:
            c.translation +
            Offset(center.dx - targetScreen!.dx, center.dy - targetScreen.dy),
      );
      expect(c.projectSourceToScreen(target)!.dx, closeTo(center.dx, 1e-6));
      expect(c.projectSourceToScreen(target)!.dy, closeTo(center.dy, 1e-6));

      st = svc.updateFromController(
        c,
        center: center,
        poolRadius: 16,
        maxPoolCandidates: 512,
        force: true,
      );
      expect(st.mode, SurfaceSnapMode.locked);
      expect(st.preview, isNotNull, reason: st.previewErrorMessage);
      final picked = st.preview!.result.position;
      expect(picked.x, greaterThan(0.2));
      expect(picked.z, greaterThan(0.2));
      expect(
        (picked - target).length,
        lessThan(0.35),
        reason: 'pick must follow the panned crosshair, not the pivot',
      );
    },
  );
}
