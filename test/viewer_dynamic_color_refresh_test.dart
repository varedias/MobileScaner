// Phase 0.5: every state mutation must refresh the dynamic colour buffer
// exactly once. Regression for the old double pass in updateDevicePose et al.
// The counter is diagnostic only; colour values/behaviour are unchanged.
import 'package:flutter/painting.dart' show Offset, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'support/fake_pcd_parser.dart';

ViewerDevicePose _pose({double x = 2, double t = 0}) => ViewerDevicePose(
  position: vm.Vector3(x, 0, 1),
  orientation: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), 0.35),
  gravityWorld: vm.Vector3(0, 0, -9.81),
  timestamp: t,
);

void main() {
  group('Phase 0.5 dynamic colour refresh count (one pass per mutation)', () {
    late PointCloudViewerController c;

    setUp(() async {
      c = PointCloudViewerController(parser: FakePcdParser());
      await c.loadSnapshot('/fake/a.pcd');
      c.updateViewerSize(const Size(1200, 540));
    });

    tearDown(() {
      c.dispose();
    });

    void expectOne(String label, void Function() action) {
      final before = c.debugDynamicColorRefreshCount;
      action();
      expect(
        c.debugDynamicColorRefreshCount - before,
        1,
        reason: '$label must refresh dynamic colours exactly once',
      );
    }

    void expectZero(String label, void Function() action) {
      final before = c.debugDynamicColorRefreshCount;
      action();
      expect(
        c.debugDynamicColorRefreshCount - before,
        0,
        reason: '$label must not refresh the dynamic colour buffer',
      );
    }

    Offset hitPoint() {
      for (final p in c.debugBasePoints) {
        final s = c.projectToScreen(p.position);
        if (s != null) return s;
      }
      throw StateError('no projectable point');
    }

    test(
      'post origin activation + pose updates refresh once (no double pass)',
      () {
        // Baseline bug: activatePostDevicePose/updateDevicePose refreshed twice
        // (one transient camera-listener pass + one explicit _refreshActive pass).
        expectOne('activatePostDevicePose', () {
          expect(c.activatePostDevicePose(_pose(t: 0)), isTrue);
        });
        expect(c.firstPersonAtOrigin, isTrue);

        for (var i = 1; i <= 3; i++) {
          expectOne('updateDevicePose #$i', () {
            c.updateDevicePose(_pose(t: i * 0.1));
          });
        }
        // Orientation-only pose updates through the same path: still one pass.
        expectOne('updateDevicePose orientation-only', () {
          c.updateDevicePose(
            ViewerDevicePose(
              position: vm.Vector3(2, 0, 1),
              orientation: vm.Quaternion.axisAngle(vm.Vector3(0, 0, 1), 0.9),
              gravityWorld: vm.Vector3(0, 0, -9.81),
              timestamp: 1.0,
            ),
          );
        });
      },
    );

    test(
      'first-person follow on/off, resetView, resetDevicePose: one each',
      () {
        c.activatePostDevicePose(_pose(t: 0));
        expectOne('setFollowEnabled(false)', () => c.setFollowEnabled(false));
        expect(c.poseCameraActive, isFalse);
        expectOne('setFollowEnabled(true)', () => c.setFollowEnabled(true));
        expect(c.poseCameraActive, isTrue);

        // resetView updates the camera internally (_applyDefaultCamera); the
        // camera listener's transient pass must be suppressed → exactly one.
        expectOne('resetView (first-person)', c.resetView);
        expect(c.poseCameraActive, isTrue);

        expectOne('resetDevicePose', c.resetDevicePose);
        expect(c.poseCameraActive, isFalse);
      },
    );

    test('user camera notifications still refresh exactly once per update', () {
      // Direct camera update is what gestures do: the camera listener must do
      // one dynamic-colour pass (not suppressed for real interaction).
      expectOne('camera.update rotationY', () {
        c.camera.update(rotationY: c.rotationY + 12);
      });
      expectOne('camera.update userScale', () {
        c.camera.update(userScale: c.userScale + 0.5);
      });
      expectOne('camera.update translation', () {
        c.camera.update(translation: c.translation + const Offset(8, -4));
      });
    });

    test('colour mode / point width / density / defaults: one each', () async {
      expectOne('setPointWidth', () => c.setPointWidth(1.6));
      expectOne(
        'setColorMode(height)',
        () => c.setColorMode(ViewerColorMode.height),
      );
      expectOne(
        'setColorMode(distance)',
        () => c.setColorMode(ViewerColorMode.distance),
      );
      expectOne('setDisplayDensity(standard)', () {
        c.setDisplayDensity(ViewerDensity.standard);
      });
      expectOne('setDisplayDensity(ultra)', () {
        c.setDisplayDensity(ViewerDensity.ultra);
      });

      // restoreDefaults is async; count around the await.
      final before = c.debugDynamicColorRefreshCount;
      await c.restoreDefaults();
      expect(c.debugDynamicColorRefreshCount - before, 1);
    });

    test('focus toggle / pick / radius / clear: one each', () {
      expectOne('setFocusMode(true)', () => c.setFocusMode(true));
      expectOne('setFocusMode(false)', () => c.setFocusMode(false));

      final hit = hitPoint();
      expectOne('focusAt', () {
        expect(c.focusAt(hit), isTrue);
      });
      expectOne('setFocusRadius', () => c.setFocusRadius(1.8));
      expectOne('clearFocus', c.clearFocus);
      expectOne('setFocusMode(false) after pick', () => c.setFocusMode(false));
    });

    test('selection / pivot / density-independent mutations do not double', () {
      expectOne('resetPivot', c.resetPivot);
      // Entering/leaving selection drawing mode only changes input state; the
      // polygon is computed later. Clearing an active selection restores the
      // render list → one refresh.
      expectZero('toggleSelectionMode (on)', c.toggleSelectionMode);
      expectZero('toggleSelectionMode (off)', c.toggleSelectionMode);
      expectOne('clearSelection', c.clearSelection);

      // Non-colour settings never touch the dynamic buffer.
      expectZero(
        'setBackground',
        () => c.setBackground(ViewerBackground.deepBlue),
      );
      expectZero('setShowAxes', () => c.setShowAxes(false));
      expectZero('setShowTrajectory', () => c.setShowTrajectory(false));
      expectZero('setPerspective', () => c.setPerspective(true));
      expectZero('setFirstPersonFov', () => c.setFirstPersonFov(60));
    });

    test('live follow: pose update + follow range refresh exactly once', () {
      c.setFollowEnabled(true);
      expectOne('first live updateDevicePose', () {
        c.updateDevicePose(_pose(t: 0));
      });
      expect(c.firstPersonFollowingDevice, isTrue);
      expect(c.followActive, isTrue);

      expectOne('second live updateDevicePose', () {
        c.updateDevicePose(_pose(x: 2.4, t: 0.1));
      });
      expectOne('setFollowRange (follow active)', () {
        c.setFollowRange(ViewerFollowRange.outdoor);
      });
      final before = c.debugDynamicColorRefreshCount;
      c.setFollowRange(ViewerFollowRange.outdoor); // same range: early return
      expect(c.debugDynamicColorRefreshCount, before);

      expectOne('live resetView', c.resetView);
      expectOne(
        'setFollowEnabled(false) live',
        () => c.setFollowEnabled(false),
      );
    });

    test(
      'legacy position-only follow (no pose) refreshes once on movement',
      () {
        final before = c.debugDynamicColorRefreshCount;
        c.setFollowEnabled(true);
        expect(c.debugDynamicColorRefreshCount - before, 1);
        expectOne('legacy first updateLivePose', () {
          c.updateLivePose(vm.Vector3(1, 2, 0));
        });
        expectOne('legacy moved updateLivePose', () {
          c.updateLivePose(vm.Vector3(1.5, 2.5, 0));
        });
        final beforeSame = c.debugDynamicColorRefreshCount;
        c.updateLivePose(vm.Vector3(1.5, 2.5, 0));
        expect(c.debugDynamicColorRefreshCount, beforeSame);
        expectOne(
          'setFollowEnabled(false) legacy',
          () => c.setFollowEnabled(false),
        );
      },
    );
  });
}
