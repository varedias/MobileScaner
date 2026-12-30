import 'dart:io';
import 'dart:math' as math;

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/measure/measure_geometry.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/library/pcd_measure_widgets.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_pose.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../support/fake_pcd_parser.dart';

Finder _k(String key) => find.byKey(ValueKey<String>(key));
String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_k(key)).data ?? '';
String _pillText(WidgetTester tester, String key) {
  final texts = find.descendant(of: _k(key), matching: find.byType(Text));
  return texts.evaluate().isEmpty
      ? ''
      : (tester.widget<Text>(texts.first).data ?? '');
}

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
  int progressiveSmoothPointLimit = kViewerProgressiveSmoothPointLimit,
  bool progressiveFrameFeedback = true,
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
    progressiveSmoothPointLimit: progressiveSmoothPointLimit,
    progressiveFrameFeedback: progressiveFrameFeedback,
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
  // v0.57: entering measurement shows only the five-tool chooser first. Pick
  // length so the existing measurement flows start from the normal picker HUD.
  expect(_k('measure-tool-chooser'), findsOneWidget);
  expect(_k('pcd-measure-overlay'), findsNothing);
  expect(_k('measure-confirm'), findsNothing);
  // v0.32: compact HUD — big window hidden by default; radar/status/选点 FAB
  // and the top-right result/window pill are the default measurement chrome.
  await _tapKey(tester, 'measure-tool-length');
  expect(_k('measure-tool-chooser'), findsNothing);
  expect(_k('pcd-measure-overlay'), findsOneWidget);
  expect(_k('pcd-measure-window'), findsNothing);
  expect(_k('pcd-measure-panel'), findsNothing);
  expect(_k('measure-window-toggle'), findsOneWidget);
  expect(_k('measure-confirm'), findsOneWidget);
  expect(_k('measure-step'), findsOneWidget);
  expect(_k('measure-candidate'), findsOneWidget);
  expect(find.text('测量'), findsWidgets);
}

/// v0.57: reopen the all-tools chooser from the far-left rail and choose a
/// tool. The chooser is the only place where all five tool keys exist.
Future<void> _switchMeasureTool(WidgetTester tester, String toolName) async {
  await _tapKey(tester, 'measure-tool-switch');
  expect(_k('measure-tool-chooser'), findsOneWidget);
  expect(_k('measure-tool-length'), findsOneWidget);
  expect(_k('measure-tool-angle'), findsOneWidget);
  expect(_k('measure-tool-area'), findsOneWidget);
  expect(_k('measure-tool-volume'), findsOneWidget);
  expect(_k('measure-tool-section'), findsOneWidget);
  await _tapKey(tester, 'measure-tool-$toolName');
  expect(_k('measure-tool-chooser'), findsNothing);
  await tester.pump(const Duration(milliseconds: 160));
}

/// Opens the small floating measurement window from the top-right pill.
Future<void> _openMeasureWindow(WidgetTester tester) async {
  if (_k('pcd-measure-window').evaluate().isNotEmpty) return;
  expect(_k('measure-window-toggle'), findsOneWidget);
  await _tapKey(tester, 'measure-window-toggle');
  await tester.pump(const Duration(milliseconds: 120));
  expect(_k('pcd-measure-window'), findsOneWidget);
  expect(_k('pcd-measure-panel'), findsOneWidget);
  expect(_k('measure-window-toggle'), findsNothing);
  expect(_k('measure-window-close'), findsOneWidget);
}

/// Collapses the floating measurement window back to the top-right pill.
Future<void> _closeMeasureWindow(WidgetTester tester) async {
  if (_k('pcd-measure-window').evaluate().isEmpty) return;
  await _tapKey(tester, 'measure-window-close');
  await tester.pump(const Duration(milliseconds: 120));
  expect(_k('pcd-measure-window'), findsNothing);
  expect(_k('measure-window-toggle'), findsOneWidget);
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
  final candidateLabel = _text(tester, 'measure-candidate');
  expect(
    candidateLabel,
    anyOf(contains('候选'), contains('表面'), contains('特征')),
    reason: 'crosshair should have a candidate at the centred point',
  );
}

