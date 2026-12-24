import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/models/status.dart';
import 'package:pointtrail_flutter/ui/widgets/hud.dart';

import 'fake_pcd_parser.dart';
import 'fake_point_trail_bridge.dart';
import 'test_harness.dart';

/// Shorthand for the `ValueKey<String>` finders used across UI tests.
Finder key(String value) => find.byKey(ValueKey<String>(value));

/// Active PCAP replay with points; fake bridge with a cache dir for the
/// viewer snapshot file.
FakePointTrailBridge activeBridge({
  String error = '',
  String cacheDir = '/fake/cache',
}) {
  return FakePointTrailBridge(
    bootstrap: defaultBootstrap(cacheDir: cacheDir),
    status: TrailStatus.fromJson(activePcapStatusJson(error: error)),
  );
}

/// Status after 停止: no active session but the cloud is still saved.
TrailStatus stoppedWithPoints() {
  final json = activePcapStatusJson();
  json['active'] = false;
  json['replay'] = null;
  return TrailStatus.fromJson(json);
}

/// Loads [points] into the test viewer directly (no feeder tick needed).
Future<void> seedViewer(
  WidgetTester tester,
  TestApp app, {
  List<Point3D>? points,
  int? sourceCount,
}) async {
  app.parser.points = points ?? FakePcdParser.defaultCloud();
  app.parser.sourceCountOverride = sourceCount;
  await app.viewer.loadSnapshot('/fake/seed.pcd');
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
}

/// Scrolls [finder] into view, taps it and pumps `after` (default 160 ms).
Future<void> tapKey(
  WidgetTester tester,
  String k, {
  Duration after = const Duration(milliseconds: 160),
}) async {
  final finder = key(k);
  expect(finder, findsOneWidget, reason: 'missing widget $k');
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(after);
}

/// Pumps the SnackBar entrance animation.
Future<void> pumpSnackIn(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 360));
}

/// Pumps a feeder tick (timer + async snapshot/parse + resulting rebuild).
Future<void> pumpTick(
  WidgetTester tester, {
  Duration interval = const Duration(milliseconds: 500),
}) async {
  await tester.pump(interval);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  await tester.pump();
}

/// Distance between the SnackBar text and the bottom dock's top (positive =
/// SnackBar sits above the dock). Fails when the text is not visible.
double snackClearanceAboveDock(WidgetTester tester, String text) {
  final snack = find.text(text);
  expect(snack, findsOneWidget);
  final textRect = tester.getRect(snack);
  final dockRect = tester.getRect(key('bottom-dock'));
  return dockRect.top - textRect.bottom;
}

/// Gradient stops of the HUD legend bar (viewer-driven).
List<Color> legendGradientColors(WidgetTester tester) {
  final container = tester.widget<Container>(key('legend-gradient'));
  final decoration = container.decoration! as BoxDecoration;
  return (decoration.gradient! as LinearGradient).colors;
}

/// The legend text currently shown in the HUD legend card.
String legendText(WidgetTester tester) =>
    tester.widget<Text>(key('legend-text')).data!;

/// Draws a small closed selection box around the projected centre-most point
/// of the currently rendered cloud (single-finger Capture polygon gesture).
/// Requires `selectionModeEnabled == true`. Returns the controller's selected
/// count after the gesture.
Future<int> drawSelectionBox(
  WidgetTester tester,
  TestApp app, {
  double half = 24.0,
}) async {
  final c = app.viewer;
  final center = Offset(c.viewerSize.width / 2, c.viewerSize.height / 2);
  Offset? target;
  var bestDistance = double.infinity;
  for (final p in c.renderedPoints) {
    final o = c.projectToScreen(p.position);
    if (o == null) continue;
    final d = (o - center).distanceSquared;
    if (d < bestDistance) {
      bestDistance = d;
      target = o;
    }
  }
  expect(target, isNotNull, reason: 'viewer must be painted before selecting');
  final t = target!;
  final corners = <Offset>[
    Offset(t.dx - half, t.dy - half),
    Offset(t.dx + half, t.dy - half),
    Offset(t.dx + half, t.dy + half),
    Offset(t.dx - half, t.dy + half),
    Offset(t.dx - half, t.dy - half),
  ];
  final g = await tester.startGesture(corners.first);
  await tester.pump();
  for (var cIdx = 1; cIdx < corners.length; cIdx++) {
    final from = corners[cIdx - 1];
    final to = corners[cIdx];
    for (var step = 1; step <= 10; step++) {
      await g.moveTo(Offset.lerp(from, to, step / 10)!);
      await tester.pump(const Duration(milliseconds: 12));
    }
  }
  await g.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return c.selectedCount;
}

/// Old removed UI labels that must never be visible again.
const List<String> kRemovedLabels = <String>[
  '合成演示',
  '连接雷达',
  '工程与分段',
  '质量记录',
  '运行诊断',
  '开源许可',
  '数据与工具',
  '查看合成演示',
  '连接并开始建图',
  '停止处理',
  '导出质量 JSONL',
  '导出 ZIP',
  '新建工程',
  '重跑录包',
  '打开点云',
  '复位',
];

void expectNoRemovedLabels() {
  for (final label in kRemovedLabels) {
    expect(
      find.text(label),
      findsNothing,
      reason: 'removed label visible: $label',
    );
  }
}

/// Old native-viewer keys that only exist in the removed 27-key VisualSettings
/// overlay / map view; none may be present any more.
const List<String> kOldViewerKeys = <String>[
  'toggle-visible',
  'toggle-invert',
  'toggle-legend',
  'toggle-trajectory',
  'toggle-trajectory-markers',
  'toggle-auto-range',
  'toggle-grid',
  'toggle-clip',
  'toggle-preview-paused',
  'mode-1',
  'mode-2',
  'palette-1',
  'background-3',
  'view-top',
  'clip-apply',
  'grid-z-apply',
  'map-fab',
  'fake-map',
  'tool-panel',
  'AndroidView',
];

void expectNoOldViewerKeys() {
  for (final k in kOldViewerKeys) {
    expect(key(k), findsNothing, reason: 'obsolete native-viewer widget: $k');
  }
}

/// Convenience: find the HUD legend card (or null).
Finder get legendCard => find.byType(LegendCard);
