// Ported from Capture: Capture_github/WithoutRealtime/Mid360_Pcap_Capture/lib/services/pcd_file_parser.dart
// (point cloud PCD parser for the embedded Capture PCD viewer — ASCII/binary x y z [+rgb/rgba],
// POINTS/WIDTH, maxPoints stride sampling). Keep in sync with the upstream Capture parser.
//

import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

class PcdParseResult {
  final List<Point3D> points;
  final int sourcePointCount;
  final bool hasColor;
  final String dataType;

  const PcdParseResult({
    required this.points,
    required this.sourcePointCount,
    required this.hasColor,
    required this.dataType,
  });
}

class PcdFileParser {
  Future<PcdParseResult> parse(
    String filePath, {
    int maxPoints = 200000,
    double pointWidth = 1.2,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('PCD 文件不存在: $filePath');
    }

    final bytes = Uint8List.fromList(await file.readAsBytes());
    if (bytes.isEmpty) {
      throw Exception('PCD 文件为空');
    }

    final header = _parseHeader(bytes);
    final dataType = header.dataType.toLowerCase();
    if (dataType == 'ascii') {
      return _parseAscii(
        bytes,
        header,
        maxPoints: maxPoints,
        pointWidth: pointWidth,
      );
    }
    if (dataType == 'binary') {
      return _parseBinary(
        bytes,
        header,
        maxPoints: maxPoints,
        pointWidth: pointWidth,
      );
    }
    throw Exception('暂不支持 DATA ${header.dataType}（当前支持 ascii 和 binary）');
  }

  PcdParseResult _parseAscii(
    Uint8List bytes,
    _PcdHeader header, {
    required int maxPoints,
    required double pointWidth,
  }) {
    final tail = bytes.sublist(header.dataOffset);
    final text = latin1.decode(tail);
    final rawDataLines = text
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .toList(growable: false);

    final sourceCount = rawDataLines.length;
    if (sourceCount == 0) {
      return const PcdParseResult(
        points: <Point3D>[],
        sourcePointCount: 0,
        hasColor: false,
        dataType: 'ascii',
      );
    }

    final stride = math.max(1, (sourceCount / maxPoints).ceil());
    final points = <Point3D>[];
    var hasColor = false;

    for (var i = 0; i < sourceCount; i += stride) {
      final values = rawDataLines[i]
          .trim()
          .split(RegExp(r'\s+'))
          .where((part) => part.isNotEmpty)
          .toList(growable: false);

      if (values.length <= header.maxRequiredFieldIndex) {
        continue;
      }

      final x = double.tryParse(values[header.xIdx]);
      final y = double.tryParse(values[header.yIdx]);
      final z = double.tryParse(values[header.zIdx]);
      if (x == null || y == null || z == null) {
        continue;
      }

      Color? color;
      if (header.colorIdx >= 0) {
        color = _parsePackedColor(
          values[header.colorIdx],
          hasAlpha: header.colorIdx == header.rgbaIdx,
        );
        if (color != null) {
          hasColor = true;
        }
      }

      points.add(Point3D(vm.Vector3(x, y, z), color: color, width: pointWidth));
    }

    return PcdParseResult(
      points: points,
      sourcePointCount: sourceCount,
      hasColor: hasColor,
      dataType: 'ascii',
    );
  }

  PcdParseResult _parseBinary(
    Uint8List bytes,
    _PcdHeader header, {
    required int maxPoints,
    required double pointWidth,
  }) {
    final stride = header.pointStride;
    if (stride <= 0) {
      throw Exception('PCD 二进制头无效：point stride 计算失败');
    }

    final availableBytes = bytes.length - header.dataOffset;
    if (availableBytes <= 0) {
      return const PcdParseResult(
        points: <Point3D>[],
        sourcePointCount: 0,
        hasColor: false,
        dataType: 'binary',
      );
    }

    final maxByData = availableBytes ~/ stride;
    final sourceCount = header.points > 0
        ? math.min(header.points, maxByData)
        : maxByData;
    if (sourceCount <= 0) {
      return const PcdParseResult(
        points: <Point3D>[],
        sourcePointCount: 0,
        hasColor: false,
        dataType: 'binary',
      );
    }

    final sampleStride = math.max(1, (sourceCount / maxPoints).ceil());
    final bd = ByteData.sublistView(bytes);
    final points = <Point3D>[];
    var hasColor = false;

    final xOffset = header.fieldOffset(header.xIdx);
    final yOffset = header.fieldOffset(header.yIdx);
    final zOffset = header.fieldOffset(header.zIdx);

    for (var i = 0; i < sourceCount; i += sampleStride) {
      final base = header.dataOffset + i * stride;

      final x = _readNumberAsDouble(
        bd,
        base + xOffset,
        header.sizes[header.xIdx],
        header.types[header.xIdx],
      );
      final y = _readNumberAsDouble(
        bd,
        base + yOffset,
        header.sizes[header.yIdx],
        header.types[header.yIdx],
      );
      final z = _readNumberAsDouble(
        bd,
        base + zOffset,
        header.sizes[header.zIdx],
        header.types[header.zIdx],
      );
      if (x == null || y == null || z == null) {
        continue;
      }

      Color? color;
      if (header.colorIdx >= 0) {
        final colorOffset = header.fieldOffset(header.colorIdx);
        final packed = _readPackedColorBinary(
          bd,
          base + colorOffset,
          header.sizes[header.colorIdx],
          header.types[header.colorIdx],
        );
        if (packed != null) {
          final argb = header.colorIdx == header.rgbaIdx
              ? packed & 0xFFFFFFFF
              : (0xFF000000 | (packed & 0x00FFFFFF));
          color = Color(argb);
          hasColor = true;
        }
      }

      points.add(Point3D(vm.Vector3(x, y, z), color: color, width: pointWidth));
    }

    return PcdParseResult(
      points: points,
      sourcePointCount: sourceCount,
      hasColor: hasColor,
      dataType: 'binary',
    );
  }

