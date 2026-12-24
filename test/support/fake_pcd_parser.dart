import 'dart:math' as math;

import 'package:ditredi/ditredi.dart';
import 'package:pointtrail_flutter/capture_viewer/pcd_file_parser.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// One recorded [FakePcdParser.parse] call.
class FakePcdParseCall {
  const FakePcdParseCall(this.path, this.maxPoints, this.pointWidth);

  final String path;
  final int maxPoints;
  final double pointWidth;

  @override
  String toString() =>
      'parse($path, maxPoints: $maxPoints, width: $pointWidth)';
}

/// In-memory replacement for the real Capture [PcdFileParser].
///
/// Widget tests must not touch real files or real async I/O (widget tests run
/// in fake async), so the snapshot feeder's `viewer.loadSnapshot(path)` is
/// served from memory. The sampling rule mirrors the real parser's stride
/// (`ceil(sourceCount / maxPoints)`) so budget / count behaviour is faithful;
/// the real ASCII/binary parsing is covered by `pcd_file_parser_test.dart`.
class FakePcdParser extends PcdFileParser {
  FakePcdParser({List<Point3D>? points, int? sourceCount})
    : points = points ?? defaultCloud(),
      sourceCountOverride = sourceCount;

  /// Source points in PCD coordinates (x, y, z); the viewer converts them to
  /// viewer axes (x, z, -y) itself.
  List<Point3D> points;

  /// Optional raw source count (e.g. to emulate a cloud larger than the
  /// sampled display set). Defaults to `points.length`.
  int? sourceCountOverride;

  /// When true the next [parse] throws (simulates a missing/broken snapshot).
  bool failNext = false;

  /// Number of upcoming parses that should fail.
  int failCount = 0;

  /// When set, [parse] awaits this future before returning (gates async tests).
  Future<void> Function()? beforeReturn;

  final List<FakePcdParseCall> calls = <FakePcdParseCall>[];

  List<String> get paths => calls.map((c) => c.path).toList();

  @override
  Future<PcdParseResult> parse(
    String filePath, {
    int maxPoints = 200000,
    double pointWidth = 1.2,
  }) async {
    calls.add(FakePcdParseCall(filePath, maxPoints, pointWidth));
    final hook = beforeReturn;
    if (hook != null) await hook();
    if (failNext || failCount > 0) {
      if (failNext) failNext = false;
      if (failCount > 0) failCount--;
      throw Exception('PCD 文件不存在: $filePath');
    }
    final all = points;
    final stride = all.isEmpty
        ? 1
        : math.max(1, (all.length / maxPoints).ceil());
    final sampled = <Point3D>[];
    for (var i = 0; i < all.length; i += stride) {
      final p = all[i];
      sampled.add(
        Point3D(vm.Vector3.copy(p.position), color: p.color, width: pointWidth),
      );
    }
    return PcdParseResult(
      points: sampled,
      sourcePointCount: sourceCountOverride ?? all.length,
      hasColor: false,
      dataType: 'ascii',
    );
  }

  /// 12 points along +x with varying PCD z; distances 1.41…12.82 m and
  /// z ∈ [-1.0, 4.5] m. Small enough to inspect, varied enough for the
  /// distance/height ramps.
  static List<Point3D> defaultCloud() {
    return List<Point3D>.generate(12, (i) {
      final x = 1.0 + i;
      final z = -1.0 + i * 0.5;
      return Point3D(vm.Vector3(x, 0.0, z), width: 1.2, color: null);
    }, growable: false);
  }

  /// A larger cloud used for display-budget tests: [count] points spanning
  /// x 0.1‥10 m and z -1‥1 m (all distinct enough for sampling checks).
  static List<Point3D> largeCloud({int count = 30000}) {
    return List<Point3D>.generate(count, (i) {
      final x = 0.1 + (i / count) * 10.0;
      final z = -1.0 + ((i % 101) / 100.0) * 2.0;
      return Point3D(vm.Vector3(x, 0.0, z), width: 1.2, color: null);
    }, growable: false);
  }
}
