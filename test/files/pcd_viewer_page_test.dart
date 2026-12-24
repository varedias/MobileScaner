import 'dart:io';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/files/capture_style.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/ui/viewer_settings_page.dart';
import 'package:pointtrail_flutter/ui/widgets/overlay_panel.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';

const ValueKey<String> _displayKey = ValueKey<String>('pcd-viewer-display');
const ValueKey<String> _fitKey = ValueKey<String>('pcd-viewer-fit');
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

Future<void> _openOverlay(WidgetTester tester) async {
  await tester.tap(find.byKey(_displayKey));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 340));
  expect(find.byKey(_overlayKey), findsOneWidget);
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

    // 右下角常驻工具簇：适配 / 显示 / 全屏 三枚直接可见，无需先开菜单或面板。
    // v0.21：查看器已移除「分享」按钮（文件分享保留在「文件」页）。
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
      'pcd-viewer-display',
      'pcd-viewer-fullscreen',
    ];
    for (final key in toolKeys) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget, reason: key);
      final rect = tester.getRect(finder);
      // 三个工具都在右下角（800×360 屏幕内、y 超过中线、x 在右半屏）。
      expect(rect.right, lessThanOrEqualTo(800), reason: '$key right');
      expect(rect.bottom, lessThanOrEqualTo(360), reason: '$key bottom');
      expect(rect.left, greaterThan(380), reason: '$key left');
      expect(rect.top, greaterThan(250), reason: '$key top');
    }
    // 右下工具簇只有 3 个按钮（适配 / 显示 / 全屏），没有分享。
    expect(find.byType(CapturePillButton), findsNWidgets(3));
    expect(find.text('适配'), findsOneWidget);
    expect(find.text('显示'), findsOneWidget);
    expect(find.text('全屏'), findsOneWidget);
    expect(find.text('退出全屏'), findsNothing);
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

  testWidgets('显示设置面板：右侧停靠、保留全部查看器功能；点空白画布 / 面板返回 / 关闭 / 系统返回都会关闭面板', (
    tester,
  ) async {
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

    // 1) 打开：OverlayPanel + 真正的 ViewerSettingsPanel，查看器仍在其后。
    await _openOverlay(tester);
    expect(find.byType(OverlayPanel), findsOneWidget);
    expect(find.byType(ViewerSettingsPanel), findsOneWidget);
    expect(find.text('显示设置'), findsOneWidget);
    expect(find.byType(PointCloudViewer), findsOneWidget);
    expect(find.text('点大小'), findsOneWidget);
    expect(find.text('着色方式'), findsOneWidget);
    expect(find.text('背景'), findsOneWidget);
    expect(find.text('坐标轴'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('viewer-color-height')),
      findsOneWidget,
    );
    // v0.19：着色选项为 距离着色（默认，彩虹）/ 高度着色 / 单色；图例保持移除。
    expect(
      find.byKey(const ValueKey<String>('viewer-color-flat')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-distance')),
      findsOneWidget,
    );
    expect(find.text('距离着色'), findsOneWidget);
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    // 面板打开时右下工具暂时让位给面板，关闭后恢复。
    expect(find.byKey(_fitKey), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('viewer-bg-deepBlue')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-toggle-axes')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-selection-toggle')),
      findsOneWidget,
    );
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
    // 面板关闭后右下工具簇恢复可见（适配 / 显示 / 全屏）。
    for (final key in const <String>[
      'pcd-viewer-fit',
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
  });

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

    // v0.19：默认恢复为距离着色（彩虹）；可选 距离着色 / 高度着色 / 单色。
    expect(controller.settings.colorMode, ViewerColorMode.distance);
    expect(ViewerColorMode.values, <ViewerColorMode>[
      ViewerColorMode.distance,
      ViewerColorMode.height,
      ViewerColorMode.flat,
    ]);

    // 打开面板：三个着色选项都在，默认选中距离着色。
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

  testWidgets('800×360 + 1.3× 字体：概览展开 / 右侧面板滚动到数据概览均不溢出，点画布可关闭面板', (
    tester,
  ) async {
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

    await _openOverlay(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(ViewerSettingsPanel), findsOneWidget);

    final scrollable = find.descendant(
      of: find.byKey(const ValueKey<String>('viewer-settings-scroll')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('原始点数'),
      140,
      scrollable: scrollable.first,
      maxScrolls: 30,
    );
    await tester.pump();
    expect(find.text('原始点数'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 面板打开时点左侧未被遮挡的画布仍可关闭。
    await tester.tapAt(const Offset(100, 250));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(_overlayKey), findsNothing);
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
      'pcd-viewer-display',
      'pcd-viewer-fullscreen',
    ]) {
      final rect = tester.getRect(find.byKey(ValueKey<String>(key)));
      expect(rect.right, lessThanOrEqualTo(800), reason: '$key right @1.3x');
      expect(rect.bottom, lessThanOrEqualTo(360), reason: '$key bottom @1.3x');
      expect(rect.left, greaterThan(340), reason: '$key left @1.3x');
      expect(rect.top, greaterThan(230), reason: '$key top @1.3x');
    }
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
  });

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

    // 三个着色选项齐全（距离着色默认）；全屏下切换着色立即生效。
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
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-height')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.height);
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

  testWidgets('系统返回：全屏下先退出全屏（不离开页面），再返回才离开；全屏 + 面板时先关面板', (tester) async {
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

    // 进入全屏，再打开显示面板。
    await tester.tap(
      find.byKey(const ValueKey<String>('pcd-viewer-fullscreen')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(_backKey), findsNothing);
    expect(find.byKey(_overviewKey), findsNothing);
    await _openOverlay(tester);
    expect(find.byKey(_overlayKey), findsOneWidget);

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
    '无轨迹侧车：hasTrajectory=false、无「轨迹」事实、不画轨迹；距离着色 / 三选项 / 全屏 / 右下工具等旧行为不变',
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
      expect(controller.settings.density, ViewerDensity.standard);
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

      // 三个着色选项仍在（距离着色默认）；关闭面板。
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
    '点云密度（体素间距，非点数上限）：标准→稀疏→超密→密集→标准，显示点数随密度变化、源点全保留、不重新解析；相机 / 旋转中心 / 轨迹保留；无旧显示点数 / budget 控件',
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

      // 默认：标准密度（0.25m）；全量源点 40；显示点 = 体素抽样数（>0 且 < 40）。
      expect(controller.settings.density, ViewerDensity.standard);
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
      final dStandard = controller.displayPointCount;
      expect(dStandard, greaterThanOrEqualTo(2));
      expect(dStandard, lessThan(40), reason: '标准密度应把密集点按 0.25m 体素合并');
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
        '原始: 40 · 显示: $dStandard',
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

      // 打开显示面板：4 个密度 chip 存在；旧的 budget chip 全部不存在。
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

      void expectCameraAndPivotKept() {
        expect(controller.rotationX, 30);
        expect(controller.rotationY, 120);
        expect(controller.translation, const Offset(6, -4));
        expect(controller.userScale, 5.0);
        expect(controller.pivotSource.x, closeTo(pivotBefore.x, 1e-9));
        expect(controller.pivotSource.y, closeTo(pivotBefore.y, 1e-9));
        expect(controller.pivotSource.z, closeTo(pivotBefore.z, 1e-9));
      }

      // 稀疏（0.40m）：比标准更少；源点仍 40；不重新加载；轨迹 / 相机 / pivot 保留。
      await _tapPanelKey(tester, 'viewer-density-sparse');
      expect(controller.settings.density, ViewerDensity.sparse);
      final dSparse = controller.displayPointCount;
      expect(dSparse, greaterThanOrEqualTo(1));
      expect(dSparse, lessThan(dStandard));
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

      // 超密（0.08m）：最多，但不超过源点 40；依然不解析、保留状态。
      await _tapPanelKey(tester, 'viewer-density-ultra');
      expect(controller.settings.density, ViewerDensity.ultra);
      final dUltra = controller.displayPointCount;
      expect(dUltra, greaterThan(dStandard));
      expect(dUltra, lessThanOrEqualTo(40));
      expect(controller.sourcePointCount, 40);
      expect(controller.loads, 1);
      expect(controller.hasTrajectory, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expectCameraAndPivotKept();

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

      // 回标准：显示点数恢复为 dStandard（同一份全量源点重新体素抽样）。
      await _tapPanelKey(tester, 'viewer-density-standard');
      expect(controller.settings.density, ViewerDensity.standard);
      expect(controller.displayPointCount, dStandard);
      expect(controller.sourcePointCount, 40);
      expect(controller.loads, 1);
      expect(controller.hasTrajectory, isTrue);
      expect(_trajectoryFigures(controller).pathLines, 3);
      expectCameraAndPivotKept();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
            .data,
        '原始: 40 · 显示: $dStandard',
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