  _PcdHeader _parseHeader(Uint8List bytes) {
    final fields = <String>[];
    final sizes = <int>[];
    final types = <String>[];
    final counts = <int>[];

    int points = 0;
    int width = 0;
    int height = 1;
    String dataType = '';
    int dataOffset = -1;

    var cursor = 0;
    while (cursor < bytes.length) {
      final lineEnd = _indexOfByte(bytes, 10, cursor);
      final end = lineEnd >= 0 ? lineEnd : bytes.length;
      var lineBytes = bytes.sublist(cursor, end);
      if (lineBytes.isNotEmpty && lineBytes.last == 13) {
        lineBytes = lineBytes.sublist(0, lineBytes.length - 1);
      }
      final line = ascii.decode(lineBytes, allowInvalid: true).trim();

      cursor = lineEnd >= 0 ? lineEnd + 1 : bytes.length;

      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }

      final upper = line.toUpperCase();
      if (upper.startsWith('FIELDS ')) {
        fields
          ..clear()
          ..addAll(
            line
                .substring('FIELDS '.length)
                .trim()
                .split(RegExp(r'\s+'))
                .where((part) => part.isNotEmpty)
                .map((part) => part.toLowerCase()),
          );
      } else if (upper.startsWith('SIZE ')) {
        sizes
          ..clear()
          ..addAll(_parseIntList(line.substring('SIZE '.length)));
      } else if (upper.startsWith('TYPE ')) {
        types
          ..clear()
          ..addAll(
            line
                .substring('TYPE '.length)
                .trim()
                .split(RegExp(r'\s+'))
                .where((part) => part.isNotEmpty)
                .map((part) => part.toUpperCase()),
          );
      } else if (upper.startsWith('COUNT ')) {
        counts
          ..clear()
          ..addAll(_parseIntList(line.substring('COUNT '.length)));
      } else if (upper.startsWith('POINTS ')) {
        points = int.tryParse(line.substring('POINTS '.length).trim()) ?? 0;
      } else if (upper.startsWith('WIDTH ')) {
        width = int.tryParse(line.substring('WIDTH '.length).trim()) ?? 0;
      } else if (upper.startsWith('HEIGHT ')) {
        height = int.tryParse(line.substring('HEIGHT '.length).trim()) ?? 1;
      } else if (upper.startsWith('DATA ')) {
        dataType = line.substring('DATA '.length).trim().toLowerCase();
        dataOffset = cursor;
        break;
      }
    }

    if (dataOffset < 0) {
      throw Exception('PCD 头缺少 DATA 字段');
    }
    if (fields.isEmpty) {
      throw Exception('PCD 头缺少 FIELDS 字段');
    }

    while (sizes.length < fields.length) {
      sizes.add(4);
    }
    while (types.length < fields.length) {
      types.add('F');
    }
    while (counts.length < fields.length) {
      counts.add(1);
    }

    if (points <= 0 && width > 0 && height > 0) {
      points = width * height;
    }

    final xIdx = fields.indexOf('x');
    final yIdx = fields.indexOf('y');
    final zIdx = fields.indexOf('z');
    if (xIdx < 0 || yIdx < 0 || zIdx < 0) {
      throw Exception('PCD 字段不完整：缺少 x/y/z');
    }

    final rgbIdx = fields.indexOf('rgb');
    final rgbaIdx = fields.indexOf('rgba');
    final colorIdx = rgbIdx >= 0 ? rgbIdx : rgbaIdx;

