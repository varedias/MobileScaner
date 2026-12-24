import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/files/recorded_file_card.dart';
import 'package:pointtrail_flutter/ui/library/pcd_library_page.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/ui/widgets/overlay_panel.dart';

import 'support/fake_mapping_task.dart';

String _pcd({int points = 4}) {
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
    buffer.writeln('${(i * 0.25).toStringAsFixed(2)} 0.00 0.00');
  }
  return buffer.toString();
}

/// 同步写文件：`testWidgets` 的 fake-async 区域内不能直接 await 真实 IO。
File _writePcd(
  Directory dir,
  String name, {
  int points = 4,
  DateTime? modified,
}) {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(_pcd(points: points));
  if (modified != null) file.setLastModifiedSync(modified);
  return file;
}

File _writeText(
  Directory dir,
  String name,
  String content, {
  DateTime? modified,
}) {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
  if (modified != null) file.setLastModifiedSync(modified);
  return file;
}

int _dirBytes(Directory dir) {
  var total = 0;
  for (final entity in dir.listSync()) {
    if (entity is File) total += entity.lengthSync();
  }
  return total;
}

/// 横屏真机逻辑尺寸 800×360（对应 2400×1080 @3x）。
Future<void> _pumpLibrary(
  WidgetTester tester,
  FakeMappingTask task, {
  Size size = const Size(800, 360),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildPointTrailTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: PcdLibraryPage(task: task)),
    ),
  );
  await tester.pump();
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

bool _hasKey(String key) =>
    find.byKey(ValueKey<String>(key)).evaluate().isNotEmpty;

/// 等首屏扫描完成（空状态 / 列表 / 错误三选一）。
Future<void> _waitLoaded(WidgetTester tester) async {
  final ok = await _waitFor(
    tester,
    () =>
        _hasKey('pcd-empty') ||
        _hasKey('pcd-library-error') ||
        find.byType(RecordedFileCard).evaluate().isNotEmpty,
  );
  expect(ok, isTrue, reason: '地图库首屏加载超时');
}

