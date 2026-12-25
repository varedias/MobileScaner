import 'dart:io';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/files/capture_style.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/ui/map_tools_panel.dart';
import 'package:pointtrail_flutter/ui/viewer_settings_page.dart';
import 'package:pointtrail_flutter/ui/widgets/overlay_panel.dart';
import 'package:pointtrail_flutter/ui/widgets/panel_widgets.dart';
import 'package:pointtrail_flutter/ui/widgets/pt_buttons.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';

const ValueKey<String> _displayKey = ValueKey<String>('pcd-viewer-display');
const ValueKey<String> _fitKey = ValueKey<String>('pcd-viewer-fit');
const ValueKey<String> _mapToolsKey = ValueKey<String>('pcd-viewer-map-tools');
const ValueKey<String> _mapToolsPanelKey = ValueKey<String>(
  'pcd-viewer-map-tools-panel',
);
const ValueKey<String> _displayPanelKey = ValueKey<String>(
  'pcd-viewer-display-panel',
);
const ValueKey<String> _backKey = ValueKey<String>('pcd-viewer-back');
const ValueKey<String> _errorKey = ValueKey<String>('pcd-viewer-error');
const ValueKey<String> _emptyKey = ValueKey<String>('pcd-viewer-empty');
const ValueKey<String> _retryKey = ValueKey<String>('pcd-viewer-retry');
const ValueKey<String> _overlayKey = ValueKey<String>(
  'pcd-viewer-overlay-panel',
);

/// 查看器加载完成的稳定标志：白色「数据概览」卡（有数据才出现）。
const ValueKey<String> _overviewKey = ValueKey<String>('pcd-viewer-overview');

/// v0.18 起查看器不再显示图例：此 key 必须始终找不到。
const ValueKey<String> _legendKey = ValueKey<String>('legend-card');

/// 生成一个最小的 ASCII PCD 文件内容；[points] 个点沿 x 轴等距排布。
String _asciiPcd({int points = 4}) {
  final buffer = StringBuffer()
    ..writeln('# .PCD v0.7 - Point Cloud Data file format')
    ..writeln('VERSION 0.7')
    ..writeln('FIELDS x y z')
    ..writeln('SIZE 4 4 4')
    ..writeln('TYPE F F F')
    ..writeln('COUNT 1 1 1')
    ..writeln('WIDTH $points')
    ..writeln('HEIGHT 1')
    ..writeln('VIEWPOINT 0 0 0 1 0 0 0')
    ..writeln('POINTS $points')
    ..writeln('DATA ascii');
  for (var i = 0; i < points; i++) {
    buffer.writeln(
      '${(i * 0.5).toStringAsFixed(2)} 0.00 ${(i % 3).toStringAsFixed(2)}',
    );
  }
  return buffer.toString();
}

/// 同步写文件：`testWidgets` 的 fake-async 区域内不能直接 await 真实 IO
///（需用 `tester.runAsync`），测试准备与断言统一使用同步文件 API。
File _writePcd(Directory dir, String name, {int points = 4}) {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  file.writeAsStringSync(_asciiPcd(points: points));
  return file;
}

/// 写一条沿 x 轴、间距 [step] 米的密集点列（默认 40 点 / 0.02 m）：用于验证
/// 「密度 = 体素间距」而非固定点数上限 —— 稀疏→超密时显示点数递增、源点不丢。
File _writeLinePcd(
  Directory dir,
  String name, {
  int count = 40,
  double step = 0.02,
}) {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  final buffer = StringBuffer()
    ..writeln('# .PCD v0.7 - Point Cloud Data file format')
    ..writeln('VERSION 0.7')
    ..writeln('FIELDS x y z')
    ..writeln('SIZE 4 4 4')
    ..writeln('TYPE F F F')
    ..writeln('COUNT 1 1 1')
    ..writeln('WIDTH $count')
    ..writeln('HEIGHT 1')
    ..writeln('VIEWPOINT 0 0 0 1 0 0 0')
    ..writeln('POINTS $count')
    ..writeln('DATA ascii');
  for (var i = 0; i < count; i++) {
    buffer.writeln('${(i * step).toStringAsFixed(3)} 0 0');
  }
  file.writeAsStringSync(buffer.toString());
  return file;
}

/// 轨迹侧车默认世界坐标（x, y, z）：4 个 tracked 点 + 1 个未跟踪行。
const List<List<double>> _kDefaultTrajectory = <List<double>>[
  <double>[0.0, 0.0, 0.0],
  <double>[1.0, 0.0, 0.0],
  <double>[1.5, 0.5, 0.0],
  <double>[2.0, 1.0, 0.0],
];

/// 写 PCD 对应的侧车轨迹 CSV：`<base>_trajectory.csv`（与 TaskController
/// 写出的原生轨迹同列：`scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,...`）。
///
/// [trackedPoints] 是被标记为 `tracked=1` 的有效世界坐标点；另写
/// [untrackedRows] 行 `tracked=0`（应被解析器忽略）。
File _writeTrajectorySidecar(
  Directory dir,
  String pcdName, {
  List<List<double>> trackedPoints = _kDefaultTrajectory,
  int untrackedRows = 1,
}) {
  final base = pcdName.toLowerCase().endsWith('.pcd')
      ? pcdName.substring(0, pcdName.length - 4)
      : pcdName;
  final file = File(
    '${dir.path}${Platform.pathSeparator}${base}_trajectory.csv',
  );
  final buffer = StringBuffer(
    'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms\n',
  );
  var t = 0.0;
  String row(int tracked, double x, double y, double z) {
    final line = '${t.toStringAsFixed(1)},$tracked,$x,$y,$z,0,0,0,1,0,10,2.5\n';
    t += 1.0;
    return line;
  }

  for (var i = 0; i < untrackedRows; i++) {
    buffer.write(row(0, 9.0, 9.0, 9.0));
  }
  for (final point in trackedPoints) {
    buffer.write(row(1, point[0], point[1], point[2]));
  }
  file.writeAsStringSync(buffer.toString());
  return file;
}

/// 0.25 新 15 列侧车的一行：位置 (x,y,z) + 姿态四元数 q（默认单位）+
/// 重力 g（默认世界 z 向下 (0, 0, -9.81) → viewer up = (0, 1, 0)）。
List<double> _poseRow(
  double x,
  double y,
  double z, {
  List<double>? q,
  List<double>? gravity,
}) => <double>[
  x,
  y,
  z,
  ...(q ?? const <double>[0, 0, 0, 1]),
  ...(gravity ?? const <double>[0, 0, -9.81]),
];

/// 写 0.25 的 15 列轨迹侧车（`...processing_ms,gx_mps2,gy_mps2,gz_mps2`）：
/// tracked=1 行带完整姿态 + 重力，[untrackedRows] 行 tracked=0（带 9,9,9 位置，
/// 应被解析器忽略）。旧的 12 列侧车由 [_writeTrajectorySidecar] 生成。
File _writePoseSidecar(
  Directory dir,
  String pcdName, {
  required List<List<double>> poses,
  int untrackedRows = 1,
}) {
  final base = pcdName.toLowerCase().endsWith('.pcd')
      ? pcdName.substring(0, pcdName.length - 4)
      : pcdName;
  final file = File(
    '${dir.path}${Platform.pathSeparator}${base}_trajectory.csv',
  );
  final buffer = StringBuffer(
    'scan_s,tracked,x_m,y_m,z_m,qx,qy,qz,qw,imu_gaps,matches,processing_ms,'
    'gx_mps2,gy_mps2,gz_mps2\n',
  );
  var t = 0.0;
  String row(int tracked, List<double> p) {
    final line =
        '${t.toStringAsFixed(1)},$tracked,${p[0]},${p[1]},${p[2]},'
        '${p[3]},${p[4]},${p[5]},${p[6]},0,10,2.5,${p[7]},${p[8]},${p[9]}\n';
    t += 1.0;
    return line;
  }

  for (var i = 0; i < untrackedRows; i++) {
    buffer.write(row(0, const <double>[9, 9, 9, 0, 0, 0, 1, 0, 0, -9.81]));
  }
  for (final p in poses) {
    buffer.write(row(1, p));
  }
  file.writeAsStringSync(buffer.toString());
  return file;
}

/// 轮询真实 IO + 重建，直到 [condition] 成立（最多约 3 秒）。
Future<bool> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
    if (condition()) return true;
  }
  return condition();
}

/// 让真实 IO 跑若干轮（用于确认「没有轨迹」这类否定断言前，侧车读取已完成）。
Future<void> _pumpReal(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 12)),
    );
    await tester.pump(const Duration(milliseconds: 12));
  }
}

/// 暖金色轨迹折线 / 最新位姿标记的图元统计。
///
/// `buildFigures()` 返回的每个图元都包在 `TransformModifier3D`（pivot 平移）
/// 里，这里先解包出真正的 Line3D / Point3D 再统计：
///  * `pathLines` = 暖金 `#FFFFB300` 的轨迹折线段数（N 点 → N-1 段）；
///  * `markers` = 亮金 `#FFFFE082` 的最新位姿标记数；
///  * `axisLines` = 其余线段（X 红 / Y 绿 / Z 蓝坐标轴）。
({int pathLines, int markers, int axisLines}) _trajectoryFigures(
  PointCloudViewerController controller,
) {
  final inner = controller
      .buildFigures()
      .map((figure) => figure is Modifier3D ? figure.figure : figure)
      .toList(growable: false);
  final lines = inner.whereType<Line3D>().toList(growable: false);
  return (
    pathLines: lines.where((l) => l.color == const Color(0xFFFFB300)).length,
    markers: inner
        .whereType<Point3D>()
        .where((p) => p.color == const Color(0xFFFFE082))
        .length,
    axisLines: lines.where((l) => l.color != const Color(0xFFFFB300)).length,
  );
}

/// 横屏真机逻辑尺寸 800×360（对应 2400×1080 @3x）。
void _setSurface(WidgetTester tester, {Size size = const Size(800, 360)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _wrap(Widget home, {double textScale = 1.0}) {
  return MaterialApp(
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
}

/// 等待真实文件 IO + 解析完成（`runAsync` 让出真实事件循环）。
Future<void> _waitForOutcome(WidgetTester tester) async {
  for (var i = 0; i < 80; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
    final done =
        find.byKey(_overviewKey).evaluate().isNotEmpty ||
        find.byKey(_errorKey).evaluate().isNotEmpty ||
        find.byKey(_emptyKey).evaluate().isNotEmpty;
    if (done) {
      await tester.pump(const Duration(milliseconds: 30));
      return;
    }
  }
  fail('点云加载在 800ms 内未完成');
}

/// 打开「显示设置」浮窗（`显示` 工具）：只含显示控制 + 密度 + 恢复默认。
Future<void> _openOverlay(WidgetTester tester) async {
  await tester.tap(find.byKey(_displayKey));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 340));
  expect(find.byKey(_overlayKey), findsOneWidget);
  expect(find.byKey(_displayPanelKey), findsOneWidget);
  expect(find.byKey(_mapToolsPanelKey), findsNothing);
}

/// 打开「地图工具」浮窗（`工具` 工具）：自由选区 / 旋转中心 / 重新加载 /
/// 数据概览。
Future<void> _openMapTools(WidgetTester tester) async {
  await tester.tap(find.byKey(_mapToolsKey));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 340));
  expect(find.byKey(_overlayKey), findsOneWidget);
  expect(find.byKey(_mapToolsPanelKey), findsOneWidget);
  expect(find.byKey(_displayPanelKey), findsNothing);
  expect(find.text('地图工具'), findsOneWidget);
}

/// 让 SnackBar 的自动关闭计时器走完（含排队中的后续 SnackBar），避免测试
/// 结束时仍有 pending timer，或 toast 遮挡底部工具导致点击落空。
Future<void> _flushSnackBars(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    if (find.byType(SnackBar).evaluate().isEmpty) break;
  }
}

/// 离画布中心最近的非原点点在**画布局部坐标**中的投影（用于选旋转中心 /
/// 定位选区）。`projectToScreen` 返回的是查看器内部坐标；手势需加画布偏移。
Offset? _nearestNonOriginScreen(PointCloudViewerController controller) {
  final center = Offset(
    controller.viewerSize.width / 2,
    controller.viewerSize.height / 2,
  );
  Offset? nearest;
  var best = double.infinity;
  for (final p in controller.renderedPoints) {
    if (p.position.length < 0.05) continue;
    final screen = controller.projectToScreen(p.position);
    if (screen == null) continue;
    final d = (screen - center).distanceSquared;
    if (d < best) {
      best = d;
      nearest = screen;
    }
  }
  return nearest;
}

/// 在画布上以靠近中心的投影点为目标，单指画一个闭合矩形选区并抬手
/// （驱动控制器的 `_finishSelection` 自动筛选）。矩形落在左 / 中安全区，
/// 避开右下工具、左下分析条（bottom 60 起）与底部 SnackBar。
Future<void> _drawSelectionRect(
  WidgetTester tester,
  PointCloudViewerController controller,
) async {
  final local = _nearestNonOriginScreen(controller);
  expect(local, isNotNull, reason: '需要一个可投影的非原点点来定位选区');
  final canvas = tester.getRect(find.byType(PointCloudViewer));
  final target = canvas.topLeft + local!;
  const half = 42.0;
  final cx = target.dx
      .clamp(canvas.left + half + 12, canvas.right - half - 12)
      .toDouble();
  final cy = target.dy
      .clamp(canvas.top + half + 12, canvas.bottom - half - 110)
      .toDouble();
  final corners = <Offset>[
    Offset(cx - half, cy - half),
    Offset(cx + half, cy - half),
    Offset(cx + half, cy + half),
    Offset(cx - half, cy + half),
    Offset(cx - half, cy - half),
  ];
  final gesture = await tester.startGesture(corners.first);
  for (var i = 1; i < corners.length; i++) {
    await gesture.moveTo(corners[i]);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 80));
}

/// 点显示面板内的控件（按需在面板滚动区内滚动到可见再点）。
Future<void> _tapPanelKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey<String>(key));
  expect(finder, findsOneWidget, reason: 'missing panel key $key');
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 120));
}

/// 横屏右侧面板：左侧未被遮挡的画布点按坐标（800×360 布局）。
const Offset _mapTap = Offset(120, 235);

Future<void> _waitOverlayClosed(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
  expect(find.byKey(_overlayKey), findsNothing);
}

