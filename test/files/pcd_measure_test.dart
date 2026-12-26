import 'dart:io';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/measure/measure_geometry.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

Finder _k(String key) => find.byKey(ValueKey<String>(key));
String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_k(key)).data ?? '';

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int rounds = 100,
  String? reason,
}) async {
  for (var i = 0; i < rounds && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
    await tester.pump(const Duration(milliseconds: 12));
  }
  expect(done(), isTrue, reason: reason ?? 'condition not reached');
  await tester.pump();
}

/// Let SnackBar auto-dismiss timers finish so they cannot cover panel buttons
/// or remain pending at the end of the test.
Future<void> _flushSnackBars(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(SnackBar).evaluate().isEmpty) break;
  }
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = _k(key);
  expect(finder, findsOneWidget, reason: 'missing $key');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 140));
}

void _setSurface(WidgetTester tester, {Size size = const Size(800, 360)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _wrap(Widget home, {double textScale = 1.0}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildPointTrailTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: home,
);

class _Harness {
  _Harness({required this.dir, required this.file, required this.controller});

  final Directory dir;
  final File file;
  final PointCloudViewerController controller;
}

Future<_Harness> _pumpViewer(
  WidgetTester tester,
  List<List<double>> sourcePoints, {
  double textScale = 1.0,
}) async {
  _setSurface(tester);
  final dir = Directory.systemTemp.createTempSync('pointtrail_measure_');
  addTearDown(() {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final file = File('${dir.path}${Platform.pathSeparator}measure_map.pcd')
    ..writeAsStringSync('placeholder');
  final controller = PointCloudViewerController(
    parser: FakePcdParser(
      points: <Point3D>[
        for (final p in sourcePoints) Point3D(vm.Vector3(p[0], p[1], p[2])),
      ],
    ),
  );
  addTearDown(controller.dispose);
  tester.view.physicalSize = const Size(800, 360);
  await tester.pumpWidget(
    _wrap(
      PcdViewerPage(
        filePath: file.path,
        fileName: 'measure_map.pcd',
        controller: controller,
      ),
      textScale: textScale,
    ),
  );
  await _pumpUntil(
    tester,
    () =>
        controller.hasData &&
        controller.viewerSize.width > 0 &&
        _k('pcd-viewer-measure').evaluate().isNotEmpty,
    reason: 'PCD viewer + measure entry not ready',
  );
  return _Harness(dir: dir, file: file, controller: controller);
}

Future<void> _openMeasure(WidgetTester tester) async {
  await _tapKey(tester, 'pcd-viewer-measure');
  await tester.pump(const Duration(milliseconds: 160));
  expect(_k('pcd-measure-window'), findsOneWidget);
  expect(_k('pcd-measure-panel'), findsOneWidget);
  expect(_k('pcd-measure-overlay'), findsOneWidget);
  expect(find.text('测量'), findsWidgets);
}

/// Uses the existing double-tap pivot picker to place [source] exactly at the
/// crosshair (canvas centre) so the candidate is deterministic.
Future<void> _pivotTo(
  WidgetTester tester,
  PointCloudViewerController controller,
  vm.Vector3 source,
) async {
  final screen = controller.projectSourceToScreen(source);
  expect(screen, isNotNull, reason: 'source point is not projectable');
  controller.pickPivotAt(screen!);
  await tester.pump();
  final pivot = controller.pivotSource;
  expect(
    (pivot - source).length,
    lessThan(0.05),
    reason: 'pivot should be the requested source point, got $pivot',
  );
  await tester.pump(const Duration(milliseconds: 160));
  await _flushSnackBars(tester);
  expect(
    _text(tester, 'measure-candidate'),
    contains('候选'),
    reason: 'crosshair should have a candidate at the centred point',
  );
}

void main() {
  testWidgets(
    'v0.30 测量：准星磁吸候选 → 两点 5.000m → 第二组 2.236m（水平/高差/坡度）→ 删除/清空 → 退出恢复工具与 Focus',
    (tester) async {
      final a = vm.Vector3(0, 0, 0);
      final b = vm.Vector3(3, 4, 0);
      final c = vm.Vector3(1, 0, 2);
      final d = vm.Vector3(4, 0, 0);
      final h = await _pumpViewer(tester, <List<double>>[
        <double>[a.x, a.y, a.z],
        <double>[b.x, b.y, b.z],
        <double>[c.x, c.y, c.z],
        <double>[d.x, d.y, d.z],
      ]);
      final controller = h.controller;

      await _openMeasure(tester);
      expect(_k('measure-tool-length'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('measure-tool-angle')),
        findsOneWidget,
      );
      expect(_k('measure-camera-orbit'), findsOneWidget);
      expect(_k('measure-camera-fly'), findsOneWidget);
      expect(_k('measure-confirm'), findsOneWidget);
      expect(_k('measure-snap'), findsOneWidget);
      // Focus bar / normal tools are hidden while measuring.
      expect(_k('viewer-focus-toggle'), findsNothing);
      expect(_k('pcd-viewer-fit'), findsNothing);
      expect(_k('pcd-viewer-measure'), findsNothing);
      // Initial cloud has A at the origin (screen centre) → candidate exists.
      expect(_k('measure-step'), findsOneWidget);
      expect(_text(tester, 'measure-step'), '第 1 点 / 共 2 点');
      expect(_text(tester, 'measure-candidate'), contains('候选'));

      // --- First measurement: A(0,0,0) → B(3,4,0) = 5.000 m ---------------
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');
      expect(_k('measure-record-1'), findsNothing);
      await _pivotTo(tester, controller, b);
      await _tapKey(tester, 'measure-confirm');
      expect(_k('measure-record-1'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '长度 1');
      expect(_text(tester, 'measure-result-value'), '5.000 m');
      expect(_text(tester, 'measure-result-detail'), contains('水平 5.000 m'));
      expect(_text(tester, 'measure-result-detail'), contains('高差 +0.000 m'));
      expect(_text(tester, 'measure-step'), '第 1 点 / 共 2 点');
      // Overlay still present with a completed record; no candidate-dependent crash.
      expect(_k('pcd-measure-overlay'), findsOneWidget);

      // --- Second measurement: C(1,0,2) → A(0,0,0) = sqrt(5) ≈ 2.236 m -----
      await _pivotTo(tester, controller, c);
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');
      await _pivotTo(tester, controller, a);
      await _tapKey(tester, 'measure-confirm');
      expect(_k('measure-record-2'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '长度 2');
      expect(_text(tester, 'measure-result-value'), '2.236 m');
      expect(
        _text(tester, 'measure-result-detail'),
        '水平 1.000 m · 高差 -2.000 m · 坡度 -200.0%',
      );

      // --- Snap radius cycles 标准 16 → 宽松 26 → 精确 8 → 标准 16 --------
      expect(find.text('吸附：标准 16px'), findsOneWidget);
      await _tapKey(tester, 'measure-snap');
      expect(find.text('吸附：宽松 26px'), findsOneWidget);
      await _tapKey(tester, 'measure-snap');
      expect(find.text('吸附：精确 8px'), findsOneWidget);
      await _tapKey(tester, 'measure-snap');
      expect(find.text('吸附：标准 16px'), findsOneWidget);

      // --- Delete one record / clear all -----------------------------------
      await _tapKey(tester, 'measure-record-delete-2');
      expect(_k('measure-record-2'), findsNothing);
      expect(_text(tester, 'measure-result-value'), '5.000 m');
      await _tapKey(tester, 'measure-clear');
      expect(_k('measure-record-1'), findsNothing);
      expect(_k('measure-result-value'), findsNothing);
      expect(_k('measure-empty'), findsOneWidget);
      expect(_text(tester, 'measure-step'), '第 1 点 / 共 2 点');

      // --- Undo in-progress point -----------------------------------------
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');
      await _tapKey(tester, 'measure-undo');
      expect(_text(tester, 'measure-step'), '第 1 点 / 共 2 点');
      // 选点 with a real candidate but identical draft/point is covered below via quick flow.
      await _tapKey(tester, 'measure-undo'); // no-op safe when nothing to undo

      // --- Exit restores normal viewer chrome -------------------------------
      await _tapKey(tester, 'overlay-close');
      expect(_k('pcd-measure-window'), findsNothing);
      expect(_k('pcd-measure-overlay'), findsNothing);
      expect(_k('pcd-viewer-measure'), findsOneWidget);
      expect(_k('viewer-focus-toggle'), findsOneWidget);
      expect(_k('pcd-viewer-fit'), findsNothing, reason: '适配 removed v0.31');
      expect(_k('pcd-viewer-map-tools'), findsOneWidget);
      expect(_k('pcd-viewer-display'), findsOneWidget);
      expect(controller.freeFlyActive, isFalse);
      expect(tester.takeException(), isNull);
      await _flushSnackBars(tester);
    },
  );

  testWidgets('v0.30 无候选：准星在空白处 → 未对准点 / 选点不产生点 / 提示靠近；转到真实点后可选', (
    tester,
  ) async {
    // All points are far from the origin (initial orbit pivot): the centre
    // crosshair initially has no candidate within the snap radius.
    final cloud = <List<double>>[
      <double>[6, 6, 0],
      <double>[7, 6, 0],
      <double>[6, 7, 0],
      <double>[5, 6, 2],
    ];
    final h = await _pumpViewer(tester, cloud);
    final controller = h.controller;
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 160));
    expect(_text(tester, 'measure-candidate'), contains('未对准点'));
    expect(_k('measure-confirm'), findsOneWidget);

    await _tapKey(tester, 'measure-confirm');
    expect(_k('measure-hint'), findsOneWidget);
    expect(_text(tester, 'measure-hint'), contains('准星附近没有点'));
    expect(_k('measure-record-1'), findsNothing);
    expect(_text(tester, 'measure-step'), '第 1 点 / 共 2 点');
    expect(_k('measure-empty'), findsOneWidget);

    // Move the crosshair onto a real point → magnet finds it.
    await _pivotTo(tester, controller, vm.Vector3(6, 6, 0));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');
    expect(_k('measure-hint'), findsNothing);
    expect(controller.freeFlyActive, isFalse);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.30 多候选：吸附半径内多个点 → 候选 1/N；换一个循环 2/N 后「选点」采用切换后的候选', (
    tester,
  ) async {
    final b = vm.Vector3(3, 4, 0);
    final h = await _pumpViewer(tester, <List<double>>[
      <double>[0, 0, 0],
      <double>[0.15, 0, 0],
      <double>[0, 0.15, 0],
      <double>[0, 0, 0.15],
      <double>[3, 4, 0],
      <double>[1, 0, 2],
    ]);
    final controller = h.controller;
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 160));
    final center = Offset(
      controller.viewerSize.width / 2,
      controller.viewerSize.height / 2,
    );
    final list = controller.pickCandidatesAt(
      center,
      radius: 16,
      maxCandidates: 12,
    );
    expect(
      list.length,
      greaterThan(1),
      reason: 'clustered points near the origin should give several candidates',
    );
    final before = _text(tester, 'measure-candidate');
    expect(before, startsWith('候选 1/${list.length}'));
    await _tapKey(tester, 'measure-cycle');
    final after = _text(tester, 'measure-candidate');
    expect(after, startsWith('候选 2/${list.length}'));
    expect(after, isNot(before));
    final expected = measurePointPair(
      list[1].sourcePosition,
      b,
      up: controller.upSource,
    ).label;
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');
    await _pivotTo(tester, controller, b);
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-value'), expected);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.30 测量浮窗 800×360 + 1.3× 字体：环绕与漫游控件、选点面板不溢出', (tester) async {
    final h = await _pumpViewer(tester, <List<double>>[
      <double>[0, 0, 0],
      <double>[3, 4, 0],
      <double>[1, 0, 2],
      <double>[4, 0, 0],
    ], textScale: 1.3);
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.takeException(), isNull);
    expect(_k('measure-confirm'), findsOneWidget);
    await _tapKey(tester, 'measure-camera-fly');
    expect(h.controller.freeFlyActive, isTrue);
    await tester.pump(const Duration(milliseconds: 160));
    expect(_k('measure-look-area'), findsOneWidget);
    expect(_k('measure-fly-forward'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tapKey(tester, 'measure-camera-orbit');
    expect(h.controller.freeFlyActive, isFalse);
    expect(tester.takeException(), isNull);
    await _tapKey(tester, 'overlay-close');
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.30 漫游飞行：进入/方向键连续移动/拖动转向/精调小步/复位/环绕切换与退出恢复', (tester) async {
    final h = await _pumpViewer(tester, <List<double>>[
      <double>[0, 0, 0],
      <double>[3, 4, 0],
      <double>[1, 0, 2],
      <double>[4, 0, 0],
    ]);
    final controller = h.controller;
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 160));
    expect(controller.freeFlyActive, isFalse);
    expect(_k('measure-look-area'), findsNothing);
    expect(_k('measure-fly-forward'), findsNothing);

    await _tapKey(tester, 'measure-camera-fly');
    expect(controller.freeFlyActive, isTrue);
    expect(_k('measure-look-area'), findsOneWidget);
    expect(_k('measure-fly-forward'), findsOneWidget);
    expect(_k('measure-fly-back'), findsOneWidget);
    expect(_k('measure-fly-left'), findsOneWidget);
    expect(_k('measure-fly-right'), findsOneWidget);
    expect(_k('measure-fly-up'), findsOneWidget);
    expect(_k('measure-fly-down'), findsOneWidget);
    expect(_k('measure-fly-fine'), findsOneWidget);
    expect(_k('measure-fly-reset'), findsOneWidget);
    expect(find.text('漫游飞行'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 160));

    final start = vm.Vector3.copy(controller.freeFlyPositionViewer);
    final startYaw = controller.freeFlyYawDegrees;

    // Hold 前进: tapDown starts moving + timer repeats; release stops.
    final fwd = _k('measure-fly-forward');
    final g = await tester.startGesture(tester.getCenter(fwd));
    await tester.pump(const Duration(milliseconds: 420));
    await g.up();
    await tester.pump(const Duration(milliseconds: 120));
    final moved = controller.freeFlyPositionViewer - start;
    expect(
      moved.length,
      greaterThan(0.15),
      reason: 'holding 前进 should move the fly camera',
    );
    final afterForward = vm.Vector3.copy(controller.freeFlyPositionViewer);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      (controller.freeFlyPositionViewer - afterForward).length,
      lessThan(1e-9),
      reason: 'releasing the pad stops movement',
    );

    // Drag to look: right drag turns right (yaw decreases), up drag looks up.
    await tester.drag(_k('measure-look-area'), const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.freeFlyYawDegrees, isNot(closeTo(startYaw, 1e-6)));
    final yawAfterLook = controller.freeFlyYawDegrees;
    await tester.drag(_k('measure-look-area'), const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.freeFlyPitchDegrees, isNot(closeTo(0, 1e-6)));
    expect(yawAfterLook, isNot(closeTo(0, 1e-6)));

    // Reset returns to the entry pose (position + yaw).
    await _tapKey(tester, 'measure-fly-reset');
    await tester.pump(const Duration(milliseconds: 160));
    expect((controller.freeFlyPositionViewer - start).length, lessThan(1e-6));
    expect(controller.freeFlyYawDegrees, closeTo(startYaw, 1e-6));

    // Coarse single tap vs 精调 single tap: fine step is much smaller.
    await tester.tap(_k('measure-fly-forward'));
    await tester.pump(const Duration(milliseconds: 80));
    final coarse = (controller.freeFlyPositionViewer - start).length;
    expect(coarse, greaterThan(0.05));
    await _tapKey(tester, 'measure-fly-reset');
    await tester.tap(_k('measure-fly-fine'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(_k('measure-fly-forward'));
    await tester.pump(const Duration(milliseconds: 80));
    final fine = (controller.freeFlyPositionViewer - start).length;
    expect(fine, greaterThan(0));
    expect(fine, lessThan(coarse * 0.5), reason: '精调 must move much less');

    // Crosshair still selects in fly mode (candidate appears after settle).
    await _tapKey(tester, 'measure-fly-reset');
    await tester.pump(const Duration(milliseconds: 180));
    expect(_text(tester, 'measure-candidate'), contains('候选'));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');

    // Back to orbit: fly camera released; crosshair selection still works.
    await _tapKey(tester, 'measure-camera-orbit');
    expect(controller.freeFlyActive, isFalse);
    expect(_k('measure-look-area'), findsNothing);
    await tester.pump(const Duration(milliseconds: 160));
    expect(_text(tester, 'measure-step'), '第 2 点 / 共 2 点');
    await _tapKey(tester, 'overlay-close');
    expect(_k('pcd-measure-window'), findsNothing);
    expect(_k('viewer-focus-toggle'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });
  testWidgets('v0.31 事后查看器：静态展示完整数据（>25k 全量）· 仅移动时降采样 · 颜色不随相机变化 · 无适配按钮', (
    tester,
  ) async {
    // 31×31×31 grid at 0.1 m spacing → 29,791 distinct 0.08 m voxels.
    final points = <List<double>>[];
    for (var i = 0; i < 29791; i++) {
      points.add(<double>[
        (i % 31) * 0.1,
        ((i ~/ 31) % 31) * 0.1,
        (i ~/ 961) * 0.1,
      ]);
    }
    final h = await _pumpViewer(tester, points);
    final c = h.controller;

    // Post-result policy is enabled for PcdViewerPage.
    expect(c.postViewMode, isTrue);
    expect(c.displayPointCount, greaterThan(kViewerStaticRenderPointLimit));
    expect(
      c.visibleChunkPointCount,
      greaterThan(kViewerStaticRenderPointLimit),
      reason: 'test cloud must expose >25k visible candidates',
    );
    expect(
      c.submittedPointCount,
      c.visibleChunkPointCount,
      reason:
          'post viewer static frame submits ALL visible display points (no 25k LOD)',
    );
    expect(c.isStaticRenderLodActive, isFalse);
    expect(c.isRenderLodActive, isFalse);
    // 适配 is removed from the post PCD viewer; measure (post-only) stays.
    expect(_k('pcd-viewer-fit'), findsNothing);
    expect(find.text('适配'), findsNothing);
    expect(_k('pcd-viewer-measure'), findsOneWidget);
    expect(_k('pcd-viewer-map-tools'), findsOneWidget);
    expect(_k('pcd-viewer-display'), findsOneWidget);
    expect(_k('pcd-viewer-fullscreen'), findsOneWidget);

    // Same frozen dynamic colour buffer while orbiting / zooming the result.
    final before = List<int>.of(c.debugDynamicColorBuffer!);
    final rotY0 = c.rotationY;
    c.camera.update(rotationY: rotY0 + 12, rotationX: c.rotationX + 6);
    await tester.pump(const Duration(milliseconds: 80));
    expect(c.rotationY, isNot(closeTo(rotY0, 1e-6)));
    expect(
      List<int>.of(c.debugDynamicColorBuffer!),
      before,
      reason:
          'post-view camera-distance colours are frozen (no recolour on orbit)',
    );

    // Interaction: fewer points (25k gesture budget) are allowed while moving…
    c.resetView();
    await tester.pump(const Duration(milliseconds: 250));
    final visibleFull = c.visibleChunkPointCount;
    expect(c.submittedPointCount, visibleFull);
    c.onScaleStart(ScaleStartDetails(focalPoint: const Offset(120, 120)));
    await tester.pump();
    c.onScaleUpdate(
      ScaleUpdateDetails(focalPoint: const Offset(120, 120), scale: 1.0),
    );
    await tester.pump();
    expect(c.isInteracting, isTrue);
    expect(c.isRenderLodActive, isTrue);
    expect(
      c.submittedPointCount,
      lessThanOrEqualTo(kViewerInteractionPointLimit),
    );
    expect(c.submittedPointCount, lessThan(c.displayPointCount));
    // Colour buffer still frozen during the gesture.
    expect(List<int>.of(c.debugDynamicColorBuffer!), before);

    // …and the complete set returns once the camera is at rest again.
    c.onScaleEnd(ScaleEndDetails());
    await tester.pump(const Duration(milliseconds: 450));
    expect(c.isInteracting, isFalse);
    expect(
      c.submittedPointCount,
      c.visibleChunkPointCount,
      reason: 'static full visible data restored after interaction',
    );
    expect(c.isStaticRenderLodActive, isFalse);
    expect(
      List<int>.of(c.debugDynamicColorBuffer!),
      before,
      reason: 'gesture restore must not recolour the post-view result',
    );
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });
}
