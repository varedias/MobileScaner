import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/capture_viewer/pcd_file_parser.dart';

/// Real-file unit tests for the Capture PCD parser ported into
/// `lib/capture_viewer/pcd_file_parser.dart` (ASCII + binary x y z [+rgb/rgba],
/// POINTS/WIDTH, maxPoints stride sampling, error handling).
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pointtrail_pcd_parser_test_');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<String> writePcd(String name, List<int> bytes) async {
    final file = File('${tmp.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  String asciiHeader({
    String fields = 'x y z intensity',
    String size = '4 4 4 4',
    String type = 'F F F F',
    String count = '1 1 1 1',
    int points = 0,
    int width = 0,
    int height = 1,
    String data = 'ascii',
  }) {
    final buffer = StringBuffer()
      ..writeln('# .PCD v0.7 - Point Cloud Data file format')
      ..writeln('VERSION 0.7')
      ..writeln('FIELDS $fields')
      ..writeln('SIZE $size')
      ..writeln('TYPE $type')
      ..writeln('COUNT $count')
      ..writeln('WIDTH $width')
      ..writeln('HEIGHT $height')
      ..writeln('VIEWPOINT 0 0 0 1 0 0 0');
    if (points > 0) buffer.writeln('POINTS $points');
    buffer.writeln('DATA $data');
    return buffer.toString();
  }

  Future<Uint8List> binaryPcd({
    required List<List<num>> xyz,
    List<int>? rgbPacked,
    bool rgba = false,
    int declaredPoints = 0,
  }) async {
    final header = asciiHeader(
      fields: rgbPacked != null ? 'x y z rgb' : 'x y z intensity',
      size: rgbPacked != null ? '4 4 4 4' : '4 4 4 4',
      type: rgbPacked != null ? 'F F F F' : 'F F F F',
      count: '1 1 1 1',
      points: declaredPoints,
      width: declaredPoints,
      data: 'binary',
    );
    final headerBytes = Uint8List.fromList(header.codeUnits);
    final body = BytesBuilder();
    for (var i = 0; i < xyz.length; i++) {
      final row = ByteData(16);
      row.setFloat32(0, xyz[i][0].toDouble(), Endian.little);
      row.setFloat32(4, xyz[i][1].toDouble(), Endian.little);
      row.setFloat32(8, xyz[i][2].toDouble(), Endian.little);
      if (rgbPacked != null) {
        if (rgba) {
          row.setUint32(12, rgbPacked[i] & 0xFFFFFFFF, Endian.little);
        } else {
          row.setFloat32(12, 0, Endian.little); // placeholder overwritten below
          row.setUint32(12, rgbPacked[i] & 0x00FFFFFF, Endian.little);
        }
      } else {
        row.setFloat32(12, 0.5 * i, Endian.little);
      }
      body.add(row.buffer.asUint8List());
    }
    final result = BytesBuilder()
      ..add(headerBytes)
      ..add(body.toBytes());
    return result.toBytes();
  }

  group('ASCII PCD', () {
    test(
      'parses x y z intensity rows, POINTS/WIDTH and applies pointWidth',
      () async {
        final path = await writePcd('ascii.pcd', () {
          final text =
              '${asciiHeader(points: 4, width: 4)}'
              '1.0 2.0 3.0 10\n'
              '-1.5 0.25 4.5 20\n'
              '0 0 0 30\n'
              '9.99 -8.88 7.77 40\n';
          return text.codeUnits;
        }());

        final result = await PcdFileParser().parse(path, pointWidth: 2.4);

        expect(result.dataType, 'ascii');
        expect(result.sourcePointCount, 4);
        expect(result.hasColor, isFalse);
        expect(result.points, hasLength(4));
        expect(result.points[0].position.x, 1.0);
        expect(result.points[0].position.y, 2.0);
        expect(result.points[0].position.z, 3.0);
        expect(result.points[1].position.x, -1.5);
        expect(result.points[1].position.y, 0.25);
        expect(result.points[1].position.z, 4.5);
        expect(result.points[3].position.x, 9.99);
        expect(result.points[3].position.y, -8.88);
        expect(result.points[3].position.z, 7.77);
        expect(result.points.every((p) => p.width == 2.4), isTrue);
        expect(result.points.every((p) => p.color == null), isTrue);
      },
    );

    test('derives POINTS from WIDTH × HEIGHT when POINTS is absent', () async {
      final path = await writePcd(
        'width_height.pcd',
        '${asciiHeader(width: 3, height: 1)}1 2 3 0\n4 5 6 0\n7 8 9 0\n'
            .codeUnits,
      );
      final result = await PcdFileParser().parse(path);
      expect(result.points, hasLength(3));
      expect(result.sourcePointCount, 3);
    });

    test(
      'samples with stride ceil(source / maxPoints) and keeps the raw count',
      () async {
        final lines = StringBuffer();
        for (var i = 0; i < 10; i++) {
          lines.writeln('${i.toDouble()} 0 0 0');
        }
        final path = await writePcd(
          'sample.pcd',
          '${asciiHeader(points: 10, width: 10)}$lines'.codeUnits,
        );

        final result = await PcdFileParser().parse(path, maxPoints: 3);
        // stride = ceil(10 / 3) = 4 → rows 0, 4, 8.
        expect(result.points, hasLength(3));
        expect(result.points.map((p) => p.position.x), <double>[0, 4, 8]);
        expect(result.sourcePointCount, 10);

        final all = await PcdFileParser().parse(path, maxPoints: 100);
        expect(all.points, hasLength(10));
        expect(all.sourcePointCount, 10);
      },
    );

    test('skips blank lines and malformed rows; CRLF is accepted', () async {
      final path = await writePcd(
        'messy.pcd',
        '${asciiHeader(points: 4, width: 4).replaceAll('\n', '\r\n')}'
                '1 2 3 0\r\n'
                '\r\n'
                'bad row\r\n'
                '4 5 6 0\r\n'
                '7 8\r\n'
                '9 10 11 0\r\n'
            .codeUnits,
      );
      final result = await PcdFileParser().parse(path, maxPoints: 100);
      // Capture counts every non-empty data line as source; malformed rows are
      // skipped when building points.
      expect(result.sourcePointCount, 5, reason: 'non-empty data lines');
      expect(result.points, hasLength(3));
      expect(result.points.map((p) => p.position.x), <double>[1, 4, 9]);
    });

    test('parses packed rgb (int and float encodings) and rgba', () async {
      final rgb = await writePcd(
        'rgb.pcd',
        '${asciiHeader(fields: 'x y z rgb', size: '4 4 4 4', points: 2, width: 2)}'
                '1 2 3 16711680\n'
                '4 5 6 255\n'
            .codeUnits,
      );
      final rgbResult = await PcdFileParser().parse(rgb);
      expect(rgbResult.hasColor, isTrue);
      expect(rgbResult.points[0].color, const Color(0xFFFF0000));
      expect(rgbResult.points[1].color, const Color(0xFF0000FF));

      // rgb stored as a float whose little-endian bits are 0x00112233.
      final bits = ByteData(4)..setUint32(0, 0x00112233, Endian.little);
      final floatValue = bits.getFloat32(0, Endian.little);
      final rgba = await writePcd(
        'rgba.pcd',
        '${asciiHeader(fields: 'x y z rgba', size: '4 4 4 4', points: 1, width: 1)}'
                '1 2 3 $floatValue\n'
            .codeUnits,
      );
      final rgbaResult = await PcdFileParser().parse(rgba);
      expect(rgbaResult.hasColor, isTrue);
      expect(rgbaResult.points.single.color, const Color(0x00112233));
    });

    test(
      'returns an empty point list for a valid header without data rows',
      () async {
        final path = await writePcd('empty_rows.pcd', asciiHeader().codeUnits);
        final result = await PcdFileParser().parse(path);
        expect(result.points, isEmpty);
        expect(result.sourcePointCount, 0);
        expect(result.hasColor, isFalse);
      },
    );
  });

  group('binary PCD', () {
    test('parses little-endian F float rows including intensity', () async {
      final path = await writePcd(
        'binary.pcd',
        await binaryPcd(
          xyz: <List<num>>[
            <num>[1.0, 2.0, 3.0],
            <num>[-4.5, 0.0, 6.25],
            <num>[10.0, -20.0, 30.0],
          ],
          declaredPoints: 3,
        ),
      );

      final result = await PcdFileParser().parse(path, pointWidth: 1.8);
      expect(result.dataType, 'binary');
      expect(result.sourcePointCount, 3);
      expect(result.points, hasLength(3));
      expect(result.points[0].position.x, 1.0);
      expect(result.points[0].position.y, 2.0);
      expect(result.points[0].position.z, 3.0);
      expect(result.points[1].position.x, -4.5);
      expect(result.points[1].position.y, 0.0);
      expect(result.points[1].position.z, 6.25);
      expect(result.points[2].position.x, 10.0);
      expect(result.points[2].position.y, -20.0);
      expect(result.points[2].position.z, 30.0);
      expect(result.points.every((p) => p.width == 1.8), isTrue);
      expect(result.points.every((p) => p.color == null), isTrue);
    });

    test('samples binary rows with the same stride rule', () async {
      final rows = <List<num>>[
        for (var i = 0; i < 5; i++) <num>[i.toDouble(), 0, 0],
      ];
      final path = await writePcd(
        'binary_sample.pcd',
        await binaryPcd(xyz: rows, declaredPoints: 5),
      );
      final result = await PcdFileParser().parse(path, maxPoints: 2);
      // stride = ceil(5 / 2) = 3 → rows 0, 3.
      expect(result.points, hasLength(2));
      expect(result.points.map((p) => p.position.x), <double>[0, 3]);
      expect(result.sourcePointCount, 5);
    });

    test('reads packed rgb from binary float bits as 0xFFRRGGBB', () async {
      final path = await writePcd(
        'binary_rgb.pcd',
        await binaryPcd(
          xyz: <List<num>>[
            <num>[1, 2, 3],
            <num>[4, 5, 6],
          ],
          rgbPacked: <int>[0x112233, 0x445566],
          declaredPoints: 2,
        ),
      );
      final result = await PcdFileParser().parse(path);
      expect(result.hasColor, isTrue);
      expect(result.points[0].color, const Color(0xFF112233));
      expect(result.points[1].color, const Color(0xFF445566));
    });

    test('limits binary source count to the available bytes', () async {
      // Header claims 10 points, body only contains 2 rows.
      final full = await binaryPcd(
        xyz: <List<num>>[
          <num>[1, 2, 3],
          <num>[4, 5, 6],
        ],
        declaredPoints: 10,
      );
      final path = await writePcd('binary_short.pcd', full);
      final result = await PcdFileParser().parse(path);
      expect(result.sourcePointCount, 2);
      expect(result.points, hasLength(2));
    });
  });

  group('errors', () {
    test('missing file', () async {
      await expectLater(
        PcdFileParser().parse('${tmp.path}${Platform.pathSeparator}nope.pcd'),
        throwsA(
          predicate(
            (Object e) => e.toString().contains('PCD 文件不存在'),
            'missing file message',
          ),
        ),
      );
    });

    test('empty file', () async {
      final path = await writePcd('zero.pcd', <int>[]);
      await expectLater(
        PcdFileParser().parse(path),
        throwsA(
          predicate(
            (Object e) => e.toString().contains('PCD 文件为空'),
            'empty file message',
          ),
        ),
      );
    });

    test('missing DATA / FIELDS / xyz and unsupported DATA types', () async {
      Future<void> expectMessage(String content, String message) async {
        final path = await writePcd(
          'bad_${content.hashCode}.pcd',
          content.codeUnits,
        );
        await expectLater(
          PcdFileParser().parse(path),
          throwsA(
            predicate((Object e) => e.toString().contains(message), message),
          ),
        );
      }

      await expectMessage(
        'VERSION 0.7\nFIELDS x y z\nSIZE 4 4 4\nTYPE F F F\n',
        '缺少 DATA 字段',
      );
      await expectMessage('VERSION 0.7\nDATA ascii\n1 2 3\n', '缺少 FIELDS 字段');
      await expectMessage(
        'VERSION 0.7\nFIELDS x y z\nSIZE 4 4 4\nTYPE F F F\nWIDTH 1\nHEIGHT 1\n',
        '缺少 DATA 字段',
      );
      await expectMessage(
        'VERSION 0.7\nFIELDS x y\nSIZE 4 4\nTYPE F F\nDATA ascii\n1 2\n',
        '缺少 x/y/z',
      );
      await expectMessage(
        'VERSION 0.7\nFIELDS x y z\nSIZE 4 4 4\nTYPE F F F\nDATA binary_compressed\n',
        '暂不支持 DATA',
      );
    });
  });
}