Future<void> _flushSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester, String fileName) async {
  final finder = find.byKey(ValueKey<String>('file-more-$fileName'));
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  late Directory sandbox;
  late Directory library;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pt_pcd_library_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}ZZ');
    library.createSync(recursive: true);
  });

  tearDown(() async {
    for (var i = 0; i < 20; i++) {
      try {
        if (await sandbox.exists()) await sandbox.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  testWidgets('空地图库：Capture 浅色页头「地图」、紧凑汇总、暂无 PCD 文件 + 短提示', (tester) async {
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);

    // 首帧处于加载态。
    expect(find.byType(CircularProgressIndicator), findsWidgets);

    await _waitLoaded(tester);
    expect(find.text('地图'), findsOneWidget);
    expect(find.text('地图库'), findsNothing);
    expect(find.text('PCD 成果 · 本地点云地图'), findsNothing);
    expect(find.byKey(const ValueKey<String>('pcd-empty')), findsOneWidget);
    expect(find.text('暂无 PCD 文件'), findsOneWidget);
    expect(find.text('建图完成后将显示在这里'), findsOneWidget);
    // 不再有长说明 / 旧空状态标题 / 空状态按钮。
    expect(find.text('还没有 PCD 建图成果'), findsNothing);
    expect(find.textContaining('到「建图」开始实时建图'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('pcd-empty-refresh')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey<String>('pcd-refresh')), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-library-summary')),
          )
          .data,
      '0 个成果 · 共 0 B',
    );
    expect(find.byType(RecordedFileCard), findsNothing);

    // 浅色页面：白色底，无深色玻璃。
    final page = tester.widget<ColoredBox>(
      find.byKey(const ValueKey<String>('pcd-library-page')),
    );
    expect(page.color, const Color(0xFFFFFFFF));
    expect(tester.takeException(), isNull);
  });

  testWidgets('outputDirectory 为 null 时显示空状态；目录就绪后自动加载', (tester) async {
    final task = FakeMappingTask();
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);
    await _waitLoaded(tester);
    expect(find.text('暂无 PCD 文件'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-library-summary')),
          )
          .data,
      '0 个成果 · 共 0 B',
    );

    _writePcd(library, 'ready.pcd', points: 5);
    task.setOutputDirectory(library.path);
    await tester.pump();
    final shown = await _waitFor(tester, () => _hasKey('pcd-card-ready.pcd'));
    expect(shown, isTrue);
    expect(find.text('ready.pcd'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('pcd-empty')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅列出 .pcd：Capture 卡片展示文件名、POINTS、大小、修改时间、汇总；按时间倒序并忽略其它文件', (
    tester,
  ) async {
    final t2 = DateTime(2026, 12, 24, 11, 0, 0);
    final t3 = DateTime(2026, 12, 24, 12, 0, 0);
    final older = _writePcd(library, 'older_map.pcd', points: 7, modified: t2);
    final newer = _writePcd(
      library,
      'L_20261224_140831_H.pcd',
      points: 1234,
      modified: t3,
    );
    // 录包 / 其它文件 / 子目录 / 隐藏 / 临时文件都不应出现。
    _writeText(library, 'recording.zz', 'zz-bytes', modified: t3);
    _writeText(library, 'raw.pcap', 'pcap-bytes', modified: t3);
    _writeText(library, 'notes.txt', 'hello', modified: t3);
    _writeText(library, '.hidden.pcd', _pcd(), modified: t3);
    _writeText(library, 'draft.tmp.pcd', _pcd(), modified: t3);
    _writePcd(
      Directory('${library.path}${Platform.pathSeparator}sub'),
      'nested.pcd',
      modified: t3,
    );

    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);
    await _waitLoaded(tester);
    final two = await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );
    expect(two, isTrue);
    expect(tester.takeException(), isNull);

    expect(find.byType(RecordedFileCard), findsNWidgets(2));
    expect(find.text('L_20261224_140831_H.pcd'), findsOneWidget);
    expect(find.text('older_map.pcd'), findsOneWidget);
    expect(find.text('recording.zz'), findsNothing);
    expect(find.text('raw.pcap'), findsNothing);
    expect(find.text('notes.txt'), findsNothing);
    expect(find.text('nested.pcd'), findsNothing);
    expect(find.text('.hidden.pcd'), findsNothing);
    expect(find.text('draft.tmp.pcd'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('pcd-card-recording.zz')),
      findsNothing,
    );

    // 最新文件在上。
    final newerTop = tester
        .getTopLeft(
          find.byKey(
            const ValueKey<String>('pcd-card-L_20261224_140831_H.pcd'),
          ),
        )
        .dy;
    final olderTop = tester
        .getTopLeft(
          find.byKey(const ValueKey<String>('pcd-card-older_map.pcd')),
        )
        .dy;
    expect(newerTop, lessThan(olderTop));

    // 卡片信息：POINTS 数量、大小、修改时间。
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('file-points-L_20261224_140831_H.pcd'),
            ),
          )
          .data,
      'POINTS 1,234',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('file-points-older_map.pcd')),
          )
          .data,
      'POINTS 7',
    );
    final newerSize = newer.lengthSync();
    final olderSize = older.lengthSync();
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('file-size-L_20261224_140831_H.pcd'),
            ),
          )
          .data,
      formatBytes(newerSize),
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(
              const ValueKey<String>('file-time-L_20261224_140831_H.pcd'),
            ),
          )
          .data,
      formatLocalDate(t3),
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('file-time-older_map.pcd')),
          )
          .data,
      formatLocalDate(t2),
    );
    // 类别徽标（均为点云）。
    expect(find.text('点云 · PCD'), findsNWidgets(2));

    // 汇总：数量 + 总大小（只统计两个 .pcd）。
    final total = newerSize + olderSize;
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-library-summary')),
          )
          .data,
      '2 个成果 · 共 ${formatBytes(total)}',
    );
  });

  testWidgets('filesRevision 变化自动刷新；普通 tick 不重扫；刷新按钮重新扫描', (tester) async {
    _writePcd(library, 'first.pcd', points: 3);
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);
    await _waitLoaded(tester);
    expect(find.byType(RecordedFileCard), findsOneWidget);

    // 新文件写入磁盘但版本号未变 → 不自动出现（普通 tick 不触发重扫）。
    _writePcd(library, 'second.pcd', points: 9);
    task.tick();
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 15));
    }
    expect(find.text('second.pcd'), findsNothing);
    expect(find.byType(RecordedFileCard), findsOneWidget);

    // 任务写出新成果（版本号 +1）→ 自动刷新。
    task.bumpRevision();
    await tester.pump();
    final shown = await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );
    expect(shown, isTrue);
    expect(find.text('second.pcd'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('pcd-library-summary')),
          )
          .data,
      '2 个成果 · 共 ${formatBytes(_dirBytes(library))}',
    );

    // 直接写入第三个文件 → 点刷新按钮重新扫描。
    _writePcd(library, 'third.pcd', points: 2);
    await tester.tap(find.byKey(const ValueKey<String>('pcd-refresh')));
    await tester.pump();
    final refreshed = await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 3,
    );
    expect(refreshed, isTrue);
    expect(find.text('third.pcd'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击卡片进入 PCD 查看器；返回后刷新列表', (tester) async {
    final a = _writePcd(library, 'demo.pcd', points: 4);
    final b = _writePcd(library, 'to_remove.pcd', points: 6);
    expect(a.existsSync() && b.existsSync(), isTrue);

    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );

    await tester.tap(find.byKey(const ValueKey<String>('pcd-card-demo.pcd')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(PcdViewerPage), findsOneWidget);

    // 等查看器完成真实文件加载（稳定标志：白色数据概览卡出现）。
    final loaded = await _waitFor(
      tester,
      () => find
          .byKey(const ValueKey<String>('pcd-viewer-overview'))
          .evaluate()
          .isNotEmpty,
    );
    expect(loaded, isTrue);
    // v0.18：后查看器不再显示图例。
    expect(find.byKey(const ValueKey<String>('legend-card')), findsNothing);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('pcd-viewer-title')))
          .data,
      'demo.pcd',
    );
    expect(find.byType(OverlayPanel), findsNothing);
    expect(tester.takeException(), isNull);

    // 查看器打开期间从磁盘删除另一个成果；返回后列表应刷新。
    b.deleteSync();
    await tester.binding.handlePopRoute();
    // 不用 pumpAndSettle：返回后页面会显示刷新转圈并等待真实 IO。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(PcdViewerPage), findsNothing);
    final refreshed = await _waitFor(
      tester,
      () =>
          find.byType(RecordedFileCard).evaluate().length == 1 &&
          !_hasKey('pcd-card-to_remove.pcd') &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty,
    );
    expect(refreshed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('pcd-card-demo.pcd')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('pcd-card-to_remove.pcd')),
      findsNothing,
    );
    expect(find.textContaining('1 个成果'), findsOneWidget);
  });

  testWidgets('更多菜单：分享 / 重命名 / 删除（无回放测试）；删除需确认并刷新列表、短提示', (tester) async {
    final a = _writePcd(library, 'demo.pcd', points: 4);
    final b = _writePcd(library, 'keep.pcd', points: 8);
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );

    await _openMenu(tester, 'demo.pcd');
    expect(
      find.byKey(const ValueKey<String>('file-action-share-demo.pcd')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('file-action-rename-demo.pcd')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('file-action-delete-demo.pcd')),
      findsOneWidget,
    );
    // 地图库没有「回放测试」；文案仅菜单项（分享 / 重命名 / 删除）。
    expect(
      find.byKey(const ValueKey<String>('file-action-replay-demo.pcd')),
      findsNothing,
    );
    expect(find.text('回放测试'), findsNothing);
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // 打开删除确认 → 取消：文件保留。
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-delete-demo.pcd')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('file-delete-dialog')),
      findsOneWidget,
    );
    expect(find.text('删除文件？'), findsOneWidget);
    expect(find.textContaining('demo.pcd'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey<String>('file-delete-cancel')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('file-delete-dialog')),
      findsNothing,
    );
    expect(a.existsSync(), isTrue);
    expect(find.text('demo.pcd'), findsOneWidget);

    // 再次打开 → 确认删除。
    await _openMenu(tester, 'demo.pcd');
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-delete-demo.pcd')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('file-delete-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 等真实删除完成、列表重扫并重建卡片、短提示出现。
    final removed = await _waitFor(
      tester,
      () =>
          !a.existsSync() &&
          find
              .byKey(const ValueKey<String>('pcd-card-demo.pcd'))
              .evaluate()
              .isEmpty &&
          find.text('已删除 demo.pcd').evaluate().isNotEmpty,
    );
    expect(removed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('pcd-card-demo.pcd')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('pcd-card-keep.pcd')),
      findsOneWidget,
    );
    expect(
      find.text('1 个成果 · 共 ${formatBytes(b.lengthSync())}'),
      findsOneWidget,
    );
    expect(find.text('已删除 demo.pcd'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('重命名：预填主文件名；非法名称内联报错不关闭；成功保留 .pcd 并刷新；重名被拒绝', (tester) async {
    final a = _writePcd(library, 'demo.pcd', points: 5);
    final b = _writePcd(library, 'keep.pcd', points: 2);
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );

    await _openMenu(tester, 'demo.pcd');
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-rename-demo.pcd')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('file-rename-dialog')),
      findsOneWidget,
    );
    final input = find.byKey(const ValueKey<String>('file-rename-input'));
    expect(tester.widget<TextField>(input).controller!.text, 'demo');

    // 空名称 → 内联错误，对话框保留。
    await tester.enterText(input, '   ');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('file-rename-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('请输入文件名'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('file-rename-dialog')),
      findsOneWidget,
    );
    expect(a.existsSync(), isTrue);

    // 非法字符 → 内联错误。
    await tester.enterText(input, 'bad/name');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('file-rename-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('不能包含'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('file-rename-dialog')),
      findsOneWidget,
    );
    expect(a.existsSync(), isTrue);

    // 合法新名称 → 重命名成功（保留 .pcd、刷新列表）。
    await tester.enterText(input, 'renamed');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('file-rename-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    final renamed = await _waitFor(
      tester,
      () =>
          File(
            '${library.path}${Platform.pathSeparator}renamed.pcd',
          ).existsSync() &&
          !a.existsSync() &&
          _hasKey('pcd-card-renamed.pcd'),
    );
    expect(renamed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('pcd-card-demo.pcd')),
      findsNothing,
    );
    expect(find.text('renamed.pcd'), findsOneWidget);
    expect(find.text('已重命名为 renamed.pcd'), findsOneWidget);
    // 重命名后 POINTS 仍能解析（仍为 5 点）。
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('file-points-renamed.pcd')),
          )
          .data,
      'POINTS 5',
    );
    await _flushSnackBars(tester);

    // 重名：把 keep.pcd 改成已存在的 renamed → 拒绝并提示，文件不变。
    await _openMenu(tester, 'keep.pcd');
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-rename-keep.pcd')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('file-rename-input')),
      'renamed',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('file-rename-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    final failed = await _waitFor(
      tester,
      () => find.text('重命名失败：名称已存在或文件不可用').evaluate().isNotEmpty,
    );
    expect(failed, isTrue);
    expect(b.existsSync(), isTrue);
    expect(
      find.byKey(const ValueKey<String>('pcd-card-keep.pcd')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('pcd-card-renamed.pcd')),
      findsOneWidget,
    );
    await _flushSnackBars(tester);
  });

  testWidgets('800×360 + 1.3× 字体：长文件名卡片自动换行不溢出，列表可滚动，更多菜单可用', (tester) async {
    final longName =
        'L_20261224_140831_H_long_capture_name_for_overflow_check.pcd';
    final names = <String>[
      longName,
      '第二个建图成果_20261224_141500.pcd',
      'third_map.pcd',
      'fourth_map.pcd',
    ];
    for (var i = 0; i < names.length; i++) {
      _writePcd(
        library,
        names[i],
        points: (i + 1) * 100,
        modified: DateTime(2026, 12, 24, 12 + i, 0, 0),
      );
    }
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpLibrary(tester, task, textScale: 1.3);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().isNotEmpty,
    );
    expect(tester.takeException(), isNull);

    expect(find.text('地图'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('pcd-library-summary')),
      findsOneWidget,
    );

    // 滚到最旧的长文件名卡片（列表末尾）；懒加载列表滚动后才会构建它。
    final scrollable = find.descendant(
      of: find.byKey(const ValueKey<String>('pcd-library-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.byKey(ValueKey<String>('pcd-card-$longName')),
      140,
      scrollable: scrollable.first,
      maxScrolls: 30,
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text(longName), findsOneWidget);

    await _openMenu(tester, longName);
    expect(
      find.byKey(ValueKey<String>('file-action-delete-$longName')),
      findsOneWidget,
    );
    expect(find.text('删除'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // 点菜单外关闭。
    await tester.tapAt(const Offset(8, 100));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey<String>('file-action-delete-$longName')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