void main() {
  late Directory sandbox;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pt_pcd_viewer_');
  });

  tearDown(() async {
    // Windows 上刚读完的文件可能被扫描 / 异步收尾短暂占用：重试删除。
    for (var i = 0; i < 20; i++) {
      try {
        if (await sandbox.exists()) await sandbox.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  testWidgets('Capture 布局：白色顶栏（返回+文件名）/ 数据概览卡 / 黑色画布 / 右下常驻工具簇；无图例，默认距离着色', (
    tester,
  ) async {
    final file = _writePcd(sandbox, 'demo.pcd', points: 4);
    final size = file.lengthSync();
    _setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildPointTrailTheme(),
        home: PcdViewerPage(filePath: file.path, fileName: 'demo.pcd'),
      ),
    );
    await tester.pump();
    await _waitForOutcome(tester);

    expect(find.byType(PcdViewerPage), findsOneWidget);
    expect(find.byType(PointCloudViewer), findsOneWidget);
    expect(find.byKey(_overviewKey), findsOneWidget);
    expect(find.byKey(_errorKey), findsNothing);
    expect(find.byKey(_emptyKey), findsNothing);
    // 查看器不显示任何图例（LegendCard 已删除；legend-card / legend-text 均不存在），
    // 画布中心保持干净。
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('capture-viewer-canvas')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 顶栏：仅返回箭头 + 文件名；顶栏不再有 适配 / 显示 图标。
    expect(find.text('demo.pcd'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-title')))
          .data,
      'demo.pcd',
    );
    expect(find.byKey(_backKey), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-fit-top')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-display-top')),
      findsNothing,
    );

    // 白色数据概览卡：数据概览 + 原始 / 显示。
    expect(find.text('数据概览'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
          .data,
      '原始: 4 · 显示: 4',
    );
    // 默认折叠：不展示渲染 / 大小 / 格式等事实。
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
      findsNothing,
    );

    // 右下角常驻工具簇：适配 · 工具 · 显示 · 全屏 四枚直接可见，无需先开菜单
    // 或面板。v0.21 起查看器移除「分享」按钮（文件分享保留在「文件」页）。
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.textContaining('近 '), findsNothing);
    expect(find.textContaining('远 '), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-share')),
      findsNothing,
    );
    expect(find.text('分享'), findsNothing);
    const toolKeys = <String>[
      'pcd-viewer-fit',
      'pcd-viewer-map-tools',
      'pcd-viewer-display',
      'pcd-viewer-fullscreen',
    ];
    for (final key in toolKeys) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget, reason: key);
      final rect = tester.getRect(finder);
      // 四个工具都在右下角（800×360 屏幕内、y 超过中线、x 在右半屏）。
      expect(rect.right, lessThanOrEqualTo(800), reason: '$key right');
      expect(rect.bottom, lessThanOrEqualTo(360), reason: '$key bottom');
      expect(rect.left, greaterThan(340), reason: '$key left');
      expect(rect.top, greaterThan(250), reason: '$key top');
    }
    // 右下工具簇只有 4 个按钮（适配 / 工具 / 显示 / 全屏），没有分享。
    expect(find.byType(CapturePillButton), findsNWidgets(4));
    expect(find.text('适配'), findsOneWidget);
    expect(find.text('工具'), findsOneWidget);
    expect(find.text('显示'), findsOneWidget);
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);
    // 工具 / 显示 为主色蓝胶囊；适配 / 全屏为白底。
    final toolsMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(_mapToolsKey),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(toolsMaterial.color, const Color(0xFF005B8F));
    // 工具为白 / 蓝 Capture 胶囊：显示=蓝底，其余白底。
    final displayMaterial = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(_displayKey),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(displayMaterial.color, const Color(0xFF005B8F));
    final fitMaterial = tester.widget<Material>(
      find
          .descendant(of: find.byKey(_fitKey), matching: find.byType(Material))
          .first,
    );
    expect(fitMaterial.color, const Color(0xFFFFFFFF));

    // v0.25 左下角分析条：聚焦 / 热力；无「回到设备视角」（无侧车 / 无位姿）；
    // 位于右下四工具行上方，不与工具重叠，不显示百分比。
    expect(
      find.byKey(const ValueKey<String>('viewer-analysis-bar')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-focus-toggle')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-return-device-view')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-coverage-legend')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-focus-status')),
      findsNothing,
    );
    final analysisRect = tester.getRect(
      find.byKey(const ValueKey<String>('viewer-analysis-bar')),
    );
    expect(analysisRect.left, greaterThanOrEqualTo(0));
    expect(analysisRect.right, lessThanOrEqualTo(800));
    expect(analysisRect.bottom, lessThanOrEqualTo(360));
    for (final key in toolKeys) {
      final toolRect = tester.getRect(find.byKey(ValueKey<String>(key)));
      expect(
        analysisRect.bottom,
        lessThanOrEqualTo(toolRect.top),
        reason: '分析条不应与 $key 重叠',
      );
    }
    expect(find.textContaining('%'), findsNothing);

    // 黑色画布在白色概览卡下方。
    final viewer = tester.widget<PointCloudViewer>(
      find.byType(PointCloudViewer),
    );
    expect(viewer.controller.hasData, isTrue);
    expect(viewer.controller.sourcePointCount, 4);
    expect(viewer.controller.displayPointCount, 4);
    expect(viewer.controller.renderedPointCount, greaterThan(0));
    expect(viewer.controller.dataType, 'ascii');
    // v0.17：查看器首次加载即按默认放大 kViewerDefaultUserScale（3.0×）显示，
    // 不再是旧的 1.0× —— 用户希望打开 PCD 时细节更大、无需先手动放大。
    expect(viewer.controller.userScale, kViewerDefaultUserScale);
    expect(kViewerDefaultUserScale, greaterThan(1.0));

    // 数据概览展开：渲染 / 大小 / 格式 / 旋转中心（数值准确，无说明文案）。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
          )
          .data,
      '4',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-size')),
          )
          .data,
      formatBytes(size),
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-format')),
          )
          .data,
      'ASCII',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-pivot')),
          )
          .data,
      isNotEmpty,
    );
    // 着色事实：v0.19 默认恢复为距离着色（彩虹）；仍不显示近 / 远距离标签或图例。
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '距离着色',
    );
    expect(find.textContaining('近 '), findsNothing);
    expect(find.textContaining('远 '), findsNothing);
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    // 再点折叠。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('fileName 省略时取路径最后一段', (tester) async {
    final file = _writePcd(sandbox, 'L_20261224_140831_H.pcd');
    _setSurface(tester);
    await tester.pumpWidget(_wrap(PcdViewerPage(filePath: file.path)));
    await tester.pump();
    await _waitForOutcome(tester);
    expect(find.text('L_20261224_140831_H.pcd'), findsOneWidget);
  });

  testWidgets(
    '显示设置面板（只含显示控制）：右侧停靠；点云显示（含透视投影开关）/ 密度（默认超密）/ 恢复默认；不含选区 / 旋转中心 / 数据概览；点空白画布 / 面板返回 / 关闭 / 系统返回 / 顶栏返回都会关闭面板',
    (tester) async {
      final file = _writePcd(sandbox, 'demo.pcd', points: 8);
      _setSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildPointTrailTheme(),
          home: PcdViewerPage(filePath: file.path),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(find.byKey(_overviewKey), findsOneWidget);

      // 1) 打开「显示」：OverlayPanel + ViewerSettingsPanel(includeMapTools: false)。
      await _openOverlay(tester);
      expect(find.byType(OverlayPanel), findsOneWidget);
      expect(find.byType(ViewerSettingsPanel), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsNothing);
      expect(find.text('显示设置'), findsOneWidget);
      expect(find.text('地图工具'), findsNothing);
      expect(find.byType(PointCloudViewer), findsOneWidget);
      // 显示控制保留：点大小 / 着色（3 种）/ 背景 / 坐标轴 / 轨迹 / 密度 / 恢复默认。
      expect(find.text('点大小'), findsOneWidget);
      expect(find.text('着色方式'), findsOneWidget);
      expect(find.text('背景'), findsOneWidget);
      expect(find.text('坐标轴'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-color-height')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-color-flat')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-color-distance')),
        findsOneWidget,
      );
      expect(find.text('距离着色'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-bg-deepBlue')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-axes')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-trajectory')),
        findsOneWidget,
      );
      // v0.24：点云显示区新增「透视投影」开关（默认关 = 正交，边界更清晰）。
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
        findsOneWidget,
      );
      expect(find.text('透视投影'), findsOneWidget);
      expect(find.text('正交'), findsOneWidget);
      expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
      expect(find.text('透视'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-defaults')),
        findsOneWidget,
      );
      expect(find.text('点云密度'), findsOneWidget);
      for (final density in const <String>[
        'sparse',
        'standard',
        'dense',
        'ultra',
      ]) {
        expect(
          find.byKey(ValueKey<String>('viewer-density-$density')),
          findsOneWidget,
        );
      }
      // v0.24：默认选中最高档「超密 0.08m」。
      expect(
        tester
            .widget<PtChoiceChip>(
              find.byKey(const ValueKey<String>('viewer-density-ultra')),
            )
            .selected,
        isTrue,
      );
      expect(find.text('超密 0.08m'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-budget-25000')),
        findsNothing,
      );
      expect(find.byKey(_legendKey), findsNothing);
      expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
      // v0.22：地图操作已移出「显示」→ 选区 / 旋转中心 / 数据概览均不在。
      for (final moved in const <String>[
        'viewer-selection-toggle',
        'viewer-selection-clear',
        'viewer-selection-summary',
        'viewer-reset-pivot',
        'viewer-info-source',
        'viewer-info-display',
        'viewer-info-render',
        'viewer-info-pivot',
      ]) {
        expect(
          find.byKey(ValueKey<String>(moved)),
          findsNothing,
          reason: '显示设置不应包含 $moved',
        );
      }
      expect(find.text('自由选区'), findsNothing);
      expect(find.text('旋转中心归零'), findsNothing);
      expect(find.text('开始选区'), findsNothing);
      // 「数据概览」只剩页面顶部卡片（浮窗内不再有同名 section）。
      expect(find.text('数据概览'), findsOneWidget);
      // 面板打开时右下工具暂时让位给面板，关闭后恢复。
      expect(find.byKey(_fitKey), findsNothing);
      expect(find.byKey(_mapToolsKey), findsNothing);
      // 面板停靠在右侧（横屏），不覆盖左侧画布。
      final panelRect = tester.getRect(find.byKey(_overlayKey));
      expect(panelRect.right, greaterThan(700));
      expect(panelRect.left, greaterThan(300));
      expect(panelRect.height, greaterThan(300));
      expect(tester.takeException(), isNull);

      // 2) 点击未被面板遮挡的画布 → 关闭。
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(find.byType(ViewerSettingsPanel), findsNothing);
      expect(find.byKey(_overviewKey), findsOneWidget);
      expect(find.byType(PcdViewerPage), findsOneWidget);
      // 面板关闭后右下工具簇恢复可见（适配 · 工具 · 显示 · 全屏）。
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
      }
      expect(tester.takeException(), isNull);

      // 3) 面板自己的返回按钮 → 关闭。
      await _openOverlay(tester);
      await tester.tap(find.byKey(const ValueKey<String>('overlay-back')));
      await _waitOverlayClosed(tester);
      expect(find.byType(PcdViewerPage), findsOneWidget);

      // 4) 系统返回键：先关面板，不退出页面。
      await _openOverlay(tester);
      await tester.binding.handlePopRoute();
      await _waitOverlayClosed(tester);
      expect(find.byType(PcdViewerPage), findsOneWidget);
      expect(find.byType(PointCloudViewer), findsOneWidget);

      // 5) 关闭按钮同样有效。
      await _openOverlay(tester);
      await tester.tap(find.byKey(const ValueKey<String>('overlay-close')));
      await _waitOverlayClosed(tester);
      expect(find.byType(PcdViewerPage), findsOneWidget);

      // 6) 面板打开时，顶栏返回箭头先关面板（不退出页面）。
      await _openOverlay(tester);
      await tester.tap(find.byKey(_backKey));
      await _waitOverlayClosed(tester);
      expect(find.byType(PcdViewerPage), findsOneWidget);
    },
  );

  testWidgets('注入控制器：修改着色 / 背景立即生效，适配复位相机与旋转中心，外部控制器不被 dispose', (
    tester,
  ) async {
    final file = _writePcd(sandbox, 'demo.pcd', points: 6);
    final controller = PointCloudViewerController();
    addTearDown(controller.dispose);
    _setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildPointTrailTheme(),
        home: PcdViewerPage(
          filePath: file.path,
          fileName: 'demo.pcd',
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await _waitForOutcome(tester);
    expect(controller.hasData, isTrue);
    expect(controller.sourcePointCount, 6);
    expect(find.byType(PointCloudViewer), findsOneWidget);
    // 首次加载 → 默认放大 3.0×，相机其余参数为 Capture 默认。
    expect(controller.userScale, kViewerDefaultUserScale);
    expect(controller.userScale, greaterThan(1.0));
    expect(controller.rotationX, kViewerInitialRotationX);
    expect(controller.rotationY, kViewerInitialRotationY);
    expect(controller.translation, Offset.zero);

    // v0.19：默认仍为距离着色（彩虹）；v0.25 新增第 4 种「相机距离」
    // （顺序：distance, height, flat, cameraDistance）。
    expect(controller.settings.colorMode, ViewerColorMode.distance);
    expect(ViewerColorMode.values, <ViewerColorMode>[
      ViewerColorMode.distance,
      ViewerColorMode.height,
      ViewerColorMode.flat,
      ViewerColorMode.cameraDistance,
    ]);

    // 打开面板：四个着色选项都在，默认选中距离着色。
    await _openOverlay(tester);
    expect(
      find.byKey(const ValueKey<String>('viewer-color-distance')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-height')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-flat')),
      findsOneWidget,
    );
    // v0.25：显示浮窗由枚举自动生成第 4 个芯片「相机距离」；默认选中距离着色。
    expect(
      find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
      findsOneWidget,
    );
    expect(find.text('相机距离'), findsOneWidget);
    expect(
      tester
          .widget<PtChoiceChip>(
            find.byKey(const ValueKey<String>('viewer-color-distance')),
          )
          .selected,
      isTrue,
    );
    expect(find.text('距离着色'), findsOneWidget);

    // 切到单色 → 立即生效；关闭面板后概览「着色」事实同步为 单色，且不出现图例。
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-flat')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.flat);
    await tester.tapAt(_mapTap);
    await _waitOverlayClosed(tester);
    expect(find.byKey(_legendKey), findsNothing, reason: '图例保持移除');
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '单色',
    );

    // 再切到高度着色 → 概览事实 高度着色；切回距离着色（默认）→ 概览事实 距离着色。
    await _openOverlay(tester);
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-height')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.height);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '高度着色',
    );
    // v0.25「相机距离」：切换立即生效；概览事实 = 相机距离；不出现图例 /
    // 百分比；显示浮窗仍不含工具按钮（不改变地图工具归属）。
    await tester.tap(
      find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.cameraDistance);
    expect(
      tester
          .widget<PtChoiceChip>(
            find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
          )
          .selected,
      isTrue,
    );
    expect(find.byKey(_legendKey), findsNothing, reason: '图例仍保持移除');
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    expect(find.textContaining('%'), findsNothing, reason: '无百分比');
    expect(find.byKey(_mapToolsKey), findsNothing);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '相机距离',
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('viewer-color-distance')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.distance);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '距离着色',
    );
    // 设深蓝背景（距离着色 + 深蓝组合下画布仍无图例 / 近远标签）。
    await tester.tap(find.byKey(const ValueKey<String>('viewer-bg-deepBlue')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.background, ViewerBackground.deepBlue);
    expect(find.byKey(_overlayKey), findsOneWidget);
    await tester.tapAt(_mapTap);
    await _waitOverlayClosed(tester);
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    expect(find.textContaining('近 '), findsNothing);
    expect(find.textContaining('远 '), findsNothing);
    // 收起概览，恢复后续相机 / 适配断言使用的布局。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();

    // 移动相机与旋转中心 → 浮动「适配」复位（Capture 默认视角）。
    controller.camera.update(
      rotationX: 33,
      rotationY: 210,
      translation: const Offset(7, -3),
      userScale: 2.0,
    );
    final center = Offset(
      controller.viewerSize.width / 2,
      controller.viewerSize.height / 2,
    );
    Offset? nearest;
    var best = double.infinity;
    for (final point in controller.renderedPoints) {
      // 原点处的点被选为旋转中心时 pivot 仍为 (0,0,0)；排除它，确保验证到非零 pivot。
      if (point.position.length < 0.1) continue;
      final screen = controller.projectToScreen(point.position);
      if (screen == null) continue;
      final d = (screen - center).distanceSquared;
      if (d < best) {
        best = d;
        nearest = screen;
      }
    }
    expect(nearest, isNotNull);
    controller.pickPivotAt(nearest!);
    await tester.pump();
    expect(controller.pivotViewer.length, greaterThan(0));

    await tester.tap(find.byKey(_fitKey));
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.rotationX, kViewerInitialRotationX);
    expect(controller.rotationY, kViewerInitialRotationY);
    expect(controller.rotationZ, 0);
    expect(controller.translation, Offset.zero);
    // 适配 → 回到新的默认放大 3.0×（不是旧的 1.0×）。
    expect(controller.userScale, kViewerDefaultUserScale);
    expect(controller.userScale, greaterThan(1.0));
    expect(controller.pivotViewer.length, 0);
    expect(controller.hasData, isTrue);
    expect(find.byType(PcdViewerPage), findsOneWidget);
  });

  testWidgets(
    'v0.17 默认放大：加载即 3.0×（> 旧默认 1.0）；手动缩放后适配 / resetView 回到 kViewerDefaultUserScale',
    (tester) async {
      final file = _writePcd(sandbox, 'zoom.pcd', points: 6);
      final controller = PointCloudViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildPointTrailTheme(),
          home: PcdViewerPage(
            filePath: file.path,
            fileName: 'zoom.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);

      // 首次加载：默认 userScale = 3.0，明显大于旧默认 1.0。
      expect(kViewerDefaultUserScale, 3.0);
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.userScale, greaterThan(1.0));
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.rotationY, kViewerInitialRotationY);
      expect(controller.rotationZ, 0);
      expect(controller.translation, Offset.zero);
      expect(controller.pivotViewer.length, 0);

      // 手动放大到 7.5× 并移动相机 / 旋转中心 → 点右下「适配」。
      controller.camera.update(
        rotationX: 25,
        rotationY: 150,
        translation: const Offset(10, -6),
        userScale: 7.5,
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(controller.userScale, 7.5);
      await tester.tap(find.byKey(_fitKey));
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.userScale, isNot(1.0));
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.rotationY, kViewerInitialRotationY);
      expect(controller.rotationZ, 0);
      expect(controller.translation, Offset.zero);
      expect(controller.pivotViewer.length, 0);
      expect(controller.hasData, isTrue, reason: '适配只重置相机，不清空点云');
      expect(find.byKey(_overviewKey), findsOneWidget);

      // 控制器 resetView（适配 / 复位共用的入口）同样回到 3.0×。
      controller.camera.update(userScale: 5.0, rotationX: 40, rotationY: 80);
      await tester.pump(const Duration(milliseconds: 60));
      expect(controller.userScale, 5.0);
      controller.resetView();
      await tester.pump(const Duration(milliseconds: 60));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.rotationY, kViewerInitialRotationY);
      expect(controller.translation, Offset.zero);
    },
  );

  testWidgets('文件缺失：浅色错误状态 + 重试；补上文件后重试成功加载', (tester) async {
    final missing = File('${sandbox.path}${Platform.pathSeparator}missing.pcd');
    _setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildPointTrailTheme(),
        home: PcdViewerPage(filePath: missing.path, fileName: 'missing.pcd'),
      ),
    );
    await tester.pump();
    await _waitForOutcome(tester);

    expect(find.byKey(_errorKey), findsOneWidget);
    expect(find.text('加载失败'), findsOneWidget);
    expect(find.textContaining('文件不存在'), findsOneWidget);
    expect(find.byKey(_retryKey), findsOneWidget);
    expect(find.byType(PointCloudViewer), findsOneWidget);
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(_displayKey), findsNothing, reason: '无数据时不显示显示设置入口');
    expect(find.byKey(_fitKey), findsNothing);
    // 概览卡在无数据时隐藏。
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-overview')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    // 补上 PCD 与其轨迹侧车后重试 → 成功加载点云并读取轨迹（重试同样走侧车逻辑）。
    missing.writeAsStringSync(_asciiPcd(points: 3));
    _writeTrajectorySidecar(
      sandbox,
      'missing.pcd',
      trackedPoints: const <List<double>>[
        <double>[0.0, 0.0, 0.0],
        <double>[0.5, 0.0, 0.0],
        <double>[1.0, 0.0, 0.0],
      ],
    );
    await tester.tap(find.byKey(_retryKey));
    await tester.pump();
    await _waitForOutcome(tester);
    expect(find.byKey(_errorKey), findsNothing);
    expect(find.byKey(_overviewKey), findsOneWidget);
    expect(find.byKey(_displayKey), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
          .data,
      '原始: 3 · 显示: 3',
    );
    final viewer = tester.widget<PointCloudViewer>(
      find.byType(PointCloudViewer),
    );
    expect(viewer.controller.hasData, isTrue);
    expect(viewer.controller.sourcePointCount, 3);

    // 重试后侧车轨迹被加载：3 点；展开概览出现「轨迹 3 点」；仍无图例。
    final trajLoaded = await _waitFor(
      tester,
      () => viewer.controller.hasTrajectory,
    );
    expect(trajLoaded, isTrue);
    expect(viewer.controller.trajectoryPointCount, 3);
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
          )
          .data,
      '3 点',
    );
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('空 PCD（POINTS 0）：显示「点云为空」而非崩溃，返回按钮可退出', (tester) async {
    final empty = File('${sandbox.path}${Platform.pathSeparator}empty.pcd');
    empty.writeAsStringSync(_asciiPcd(points: 0));
    _setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildPointTrailTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey<String>('open-empty'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PcdViewerPage(
                      filePath: empty.path,
                      fileName: 'empty.pcd',
                    ),
                  ),
                ),
                child: const Text('打开空点云'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-empty')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await _waitForOutcome(tester);

    expect(find.byKey(_emptyKey), findsOneWidget);
    expect(find.text('点云为空'), findsOneWidget);
    expect(find.byKey(_errorKey), findsNothing);
    expect(find.byKey(_legendKey), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-empty-back')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PcdViewerPage), findsNothing);
    expect(find.text('打开空点云'), findsOneWidget);
  });

  testWidgets('顶栏返回与系统返回：面板关闭时退出页面；外部注入的控制器保持可用', (tester) async {
    final file = _writePcd(sandbox, 'demo.pcd');
    final controller = PointCloudViewerController();
    addTearDown(controller.dispose);
    _setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildPointTrailTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey<String>('open-viewer'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PcdViewerPage(
                      filePath: file.path,
                      fileName: 'demo.pcd',
                      controller: controller,
                    ),
                  ),
                ),
                child: const Text('打开查看器'),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> open() async {
      await tester.tap(find.byKey(const ValueKey<String>('open-viewer')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await _waitForOutcome(tester);
      expect(find.byType(PcdViewerPage), findsOneWidget);
    }

    // 顶栏返回。
    await open();
    await tester.tap(find.byKey(_backKey));
    await tester.pumpAndSettle();
    expect(find.byType(PcdViewerPage), findsNothing);
    expect(find.text('打开查看器'), findsOneWidget);
    expect(controller.hasData, isTrue, reason: '外部控制器不应被页面 dispose');

    // 系统返回（无面板）。
    await open();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PcdViewerPage), findsNothing);
    expect(find.text('打开查看器'), findsOneWidget);
    expect(controller.hasData, isTrue);
  });

  testWidgets(
    '800×360 + 1.3× 字体：概览展开 / 显示浮窗滚动到恢复默认 / 工具浮窗滚动到数据概览均不溢出，点画布可关闭面板',
    (tester) async {
      final file = _writePcd(sandbox, 'demo.pcd', points: 8);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(filePath: file.path, fileName: 'demo.pcd'),
          textScale: 1.3,
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(_overviewKey), findsOneWidget);

      // 概览展开后事实自动换行。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('数据概览'), findsOneWidget);

      // 显示浮窗（1.3×）：滚动到末尾的「恢复默认」不溢出；不含地图操作。
      await _openOverlay(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(ViewerSettingsPanel), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsNothing);

      final displayScrollable = find.descendant(
        of: find.byKey(const ValueKey<String>('viewer-settings-scroll')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('viewer-reset-defaults')),
        140,
        scrollable: displayScrollable.first,
        maxScrolls: 30,
      );
      await tester.pump();
      expect(find.text('恢复默认'), findsOneWidget);
      expect(find.text('点云密度'), findsOneWidget);
      // v0.24：1.3× 下显示浮窗滚到底仍包含「透视投影」行（默认正交 / 关）。
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
        findsOneWidget,
      );
      expect(find.text('透视投影'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-toggle')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-info-source')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      // 面板打开时点左侧未被遮挡的画布仍可关闭。
      await tester.tapAt(const Offset(100, 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(_overlayKey), findsNothing);
      expect(tester.takeException(), isNull);

      // 工具浮窗（1.3×）：滚动到末尾的「数据概览」不溢出，选区 / 旋转中心可达。
      await _openMapTools(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-pivot')),
        findsOneWidget,
      );
      final toolsScrollable = find.descendant(
        of: find.byKey(const ValueKey<String>('map-tools-scroll')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('原始点数'),
        140,
        scrollable: toolsScrollable.first,
        maxScrolls: 30,
      );
      await tester.pump();
      expect(find.text('原始点数'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-info-source')),
        findsOneWidget,
      );
      expect(find.text('旋转中心归零'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 工具浮窗同样可点左侧画布关闭。
      await tester.tapAt(const Offset(100, 250));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(_overlayKey), findsNothing);
      expect(find.byKey(_mapToolsKey), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 1.3× 字体 + 全屏：顶栏 / 概览隐藏，四枚工具仍在右下、不溢出；退出恢复。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      expect(find.byKey(_overviewKey), findsNothing);
      expect(find.byKey(_backKey), findsNothing);
      expect(find.text('退出全屏'), findsOneWidget);
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey<String>(key)));
        expect(rect.right, lessThanOrEqualTo(800), reason: '$key right @1.3x');
        expect(
          rect.bottom,
          lessThanOrEqualTo(360),
          reason: '$key bottom @1.3x',
        );
        expect(rect.left, greaterThan(340), reason: '$key left @1.3x');
        expect(rect.top, greaterThan(230), reason: '$key top @1.3x');
      }
      // v0.25：1.3× 全屏下左下分析条也在（聚焦 / 热力），位于工具行上方；
      // 展开「热力（无侧车 → 无法判断）」+ 聚焦状态卡后仍不溢出、不重叠。
      final analysisFinder = find.byKey(
        const ValueKey<String>('viewer-analysis-bar'),
      );
      expect(analysisFinder, findsOneWidget);
      final toolTop = tester.getRect(find.byKey(_fitKey)).top;
      final a0 = tester.getRect(analysisFinder);
      expect(a0.left, greaterThanOrEqualTo(0));
      expect(a0.right, lessThanOrEqualTo(800));
      expect(a0.bottom, lessThanOrEqualTo(toolTop));
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-focus-toggle')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-status')),
        findsOneWidget,
      );
      expect(find.textContaining('%'), findsNothing);
      final a1 = tester.getRect(analysisFinder);
      expect(a1.left, greaterThanOrEqualTo(0), reason: '分析条 left @1.3x');
      expect(a1.right, lessThanOrEqualTo(800), reason: '分析条 right @1.3x');
      expect(a1.top, greaterThanOrEqualTo(0), reason: '分析条 top @1.3x');
      expect(
        a1.bottom,
        lessThanOrEqualTo(toolTop),
        reason: '加高后分析条仍不与工具重叠 @1.3x',
      );
      expect(tester.takeException(), isNull);
      // 收起分析叠层（退出聚焦 + 关热力），恢复后续断言。
      await tester.tap(find.byKey(const ValueKey<String>('viewer-focus-exit')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-status')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsNothing,
      );
      expect(find.byKey(_legendKey), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(_overviewKey), findsOneWidget);
      expect(find.byKey(_backKey), findsOneWidget);
      expect(find.text('全屏'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('全屏：隐藏顶栏与数据概览、黑色画布铺满整屏、右下工具仍在；退出全屏恢复且不重新加载 / 状态保留', (
    tester,
  ) async {
    final file = _writePcd(sandbox, 'full.pcd', points: 6);
    final controller = _CountingViewerController();
    addTearDown(controller.dispose);
    _setSurface(tester);
    await tester.pumpWidget(
      _wrap(
        PcdViewerPage(
          filePath: file.path,
          fileName: 'full.pcd',
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await _waitForOutcome(tester);
    expect(controller.loads, 1, reason: '初始只加载一次');

    // 改相机 / 放大到 5.5× / 选一个非原点旋转中心，进入全屏后必须原样保留。
    controller.camera.update(
      rotationX: 21,
      rotationY: 123,
      translation: const Offset(9, -5),
      userScale: 5.5,
    );
    final center = Offset(
      controller.viewerSize.width / 2,
      controller.viewerSize.height / 2,
    );
    Offset? nearest;
    var best = double.infinity;
    for (final point in controller.renderedPoints) {
      if (point.position.length < 0.1) continue;
      final screen = controller.projectToScreen(point.position);
      if (screen == null) continue;
      final d = (screen - center).distanceSquared;
      if (d < best) {
        best = d;
        nearest = screen;
      }
    }
    expect(nearest, isNotNull);
    controller.pickPivotAt(nearest!);
    await tester.pump();
    expect(controller.pivotViewer.length, greaterThan(0));

    // 窗口模式：顶栏 + 概览 + 画布（从顶栏下方开始）；工具簇直接可见。
    expect(find.byKey(_backKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-title')),
      findsOneWidget,
    );
    expect(find.byKey(_overviewKey), findsOneWidget);
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);
    final windowedRect = tester.getRect(find.byType(PointCloudViewer));
    expect(windowedRect.top, greaterThan(0));
    expect(windowedRect.height, lessThan(360));
    // 记录窗口模式下渲染画布的 painter 实例：进出全屏应复用同一个 State / 绘制器。
    final painterBefore = tester
        .widget<CustomPaint>(
          find.byKey(const ValueKey<String>('capture-scene')),
        )
        .painter;
    expect(painterBefore, isNotNull);
    for (final key in const <String>[
      'pcd-viewer-fit',
      'pcd-viewer-map-tools',
      'pcd-viewer-display',
      'pcd-viewer-fullscreen',
    ]) {
      expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
    }

    // 进入全屏：顶栏与概览全部隐藏，黑色画布铺满 800×360。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(_backKey), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-title')),
      findsNothing,
    );
    expect(find.byKey(_overviewKey), findsNothing);
    expect(find.text('数据概览'), findsNothing);
    expect(find.text('full.pcd'), findsNothing, reason: '顶栏隐藏后文件名也不可见');
    expect(
      tester.getRect(find.byType(PointCloudViewer)),
      const Rect.fromLTWH(0, 0, 800, 360),
    );
    expect(
      tester.getRect(
        find.byKey(const ValueKey<String>('capture-viewer-canvas')),
      ),
      const Rect.fromLTWH(0, 0, 800, 360),
    );
    expect(
      tester
          .widget<Scaffold>(
            find.byKey(const ValueKey<String>('pcd-viewer-page')),
          )
          .backgroundColor,
      Colors.black,
    );

    // 工具仍在右下角：适配 / 显示 / 退出全屏。
    expect(find.text('退出全屏'), findsOneWidget);
    expect(find.text('全屏'), findsNothing);
    for (final key in const <String>[
      'pcd-viewer-fit',
      'pcd-viewer-map-tools',
      'pcd-viewer-display',
      'pcd-viewer-fullscreen',
    ]) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget, reason: key);
      final rect = tester.getRect(finder);
      expect(rect.right, lessThanOrEqualTo(800), reason: '$key right');
      expect(rect.bottom, lessThanOrEqualTo(360), reason: '$key bottom');
      expect(rect.left, greaterThan(380), reason: '$key left');
      expect(rect.top, greaterThan(250), reason: '$key top');
    }
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);

    // 查看器 State / 绘制器未重建：与窗口模式是同一个 painter 实例。
    final painterFullscreen = tester
        .widget<CustomPaint>(
          find.byKey(const ValueKey<String>('capture-scene')),
        )
        .painter;
    expect(
      identical(painterBefore, painterFullscreen),
      isTrue,
      reason: '进出全屏应复用同一个 PointCloudViewer State / 绘制器',
    );

    // 点云 / 相机 / 旋转中心 / 设置全部保留，且没有重新加载。
    expect(controller.loads, 1);
    expect(controller.hasData, isTrue);
    expect(controller.sourcePointCount, 6);
    expect(controller.userScale, 5.5);
    expect(controller.rotationX, 21);
    expect(controller.rotationY, 123);
    expect(controller.translation, const Offset(9, -5));
    expect(controller.pivotViewer.length, greaterThan(0));

    // 点「退出全屏」→ 顶栏 / 概览恢复；状态仍保持、不重新加载。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);
    expect(find.byKey(_backKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-title')),
      findsOneWidget,
    );
    expect(find.byKey(_overviewKey), findsOneWidget);
    expect(find.text('数据概览'), findsOneWidget);
    final painterRestored = tester
        .widget<CustomPaint>(
          find.byKey(const ValueKey<String>('capture-scene')),
        )
        .painter;
    expect(
      identical(painterBefore, painterRestored),
      isTrue,
      reason: '退出全屏后仍是同一个查看器 State / 绘制器',
    );
    expect(controller.loads, 1);
    expect(controller.hasData, isTrue);
    expect(controller.userScale, 5.5);
    expect(controller.rotationX, 21);
    expect(controller.pivotViewer.length, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('全屏下「显示」仍打开右侧面板：可切换着色，关闭后回到全屏画布与工具，全屏状态保持', (tester) async {
    final file = _writePcd(sandbox, 'full.pcd', points: 6);
    final controller = _CountingViewerController();
    addTearDown(controller.dispose);
    _setSurface(tester);
    await tester.pumpWidget(
      _wrap(
        PcdViewerPage(
          filePath: file.path,
          fileName: 'full.pcd',
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await _waitForOutcome(tester);
    expect(controller.settings.colorMode, ViewerColorMode.distance);

    // 进入全屏。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(_overviewKey), findsNothing);

    // 全屏下打开显示面板：右侧停靠，几乎整屏高。
    await _openOverlay(tester);
    expect(find.byType(ViewerSettingsPanel), findsOneWidget);
    expect(find.text('显示设置'), findsOneWidget);
    final panelRect = tester.getRect(find.byKey(_overlayKey));
    expect(panelRect.right, greaterThan(700));
    expect(panelRect.left, greaterThan(300));
    expect(panelRect.height, greaterThan(320));
    // 面板打开期间：工具让位、仍处于全屏（顶栏 / 概览保持隐藏）。
    expect(find.byKey(_fitKey), findsNothing);
    expect(find.byKey(_backKey), findsNothing);
    expect(find.byKey(_overviewKey), findsNothing);
    expect(find.byKey(_legendKey), findsNothing);

    // 四个着色选项齐全（距离着色默认；v0.25 新增「相机距离」）；
    // 全屏下切换着色立即生效。
    expect(
      find.byKey(const ValueKey<String>('viewer-color-distance')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-height')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-flat')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
      findsOneWidget,
    );
    expect(find.text('相机距离'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-height')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.height);
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-flat')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.flat);
    await tester.tap(
      find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.cameraDistance);
    // 切回单色，供后续「全屏下改的着色保留 / 概览事实 = 单色」断言。
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-flat')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.flat);

    // 点左侧未被遮挡的全屏画布 → 关闭面板，回到全屏画布 + 工具。
    await tester.tapAt(const Offset(80, 180));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(_overlayKey), findsNothing);
    expect(find.byKey(_backKey), findsNothing);
    expect(find.byKey(_overviewKey), findsNothing);
    expect(find.text('退出全屏'), findsOneWidget);
    for (final key in const <String>[
      'pcd-viewer-fit',
      'pcd-viewer-map-tools',
      'pcd-viewer-display',
      'pcd-viewer-fullscreen',
    ]) {
      expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
    }
    // 全屏下改的着色保留；没有重新加载。
    expect(controller.settings.colorMode, ViewerColorMode.flat);
    expect(controller.loads, 1);
    expect(controller.hasData, isTrue);
    // 画布仍铺满整屏。
    expect(
      tester.getRect(find.byType(PointCloudViewer)),
      const Rect.fromLTWH(0, 0, 800, 360),
    );

    // 退出全屏 → 概览恢复；展开后着色事实 = 单色；仍无图例。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(_overviewKey), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '单色',
    );
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('系统返回：全屏下先退出全屏（不离开页面），再返回才离开；全屏 + 面板（显示 / 工具）时先关面板', (
    tester,
  ) async {
    final file = _writePcd(sandbox, 'back.pcd', points: 4);
    final controller = PointCloudViewerController();
    addTearDown(controller.dispose);
    _setSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildPointTrailTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey<String>('open-viewer'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PcdViewerPage(
                      filePath: file.path,
                      fileName: 'back.pcd',
                      controller: controller,
                    ),
                  ),
                ),
                child: const Text('打开查看器'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-viewer')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await _waitForOutcome(tester);
    expect(find.byType(PcdViewerPage), findsOneWidget);

    // 进入全屏。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(_backKey), findsNothing);
    expect(find.byKey(_overviewKey), findsNothing);

    // 全屏 + 工具浮窗：返回只关工具浮窗；仍全屏、仍在查看器页面、工具恢复。
    await _openMapTools(tester);
    expect(find.byKey(_overlayKey), findsOneWidget);
    expect(find.byType(MapToolsPanel), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(_overlayKey), findsNothing);
    expect(find.byType(PcdViewerPage), findsOneWidget);
    expect(find.byKey(_backKey), findsNothing);
    expect(find.byKey(_overviewKey), findsNothing);
    expect(find.text('退出全屏'), findsOneWidget);
    expect(find.byKey(_fitKey), findsOneWidget);
    expect(find.byKey(_mapToolsKey), findsOneWidget);
    expect(find.text('地图工具'), findsNothing);

    // 全屏 + 显示浮窗：返回同样只关面板。
    await _openOverlay(tester);
    expect(find.byKey(_overlayKey), findsOneWidget);
    expect(find.byType(ViewerSettingsPanel), findsOneWidget);

    // 返回 #1：只关面板；仍全屏、仍在查看器页面。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(_overlayKey), findsNothing);
    expect(find.byType(PcdViewerPage), findsOneWidget);
    expect(find.byKey(_backKey), findsNothing);
    expect(find.byKey(_overviewKey), findsNothing);
    expect(find.text('退出全屏'), findsOneWidget);
    expect(find.byKey(_fitKey), findsOneWidget);

    // 返回 #2：退出全屏；不离开页面，顶栏 / 概览 / 「全屏」恢复。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(PcdViewerPage), findsOneWidget);
    expect(find.byKey(_backKey), findsOneWidget);
    expect(find.byKey(_overviewKey), findsOneWidget);
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);
    expect(controller.hasData, isTrue);

    // 窗口模式下的工具浮窗：系统返回只关工具浮窗，不退出页面。
    await _openMapTools(tester);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(_overlayKey), findsNothing);
    expect(find.byType(MapToolsPanel), findsNothing);
    expect(find.byType(PcdViewerPage), findsOneWidget);
    expect(find.byKey(_mapToolsKey), findsOneWidget);
    expect(find.byType(PointCloudViewer), findsOneWidget);

    // 返回 #3：窗口模式下才真正离开查看器回到宿主。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PcdViewerPage), findsNothing);
    expect(find.text('打开查看器'), findsOneWidget);
    expect(controller.hasData, isTrue, reason: '外部控制器不被 dispose');
  });

  testWidgets(
    '轨迹侧车：加载后 hasTrajectory / 轨迹 N 点 / 暖金折线 + 最新位姿标记；全屏、设置、适配后仍保留且不重载',
    (tester) async {
      final file = _writePcd(sandbox, 'trail.pcd', points: 6);
      final sidecar = _writeTrajectorySidecar(sandbox, 'trail.pcd');
      expect(sidecar.existsSync(), isTrue);
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'trail.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);

      // 侧车在 PCD 解析完成后异步读取；等 hasTrajectory 出现。
      final loadedTrajectory = await _waitFor(
        tester,
        () => controller.hasTrajectory,
      );
      expect(loadedTrajectory, isTrue, reason: '侧车轨迹应在 PCD 加载后自动读取');
      expect(controller.loads, 1);
      expect(controller.hasData, isTrue);
      expect(controller.sourcePointCount, 6);
      // 4 个 tracked 行（9,9,9 的未跟踪行被忽略）；世界坐标 → viewer 轴 (x, z, -y)。
      expect(controller.trajectoryPointCount, 4);
      expect(controller.trajectoryViewer, hasLength(4));
      expect(controller.trajectoryViewer.last.x, closeTo(2.0, 1e-9));
      expect(controller.trajectoryViewer.last.y, closeTo(0.0, 1e-9));
      expect(controller.trajectoryViewer.last.z, closeTo(-1.0, 1e-9));
      expect(controller.trajectoryViewer.first.length, closeTo(0.0, 1e-9));

      // 共享查看器 buildFigures：3 段暖金折线 + 1 个最新位姿标记 + 仍保留 3 条坐标轴。
      var figures = _trajectoryFigures(controller);
      expect(figures.pathLines, 3);
      expect(figures.markers, 1);
      expect(figures.axisLines, 3);

      // 仍无图例 / 近远标签。
      expect(find.byKey(_legendKey), findsNothing);
      expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
      expect(find.textContaining('近 '), findsNothing);
      expect(find.textContaining('远 '), findsNothing);

      // 概览：默认折叠时没有轨迹事实；摘要行不变；展开后 着色=距离着色、轨迹=4 点。
      expect(
        find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
        findsNothing,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 6 · 显示: 6',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
            )
            .data,
        '距离着色',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );

      // 记录 painter：全屏进出应复用同一个查看器 State / 绘制器，轨迹保留。
      final painterBefore = tester
          .widget<CustomPaint>(
            find.byKey(const ValueKey<String>('capture-scene')),
          )
          .painter;

      // 进入全屏：顶栏 / 概览隐藏；轨迹仍在；工具在右下。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(_overviewKey), findsNothing);
      expect(find.byKey(_backKey), findsNothing);
      expect(find.text('退出全屏'), findsOneWidget);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      figures = _trajectoryFigures(controller);
      expect(figures.pathLines, 3);
      expect(figures.markers, 1);
      expect(
        identical(
          tester
              .widget<CustomPaint>(
                find.byKey(const ValueKey<String>('capture-scene')),
              )
              .painter,
          painterBefore,
        ),
        isTrue,
      );
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
      }
      expect(controller.loads, 1);

      // 退出全屏：概览恢复（保持展开）→ 轨迹事实仍为 4 点；轨迹保留。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(_overviewKey), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      expect(controller.loads, 1);

      // 「适配」：相机 / 放大倍率复位到默认 3.0×，但轨迹仍保留。
      controller.camera.update(
        rotationX: 33,
        rotationY: 210,
        translation: const Offset(7, -3),
        userScale: 7.5,
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(controller.userScale, 7.5);
      await tester.tap(find.byKey(_fitKey));
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.rotationY, kViewerInitialRotationY);
      expect(controller.translation, Offset.zero);
      expect(controller.pivotViewer.length, 0);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );

      // 显示面板：切到高度着色 → 轨迹仍保留；关闭后概览着色更新、轨迹事实仍在。
      await _openOverlay(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-color-distance')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-color-height')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(controller.settings.colorMode, ViewerColorMode.height);
      expect(controller.hasTrajectory, isTrue);
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
            )
            .data,
        '高度着色',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      expect(controller.loads, 1, reason: '轨迹展示不触发重新加载');
      expect(find.byKey(_legendKey), findsNothing);
      expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '无轨迹侧车：hasTrajectory=false、无「轨迹」事实、不画轨迹；距离着色 / 四选项 / 全屏 / 右下工具等旧行为不变',
    (tester) async {
      final file = _writePcd(sandbox, 'plain.pcd', points: 5);
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'plain.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      // 等侧车读取（缺失）走完，再确认没有轨迹。
      await _pumpReal(tester);
      expect(controller.hasTrajectory, isFalse);
      expect(controller.trajectoryPointCount, 0);
      expect(controller.trajectoryViewer, isEmpty);
      expect(controller.loads, 1);
      expect(controller.settings.colorMode, ViewerColorMode.distance);
      // v0.24：默认密度为最高档「超密 0.08m」；无轨迹数据时轨迹不可见。
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(kViewerDefaultDensity, ViewerDensity.ultra);
      expect(controller.perspective, isFalse, reason: '默认正交投影');
      expect(controller.settings.showTrajectory, isTrue);
      expect(controller.trajectoryVisible, isFalse, reason: '无轨迹数据时不可见');
      final figures = _trajectoryFigures(controller);
      expect(figures.pathLines, 0);
      expect(figures.markers, 0);
      expect(figures.axisLines, 3);

      // 展开概览：没有「轨迹」事实；着色仍为默认距离着色；摘要不变。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
        findsNothing,
      );
      expect(find.text('轨迹'), findsNothing);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
            )
            .data,
        '距离着色',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 5 · 显示: 5',
      );

      // 四个着色选项仍在（距离着色默认；v0.25 新增「相机距离」）；关闭面板。
      await _openOverlay(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-color-distance')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-color-height')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-color-flat')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-color-cameraDistance')),
        findsOneWidget,
      );
      // v0.21：密度 chips / 轨迹开关存在；旧点数档位（budget）控件已移除。
      for (final density in const <String>[
        'sparse',
        'standard',
        'dense',
        'ultra',
      ]) {
        expect(
          find.byKey(ValueKey<String>('viewer-density-$density')),
          findsOneWidget,
          reason: 'viewer-density-$density',
        );
      }
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-trajectory')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-budget-25000')),
        findsNothing,
      );
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);

      // 全屏 / 工具等旧行为不变：画布铺满、工具在右下、无轨迹无图例。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(_overviewKey), findsNothing);
      expect(find.byKey(_backKey), findsNothing);
      expect(
        tester.getRect(find.byType(PointCloudViewer)),
        const Rect.fromLTWH(0, 0, 800, 360),
      );
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
      }
      expect(find.text('退出全屏'), findsOneWidget);
      expect(controller.hasTrajectory, isFalse);
      expect(controller.loads, 1);
      expect(find.byKey(_legendKey), findsNothing);

      // 退出全屏 → 概览恢复，仍无轨迹事实。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(_overviewKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
        findsNothing,
      );
      expect(find.byKey(_legendKey), findsNothing);
      expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('侧车只有 1 个有效跟踪点：不足 2 点不显示轨迹（未跟踪行被忽略、旧 PCD 行为不变）', (tester) async {
    final file = _writePcd(sandbox, 'short.pcd', points: 4);
    // 3 行 tracked=0 + 1 行 tracked=1 → 有效轨迹点仅 1 个（< 2）。
    _writeTrajectorySidecar(
      sandbox,
      'short.pcd',
      trackedPoints: const <List<double>>[
        <double>[0.0, 0.0, 0.0],
      ],
      untrackedRows: 3,
    );
    final controller = _CountingViewerController();
    addTearDown(controller.dispose);
    _setSurface(tester);
    await tester.pumpWidget(
      _wrap(
        PcdViewerPage(
          filePath: file.path,
          fileName: 'short.pcd',
          controller: controller,
        ),
      ),
    );
    await tester.pump();
    await _waitForOutcome(tester);
    await _pumpReal(tester);

    expect(controller.hasTrajectory, isFalse);
    expect(controller.trajectoryPointCount, 0);
    expect(controller.trajectoryViewer, isEmpty);
    final figures = _trajectoryFigures(controller);
    expect(figures.pathLines, 0);
    expect(figures.markers, 0);
    expect(figures.axisLines, 3);
    expect(controller.loads, 1);

    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
      findsNothing,
    );
    expect(find.text('轨迹'), findsNothing);
    expect(find.byKey(_legendKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '点云密度（体素间距，非点数上限）：默认超密→稀疏→标准→密集→超密，显示点数随密度变化、源点全保留、不重新解析；相机 / 旋转中心 / 轨迹保留；无旧显示点数 / budget 控件',
    (tester) async {
      // 40 个间距 0.02 m 的密集点：体素越细 → 显示点数越多，但源点始终 40 个。
      final file = _writeLinePcd(sandbox, 'density.pcd', count: 40, step: 0.02);
      _writeTrajectorySidecar(sandbox, 'density.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'density.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      final trajLoaded = await _waitFor(tester, () => controller.hasTrajectory);
      expect(trajLoaded, isTrue);
      expect(controller.loads, 1);

      // 默认：超密（0.08m，最高档，v0.24）；四档不变；全量源点 40；
      // 显示点 = 体素抽样数（>0 且 < 40）。
      expect(kViewerDefaultDensity, ViewerDensity.ultra);
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(ViewerDensity.values, <ViewerDensity>[
        ViewerDensity.sparse,
        ViewerDensity.standard,
        ViewerDensity.dense,
        ViewerDensity.ultra,
      ]);
      expect(ViewerDensity.sparse.voxelMeters, 0.40);
      expect(ViewerDensity.standard.voxelMeters, 0.25);
      expect(ViewerDensity.dense.voxelMeters, 0.15);
      expect(ViewerDensity.ultra.voxelMeters, 0.08);
      expect(controller.sourcePointCount, 40);
      final dUltra = controller.displayPointCount;
      expect(dUltra, greaterThanOrEqualTo(5));
      expect(dUltra, lessThan(40), reason: '超密密度应把 0.02m 密集点按 0.08m 体素合并');
      expect(controller.hasData, isTrue);
      expect(controller.trajectoryVisible, isTrue);

      // 改相机 + 选非原点旋转中心：密度切换后必须原样保留。
      controller.camera.update(
        rotationX: 30,
        rotationY: 120,
        translation: const Offset(6, -4),
        userScale: 5.0,
      );
      await tester.pump(const Duration(milliseconds: 60));
      final center = Offset(
        controller.viewerSize.width / 2,
        controller.viewerSize.height / 2,
      );
      Offset? nearest;
      var best = double.infinity;
      for (final p in controller.renderedPoints) {
        if (p.position.length < 0.05) continue;
        final screen = controller.projectToScreen(p.position);
        if (screen == null) continue;
        final d = (screen - center).distanceSquared;
        if (d < best) {
          best = d;
          nearest = screen;
        }
      }
      expect(nearest, isNotNull);
      controller.pickPivotAt(nearest!);
      await tester.pump();
      expect(controller.pivotViewer.length, greaterThan(0));
      final pivotBefore = controller.pivotSource.clone();

      // 展开概览：原始 40、显示 = 体素抽样数；着色距离着色；轨迹 4 点仍在。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 40 · 显示: $dUltra',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );

      // 打开显示面板：4 个密度 chip 存在；默认选中最高档「超密 0.08m」；
      // 旧的 budget chip 全部不存在。
      await _openOverlay(tester);
      for (final density in const <String>[
        'sparse',
        'standard',
        'dense',
        'ultra',
      ]) {
        expect(
          find.byKey(ValueKey<String>('viewer-density-$density')),
          findsOneWidget,
          reason: 'viewer-density-$density',
        );
      }
      for (final oldBudget in const <String>[
        'viewer-budget-25000',
        'viewer-budget-50000',
        'viewer-budget-100000',
        'viewer-budget-200000',
      ]) {
        expect(
          find.byKey(ValueKey<String>(oldBudget)),
          findsNothing,
          reason: '旧点数档位控件 $oldBudget 应已移除',
        );
      }
      expect(find.text('点云密度'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-trajectory')),
        findsOneWidget,
      );
      // v0.24：默认选中「超密 0.08m」（最高档）；标准未选中；四档文案不变。
      expect(
        tester
            .widget<PtChoiceChip>(
              find.byKey(const ValueKey<String>('viewer-density-ultra')),
            )
            .selected,
        isTrue,
        reason: '默认应选中最高密度超密',
      );
      for (final others in const <String>['sparse', 'standard', 'dense']) {
        expect(
          tester
              .widget<PtChoiceChip>(
                find.byKey(ValueKey<String>('viewer-density-$others')),
              )
              .selected,
          isFalse,
          reason: '默认只选中 ultra，$others 应为未选中',
        );
      }
      expect(find.text('超密 0.08m'), findsOneWidget);
      expect(find.text('标准 0.25m'), findsOneWidget);

      void expectCameraAndPivotKept() {
        expect(controller.rotationX, 30);
        expect(controller.rotationY, 120);
        expect(controller.translation, const Offset(6, -4));
        expect(controller.userScale, 5.0);
        expect(controller.pivotSource.x, closeTo(pivotBefore.x, 1e-9));
        expect(controller.pivotSource.y, closeTo(pivotBefore.y, 1e-9));
        expect(controller.pivotSource.z, closeTo(pivotBefore.z, 1e-9));
      }

      // 稀疏（0.40m）：比默认超密更少；源点仍 40；不重新加载；轨迹 / 相机 / pivot 保留。
      await _tapPanelKey(tester, 'viewer-density-sparse');
      expect(controller.settings.density, ViewerDensity.sparse);
      final dSparse = controller.displayPointCount;
      expect(dSparse, greaterThanOrEqualTo(1));
      expect(dSparse, lessThan(dUltra));
      expect(
        tester
            .widget<PtChoiceChip>(
              find.byKey(const ValueKey<String>('viewer-density-sparse')),
            )
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<PtChoiceChip>(
              find.byKey(const ValueKey<String>('viewer-density-ultra')),
            )
            .selected,
        isFalse,
      );
      expect(controller.sourcePointCount, 40, reason: '粗密度只合并显示体素，不丢源点');
      expect(controller.loads, 1, reason: '密度切换不应重新解析 PCD');
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryVisible, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expectCameraAndPivotKept();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 40 · 显示: $dSparse',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );

      // 标准（0.25m）：比超密少（切到更粗档显示点减少，不再默认）；源点仍 40；
      // 依然不解析、保留状态；标准点数应多于稀疏。
      await _tapPanelKey(tester, 'viewer-density-standard');
      expect(controller.settings.density, ViewerDensity.standard);
      final dStandard = controller.displayPointCount;
      expect(dStandard, greaterThan(dSparse));
      expect(dStandard, lessThan(dUltra));
      expect(controller.sourcePointCount, 40);
      expect(controller.loads, 1);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryVisible, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expectCameraAndPivotKept();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 40 · 显示: $dStandard',
      );

      // 密集（0.15m）：介于标准与超密之间。
      await _tapPanelKey(tester, 'viewer-density-dense');
      expect(controller.settings.density, ViewerDensity.dense);
      final dDense = controller.displayPointCount;
      expect(dDense, greaterThan(dStandard));
      expect(dDense, lessThan(dUltra));
      expect(controller.sourcePointCount, 40);
      expect(controller.loads, 1);
      expect(controller.trajectoryVisible, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expectCameraAndPivotKept();

      // 回超密（默认最高档）：显示点数恢复为 dUltra（同一份全量源点重新体素
      // 抽样，最大但不超过源点 40）；概览同步；轨迹 / 相机 / pivot 保留。
      await _tapPanelKey(tester, 'viewer-density-ultra');
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(controller.displayPointCount, dUltra);
      expect(dUltra, greaterThan(dDense));
      expect(dUltra, lessThanOrEqualTo(40));
      expect(controller.sourcePointCount, 40);
      expect(controller.loads, 1);
      expect(controller.hasTrajectory, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expectCameraAndPivotKept();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 40 · 显示: $dUltra',
      );

      // 关闭面板：概览事实（渲染 = 当前渲染点数）、着色、轨迹仍正确；无图例。
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
            )
            .data,
        '距离着色',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      expect(find.byKey(_legendKey), findsNothing);
      expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '轨迹开关：默认显示暖金路径；显示面板关闭轨迹 → trajectoryVisible=false、无暖金线 / 标记但数据与「轨迹 N 点」仍在；再开恢复；不重载',
    (tester) async {
      final file = _writePcd(sandbox, 'trail_toggle.pcd', points: 6);
      _writeTrajectorySidecar(sandbox, 'trail_toggle.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'trail_toggle.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      final loadedTrajectory = await _waitFor(
        tester,
        () => controller.hasTrajectory,
      );
      expect(loadedTrajectory, isTrue);
      expect(controller.loads, 1);

      // 默认：showTrajectory = true，路径可见（3 段暖金线 + 1 个最新位姿标记）。
      expect(controller.settings.showTrajectory, isTrue);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryVisible, isTrue);
      expect(controller.trajectoryPointCount, 4);
      var figures = _trajectoryFigures(controller);
      expect(figures.pathLines, 3);
      expect(figures.markers, 1);
      expect(figures.axisLines, 3);

      // 展开概览：轨迹事实 = 4 点。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );

      // 显示面板 → 关闭「轨迹」开关：路径不画，但数据与概览事实仍在。
      await _openOverlay(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-toggle-trajectory')),
        findsOneWidget,
      );
      await _tapPanelKey(tester, 'viewer-toggle-trajectory');
      await tester.pump(const Duration(milliseconds: 80));
      expect(controller.settings.showTrajectory, isFalse);
      expect(controller.trajectoryVisible, isFalse);
      expect(controller.hasTrajectory, isTrue, reason: '隐藏轨迹不丢数据');
      expect(controller.trajectoryPointCount, 4);
      figures = _trajectoryFigures(controller);
      expect(figures.pathLines, 0, reason: '关闭后不绘制暖金折线');
      expect(figures.markers, 0, reason: '关闭后不绘制最新位姿标记');
      expect(figures.axisLines, 3, reason: '坐标轴仍正常');
      // 概览事实（数据）不随可见性消失。
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );

      // 关闭面板：仍为隐藏态；无图例 / 无暖金线；不重新加载。
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(controller.settings.showTrajectory, isFalse);
      expect(controller.trajectoryVisible, isFalse);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      expect(_trajectoryFigures(controller).pathLines, 0);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      expect(find.byKey(_legendKey), findsNothing);
      expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
      expect(controller.loads, 1);

      // 重新打开开关 → 同一份轨迹立即恢复显示（无需重新加载）。
      await _openOverlay(tester);
      await _tapPanelKey(tester, 'viewer-toggle-trajectory');
      await tester.pump(const Duration(milliseconds: 80));
      expect(controller.settings.showTrajectory, isTrue);
      expect(controller.trajectoryVisible, isTrue);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      figures = _trajectoryFigures(controller);
      expect(figures.pathLines, 3);
      expect(figures.markers, 1);
      expect(figures.axisLines, 3);
      expect(controller.loads, 1);
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      expect(find.byKey(_legendKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '地图工具浮窗：打开后显示自由选区 / 旋转中心 / 重新加载 / 数据概览；显示浮窗不再包含这些地图操作；两浮窗互斥且工具让位',
    (tester) async {
      final file = _writePcd(sandbox, 'tools.pcd', points: 6);
      _writeTrajectorySidecar(sandbox, 'tools.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'tools.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      final loadedTraj = await _waitFor(tester, () => controller.hasTrajectory);
      expect(loadedTraj, isTrue);
      expect(controller.loads, 1);

      // 默认：四枚工具（适配 · 工具 · 显示 · 全屏）；不打开任何浮窗。
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
      }
      expect(find.text('工具'), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsNothing);
      expect(find.byType(ViewerSettingsPanel), findsNothing);

      // 打开「工具」→ 地图工具浮窗（右侧停靠、非模态）。
      await _openMapTools(tester);
      expect(find.byType(OverlayPanel), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(find.byType(ViewerSettingsPanel), findsNothing);
      expect(find.text('地图工具'), findsOneWidget);
      expect(find.text('显示设置'), findsNothing);
      expect(find.byType(PointCloudViewer), findsOneWidget);
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(
          find.byKey(ValueKey<String>(key)),
          findsNothing,
          reason: '$key 应让位',
        );
      }
      // 移动过来的地图操作全部可达（含保留的旧 keys）。
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-toggle')),
        findsOneWidget,
      );
      expect(find.text('开始选区'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-pivot')),
        findsOneWidget,
      );
      expect(find.text('旋转中心归零'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-map-reload')),
        findsOneWidget,
      );
      expect(find.text('重新加载'), findsOneWidget);
      expect(find.text('自由选区'), findsOneWidget);
      // 「旋转中心」既是 section 标题，也是数据概览的信息行标签。
      expect(find.text('旋转中心'), findsNWidgets(2));
      // 数据概览：原始 / 显示 / 渲染 / 旋转中心（旧 keys 保留，数值正确）。
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-source')),
            )
            .data,
        '6',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-display')),
            )
            .data,
        formatThousands(controller.displayPointCount),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-pivot')),
            )
            .data,
        '(0.00, 0.00, 0.00)',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-pivot-current')),
            )
            .data,
        '(0.00, 0.00, 0.00)',
      );
      // 工具浮窗不含显示 / 恢复默认控件（那些留在「显示」）。
      for (final displayOnly in const <String>[
        'viewer-color-distance',
        'viewer-toggle-axes',
        'viewer-toggle-trajectory',
        'viewer-density-standard',
        'viewer-reset-defaults',
      ]) {
        expect(
          find.byKey(ValueKey<String>(displayOnly)),
          findsNothing,
          reason: '工具浮窗不应包含 $displayOnly',
        );
      }
      expect(
        find.text('数据概览'),
        findsNWidgets(2),
        reason: '页面概览卡 + 工具浮窗 section',
      );
      // 面板停靠右侧，不覆盖左侧画布。
      final toolsRect = tester.getRect(find.byKey(_overlayKey));
      expect(toolsRect.right, greaterThan(700));
      expect(toolsRect.left, greaterThan(300));
      expect(toolsRect.height, greaterThan(300));
      expect(tester.takeException(), isNull);

      // 顶栏返回先关工具浮窗（不退出页面），关闭后四枚工具恢复。
      await tester.tap(find.byKey(_backKey));
      await _waitOverlayClosed(tester);
      expect(find.byType(MapToolsPanel), findsNothing);
      expect(find.byType(PcdViewerPage), findsOneWidget);
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
      }

      // 互斥：工具关闭后打开「显示」→ 只有显示浮窗；再关闭 → 可重开工具。
      await _openOverlay(tester);
      expect(find.byType(ViewerSettingsPanel), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-toggle')),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey<String>('overlay-close')));
      await _waitOverlayClosed(tester);
      await _openMapTools(tester);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(find.byType(ViewerSettingsPanel), findsNothing);
      // 点未被遮挡的画布关闭工具浮窗；面板关闭后工具恢复。
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(find.byType(MapToolsPanel), findsNothing);
      expect(find.byKey(_mapToolsKey), findsOneWidget);
      expect(controller.loads, 1, reason: '开关浮窗不重新加载 PCD');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '地图工具 · 自由选区：开始选区自动收起工具浮窗 → 画布绘制闭合圈自动筛选 → 重开工具显示「清除选区」与已筛选统计 → 清除恢复全量；退出选区可达',
    (tester) async {
      final file = _writePcd(sandbox, 'select.pcd', points: 8);
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'select.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(controller.loads, 1);
      final fullDisplay = controller.displayPointCount;
      expect(fullDisplay, 8);
      expect(controller.hasSelection, isFalse);

      // 工具 → 地图工具浮窗：初始没有选区，只有「开始选区」。
      await _openMapTools(tester);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-toggle')),
        findsOneWidget,
      );
      expect(find.text('开始选区'), findsOneWidget);
      expect(find.text('退出选区'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-clear')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-summary')),
        findsNothing,
      );

      // 开始选区：浮窗自动收起，画布无遮挡；选区模式开启；四枚工具仍在。
      await _tapPanelKey(tester, 'viewer-selection-toggle');
      expect(find.byKey(_overlayKey), findsNothing);
      expect(find.byType(MapToolsPanel), findsNothing);
      expect(controller.selectionModeEnabled, isTrue);
      expect(controller.hasSelection, isFalse);
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
      }
      expect(find.byKey(_legendKey), findsNothing);

      // 单指在画布上画闭合矩形 → 自动筛选并退出选区模式；不重新加载。
      await _drawSelectionRect(tester, controller);
      expect(controller.selectionModeEnabled, isFalse, reason: '画完闭合圈自动退出选区模式');
      expect(controller.hasSelection, isTrue);
      final selected = controller.selectedCount;
      final filteredTotal = controller.displayPointCount;
      expect(selected, lessThanOrEqualTo(filteredTotal));
      expect(controller.loads, 1, reason: '选区不重新加载 PCD');
      expect(controller.sourcePointCount, 8);
      await _flushSnackBars(tester);

      // 重开工具：清除选区 + 已筛选统计可达；按钮回到「开始选区」。
      await _openMapTools(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-summary')),
        findsOneWidget,
      );
      expect(find.text('已筛选：显示 $selected / $filteredTotal 点'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-clear')),
        findsOneWidget,
      );
      expect(find.text('开始选区'), findsOneWidget);
      expect(find.text('退出选区'), findsNothing);
      // 数据概览的渲染点数带「已筛选」标记（显示点数仍为筛选前的显示集）。
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );

      // 清除选区 → 恢复全量显示；按钮 / 统计消失；浮窗保持打开。
      await _tapPanelKey(tester, 'viewer-selection-clear');
      expect(controller.hasSelection, isFalse);
      expect(controller.selectionModeEnabled, isFalse);
      expect(controller.selectedCount, 0);
      expect(controller.renderedPointCount, fullDisplay, reason: '清除选区恢复全量显示');
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-summary')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-clear')),
        findsNothing,
      );
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(find.text('开始选区'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-display')),
            )
            .data,
        formatThousands(fullDisplay),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-render')),
            )
            .data,
        formatThousands(fullDisplay),
      );
      await _flushSnackBars(tester);

      // 再次开始选区 → 浮窗收起；立刻重开工具 → 「退出选区」可达。
      await _tapPanelKey(tester, 'viewer-selection-toggle');
      expect(find.byKey(_overlayKey), findsNothing);
      expect(controller.selectionModeEnabled, isTrue);
      await _flushSnackBars(tester);
      await _openMapTools(tester);
      expect(find.text('退出选区'), findsOneWidget);
      expect(find.text('开始选区'), findsNothing);
      await _tapPanelKey(tester, 'viewer-selection-toggle');
      expect(controller.selectionModeEnabled, isFalse);
      expect(find.byKey(_overlayKey), findsNothing, reason: '退出选区后同样收起浮窗让出画布');
      await _flushSnackBars(tester);

      // 不画选区直接关闭：不产生筛选；重开工具只剩「开始选区」。
      await _openMapTools(tester);
      expect(find.text('开始选区'), findsOneWidget);
      expect(find.text('退出选区'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-clear')),
        findsNothing,
      );
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(controller.hasSelection, isFalse);
      expect(controller.loads, 1);
      await _flushSnackBars(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '地图工具 · 数据概览 / 旋转中心归零 / 重新加载：归零保留相机；重载更新点云与轨迹、保留相机 / 旋转中心 / 全屏 / 面板；全屏下可重载',
    (tester) async {
      final file = _writePcd(sandbox, 'reload.pcd', points: 4);
      _writeTrajectorySidecar(sandbox, 'reload.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'reload.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      final traj0 = await _waitFor(tester, () => controller.hasTrajectory);
      expect(traj0, isTrue);
      expect(controller.loads, 1);
      expect(controller.sourcePointCount, 4);
      expect(controller.trajectoryPointCount, 4);

      // 展开概览：页面背景上的摘要 / 事实随重载刷新；打开工具后仍可见。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      final d4 = controller.displayPointCount;
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 4 · 显示: $d4',
      );

      // 改相机 + 选非原点旋转中心。
      controller.camera.update(
        rotationX: 25,
        rotationY: 90,
        translation: const Offset(5, -3),
        userScale: 4.0,
      );
      await tester.pump(const Duration(milliseconds: 60));
      final localPivot = _nearestNonOriginScreen(controller);
      expect(localPivot, isNotNull);
      controller.pickPivotAt(localPivot!);
      await tester.pump();
      expect(controller.pivotViewer.length, greaterThan(0));
      final pivotBefore = controller.pivotSource.clone();
      final pivotText =
          '(${pivotBefore.x.toStringAsFixed(2)}, '
          '${pivotBefore.y.toStringAsFixed(2)}, '
          '${pivotBefore.z.toStringAsFixed(2)})';

      // 工具浮窗：旋转中心 / 重新加载 / 数据概览统计都在；显示控件 / 恢复默认不在。
      await _openMapTools(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-pivot')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-map-reload')),
        findsOneWidget,
      );
      expect(find.text('重新加载'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-pivot-current')),
            )
            .data,
        pivotText,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-pivot')),
            )
            .data,
        pivotText,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-source')),
            )
            .data,
        '4',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-display')),
            )
            .data,
        formatThousands(d4),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-defaults')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-color-distance')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-density-standard')),
        findsNothing,
      );
      expect(find.text('数据概览'), findsNWidgets(2));
      expect(tester.takeException(), isNull);

      // 旋转中心归零：pivot 归零，统计 / 当前值刷新；相机不变；工具浮窗保持打开。
      await _tapPanelKey(tester, 'viewer-reset-pivot');
      expect(tester.takeException(), isNull);
      expect(controller.pivotViewer.length, 0);
      expect(controller.pivotSource.length, closeTo(0, 1e-9));
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-pivot-current')),
            )
            .data,
        '(0.00, 0.00, 0.00)',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-pivot')),
            )
            .data,
        '(0.00, 0.00, 0.00)',
      );
      expect(controller.rotationX, 25);
      expect(controller.rotationY, 90);
      expect(controller.translation, const Offset(5, -3));
      expect(controller.userScale, 4.0);
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      await _flushSnackBars(tester);

      // 重选一个非原点旋转中心 → 重载后必须保留。
      final localPivot2 = _nearestNonOriginScreen(controller);
      expect(localPivot2, isNotNull);
      controller.pickPivotAt(localPivot2!);
      await tester.pump();
      final pivotBeforeReload = controller.pivotSource.clone();
      expect(pivotBeforeReload.length, greaterThan(0.05));
      // 直接 pickPivotAt 也会经控制器消息弹一条「旋转中心: …」Toast；先让它走完，
      // 否则后面的「已重新加载」会排在它后面（ScaffoldMessenger 队列）。
      await _flushSnackBars(tester);
      final pivotTextReload =
          '(${pivotBeforeReload.x.toStringAsFixed(2)}, '
          '${pivotBeforeReload.y.toStringAsFixed(2)}, '
          '${pivotBeforeReload.z.toStringAsFixed(2)})';

      // 磁盘上的 PCD / 侧车被更新（模拟外部替换 / 重新采集）：4 → 9 点，4 → 5 轨迹点。
      file.writeAsStringSync(_asciiPcd(points: 9));
      _writeTrajectorySidecar(
        sandbox,
        'reload.pcd',
        trackedPoints: const <List<double>>[
          <double>[0.0, 0.0, 0.0],
          <double>[0.5, 0.0, 0.0],
          <double>[1.0, 0.2, 0.0],
          <double>[1.5, 0.6, 0.0],
          <double>[2.0, 1.0, 0.0],
        ],
      );

      // 点「重新加载」：同步进入加载态（按钮禁用 + 加载中文案 / 进度），面板不关闭。
      final reloadFinder = find.byKey(
        const ValueKey<String>('viewer-map-reload'),
      );
      await tester.ensureVisible(reloadFinder);
      await tester.pump();
      await tester.tap(reloadFinder);
      await tester.pump();
      expect(
        controller.isLoading,
        isTrue,
        reason: '真实文件读取在 fake-async 中尚未完成，应为加载中',
      );
      expect(find.byKey(_overlayKey), findsOneWidget, reason: '重载不关闭工具浮窗');
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(find.byKey(_mapToolsKey), findsNothing, reason: '重载期间工具仍让位给面板');
      expect(find.text('重新加载中…'), findsOneWidget);
      expect(find.text('正在重新加载…'), findsOneWidget);
      expect(find.text('重新加载'), findsNothing);
      expect(
        tester
            .widget<PtSecondaryButton>(
              find.byKey(const ValueKey<String>('viewer-map-reload')),
            )
            .onPressed,
        isNull,
        reason: '加载中禁用重新加载按钮',
      );
      // 加载中仍显示旧点云（不闪回 loading / error 占位）。
      expect(find.byType(PointCloudViewer), findsOneWidget);
      expect(find.byKey(_errorKey), findsNothing);
      expect(find.byKey(_overviewKey), findsOneWidget);

      // 等待真实 IO 完成：点云 9、轨迹 5；相机 / 旋转中心 / 面板保留；概览与统计刷新。
      final reloaded = await _waitFor(
        tester,
        () =>
            controller.sourcePointCount == 9 &&
            controller.trajectoryPointCount == 5 &&
            !controller.isLoading,
      );
      expect(reloaded, isTrue, reason: '重新加载后应读到新的 PCD 与轨迹侧车');
      expect(controller.loads, 2);
      expect(find.byKey(_overlayKey), findsOneWidget, reason: '重载完成后工具浮窗仍在');
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(find.byType(ViewerSettingsPanel), findsNothing);
      expect(find.byKey(_mapToolsKey), findsNothing, reason: '面板打开时工具仍隐藏');
      expect(find.text('重新加载中…'), findsNothing, reason: '加载完成后恢复可点');
      expect(find.text('重新加载'), findsOneWidget);
      expect(
        tester
            .widget<PtSecondaryButton>(
              find.byKey(const ValueKey<String>('viewer-map-reload')),
            )
            .onPressed,
        isNotNull,
      );
      // 相机 / 旋转中心保留（非首次加载路径）。
      expect(controller.rotationX, 25);
      expect(controller.rotationY, 90);
      expect(controller.translation, const Offset(5, -3));
      expect(controller.userScale, 4.0);
      expect(controller.pivotSource.x, closeTo(pivotBeforeReload.x, 1e-9));
      expect(controller.pivotSource.y, closeTo(pivotBeforeReload.y, 1e-9));
      expect(controller.pivotSource.z, closeTo(pivotBeforeReload.z, 1e-9));
      // 新数据 / 新轨迹已生效。
      expect(controller.hasData, isTrue);
      expect(controller.trajectoryPointCount, 5);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryVisible, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 4);
      final d9 = controller.displayPointCount;
      expect(find.byKey(_errorKey), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 9 · 显示: $d9',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '5 点',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-source')),
            )
            .data,
        '9',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-display')),
            )
            .data,
        formatThousands(d9),
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-pivot')),
            )
            .data,
        pivotTextReload,
      );
      expect(find.text('已重新加载'), findsOneWidget);
      await _flushSnackBars(tester);
      expect(tester.takeException(), isNull);

      // 关闭工具浮窗（点左侧未被遮挡的画布）→ 工具恢复；进入全屏。
      await tester.tapAt(const Offset(100, 270));
      await _waitOverlayClosed(tester);
      expect(find.byKey(_mapToolsKey), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byKey(_backKey), findsNothing);
      expect(find.byKey(_overviewKey), findsNothing);
      expect(find.text('退出全屏'), findsOneWidget);

      // 全屏下打开工具并再次重载：12 点 + 6 轨迹点；全屏 / 面板 / 相机保留。
      await _openMapTools(tester);
      expect(find.byKey(_overlayKey), findsOneWidget);
      file.writeAsStringSync(_asciiPcd(points: 12));
      _writeTrajectorySidecar(
        sandbox,
        'reload.pcd',
        trackedPoints: const <List<double>>[
          <double>[0.0, 0.0, 0.0],
          <double>[0.5, 0.0, 0.0],
          <double>[1.0, 0.2, 0.0],
          <double>[1.5, 0.6, 0.0],
          <double>[2.0, 1.0, 0.0],
          <double>[2.5, 1.4, 0.0],
        ],
      );
      final reloadFinder2 = find.byKey(
        const ValueKey<String>('viewer-map-reload'),
      );
      await tester.ensureVisible(reloadFinder2);
      await tester.pump();
      await tester.tap(reloadFinder2);
      await tester.pump();
      expect(controller.isLoading, isTrue);
      final reloaded2 = await _waitFor(
        tester,
        () =>
            controller.sourcePointCount == 12 &&
            controller.trajectoryPointCount == 6 &&
            !controller.isLoading,
      );
      expect(reloaded2, isTrue, reason: '全屏下重新加载应读到新的 PCD 与轨迹侧车');
      expect(controller.loads, 3);
      // 全屏保持：顶栏 / 概览仍隐藏、画布铺满；工具浮窗仍打开。
      expect(find.byKey(_backKey), findsNothing);
      expect(find.byKey(_overviewKey), findsNothing);
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(
        tester.getRect(find.byType(PointCloudViewer)),
        const Rect.fromLTWH(0, 0, 800, 360),
      );
      expect(controller.rotationX, 25);
      expect(controller.translation, const Offset(5, -3));
      expect(controller.userScale, 4.0);
      expect(controller.pivotSource.x, closeTo(pivotBeforeReload.x, 1e-9));
      expect(controller.trajectoryPointCount, 6);
      expect(_trajectoryFigures(controller).pathLines, 5);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-source')),
            )
            .data,
        '12',
      );
      expect(find.text('已重新加载'), findsOneWidget);
      await _flushSnackBars(tester);
      expect(tester.takeException(), isNull);

      // 关闭浮窗（全屏左侧画布）→ 工具恢复（退出全屏仍在）；退出全屏 → 概览更新后的事实。
      await tester.tapAt(const Offset(80, 180));
      await _waitOverlayClosed(tester);
      expect(find.text('退出全屏'), findsOneWidget);
      expect(find.byKey(_overviewKey), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(_overviewKey), findsOneWidget);
      final d12 = controller.displayPointCount;
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 12 · 显示: $d12',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '6 点',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-render')),
            )
            .data,
        formatThousands(controller.renderedPointCount),
      );
      expect(controller.loads, 3);
      expect(tester.takeException(), isNull);

      // 失败重载（文件被移走）：保留旧点云 / 相机 / 面板，不闪回 error 页，
      // 只提示「重新加载失败」；按钮恢复可点。
      await _flushSnackBars(tester);
      file.deleteSync();
      await _openMapTools(tester);
      final reloadFinder3 = find.byKey(
        const ValueKey<String>('viewer-map-reload'),
      );
      await tester.ensureVisible(reloadFinder3);
      await tester.pump();
      await tester.tap(reloadFinder3);
      await tester.pump();
      final failed = await _waitFor(
        tester,
        () =>
            !controller.isLoading && find.text('重新加载失败').evaluate().isNotEmpty,
      );
      expect(failed, isTrue, reason: '文件缺失时应提示重新加载失败');
      expect(controller.hasData, isTrue, reason: '失败重载保留旧点云');
      expect(controller.sourcePointCount, 12);
      expect(controller.loads, 4, reason: '失败重载也发起了一次 loadSnapshot');
      expect(find.byKey(_errorKey), findsNothing, reason: '已有数据时不闪回错误占位');
      expect(find.byType(PointCloudViewer), findsOneWidget);
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(find.text('已重新加载'), findsNothing);
      expect(controller.rotationX, 25);
      expect(controller.translation, const Offset(5, -3));
      expect(controller.userScale, 4.0);
      expect(controller.pivotSource.x, closeTo(pivotBeforeReload.x, 1e-9));
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-source')),
            )
            .data,
        '12',
        reason: '统计仍反映保留的旧数据',
      );
      expect(
        tester
            .widget<PtSecondaryButton>(
              find.byKey(const ValueKey<String>('viewer-map-reload')),
            )
            .onPressed,
        isNotNull,
        reason: '失败后按钮恢复可点，可重试',
      );
      await _flushSnackBars(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '显示 · 恢复默认：重置点大小 / 着色 / 背景 / 坐标轴 / 轨迹 / 密度（回超密）/ 投影（回正交）并退出选区、清除筛选；不重载 PCD；相机 / 旋转中心保留；之后仍可开工具',
    (tester) async {
      final file = _writePcd(sandbox, 'reset.pcd', points: 8);
      _writeTrajectorySidecar(sandbox, 'reset.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'reset.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(await _waitFor(tester, () => controller.hasTrajectory), isTrue);
      expect(controller.loads, 1);

      // 改相机 + 非原点 pivot；把显示设置全部改成非默认。
      controller.camera.update(
        rotationX: 33,
        rotationY: 100,
        translation: const Offset(4, -2),
        userScale: 5.0,
      );
      await tester.pump(const Duration(milliseconds: 60));
      final local = _nearestNonOriginScreen(controller);
      expect(local, isNotNull);
      controller.pickPivotAt(local!);
      controller.setPointWidth(3.0);
      controller.setColorMode(ViewerColorMode.height);
      controller.setBackground(ViewerBackground.deepBlue);
      controller.setShowAxes(false);
      controller.setShowTrajectory(false);
      controller.setDisplayDensity(ViewerDensity.sparse);
      controller.setPerspective(true);
      await tester.pump();
      expect(controller.settings.pointWidth, 3.0);
      expect(controller.settings.colorMode, ViewerColorMode.height);
      expect(controller.settings.background, ViewerBackground.deepBlue);
      expect(controller.settings.showAxes, isFalse);
      expect(controller.settings.showTrajectory, isFalse);
      expect(controller.settings.density, ViewerDensity.sparse);
      expect(controller.perspective, isTrue);
      final pivotBefore = controller.pivotSource.clone();
      expect(pivotBefore.length, greaterThan(0.05));

      // 画一个选区（筛选 + 自动退出选区模式；随后恢复默认应清除筛选 / 退出选区）。
      controller.toggleSelectionMode();
      await tester.pump();
      await _drawSelectionRect(tester, controller);
      expect(controller.hasSelection, isTrue);
      expect(controller.trajectoryVisible, isFalse);
      await _flushSnackBars(tester);

      // 展开概览（背景可见事实），打开「显示」→ 滚到「恢复默认」点一下。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      await _openOverlay(tester);
      expect(find.byType(ViewerSettingsPanel), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-defaults')),
        findsOneWidget,
      );
      // 显示浮窗含「透视投影」开关（v0.24）：此前已打开 → 行显示「透视」、Switch 开。
      final perspectiveSwitch = find.descendant(
        of: find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(perspectiveSwitch).value, isTrue);
      expect(find.text('透视'), findsOneWidget);
      // 显示浮窗只含显示控制：地图操作不在。
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-toggle')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-reset-pivot')),
        findsNothing,
      );
      await _tapPanelKey(tester, 'viewer-reset-defaults');
      expect(tester.takeException(), isNull);

      // 所有显示设置回默认（含密度 ultra / 轨迹显示 / 坐标轴 / 背景 / 着色 / 点大小）；
      // 投影回正交（开关关）。
      expect(controller.settings.pointWidth, kViewerDefaultPointWidth);
      expect(controller.settings.colorMode, ViewerColorMode.distance);
      expect(controller.settings.background, ViewerBackground.black);
      expect(controller.settings.showAxes, isTrue);
      expect(controller.settings.showTrajectory, isTrue);
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(controller.settings.density, kViewerDefaultDensity);
      expect(controller.perspective, isFalse, reason: '恢复默认重置为正交投影');
      expect(tester.widget<Switch>(perspectiveSwitch).value, isFalse);
      expect(find.text('正交'), findsOneWidget);
      expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
      expect(
        tester
            .widget<PtChoiceChip>(
              find.byKey(const ValueKey<String>('viewer-density-ultra')),
            )
            .selected,
        isTrue,
        reason: '恢复默认后默认密度芯片为超密',
      );
      // 选区 / 选区模式被清除；全量恢复；轨迹数据仍在并重新可见。
      expect(controller.hasSelection, isFalse);
      expect(controller.selectionModeEnabled, isFalse);
      expect(controller.selectedCount, 0);
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryVisible, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expect(controller.renderedPointCount, controller.displayPointCount);
      // 不重载 PCD；相机 / 旋转中心保留；显示浮窗保持打开。
      expect(controller.loads, 1);
      expect(controller.rotationX, 33);
      expect(controller.rotationY, 100);
      expect(controller.translation, const Offset(4, -2));
      expect(controller.userScale, 5.0);
      expect(controller.pivotSource.x, closeTo(pivotBefore.x, 1e-9));
      expect(controller.pivotSource.y, closeTo(pivotBefore.y, 1e-9));
      expect(controller.pivotSource.z, closeTo(pivotBefore.z, 1e-9));
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.byKey(_displayPanelKey), findsOneWidget);
      expect(find.byKey(_mapToolsKey), findsNothing);
      // 概览事实同步：着色回到距离着色、轨迹 4 点仍在。
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
            )
            .data,
        '距离着色',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      await _flushSnackBars(tester);

      // 关闭显示 → 工具浮窗照常可用；选区已清除（无「清除选区」），可重新开始选区。
      await tester.tapAt(const Offset(100, 300));
      await _waitOverlayClosed(tester);
      await _openMapTools(tester);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-selection-clear')),
        findsNothing,
      );
      expect(find.text('开始选区'), findsOneWidget);
      await tester.tapAt(const Offset(100, 300));
      await _waitOverlayClosed(tester);
      expect(controller.loads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '透视投影（显示浮窗）：默认正交 / 关；整行与装饰 Switch 均单击只切一次；透视下切密度 / 着色 / 背景保持；相机 / 旋转中心 / 轨迹保留；不重载；恢复默认回正交 + 超密',
    (tester) async {
      final file = _writePcd(sandbox, 'persp.pcd', points: 8);
      _writeTrajectorySidecar(sandbox, 'persp.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'persp.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(await _waitFor(tester, () => controller.hasTrajectory), isTrue);
      expect(controller.loads, 1);

      // 默认：正交投影（perspective = false）+ 超密密度；四档不变。
      expect(controller.perspective, isFalse);
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(kViewerDefaultDensity, ViewerDensity.ultra);
      expect(ViewerDensity.values.length, 4);
      expect(_trajectoryFigures(controller).pathLines, 3);

      // 相机 + 非原点 pivot：投影 / 密度 / 着色切换都应保留。
      controller.camera.update(
        rotationX: 28,
        rotationY: 110,
        translation: const Offset(5, -3),
        userScale: 4.5,
      );
      await tester.pump(const Duration(milliseconds: 60));
      final localPivot = _nearestNonOriginScreen(controller);
      expect(localPivot, isNotNull);
      controller.pickPivotAt(localPivot!);
      await tester.pump();
      expect(controller.pivotViewer.length, greaterThan(0));
      final pivotBefore = controller.pivotSource.clone();
      await _flushSnackBars(tester);

      void expectCameraPivotTrajectoryKept() {
        expect(controller.rotationX, 28);
        expect(controller.rotationY, 110);
        expect(controller.translation, const Offset(5, -3));
        expect(controller.userScale, 4.5);
        expect(controller.pivotSource.x, closeTo(pivotBefore.x, 1e-9));
        expect(controller.pivotSource.y, closeTo(pivotBefore.y, 1e-9));
        expect(controller.pivotSource.z, closeTo(pivotBefore.z, 1e-9));
        expect(controller.hasTrajectory, isTrue);
        expect(controller.trajectoryVisible, isTrue);
        expect(_trajectoryFigures(controller).pathLines, 3);
        expect(controller.loads, 1, reason: '投影 / 密度 / 着色切换不重载 PCD');
      }

      // 打开「显示」→ 透视投影行默认关 = 正交。
      await _openOverlay(tester);
      final rowFinder = find.byKey(
        const ValueKey<String>('viewer-toggle-perspective'),
      );
      expect(rowFinder, findsOneWidget);
      expect(find.text('透视投影'), findsOneWidget);
      final switchFinder = find.descendant(
        of: rowFinder,
        matching: find.byType(Switch),
      );
      expect(switchFinder, findsOneWidget);
      expect(tester.widget<Switch>(switchFinder).value, isFalse);
      expect(find.text('正交'), findsOneWidget);
      expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
      expect(find.text('透视'), findsNothing);
      // 装饰性 Switch 被 IgnorePointer 包住（点击穿透到整行，只切一次）。
      expect(
        find.descendant(of: rowFinder, matching: find.byType(IgnorePointer)),
        findsWidgets,
      );
      // 打开显示浮窗不影响投影 / 相机 / pivot / 轨迹。
      expect(controller.perspective, isFalse);
      expectCameraPivotTrajectoryKept();

      // 点整行 → 透视开；显示设置类字段不变（仍超密 / 距离着色 / 1.2px）。
      await tester.ensureVisible(rowFinder);
      await tester.pump();
      await tester.tap(find.text('透视投影'));
      await tester.pump();
      expect(controller.perspective, isTrue);
      expect(tester.widget<Switch>(switchFinder).value, isTrue);
      expect(find.text('透视'), findsOneWidget);
      expect(find.text('正交'), findsNothing);
      expect(find.text('开：透视（近大远小）'), findsOneWidget);
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(controller.settings.colorMode, ViewerColorMode.distance);
      expect(controller.settings.pointWidth, 1.2);
      expect(controller.settings.showAxes, isTrue);
      expect(controller.settings.showTrajectory, isTrue);
      expectCameraPivotTrajectoryKept();

      // 点装饰性 Switch 本身 → 只切一次 → 回正交（不会双切换）。
      await tester.tap(switchFinder);
      await tester.pump();
      expect(controller.perspective, isFalse);
      expect(tester.widget<Switch>(switchFinder).value, isFalse);
      expect(find.text('正交'), findsOneWidget);
      expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
      expect(find.text('透视'), findsNothing);

      // 再开透视 → 切稀疏密度 / 高度着色 / 深蓝背景 → 投影保持；
      // 相机 / pivot / 轨迹仍保留、不重载。
      await tester.tap(find.text('透视投影'));
      await tester.pump();
      expect(controller.perspective, isTrue);
      await _tapPanelKey(tester, 'viewer-density-sparse');
      expect(controller.settings.density, ViewerDensity.sparse);
      expect(controller.perspective, isTrue, reason: '切密度后透视状态保持');
      expect(tester.widget<Switch>(switchFinder).value, isTrue);
      expect(find.text('透视'), findsOneWidget);
      expectCameraPivotTrajectoryKept();
      await _tapPanelKey(tester, 'viewer-color-height');
      expect(controller.settings.colorMode, ViewerColorMode.height);
      expect(controller.perspective, isTrue, reason: '切着色后透视状态保持');
      expect(tester.widget<Switch>(switchFinder).value, isTrue);
      expectCameraPivotTrajectoryKept();
      await _tapPanelKey(tester, 'viewer-bg-deepBlue');
      expect(controller.settings.background, ViewerBackground.deepBlue);
      expect(controller.perspective, isTrue, reason: '切背景后透视状态保持');
      expectCameraPivotTrajectoryKept();

      // 恢复默认：投影回正交（关）、密度回超密、着色距离着色；相机 / pivot 保留。
      await _tapPanelKey(tester, 'viewer-reset-defaults');
      expect(controller.perspective, isFalse, reason: '恢复默认重置为正交投影');
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(controller.settings.colorMode, ViewerColorMode.distance);
      expect(controller.settings.background, ViewerBackground.black);
      expect(tester.widget<Switch>(switchFinder).value, isFalse);
      expect(find.text('正交'), findsOneWidget);
      expect(find.text('关：正交（边界更清晰）'), findsOneWidget);
      expect(
        tester
            .widget<PtChoiceChip>(
              find.byKey(const ValueKey<String>('viewer-density-ultra')),
            )
            .selected,
        isTrue,
      );
      expectCameraPivotTrajectoryKept();
      await _flushSnackBars(tester);

      // 关闭浮窗：工具恢复；投影 / 相机 / pivot / 轨迹保留。
      await tester.tapAt(_mapTap);
      await _waitOverlayClosed(tester);
      expect(find.byKey(_mapToolsKey), findsOneWidget);
      expect(controller.perspective, isFalse);
      expectCameraPivotTrajectoryKept();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '旧 12 列侧车（无姿态 / 重力）：不激活设备位姿相机，初始仍为全局 3.0× 自由视角；分析条含聚焦 / 热力；热力 → 灰色「无法判断」（不崩溃、无百分比）；无「回到设备视角」',
    (tester) async {
      final file = _writePcd(sandbox, 'legacy12.pcd', points: 8);
      _writeTrajectorySidecar(sandbox, 'legacy12.pcd');
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'legacy12.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(await _waitFor(tester, () => controller.hasTrajectory), isTrue);
      await _flushSnackBars(tester);
      expect(controller.loads, 1);
      expect(controller.sourcePointCount, 8);
      expect(controller.trajectoryPointCount, 4);

      // 旧侧车无姿态 / 重力：不激活位姿相机，仍为全局 3.0× 自由视角。
      expect(controller.hasDevicePose, isFalse);
      expect(controller.poseCameraActive, isFalse);
      expect(controller.followEnabled, isFalse);
      expect(controller.pivotViewer.length, 0);
      expect(controller.pivotSource.length, closeTo(0, 1e-9));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.translation, Offset.zero);
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.rotationY, kViewerInitialRotationY);
      // 场景边界仍是全局包围盒（不是位姿相机的 ±15 局部窗口）。
      expect(controller.sceneBounds.max.x, lessThan(15.0));
      expect(controller.sceneBounds.max.y, lessThan(15.0));
      expect(controller.sceneBounds.max.z, lessThan(15.0));
      expect(controller.followRange, ViewerFollowRange.standard);

      // 分析条（左下）在：聚焦 / 热力；无「回到设备视角」；无图例 / 状态卡。
      expect(
        find.byKey(const ValueKey<String>('viewer-analysis-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-status')),
        findsNothing,
      );
      // 右下四工具仍在，且与左下分析条不重叠（分析条在工具行上方）。
      expect(find.byType(CapturePillButton), findsNWidgets(4));
      final barRect = tester.getRect(
        find.byKey(const ValueKey<String>('viewer-analysis-bar')),
      );
      for (final key in const <String>[
        'pcd-viewer-fit',
        'pcd-viewer-map-tools',
        'pcd-viewer-display',
        'pcd-viewer-fullscreen',
      ]) {
        final toolRect = tester.getRect(find.byKey(ValueKey<String>(key)));
        expect(
          barRect.bottom,
          lessThanOrEqualTo(toolRect.top),
          reason: '分析条不应与 $key 重叠',
        );
      }
      expect(barRect.left, greaterThanOrEqualTo(0));
      expect(barRect.right, lessThanOrEqualTo(800));
      expect(barRect.bottom, lessThanOrEqualTo(360));

      // 热力（旧数据无重力）：灰色「无法判断：…」，四类计数不出现，无百分比。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(controller.coverageEnabled, isTrue);
      final r = controller.coverageResult;
      expect(r, isNotNull);
      expect(r!.available, isFalse);
      expect(r.reason, contains('重力'));
      expect(r.poseCount, 4, reason: '4 个 tracked 位姿仍喂给覆盖分析');
      expect(r.cells, isEmpty);
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
            )
            .data,
        '无法判断：${r.reason}',
      );
      for (final rowKey in const <String>[
        'viewer-coverage-legend-sufficient',
        'viewer-coverage-legend-weak',
        'viewer-coverage-legend-noEvidence',
        'viewer-coverage-legend-unknown',
      ]) {
        expect(
          find.byKey(ValueKey<String>(rowKey)),
          findsNothing,
          reason: rowKey,
        );
      }
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-note')),
        findsNothing,
      );
      expect(find.textContaining('%'), findsNothing);
      expect(tester.takeException(), isNull);
      // 视图 / 点云 / 加载次数不变。
      expect(controller.poseCameraActive, isFalse);
      expect(controller.pivotViewer.length, 0);
      expect(controller.loads, 1);
      expect(controller.renderedPointCount, controller.displayPointCount);

      // 再点热力 → 关闭，图例消失、结果清空。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(controller.coverageEnabled, isFalse);
      expect(controller.coverageResult, isNull);
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsNothing,
      );

      // 聚焦：状态卡出现（未选区域）；退出 → 状态卡消失、不筛选点云。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-focus-toggle')),
      );
      await tester.pump();
      expect(controller.focusModeEnabled, isTrue);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-focus-status')),
            )
            .data,
        '聚焦模式 · 轻点画布选择关注区域 · 0.6m',
      );
      await tester.tap(find.byKey(const ValueKey<String>('viewer-focus-exit')));
      await tester.pump();
      expect(controller.focusModeEnabled, isFalse);
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-status')),
        findsNothing,
      );
      expect(controller.renderedPointCount, controller.displayPointCount);
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '新 15 列侧车（姿态 + 重力）：设备位姿相机激活（末位姿 / 局部 ±15 / 3.0× / 标准 5m）；分析条热力可用（4 类计数 + 图例、无百分比）；画布轻点聚焦不筛选；手动拖动后「回到设备视角」可恢复位姿跟随',
    (tester) async {
      final file = _writePcd(sandbox, 'posed.pcd', points: 12);
      _writePoseSidecar(
        sandbox,
        'posed.pcd',
        poses: <List<double>>[
          _poseRow(0.2, 0.1, 0.0),
          _poseRow(0.6, 0.2, 0.05),
          _poseRow(1.1, 0.35, 0.1),
          _poseRow(1.5, 0.5, 0.15),
        ],
        untrackedRows: 2,
      );
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'posed.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(
        await _waitFor(
          tester,
          () => controller.hasTrajectory && controller.hasDevicePose,
        ),
        isTrue,
      );
      await _flushSnackBars(tester);
      expect(controller.loads, 1);
      expect(controller.sourcePointCount, 12);
      expect(controller.displayPointCount, 12);
      expect(controller.trajectoryPointCount, 4);
      expect(_trajectoryFigures(controller).pathLines, 3);

      // 设备位姿相机：末个 tracked 完整位姿 = (1.5, 0.5, 0.15)（untracked 行被忽略）。
      expect(controller.hasDevicePose, isTrue);
      expect(controller.poseCameraActive, isTrue);
      expect(controller.followEnabled, isTrue);
      expect(controller.followRange, ViewerFollowRange.standard);
      expect(controller.followRangeMeters, 5.0);
      expect(controller.pivotViewer.x, closeTo(1.5, 1e-6));
      expect(controller.pivotViewer.y, closeTo(0.15, 1e-6));
      expect(controller.pivotViewer.z, closeTo(-0.5, 1e-6));
      expect(controller.pivotSource.x, closeTo(1.5, 1e-6));
      expect(controller.pivotSource.y, closeTo(0.5, 1e-6));
      expect(controller.pivotSource.z, closeTo(0.15, 1e-6));
      // 局部跟随窗口 ±15（5m × 3.0× 默认缩放），默认相机参数。
      expect(controller.sceneBounds.min.x, closeTo(-15.0, 1e-6));
      expect(controller.sceneBounds.min.y, closeTo(-15.0, 1e-6));
      expect(controller.sceneBounds.min.z, closeTo(-15.0, 1e-6));
      expect(controller.sceneBounds.max.x, closeTo(15.0, 1e-6));
      expect(controller.sceneBounds.max.y, closeTo(15.0, 1e-6));
      expect(controller.sceneBounds.max.z, closeTo(15.0, 1e-6));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.translation, Offset.zero);
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.rotationY, kViewerInitialRotationY);
      expect(controller.settings.density, ViewerDensity.ultra);
      expect(controller.settings.colorMode, ViewerColorMode.distance);
      // 概览摘要仍按原始 / 显示点数；展开后轨迹 4 点、着色距离着色。
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 12 · 显示: 12',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('pcd-viewer-fact-trajectory')),
            )
            .data,
        '4 点',
      );
      // 收起概览恢复画布尺寸（便于聚焦点选 / 拖动）。
      await tester.tap(
        find.byKey(const ValueKey<String>('pcd-viewer-overview-toggle')),
      );
      await tester.pump();
      final canvasRect = tester.getRect(find.byType(PointCloudViewer));

      // 分析条：聚焦 / 热力；位姿跟随中无「回到设备视角」；工具 4 个仍在且不重叠。
      expect(
        find.byKey(const ValueKey<String>('viewer-analysis-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsNothing,
      );
      expect(find.byType(CapturePillButton), findsNWidgets(4));

      // 热力：可用；4 类计数 = 候选格总和；涵盖全部源点 + 4 个位姿；无百分比。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(controller.coverageEnabled, isTrue);
      final r = controller.coverageResult;
      expect(r, isNotNull);
      expect(r!.available, isTrue);
      expect(r.reason, isEmpty);
      expect(r.poseCount, 4);
      expect(r.totalPointCount, 12);
      expect(r.ignoredPointCount, 0);
      expect(r.cellMeters, 1.0);
      expect(r.evaluationRangeMeters, greaterThan(0));
      expect(r.upViewer, isNotNull);
      expect(r.upViewer!.x, closeTo(0, 1e-6));
      expect(r.upViewer!.y, closeTo(1, 1e-6));
      expect(r.upViewer!.z, closeTo(0, 1e-6));
      expect(r.cells, isNotEmpty);
      expect(r.candidateCellCount, r.cells.length);
      expect(
        r.sufficientCount + r.weakCount + r.noEvidenceCount + r.unknownCount,
        r.candidateCellCount,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
        findsNothing,
      );
      final legendTexts = <String, String>{
        'viewer-coverage-legend-sufficient': '证据充分 ${r.sufficientCount}',
        'viewer-coverage-legend-weak': '覆盖不足 ${r.weakCount}',
        'viewer-coverage-legend-noEvidence': '无有效点 ${r.noEvidenceCount}',
        'viewer-coverage-legend-unknown': '无法判断 ${r.unknownCount}',
      };
      for (final entry in legendTexts.entries) {
        final rowFinder = find.byKey(ValueKey<String>(entry.key));
        expect(rowFinder, findsOneWidget, reason: entry.key);
        expect(
          find.descendant(of: rowFinder, matching: find.text(entry.value)),
          findsOneWidget,
          reason: '${entry.key} → ${entry.value}',
        );
      }
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-coverage-note')),
            )
            .data,
        '局部覆盖评估 · 非完成率',
      );
      // 窗口模式使用紧凑分析条：省略 R 说明（保留 4 类计数 + 「非完成率」注记 +
      // 全部按钮 / 状态）；R 说明只在全屏完整版显示。无百分比。
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-radius')),
        findsNothing,
        reason: '窗口模式紧凑分析条省略 R 说明',
      );
      expect(find.textContaining('%'), findsNothing);
      // 热力只叠加：点云 / 相机 / 位姿 / 加载次数不变。
      expect(controller.renderedPointCount, controller.displayPointCount);
      expect(controller.poseCameraActive, isTrue);
      expect(controller.pivotSource.x, closeTo(1.5, 1e-6));
      expect(controller.loads, 1);
      expect(tester.takeException(), isNull);

      // 聚焦：开启 → 状态卡；轻点画布右侧的一个投影点 → 选中焦点区域；
      // 不筛选点云（渲染点数不变）；清除 → 仍聚焦但无选区；退出 → 关闭。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-focus-toggle')),
      );
      await tester.pump();
      expect(controller.focusModeEnabled, isTrue);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-focus-status')),
            )
            .data,
        '聚焦模式 · 轻点画布选择关注区域 · 0.6m',
      );
      // 分析条（含状态卡 / 图例）在左下、工具在右下：找一个不在二者遮挡范围内
      // 的投影点轻点（位姿相机下所有点在同一竖线上，不能用固定 x 判断）。
      final barRect = tester.getRect(
        find.byKey(const ValueKey<String>('viewer-analysis-bar')),
      );
      final toolTop = tester
          .getRect(find.byKey(const ValueKey<String>('pcd-viewer-fit')))
          .top;
      final barCovered = find.byKey(
        const ValueKey<String>('viewer-analysis-bar'),
      );
      expect(barCovered, findsOneWidget);
      Offset? focusTarget;
      var bestScore = -1.0;
      for (final p in controller.renderedPoints) {
        final local = controller.projectToScreen(p.position);
        if (local == null) continue;
        final global = canvasRect.topLeft + local;
        final underBar =
            global.dx >= barRect.left - 8 &&
            global.dx <= barRect.right + 8 &&
            global.dy >= barRect.top - 8 &&
            global.dy <= barRect.bottom + 8;
        if (underBar) continue;
        if (global.dy >= toolTop - 8) continue;
        if (global.dx < canvasRect.left + 8 ||
            global.dx > canvasRect.right - 8 ||
            global.dy < canvasRect.top + 8 ||
            global.dy > canvasRect.bottom - 8) {
          continue;
        }
        final score = global.dx + (global.dy < barRect.top ? 40 : 0);
        if (score > bestScore) {
          bestScore = score;
          focusTarget = global;
        }
      }
      expect(
        focusTarget,
        isNotNull,
        reason: '需要分析条 / 工具之外可点的投影点；bar=$barRect canvas=$canvasRect',
      );
      await tester.tapAt(focusTarget!);
      await tester.pump();
      expect(controller.focusModeEnabled, isTrue);
      expect(controller.focusHasSelection, isTrue);
      final focusCount = controller.focusState.selectedCount;
      expect(focusCount, greaterThan(0));
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-focus-status')),
            )
            .data,
        '聚焦中 · 0.6m · 已选中 $focusCount 点 · 轻点画布重新选择',
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-clear')),
        findsOneWidget,
      );
      expect(controller.renderedPointCount, controller.displayPointCount);
      expect(controller.poseCameraActive, isTrue);
      expect(controller.loads, 1);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-focus-clear')),
      );
      await tester.pump();
      expect(controller.focusModeEnabled, isTrue);
      expect(controller.focusHasSelection, isFalse);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-focus-status')),
            )
            .data,
        '聚焦模式 · 轻点画布选择关注区域 · 0.6m',
      );
      await tester.tap(find.byKey(const ValueKey<String>('viewer-focus-exit')));
      await tester.pump();
      expect(controller.focusModeEnabled, isFalse);
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-status')),
        findsNothing,
      );

      // 单指拖动 → 交还轨道相机（离开位姿跟随，不跳变），「回到设备视角」出现。
      final drag = await tester.startGesture(const Offset(640, 200));
      await drag.moveBy(const Offset(-28, 0));
      await tester.pump(const Duration(milliseconds: 30));
      await drag.moveBy(const Offset(-28, 8));
      await tester.pump(const Duration(milliseconds: 30));
      await drag.up();
      await tester.pump();
      expect(controller.hasDevicePose, isTrue);
      expect(controller.followEnabled, isFalse);
      expect(controller.poseCameraActive, isFalse);
      expect(controller.pivotViewer.x, closeTo(1.5, 1e-6));
      expect(controller.pivotViewer.y, closeTo(0.15, 1e-6));
      expect(controller.pivotViewer.z, closeTo(-0.5, 1e-6));
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsOneWidget,
      );
      // 点「回到设备视角」→ 重新进入设备位姿相机（末位姿 / 局部 ±15 / 默认相机）。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
      );
      await tester.pump();
      expect(controller.followEnabled, isTrue);
      expect(controller.poseCameraActive, isTrue);
      expect(controller.hasDevicePose, isTrue);
      expect(controller.pivotSource.x, closeTo(1.5, 1e-6));
      expect(controller.pivotSource.y, closeTo(0.5, 1e-6));
      expect(controller.pivotSource.z, closeTo(0.15, 1e-6));
      expect(controller.sceneBounds.max.x, closeTo(15.0, 1e-6));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.translation, Offset.zero);
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsNothing,
      );
      expect(controller.loads, 1);
      expect(tester.takeException(), isNull);

      // 关闭热力：图例消失、结果清空；相机 / 位姿保持。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(controller.coverageEnabled, isFalse);
      expect(controller.coverageResult, isNull);
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsNothing,
      );
      expect(controller.poseCameraActive, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      await _flushSnackBars(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '重新加载（新侧车 ↔ 旧侧车）：新 → 位姿相机激活、轨迹 / 热力随新数据重算；重载到旧 12 列 → resetDevicePose 回全局 3.0× 视角、旧位姿不泄漏、热力转「无法判断」；再重载新侧车 → 重新激活',
    (tester) async {
      final file = _writePcd(sandbox, 'posed_reload.pcd', points: 8);
      _writePoseSidecar(
        sandbox,
        'posed_reload.pcd',
        poses: <List<double>>[
          _poseRow(0.3, 0.1, 0.0),
          _poseRow(0.9, 0.3, 0.1),
          _poseRow(1.4, 0.6, 0.15),
          _poseRow(2.0, 0.8, 0.2),
        ],
      );
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'posed_reload.pcd',
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(
        await _waitFor(
          tester,
          () => controller.hasTrajectory && controller.hasDevicePose,
        ),
        isTrue,
      );
      expect(controller.loads, 1);
      expect(controller.poseCameraActive, isTrue);
      expect(controller.pivotSource.x, closeTo(2.0, 1e-6));
      expect(controller.pivotSource.y, closeTo(0.8, 1e-6));
      expect(controller.pivotSource.z, closeTo(0.2, 1e-6));
      expect(controller.trajectoryViewer.last.x, closeTo(2.0, 1e-6));
      expect(controller.trajectoryViewer.last.z, closeTo(-0.8, 1e-6));

      // 开热力（新位姿 + 重力可用）。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(controller.coverageEnabled, isTrue);
      expect(controller.coverageResult!.available, isTrue);
      expect(controller.coverageResult!.poseCount, 4);
      expect(controller.coverageResult!.totalPointCount, 8);

      // 磁盘改写：PCD → 10 点；侧车 → 旧 12 列（无姿态 / 重力）。
      file.writeAsStringSync(_asciiPcd(points: 10));
      _writeTrajectorySidecar(sandbox, 'posed_reload.pcd');

      // 打开「工具」→ 分析条 / 工具一起让位；重新加载。
      await _openMapTools(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-analysis-bar')),
        findsNothing,
        reason: '浮窗打开时分析条让位',
      );
      expect(find.byKey(_mapToolsKey), findsNothing);
      final reloadFinder = find.byKey(
        const ValueKey<String>('viewer-map-reload'),
      );
      await tester.ensureVisible(reloadFinder);
      await tester.pump();
      await tester.tap(reloadFinder);
      await tester.pump();
      expect(controller.isLoading, isTrue);
      final reloadedOld = await _waitFor(
        tester,
        () =>
            !controller.isLoading &&
            controller.sourcePointCount == 10 &&
            controller.trajectoryViewer.isNotEmpty &&
            controller.trajectoryViewer.last.z == -1.0,
      );
      expect(reloadedOld, isTrue, reason: '重载应读到 10 点 + 旧 12 列侧车轨迹');
      expect(controller.loads, 2);
      // 旧位姿相机不泄漏：回到全局自由视角（原点 pivot / 3.0× / 全局边界）。
      expect(controller.hasDevicePose, isFalse, reason: '旧位姿应被清除');
      expect(controller.poseCameraActive, isFalse);
      expect(controller.followEnabled, isFalse);
      expect(controller.pivotViewer.length, 0);
      expect(controller.pivotSource.length, closeTo(0, 1e-9));
      expect(controller.sceneBounds.max.x, lessThan(15.0));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.rotationX, kViewerInitialRotationX);
      expect(controller.translation, Offset.zero);
      // 轨迹换成旧侧车（4 tracked，末点世界 (2,1,0) → viewer (2,0,-1)）。
      expect(controller.hasTrajectory, isTrue);
      expect(controller.trajectoryPointCount, 4);
      expect(controller.trajectoryViewer.last.x, closeTo(2.0, 1e-6));
      expect(controller.trajectoryViewer.last.y, closeTo(0.0, 1e-6));
      expect(controller.trajectoryViewer.last.z, closeTo(-1.0, 1e-6));
      expect(_trajectoryFigures(controller).pathLines, 3);
      // 热力仍开启但输入已更新为旧数据（无重力）→ 立即转为「无法判断」。
      expect(controller.coverageEnabled, isTrue);
      final oldCov = controller.coverageResult;
      expect(oldCov, isNotNull);
      expect(oldCov!.available, isFalse);
      expect(oldCov.reason, contains('重力'));
      expect(oldCov.poseCount, 4);
      // 面板保持打开；概览 / 统计已更新（原始 10）。
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.byType(MapToolsPanel), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-info-source')),
            )
            .data,
        '10',
      );
      expect(find.text('已重新加载'), findsOneWidget);
      await _flushSnackBars(tester);
      // 关闭面板（点画布左侧）→ 分析条 / 工具恢复；热力显示灰色无法判断；
      // 无「回到设备视角」（旧地图没有设备位姿）。
      await tester.tapAt(const Offset(100, 270));
      await _waitOverlayClosed(tester);
      expect(find.byKey(_mapToolsKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('viewer-analysis-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
            )
            .data,
        '无法判断：${oldCov.reason}',
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsNothing,
      );
      expect(find.byType(CapturePillButton), findsNWidgets(4));
      expect(find.textContaining('%'), findsNothing);
      expect(tester.takeException(), isNull);

      // 再次改写：PCD → 8 点；新 15 列侧车（2 个 tracked 位姿，末位姿 (0.6,0.2,0.1)）。
      file.writeAsStringSync(_asciiPcd(points: 8));
      _writePoseSidecar(
        sandbox,
        'posed_reload.pcd',
        poses: <List<double>>[_poseRow(0.1, 0.0, 0.0), _poseRow(0.6, 0.2, 0.1)],
        untrackedRows: 1,
      );
      await _openMapTools(tester);
      expect(find.byKey(_mapToolsKey), findsNothing);
      final reloadFinder2 = find.byKey(
        const ValueKey<String>('viewer-map-reload'),
      );
      await tester.ensureVisible(reloadFinder2);
      await tester.pump();
      await tester.tap(reloadFinder2);
      await tester.pump();
      final reloadedNew = await _waitFor(
        tester,
        () =>
            !controller.isLoading &&
            controller.sourcePointCount == 8 &&
            controller.hasDevicePose &&
            controller.trajectoryPointCount == 2,
      );
      expect(reloadedNew, isTrue, reason: '重载应重新激活新侧车的设备位姿相机');
      expect(controller.loads, 3);
      expect(controller.poseCameraActive, isTrue);
      expect(controller.followEnabled, isTrue);
      expect(controller.pivotSource.x, closeTo(0.6, 1e-6));
      expect(controller.pivotSource.y, closeTo(0.2, 1e-6));
      expect(controller.pivotSource.z, closeTo(0.1, 1e-6));
      expect(controller.sceneBounds.max.x, closeTo(15.0, 1e-6));
      expect(controller.sceneBounds.min.x, closeTo(-15.0, 1e-6));
      expect(controller.userScale, kViewerDefaultUserScale);
      expect(controller.hasTrajectory, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 1);
      // 热力按新点云 + 新位姿立即重算：可用、2 位姿、覆盖全部 8 个源点。
      final newCov = controller.coverageResult;
      expect(newCov, isNotNull);
      expect(newCov!.available, isTrue);
      expect(newCov.poseCount, 2);
      expect(newCov.totalPointCount, 8);
      expect(controller.coverageEnabled, isTrue);
      expect(find.byKey(_overlayKey), findsOneWidget);
      expect(find.text('已重新加载'), findsOneWidget);
      await _flushSnackBars(tester);

      // 关闭面板 → 分析条显示可用图例；无「回到设备视角」（跟随中）。
      await tester.tapAt(const Offset(100, 270));
      await _waitOverlayClosed(tester);
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-note')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-return-device-view')),
        findsNothing,
      );
      expect(find.byType(CapturePillButton), findsNWidgets(4));
      expect(find.textContaining('%'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '800×360 + 1.3× 字体（窗口模式，新位姿侧车）：分析条 + 可用热力图例 + 聚焦状态卡仍完全落在画布内、位于工具行上方、不溢出',
    (tester) async {
      final file = _writePcd(sandbox, 'compact_pose.pcd', points: 12);
      _writePoseSidecar(
        sandbox,
        'compact_pose.pcd',
        poses: <List<double>>[
          _poseRow(0.2, 0.1, 0.0),
          _poseRow(0.6, 0.2, 0.05),
          _poseRow(1.1, 0.35, 0.1),
          _poseRow(1.5, 0.5, 0.15),
        ],
      );
      final controller = _CountingViewerController();
      addTearDown(controller.dispose);
      _setSurface(tester);
      await tester.pumpWidget(
        _wrap(
          PcdViewerPage(
            filePath: file.path,
            fileName: 'compact_pose.pcd',
            controller: controller,
          ),
          textScale: 1.3,
        ),
      );
      await tester.pump();
      await _waitForOutcome(tester);
      expect(
        await _waitFor(
          tester,
          () => controller.hasDevicePose && controller.hasTrajectory,
        ),
        isTrue,
      );
      await _flushSnackBars(tester);
      expect(controller.poseCameraActive, isTrue);
      final canvasRect = tester.getRect(find.byType(PointCloudViewer));
      final barFinder = find.byKey(
        const ValueKey<String>('viewer-analysis-bar'),
      );
      expect(barFinder, findsOneWidget);
      final toolTop = tester.getRect(find.byKey(_fitKey)).top;
      final bar0 = tester.getRect(barFinder);
      expect(bar0.left, greaterThanOrEqualTo(0));
      expect(bar0.right, lessThanOrEqualTo(800));
      expect(
        bar0.top,
        greaterThanOrEqualTo(canvasRect.top),
        reason: '初始分析条应在画布内（canvas=${canvasRect.top} bar=${bar0.top}）',
      );
      expect(bar0.bottom, lessThanOrEqualTo(toolTop));
      expect(find.textContaining('%'), findsNothing);
      expect(tester.takeException(), isNull);

      // 可用热力图例（4 类计数 + 说明 + R 说明）+ 聚焦状态卡 → 最高状态。
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-focus-toggle')),
      );
      await tester.pump();
      expect(controller.coverageResult, isNotNull);
      expect(controller.coverageResult!.available, isTrue);
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('viewer-focus-status')),
        findsOneWidget,
      );
      expect(find.textContaining('%'), findsNothing);
      final bar1 = tester.getRect(barFinder);
      expect(bar1.left, greaterThanOrEqualTo(0));
      expect(bar1.right, lessThanOrEqualTo(800));
      expect(
        bar1.top,
        greaterThanOrEqualTo(canvasRect.top),
        reason:
            '最高状态分析条顶部不应被画布裁切（canvas=${canvasRect.top} bar=${bar1.top} h=${bar1.height}）',
      );
      expect(
        bar1.bottom,
        lessThanOrEqualTo(toolTop),
        reason: '分析条不应与工具重叠（bar=${bar1.bottom} tools=$toolTop）',
      );
      expect(tester.takeException(), isNull);
      // 收起叠层，恢复。
      await tester.tap(find.byKey(const ValueKey<String>('viewer-focus-exit')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('viewer-coverage-legend')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '四工具布局：914×411 与 1280×720 + 1.3× 字体下 适配 · 工具 · 显示 · 全屏 均在右下、不溢出；工具 / 显示浮窗右侧停靠；显示浮窗滚到底（恢复默认）含透视投影行不溢出且可切透视',
    (tester) async {
      final file = _writePcd(sandbox, 'layout.pcd', points: 6);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final spec in <({Size size, double scale})>[
        (size: const Size(914, 411), scale: 1.0),
        (size: const Size(1280, 720), scale: 1.3),
      ]) {
        tester.view.physicalSize = spec.size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey<String>('layout-${spec.size.width}-${spec.scale}'),
            debugShowCheckedModeBanner: false,
            theme: buildPointTrailTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(spec.scale)),
              child: child!,
            ),
            home: PcdViewerPage(filePath: file.path, fileName: 'layout.pcd'),
          ),
        );
        await tester.pump();
        await _waitForOutcome(tester);
        expect(tester.takeException(), isNull);
        final w = spec.size.width;
        final h = spec.size.height;
        expect(find.byType(CapturePillButton), findsNWidgets(4));
        for (final key in const <String>[
          'pcd-viewer-fit',
          'pcd-viewer-map-tools',
          'pcd-viewer-display',
          'pcd-viewer-fullscreen',
        ]) {
          final rect = tester.getRect(find.byKey(ValueKey<String>(key)));
          expect(
            rect.left,
            greaterThanOrEqualTo(w * 0.45),
            reason: '$key left @$w',
          );
          expect(rect.right, lessThanOrEqualTo(w), reason: '$key right @$w');
          expect(
            rect.top,
            greaterThanOrEqualTo(h * 0.6),
            reason: '$key top @$h',
          );
          expect(rect.bottom, lessThanOrEqualTo(h), reason: '$key bottom @$h');
        }
        expect(tester.takeException(), isNull, reason: '四工具 @$w×$h 不应溢出');

        // v0.25：左下分析条 聚焦 / 热力 在屏内、位于右下工具行上方；
        // 展开热力（无侧车 → 无法判断图例）+ 聚焦状态卡变高后仍不溢出 / 不重叠。
        final analysisFinder = find.byKey(
          const ValueKey<String>('viewer-analysis-bar'),
        );
        expect(analysisFinder, findsOneWidget);
        final toolTop = tester
            .getRect(find.byKey(const ValueKey<String>('pcd-viewer-fit')))
            .top;
        final bar0 = tester.getRect(analysisFinder);
        expect(bar0.left, greaterThanOrEqualTo(0));
        expect(bar0.right, lessThanOrEqualTo(w));
        expect(bar0.bottom, lessThanOrEqualTo(toolTop), reason: '分析条在工具上方 @$w');
        expect(
          find.byKey(const ValueKey<String>('viewer-return-device-view')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('viewer-focus-toggle')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('viewer-coverage-legend')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('viewer-focus-status')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('viewer-coverage-unavailable')),
          findsOneWidget,
        );
        expect(find.textContaining('%'), findsNothing);
        final bar1 = tester.getRect(analysisFinder);
        expect(bar1.left, greaterThanOrEqualTo(0), reason: '分析条 left @$w');
        expect(bar1.right, lessThanOrEqualTo(w), reason: '分析条 right @$w');
        expect(bar1.top, greaterThanOrEqualTo(0), reason: '分析条 top @$w');
        expect(
          bar1.bottom,
          lessThanOrEqualTo(toolTop),
          reason: '分析条加高后仍不与工具重叠 @$w×$h',
        );
        expect(tester.takeException(), isNull, reason: '分析条加高 @$w×$h 不溢出');
        // 收起分析叠层（退出聚焦 + 关热力），恢复后续布局断言。
        await tester.tap(
          find.byKey(const ValueKey<String>('viewer-focus-exit')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('viewer-coverage-toggle')),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('viewer-focus-status')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('viewer-coverage-legend')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        // 工具浮窗：右侧停靠、不超出屏幕；浮窗打开时分析条 / 工具一起让位。
        await _openMapTools(tester);
        expect(
          find.byKey(const ValueKey<String>('viewer-analysis-bar')),
          findsNothing,
        );
        final toolsRect = tester.getRect(find.byKey(_overlayKey));
        expect(toolsRect.left, greaterThanOrEqualTo(w * 0.45));
        expect(toolsRect.right, lessThanOrEqualTo(w));
        expect(toolsRect.top, greaterThanOrEqualTo(0));
        expect(toolsRect.bottom, lessThanOrEqualTo(h));
        expect(tester.takeException(), isNull);
        await tester.tapAt(Offset(40, h * 0.55));
        await _waitOverlayClosed(tester);
        expect(find.byKey(_mapToolsKey), findsOneWidget);

        // 显示浮窗：同样右侧停靠、不超出屏幕；多了一行「透视投影」后
        // 仍可滚到底部（恢复默认），不溢出；滚回透视行可切换。
        await _openOverlay(tester);
        expect(
          find.byKey(const ValueKey<String>('viewer-analysis-bar')),
          findsNothing,
          reason: '显示浮窗打开时分析条让位',
        );
        final displayRect = tester.getRect(find.byKey(_overlayKey));
        expect(displayRect.left, greaterThanOrEqualTo(w * 0.45));
        expect(displayRect.right, lessThanOrEqualTo(w));
        expect(displayRect.bottom, lessThanOrEqualTo(h));
        expect(
          find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
          findsOneWidget,
        );
        expect(find.text('透视投影'), findsOneWidget);
        expect(tester.takeException(), isNull);
        final displayScrollable = find.descendant(
          of: find.byKey(const ValueKey<String>('viewer-settings-scroll')),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('viewer-reset-defaults')),
          140,
          scrollable: displayScrollable.first,
          maxScrolls: 40,
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '显示浮窗滚到底 @$w×$h 不应溢出');
        expect(
          find.byKey(const ValueKey<String>('viewer-reset-defaults')),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
          -140,
          scrollable: displayScrollable.first,
          maxScrolls: 40,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('透视投影'));
        await tester.pump();
        final perspectiveSwitch = find.descendant(
          of: find.byKey(const ValueKey<String>('viewer-toggle-perspective')),
          matching: find.byType(Switch),
        );
        expect(tester.widget<Switch>(perspectiveSwitch).value, isTrue);
        expect(find.text('透视'), findsOneWidget);
        expect(find.text('开：透视（近大远小）'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tapAt(Offset(40, h * 0.55));
        await _waitOverlayClosed(tester);
        expect(find.byKey(_mapToolsKey), findsOneWidget);
        expect(find.byType(CapturePillButton), findsNWidgets(4));
        expect(tester.takeException(), isNull);
      }
    },
  );
}

/// 记录 `loadSnapshot` 调用次数：进入 / 退出全屏、开关面板、改设置都不应重新加载。
class _CountingViewerController extends PointCloudViewerController {
  int loads = 0;

  @override
  Future<bool> loadSnapshot(String path) {
    loads++;
    return super.loadSnapshot(path);
  }
}