/// Draws a closed free-selection loop on the canvas around the crosshair
/// (canvas-centre rectangle by default, or around [localCenter] in viewer-local
/// pixels). Measurement HUD hides itself while drawing.
Future<void> _drawMeasureSelection(
  WidgetTester tester, {
  Offset? localCenter,
  double halfW = 42,
  double halfH = 34,
}) async {
  final canvas = tester.getRect(find.byType(PointCloudViewer));
  final c = localCenter == null ? canvas.center : canvas.topLeft + localCenter;
  // Start with a long vertical edge: Flutter's scale gesture only starts after
  // touch slop, so a thin horizontal first edge would lose the first corners.
  final corners = <Offset>[
    c + Offset(-halfW, -halfH),
    c + Offset(-halfW, halfH),
    c + Offset(halfW, halfH),
    c + Offset(halfW, -halfH),
    c + Offset(-halfW, -halfH),
  ];
  final g = await tester.startGesture(corners.first);
  for (var i = 1; i < corners.length; i++) {
    await g.moveTo(corners[i]);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets(
    'v0.32 测量：紧凑 HUD + 小悬浮窗（默认隐藏）→ 两点 5.000m → 2.236m → 删除/清空/撤销 → 退出恢复工具与 Focus',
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
      // After the v0.57 chooser picks length: clean canvas — big window hidden;
      // tool-specific snap sits on the left rail; no camera chips in the HUD.
      expect(_k('measure-tool-length'), findsNothing);
      expect(_k('measure-camera-orbit'), findsNothing);
      expect(_k('measure-snap'), findsOneWidget);
      expect(_k('measure-undo'), findsNothing);
      expect(find.text('选点'), findsOneWidget);
      expect(_k('measure-confirm'), findsOneWidget);
      expect(_k('measure-window-toggle'), findsOneWidget);
      // Focus bar / normal tools are hidden while measuring.
      expect(_k('viewer-focus-toggle'), findsNothing);
      expect(_k('pcd-viewer-fit'), findsNothing);
      expect(_k('pcd-viewer-measure'), findsNothing);
      // Initial cloud has A at the origin (screen centre) → candidate exists.
      expect(_k('measure-step'), findsOneWidget);
      expect(_text(tester, 'measure-step'), '第 1 点');
      expect(_text(tester, 'measure-candidate'), contains('候选'));

      // --- Open the small floating window on demand -------------------------
      await _openMeasureWindow(tester);
      // v0.57: the window is secondary controls only. All five tools live in
      // the chooser, never duplicated inside this window.
      expect(_k('measure-tool-length'), findsNothing);
      expect(_k('measure-tool-angle'), findsNothing);
      expect(_k('measure-tool-area'), findsNothing);
      expect(_k('measure-tool-volume'), findsNothing);
      expect(_k('measure-tool-section'), findsNothing);
      expect(_k('measure-tool-switch'), findsOneWidget);
      expect(_k('measure-camera-orbit'), findsOneWidget);
      expect(_k('measure-camera-fly'), findsOneWidget);
      expect(_k('measure-snap'), findsOneWidget);
      expect(_k('measure-undo'), findsOneWidget);
      expect(_k('measure-clear'), findsOneWidget);
      expect(_k('measure-exit'), findsOneWidget);
      // Close/reopen works; hidden by default again.
      await _closeMeasureWindow(tester);
      expect(_k('measure-tool-length'), findsNothing);
      expect(_k('measure-window-toggle'), findsOneWidget);
      await _openMeasureWindow(tester);

      // --- First measurement: A(0,0,0) → B(3,4,0) = 5.000 m ---------------
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '第 2 点');
      expect(_k('measure-record-1'), findsNothing);
      await _pivotTo(tester, controller, b);
      await _tapKey(tester, 'measure-confirm');
      expect(_k('measure-record-1'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '长度 1');
      expect(_text(tester, 'measure-result-value'), '5.000 m');
      expect(_text(tester, 'measure-result-detail'), contains('水平 5.000 m'));
      expect(_text(tester, 'measure-result-detail'), contains('高差 +0.000 m'));
      expect(_text(tester, 'measure-step'), '第 1 点');
      expect(_k('pcd-measure-overlay'), findsOneWidget);

      // --- Second measurement: C(1,0,2) → A(0,0,0) = sqrt(5) ≈ 2.236 m -----
      await _pivotTo(tester, controller, c);
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '第 2 点');
      await _pivotTo(tester, controller, a);
      await _tapKey(tester, 'measure-confirm');
      expect(_k('measure-record-2'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '长度 2');
      expect(_text(tester, 'measure-result-value'), '2.236 m');
      expect(
        _text(tester, 'measure-result-detail'),
        '水平 1.000 m · 高差 -2.000 m · 坡度 -200.0%',
      );

      // --- Snap radius cycles 16 → 26 → 8 → 16 px (compact label) ---------
      expect(find.text('吸附 16px'), findsOneWidget);
      await _tapKey(tester, 'measure-snap');
      expect(find.text('吸附 26px'), findsOneWidget);
      await _tapKey(tester, 'measure-snap');
      expect(find.text('吸附 8px'), findsOneWidget);
      await _tapKey(tester, 'measure-snap');
      expect(find.text('吸附 16px'), findsOneWidget);

      // --- Delete one record / clear all -----------------------------------
      await _tapKey(tester, 'measure-record-delete-2');
      expect(_k('measure-record-2'), findsNothing);
      expect(_text(tester, 'measure-result-value'), '5.000 m');
      await _tapKey(tester, 'measure-clear');
      expect(_k('measure-record-1'), findsNothing);
      expect(_k('measure-result-value'), findsNothing);
      expect(_k('measure-result-name'), findsNothing);
      expect(_k('measure-empty'), findsOneWidget);
      expect(_text(tester, 'measure-step'), '第 1 点');

      // --- Undo in-progress point -----------------------------------------
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '第 2 点');
      await _tapKey(tester, 'measure-undo');
      expect(_text(tester, 'measure-step'), '第 1 点');
      await _tapKey(tester, 'measure-undo'); // safe no-op when nothing to undo

      // --- Exit from the floating window restores normal viewer chrome -----
      await _tapKey(tester, 'measure-exit');
      await tester.pump(const Duration(milliseconds: 120));
      expect(_k('pcd-measure-window'), findsNothing);
      expect(_k('pcd-measure-overlay'), findsNothing);
      expect(_k('measure-confirm'), findsNothing);
      expect(_k('measure-window-toggle'), findsNothing);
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
    expect(_text(tester, 'measure-candidate'), contains('未对准'));
    expect(_k('measure-confirm'), findsOneWidget);

    await _tapKey(tester, 'measure-confirm');
    expect(_k('measure-hint'), findsOneWidget);
    expect(_text(tester, 'measure-hint'), '无候选点');
    expect(_k('measure-record-1'), findsNothing);
    expect(_text(tester, 'measure-step'), '第 1 点');
    // Floating window stays hidden; no record/result is created.
    expect(_k('pcd-measure-window'), findsNothing);
    expect(_k('measure-result-value'), findsNothing);

    // Move the crosshair onto a real point → magnet finds it.
    await _pivotTo(tester, controller, vm.Vector3(6, 6, 0));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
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
    expect(_text(tester, 'measure-step'), '第 2 点');
    await _pivotTo(tester, controller, b);
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-value'), expected);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.32 紧凑测量 HUD / 小悬浮窗 800×360 + 1.3× 字体：默认隐藏、按需打开、不溢出', (
    tester,
  ) async {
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
    expect(_k('measure-window-toggle'), findsOneWidget);
    expect(_k('pcd-measure-window'), findsNothing);

    // Float window on demand: compact card, not a full-height side panel.
    await _openMeasureWindow(tester);
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.takeException(), isNull);
    expect(_k('pcd-measure-window'), findsOneWidget);
    expect(_k('measure-camera-fly'), findsOneWidget);
    final winRect = tester.getRect(_k('pcd-measure-window'));
    expect(winRect.width, lessThanOrEqualTo(280));
    expect(winRect.height, lessThan(260));

    // 漫游: switching camera closes the window, D-pad + speed + reset appear.
    await _tapKey(tester, 'measure-camera-fly');
    expect(h.controller.freeFlyActive, isTrue);
    await tester.pump(const Duration(milliseconds: 160));
    expect(_k('pcd-measure-window'), findsNothing);
    expect(_k('measure-window-toggle'), findsOneWidget);
    expect(_k('measure-look-area'), findsOneWidget);
    expect(_k('measure-fly-forward'), findsOneWidget);
    expect(_k('measure-fly-speed'), findsOneWidget);
    expect(_k('measure-fly-reset'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Back to orbit: reopen window to switch; it auto-closes; exit from window.
    await _openMeasureWindow(tester);
    await _tapKey(tester, 'measure-camera-orbit');
    expect(h.controller.freeFlyActive, isFalse);
    expect(_k('pcd-measure-window'), findsNothing);
    expect(tester.takeException(), isNull);
    await _openMeasureWindow(tester);
    await _tapKey(tester, 'measure-exit');
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.32 漫游飞行：速度档位可调（2×默认→4×→8×→1×）/连续移动/拖动转向/精调/复位/环绕与退出', (
    tester,
  ) async {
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

    // Window opens on demand; choosing 漫游 auto-closes the window so the
    // canvas keeps only radar/status/选点 + D-pad/speed/reset.
    await _openMeasureWindow(tester);
    await _tapKey(tester, 'measure-camera-fly');
    expect(controller.freeFlyActive, isTrue);
    expect(_k('pcd-measure-window'), findsNothing);
    expect(_k('measure-window-toggle'), findsOneWidget);
    expect(_k('measure-look-area'), findsOneWidget);
    expect(_k('measure-fly-forward'), findsOneWidget);
    expect(_k('measure-fly-back'), findsOneWidget);
    expect(_k('measure-fly-left'), findsOneWidget);
    expect(_k('measure-fly-right'), findsOneWidget);
    expect(_k('measure-fly-up'), findsOneWidget);
    expect(_k('measure-fly-down'), findsOneWidget);
    expect(_k('measure-fly-fine'), findsOneWidget);
    expect(_k('measure-fly-speed'), findsOneWidget);
    expect(_k('measure-fly-reset'), findsOneWidget);
    expect(_text(tester, 'measure-fly-speed-value'), '1×');
    // v0.34 视野可调（仅漫游显示）：默认 65°，±5° 步进；切回环绕后恢复。
    expect(_k('measure-fov-dec'), findsOneWidget);
    expect(_k('measure-fov-inc'), findsOneWidget);
    expect(_text(tester, 'measure-fov-value'), '视野 65°');
    expect(controller.firstPersonFovDegrees, closeTo(65.0, 1e-9));
    await _tapKey(tester, 'measure-fov-inc');
    expect(_text(tester, 'measure-fov-value'), '视野 70°');
    expect(controller.firstPersonFovDegrees, closeTo(70.0, 1e-9));
    await _tapKey(tester, 'measure-fov-inc');
    expect(_text(tester, 'measure-fov-value'), '视野 75°');
    expect(controller.firstPersonFovDegrees, closeTo(75.0, 1e-9));
    await _tapKey(tester, 'measure-fov-dec');
    expect(_text(tester, 'measure-fov-value'), '视野 70°');
    await _tapKey(tester, 'measure-fov-dec');
    expect(_text(tester, 'measure-fov-value'), '视野 65°');
    expect(controller.firstPersonFovDegrees, closeTo(65.0, 1e-9));
    await tester.pump(const Duration(milliseconds: 160));

    final start = vm.Vector3.copy(controller.freeFlyPositionViewer);
    final startYaw = controller.freeFlyYawDegrees;

    // v0.35 default 1× (0.09 m single tap; was 0.22 m at 2×): slower/gentler.
    await tester.tap(_k('measure-fly-forward'));
    await tester.pump(const Duration(milliseconds: 80));
    final coarse1x = (controller.freeFlyPositionViewer - start).length;
    expect(coarse1x, greaterThan(0.06));
    expect(coarse1x, lessThan(0.15), reason: 'default step halved vs old 2×');
    // 1× → 2×: single step doubles; presets are 0.5×/1×/2×/4×.
    await _tapKey(tester, 'measure-fly-speed');
    expect(_text(tester, 'measure-fly-speed-value'), '2×');
    await _tapKey(tester, 'measure-fly-reset');
    await tester.tap(_k('measure-fly-forward'));
    await tester.pump(const Duration(milliseconds: 80));
    final coarse2x = (controller.freeFlyPositionViewer - start).length;
    expect(
      coarse2x,
      greaterThan(coarse1x * 1.7),
      reason: 'speed 2× must move ~2× the default 1× step',
    );
    // Cycle 2× → 4× → 0.5× → 1× (wraps; slower and faster available).
    await _tapKey(tester, 'measure-fly-speed');
    expect(_text(tester, 'measure-fly-speed-value'), '4×');
    await _tapKey(tester, 'measure-fly-speed');
    expect(_text(tester, 'measure-fly-speed-value'), '0.5×');
    await _tapKey(tester, 'measure-fly-speed');
    expect(_text(tester, 'measure-fly-speed-value'), '1×');
    await _tapKey(tester, 'measure-fly-reset');

    // Hold 前进: tapDown starts moving + timer repeats; release stops.
    final fwd = _k('measure-fly-forward');
    final g = await tester.startGesture(tester.getCenter(fwd));
    await tester.pump(const Duration(milliseconds: 420));
    await g.up();
    await tester.pump(const Duration(milliseconds: 120));
    final moved = controller.freeFlyPositionViewer - start;
    expect(
      moved.length,
      greaterThan(0.5),
      reason: 'holding 前进 at default 1× should move the fly camera',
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

    // v0.59: no ±85° pitch stop. Rotate 200° past the entry pose (through
    // straight up/down and into an inverted frame), then rotate back.
    await _tapKey(tester, 'measure-fly-reset');
    await tester.pump(const Duration(milliseconds: 120));
    final entryPose = controller.freeFlyPose!;
    const beyondPole = 200.0 * math.pi / 180.0;
    controller.freeFlyLookBy(0, 200);
    await tester.pump(const Duration(milliseconds: 80));
    final expectedForwardY =
        entryPose.forward.y * math.cos(beyondPole) +
        entryPose.up.y * math.sin(beyondPole);
    final expectedUpY =
        entryPose.up.y * math.cos(beyondPole) -
        entryPose.forward.y * math.sin(beyondPole);
    expect(
      controller.cameraForwardViewer.y,
      closeTo(expectedForwardY, 1e-5),
      reason: 'pitch must pass 180° without clamping at ±85°',
    );
    expect(
      controller.freeFlyPose!.up.y,
      closeTo(expectedUpY, 1e-5),
      reason: 'up rotates with forward, so an inverted look stays coherent',
    );
    controller.freeFlyLookBy(0, -200);
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      (controller.cameraForwardViewer - entryPose.forward).length,
      lessThan(1e-5),
      reason: 'reverse pitch returns to the entry direction',
    );
    expect(
      (controller.freeFlyPose!.up - entryPose.up).length,
      lessThan(1e-5),
      reason: 'entry roll/up is restored after the full 400° round trip',
    );

    // Reset returns to the entry pose (position + yaw).
    await _tapKey(tester, 'measure-fly-reset');
    await tester.pump(const Duration(milliseconds: 160));
    expect((controller.freeFlyPositionViewer - start).length, lessThan(1e-6));
    expect(controller.freeFlyYawDegrees, closeTo(startYaw, 1e-6));

    // 精调: much smaller single-tap step than the default coarse tap.
    await tester.tap(_k('measure-fly-fine'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(_k('measure-fly-forward'));
    await tester.pump(const Duration(milliseconds: 80));
    final fine = (controller.freeFlyPositionViewer - start).length;
    expect(fine, greaterThan(0));
    expect(fine, lessThan(coarse1x * 0.5), reason: '精调 must move much less');

    // Crosshair still selects in fly mode (candidate appears after settle).
    await _tapKey(tester, 'measure-fly-reset');
    await tester.pump(const Duration(milliseconds: 180));
    expect(_text(tester, 'measure-candidate'), contains('候选'));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');

    // Back to orbit: reopen the small window; switching auto-closes it.
    await _openMeasureWindow(tester);
    await _tapKey(tester, 'measure-camera-orbit');
    expect(controller.freeFlyActive, isFalse);
    expect(_k('pcd-measure-window'), findsNothing);
    expect(_k('measure-look-area'), findsNothing);
    // 视野控件只在漫游出现；切回环绕 FOV 恢复进入前值（65°）。
    expect(_k('measure-fov-value'), findsNothing);
    expect(controller.firstPersonFovDegrees, closeTo(65.0, 1e-9));
    await tester.pump(const Duration(milliseconds: 160));
    expect(_text(tester, 'measure-step'), '第 2 点');
    // Exit measurement from the compact window.
    await _openMeasureWindow(tester);
    await _tapKey(tester, 'measure-exit');
    expect(_k('pcd-measure-window'), findsNothing);
    expect(_k('pcd-measure-overlay'), findsNothing);
    expect(_k('measure-confirm'), findsNothing);
    expect(_k('viewer-focus-toggle'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets(
    'v0.35 测量选区（继续选=在第一次选区内进一步筛选）：保留第一次选区上继续画 → 交集缩小 → 清空/取消/退出；空交集不清旧选区',
    (tester) async {
      final b = vm.Vector3(0.6, 0, 0);
      final c = vm.Vector3(5, 0, 0);
      final d = vm.Vector3(0, 0, 5);
      final h = await _pumpViewer(tester, <List<double>>[
        <double>[0, 0, 0],
        <double>[b.x, b.y, b.z],
        <double>[c.x, c.y, c.z],
        <double>[d.x, d.y, d.z],
      ]);
      final controller = h.controller;
      await _openMeasure(tester);
      await tester.pump(const Duration(milliseconds: 160));
      final aLocal = controller.projectSourceToScreen(vm.Vector3(0, 0, 0));
      final bLocal = controller.projectSourceToScreen(b);
      final cLocal = controller.projectSourceToScreen(c);
      final dLocal = controller.projectSourceToScreen(d);
      expect(aLocal, isNotNull);
      expect(bLocal, isNotNull);
      expect(cLocal, isNotNull);
      expect(dLocal, isNotNull);
      expect(controller.hasSelection, isFalse);
      expect(_k('measure-region'), findsOneWidget);
      expect(_pillText(tester, 'measure-region'), '选区');
      expect(_k('measure-region-clear'), findsNothing);
      expect(_k('measure-region'), findsOneWidget);

      // —— 第一次选区：包住 A、B 的矩形（C/D 在圈外）————————————
      final mid = Offset(
        (aLocal!.dx + bLocal!.dx) / 2,
        (aLocal.dy + bLocal.dy) / 2,
      );
      final halfW1 = ((bLocal.dx - aLocal.dx).abs() / 2) + 12;
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.selectionModeEnabled, isTrue);
      expect(_k('measure-selection-cancel'), findsOneWidget);
      expect(_k('pcd-measure-overlay'), findsNothing);
      expect(_k('measure-confirm'), findsNothing);
      expect(_k('measure-window-toggle'), findsNothing);
      expect(_k('measure-region'), findsNothing);
      await _drawMeasureSelection(
        tester,
        localCenter: mid,
        halfW: halfW1,
        halfH: 28,
      );
      await _pumpUntil(
        tester,
        () => controller.hasSelection && !controller.selectionModeEnabled,
        reason: 'first selection should complete after closing the loop',
      );
      await tester.pump(const Duration(milliseconds: 140));
      final count1 = controller.selectedCount;
      expect(count1, 2, reason: 'A and B are inside the first region');
      expect(_k('pcd-measure-overlay'), findsOneWidget);
      expect(_k('measure-confirm'), findsOneWidget);
      expect(_pillText(tester, 'measure-region'), '继续选');
      expect(_k('measure-region-clear'), findsOneWidget);
      expect(_text(tester, 'measure-hint'), '已选 $count1 点');
      expect(find.byType(SnackBar), findsNothing);
      // C/D 被过滤；A/B 可选。
      expect(
        controller.pickCandidatesAt(cLocal!, radius: 12, maxCandidates: 12),
        isEmpty,
      );
      expect(
        controller.pickCandidatesAt(bLocal, radius: 12, maxCandidates: 12),
        isNotEmpty,
      );

      // —— 继续选：保留第一次选区可见（不是全量重置），在中心画窄条 ——
      // 窄条只包住 A、排除 B；完成后显示 A（第一次选区的进一步缩小）。
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.selectionModeEnabled, isTrue);
      expect(controller.isSelectingRegion, isFalse);
      expect(controller.hasSelection, isTrue);
      expect(
        controller.selectedCount,
        count1,
        reason: 'old selection kept while refining',
      );
      expect(_k('measure-confirm'), findsNothing);
      expect(_k('measure-region-clear'), findsNothing);
      final halfW2 = ((bLocal.dx - aLocal.dx).abs() * 0.28).clamp(4.5, 20.0);
      debugPrint(
        'DBG A=$aLocal B=$bLocal dx=${(bLocal.dx - aLocal.dx).abs()} halfW2=$halfW2 count1=$count1',
      );
      await _drawMeasureSelection(
        tester,
        localCenter: aLocal,
        halfW: halfW2,
        halfH: 24,
      );
      await _pumpUntil(
        tester,
        () => !controller.selectionModeEnabled && !controller.isSelectingRegion,
        reason: 'refine selection should complete after closing the loop',
      );
      await tester.pump(const Duration(milliseconds: 140));
      final count2 = controller.selectedCount;
      expect(
        count2,
        lessThan(count1),
        reason: '继续选 must narrow the first selection (intersection), not union',
      );
      expect(count2, 1, reason: 'only A remains after the narrow loop');
      expect(_pillText(tester, 'measure-region'), '继续选');
      expect(_k('measure-region-clear'), findsOneWidget);
      expect(_text(tester, 'measure-hint'), '已选 $count2 点');
      // B 已被排除；A 仍可选（候选在中心）。
      expect(
        controller.pickCandidatesAt(bLocal, radius: 12, maxCandidates: 12),
        isEmpty,
        reason: 'B must be removed by refining',
      );
      expect(
        controller.pickCandidatesAt(aLocal, radius: 12, maxCandidates: 12),
        isNotEmpty,
        reason: 'A remains selected after refining',
      );
      expect(_text(tester, 'measure-candidate'), contains('候选'));

      // —— 继续选但圈中已有选区之外的点（C）→ 空交集：保留原选区并短提示 ——
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.selectionModeEnabled, isTrue);
      await _drawMeasureSelection(
        tester,
        localCenter: cLocal,
        halfW: 14,
        halfH: 20,
      );
      await _pumpUntil(
        tester,
        () => !controller.selectionModeEnabled && !controller.isSelectingRegion,
        reason: 'empty refine should finish and keep old selection',
      );
      await tester.pump(const Duration(milliseconds: 140));
      expect(controller.hasSelection, isTrue);
      expect(
        controller.selectedCount,
        count2,
        reason: 'empty intersection keeps previous selection',
      );
      expect(_text(tester, 'measure-hint'), '未选中新点');
      expect(_pillText(tester, 'measure-region'), '继续选');

      // —— 清除：全部选区移除、恢复全量；B/C 重新可选 ————————————
      await _tapKey(tester, 'measure-region-clear');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.hasSelection, isFalse);
      expect(controller.selectedCount, 0);
      expect(_pillText(tester, 'measure-region'), '选区');
      expect(_k('measure-region-clear'), findsNothing);
      expect(
        controller.pickCandidatesAt(bLocal, radius: 12, maxCandidates: 12),
        isNotEmpty,
      );

      // —— 绘制中取消：不产生选区、不破坏已有状态；HUD 恢复 ———————
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.selectionModeEnabled, isTrue);
      await _tapKey(tester, 'measure-selection-cancel');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.selectionModeEnabled, isFalse);
      expect(controller.hasSelection, isFalse);
      expect(_k('measure-confirm'), findsOneWidget);
      expect(_k('measure-selection-cancel'), findsNothing);

      // 已有选区时取消「继续选」：原选区保持（A 仍在，B 仍被排除）。
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 100));
      await _drawMeasureSelection(
        tester,
        localCenter: mid,
        halfW: halfW1,
        halfH: 28,
      );
      await _pumpUntil(tester, () => controller.hasSelection);
      await tester.pump(const Duration(milliseconds: 120));
      final keptCount = controller.selectedCount;
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.selectionModeEnabled, isTrue);
      await _tapKey(tester, 'measure-selection-cancel');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.selectionModeEnabled, isFalse);
      expect(
        controller.hasSelection,
        isTrue,
        reason: 'cancel refine keeps previous selection',
      );
      expect(controller.selectedCount, keptCount);
      expect(_pillText(tester, 'measure-region'), '继续选');
      expect(_k('measure-region-clear'), findsOneWidget);

      // —— 退出测量：选区清除、工具/Focus 恢复 ——————————————
      await _openMeasureWindow(tester);
      await _tapKey(tester, 'measure-exit');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.hasSelection, isFalse);
      expect(controller.selectionModeEnabled, isFalse);
      expect(_k('pcd-measure-overlay'), findsNothing);
      expect(_k('measure-confirm'), findsNothing);
      expect(_k('measure-region'), findsNothing);
      expect(_k('viewer-focus-toggle'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _flushSnackBars(tester);
    },
  );

  testWidgets(
    'v0.36 G1 角度 + 面积：3 点角度 45°（补角 135°）；4 点矩形 3D/水平 12.000 m²、周长 14.000m；完成按钮闭合',
    (tester) async {
      final h = await _pumpViewer(tester, <List<double>>[
        <double>[0, 0, 0],
        <double>[1, 0, 0],
        <double>[0, 1, 0],
        <double>[4, 0, 0],
        <double>[4, 3, 0],
        <double>[0, 3, 0],
      ]);
      final controller = h.controller;
      await _openMeasure(tester);
      await tester.pump(const Duration(milliseconds: 160));
      await _openMeasureWindow(tester);

      // —— 角度：A(0,0,0) - B(1,0,0) - C(0,1,0) → 顶点 B 的夹角 45° ——
      await _switchMeasureTool(tester, 'angle');
      expect(_text(tester, 'measure-empty'), contains('未选点'));
      await _closeMeasureWindow(tester);
      await _pivotTo(tester, controller, vm.Vector3(0, 0, 0));
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '角度 2/3');
      await _pivotTo(tester, controller, vm.Vector3(1, 0, 0));
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '角度 3/3');
      await _pivotTo(tester, controller, vm.Vector3(0, 1, 0));
      await _tapKey(tester, 'measure-confirm');
      // 完整自动完成；记录/结果在窗口内。
      await _openMeasureWindow(tester);
      expect(_k('measure-record-1'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '角度 1');
      expect(_text(tester, 'measure-result-value'), '45.0°');
      expect(_text(tester, 'measure-result-detail'), contains('补角 135.0°'));
      expect(
        _text(tester, 'measure-step'),
        '角度 1/3',
        reason: 'draft cleared after completion',
      );

      // —— 面积：4×3 矩形 A(0,0,0) B(4,0,0) C(4,3,0) D(0,3,0) ——
      await _switchMeasureTool(tester, 'area');
      await _closeMeasureWindow(tester);
      await _pivotTo(tester, controller, vm.Vector3(0, 0, 0));
      await _tapKey(tester, 'measure-confirm');
      await _pivotTo(tester, controller, vm.Vector3(4, 0, 0));
      await _tapKey(tester, 'measure-confirm');
      await _pivotTo(tester, controller, vm.Vector3(4, 3, 0));
      await _tapKey(tester, 'measure-confirm');
      expect(
        _k('measure-finish'),
        findsOneWidget,
        reason: '≥3 points enables 完成',
      );
      expect(_k('measure-record-2'), findsNothing);
      await _pivotTo(tester, controller, vm.Vector3(0, 3, 0));
      await _tapKey(tester, 'measure-confirm');
      await _tapKey(tester, 'measure-finish');
      expect(
        _k('measure-finish'),
        findsNothing,
        reason: 'draft cleared after 完成',
      );
      await _openMeasureWindow(tester);
      expect(_k('measure-record-1'), findsOneWidget);
      expect(_k('measure-record-2'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '面积 1');
      expect(_text(tester, 'measure-result-value'), '12.000 m²');
      final detail = _text(tester, 'measure-result-detail');
      expect(detail, contains('3D 12.000 m²'));
      expect(detail, contains('水平 12.000 m²'));
      expect(detail, contains('周长 14.000 m'));
      expect(_k('pcd-measure-overlay'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _flushSnackBars(tester);
    },
  );

  testWidgets(
    'v0.36 G1 体积：OBB≈1m³ + 高度场≈1m³（8cm/90%/覆盖）→ 选区作为范围 → 截面 X 中段≈0.5m²；内存记录',
    (tester) async {
      // 2m × 1m × 0.5m box: bottom grid (z=0, 0.1m) + top grid (z=0.5, 0.05m).
      final pts = <List<double>>[];
      for (var iy = 0; iy <= 10; iy++) {
        for (var ix = 0; ix <= 20; ix++) {
          pts.add(<double>[ix * 0.1, iy * 0.1, 0]);
        }
      }
      for (var iy = 0; iy <= 20; iy++) {
        for (var ix = 0; ix <= 40; ix++) {
          pts.add(<double>[ix * 0.05, iy * 0.05, 0.5]);
        }
      }
      final h = await _pumpViewer(tester, pts);
      final controller = h.controller;
      await _openMeasure(tester);
      await tester.pump(const Duration(milliseconds: 160));
      await _openMeasureWindow(tester);

      double parseValue(String s) =>
          double.parse(RegExp(r'-?[0-9]+\.[0-9]+').firstMatch(s)!.group(0)!);

      // —— OBB（默认方法）————
      await _switchMeasureTool(tester, 'volume');
      expect(_k('measure-volume-obb'), findsOneWidget);
      expect(_k('measure-volume-heightfield'), findsOneWidget);
      expect(_text(tester, 'measure-volume-range'), startsWith('范围 全部'));
      expect(_text(tester, 'measure-step'), 'OBB');
      await _tapKey(tester, 'measure-calc-fab');
      expect(_k('measure-record-1'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '体积 1');
      expect(
        parseValue(_text(tester, 'measure-result-value')),
        closeTo(1.0, 0.06),
      );
      expect(_text(tester, 'measure-result-value'), endsWith('m³'));
      expect(_text(tester, 'measure-result-detail'), contains('OBB'));
      expect(_text(tester, 'measure-result-detail'), contains('2.000'));
      expect(_text(tester, 'measure-result-detail'), contains('1.000'));
      expect(_text(tester, 'measure-result-detail'), contains('0.500'));

      // —— 高度场：8cm / 90% / 自动基准 → ≈1 m³，覆盖 100% ——————
      await _tapKey(tester, 'measure-volume-heightfield');
      expect(_text(tester, 'measure-step'), '高度场');
      expect(_k('measure-height-base-horizontal'), findsOneWidget);
      expect(_k('measure-height-base-3pt'), findsOneWidget);
      expect(_k('measure-height-grid-8'), findsOneWidget);
      expect(_k('measure-height-top-90'), findsOneWidget);
      expect(_text(tester, 'measure-height-base-value'), '自动');
      await _tapKey(tester, 'measure-calc-fab');
      expect(_k('measure-record-2'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '体积 2');
      expect(
        parseValue(_text(tester, 'measure-result-value')),
        closeTo(1.0, 0.08),
      );
      final hfDetail = _text(tester, 'measure-result-detail');
      expect(hfDetail, contains('高度场'));
      expect(hfDetail, contains('覆盖'));
      expect(hfDetail, contains('8 cm'));
      expect(hfDetail, contains('90%'));

      // —— 高度场三点基准：选 3 个地面点 (0,0,0)/(2,0,0)/(0,1,0) → 同一 1m³ ——
      await _tapKey(tester, 'measure-height-base-3pt');
      // The picker rail (lock/precision/switch/snap) and the volume setup
      // cards must not overlap when the three-point base turns on picking.
      final railRight = <double>[
        tester.getRect(_k('measure-lock')).right,
        tester.getRect(_k('measure-fit-precision')).right,
        tester.getRect(_k('measure-tool-switch')).right,
        tester.getRect(_k('measure-snap')).right,
      ].reduce(math.max);
      final setupLeft = tester
          .getRect(find.byType(PcdMeasureVolumeSetupHud))
          .left;
      final gridLeft = tester
          .getRect(find.byType(PcdMeasureVolumeGridHud))
          .left;
      expect(
        setupLeft,
        greaterThan(railRight),
        reason: 'volume setup card must sit beside, not under, the picker rail',
      );
      expect(gridLeft, greaterThan(railRight));
      expect(_text(tester, 'measure-step'), '基准 1/3');
      await _pivotTo(tester, controller, vm.Vector3(0, 0, 0));
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '基准 2/3');
      await _pivotTo(tester, controller, vm.Vector3(2, 0, 0));
      await _tapKey(tester, 'measure-confirm');
      expect(_text(tester, 'measure-step'), '基准 3/3');
      await _pivotTo(tester, controller, vm.Vector3(0, 1, 0));
      await _tapKey(tester, 'measure-confirm');
      // 三个基准点齐 → 选点 FAB 换成计算 FAB。
      expect(_k('measure-confirm'), findsNothing);
      expect(_k('measure-calc-fab'), findsOneWidget);
      expect(_text(tester, 'measure-step'), '基准 3/3');
      await _tapKey(tester, 'measure-calc-fab');
      expect(_k('measure-record-3'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '体积 3');
      expect(
        parseValue(_text(tester, 'measure-result-value')),
        closeTo(1.0, 0.08),
      );
      final tptDetail = _text(tester, 'measure-result-detail');
      expect(tptDetail, contains('高度场'));
      expect(tptDetail, contains('基准 三点'));
      expect(tptDetail, contains('覆盖'));
      // 切回水平基准继续（避免影响后续选区范围测试的状态）。
      await _tapKey(tester, 'measure-height-base-horizontal');

      // —— 选区作为范围：关闭窗口 → 选区 → 重开窗口 → 范围=选区 → 计算 ——
      await _closeMeasureWindow(tester);
      await _tapKey(tester, 'measure-region');
      await tester.pump(const Duration(milliseconds: 120));
      await _drawMeasureSelection(tester, halfW: 120, halfH: 90);
      await _pumpUntil(
        tester,
        () => controller.hasSelection && !controller.selectionModeEnabled,
      );
      await tester.pump(const Duration(milliseconds: 140));
      expect(controller.selectedCount, greaterThan(0));
      await _openMeasureWindow(tester);
      final rangeText = _text(tester, 'measure-volume-range');
      expect(rangeText, contains('选区 ${controller.selectedCount} 点'));
      await _tapKey(tester, 'measure-volume-obb');
      await _tapKey(tester, 'measure-calc-fab');
      expect(_k('measure-record-4'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '体积 4');
      expect(_text(tester, 'measure-result-detail'), contains('OBB'));
      // 清除选区（窗口打开时选区组隐藏 → 关窗清除）。
      await _closeMeasureWindow(tester);
      await _tapKey(tester, 'measure-region-clear');
      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.hasSelection, isFalse);

      // —— 截面：X 中段（X=1.00m），厚 10cm → 约 0.5 m²（宽1 × 高0.5）——
      await _openMeasureWindow(tester);
      await _switchMeasureTool(tester, 'section');
      await tester.pump(const Duration(milliseconds: 120));
      expect(_text(tester, 'measure-step'), '截面 X');
      expect(_text(tester, 'measure-section-position'), contains('X 1.00 m'));
      expect(_k('measure-section-count'), findsOneWidget);
      expect(_text(tester, 'measure-section-count'), isNot('0 点'));
      await _tapKey(tester, 'measure-section-thickness-10');
      await _tapKey(tester, 'measure-calc-fab');
      expect(_k('measure-record-5'), findsOneWidget);
      expect(_text(tester, 'measure-result-name'), '截面 1');
      expect(
        parseValue(_text(tester, 'measure-result-value')),
        closeTo(0.5, 0.06),
      );
      final secDetail = _text(tester, 'measure-result-detail');
      expect(secDetail, contains('X 1.00'));
      expect(secDetail, contains('宽 1.00'));
      expect(secDetail, contains('高 0.50'));

      // v0.56: the section plane is a movable frame, not a fixed mid-slice.
      await _tapKey(tester, 'measure-section-move');
      expect(_k('measure-section-move-area'), findsOneWidget);
      expect(_text(tester, 'measure-hint'), contains('拖动画面移动截面'));
      final s0 = controller.projectSourceToScreen(vm.Vector3(0.9, 0.5, 0.25));
      final s1 = controller.projectSourceToScreen(vm.Vector3(1.1, 0.5, 0.25));
      expect(s0, isNotNull);
      expect(s1, isNotNull);
      final axisOnScreen = s1! - s0!;
      expect(axisOnScreen.distance, greaterThan(5));
      final moveArea = tester.getRect(
        find.byKey(const ValueKey<String>('measure-section-move-area')),
      );
      // Use a fixed 80 px drag along the projected section axis so even a
      // foreshortened axis passes the framework's touch slop (a raw axis
      // vector can be only a few pixels long on screen).
      await tester.dragFrom(
        moveArea.center,
        axisOnScreen / axisOnScreen.distance * 80,
      );
      await tester.pump();
      expect(
        parseValue(_text(tester, 'measure-section-position')),
        greaterThan(1.02),
      );
      expect(_text(tester, 'measure-section-count'), isNot('0 点'));
      expect(
        tester
            .widget<PcdMeasureOverlay>(find.byType(PcdMeasureOverlay))
            .sectionFrameCorners,
        hasLength(4),
      );
      await _tapKey(tester, 'measure-calc-fab');
      expect(_k('measure-record-6'), findsOneWidget);
      expect(
        _text(tester, 'measure-result-detail'),
        isNot(contains('X 1.000')),
        reason: 'calculation must use the moved section plane',
      );
      await _tapKey(tester, 'measure-section-move');
      expect(_k('measure-section-move-area'), findsNothing);
      expect(tester.takeException(), isNull);
      await _flushSnackBars(tester);
    },
  );

  testWidgets('v0.52 俯/侧辅助小视图已移除：raw 候选切换和选点仍可用', (tester) async {
    // 0.15m cluster around origin → several raw candidates at the crosshair.
    final points = <List<double>>[
      <double>[0, 0, 0],
      <double>[0.15, 0, 0],
      <double>[0, 0.15, 0],
      <double>[0, 0, 0.15],
      <double>[3, 4, 0],
      <double>[1, 0, 2],
    ];
    await _pumpViewer(tester, points);
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 160));
    // The old top/side local views are gone from the measurement overlay.
    expect(_k('pick-aux-views'), findsNothing);
    expect(_k('pick-aux-top'), findsNothing);
    expect(_k('pick-aux-side'), findsNothing);
    expect(_k('pcd-three-view-picker'), findsNothing);
    // Raw fallback (no reliable surface) keeps its cycling and picking.
    expect(_text(tester, 'measure-candidate'), startsWith('候选 1/'));
    await _tapKey(tester, 'measure-cycle');
    expect(_text(tester, 'measure-candidate'), startsWith('候选 2/'));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.52 两步选点：AUTO 只选平面，锁定后高亮并面内吸点，再切换平面选点', (tester) async {
    // First-person origin pose looks along +X. Two parallel 3×3 planes:
    // x=3.0 (front) and x=3.6 (back); 0.1m spacing (> 0.08m display voxel)
    // puts all 9 points of each plane inside the 16px crosshair disk.
    final cloud = <List<double>>[];
    for (final x in <double>[3.0, 3.6]) {
      for (final y in <double>[-0.1, 0.0, 0.1]) {
        for (final z in <double>[-0.1, 0.0, 0.1]) {
          cloud.add(<double>[x, y, z]);
        }
      }
    }
    final h = await _pumpViewer(tester, cloud, textScale: 1.3);
    final controller = h.controller;
    expect(
      controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 200));

    // AUTO: only plane candidates. Point placement is gated until a plane is
    // selected, and the old aux views are gone.
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_text(tester, 'measure-surface-note'), '先锁定选定平面，再在平面内选点');
    expect(_k('pick-aux-views'), findsNothing);
    expect(_k('measure-surface-prev'), findsOneWidget);
    expect(_k('measure-surface-next'), findsOneWidget);
    expect(_k('measure-surface-auto'), findsNothing);
    expect(_k('measure-cycle'), findsNothing);
    final canvas = tester.getRect(find.byType(PointCloudViewer));
    await tester.tapAt(canvas.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(_text(tester, 'measure-step'), '第 1 点');
    expect(_text(tester, 'measure-hint'), contains('请先点“锁定”选定平面'));
    expect(_text(tester, 'measure-candidate'), '表面 1/2');

    // AUTO manual target selection still works before selecting a plane.
    await _tapKey(tester, 'measure-surface-next');
    expect(_text(tester, 'measure-candidate'), '表面 2/2 · 手动');
    expect(_k('measure-surface-auto'), findsOneWidget);
    await _tapKey(tester, 'measure-surface-prev');
    expect(_text(tester, 'measure-candidate'), '表面 1/2 · 手动');
    await _tapKey(tester, 'measure-surface-auto');
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_k('measure-surface-auto'), findsNothing);

    // Select the back plane. Locking is the plane step: it succeeds without
    // requiring the ray to have snapped a point, highlights the plane and
    // enables point picking.
    await _tapKey(tester, 'measure-surface-next');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 2/2');
    expect(_pillText(tester, 'measure-lock'), '解锁');
    expect(_text(tester, 'measure-surface-note'), contains('拟合质量：'));
    expect(_text(tester, 'measure-surface-note'), contains('连续区域'));
    expect(controller.surfaceIsolationActive, isTrue);
    expect(controller.surfaceIsolationCount, greaterThanOrEqualTo(9));
    expect(controller.hasSurfaceMesh, isTrue);
    expect(controller.debugSurfaceMeshTriangleCount, greaterThan(0));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 2/2');

    // Switch plane while locked (prev → front), then snap the second point
    // on that plane: back(3.6,0,0) → front(3.0,0,0) = 0.600 m.
    await _tapKey(tester, 'measure-surface-prev');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/2');
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-name'), '长度 1');
    expect(_text(tester, 'measure-result-value'), '0.600 m');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(controller.surfaceIsolationActive, isFalse);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.41 Auto Surface Snap：单一表面显示 表面 1/1 但不显示切换按钮', (tester) async {
    // —— A) Single valid surface: 3×3 plane at x=3.0 (first-person +X) ——
    final one = <List<double>>[
      for (final y in <double>[-0.1, 0.0, 0.1])
        for (final z in <double>[-0.1, 0.0, 0.1]) <double>[3.0, y, z],
    ];
    final h1 = await _pumpViewer(tester, one);
    expect(
      h1.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_text(tester, 'measure-candidate'), '表面 1/1');
    expect(_k('measure-surface-prev'), findsNothing);
    expect(_k('measure-surface-next'), findsNothing);
    expect(_k('measure-surface-auto'), findsNothing);
    expect(_k('measure-cycle'), findsNothing);
    expect(_k('pick-aux-views'), findsNothing);
    expect(_text(tester, 'measure-surface-note'), '先锁定选定平面，再在平面内选点');
    // v0.52: plane selection comes first; then point picking is available.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/1');
    expect(_pillText(tester, 'measure-lock'), '解锁');
    expect(_text(tester, 'measure-surface-note'), contains('拟合质量：高'));
    expect(_text(tester, 'measure-surface-note'), contains('连续区域'));
    expect(h1.controller.surfaceIsolationActive, isTrue);
    expect(h1.controller.surfaceIsolationCount, greaterThanOrEqualTo(9));
    expect(h1.controller.hasSurfaceMesh, isTrue);
    expect(h1.controller.debugSurfaceMeshTriangleCount, greaterThan(0));
    expect(_k('measure-surface-prev'), findsNothing);
    expect(_k('measure-surface-next'), findsNothing);
    expect(_k('measure-surface-auto'), findsNothing);
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/1');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/1');
    expect(_pillText(tester, 'measure-lock'), '锁定');
    expect(_text(tester, 'measure-surface-note'), '先锁定选定平面，再在平面内选点');
    expect(h1.controller.surfaceIsolationActive, isFalse);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets(
    'v0.41 Auto Surface Snap：无可靠表面 → 显式「无可靠表面」提示、无表面切换；原始点回退（换一个/选点）保留',
    (tester) async {
      final sparse = <List<double>>[
        <double>[0, 0, 0],
        <double>[0.15, 0, 0],
        <double>[0, 0.15, 0],
        <double>[0, 0, 0.15],
        <double>[3, 4, 0],
        <double>[1, 0, 2],
      ];
      final h = await _pumpViewer(tester, sparse);
      await _openMeasure(tester);
      await tester.pump(const Duration(milliseconds: 200));
      final rawLabel = _text(tester, 'measure-candidate');
      expect(rawLabel, startsWith('候选 1/'));
      expect(_text(tester, 'measure-surface-note'), '无可靠表面');
      expect(_k('measure-surface-prev'), findsNothing);
      expect(_k('measure-surface-next'), findsNothing);
      expect(_k('measure-surface-auto'), findsNothing);
      expect(
        _k('measure-cycle'),
        findsOneWidget,
        reason: 'no reliable surface → legacy raw cycling remains',
      );
      await _tapKey(tester, 'measure-cycle');
      expect(_text(tester, 'measure-candidate'), isNot(rawLabel));
      expect(_text(tester, 'measure-surface-note'), '无可靠表面');
      expect(tester.takeException(), isNull);
      await _flushSnackBars(tester);
      expect(h.controller.hasData, isTrue);
    },
  );

  testWidgets('v0.42 锁定状态机：手动后表面→LOCKED；快速点击=选点；解锁回AUTO前表面；确认不绕过锁定约束', (
    tester,
  ) async {
    final cloud = <List<double>>[];
    for (final x in <double>[3.0, 3.6]) {
      for (final y in <double>[-0.1, 0.0, 0.1]) {
        for (final z in <double>[-0.1, 0.0, 0.1]) {
          cloud.add(<double>[x, y, z]);
        }
      }
    }
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_pillText(tester, 'measure-lock'), '锁定');

    // AUTO: manual target back, then lock it.
    await _tapKey(tester, 'measure-surface-next');
    expect(_text(tester, 'measure-candidate'), '表面 2/2 · 手动');
    expect(_k('measure-surface-auto'), findsOneWidget);
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 2/2');
    expect(_pillText(tester, 'measure-lock'), '解锁');
    expect(_k('measure-surface-auto'), findsNothing);

    // Orbit quick tap: same as 选点 (surface-constrained). A nearer raw front
    // candidate exists on canvas, but locked back must be used.
    final canvas = tester.getRect(find.byType(PointCloudViewer));
    await tester.tapAt(canvas.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 2/2');

    // Unlock → AUTO auto recommendation (front; manual cleared).
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_pillText(tester, 'measure-lock'), '锁定');

    // v0.52: point placement is gated in AUTO, so select the front plane first;
    // then confirm point 2: length back(3.6)→front(3.0)=0.600 m.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/2');
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-name'), '长度 1');
    expect(_text(tester, 'measure-result-value'), '0.600 m');
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.42 锁定后切换失败（目标拟合不足）：切换失败标签+原因，无预览、禁用选点；解锁回AUTO', (
    tester,
  ) async {
    final cloud = <List<double>>[
      for (final y in <double>[-0.1, 0.0, 0.1])
        for (final z in <double>[-0.1, 0.0, 0.1]) <double>[3.0, y, z],
    ];
    var k = 0;
    for (final y in <double>[-0.15, -0.05, 0.05, 0.15]) {
      for (final z in <double>[-0.15, -0.05, 0.05, 0.15]) {
        cloud.add(<double>[3.6 + ((k++ % 2 == 0) ? 0.08 : -0.08), y, z]);
      }
    }
    // The back target has 8/8 points in two x layers 16 cm apart: 50/50 is
    // below the 55% purity gate of every quality tier and must still fail.
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/2');
    await _tapKey(tester, 'measure-surface-next');
    expect(_text(tester, 'measure-candidate'), startsWith('切换失败 · 表面 2/2'));
    expect(_text(tester, 'measure-surface-note'), contains('表面拟合失败'));
    expect(_pillText(tester, 'measure-lock'), '解锁');
    expect(_k('pick-aux-views'), findsNothing);
    // Disabled confirm: tapping must add no point and must not use old coords.
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 1 点');
    expect(_k('measure-result-name'), findsNothing);
    expect(tester.takeException(), isNull);
    // Unlock → AUTO front preview restored; confirm works.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_pillText(tester, 'measure-lock'), '锁定');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/2');
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    await _flushSnackBars(tester);
  });

  testWidgets('v0.54 相邻墙面/地面可切换为两个平面，锁定采用手动选择且区域可连续成面', (tester) async {
    final cloud = <List<double>>[
      // Vertical wall x=3.0 and horizontal floor y=-0.1 meeting at a corner.
      for (var iy = 0; iy < 7; iy++)
        for (var iz = 0; iz < 11; iz++)
          <double>[3.0, -0.12 + iy * 0.06, (iz - 5) * 0.06],
      for (var ix = 0; ix < 11; ix++)
        for (var iz = 0; iz < 11; iz++)
          <double>[2.7 + ix * 0.06, -0.1, (iz - 5) * 0.06],
    ];
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_k('measure-surface-prev'), findsOneWidget);
    expect(_k('measure-surface-next'), findsOneWidget);

    await _tapKey(tester, 'measure-surface-next');
    expect(_text(tester, 'measure-candidate'), '表面 2/2 · 手动');
    expect(_k('measure-surface-auto'), findsOneWidget);
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 2/2');
    expect(_text(tester, 'measure-surface-note'), contains('连续区域'));
    expect(h.controller.surfaceIsolationActive, isTrue);
    expect(h.controller.hasSurfaceMesh, isTrue);
    expect(h.controller.debugSurfaceMeshTriangleCount, greaterThan(0));

    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.55 测量 HUD 可进入点选旋转中心模式，下一次画面点击设中心', (tester) async {
    final cloud = <List<double>>[
      for (var iy = 0; iy < 7; iy++)
        for (var ix = 0; ix < 7; ix++)
          <double>[(ix - 3) * 0.1, 0, (iy - 3) * 0.1],
    ];
    final h = await _pumpViewer(tester, cloud);
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 160));
    expect(h.controller.poseCameraActive, isFalse);
    expect(_k('measure-pick-pivot'), findsOneWidget);

    await _tapKey(tester, 'measure-pick-pivot');
    expect(h.controller.pivotPickMode, isTrue);
    expect(_text(tester, 'measure-hint'), contains('点击画面选择旋转中心'));

    final center = h.controller.viewerSize.center(Offset.zero);
    Offset? best;
    vm.Vector3? bestSource;
    var bestD = double.infinity;
    for (final p in h.controller.debugDisplayPoints) {
      final o = h.controller.projectToScreen(p.position);
      if (o == null) continue;
      final d = (o - center).distanceSquared;
      if (d < bestD) {
        bestD = d;
        best = o;
        bestSource = viewerToSource(p.position);
      }
    }
    expect(best, isNotNull);
    expect(bestSource, isNotNull);
    final canvas = tester.getRect(
      find.byKey(const ValueKey<String>('capture-viewer-canvas')),
    );
    await tester.tapAt(canvas.topLeft + best!);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(h.controller.pivotPickMode, isFalse);
    final pivot = h.controller.pivotSource;
    expect((pivot - bestSource!).length, lessThan(0.15));
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.56 雷达候选随准星刷新，而不是使用锁定时的静态点集', (tester) async {
    final cloud = <List<double>>[
      for (var iz = 0; iz < 17; iz++)
        for (var ix = 0; ix < 17; ix++)
          <double>[(ix - 8) * 0.1, 0.03 * ((ix + iz) % 3), (iz - 8) * 0.1],
    ];
    final h = await _pumpViewer(tester, cloud);
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 200));
    PcdMeasureOverlay overlay() =>
        tester.widget<PcdMeasureOverlay>(find.byType(PcdMeasureOverlay));
    final before = overlay().candidates.map((c) => c.displayIndex).toList();
    expect(before, isNotEmpty);

    h.controller.camera.update(translation: const Offset(90, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final after = overlay().candidates.map((c) => c.displayIndex).toList();
    expect(after, isNotEmpty);
    expect(
      after,
      isNot(equals(before)),
      reason: 'radar must use the current crosshair pool, not a static group',
    );
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.57 测量 HUD：锁定与精度位于最左侧，旋转中心留在中央与右上角之间', (tester) async {
    final cloud = <List<double>>[
      for (var iz = 0; iz < 35; iz++)
        for (var ix = 0; ix < 35; ix++)
          <double>[(ix - 17) * 0.1, 0, (iz - 17) * 0.1],
    ];
    await _pumpViewer(tester, cloud);
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 240));
    expect(_k('measure-lock'), findsOneWidget);
    expect(_k('measure-fit-precision'), findsOneWidget);
    expect(_k('measure-pick-pivot'), findsOneWidget);
    expect(_k('measure-window-toggle'), findsOneWidget);
    final status = tester.getRect(find.byType(PcdMeasureStatusPill));
    final lock = tester.getRect(_k('measure-lock'));
    final precision = tester.getRect(_k('measure-fit-precision'));
    final switchTool = tester.getRect(_k('measure-tool-switch'));
    final pivot = tester.getRect(_k('measure-pick-pivot'));
    final topRight = tester.getRect(_k('measure-window-toggle'));
    expect(lock.left, lessThan(20));
    expect(lock.right, lessThan(status.left));
    expect(precision.left, lessThan(20));
    expect(precision.right, lessThan(status.left));
    expect(precision.top, greaterThanOrEqualTo(lock.bottom));
    expect(switchTool.left, lessThan(20));
    expect(pivot.center.dx, greaterThan(status.right));
    expect(pivot.center.dx, lessThan(topRight.left));
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.42 锁定后切换到有效后表面：预览/标签立即更新；解锁恢复自动推荐', (tester) async {
    final cloud = <List<double>>[
      for (final x in <double>[3.0, 3.6])
        for (final y in <double>[-0.1, 0.0, 0.1])
          for (final z in <double>[-0.1, 0.0, 0.1]) <double>[x, y, z],
    ];
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 210));
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/2');
    await _tapKey(tester, 'measure-surface-next');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 2/2');
    expect(_pillText(tester, 'measure-lock'), '解锁');
    expect(_k('measure-surface-auto'), findsNothing);
    await _tapKey(tester, 'measure-surface-prev');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/2');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/2');
    expect(_k('measure-surface-auto'), findsNothing);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.48 稳健平面锁定：局部小凸起不再导致拟合失败或原始点回退，预览贴回真实平面', (tester) async {
    final cloud = <List<double>>[];
    for (var iy = 0; iy < 9; iy++) {
      for (var ix = 0; ix < 9; ix++) {
        var x = 3.0;
        if (ix >= 3 && ix <= 5 && iy >= 3 && iy <= 5) {
          x += ((ix + iy) % 2 == 0) ? 0.06 : -0.06;
        }
        cloud.add(<double>[x, (iy - 4) * 0.1, (ix - 4) * 0.1]);
      }
    }
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    // Robust lock identifies the outer flat plane; the central ±0.06 bump is
    // rejected as out-of-plane noise. The preview/confirm use the fitted plane.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/1');
    expect(_text(tester, 'measure-surface-note'), contains('拟合质量：高'));
    expect(h.controller.surfaceIsolationActive, isTrue);
    expect(_k('measure-surface-prev'), findsNothing);
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/1');
    expect(tester.takeException(), isNull);
    // Unlock → AUTO anchor, no fallback notice.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/1');
    expect(_text(tester, 'measure-surface-note'), '先锁定选定平面，再在平面内选点');
    expect(h.controller.surfaceIsolationActive, isFalse);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.52 拟合质量分级＋平面隔离：7 cm 厚地面强制低档锁定并面内吸点', (tester) async {
    final cloud = <List<double>>[];
    for (var iy = 0; iy < 10; iy++) {
      for (var ix = 0; ix < 10; ix++) {
        final flipped =
            (ix == 0 && iy == 1) ||
            (ix == 1 && iy == 0) ||
            (ix == 2 && iy == 1) ||
            (ix == 1 && iy == 2);
        final lower = ((ix + iy) % 2 == 0) || flipped;
        cloud.add(<double>[
          lower ? 3.0 : 3.07,
          (ix - 4.5) * 0.1,
          (iy - 4.5) * 0.1,
        ]);
      }
    }
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    expect(_text(tester, 'measure-candidate'), startsWith('表面'));
    expect(_pillText(tester, 'measure-fit-precision'), '精度：高');
    // Forced high must refuse this 7 cm-thick ground instead of silently
    // dropping to medium/low (no automatic downgrade).
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), startsWith('表面'));
    expect(_pillText(tester, 'measure-lock'), '锁定');
    expect(_text(tester, 'measure-hint'), contains('平面内点比例不足'));
    // Switch the forced precision high → medium → low, then lock succeeds
    // with the explicitly requested low grade.
    await _tapKey(tester, 'measure-fit-precision');
    expect(_pillText(tester, 'measure-fit-precision'), '精度：中');
    await _tapKey(tester, 'measure-fit-precision');
    expect(_pillText(tester, 'measure-fit-precision'), '精度：低');
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), startsWith('已锁定'));
    expect(_k('measure-fit-precision'), findsNothing);
    final note = _text(tester, 'measure-surface-note');
    expect(note, contains('拟合质量：低'));
    expect(note, contains('cm内'));
    expect(note, contains('RMS'));
    expect(note, contains('连续区域'));
    expect(note, isNot(contains('原始点回退')));
    expect(h.controller.surfaceIsolationActive, isTrue);
    expect(h.controller.surfaceIsolationCount, greaterThanOrEqualTo(80));
    expect(h.controller.hasSurfaceMesh, isTrue);
    expect(h.controller.debugSurfaceMeshTriangleCount, greaterThan(0));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    // v0.53: changing the display set invalidates the region-indexed lock
    // instead of reusing membership indices from the old point set.
    h.controller.setDisplayDensity(ViewerDensity.dense);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_pillText(tester, 'measure-lock'), '锁定');
    expect(h.controller.hasSurfaceMesh, isFalse);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.44 旧预览过期：移动准星后未等 90ms 防抖立即确认 → force fresh 结果，不提交旧候选', (
    tester,
  ) async {
    final cloud = <List<double>>[
      for (var iy = 0; iy < 11; iy++)
        for (var ix = 0; ix < 11; ix++)
          <double>[(ix - 5) * 0.1, (iy - 5) * 0.1, 0],
    ];
    final h = await _pumpViewer(tester, cloud);
    final controller = h.controller;
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    expect(_text(tester, 'measure-candidate'), startsWith('表面'));

    Future<void> jump(vm.Vector3 target) async {
      final screen = controller.projectSourceToScreen(target);
      expect(screen, isNotNull);
      controller.pickPivotAt(screen!);
      await tester
          .pump(); // zero duration: the 90ms refresh timer has NOT fired
    }

    // Settle preview at C via the normal debounce.
    await jump(vm.Vector3(0, 0.2, 0));
    await tester.pump(const Duration(milliseconds: 160));
    expect(_text(tester, 'measure-candidate'), startsWith('表面'));
    final c0 = controller.pivotSource;
    // v0.52: select the plane first, then the stale-preview confirm checks run
    // against the locked plane's actual-member snap.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), startsWith('已锁定'));

    // Move crosshair D and immediately confirm: must use D's fresh preview.
    await jump(vm.Vector3(0.2, 0.2, 0));
    final c1 = controller.pivotSource;
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    expect(_k('measure-record-1'), findsNothing);

    // Move crosshair E and immediately confirm: must use E (not stale D) →
    // if a stale candidate were reused this would be a duplicate/no result.
    await jump(vm.Vector3(0.2, 0.4, 0));
    final c2 = controller.pivotSource;
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-name'), '长度 1');
    final expected = (c1 - c2).length;
    expect(
      _text(tester, 'measure-result-value'),
      '${expected.toStringAsFixed(3)} m',
    );
    expect((c0 - c1).length, greaterThan(0.05));
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.44 环绕快速点击统一入口：无可靠表面 raw 回退时，快速点击与准星选点结果一致', (tester) async {
    final sparse = <List<double>>[
      <double>[0, 0, 0],
      <double>[1.5, 0, 0],
      <double>[0, 1.5, 0],
      <double>[6, 8, 0],
      <double>[2, 0, 4],
    ];
    final h = await _pumpViewer(tester, sparse);
    final controller = h.controller;
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 180));
    await _pivotTo(tester, controller, vm.Vector3.zero());
    expect(_text(tester, 'measure-candidate'), startsWith('候选 1/'));
    expect(
      _k('measure-feature'),
      findsNothing,
      reason: '特征按钮已移除；raw 回退仅有换一个/选点',
    );
    expect(_text(tester, 'measure-surface-note'), '无可靠表面');

    // Run 1 — quick tap at B's screen while the crosshair is at A. The unified
    // entry resolves the crosshair candidate (NOT the tapped raw point).
    final canvas = tester.getRect(find.byType(PointCloudViewer));
    final bScreen = controller.projectSourceToScreen(vm.Vector3(1.5, 0, 0));
    expect(bScreen, isNotNull);
    await tester.tapAt(canvas.topLeft + bScreen!);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    expect(_text(tester, 'measure-step'), '第 2 点');
    await _pivotTo(tester, controller, vm.Vector3(1.5, 0, 0));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-name'), '长度 1');
    final tapValue = _text(tester, 'measure-result-value');

    // Run 2 — identical geometry/selection using only the crosshair 选点
    // button (no tap shortcut). Results must match exactly.
    await _openMeasureWindow(tester);
    await _tapKey(tester, 'measure-clear');
    await _closeMeasureWindow(tester);
    await tester.pump(const Duration(milliseconds: 160));
    await _pivotTo(tester, controller, vm.Vector3.zero());
    expect(_text(tester, 'measure-candidate'), startsWith('候选 1/'));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
    await _pivotTo(tester, controller, vm.Vector3(1.5, 0, 0));
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-result-name'), '长度 1');
    final buttonValue = _text(tester, 'measure-result-value');
    expect(
      tapValue,
      buttonValue,
      reason:
          'quick tap must behave exactly like crosshair 选点 (same raw candidate, not tap position)',
    );
    expect(tapValue, isNot('0.000 m'));
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.44 多工具集成：可靠表面上角度 45.0°、面积 0.040 m²（统一选点/锁定均不回归）', (
    tester,
  ) async {
    final cloud = <List<double>>[
      for (var iy = 0; iy < 11; iy++)
        for (var ix = 0; ix < 11; ix++)
          <double>[(ix - 5) * 0.1, (iy - 5) * 0.1, 0],
    ];
    final h = await _pumpViewer(tester, cloud);
    final controller = h.controller;
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    await _openMeasureWindow(tester);

    // Angle A(0,0)-B(.2,0)-C(0,.2): 45.0° at B, all picks via surface mode.
    await _switchMeasureTool(tester, 'angle');
    await _closeMeasureWindow(tester);
    expect(_text(tester, 'measure-candidate'), startsWith('表面'));
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), startsWith('已锁定'));
    await _pivotTo(tester, controller, vm.Vector3(0, 0, 0));
    await _tapKey(tester, 'measure-confirm');
    await _pivotTo(tester, controller, vm.Vector3(0.2, 0, 0));
    await _tapKey(tester, 'measure-confirm');
    await _pivotTo(tester, controller, vm.Vector3(0, 0.2, 0));
    await _tapKey(tester, 'measure-confirm');
    await _openMeasureWindow(tester);
    expect(_text(tester, 'measure-result-name'), '角度 1');
    expect(_text(tester, 'measure-result-value'), '45.0°');

    // Area rectangle .2 × .2 = 0.040 m²; finish closes the polygon.
    await _switchMeasureTool(tester, 'area');
    await _closeMeasureWindow(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_text(tester, 'measure-candidate'), startsWith('表面'));
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), startsWith('已锁定'));
    await _pivotTo(tester, controller, vm.Vector3(0, 0, 0));
    await _tapKey(tester, 'measure-confirm');
    await _pivotTo(tester, controller, vm.Vector3(0.2, 0, 0));
    await _tapKey(tester, 'measure-confirm');
    await _pivotTo(tester, controller, vm.Vector3(0.2, 0.2, 0));
    await _tapKey(tester, 'measure-confirm');
    await _pivotTo(tester, controller, vm.Vector3(0, 0.2, 0));
    await _tapKey(tester, 'measure-confirm');
    await _tapKey(tester, 'measure-finish');
    await _openMeasureWindow(tester);
    expect(_text(tester, 'measure-result-name'), '面积 1');
    expect(_text(tester, 'measure-result-value'), '0.040 m²');
    expect(_text(tester, 'measure-result-detail'), contains('3D 0.040 m²'));
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.45 特征按钮已移除：表面/锁定状态下无 measure-feature / 回准星；普通选点与锁定仍正常', (
    tester,
  ) async {
    final cloud = <List<double>>[
      for (final y in <double>[-0.1, 0.0, 0.1])
        for (final z in <double>[-0.1, 0.0, 0.1]) <double>[3.0, y, z],
    ];
    final h = await _pumpViewer(tester, cloud);
    expect(
      h.controller.activatePostDevicePose(
        ViewerDevicePose(
          position: vm.Vector3.zero(),
          orientation: vm.Quaternion.identity(),
          gravityWorld: vm.Vector3(0, 0, -9.81),
          timestamp: 0,
        ),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await _openMeasure(tester);
    await tester.pump(const Duration(milliseconds: 220));
    expect(_text(tester, 'measure-candidate'), '表面 1/1');
    expect(_k('measure-feature'), findsNothing);
    expect(find.text('特征'), findsNothing);
    expect(find.text('回准星'), findsNothing);
    expect(_k('measure-cycle'), findsNothing);
    // lock/unlock still works; feature remains absent in LOCKED.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/1');
    expect(_k('measure-feature'), findsNothing);
    expect(find.text('回准星'), findsNothing);
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '表面 1/1');
    // v0.52: point placement requires the plane-selection step again.
    await _tapKey(tester, 'measure-lock');
    expect(_text(tester, 'measure-candidate'), '已锁定 · 表面 1/1');
    await _tapKey(tester, 'measure-confirm');
    expect(_text(tester, 'measure-step'), '第 2 点');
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
    expect(c.submittedPointCount, kViewerInteractionPointLimit);
    expect(c.submittedPointCount, lessThan(c.displayPointCount));
    // v0.56: post chunks use the hierarchical spatial sampling order, so the
    // gesture budget is spatially uniform through the quota path. The set is
    // unique and fills the 25k budget (index ordering is chunk order, not the
    // old arrival-order Bresenham path).
    final plan = c.debugRenderPlan;
    final selected = plan.submittedDisplayIndices
        .sublist(0, plan.submittedIndexCount)
        .toList();
    expect(selected.length, kViewerInteractionPointLimit);
    expect(selected.toSet(), hasLength(selected.length));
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

  testWidgets(
    'v0.47 大图渐进显示：默认流畅上限→松手后从 25k 逐级加密→用户切「完整」渐进到全量→切回流畅立即回到上限；数据/测量仍全量',
    (tester) async {
      // 31×31×31 grid at 0.1 m → 29,791 display points (same cloud as above).
      final points = <List<double>>[];
      for (var i = 0; i < 29791; i++) {
        points.add(<double>[
          (i % 31) * 0.1,
          ((i ~/ 31) % 31) * 0.1,
          (i ~/ 961) * 0.1,
        ]);
      }
      // Inject a 26k smooth cap so this 29,791-point cloud exercises the cap
      // without allocating a 300k-point fixture. Frame timing feedback is
      // disabled here (pure policy covers it); the ramp still runs on timers.
      final h = await _pumpViewer(
        tester,
        points,
        progressiveSmoothPointLimit: 26000,
        progressiveFrameFeedback: false,
      );
      final c = h.controller;
      expect(c.postViewMode, isTrue);
      expect(c.postRevealFull, isFalse);
      expect(c.displayPointCount, 29791);
      expect(c.progressiveRevealTarget, 26000);
      expect(c.progressiveRevealBudget, 26000);
      expect(c.isProgressiveRevealActive, isFalse);
      // Initial load settles at the smooth cap (not the old 3.74M-style full).
      expect(c.submittedPointCount, lessThanOrEqualTo(26000));
      expect(c.submittedPointCount, lessThan(c.visibleChunkPointCount));
      expect(c.isStaticRenderLodActive, isTrue);
      expect(
        _text(tester, 'pcd-viewer-info'),
        contains('渲染:'),
        reason: 'overview exposes the reduced render count while LOD is active',
      );
      await tester.tap(_k('pcd-viewer-overview-toggle'));
      await tester.pump();
      expect(_text(tester, 'pcd-viewer-fact-reveal'), '流畅');
      expect(_text(tester, 'pcd-viewer-fact-render'), '26,000');

      // Gesture start → 25k gesture budget; release → start ramp at 25k.
      c.onScaleStart(ScaleStartDetails(focalPoint: const Offset(120, 120)));
      c.onScaleUpdate(
        ScaleUpdateDetails(focalPoint: const Offset(120, 120), scale: 1.0),
      );
      await tester.pump();
      expect(c.submittedPointCount, kViewerInteractionPointLimit);
      c.onScaleEnd(ScaleEndDetails());
      await tester.pump(const Duration(milliseconds: 190));
      expect(c.isInteracting, isFalse);
      expect(c.isProgressiveRevealActive, isTrue);
      expect(c.progressiveRevealBudget, 25000);

      // First 60ms tick: 25k × 1.7 → capped at the 26k target; still verifying.
      await tester.pump(const Duration(milliseconds: 70));
      expect(c.progressiveRevealBudget, 26000);
      expect(c.isProgressiveRevealActive, isTrue);
      expect(c.submittedPointCount, greaterThan(25000));
      expect(c.submittedPointCount, lessThanOrEqualTo(26000));

      // Next tick has no measured slow frame → target accepted, ramp settles.
      await tester.pump(const Duration(milliseconds: 70));
      expect(c.isProgressiveRevealActive, isFalse);
      expect(c.progressiveRevealBudget, 26000);
      expect(c.postRevealFull, isFalse);
      expect(c.isStaticRenderLodActive, isTrue);

      // 完整: continue from the current 26k budget to ALL 29,791 points.
      c.setPostRevealFull(true);
      await tester.pump();
      expect(c.postRevealFull, isTrue);
      expect(
        c.isProgressiveRevealActive,
        isTrue,
        reason: 'fluent → full must ramp from the current budget, not jump',
      );
      expect(c.progressiveRevealBudget, 26000);
      expect(c.progressiveRevealTarget, 29791);
      await tester.pump(const Duration(milliseconds: 70));
      expect(c.isProgressiveRevealActive, isFalse);
      // Full mode targets ALL display points; the scheduler still frustum-culls
      // chunks outside the camera (visibleChunkPointCount may be < display).
      // Once the budget ≥ visible candidates, every visible point is submitted.
      expect(c.visibleChunkPointCount, greaterThan(26000));
      expect(c.submittedPointCount, c.visibleChunkPointCount);
      expect(c.isStaticRenderLodActive, isFalse);
      expect(_text(tester, 'pcd-viewer-info'), isNot(contains('渲染:')));
      expect(_text(tester, 'pcd-viewer-fact-reveal'), '完整');
      expect(_text(tester, 'pcd-viewer-fact-render'), '26,381');

      // 流畅 again: current budget > smooth cap → immediate return to the cap.
      c.setPostRevealFull(false);
      await tester.pump();
      expect(c.postRevealFull, isFalse);
      expect(c.isProgressiveRevealActive, isFalse);
      expect(c.progressiveRevealBudget, 26000);
      expect(c.submittedPointCount, lessThanOrEqualTo(26000));
      expect(c.submittedPointCount, lessThan(c.visibleChunkPointCount));
      expect(_text(tester, 'pcd-viewer-fact-reveal'), '流畅');
      expect(_text(tester, 'pcd-viewer-info'), contains('渲染:'));

      // The full data set is never reduced for picking/measurement/selection:
      // display count stays 29,791 and no selection/pick state was truncated.
      expect(c.displayPointCount, 29791);
      expect(c.debugDisplayPoints.length, 29791);
      expect(tester.takeException(), isNull);
      await _flushSnackBars(tester);
    },
  );
  testWidgets('v0.57 进入测量先只显示全部工具选择；未选工具不出现选点/锁定/计算 HUD', (tester) async {
    final cloud = <List<double>>[
      for (var iz = 0; iz < 21; iz++)
        for (var ix = 0; ix < 21; ix++)
          <double>[(ix - 10) * 0.1, 0, (iz - 10) * 0.1],
    ];
    await _pumpViewer(tester, cloud);
    await _tapKey(tester, 'pcd-viewer-measure');
    await tester.pump(const Duration(milliseconds: 180));

    expect(_k('measure-tool-chooser'), findsOneWidget);
    expect(_k('measure-tool-switch'), findsNothing);
    for (final tool in <String>[
      'length',
      'angle',
      'area',
      'volume',
      'section',
    ]) {
      expect(_k('measure-tool-$tool'), findsOneWidget);
    }
    expect(_k('measure-tool-chooser-close'), findsOneWidget);
    expect(_k('pcd-measure-overlay'), findsNothing);
    expect(_k('measure-confirm'), findsNothing);
    expect(_k('measure-calc-fab'), findsNothing);
    expect(_k('measure-window-toggle'), findsNothing);
    expect(_k('measure-lock'), findsNothing);
    expect(_k('measure-fit-precision'), findsNothing);
    expect(_k('measure-section-axis-X'), findsNothing);
    expect(_k('measure-volume-obb'), findsNothing);
    expect(find.text('选点'), findsNothing);

    await _tapKey(tester, 'measure-tool-chooser-close');
    await tester.pump(const Duration(milliseconds: 120));
    expect(_k('measure-tool-chooser'), findsNothing);
    expect(_k('pcd-viewer-measure'), findsOneWidget);
    expect(_k('pcd-measure-overlay'), findsNothing);
    expect(_k('viewer-focus-toggle'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('v0.57 选截面后只显示截面操作并分散在边缘；切换工具可退回原工具状态', (tester) async {
    final cloud = <List<double>>[
      for (var iz = 0; iz < 21; iz++)
        for (var ix = 0; ix < 21; ix++)
          <double>[(ix - 10) * 0.1, 0, (iz - 10) * 0.1],
    ];
    await _pumpViewer(tester, cloud);
    await _tapKey(tester, 'pcd-viewer-measure');
    await tester.pump(const Duration(milliseconds: 160));
    await _tapKey(tester, 'measure-tool-section');
    await tester.pump(const Duration(milliseconds: 180));

    expect(_k('measure-tool-chooser'), findsNothing);
    expect(_k('pcd-measure-overlay'), findsOneWidget);
    expect(_k('measure-tool-length'), findsNothing);
    expect(_k('measure-section-axis-X'), findsOneWidget);
    expect(_k('measure-section-position'), findsOneWidget);
    expect(_k('measure-section-move'), findsOneWidget);
    expect(_k('measure-calc-fab'), findsOneWidget);
    expect(
      find.descendant(of: _k('measure-calc-fab'), matching: find.text('记录')),
      findsOneWidget,
      reason: 'section results are already live; the FAB records them',
    );
    expect(_k('measure-snap'), findsNothing);
    expect(_text(tester, 'measure-step'), '截面 X');

    // The section operation cards and calculate FAB sit on opposite edges;
    // none of them covers the actual canvas centre.
    final canvas = tester.getRect(find.byType(PointCloudViewer));
    final axis = tester.getRect(_k('measure-section-axis-X'));
    final position = tester.getRect(_k('measure-section-position'));
    final move = tester.getRect(_k('measure-section-move'));
    final calc = tester.getRect(_k('measure-calc-fab'));
    expect(axis.right, lessThan(canvas.center.dx));
    expect(position.right, lessThan(canvas.center.dx));
    expect(calc.left, greaterThan(canvas.center.dx));
    expect(
      tester.getRect(find.byType(PcdMeasureSectionAxisHud)).top,
      greaterThan(tester.getRect(_k('measure-tool-switch')).bottom),
      reason: 'the tool switch and section cards must occupy separate bands',
    );
    for (final rect in <Rect>[axis, position, move, calc]) {
      expect(
        rect.contains(canvas.center),
        isFalse,
        reason: 'section controls must not cover the main canvas centre',
      );
    }

    // Reopen chooser: other controls disappear; backing out returns to the
    // same section tool instead of starting over.
    await _tapKey(tester, 'measure-tool-switch');
    expect(_k('measure-tool-chooser'), findsOneWidget);
    expect(_k('pcd-measure-overlay'), findsNothing);
    expect(_k('measure-section-axis-X'), findsNothing);
    expect(_k('measure-calc-fab'), findsNothing);
    await _tapKey(tester, 'measure-tool-chooser-close');
    expect(_k('measure-tool-chooser'), findsNothing);
    expect(_k('pcd-measure-overlay'), findsOneWidget);
    expect(_k('measure-section-axis-X'), findsOneWidget);
    expect(_text(tester, 'measure-step'), '截面 X');

    // Switching to volume replaces the section controls with volume controls;
    // heightfield adds a second card without bringing back section actions.
    await _switchMeasureTool(tester, 'volume');
    expect(_k('measure-volume-obb'), findsOneWidget);
    expect(_k('measure-volume-heightfield'), findsOneWidget);
    expect(_k('measure-section-axis-X'), findsNothing);
    expect(
      find.descendant(of: _k('measure-calc-fab'), matching: find.text('计算')),
      findsOneWidget,
      reason: 'volume still needs an explicit calculation',
    );
    await _tapKey(tester, 'measure-volume-heightfield');
    expect(_k('measure-height-base-horizontal'), findsOneWidget);
    expect(_k('measure-height-grid-8'), findsOneWidget);
    expect(_k('measure-calc-fab'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });
}
