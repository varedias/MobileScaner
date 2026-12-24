import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/core/formatters.dart';
import 'package:pointtrail_flutter/theme.dart';
import 'package:pointtrail_flutter/ui/files/file_manager_page.dart';
import 'package:pointtrail_flutter/ui/files/recorded_file_card.dart';
import 'package:pointtrail_flutter/ui/library/pcd_viewer_page.dart';
import 'package:pointtrail_flutter/ui/widgets/legend_card.dart';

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

/// 同步写文件：`testWidgets` 的 fake-async 区域内不能直接 await 真实 IO
///（需用 `tester.runAsync`），测试准备与断言统一使用同步文件 API。
File _writeFile(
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

Future<void> _pumpPage(
  WidgetTester tester,
  FakeMappingTask task, {
  FilePathPicker? pickFiles,
  Size size = const Size(360, 800),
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
      home: Scaffold(
        body: FileManagerPage(task: task, pickFiles: pickFiles),
      ),
    ),
  );
  await tester.pump();
}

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

Future<void> _waitLoaded(WidgetTester tester) async {
  final ok = await _waitFor(
    tester,
    () =>
        _hasKey('files-empty') ||
        _hasKey('files-error') ||
        find.byType(RecordedFileCard).evaluate().isNotEmpty,
  );
  expect(ok, isTrue, reason: '文件列表首屏加载超时');
}

Future<void> _flushSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester, String fileName) async {
  await tester.ensureVisible(
    find.byKey(ValueKey<String>('file-more-$fileName')),
  );
  await tester.tap(find.byKey(ValueKey<String>('file-more-$fileName')));
  await tester.pumpAndSettle();
}

int _dirBytes(Directory dir) {
  var total = 0;
  for (final entity in dir.listSync()) {
    if (entity is File) total += entity.lengthSync();
  }
  return total;
}

