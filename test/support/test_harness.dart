import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/app.dart';
import 'package:pointtrail_flutter/capture_viewer/capture_pcd_viewer.dart';
import 'package:pointtrail_flutter/capture_viewer/viewer_settings.dart';
import 'package:pointtrail_flutter/state/trail_controller.dart';

import 'fake_pcd_parser.dart';
import 'fake_point_trail_bridge.dart';

/// Narrow phone portrait surface used for overflow checks.
const Size kPortrait = Size(360, 800);

/// Short landscape surface used for overflow checks.
const Size kLandscape = Size(800, 360);

/// A running test app plus handles to its fake bridge, controller, viewer
/// controller and in-memory PCD parser.
class TestApp {
  TestApp({
    required this.fake,
    required this.controller,
    required this.viewer,
    required this.parser,
  });

  final FakePointTrailBridge fake;
  final TrailController controller;
  final CapturePcdViewerController viewer;
  final FakePcdParser parser;
}

/// Pumps the real [PointTrailApp] with a fake bridge, the real embedded
/// Capture viewer controller and an in-memory [FakePcdParser] (no real
/// snapshot files or native view are needed).
///
/// The caller owns the returned handles and must call [disposeApp] before the
/// test ends (the [testApp] wrapper does this in a `finally`).
Future<TestApp> pumpApp(
  WidgetTester tester, {
  FakePointTrailBridge? fake,
  TrailController? controller,
  CapturePcdViewerController? viewer,
  FakePcdParser? parser,
  Size size = kPortrait,
  bool settle = true,
  bool setSurfaceSize = true,
  Duration snapshotInterval = kViewerSnapshotInterval,
}) async {
  final bridge = fake ?? FakePointTrailBridge();
  final c =
      controller ??
      TrailController(bridge, pollInterval: const Duration(milliseconds: 350));
  final p = parser ?? FakePcdParser();
  final v = viewer ?? CapturePcdViewerController(parser: p);
  if (setSurfaceSize) {
    await tester.binding.setSurfaceSize(size);
  }

  await tester.pumpWidget(
    PointTrailApp(
      controller: c,
      viewerController: v,
      snapshotInterval: snapshotInterval,
    ),
  );
  // First frame shows the splash; bootstrap resolves in microtasks.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  if (settle) {
    await tester.pumpAndSettle();
  }
  return TestApp(fake: bridge, controller: c, viewer: v, parser: p);
}

/// Unmounts the app, cancels timers and closes the fake bridge/viewer.
Future<void> disposeApp(WidgetTester tester, TestApp app) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  app.controller.dispose();
  app.fake.dispose();
  app.viewer.dispose();
  await tester.binding.setSurfaceSize(null);
}

/// Declares a widget test that pumps the real app and always cleans it up.
///
/// Cleanup happens inside the test body (before flutter_test's pending-timer
/// assertion) because the page owns the snapshot timer, the controller owns
/// the poll timer and the viewer controller owns the interaction-restore timer.
void testApp(
  String description,
  Future<void> Function(WidgetTester tester, TestApp app) body, {
  Size size = kPortrait,
  FakePointTrailBridge Function()? bridge,
  TrailController Function(FakePointTrailBridge bridge)? controllerBuilder,
  FakePcdParser Function()? parser,
  bool settle = true,
  Duration snapshotInterval = kViewerSnapshotInterval,
}) {
  testWidgets(description, (tester) async {
    final fake = bridge?.call() ?? FakePointTrailBridge();
    final controller =
        controllerBuilder?.call(fake) ??
        TrailController(fake, pollInterval: const Duration(milliseconds: 350));
    final p = parser?.call() ?? FakePcdParser();
    final viewer = CapturePcdViewerController(parser: p);
    TestApp? app;
    try {
      app = await pumpApp(
        tester,
        fake: fake,
        controller: controller,
        viewer: viewer,
        parser: p,
        size: size,
        settle: settle,
        snapshotInterval: snapshotInterval,
      );
      await body(tester, app);
    } finally {
      await disposeApp(
        tester,
        app ??
            TestApp(
              fake: fake,
              controller: controller,
              viewer: viewer,
              parser: p,
            ),
      );
    }
  });
}

/// Lets a SnackBar's auto-dismiss timer expire so no timers remain pending.
Future<void> pumpSnackBarOut(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(seconds: 4));
  await tester.pump(const Duration(milliseconds: 300));
}

/// Scrolls [finder] into view, taps it and pumps the SnackBar entrance.
Future<void> tapAndPump(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}