    return _PcdHeader(
      fields: fields,
      sizes: sizes,
      types: types,
      counts: counts,
      points: points,
      dataType: dataType,
      dataOffset: dataOffset,
      xIdx: xIdx,
      yIdx: yIdx,
      zIdx: zIdx,
      rgbIdx: rgbIdx,
      rgbaIdx: rgbaIdx,
      colorIdx: colorIdx,
    );
  }

  List<int> _parseIntList(String text) {
    return text
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .map((part) => int.tryParse(part) ?? 0)
        .toList(growable: false);
  }

  int _indexOfByte(Uint8List bytes, int value, int start) {
    for (var i = start; i < bytes.length; i++) {
      if (bytes[i] == value) {
        return i;
      }
    }
    return -1;
  }

  double? _readNumberAsDouble(
    ByteData data,
    int offset,
    int size,
    String type,
  ) {
    if (offset < 0 || offset + size > data.lengthInBytes || size <= 0) {
      return null;
    }

    switch (type) {
      case 'F':
        if (size == 4) return data.getFloat32(offset, Endian.little);
        if (size == 8) return data.getFloat64(offset, Endian.little);
        return null;
      case 'I':
        if (size == 1) return data.getInt8(offset).toDouble();
        if (size == 2) return data.getInt16(offset, Endian.little).toDouble();
        if (size == 4) return data.getInt32(offset, Endian.little).toDouble();
        if (size == 8) return data.getInt64(offset, Endian.little).toDouble();
        return null;
      case 'U':
        if (size == 1) return data.getUint8(offset).toDouble();
        if (size == 2) return data.getUint16(offset, Endian.little).toDouble();
        if (size == 4) return data.getUint32(offset, Endian.little).toDouble();
        if (size == 8) return data.getUint64(offset, Endian.little).toDouble();
        return null;
      default:
        return null;
    }
  }

  int? _readPackedColorBinary(
    ByteData data,
    int offset,
    int size,
    String type,
  ) {
    if (offset < 0 || offset + size > data.lengthInBytes || size <= 0) {
      return null;
    }

    if (type == 'F' && size == 4) {
      return data.getUint32(offset, Endian.little);
    }
    if (type == 'U') {
      if (size == 4) return data.getUint32(offset, Endian.little);
      if (size == 8) return data.getUint64(offset, Endian.little).toInt();
    }
    if (type == 'I') {
      if (size == 4) return data.getInt32(offset, Endian.little);
      if (size == 8) return data.getInt64(offset, Endian.little).toInt();
    }
    return null;
  }

  Color? _parsePackedColor(String rawValue, {required bool hasAlpha}) {
    final raw = rawValue.trim();
    if (raw.isEmpty) {
      return null;
    }

    try {
      final packed = _toPackedInt(raw);
      if (hasAlpha) {
        final argb = packed & 0xFFFFFFFF;
        return Color(argb);
      }
      final rgb = packed & 0x00FFFFFF;
      return Color(0xFF000000 | rgb);
    } catch (_) {
      return null;
    }
  }

  int _toPackedInt(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('.') || lower.contains('e')) {
      final floatValue = double.parse(raw);
      final data = ByteData(4)..setFloat32(0, floatValue, Endian.little);
      return data.getUint32(0, Endian.little);
    }
    return int.parse(raw);
  }
}

class _PcdHeader {
  final List<String> fields;
  final List<int> sizes;
  final List<String> types;
  final List<int> counts;
  final int points;
  final String dataType;
  final int dataOffset;
  final int xIdx;
  final int yIdx;
  final int zIdx;
  final int rgbIdx;
  final int rgbaIdx;
  final int colorIdx;

  const _PcdHeader({
    required this.fields,
    required this.sizes,
    required this.types,
    required this.counts,
    required this.points,
    required this.dataType,
    required this.dataOffset,
    required this.xIdx,
    required this.yIdx,
    required this.zIdx,
    required this.rgbIdx,
    required this.rgbaIdx,
    required this.colorIdx,
  });

  int get maxRequiredFieldIndex {
    final mustHave = <int>[xIdx, yIdx, zIdx];
    if (colorIdx >= 0) {
      mustHave.add(colorIdx);
    }
    mustHave.sort();
    return mustHave.last;
  }

  int get pointStride {
    var sum = 0;
    for (var i = 0; i < fields.length; i++) {
      sum += sizes[i] * counts[i];
    }
    return sum;
  }

  int fieldOffset(int fieldIndex) {
    var offset = 0;
    for (var i = 0; i < fieldIndex; i++) {
      offset += sizes[i] * counts[i];
    }
    return offset;
  }
}