void main() {
  late Directory sandbox;
  late Directory library;
  late Directory incoming;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pt_file_manager_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}ZZ');
    await library.create(recursive: true);
    incoming = Directory('${sandbox.path}${Platform.pathSeparator}incoming');
    await incoming.create(recursive: true);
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

  testWidgets('空文件库：显示空状态、导入入口、筛选与汇总，首帧有加载态', (tester) async {
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);

    expect(find.byType(CircularProgressIndicator), findsWidgets);
    await _waitLoaded(tester);

    expect(find.text('文件管理'), findsOneWidget);
    expect(find.text('录包与点云 · 本地存储'), findsOneWidget);
    expect(find.text('共 0 个文件 · 总大小 0 B'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('录包'), findsOneWidget);
    expect(find.text('点云'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('files-import')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('files-refresh')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('files-empty')), findsOneWidget);
    expect(find.text('还没有文件'), findsOneWidget);
    expect(find.textContaining('从设备导入'), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('files-empty-import')),
      findsOneWidget,
    );
    expect(find.byType(RecordedFileCard), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('列出全部录包与点云：徽标 / POINTS / 大小 / 时间 / 汇总；筛选 全部 / 录包 / 点云', (
    tester,
  ) async {
    final t1 = DateTime(2026, 12, 24, 10, 0, 0);
    final t2 = DateTime(2026, 12, 24, 11, 0, 0);
    final t3 = DateTime(2026, 12, 24, 12, 0, 0);
    final zz = _writeFile(library, 'L_old.zz', 'zz-content', modified: t1);
    final pcap = _writeFile(
      library,
      'trace.pcap',
      'pcap-content',
      modified: t2,
    );
    final pcd = _writeFile(
      library,
      'L_new.pcd',
      _pcd(points: 12),
      modified: t3,
    );
    // 应忽略的内容。
    _writeFile(library, 'note.txt', 'hello', modified: t3);
    _writeFile(library, 'raw.bin', 'bin', modified: t3);
    _writeFile(library, '.hidden.zz', 'hidden', modified: t3);
    _writeFile(library, 'draft.tmp.pcd', _pcd(), modified: t3);

    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);
    await _waitLoaded(tester);
    final three = await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 3,
    );
    expect(three, isTrue);
    expect(tester.takeException(), isNull);

    final total = zz.lengthSync() + pcap.lengthSync() + pcd.lengthSync();
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('files-summary')))
          .data,
      '共 3 个文件 · 总大小 ${formatBytes(total)}',
    );

    // 三个文件按修改时间倒序排列。
    final newTop = tester
        .getTopLeft(find.byKey(const ValueKey<String>('file-card-L_new.pcd')))
        .dy;
    final pcapTop = tester
        .getTopLeft(find.byKey(const ValueKey<String>('file-card-trace.pcap')))
        .dy;
    final zzTop = tester
        .getTopLeft(find.byKey(const ValueKey<String>('file-card-L_old.zz')))
        .dy;
    expect(newTop, lessThan(pcapTop));
    expect(pcapTop, lessThan(zzTop));

    // 徽标区分类型；只有点云显示 POINTS。
    expect(find.text('点云 · PCD'), findsOneWidget);
    expect(find.text('录包 · PCAP'), findsOneWidget);
    expect(find.text('录包 · ZZ'), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('file-points-L_new.pcd')),
          )
          .data,
      'POINTS 12',
    );
    expect(
      find.byKey(const ValueKey<String>('file-points-L_old.zz')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('file-points-trace.pcap')),
      findsNothing,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('file-size-L_old.zz')),
          )
          .data,
      formatBytes(zz.lengthSync()),
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('file-time-L_new.pcd')),
          )
          .data,
      formatLocalDate(t3),
    );
    expect(find.text('note.txt'), findsNothing);
    expect(find.text('raw.bin'), findsNothing);
    expect(find.text('.hidden.zz'), findsNothing);
    expect(find.text('draft.tmp.pcd'), findsNothing);

    // 筛选：录包 → 两个录包（.zz + .pcap），无点云。
    await tester.tap(
      find.byKey(const ValueKey<String>('files-filter-archive')),
    );
    await tester.pump();
    expect(find.byType(RecordedFileCard), findsNWidgets(2));
    expect(
      find.byKey(const ValueKey<String>('file-card-L_old.zz')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('file-card-trace.pcap')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('file-card-L_new.pcd')),
      findsNothing,
    );

    // 筛选：点云 → 仅 PCD。
    await tester.tap(find.byKey(const ValueKey<String>('files-filter-map')));
    await tester.pump();
    expect(find.byType(RecordedFileCard), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('file-card-L_new.pcd')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('file-card-L_old.zz')),
      findsNothing,
    );

    // 筛选：全部 → 恢复 3 个；汇总始终统计全部文件。
    await tester.tap(find.byKey(const ValueKey<String>('files-filter-all')));
    await tester.pump();
    expect(find.byType(RecordedFileCard), findsNWidgets(3));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('files-summary')))
          .data,
      '共 3 个文件 · 总大小 ${formatBytes(total)}',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('筛选结果为空：显示对应空状态，并可一键查看全部文件', (tester) async {
    _writeFile(library, 'only_recording.zz', 'zz');
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);
    await _waitLoaded(tester);
    expect(find.byType(RecordedFileCard), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('files-filter-map')));
    await tester.pump();
    expect(find.byType(RecordedFileCard), findsNothing);
    expect(find.byKey(const ValueKey<String>('files-empty')), findsOneWidget);
    expect(find.text('还没有 PCD 点云'), findsOneWidget);
    expect(find.textContaining('实时建图'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('files-empty-show-all')),
      findsOneWidget,
    );
    expect(find.text('查看全部文件'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('files-empty-show-all')),
    );
    await tester.pump();
    expect(find.byType(RecordedFileCard), findsOneWidget);
    expect(find.text('only_recording.zz'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('files-empty')), findsNothing);

    // 只有点云时，录包筛选为空 → 对应空状态。
    await tester.tap(find.byKey(const ValueKey<String>('files-filter-all')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('files-filter-map')));
    await tester.pump();
    expect(find.text('还没有 PCD 点云'), findsOneWidget);
  });

  testWidgets('filesRevision 变化自动刷新；普通 tick 不重扫；刷新按钮重新扫描', (tester) async {
    _writeFile(library, 'first.zz', 'aaa');
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);
    await _waitLoaded(tester);
    expect(find.byType(RecordedFileCard), findsOneWidget);
    final firstSize = File(
      '${library.path}${Platform.pathSeparator}first.zz',
    ).lengthSync();

    // 新文件落盘但任务未递增版本 → 不自动出现（普通 tick 也不重扫）。
    _writeFile(library, 'second.pcd', _pcd(points: 5));
    task.tick();
    // 给足真实时间让任何被误触发的扫描都能完成。
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 15));
    }
    expect(find.text('second.pcd'), findsNothing);
    expect(find.byType(RecordedFileCard), findsOneWidget);

    // 任务写出新成果（版本 +1）→ 自动刷新。
    task.bumpRevision();
    await tester.pump();
    final shown = await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );
    expect(shown, isTrue);
    expect(
      find.byKey(const ValueKey<String>('file-card-second.pcd')),
      findsOneWidget,
    );
    final total = _dirBytes(library);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('files-summary')))
          .data,
      '共 2 个文件 · 总大小 ${formatBytes(total)}',
    );
    expect(total, greaterThan(firstSize));

    // 直接落盘第三个文件 → 点刷新按钮重新扫描。
    _writeFile(library, 'third.pcap', 'pcap');
    await tester.tap(find.byKey(const ValueKey<String>('files-refresh')));
    await tester.pump();
    final refreshed = await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 3,
    );
    expect(refreshed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('file-card-third.pcap')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击 .pcd 进入 PCD 查看器；返回后列表刷新；点击 .zz 打开录包信息弹层', (tester) async {
    final pcd = _writeFile(library, 'demo.pcd', _pcd(points: 6));
    final zz = _writeFile(library, 'recording.zz', 'zz-content');
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );

    // 点 PCD → 查看器页面（与地图库共用 PointCloudViewer / PcdViewerPage）。
    await tester.tap(find.byKey(const ValueKey<String>('file-card-demo.pcd')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(PcdViewerPage), findsOneWidget);
    final loaded = await _waitFor(
      tester,
      () => find.byType(LegendCard).evaluate().isNotEmpty,
    );
    expect(loaded, isTrue);
    expect(find.text('demo.pcd'), findsOneWidget);

    // 查看器里返回 → 回到文件列表（返回后会触发刷新转圈，不能 pumpAndSettle）。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(PcdViewerPage), findsNothing);
    final listReady = await _waitFor(
      tester,
      () =>
          find.byType(RecordedFileCard).evaluate().length == 2 &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty,
    );
    expect(listReady, isTrue);

    // 点录包 → 底部信息弹层。
    await tester.tap(
      find.byKey(const ValueKey<String>('file-card-recording.zz')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey<String>('archive-info-card')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('archive-sheet-name')),
          )
          .data,
      'recording.zz',
    );
    expect(find.text('录包文件（PCAP 封装为 .zz）'), findsWidgets);
    expect(find.text(formatBytes(zz.lengthSync())), findsWidgets);
    expect(find.textContaining(library.path), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('archive-sheet-share')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('archive-sheet-rename')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('archive-sheet-delete')),
      findsOneWidget,
    );
    expect(find.textContaining('不会上传到任何服务器'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey<String>('archive-sheet-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byKey(const ValueKey<String>('archive-info-card')),
      findsNothing,
    );
    expect(pcd.existsSync() && zz.existsSync(), isTrue);
  });

  testWidgets('录包弹层：删除 → 二次确认 → 文件删除并刷新列表', (tester) async {
    final zz = _writeFile(library, 'drop_me.zz', 'zz');
    _writeFile(library, 'keep.pcd', _pcd(points: 2));
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('file-card-drop_me.zz')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(
      find.byKey(const ValueKey<String>('archive-sheet-delete')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('file-delete-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey<String>('file-delete-confirm')));
    await tester.pumpAndSettle();

    final removed = await _waitFor(
      tester,
      () =>
          !zz.existsSync() &&
          find
              .byKey(const ValueKey<String>('file-card-drop_me.zz'))
              .evaluate()
              .isEmpty,
    );
    expect(removed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('file-card-drop_me.zz')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('file-card-keep.pcd')),
      findsOneWidget,
    );
    expect(find.text('已删除 drop_me.zz'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('从设备导入：仅入库 .zz/.pcap/.pcd、重名加 (2)、跳过不支持/不存在、结果 SnackBar 并刷新', (
    tester,
  ) async {
    // 目标库已有同名 a.zz。
    _writeFile(library, 'imported.zz', 'old-local-zz');
    final srcZz = _writeFile(incoming, 'imported.zz', 'new-zz');
    final srcPcd = _writeFile(incoming, 'incoming.pcd', _pcd(points: 9));
    final srcPcap = _writeFile(incoming, 'incoming.pcap', 'pcap');
    final srcBin = _writeFile(incoming, 'ignored.bin', 'bin');

    List<String>? picked;
    Future<List<String>?> picker() async => picked;
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task, pickFiles: picker);
    await _waitLoaded(tester);
    expect(find.byType(RecordedFileCard), findsOneWidget);

    // 用户取消：不产生提示、不改变列表。
    picked = null;
    await tester.tap(find.byKey(const ValueKey<String>('files-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(RecordedFileCard), findsOneWidget);

    // 选中文件但拿不到路径 → 提示。
    picked = <String>[];
    await tester.tap(find.byKey(const ValueKey<String>('files-import')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('未能获取文件路径'), findsOneWidget);
    await _flushSnackBars(tester);

    // 导入：1 个重名 zz、1 个 pcd、1 个 pcap、1 个不支持、1 个不存在。
    picked = <String>[
      srcZz.path,
      srcPcd.path,
      srcPcap.path,
      srcBin.path,
      '${incoming.path}${Platform.pathSeparator}missing.zz',
    ];
    await tester.tap(find.byKey(const ValueKey<String>('files-import')));
    await tester.pump();
    final done = await _waitFor(
      tester,
      () =>
          find
              .text('导入完成：成功 3，跳过 2（仅支持 .zz / .pcap / .pcd）')
              .evaluate()
              .isNotEmpty &&
          find.byType(RecordedFileCard).evaluate().length == 4,
    );
    expect(done, isTrue);
    expect(tester.takeException(), isNull);

    // 落盘结果：重名改名为 imported (2).zz，内容来自源文件；不支持的未入库。
    final importedCopy = File(
      '${library.path}${Platform.pathSeparator}imported (2).zz',
    );
    expect(importedCopy.readAsStringSync(), 'new-zz');
    expect(
      File(
        '${library.path}${Platform.pathSeparator}imported.zz',
      ).readAsStringSync(),
      'old-local-zz',
    );
    expect(
      File('${library.path}${Platform.pathSeparator}ignored.bin').existsSync(),
      isFalse,
    );
    expect(
      File('${library.path}${Platform.pathSeparator}incoming.pcd').existsSync(),
      isTrue,
    );
    expect(
      File(
        '${library.path}${Platform.pathSeparator}incoming.pcap',
      ).existsSync(),
      isTrue,
    );
    // 源文件保持不动（复制）。
    expect(srcZz.readAsStringSync(), 'new-zz');

    // 列表与汇总已刷新。
    expect(
      find.byKey(const ValueKey<String>('file-card-imported (2).zz')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('file-card-incoming.pcd')),
      findsOneWidget,
    );
    expect(find.text('POINTS 9'), findsOneWidget);
    final total = _dirBytes(library);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('files-summary')))
          .data,
      '共 4 个文件 · 总大小 ${formatBytes(total)}',
    );
    await _flushSnackBars(tester);
  });

  testWidgets('更多菜单：重命名 .zz 保留扩展名并刷新；删除点云需确认后移除', (tester) async {
    final zz = _writeFile(library, 'old_run.zz', 'zz');
    final pcd = _writeFile(library, 'drop.pcd', _pcd(points: 3));
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 2,
    );

    // 重命名录包：输入带了原始扩展名也不重复追加。
    await _openMenu(tester, 'old_run.zz');
    expect(
      find.byKey(const ValueKey<String>('file-action-share-old_run.zz')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-rename-old_run.zz')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey<String>('file-rename-input')),
      'new_run.zz',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('file-rename-confirm')));
    await tester.pumpAndSettle();
    final renamed = await _waitFor(
      tester,
      () =>
          !zz.existsSync() &&
          File(
            '${library.path}${Platform.pathSeparator}new_run.zz',
          ).existsSync() &&
          _hasKey('file-card-new_run.zz'),
    );
    expect(renamed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('file-card-old_run.zz')),
      findsNothing,
    );
    expect(
      File(
        '${library.path}${Platform.pathSeparator}new_run.zz.zz',
      ).existsSync(),
      isFalse,
    );
    expect(find.text('已重命名为 new_run.zz'), findsOneWidget);
    await _flushSnackBars(tester);

    // 删除点云：取消不改动，确认后移除。
    await _openMenu(tester, 'drop.pcd');
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-delete-drop.pcd')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('file-delete-cancel')));
    await tester.pumpAndSettle();
    expect(pcd.existsSync(), isTrue);

    await _openMenu(tester, 'drop.pcd');
    await tester.tap(
      find.byKey(const ValueKey<String>('file-action-delete-drop.pcd')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('file-delete-confirm')));
    // 不用 pumpAndSettle：确认后要等真实删除 IO 与列表重扫，SnackBar 只有 3 秒，
    // 用固定帧 + 轮询同时等待「文件删除 + 卡片移除 + 提示出现」。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final removed = await _waitFor(
      tester,
      () =>
          !pcd.existsSync() &&
          find
              .byKey(const ValueKey<String>('file-card-drop.pcd'))
              .evaluate()
              .isEmpty &&
          find.text('已删除 drop.pcd').evaluate().isNotEmpty,
    );
    expect(removed, isTrue);
    expect(
      find.byKey(const ValueKey<String>('file-card-drop.pcd')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('file-card-new_run.zz')),
      findsOneWidget,
    );
    expect(find.text('已删除 drop.pcd'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _flushSnackBars(tester);
  });

  testWidgets('360×800 + 1.3× 字体：长文件名与元信息自动换行不溢出；筛选 / 导入 / 录包弹层可用', (
    tester,
  ) async {
    final longName =
        'L_20261224_140831_H_very_long_recording_name_for_overflow_check.zz';
    _writeFile(library, longName, 'zz-long');
    _writeFile(
      library,
      'L_20261224_140831_H_map_with_long_name.pcd',
      _pcd(points: 12345),
    );
    _writeFile(library, 'trace_with_long_name.pcap', 'pcap');
    final task = FakeMappingTask(outputDirectory: library.path);
    addTearDown(task.dispose);
    await _pumpPage(tester, task, textScale: 1.3);
    await _waitLoaded(tester);
    await _waitFor(
      tester,
      () => find.byType(RecordedFileCard).evaluate().length == 3,
    );
    expect(tester.takeException(), isNull);

    // 筛选行 + 导入按钮在 1.3× 字体下仍可见（自动换行）。
    expect(
      find.byKey(const ValueKey<String>('files-filter-all')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('files-filter-archive')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('files-filter-map')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('files-import')), findsOneWidget);
    expect(find.text('POINTS 12,345'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 长文件名录包卡片可滚动到并点开弹层。
    final scrollable = find.descendant(
      of: find.byKey(const ValueKey<String>('files-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.byKey(ValueKey<String>('file-card-$longName')),
      160,
      scrollable: scrollable.first,
      maxScrolls: 20,
    );
    await tester.pump();
    await tester.tap(find.byKey(ValueKey<String>('file-card-$longName')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey<String>('archive-info-card')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey<String>('archive-sheet-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);

    // 1.3× 字体下切换到「录包」筛选仍正常。
    await tester.tap(
      find.byKey(const ValueKey<String>('files-filter-archive')),
    );
    await tester.pump();
    expect(find.byType(RecordedFileCard), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
