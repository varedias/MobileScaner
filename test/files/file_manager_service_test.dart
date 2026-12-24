import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/files/file_manager_service.dart';
import 'package:pointtrail_flutter/files/recorded_file.dart';

/// 在 [dir] 下写一个文件并（可选）设置修改时间。
Future<File> _write(
  Directory dir,
  String name,
  String content, {
  DateTime? modified,
}) async {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.parent.create(recursive: true);
  await file.writeAsString(content);
  if (modified != null) await file.setLastModified(modified);
  return file;
}

String _pcdText({int points = 4, String extraHeader = ''}) {
  return '# .PCD v0.7 - Point Cloud Data file format\n'
      'VERSION 0.7\n'
      'FIELDS x y z\n'
      'SIZE 4 4 4\n'
      'TYPE F F F\n'
      'COUNT 1 1 1\n'
      'WIDTH $points\n'
      'HEIGHT 1\n'
      'VIEWPOINT 0 0 0 1 0 0 0\n'
      '$extraHeader'
      'POINTS $points\n'
      'DATA ascii\n'
      '0 0 0\n';
}

void main() {
  late Directory sandbox;
  late Directory library;
  late Directory sources;
  late FileManagerService service;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pt_files_service_');
    library = Directory('${sandbox.path}${Platform.pathSeparator}ZZ');
    await library.create(recursive: true);
    sources = Directory('${sandbox.path}${Platform.pathSeparator}incoming');
    await sources.create(recursive: true);
    service = FileManagerService(library.path);
  });

  tearDown(() async {
    if (await sandbox.exists()) {
      await sandbox.delete(recursive: true);
    }
  });

  // ---------------------------------------------------------------------------
  // 纯函数与模型
  // ---------------------------------------------------------------------------

  group('isSupportedImportName / RecordedFile 模型', () {
    test('仅接受 .zz / .pcap / .pcd（忽略大小写），其它一律拒绝', () {
      for (final name in <String>[
        'a.zz',
        'a.ZZ',
        'L_20261224_140831_H.zz',
        'a.pcap',
        'a.PCAP',
        'a.pcd',
        'a.PCD',
        'MiXeD.PcD',
      ]) {
        expect(isSupportedImportName(name), isTrue, reason: name);
      }
      for (final name in <String>[
        '',
        '   ',
        'a',
        'a.bin',
        'a.txt',
        'a.pcdx',
        'a.pcd.tmp',
        'a.tmp.pcd',
        'a.part.pcd',
        'a.tmp.zz',
        '.pcd',
        '.zz',
        '.hidden.pcd',
        '~lock.pcd',
        'a.pcd ',
        ' a.pcd',
        'a.p c d',
        'a.p c d',
      ]) {
        expect(isSupportedImportName(name), isFalse, reason: '「$name」');
      }
    });

    test('RecordedFile.kindForName 按扩展名分类；不支持的名字返回 null', () {
      expect(RecordedFile.kindForName('a.zz'), RecordedFileKind.archive);
      expect(RecordedFile.kindForName('a.pcap'), RecordedFileKind.archive);
      expect(RecordedFile.kindForName('a.PCAP'), RecordedFileKind.archive);
      expect(RecordedFile.kindForName('a.pcd'), RecordedFileKind.map);
      expect(RecordedFile.kindForName('a.PCD'), RecordedFileKind.map);
      expect(RecordedFile.kindForName('a.bin'), isNull);
      expect(RecordedFile.kindForName('a.txt'), isNull);
      expect(RecordedFile.kindForName('.pcd'), isNull);
      expect(RecordedFile.kindForName('a.tmp.pcd'), isNull);
    });

    test('模型字段与展示文案', () {
      final modifiedAt = DateTime(2026, 12, 24, 14, 8, 31);
      final pcd = RecordedFile(
        path: r'C:\lib\L_20261224_140831_H.pcd',
        name: 'L_20261224_140831_H.pcd',
        kind: RecordedFileKind.map,
        bytes: 1536,
        modifiedAt: modifiedAt,
      );
      expect(pcd.isMap, isTrue);
      expect(pcd.isArchive, isFalse);
      expect(pcd.extension, 'pcd');
      expect(pcd.baseName, 'L_20261224_140831_H');
      expect(pcd.displayLabel, '点云 · PCD');
      expect(pcd.detailedLabel, 'PCD 点云成果');
      expect(pcd.formattedSize, '1.50 KB');
      expect(pcd.formattedTime, '2026-12-24 14:08');
      expect(pcd.detailedTime, '2026-12-24 14:08:31');

      final zz = RecordedFile(
        path: '/lib/run.zz',
        name: 'run.zz',
        kind: RecordedFileKind.archive,
        bytes: 0,
        modifiedAt: modifiedAt,
      );
      expect(zz.isArchive, isTrue);
      expect(zz.isMap, isFalse);
      expect(zz.extension, 'zz');
      expect(zz.baseName, 'run');
      expect(zz.displayLabel, '录包 · ZZ');
      expect(zz.detailedLabel, '录包文件（PCAP 封装为 .zz）');
      expect(zz.formattedSize, '0 B');

      final pcap = RecordedFile(
        path: '/lib/raw.PCAP',
        name: 'raw.PCAP',
        kind: RecordedFileKind.archive,
        bytes: 2 * 1024 * 1024,
        modifiedAt: modifiedAt,
      );
      expect(pcap.extension, 'pcap');
      expect(pcap.displayLabel, '录包 · PCAP');
      expect(pcap.detailedLabel, '录包文件（原始 PCAP 数据）');
      expect(pcap.formattedSize, '2.00 MB');

      // 无扩展名文件（理论上不会入列表）也能安全展示。
      final odd = RecordedFile(
        path: '/lib/plain',
        name: 'plain',
        kind: RecordedFileKind.archive,
        bytes: 10,
        modifiedAt: modifiedAt,
      );
      expect(odd.extension, '');
      expect(odd.baseName, 'plain');
      expect(odd.displayLabel, '录包 · ZZ');

      expect(RecordedFileKind.archive.label, '录包');
      expect(RecordedFileKind.map.label, '点云');
    });

    test('fileNameOf 兼容 / 与 \\ 分隔符', () {
      expect(fileNameOf(r'C:\lib\ZZ\a.pcd'), 'a.pcd');
      expect(fileNameOf('/lib/ZZ/a.pcd'), 'a.pcd');
      expect(fileNameOf('a.pcd'), 'a.pcd');
      expect(fileNameOf('/lib/ZZ/'), 'ZZ');
      expect(fileNameOf(''), '');
    });

    test('recordedFileBaseNameError：合法 / 非法文件名规则', () {
      for (final ok in <String>[
        'renamed',
        'L_20261224_140831_H',
        '我的地图',
        'v1.2',
        'name (2)',
        'a b c',
        'trail ',
      ]) {
        expect(recordedFileBaseNameError(ok), isNull, reason: ok);
        expect(isValidRecordedBaseName(ok), isTrue, reason: ok);
      }
      expect(recordedFileBaseNameError(''), '请输入文件名');
      expect(recordedFileBaseNameError('   '), '请输入文件名');
      expect(recordedFileBaseNameError('.'), '文件名无效');
      expect(recordedFileBaseNameError('..'), '文件名无效');
      expect(recordedFileBaseNameError('.hidden'), '文件名不能以点开头');
      expect(recordedFileBaseNameError('ends.'), '文件名不能以空格或点结尾');
      expect(recordedFileBaseNameError('a' * 121), '文件名不能超过 120 个字符');
      expect(isValidRecordedBaseName('a' * 120), isTrue);
      for (final bad in <String>[
        'a/b',
        r'a\b',
        'a:b',
        'a*b',
        'a?b',
        'a"b',
        'a<b',
        'a>b',
        'a|b',
      ]) {
        expect(
          recordedFileBaseNameError(bad),
          r'文件名不能包含 \ / : * ? " < > |',
          reason: bad,
        );
      }
      expect(recordedFileBaseNameError('CON'), '该文件名不可用，请更换名称');
      expect(recordedFileBaseNameError('con.txt'), '该文件名不可用，请更换名称');
      expect(recordedFileBaseNameError('COM1'), '该文件名不可用，请更换名称');
      expect(recordedFileBaseNameError('console'), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 列表 / 统计
  // ---------------------------------------------------------------------------

  group('listFiles / totalBytes', () {
    test('目录不存在 / 空目录 / 空路径都返回空列表', () async {
      expect(
        await FileManagerService('${sandbox.path}/missing').listFiles(),
        isEmpty,
      );
      expect(await FileManagerService('').listFiles(), isEmpty);
      expect(await FileManagerService('').totalBytes(), 0);
      final emptyDir = Directory('${sandbox.path}/empty');
      await emptyDir.create();
      expect(await FileManagerService(emptyDir.path).listFiles(), isEmpty);
      expect(await FileManagerService(emptyDir.path).totalBytes(), 0);
    });

    test('只列出 .zz/.pcap/.pcd，忽略其它扩展名、子目录、隐藏与临时文件；按修改时间倒序', () async {
      final t1 = DateTime(2026, 12, 24, 10, 0, 0);
      final t2 = DateTime(2026, 12, 24, 11, 0, 0);
      final t3 = DateTime(2026, 12, 24, 12, 0, 0);
      await _write(library, 'L_old.zz', 'zz-old', modified: t1);
      await _write(library, 'trace.pcap', 'pcap-data', modified: t2);
      await _write(library, 'L_new.pcd', _pcdText(points: 4), modified: t3);
      // 应被忽略的内容。
      await _write(library, 'notes.txt', 'hello');
      await _write(library, 'raw.bin', 'binary');
      await _write(library, 'Draft.tmp.pcd', 'temp');
      await _write(library, 'partial.part.zz', 'temp');
      await _write(library, '.hidden.pcd', 'hidden');
      await _write(library, '~lock.pcd', 'lock');
      await _write(library, 'backup.zz~', 'backup');
      await Directory('${library.path}/nested').create();
      await _write(
        Directory('${library.path}/nested'),
        'nested.pcd',
        _pcdText(),
      );

      final files = await service.listFiles();
      expect(files.map((f) => f.name).toList(), <String>[
        'L_new.pcd',
        'trace.pcap',
        'L_old.zz',
      ]);
      expect(files[0].kind, RecordedFileKind.map);
      expect(files[1].kind, RecordedFileKind.archive);
      expect(files[2].kind, RecordedFileKind.archive);
      expect(
        files[0].path,
        '${library.path}${Platform.pathSeparator}L_new.pcd',
      );
      expect(files[0].modifiedAt, t3);
      expect(files[0].bytes, greaterThan(0));
      expect(files[0].extension, 'pcd');

      // 类型筛选。
      final archives = await service.listFiles(kind: RecordedFileKind.archive);
      expect(archives.map((f) => f.name), <String>['trace.pcap', 'L_old.zz']);
      final maps = await service.listFiles(kind: RecordedFileKind.map);
      expect(maps.map((f) => f.name), <String>['L_new.pcd']);

      // 总大小。
      final total = files.fold<int>(0, (sum, f) => sum + f.bytes);
      expect(await service.totalBytes(), total);
    });

    test('修改时间相同的文件按名称稳定排序', () async {
      final same = DateTime(2026, 12, 24, 9, 0, 0);
      await _write(library, 'b.pcd', _pcdText(), modified: same);
      await _write(library, 'a.pcd', _pcdText(), modified: same);
      await _write(library, 'c.pcd', _pcdText(), modified: same);
      final files = await service.listFiles(kind: RecordedFileKind.map);
      expect(files.map((f) => f.name), <String>['a.pcd', 'b.pcd', 'c.pcd']);
    });
  });

  // ---------------------------------------------------------------------------
  // 删除
  // ---------------------------------------------------------------------------

  group('deleteFile', () {
    test('删除存在的文件返回 true，并只删除目标文件', () async {
      await _write(library, 'a.pcd', _pcdText());
      await _write(library, 'b.pcd', _pcdText());
      final files = await service.listFiles(kind: RecordedFileKind.map);
      final a = files.firstWhere((f) => f.name == 'a.pcd');

      expect(await service.deleteFile(a), isTrue);
      expect(File(a.path).existsSync(), isFalse);
      final left = await service.listFiles();
      expect(left.map((f) => f.name), <String>['b.pcd']);
      // 再次删除同一对象 → 文件已不存在。
      expect(await service.deleteFile(a), isFalse);
      // 未删除的文件保持完好。
      expect(File(left.single.path).existsSync(), isTrue);
    });

    test('删除不存在的文件返回 false', () async {
      final ghost = RecordedFile(
        path: '${library.path}${Platform.pathSeparator}ghost.zz',
        name: 'ghost.zz',
        kind: RecordedFileKind.archive,
        bytes: 1,
        modifiedAt: DateTime(2026, 1, 1),
      );
      expect(await service.deleteFile(ghost), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 重命名
  // ---------------------------------------------------------------------------

  group('renameFile', () {
    test('成功重命名：保留扩展名、不覆盖其它文件、返回更新后的模型', () async {
      final old = await _write(library, 'old.pcd', _pcdText(points: 7));
      final parsed = (await service.listFiles(
        kind: RecordedFileKind.map,
      )).single;

      final renamed = await service.renameFile(parsed, 'new_name');
      expect(renamed, isNotNull);
      expect(renamed!.name, 'new_name.pcd');
      expect(renamed.extension, 'pcd');
      expect(renamed.kind, RecordedFileKind.map);
      expect(
        renamed.path,
        '${library.path}${Platform.pathSeparator}new_name.pcd',
      );
      expect(await old.exists(), isFalse);
      expect(await File(renamed.path).readAsString(), _pcdText(points: 7));
      final listed = await service.listFiles();
      expect(listed.map((f) => f.name), <String>['new_name.pcd']);
    });

    test('同名：幂等成功，不触碰文件；带原扩展名输入会被剥离', () async {
      await _write(library, 'same.pcd', _pcdText());
      final file = (await service.listFiles()).single;

      // 同名 → 原样返回。
      final same = await service.renameFile(file, 'same');
      expect(same, isNotNull);
      expect(same!.path, file.path);
      expect(same.name, 'same.pcd');
      expect(File(file.path).existsSync(), isTrue);

      // 带扩展名输入 → 不算新名字。
      final withExt = await service.renameFile(file, 'same.pcd');
      expect(withExt, isNotNull);
      expect(withExt!.name, 'same.pcd');

      // 用带扩展名的输入重命名 → 不会变成 xxx.pcd.pcd。
      final renamed = await service.renameFile(file, 'other.pcd');
      expect(renamed, isNotNull);
      expect(renamed!.name, 'other.pcd');
      expect(
        File('${library.path}${Platform.pathSeparator}other.pcd').existsSync(),
        isTrue,
      );
      expect(
        File(
          '${library.path}${Platform.pathSeparator}other.pcd.pcd',
        ).existsSync(),
        isFalse,
      );
    });

    test('目标已存在 → 拒绝（返回 null），原文件保持不动', () async {
      final old = await _write(library, 'old.pcd', _pcdText(points: 1));
      await _write(library, 'taken.pcd', _pcdText(points: 2));
      final oldModel = (await service.listFiles(
        kind: RecordedFileKind.map,
      )).firstWhere((f) => f.name == 'old.pcd');

      final result = await service.renameFile(oldModel, 'taken');
      expect(result, isNull);
      expect(await old.exists(), isTrue);
      expect(
        await File(
          '${library.path}${Platform.pathSeparator}taken.pcd',
        ).readAsString(),
        _pcdText(points: 2),
      );
      final names = (await service.listFiles()).map((f) => f.name).toSet();
      expect(names, <String>{'old.pcd', 'taken.pcd'});
    });

    test('非法新名称一律拒绝（不改名），覆盖各类非法字符与边界', () async {
      final file0 = await _write(library, 'origin.pcd', _pcdText());
      final model = (await service.listFiles()).single;
      for (final bad in <String>[
        '',
        '   ',
        '.',
        '..',
        '.hidden',
        'a/b',
        r'a\b',
        'a:b',
        'a*b',
        'a?b',
        'a"b',
        'a<b',
        'a>b',
        'a|b',
        'CON',
        'a' * 121,
      ]) {
        final result = await service.renameFile(model, bad);
        expect(result, isNull, reason: '「$bad」应被拒绝');
      }
      expect(await file0.exists(), isTrue);
      expect((await service.listFiles()).single.name, 'origin.pcd');
    });

    test('保留原扩展名大小写；.zz / .pcap 同样支持；带点的新主文件名合法', () async {
      await _write(library, 'cap.PCAP', 'pcap');
      await _write(library, 'rec.zz', 'zz');
      final all = await service.listFiles();

      final cap = all.firstWhere((f) => f.name == 'cap.PCAP');
      final renamedCap = await service.renameFile(cap, 'cap_new');
      expect(renamedCap, isNotNull);
      expect(renamedCap!.name, 'cap_new.PCAP');
      expect(renamedCap.extension, 'pcap');
      expect(renamedCap.kind, RecordedFileKind.archive);

      final rec = all.firstWhere((f) => f.name == 'rec.zz');
      final renamedRec = await service.renameFile(rec, 'L_20261224_140831_H');
      expect(renamedRec, isNotNull);
      expect(renamedRec!.name, 'L_20261224_140831_H.zz');
      expect(renamedRec.kind, RecordedFileKind.archive);
      expect(
        File(
          '${library.path}${Platform.pathSeparator}L_20261224_140831_H.zz',
        ).existsSync(),
        isTrue,
      );

      final pcd = await _write(library, 'v.pcd', _pcdText());
      await pcd.setLastModified(DateTime(2026, 12, 24, 13));
      final model = (await service.listFiles(
        kind: RecordedFileKind.map,
      )).single;
      final dotted = await service.renameFile(model, 'release.v1.2');
      expect(dotted, isNotNull);
      expect(dotted!.name, 'release.v1.2.pcd');
    });

    test('源文件不存在 → 返回 null', () async {
      final ghost = RecordedFile(
        path: '${library.path}${Platform.pathSeparator}ghost.pcd',
        name: 'ghost.pcd',
        kind: RecordedFileKind.map,
        bytes: 1,
        modifiedAt: DateTime(2026, 1, 1),
      );
      expect(await service.renameFile(ghost, 'whatever'), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // PCD 头解析
  // ---------------------------------------------------------------------------

  group('readPcdPointCount / parsePcdPointCountFromHeader', () {
    test('纯函数：解析 POINTS 行（大小写不敏感、取第一个匹配、非法返回 null）', () {
      expect(parsePcdPointCountFromHeader('POINTS 123\nDATA ascii\n'), 123);
      expect(parsePcdPointCountFromHeader('POINTS 0\nDATA ascii\n'), 0);
      expect(
        parsePcdPointCountFromHeader(
          'WIDTH 10\nHEIGHT 2\nPOINTS 20\nDATA binary\n',
        ),
        20,
      );
      expect(parsePcdPointCountFromHeader('points 7\nDATA ascii\n'), 7);
      expect(parsePcdPointCountFromHeader('  POINTS   42  \n'), 42);
      expect(parsePcdPointCountFromHeader('POINTS 5\nPOINTS 9\n'), 5);
      expect(parsePcdPointCountFromHeader('POINTS abc\n'), isNull);
      expect(parsePcdPointCountFromHeader('POINTS -1\n'), isNull);
      expect(parsePcdPointCountFromHeader('POINTS 3 extra\n'), isNull);
      expect(parsePcdPointCountFromHeader('foo POINTS 5\n'), isNull);
      expect(parsePcdPointCountFromHeader(''), isNull);
      expect(parsePcdPointCountFromHeader('POINTS\n'), isNull);
    });

    test('读取真实 PCD 文件头：ASCII / binary / 小写字段', () async {
      final ascii = await _write(library, 'ascii.pcd', _pcdText(points: 5));
      expect(await service.readPcdPointCount(ascii.path), 5);

      // binary 文件：头部是 ASCII，后面是任意字节（含 0x00 / 0xFF）。
      final binaryBytes = <int>[
        ..._pcdText(
          points: 12,
        ).replaceFirst('DATA ascii', 'DATA binary').codeUnits,
        0,
        255,
        128,
        1,
        2,
        3,
      ];
      final binary = File('${library.path}${Platform.pathSeparator}bin.pcd');
      await binary.writeAsBytes(binaryBytes);
      expect(await service.readPcdPointCount(binary.path), 12);

      final lower = await _write(
        library,
        'lower.pcd',
        'VERSION 0.7\npoints 7\nDATA ascii\n',
      );
      expect(await service.readPcdPointCount(lower.path), 7);
    });

    test('缺失 / 空 / 非 PCD / 目录 均返回 null', () async {
      expect(
        await service.readPcdPointCount(
          '${library.path}${Platform.pathSeparator}nope.pcd',
        ),
        isNull,
      );
      final empty = await _write(library, 'empty.pcd', '');
      expect(await service.readPcdPointCount(empty.path), isNull);
      final garbage = await _write(library, 'garbage.pcd', 'not a pcd file');
      expect(await service.readPcdPointCount(garbage.path), isNull);
      final dir = Directory('${library.path}${Platform.pathSeparator}dir.pcd');
      await dir.create();
      expect(await service.readPcdPointCount(dir.path), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 导入
  // ---------------------------------------------------------------------------

  group('importFiles', () {
    test('只导入受支持文件；重名自动改名为 name (2).ext；跳过不存在 / 空路径 / 不支持', () async {
      await _write(library, 'a.zz', 'old-zz');
      final srcA = await _write(sources, 'a.zz', 'new-zz');
      final srcB = await _write(sources, 'b.PCD', _pcdText(points: 6));
      final srcC = await _write(sources, 'c.pcap', 'pcap-bytes');
      final srcD = await _write(sources, 'd.bin', 'binary');
      final srcDir = Directory(
        '${sources.path}${Platform.pathSeparator}dir.pcd',
      );
      await srcDir.create();

      final result = await service.importFiles(<String>[
        srcA.path,
        srcB.path,
        srcC.path,
        srcD.path,
        '${sources.path}${Platform.pathSeparator}missing.zz',
        '',
        '   ',
        srcDir.path,
      ]);

      expect(result.importedCount, 3);
      expect(result.skippedCount, 5);
      expect(result.failedPaths, isEmpty);
      expect(result.hasFailures, isFalse);
      expect(result.totalRequested, 8);
      expect(result.importedNames, <String>['a (2).zz', 'b.PCD', 'c.pcap']);

      // 原文件保持不动（复制而非移动）。
      expect(await srcA.readAsString(), 'new-zz');
      expect(await srcB.exists(), isTrue);
      // 已存在的 a.zz 不被覆盖。
      expect(
        await File(
          '${library.path}${Platform.pathSeparator}a.zz',
        ).readAsString(),
        'old-zz',
      );
      // 新导入文件内容正确、扩展名保留。
      expect(
        await File(
          '${library.path}${Platform.pathSeparator}a (2).zz',
        ).readAsString(),
        'new-zz',
      );
      expect(
        await File(
          '${library.path}${Platform.pathSeparator}b.PCD',
        ).readAsString(),
        _pcdText(points: 6),
      );
      expect(
        await File(
          '${library.path}${Platform.pathSeparator}c.pcap',
        ).readAsString(),
        'pcap-bytes',
      );
      expect(
        File('${library.path}${Platform.pathSeparator}d.bin').existsSync(),
        isFalse,
      );

      final names = (await service.listFiles()).map((f) => f.name).toSet();
      expect(names, <String>{'a.zz', 'a (2).zz', 'b.PCD', 'c.pcap'});
      // 导入后的 PCD 能被文件头解析识别。
      final importedPcd = (await service.listFiles(
        kind: RecordedFileKind.map,
      )).single;
      expect(await service.readPcdPointCount(importedPcd.path), 6);
    });

    test('连续导入同名文件依次得到 (2)、(3)，且跳过已被占用的序号', () async {
      final src = await _write(sources, 'x.zz', 'x-content');
      final first = await service.importFiles(<String>[src.path]);
      expect(first.importedNames, <String>['x.zz']);
      final second = await service.importFiles(<String>[src.path]);
      expect(second.importedNames, <String>['x (2).zz']);
      final third = await service.importFiles(<String>[src.path]);
      expect(third.importedNames, <String>['x (3).zz']);
      expect(third.importedCount, 1);
      expect(third.skippedCount, 0);

      final names = (await service.listFiles()).map((f) => f.name).toSet();
      expect(names, <String>{'x.zz', 'x (2).zz', 'x (3).zz'});

      // 已有 x.zz、x (2).zz、x (3).zz → 下一次为 x (4).zz。
      final fourth = await service.importFiles(<String>[src.path]);
      expect(fourth.importedNames, <String>['x (4).zz']);
    });

    test('目标目录不存在时自动创建', () async {
      final dest = Directory(
        '${sandbox.path}${Platform.pathSeparator}fresh${Platform.pathSeparator}ZZ',
      );
      final svc = FileManagerService(dest.path);
      final src = await _write(sources, 'fresh.pcd', _pcdText());
      final result = await svc.importFiles(<String>[src.path]);
      expect(result.importedCount, 1);
      expect(await dest.exists(), isTrue);
      expect((await svc.listFiles()).single.name, 'fresh.pcd');
      expect(await svc.totalBytes(), greaterThan(0));
    });

    test('从文件库自身导入同名文件 → 生成副本（不覆盖、不损坏源文件）', () async {
      final original = await _write(library, 'self.pcd', _pcdText(points: 3));
      final result = await service.importFiles(<String>[original.path]);
      expect(result.importedCount, 1);
      expect(result.importedNames, <String>['self (2).pcd']);
      expect(
        await File(
          '${library.path}${Platform.pathSeparator}self (2).pcd',
        ).readAsString(),
        _pcdText(points: 3),
      );
      expect(await original.readAsString(), _pcdText(points: 3));
    });

    test('全部不支持 / 全部不存在：imported 0，skipped 计数正确', () async {
      final bin = await _write(sources, 'a.bin', 'x');
      final txt = await _write(sources, 'b.txt', 'y');
      final result = await service.importFiles(<String>[
        bin.path,
        txt.path,
        '${sources.path}${Platform.pathSeparator}missing.pcd',
      ]);
      expect(result.importedCount, 0);
      expect(result.skippedCount, 3);
      expect(result.failedPaths, isEmpty);
      expect(await service.listFiles(), isEmpty);

      final empty = await service.importFiles(const <String>[]);
      expect(empty.importedCount, 0);
      expect(empty.skippedCount, 0);
      expect(empty.failedPaths, isEmpty);
    });

    test('空目录路径：所有路径记入 failedPaths，不抛异常', () async {
      final src = await _write(sources, 'a.zz', 'x');
      final result = await FileManagerService(
        '',
      ).importFiles(<String>[src.path]);
      expect(result.importedCount, 0);
      expect(result.skippedCount, 0);
      expect(result.failedPaths, <String>[src.path]);
      expect(result.hasFailures, isTrue);
    });
  });
}
