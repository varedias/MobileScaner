import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/theme.dart';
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

  testWidgets('Capture 布局：白色顶栏 / 数据概览卡 / 黑色画布 / 图例 / 适配与显示按钮', (tester) async {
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
    // v0.18：查看器不显示任何图例（LegendCard / legend-text 均不存在），
    // 画布中心保持干净。
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
    expect(find.textContaining('距离着色'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('capture-viewer-canvas')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // 顶栏：返回、文件名、适配 / 显示 / 分享图标。
    expect(find.text('demo.pcd'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-title')))
          .data,
      'demo.pcd',
    );
    expect(find.byKey(_backKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-fit-top')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-display-top')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('pcd-viewer-share')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.arrow_back_rounded), findsWidgets);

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

    // 画布上没有图例 / 近远距离标签；右下仅 适配 / 显示。
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.textContaining('近 '), findsNothing);
    expect(find.textContaining('远 '), findsNothing);
    expect(find.byKey(_fitKey), findsOneWidget);
    expect(find.byKey(_displayKey), findsOneWidget);
    expect(find.text('适配'), findsOneWidget);
    expect(find.text('显示'), findsOneWidget);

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
    // 着色事实：v0.18 默认高度着色（距离着色已移除，不再出现近 / 远标签）。
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-viewer-fact-color')),
          )
          .data,
      '高度着色',
    );
    expect(find.textContaining('距离着色'), findsNothing);
    expect(find.textContaining('近 '), findsNothing);
    expect(find.textContaining('远 '), findsNothing);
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
    // v0.18：着色选项只剩 高度着色（默认）/ 单色；没有距离着色 chip，也没有图例。
    expect(
      find.byKey(const ValueKey<String>('viewer-color-flat')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('viewer-color-distance')),
      findsNothing,
    );
    expect(find.text('距离着色'), findsNothing);
    expect(find.textContaining('距离着色'), findsNothing);
    expect(find.byKey(_legendKey), findsNothing);
    expect(find.byKey(const ValueKey<String>('legend-text')), findsNothing);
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

    // v0.18：默认着色为高度着色；距离着色模式已从共享查看器移除。
    expect(controller.settings.colorMode, ViewerColorMode.height);
    expect(ViewerColorMode.values, <ViewerColorMode>[
      ViewerColorMode.height,
      ViewerColorMode.flat,
    ]);

    // 打开面板：只有 高度着色 / 单色 两个选项，没有距离着色。
    await _openOverlay(tester);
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
      findsNothing,
    );
    expect(find.text('距离着色'), findsNothing);
    expect(find.textContaining('距离着色'), findsNothing);

    // 切到单色 → 立即生效；关闭面板后概览「着色」事实同步为 单色，且不出现图例。
    await tester.tap(find.byKey(const ValueKey<String>('viewer-color-flat')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.colorMode, ViewerColorMode.flat);
    await tester.tapAt(_mapTap);
    await _waitOverlayClosed(tester);
    expect(find.byKey(_legendKey), findsNothing, reason: 'v0.18 不再显示任何图例');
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

    // 再切回高度着色并设深蓝背景。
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
    await tester.tap(find.byKey(const ValueKey<String>('viewer-bg-deepBlue')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(controller.settings.background, ViewerBackground.deepBlue);
    expect(find.byKey(_overlayKey), findsOneWidget);
    await tester.tapAt(_mapTap);
    await _waitOverlayClosed(tester);
    expect(find.byKey(_legendKey), findsNothing);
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

    // 补上文件后重试 → 成功加载。
    missing.writeAsStringSync(_asciiPcd(points: 3));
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
  });
}
