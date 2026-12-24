import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/ui/viewer_settings_page.dart';
import 'package:pointtrail_flutter/ui/widgets/legend_card.dart';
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

void _setSurface(WidgetTester tester, {Size size = const Size(360, 800)}) {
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
        find.byKey(_legendKey).evaluate().isNotEmpty ||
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
  await tester.pump(const Duration(milliseconds: 320));
  expect(find.byKey(_overlayKey), findsOneWidget);
}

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

  testWidgets('加载真实 ASCII PCD：显示查看器、文件名 / 点数 / 格式、图例与两个轨道按钮', (tester) async {
    final file = _writePcd(sandbox, 'demo.pcd', points: 4);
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
    expect(find.byKey(_legendKey), findsOneWidget);
    expect(find.byType(LegendCard), findsOneWidget);
    expect(find.byKey(_errorKey), findsNothing);
    expect(find.byKey(_emptyKey), findsNothing);
    expect(tester.takeException(), isNull);

    // 顶栏：文件名、点数 / 格式信息、返回与分享按钮。
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-title')),
      findsOneWidget,
    );
    expect(find.text('demo.pcd'), findsOneWidget);
    expect(find.byKey(_backKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-share')),
      findsOneWidget,
    );
    final info = tester
        .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-info')))
        .data!;
    expect(info, contains('4 点'));
    expect(info, contains('ASCII'));

    // 图例内容来自 viewer legend（默认距离着色）。
    final legendText = tester
        .widget<Text>(find.byKey(const ValueKey<String>('legend-text')))
        .data!;
    expect(legendText, startsWith('距离着色'));
    expect(find.text('适配'), findsOneWidget);
    expect(find.text('显示'), findsOneWidget);
    expect(find.byKey(_fitKey), findsOneWidget);
    expect(find.byKey(_displayKey), findsOneWidget);

    // 无运行时错误，点云包含实际渲染的点。
    final viewer = tester.widget<PointCloudViewer>(
      find.byType(PointCloudViewer),
    );
    expect(viewer.controller.hasData, isTrue);
    expect(viewer.controller.sourcePointCount, 4);
    expect(viewer.controller.displayPointCount, 4);
    expect(viewer.controller.renderedPointCount, greaterThan(0));
    expect(viewer.controller.dataType, 'ascii');
  });

  testWidgets('fileName 省略时取路径最后一段', (tester) async {
    final file = _writePcd(sandbox, 'L_20261224_140831_H.pcd');
    _setSurface(tester);
    await tester.pumpWidget(_wrap(PcdViewerPage(filePath: file.path)));
    await tester.pump();
    await _waitForOutcome(tester);
    expect(find.text('L_20261224_140831_H.pcd'), findsOneWidget);
  });

  testWidgets('显示设置面板：打开后展示全部查看器功能，点云仍可见；点空白画布 / 面板返回键 / 系统返回键都会关闭面板', (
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
    expect(find.byType(LegendCard), findsOneWidget);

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
    expect(tester.takeException(), isNull);

    // 2) 点击未被面板遮挡的画布 → 关闭。
    await tester.tapAt(const Offset(30, 180));
    await _waitOverlayClosed(tester);
    expect(find.byType(ViewerSettingsPanel), findsNothing);
    expect(find.byType(LegendCard), findsOneWidget);
    expect(find.byType(PcdViewerPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 3) 面板自己的返回按钮 → 关闭。
    await _openOverlay(tester);
    await tester.tap(find.byKey(const ValueKey<String>('overlay-back')));
    await _waitOverlayClosed(tester);
    expect(find.byType(PcdViewerPage), findsOneWidget);

    // 4) 系统返回键：先关面板，不退出页面；再按一次才退出。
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
  });

  testWidgets('注入控制器：设置面板修改着色方式 / 背景立即生效，适配重置相机与旋转中心，外部控制器不被 dispose', (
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

    // 打开面板 → 切换高度着色 + 深蓝背景。
    await _openOverlay(tester);
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-height')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.height);
    await tester.tap(find.byKey(const ValueKey<String>('viewer-bg-deepBlue')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.background, ViewerBackground.deepBlue);
    // 面板保持打开，改动生效后图例（关闭面板后）随之变化。
    expect(find.byKey(_overlayKey), findsOneWidget);
    await tester.tapAt(const Offset(30, 180));
    await _waitOverlayClosed(tester);
    final legendText = tester
        .widget<Text>(find.byKey(const ValueKey<String>('legend-text')))
        .data!;
    expect(legendText, startsWith('Z 高度'));

    // 移动相机与旋转中心 → 「适配」复位（Capture 默认视角）。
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
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.rotationX, kViewerInitialRotationX);
    expect(controller.rotationY, kViewerInitialRotationY);
    expect(controller.rotationZ, 0);
    expect(controller.translation, Offset.zero);
    expect(controller.userScale, 1.0);
    expect(controller.pivotViewer.length, 0);
    expect(controller.hasData, isTrue);
    expect(find.byType(PcdViewerPage), findsOneWidget);
  });

  testWidgets('文件缺失：显示错误卡片与重试；补上文件后重试成功加载', (tester) async {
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
    expect(find.text('点云加载失败'), findsOneWidget);
    expect(find.textContaining('PCD 文件不存在'), findsOneWidget);
    expect(find.byKey(_retryKey), findsOneWidget);
    expect(find.byType(PointCloudViewer), findsOneWidget);
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(_displayKey), findsNothing, reason: '无数据时不显示显示设置入口');
    expect(tester.takeException(), isNull);

    // 补上文件后重试 → 成功加载。
    missing.writeAsStringSync(_asciiPcd(points: 3));
    await tester.tap(find.byKey(_retryKey));
    await tester.pump();
    await _waitForOutcome(tester);
    expect(find.byKey(_errorKey), findsNothing);
    expect(find.byType(LegendCard), findsOneWidget);
    expect(find.byKey(_displayKey), findsOneWidget);
    final viewer = tester.widget<PointCloudViewer>(
      find.byType(PointCloudViewer),
    );
    expect(viewer.controller.hasData, isTrue);
    expect(viewer.controller.sourcePointCount, 3);
  });

  testWidgets('空 PCD（POINTS 0）：显示「点云为空」提示而非崩溃，返回按钮可退出', (tester) async {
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

  testWidgets('360×800 + 1.3× 字体：查看器、面板与数据概览可滚动可达，无溢出异常', (tester) async {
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
    expect(find.byType(LegendCard), findsOneWidget);

    await _openOverlay(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(ViewerSettingsPanel), findsOneWidget);

    final scrollable = find.descendant(
      of: find.byKey(const ValueKey<String>('viewer-settings-scroll')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('数据概览'),
      140,
      scrollable: scrollable.first,
      maxScrolls: 30,
    );
    await tester.pump();
    expect(find.text('数据概览'), findsOneWidget);
    expect(find.text('原始点数'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 面板打开时点空白画布仍可关闭。
    await tester.tapAt(const Offset(24, 140));
    await _waitOverlayClosed(tester);
    expect(tester.takeException(), isNull);
  });
}
