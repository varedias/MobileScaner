// Unit tests for lib/measure/g1_geometry.dart (G1 measurement geometry).
//
// All coordinates are synthetic **source-world metres** with the default
// Z-up convention unless `up` is passed explicitly. Exact analytic cases use
// tight tolerances; grid-sampled cases state the expected staircase error of
// the sampling (e.g. a 4×3 m slab sampled at 0.05 m on an 0.08 m grid covers
// 1900 valid cells → 6.08 m³ instead of the analytic 6.0 m³).
//
// Only pure geometry is exercised here — no Flutter widgets, no I/O.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/measure/g1_geometry.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

// ---------------------------------------------------------------------------
// Test helpers
// ---------------------------------------------------------------------------

vm.Vector3 _v(double x, double y, double z) => vm.Vector3(x, y, z);

vm.Vector3 _cross(vm.Vector3 a, vm.Vector3 b) => vm.Vector3(
  a.y * b.z - a.z * b.y,
  a.z * b.x - a.x * b.z,
  a.x * b.y - a.y * b.x,
);

/// Stable coordinate key (rounded to 1e-6 m) for unordered set comparisons.
String _key(vm.Vector3 p) =>
    '${p.x.toStringAsFixed(6)},${p.y.toStringAsFixed(6)},${p.z.toStringAsFixed(6)}';

List<String> _keys(Iterable<vm.Vector3> pts) => pts.map(_key).toList();

void _expectVec(
  vm.Vector3 actual,
  vm.Vector3 expected, [
  double tolerance = 1e-9,
]) {
  expect(actual.x, closeTo(expected.x, tolerance), reason: 'x of $actual');
  expect(actual.y, closeTo(expected.y, tolerance), reason: 'y of $actual');
  expect(actual.z, closeTo(expected.z, tolerance), reason: 'z of $actual');
}

/// 4×3 rectangle in the XY plane (z = [z]), picked counter-clockwise.
List<vm.Vector3> _rectXy({
  double width = 4.0,
  double depth = 3.0,
  double z = 0.0,
}) => <vm.Vector3>[
  _v(0, 0, z),
  _v(width, 0, z),
  _v(width, depth, z),
  _v(0, depth, z),
];

/// A 4×3 rectangle lying in the plane through [origin] with orthonormal
/// in-plane axes `u` (length 4) and `v` (depth 3), where `u × v = normal`.
List<vm.Vector3> _tiltedRectangle(vm.Vector3 normal) {
  final n = normal.normalized();
  var u = _cross(n, _v(0, 0, 1));
  if (u.length < 1e-9) u = _cross(n, _v(1, 0, 0));
  u = u.normalized();
  final v = _cross(n, u).normalized();
  final origin = _v(1, -2, 0.5);
  return <vm.Vector3>[
    origin,
    origin + u * 4.0,
    origin + u * 4.0 + v * 3.0,
    origin + v * 3.0,
  ];
}

/// 8 corners of a length×width×height box centred at [center], whose long
/// axis is local X rotated [yawDeg] about +Z. No particular order.
List<vm.Vector3> _rotatedBoxCorners({
  double length = 2.0,
  double width = 1.0,
  double height = 0.5,
  double yawDeg = 0.0,
  vm.Vector3? center,
}) {
  final c = center ?? vm.Vector3.zero();
  final rad = yawDeg * math.pi / 180.0;
  final ca = math.cos(rad);
  final sa = math.sin(rad);
  final pts = <vm.Vector3>[];
  for (final sx in const <double>[-1.0, 1.0]) {
    for (final sy in const <double>[-1.0, 1.0]) {
      for (final sz in const <double>[-1.0, 1.0]) {
        final lx = sx * length / 2.0;
        final ly = sy * width / 2.0;
        final lz = sz * height / 2.0;
        pts.add(
          vm.Vector3(
            c.x + lx * ca - ly * sa,
            c.y + lx * sa + ly * ca,
            c.z + lz,
          ),
        );
      }
    }
  }
  return pts;
}

/// Dense surface samples of a length×width×height box (local X = length,
/// local Y = width, local Z = height), rotated [yawDeg] about +Z and centred
/// at [center]. With [swapWidthAndHeightAxes] local Y and Z are swapped
/// before rotation, producing a box whose height lies along world Y.
/// Default arguments produce 846 points (including shared edges).
List<vm.Vector3> _boxSurfaceSamples({
  double length = 2.0,
  double width = 1.0,
  double height = 0.5,
  double yawDeg = 0.0,
  vm.Vector3? center,
  double step = 0.1,
  bool swapWidthAndHeightAxes = false,
}) {
  final c = center ?? vm.Vector3.zero();
  final local = <vm.Vector3>[];
  int segments(double extent) => math.max(1, (extent / step).round());
  final nx = segments(length);
  final ny = segments(width);
  final nz = segments(height);

  // Faces perpendicular to local Z (top / bottom).
  for (var i = 0; i <= nx; i++) {
    final x = -length / 2.0 + length * i / nx;
    for (var j = 0; j <= ny; j++) {
      final y = -width / 2.0 + width * j / ny;
      local.add(vm.Vector3(x, y, height / 2.0));
      local.add(vm.Vector3(x, y, -height / 2.0));
    }
  }
  // Faces perpendicular to local Y.
  for (var i = 0; i <= nx; i++) {
    final x = -length / 2.0 + length * i / nx;
    for (var k = 0; k <= nz; k++) {
      final z = -height / 2.0 + height * k / nz;
      local.add(vm.Vector3(x, width / 2.0, z));
      local.add(vm.Vector3(x, -width / 2.0, z));
    }
  }
  // Faces perpendicular to local X.
  for (var j = 0; j <= ny; j++) {
    final y = -width / 2.0 + width * j / ny;
    for (var k = 0; k <= nz; k++) {
      final z = -height / 2.0 + height * k / nz;
      local.add(vm.Vector3(length / 2.0, y, z));
      local.add(vm.Vector3(-length / 2.0, y, z));
    }
  }

  final rad = yawDeg * math.pi / 180.0;
  final ca = math.cos(rad);
  final sa = math.sin(rad);
  final pts = <vm.Vector3>[];
  for (final p in local) {
    final lx = p.x;
    var ly = p.y;
    var lz = p.z;
    if (swapWidthAndHeightAxes) {
      final tmp = ly;
      ly = lz;
      lz = tmp;
    }
    pts.add(
      vm.Vector3(c.x + lx * ca - ly * sa, c.y + lx * sa + ly * ca, c.z + lz),
    );
  }
  return pts;
}

/// Points at the centres of a [cols]×[rows] grid of [grid]-metre cells
/// covering `[x0, x0 + cols·grid] × [y0, y0 + rows·grid]` in the XY plane.
/// One point per entry of [heights], at `(centreX, centreY, height)`.
List<vm.Vector3> _cellCenterPoints({
  int cols = 40,
  int rows = 30,
  double grid = 0.1,
  double x0 = 0.0,
  double y0 = 0.0,
  List<double> heights = const <double>[0.5],
}) {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < cols; i++) {
    final x = x0 + (i + 0.5) * grid;
    for (var j = 0; j < rows; j++) {
      final y = y0 + (j + 0.5) * grid;
      for (final h in heights) {
        pts.add(vm.Vector3(x, y, h));
      }
    }
  }
  return pts;
}

/// 4×3 m slab sampled at 0.05 m spacing on a half-step offset lattice:
/// x = 0.025 … 3.975 (80 columns), y = 0.025 … 2.975 (60 rows) → 4800 points
/// at [height].
List<vm.Vector3> _slabTopSamples({
  double x0 = 0.0,
  double y0 = 0.0,
  double width = 4.0,
  double depth = 3.0,
  double height = 0.5,
  double step = 0.05,
}) {
  final pts = <vm.Vector3>[];
  for (var i = 0; i * step < width - 1e-9; i++) {
    final x = x0 + step / 2.0 + i * step;
    for (var j = 0; j * step < depth - 1e-9; j++) {
      final y = y0 + step / 2.0 + j * step;
      pts.add(vm.Vector3(x, y, height));
    }
  }
  return pts;
}

/// 40×30 cells of 0.1 m over 4×3 m; each cell centre holds 1 base point and
/// 9 top points so that the 5th percentile is the base and the per-cell 90th
/// percentile is the top. 12 000 points in total.
List<vm.Vector3> _layeredSlabPoints({
  double baseHeight = 0.0,
  double topHeight = 0.5,
}) {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < 40; i++) {
    final x = (i + 0.5) * 0.1;
    for (var j = 0; j < 30; j++) {
      final y = (j + 0.5) * 0.1;
      pts.add(vm.Vector3(x, y, baseHeight));
      for (var k = 0; k < 9; k++) {
        pts.add(vm.Vector3(x, y, topHeight));
      }
    }
  }
  return pts;
}

/// 4×3 m at 0.1 m cell centres: left half (600 cells) at +0.5 m, right half
/// (600 cells) at -0.3 m.
List<vm.Vector3> _mixedAboveBelowPoints() {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < 40; i++) {
    final x = (i + 0.5) * 0.1;
    for (var j = 0; j < 30; j++) {
      final y = (j + 0.5) * 0.1;
      pts.add(vm.Vector3(x, y, i < 20 ? 0.5 : -0.3));
    }
  }
  return pts;
}

/// A half-missing slab: only the left half (x < 2) of a 4×3 grid is filled,
/// plus the four corners of the full 4×3 region so the convex hull (and thus
/// the footprint) still spans the whole 4×3 m. Valid cells: 603, footprint
/// cells: 1200 → coverage 50.25 %.
List<vm.Vector3> _holedSlabPoints() {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < 20; i++) {
    final x = (i + 0.5) * 0.1;
    for (var j = 0; j < 30; j++) {
      pts.add(vm.Vector3(x, (j + 0.5) * 0.1, 0.5));
    }
  }
  pts.addAll(<vm.Vector3>[
    _v(0, 0, 0.5),
    _v(4, 0, 0.5),
    _v(4, 3, 0.5),
    _v(0, 3, 0.5),
  ]);
  return pts;
}

/// One top point per 0.1 m cell over 4×3 m (1200 points), plus a second
/// identical top point for the left half (i < 20) → the left 600 cells hold
/// 2 points and the right 600 cells hold 1 point.
List<vm.Vector3> _doubleCoveredHalfSlabPoints() {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < 40; i++) {
    final x = (i + 0.5) * 0.1;
    for (var j = 0; j < 30; j++) {
      final y = (j + 0.5) * 0.1;
      pts.add(vm.Vector3(x, y, 0.5));
      if (i < 20) pts.add(vm.Vector3(x, y, 0.5));
    }
  }
  return pts;
}

/// Each of the 1200 cell centres holds five points at z = 0.2 and five at
/// z = 0.6 (12 000 points): the median is 0.4 (linear interpolation), the
/// 90th percentile is 0.6, the minimum 0.2 and the maximum 0.6.
List<vm.Vector3> _fiveLowFiveHighPoints() {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < 40; i++) {
    final x = (i + 0.5) * 0.1;
    for (var j = 0; j < 30; j++) {
      final y = (j + 0.5) * 0.1;
      for (var k = 0; k < 5; k++) {
        pts.add(vm.Vector3(x, y, 0.2));
      }
      for (var k = 0; k < 5; k++) {
        pts.add(vm.Vector3(x, y, 0.6));
      }
    }
  }
  return pts;
}

/// A 4×3 m slab sampled on the slope `z = 0.2·x + 0.5` at 0.05 m spacing
/// (x = 0.025 … 3.975, y = 0.05 … 1.95). Its base is the plane `z = 0.2·x`.
List<vm.Vector3> _slopedTopPoints() {
  final pts = <vm.Vector3>[];
  for (var i = 0; i < 80; i++) {
    final x = 0.025 + 0.05 * i;
    for (var j = 0; j < 40; j++) {
      final y = 0.025 + 0.05 * j;
      pts.add(vm.Vector3(x, y, 0.2 * x + 0.5));
    }
  }
  return pts;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('format helpers', () {
    test('formatSquareMeters uses 3 decimals and m²', () {
      expect(formatSquareMeters(12), '12.000 m²');
      expect(formatSquareMeters(0), '0.000 m²');
      expect(formatSquareMeters(12.3456), '12.346 m²');
      expect(formatSquareMeters(-1.5), '-1.500 m²');
      expect(formatSquareMeters(1e-3), '0.001 m²');
      expect(formatSquareMeters(-1e-9), '0.000 m²');
    });

    test('formatSquareMeters renders non-finite values as — m²', () {
      expect(formatSquareMeters(double.nan), '— m²');
      expect(formatSquareMeters(double.infinity), '— m²');
      expect(formatSquareMeters(double.negativeInfinity), '— m²');
    });

    test('formatCubicMeters uses 3 decimals and m³', () {
      expect(formatCubicMeters(6), '6.000 m³');
      expect(formatCubicMeters(0), '0.000 m³');
      expect(formatCubicMeters(1.23456), '1.235 m³');
      expect(formatCubicMeters(-1.2), '-1.200 m³');
      expect(formatCubicMeters(-1e-9), '0.000 m³');
    });

    test('formatCubicMeters renders non-finite values as — m³', () {
      expect(formatCubicMeters(double.nan), '— m³');
      expect(formatCubicMeters(double.infinity), '— m³');
      expect(formatCubicMeters(double.negativeInfinity), '— m³');
    });
  });

  group('measureAngle', () {
    test('90° right angle with default and arbitrary vertex', () {
      final r = measureAngle(_v(1, 0, 0), _v(0, 0, 0), _v(0, 1, 0));
      expect(r.isDegenerate, isFalse);
      expect(r.angleDegrees, closeTo(90.0, 1e-12));
      expect(r.supplementDegrees, closeTo(90.0, 1e-12));
      expect(r.label, '90.0°');
      expect(r.detailLabel, '补角 90.0°');
      _expectVec(r.a, _v(1, 0, 0));
      _expectVec(r.vertex, _v(0, 0, 0));
      _expectVec(r.c, _v(0, 1, 0));

      final vertex = _v(2, -3, 4);
      final moved = measureAngle(
        vertex + _v(0.3, 0.4, 0),
        vertex,
        vertex + _v(-0.4, 0.3, 0),
      );
      expect(moved.isDegenerate, isFalse);
      expect(moved.angleDegrees, closeTo(90.0, 1e-9));
      expect(moved.supplementDegrees, closeTo(90.0, 1e-9));
      _expectVec(moved.vertex, vertex);
    });

    test('ray lengths do not matter (non-unit rays)', () {
      final r = measureAngle(_v(10, 0, 0), _v(0, 0, 0), _v(0, 0.5, 0));
      expect(r.angleDegrees, closeTo(90.0, 1e-12));
      expect(r.isDegenerate, isFalse);
    });

    test('180° opposite collinear rays are valid', () {
      final r = measureAngle(_v(1, 0, 0), _v(0, 0, 0), _v(-1, 0, 0));
      expect(r.isDegenerate, isFalse);
      expect(r.angleDegrees, closeTo(180.0, 1e-9));
      expect(r.supplementDegrees, closeTo(0.0, 1e-9));
      expect(r.label, '180.0°');
      expect(r.detailLabel, '补角 0.0°');

      final oblique = measureAngle(_v(1, 2, 3), _v(0, 0, 0), _v(-2, -4, -6));
      expect(oblique.isDegenerate, isFalse);
      expect(oblique.angleDegrees, closeTo(180.0, 1e-9));
      expect(oblique.label, '180.0°');
    });

    test('0° same-direction rays are valid', () {
      final r = measureAngle(_v(1, 0, 0), _v(0, 0, 0), _v(2, 0, 0));
      expect(r.isDegenerate, isFalse);
      expect(r.angleDegrees, closeTo(0.0, 1e-12));
      expect(r.supplementDegrees, closeTo(180.0, 1e-12));
      expect(r.label, '0.0°');
      expect(r.detailLabel, '补角 180.0°');

      final oblique = measureAngle(_v(1, 2, 3), _v(0, 0, 0), _v(2, 4, 6));
      expect(oblique.isDegenerate, isFalse);
      expect(oblique.angleDegrees, closeTo(0.0, 1e-9));
    });

    test('60° non-orthogonal angle and its supplement', () {
      final r = measureAngle(
        _v(1, 0, 0),
        _v(0, 0, 0),
        _v(0.5, math.sqrt(3) / 2, 0),
      );
      expect(r.isDegenerate, isFalse);
      expect(r.angleDegrees, closeTo(60.0, 1e-9));
      expect(r.supplementDegrees, closeTo(120.0, 1e-9));
      expect(r.label, '60.0°');
      expect(r.detailLabel, '补角 120.0°');

      final vertex = _v(-1, 2, 0.5);
      final moved = measureAngle(
        vertex + _v(1, 0, 0),
        vertex,
        vertex + _v(0.5, math.sqrt(3) / 2, 0),
      );
      expect(moved.angleDegrees, closeTo(60.0, 1e-9));
      expect(moved.supplementDegrees, closeTo(120.0, 1e-9));
    });

    test('45° and a 3D angle (54.7356° = acos(1/√3))', () {
      final half = measureAngle(_v(1, 0, 0), _v(0, 0, 0), _v(1, 1, 0));
      expect(half.angleDegrees, closeTo(45.0, 1e-9));
      expect(half.supplementDegrees, closeTo(135.0, 1e-9));
      expect(half.detailLabel, '补角 135.0°');

      final space = measureAngle(_v(1, 0, 0), _v(0, 0, 0), _v(1, 1, 1));
      final expected = math.acos(1 / math.sqrt(3)) * 180.0 / math.pi;
      expect(space.angleDegrees, closeTo(expected, 1e-9));
      expect(space.angleDegrees, closeTo(54.735610317245346, 1e-9));
      expect(space.supplementDegrees, closeTo(180.0 - expected, 1e-9));
      expect(space.label, '54.7°');
      expect(space.detailLabel, '补角 125.3°');
    });

    test('zero-length ray is degenerate with both angles 0', () {
      for (final r in <AngleMeasurement>[
        measureAngle(_v(0, 0, 0), _v(0, 0, 0), _v(1, 0, 0)),
        measureAngle(_v(1, 0, 0), _v(0, 0, 0), _v(0, 0, 0)),
        measureAngle(_v(1, 2, 3), _v(1, 2, 3), _v(1, 2, 3)),
      ]) {
        expect(r.isDegenerate, isTrue);
        expect(r.angleDegrees, 0.0);
        expect(r.supplementDegrees, 0.0);
        expect(r.label, '—');
        expect(r.detailLabel, '无法计算角度');
      }
    });

    test('ray-length threshold: 5e-10 m is degenerate, 2e-9 m is valid', () {
      final below = measureAngle(_v(5e-10, 0, 0), _v(0, 0, 0), _v(0, 1, 0));
      expect(below.isDegenerate, isTrue);
      expect(below.angleDegrees, 0.0);
      expect(below.supplementDegrees, 0.0);

      final above = measureAngle(_v(2e-9, 0, 0), _v(0, 0, 0), _v(0, 1, 0));
      expect(above.isDegenerate, isFalse);
      expect(above.angleDegrees, closeTo(90.0, 1e-9));
    });

    test('non-finite inputs are degenerate and safe', () {
      final nan = measureAngle(
        vm.Vector3(double.nan, 0, 0),
        _v(0, 0, 0),
        _v(0, 1, 0),
      );
      expect(nan.isDegenerate, isTrue);
      expect(nan.angleDegrees, 0.0);
      expect(nan.supplementDegrees, 0.0);
      expect(nan.label, '—');
      expect(nan.detailLabel, '无法计算角度');

      final inf = measureAngle(
        _v(1, 0, 0),
        _v(0, 0, 0),
        vm.Vector3(0, double.infinity, 0),
      );
      expect(inf.isDegenerate, isTrue);
      expect(inf.label, '—');
    });
  });

  group('measurePolygonArea', () {
    test(
      '4×3 horizontal rectangle: 12 m² 3D + horizontal, perimeter 14, planar',
      () {
        final r = measurePolygonArea(_rectXy());
        expect(r.isDegenerate, isFalse);
        expect(r.area3d, closeTo(12.0, 1e-12));
        expect(r.projectedArea, closeTo(12.0, 1e-12));
        expect(r.perimeter, closeTo(14.0, 1e-12));
        expect(r.edgeLengths, hasLength(4));
        for (var i = 0; i < 4; i++) {
          expect(r.edgeLengths[i], closeTo(i.isEven ? 4.0 : 3.0, 1e-12));
        }
        expect(r.rmsDeviation, closeTo(0.0, 1e-12));
        expect(r.maxDeviation, closeTo(0.0, 1e-12));
        expect(
          r.planarityThreshold,
          closeTo(math.max(0.05, 0.02 * math.sqrt(12.0)), 1e-12),
        );
        expect(r.planarityThreshold, closeTo(0.06928203230275509, 1e-9));
        expect(r.isPlanar, isTrue);
        expect(r.selfIntersecting, isFalse);
        expect(r.normal.length, closeTo(1.0, 1e-12));
        _expectVec(r.normal, _v(0, 0, 1));
        _expectVec(r.centroid, _v(2, 1.5, 0));
        expect(r.label, '12.000 m²');
        expect(r.detailLabel, '3D 12.000 m² · 水平 12.000 m² · 周长 14.000 m');
        expect(r.points, hasLength(4));
        _expectVec(r.points[2], _v(4, 3, 0));
      },
    );

    test(
      'translation and winding do not change area; normal is oriented up',
      () {
        final shift = _v(10, -20, 5);
        final moved = measurePolygonArea(
          _rectXy().map((p) => p + shift).toList(),
        );
        expect(moved.area3d, closeTo(12.0, 1e-12));
        expect(moved.projectedArea, closeTo(12.0, 1e-12));
        expect(moved.perimeter, closeTo(14.0, 1e-12));
        _expectVec(moved.centroid, _v(12, -18.5, 5));
        _expectVec(moved.normal, _v(0, 0, 1));
        expect(moved.isPlanar, isTrue);

        final reversed = measurePolygonArea(_rectXy().reversed.toList());
        expect(reversed.area3d, closeTo(12.0, 1e-12));
        expect(reversed.projectedArea, closeTo(12.0, 1e-12));
        expect(reversed.selfIntersecting, isFalse);
        expect(reversed.isPlanar, isTrue);
        // Sign convention: the fitted normal points into the up half-space for a
        // non-vertical plane, regardless of the picked winding.
        _expectVec(reversed.normal, _v(0, 0, 1));
        expect(
          reversed.detailLabel,
          '3D 12.000 m² · 水平 12.000 m² · 周长 14.000 m',
        );
      },
    );

    test(
      '45° tilted plane: 3D area invariant, horizontal projection = 12·cos45',
      () {
        final c45 = math.cos(math.pi / 4);
        final s45 = math.sin(math.pi / 4);
        final pts = <vm.Vector3>[
          _v(0, 0, 0),
          _v(4, 0, 0),
          _v(4, 3 * c45, 3 * s45),
          _v(0, 3 * c45, 3 * s45),
        ];
        final r = measurePolygonArea(pts);
        expect(r.area3d, closeTo(12.0, 1e-9));
        expect(r.projectedArea, closeTo(12 * c45, 1e-9));
        expect(r.projectedArea, closeTo(8.48528137423857, 1e-9));
        expect(r.perimeter, closeTo(14.0, 1e-9));
        expect(r.isPlanar, isTrue);
        expect(r.selfIntersecting, isFalse);
        _expectVec(r.normal, _v(0, -s45, c45), 1e-9);
        expect(r.detailLabel, '3D 12.000 m² · 水平 8.485 m² · 周长 14.000 m');
      },
    );

    test(
      'arbitrary tilted plane: 3D area 12 invariant, projection = 12·|n·up|',
      () {
        final n = _v(1, 2, 2).normalized();
        final r = measurePolygonArea(_tiltedRectangle(n));
        expect(r.area3d, closeTo(12.0, 1e-9));
        expect(r.projectedArea, closeTo(8.0, 1e-9)); // 12 · (n·Z) = 12 · 2/3
        expect(r.perimeter, closeTo(14.0, 1e-9));
        expect(r.isPlanar, isTrue);
        expect(r.selfIntersecting, isFalse);
        _expectVec(r.normal, n, 1e-9);
      },
    );

    test('up override changes the horizontal projection', () {
      final xy = _rectXy(); // XY plane, normal +Z
      final upX = measurePolygonArea(xy, up: _v(1, 0, 0));
      expect(upX.area3d, closeTo(12.0, 1e-12));
      // Horizontal plane is YZ: an XY rectangle is edge-on → zero projection.
      expect(upX.projectedArea, closeTo(0.0, 1e-12));
      _expectVec(upX.normal, _v(0, 0, 1));

      final upY = measurePolygonArea(xy, up: _v(0, 1, 0));
      expect(upY.projectedArea, closeTo(0.0, 1e-12));
      expect(upY.area3d, closeTo(12.0, 1e-12));

      final upDiagonal = measurePolygonArea(xy, up: _v(1, 1, 1));
      expect(upDiagonal.area3d, closeTo(12.0, 1e-12));
      expect(upDiagonal.projectedArea, closeTo(12.0 / math.sqrt(3), 1e-9));
      expect(upDiagonal.projectedArea, closeTo(6.928203230275509, 1e-9));
      expect(upDiagonal.label, '12.000 m²');

      // A rectangle in the YZ plane is edge-on for default +Z but fully
      // horizontal when up = +X.
      final yz = <vm.Vector3>[
        _v(0, 0, 0),
        _v(0, 4, 0),
        _v(0, 4, 3),
        _v(0, 0, 3),
      ];
      final yzDefault = measurePolygonArea(yz);
      expect(yzDefault.area3d, closeTo(12.0, 1e-12));
      expect(yzDefault.projectedArea, closeTo(0.0, 1e-12));
      expect(yzDefault.label, '12.000 m²');
      final yzUpX = measurePolygonArea(yz, up: _v(1, 0, 0));
      expect(yzUpX.area3d, closeTo(12.0, 1e-12));
      expect(yzUpX.projectedArea, closeTo(12.0, 1e-9));
      _expectVec(yzUpX.normal, _v(1, 0, 0));

      // Tilted rectangle: projection = 12·|n̂·up| for every up choice.
      final tilt = _tiltedRectangle(_v(1, 2, 2).normalized());
      expect(measurePolygonArea(tilt).projectedArea, closeTo(8.0, 1e-9));
      expect(
        measurePolygonArea(tilt, up: _v(1, 0, 0)).projectedArea,
        closeTo(4.0, 1e-9),
      );
      expect(
        measurePolygonArea(tilt, up: _v(0, 1, 0)).projectedArea,
        closeTo(8.0, 1e-9),
      );

      // Null / zero / non-finite up falls back to +Z.
      expect(
        measurePolygonArea(xy, up: vm.Vector3.zero()).projectedArea,
        closeTo(12.0, 1e-12),
      );
      expect(
        measurePolygonArea(xy, up: vm.Vector3(double.nan, 0, 0)).projectedArea,
        closeTo(12.0, 1e-12),
      );
    });

    test('non-planar quad is flagged and tagged 非平面', () {
      final pts = <vm.Vector3>[
        _v(0, 0, 0),
        _v(4, 0, 0),
        _v(4, 3, 0),
        _v(0, 3, 0.5),
      ];
      final r = measurePolygonArea(pts);
      expect(r.isDegenerate, isFalse);
      expect(r.isPlanar, isFalse);
      expect(r.selfIntersecting, isFalse);
      expect(
        r.planarityThreshold,
        closeTo(math.max(0.05, 0.02 * math.sqrt(r.area3d)), 1e-12),
      );
      expect(r.maxDeviation, greaterThan(r.planarityThreshold));
      expect(r.rmsDeviation, greaterThan(0.0));
      expect(r.rmsDeviation, lessThanOrEqualTo(r.maxDeviation + 1e-12));
      expect(r.area3d, closeTo(math.sqrt(145.5625), 1e-9));
      expect(r.area3d, greaterThan(12.0));
      expect(r.label, formatSquareMeters(r.area3d));
      expect(r.label, '12.065 m²');
      expect(r.detailLabel, startsWith('3D 12.065 m² · 水平 '));
      expect(r.detailLabel, endsWith(' · 非平面'));
      expect(r.detailLabel, isNot(contains('自交')));
      expect(r.normal.length, closeTo(1.0, 1e-12));
      expect(r.normal.z, greaterThan(0.0), reason: 'normal stays up-ish');
    });

    test('small non-planarity inside tolerance stays planar', () {
      final nearlyFlat = measurePolygonArea(<vm.Vector3>[
        _v(0, 0, 0),
        _v(4, 0, 0),
        _v(4, 3, 0),
        _v(0, 3, 0.02),
      ]);
      expect(nearlyFlat.isDegenerate, isFalse);
      expect(nearlyFlat.isPlanar, isTrue);
      expect(
        nearlyFlat.maxDeviation,
        lessThanOrEqualTo(nearlyFlat.planarityThreshold),
      );
      expect(nearlyFlat.detailLabel, isNot(contains('非平面')));
      expect(nearlyFlat.detailLabel, isNot(contains('自交')));
    });

    test('planarity threshold floor: max(0.05, 0.02·sqrt(area3d))', () {
      final small = measurePolygonArea(<vm.Vector3>[
        _v(0, 0, 0),
        _v(1, 0, 0),
        _v(0, 1, 0),
      ]);
      expect(small.area3d, closeTo(0.5, 1e-12));
      expect(small.planarityThreshold, closeTo(0.05, 1e-12));
      expect(small.isPlanar, isTrue);
      expect(small.label, '0.500 m²');

      final large = measurePolygonArea(_rectXy());
      expect(large.planarityThreshold, greaterThan(0.05));
      expect(large.planarityThreshold, closeTo(0.06928203230275509, 1e-9));
    });

    test('bow-tie is flagged as self-intersecting', () {
      final bowTie = <vm.Vector3>[
        _v(0, 0, 0),
        _v(4, 3, 0),
        _v(4, 0, 0),
        _v(0, 6, 0),
      ];
      final r = measurePolygonArea(bowTie);
      expect(r.isDegenerate, isFalse);
      expect(r.selfIntersecting, isTrue);
      expect(r.isPlanar, isTrue);
      expect(r.area3d, closeTo(6.0, 1e-12));
      expect(r.label, '6.000 m²');
      expect(r.detailLabel, endsWith(' · 自交'));
      expect(r.detailLabel, isNot(contains('非平面')));
    });

    test('concave simple polygon (L-shape) is not flagged', () {
      final lShape = <vm.Vector3>[
        _v(0, 0, 0),
        _v(3, 0, 0),
        _v(3, 1, 0),
        _v(1, 1, 0),
        _v(1, 3, 0),
        _v(0, 3, 0),
      ];
      final r = measurePolygonArea(lShape);
      expect(r.area3d, closeTo(5.0, 1e-12));
      expect(r.projectedArea, closeTo(5.0, 1e-12));
      expect(r.perimeter, closeTo(12.0, 1e-12));
      expect(r.isDegenerate, isFalse);
      expect(r.isPlanar, isTrue);
      expect(r.selfIntersecting, isFalse);
      expect(r.detailLabel, '3D 5.000 m² · 水平 5.000 m² · 周长 12.000 m');
      expect(r.label, '5.000 m²');
    });

    test(
      'collinear edge vertices and a repeated closing vertex are not self-intersections',
      () {
        final withExtra = <vm.Vector3>[
          _v(0, 0, 0),
          _v(2, 0, 0),
          _v(4, 0, 0),
          _v(4, 3, 0),
          _v(0, 3, 0),
        ];
        final r = measurePolygonArea(withExtra);
        expect(r.area3d, closeTo(12.0, 1e-12));
        expect(r.perimeter, closeTo(14.0, 1e-12));
        expect(r.edgeLengths, <double>[2, 2, 3, 4, 3]);
        expect(r.isPlanar, isTrue);
        expect(r.isDegenerate, isFalse);
        expect(r.selfIntersecting, isFalse);
        expect(r.detailLabel, '3D 12.000 m² · 水平 12.000 m² · 周长 14.000 m');

        // A closed ring (last point repeats the first) is tolerated: the shared
        // endpoint is treated as adjacent, so there is no false positive.
        final ring = <vm.Vector3>[
          _v(0, 0, 0),
          _v(4, 0, 0),
          _v(4, 3, 0),
          _v(0, 3, 0),
          _v(0, 0, 0),
        ];
        final rr = measurePolygonArea(ring);
        expect(rr.isDegenerate, isFalse);
        expect(rr.area3d, closeTo(12.0, 1e-12));
        expect(rr.perimeter, closeTo(14.0, 1e-12));
        expect(rr.edgeLengths, <double>[4, 3, 4, 3, 0]);
        expect(rr.selfIntersecting, isFalse);
        expect(rr.isPlanar, isTrue);
      },
    );

    test(
      'a vertex touching a non-adjacent edge counts as self-intersection',
      () {
        final tShape = <vm.Vector3>[
          _v(0, 0, 0),
          _v(4, 0, 0),
          _v(4, 4, 0),
          _v(2, 0, 0),
          _v(0, 4, 0),
        ];
        final r = measurePolygonArea(tShape);
        expect(r.isDegenerate, isFalse);
        expect(r.area3d, closeTo(8.0, 1e-12));
        expect(r.selfIntersecting, isTrue);
        expect(r.isPlanar, isTrue);
        expect(r.detailLabel, contains('自交'));
        expect(r.label, '8.000 m²');
      },
    );

    test('collinear points are degenerate but NaN-free', () {
      final r = measurePolygonArea(<vm.Vector3>[
        _v(0, 0, 0),
        _v(1, 0, 0),
        _v(2, 0, 0),
      ]);
      expect(r.isDegenerate, isTrue);
      expect(r.isPlanar, isFalse);
      expect(r.selfIntersecting, isFalse);
      expect(r.area3d, 0.0);
      expect(r.projectedArea, 0.0);
      expect(r.perimeter, closeTo(4.0, 1e-12));
      expect(r.edgeLengths, <double>[1, 1, 2]);
      _expectVec(r.centroid, _v(1, 0, 0));
      expect(r.normal.length, closeTo(1.0, 1e-12));
      expect(r.label, '— m²');
      expect(r.detailLabel, '无法计算面积');
      expect(r.points, hasLength(3));
      for (final value in <double>[
        r.area3d,
        r.projectedArea,
        r.perimeter,
        r.rmsDeviation,
        r.maxDeviation,
        r.planarityThreshold,
        r.normal.x,
        r.normal.y,
        r.normal.z,
      ]) {
        expect(value.isFinite, isTrue);
      }
    });

    test('repeated identical points are degenerate and safe', () {
      final r = measurePolygonArea(<vm.Vector3>[
        _v(2, 2, 2),
        _v(2, 2, 2),
        _v(2, 2, 2),
      ]);
      expect(r.isDegenerate, isTrue);
      expect(r.isPlanar, isFalse);
      expect(r.selfIntersecting, isFalse);
      expect(r.area3d, 0.0);
      expect(r.projectedArea, 0.0);
      expect(r.perimeter, 0.0);
      _expectVec(r.centroid, _v(2, 2, 2));
      expect(r.normal.length, closeTo(1.0, 1e-12));
      expect(r.label, '— m²');
      expect(r.detailLabel, '无法计算面积');
      for (final value in <double>[
        r.area3d,
        r.projectedArea,
        r.perimeter,
        r.rmsDeviation,
        r.maxDeviation,
        r.planarityThreshold,
      ]) {
        expect(value.isFinite, isTrue);
      }
    });

    test('duplicate consecutive points keep a valid polygon valid', () {
      final pts = <vm.Vector3>[
        _v(0, 0, 0),
        _v(4, 0, 0),
        _v(4, 0, 0),
        _v(4, 3, 0),
        _v(0, 3, 0),
      ];
      final r = measurePolygonArea(pts);
      expect(r.isDegenerate, isFalse);
      expect(r.area3d, closeTo(12.0, 1e-12));
      expect(r.projectedArea, closeTo(12.0, 1e-12));
      expect(r.perimeter, closeTo(14.0, 1e-12));
      expect(r.edgeLengths, <double>[4, 0, 3, 4, 3]);
      expect(r.isPlanar, isTrue);
      expect(r.selfIntersecting, isFalse);
      expect(r.label, '12.000 m²');
      expect(r.detailLabel, '3D 12.000 m² · 水平 12.000 m² · 周长 14.000 m');
    });

    test('invalid input returns safe zeroed values', () {
      final empty = measurePolygonArea(const <vm.Vector3>[]);
      expect(empty.isDegenerate, isTrue);
      expect(empty.points, isEmpty);
      expect(empty.area3d, 0.0);
      expect(empty.projectedArea, 0.0);
      expect(empty.perimeter, 0.0);
      expect(empty.rmsDeviation, 0.0);
      expect(empty.maxDeviation, 0.0);
      expect(empty.edgeLengths, isEmpty);
      expect(empty.isPlanar, isFalse);
      expect(empty.selfIntersecting, isFalse);
      expect(empty.planarityThreshold, 0.05);
      expect(empty.label, '— m²');
      expect(empty.detailLabel, '无法计算面积');
      _expectVec(empty.centroid, vm.Vector3.zero());
      _expectVec(empty.normal, _v(0, 0, 1));
      expect(empty.normal.length, closeTo(1.0, 1e-12));

      final two = measurePolygonArea(<vm.Vector3>[_v(0, 0, 0), _v(4, 0, 0)]);
      expect(two.isDegenerate, isTrue);
      expect(two.points, hasLength(2));
      expect(two.area3d, 0.0);
      expect(two.projectedArea, 0.0);
      expect(two.perimeter, 0.0);
      expect(two.edgeLengths, isEmpty);
      expect(two.label, '— m²');
      expect(two.detailLabel, '无法计算面积');

      final nan = measurePolygonArea(<vm.Vector3>[
        _v(0, 0, 0),
        _v(4, 0, 0),
        vm.Vector3(double.nan, 0, 0),
      ]);
      expect(nan.isDegenerate, isTrue);
      expect(nan.area3d, 0.0);
      expect(nan.projectedArea, 0.0);
      expect(nan.perimeter, 0.0);
      expect(nan.edgeLengths, isEmpty);
      expect(nan.label, '— m²');
      expect(nan.detailLabel, '无法计算面积');
      expect(nan.normal.length, closeTo(1.0, 1e-12));
      _expectVec(nan.centroid, vm.Vector3.zero());

      final inf = measurePolygonArea(<vm.Vector3>[
        _v(0, 0, 0),
        _v(4, 0, 0),
        vm.Vector3(0, double.infinity, 0),
      ]);
      expect(inf.isDegenerate, isTrue);
      expect(inf.area3d, 0.0);
      expect(inf.label, '— m²');
    });

    test('result snapshots inputs and exposes unmodifiable lists', () {
      final input = _rectXy();
      final r = measurePolygonArea(input);
      input[0].x = 100.0;
      expect(r.points[0].x, 0.0);
      expect(r.area3d, closeTo(12.0, 1e-12));
      expect(() => r.points.add(_v(0, 0, 0)), throwsUnsupportedError);
      expect(() => r.edgeLengths.add(1.0), throwsUnsupportedError);
    });
  });

  group('measureObbVolume', () {
    test('axis-aligned 2×1×0.5 box at the origin: corners, frame, AABB', () {
      final r = measureObbVolume(_rotatedBoxCorners())!;
      expect(r.pointCount, 8);
      expect(r.hullVertexCount, 4);
      expect(r.lengthMeters, closeTo(2.0, 1e-9));
      expect(r.widthMeters, closeTo(1.0, 1e-9));
      expect(r.heightMeters, closeTo(0.5, 1e-9));
      expect(r.yawDegrees, closeTo(0.0, 1e-9));
      expect(r.obbVolume, closeTo(1.0, 1e-9));
      expect(r.baseArea, closeTo(2.0, 1e-9));
      expect(r.aabbVolume, closeTo(1.0, 1e-9));
      expect(r.minHeight, closeTo(-0.25, 1e-12));
      expect(r.maxHeight, closeTo(0.25, 1e-12));
      expect(r.robustMinHeight, closeTo(-0.25, 1e-12));
      expect(r.robustMaxHeight, closeTo(0.25, 1e-12));
      _expectVec(r.center, vm.Vector3.zero());
      expect(r.label, '1.000 m³');
      expect(
        r.detailLabel,
        '长 2.000 × 宽 1.000 × 高 0.500 m · 底面积 2.000 m² · 方向 0.0° · AABB 1.000 m³',
      );

      // Corner order: 0..3 = bottom (-u,-v), (+u,-v), (+u,+v), (-u,+v);
      // 4..7 = the same four at the top.
      expect(r.corners, hasLength(8));
      final expected = <vm.Vector3>[
        _v(-1, -0.5, -0.25),
        _v(1, -0.5, -0.25),
        _v(1, 0.5, -0.25),
        _v(-1, 0.5, -0.25),
        _v(-1, -0.5, 0.25),
        _v(1, -0.5, 0.25),
        _v(1, 0.5, 0.25),
        _v(-1, 0.5, 0.25),
      ];
      for (var i = 0; i < 8; i++) {
        _expectVec(r.corners[i], expected[i], 1e-9);
      }
      // Edge lengths per the overlay edge list.
      double edge(int a, int b) => (r.corners[b] - r.corners[a]).length;
      expect(edge(0, 1), closeTo(2.0, 1e-9));
      expect(edge(1, 2), closeTo(1.0, 1e-9));
      expect(edge(2, 3), closeTo(2.0, 1e-9));
      expect(edge(3, 0), closeTo(1.0, 1e-9));
      expect(edge(4, 5), closeTo(2.0, 1e-9));
      expect(edge(5, 6), closeTo(1.0, 1e-9));
      expect(edge(6, 7), closeTo(2.0, 1e-9));
      expect(edge(7, 4), closeTo(1.0, 1e-9));
      for (var i = 0; i < 4; i++) {
        expect(edge(i, i + 4), closeTo(0.5, 1e-9));
      }
    });

    test(
      '2×1×0.5 box rotated 30° and translated: L/W/H, yaw, volume, corners',
      () {
        const yaw = 30.0;
        final center = _v(1.5, -2.0, 0.7);
        final r = measureObbVolume(
          _rotatedBoxCorners(yawDeg: yaw, center: center),
        )!;
        expect(r.pointCount, 8);
        expect(r.hullVertexCount, 4);
        expect(r.lengthMeters, closeTo(2.0, 1e-9));
        expect(r.widthMeters, closeTo(1.0, 1e-9));
        expect(r.heightMeters, closeTo(0.5, 1e-9));
        expect(r.yawDegrees, closeTo(30.0, 1e-9));
        expect(r.obbVolume, closeTo(1.0, 1e-9));
        expect(r.baseArea, closeTo(2.0, 1e-9));
        // AABB = (2cos30 + 1sin30)(2sin30 + 1cos30)·0.5 = (2 + 5√3/4)·0.5.
        final aabb = (2 + 5 * math.sqrt(3) / 4) * 0.5;
        expect(r.aabbVolume, closeTo(aabb, 1e-9));
        expect(r.aabbVolume, closeTo(2.082531754730548, 1e-9));
        expect(r.aabbVolume, greaterThan(r.obbVolume));
        expect(r.minHeight, closeTo(0.45, 1e-9));
        expect(r.maxHeight, closeTo(0.95, 1e-9));
        expect(r.robustMinHeight, closeTo(0.45, 1e-9));
        expect(r.robustMaxHeight, closeTo(0.95, 1e-9));
        _expectVec(r.center, center, 1e-9);
        expect(r.label, '1.000 m³');
        expect(
          r.detailLabel,
          '长 2.000 × 宽 1.000 × 高 0.500 m · 底面积 2.000 m² · 方向 30.0° · AABB 2.083 m³',
        );

        // Corners in the overlay order relative to u (long) and v (short, +90°).
        final rad = yaw * math.pi / 180.0;
        final u = _v(math.cos(rad), math.sin(rad), 0);
        final v = _v(-math.sin(rad), math.cos(rad), 0);
        final up = _v(0, 0, 1);
        vm.Vector3 corner(double su, double sv, double sh) =>
            center + u * (su * 1.0) + v * (sv * 0.5) + up * (sh * 0.25);
        final expected = <vm.Vector3>[
          corner(-1, -1, -1),
          corner(1, -1, -1),
          corner(1, 1, -1),
          corner(-1, 1, -1),
          corner(-1, -1, 1),
          corner(1, -1, 1),
          corner(1, 1, 1),
          corner(-1, 1, 1),
        ];
        expect(r.corners, hasLength(8));
        for (var i = 0; i < 8; i++) {
          _expectVec(r.corners[i], expected[i], 1e-9);
        }
        for (var i = 0; i < 4; i++) {
          expect(r.corners[i].z, closeTo(0.45, 1e-9));
          expect(r.corners[i + 4].z, closeTo(0.95, 1e-9));
        }
        // The long bottom edge 0→1 is parallel to u and 2 m long.
        final longEdge = r.corners[1] - r.corners[0];
        expect(longEdge.length, closeTo(2.0, 1e-9));
        expect(longEdge.normalized().x, closeTo(math.cos(rad), 1e-9));
        expect(longEdge.normalized().y, closeTo(math.sin(rad), 1e-9));
        // The short bottom edge 1→2 is parallel to v and 1 m long.
        final shortEdge = r.corners[2] - r.corners[1];
        expect(shortEdge.length, closeTo(1.0, 1e-9));
        expect(shortEdge.normalized().x, closeTo(-math.sin(rad), 1e-9));
        expect(shortEdge.normalized().y, closeTo(math.cos(rad), 1e-9));
        // Vertical edges 0→4, 1→5, 2→6, 3→7 point along +up and are 0.5 m long.
        for (var i = 0; i < 4; i++) {
          final vertical = r.corners[i + 4] - r.corners[i];
          expect(vertical.length, closeTo(0.5, 1e-9));
          _expectVec(vertical.normalized(), up, 1e-9);
        }
        // The centre is the mean of the 8 corners.
        final mean = vm.Vector3.zero();
        for (final c in r.corners) {
          mean.add(c);
        }
        mean.scale(1.0 / 8.0);
        _expectVec(mean, r.center, 1e-9);
      },
    );

    test(
      'translation leaves L/W/H/yaw/volume unchanged and shifts the centre',
      () {
        final base = measureObbVolume(_rotatedBoxCorners(yawDeg: 30))!;
        final shift = _v(-3.2, 5.1, 0.9);
        final moved = measureObbVolume(
          _rotatedBoxCorners(yawDeg: 30, center: shift),
        )!;
        expect(moved.lengthMeters, closeTo(base.lengthMeters, 1e-9));
        expect(moved.widthMeters, closeTo(base.widthMeters, 1e-9));
        expect(moved.heightMeters, closeTo(base.heightMeters, 1e-9));
        expect(moved.yawDegrees, closeTo(base.yawDegrees, 1e-9));
        expect(moved.obbVolume, closeTo(base.obbVolume, 1e-9));
        expect(
          moved.robustMinHeight - base.robustMinHeight,
          closeTo(shift.z, 1e-9),
        );
        expect(
          moved.robustMaxHeight - base.robustMaxHeight,
          closeTo(shift.z, 1e-9),
        );
        _expectVec(moved.center - base.center, shift, 1e-9);
        _expectVec(base.center, vm.Vector3.zero(), 1e-9);
      },
    );

    test('yaw is reported in [0, 180): a box rotated -30° reports 150°', () {
      final r = measureObbVolume(_rotatedBoxCorners(yawDeg: -30))!;
      expect(r.yawDegrees, closeTo(150.0, 1e-9));
      expect(r.yawDegrees, greaterThanOrEqualTo(0.0));
      expect(r.yawDegrees, lessThan(180.0));
      expect(r.lengthMeters, closeTo(2.0, 1e-9));
      expect(r.widthMeters, closeTo(1.0, 1e-9));
      expect(r.obbVolume, closeTo(1.0, 1e-9));
      // 120° is inside the canonical range and reported as-is.
      final r120 = measureObbVolume(_rotatedBoxCorners(yawDeg: 120))!;
      expect(r120.yawDegrees, closeTo(120.0, 1e-9));
      expect(r120.lengthMeters, closeTo(2.0, 1e-9));
    });

    test('dense 30° box: 846 samples, 4 hull vertices, robust heights', () {
      final center = _v(0.4, -0.3, 0.2);
      final r = measureObbVolume(
        _boxSurfaceSamples(center: center, yawDeg: 30),
      )!;
      expect(r.pointCount, 846);
      expect(r.hullVertexCount, 4);
      expect(r.lengthMeters, closeTo(2.0, 1e-9));
      expect(r.widthMeters, closeTo(1.0, 1e-9));
      expect(r.heightMeters, closeTo(0.5, 1e-9));
      expect(r.yawDegrees, closeTo(30.0, 1e-9));
      expect(r.obbVolume, closeTo(1.0, 1e-9));
      expect(r.robustMinHeight, closeTo(-0.05, 1e-9));
      expect(r.robustMaxHeight, closeTo(0.45, 1e-9));
      expect(r.minHeight, closeTo(-0.05, 1e-9));
      expect(r.maxHeight, closeTo(0.45, 1e-9));
      final aabbFootprint = 2 + 5 * math.sqrt(3) / 4;
      expect(r.aabbVolume, closeTo(aabbFootprint * 0.5, 1e-9));
      _expectVec(r.center, center, 1e-9);
      expect(r.label, '1.000 m³');
    });

    test(
      'a far vertical outlier is ignored by the OBB but inflates raw range + AABB',
      () {
        final center = _v(0.4, -0.3, 0.2);
        final dense = _boxSurfaceSamples(center: center, yawDeg: 30);
        final clean = measureObbVolume(dense)!;
        expect(clean.pointCount, 846);
        expect(clean.hullVertexCount, 4);
        expect(clean.robustMinHeight, closeTo(-0.05, 1e-9));
        expect(clean.robustMaxHeight, closeTo(0.45, 1e-9));
        expect(clean.obbVolume, closeTo(1.0, 1e-9));

        final outlier = center + _v(0, 0, 10.0); // 10.2 m above the base
        final r = measureObbVolume(<vm.Vector3>[...dense, outlier])!;
        expect(r.pointCount, 847);
        expect(
          r.hullVertexCount,
          4,
          reason: 'the outlier sits above the box centre horizontally',
        );
        expect(r.lengthMeters, closeTo(clean.lengthMeters, 1e-9));
        expect(r.widthMeters, closeTo(clean.widthMeters, 1e-9));
        expect(r.heightMeters, closeTo(0.5, 1e-9));
        expect(r.robustMinHeight, closeTo(clean.robustMinHeight, 1e-9));
        expect(r.robustMaxHeight, closeTo(clean.robustMaxHeight, 1e-9));
        expect(r.obbVolume, closeTo(1.0, 1e-9));
        expect(r.obbVolume, closeTo(clean.obbVolume, 1e-9));
        expect(r.yawDegrees, closeTo(30.0, 1e-9));
        expect(r.minHeight, closeTo(-0.05, 1e-9));
        expect(r.maxHeight, closeTo(10.2, 1e-9));
        final aabbFootprint = 2 + 5 * math.sqrt(3) / 4;
        final aabbWithOutlier = aabbFootprint * 10.25;
        expect(r.aabbVolume, closeTo(aabbWithOutlier, 1e-6));
        expect(r.aabbVolume, greaterThan(40.0));
        expect(r.aabbVolume, greaterThan(clean.aabbVolume * 15));
        expect(r.label, '1.000 m³');
      },
    );

    test('a horizontal outlier expands the hull and the box (expected)', () {
      final dense = _boxSurfaceSamples(yawDeg: 0);
      final outlier = _v(5, 0, 0);
      final r = measureObbVolume(<vm.Vector3>[...dense, outlier])!;
      expect(r.pointCount, 847);
      expect(r.hullVertexCount, 5);
      expect(r.yawDegrees, closeTo(0.0, 1e-9));
      expect(
        r.lengthMeters,
        closeTo(6.0, 1e-9),
        reason: 'from x = -1 to x = 5',
      );
      expect(r.widthMeters, closeTo(1.0, 1e-9));
      expect(r.heightMeters, closeTo(0.5, 1e-9));
      expect(r.obbVolume, closeTo(3.0, 1e-9));
      expect(r.aabbVolume, closeTo(3.0, 1e-9));
      _expectVec(r.center, _v(2, 0, 0), 1e-9);

      expect(r.label, '3.000 m³');
    });

    test(
      'flat point sets return a zero-volume box; degenerate input returns null',
      () {
        final flat = measureObbVolume(<vm.Vector3>[
          _v(0, 0, 1),
          _v(2, 0, 1),
          _v(0, 1, 1),
        ]);
        expect(flat, isNotNull);
        expect(flat!.heightMeters, 0.0);
        expect(flat.obbVolume, 0.0);
        expect(flat.aabbVolume, 0.0);
        expect(flat.lengthMeters, closeTo(2.0, 1e-9));
        expect(flat.widthMeters, closeTo(1.0, 1e-9));
        expect(flat.minHeight, closeTo(1.0, 1e-12));
        expect(flat.maxHeight, closeTo(1.0, 1e-12));
        expect(flat.robustMinHeight, closeTo(1.0, 1e-12));
        expect(flat.robustMaxHeight, closeTo(1.0, 1e-12));
        expect(flat.hullVertexCount, 3);
        expect(flat.pointCount, 3);
        expect(flat.label, '0.000 m³');

        expect(measureObbVolume(const <vm.Vector3>[]), isNull);
        expect(
          measureObbVolume(<vm.Vector3>[_v(0, 0, 0), _v(1, 0, 0)]),
          isNull,
        );
        expect(
          measureObbVolume(<vm.Vector3>[_v(0, 0, 0), _v(1, 0, 0), _v(2, 0, 0)]),
          isNull,
          reason: 'horizontally collinear → hull has only 2 vertices',
        );
        expect(
          measureObbVolume(<vm.Vector3>[_v(1, 1, 1), _v(1, 1, 1), _v(1, 1, 1)]),
          isNull,
        );
        expect(
          measureObbVolume(<vm.Vector3>[
            _v(0, 0, 0),
            _v(1, 0, 0),
            vm.Vector3(double.nan, 0, 0),
          ]),
          isNull,
        );
        expect(
          measureObbVolume(_rotatedBoxCorners(), lowQuantile: double.nan),
          isNull,
        );
        expect(
          measureObbVolume(_rotatedBoxCorners(), highQuantile: double.infinity),
          isNull,
        );
      },
    );

    test('quantiles: custom levels, clamping and swapped bounds', () {
      final box = _rotatedBoxCorners(); // heights -0.25 ×4, 0.25 ×4
      final q = measureObbVolume(box, lowQuantile: 0.25, highQuantile: 0.75)!;
      expect(q.robustMinHeight, closeTo(-0.25, 1e-12));
      expect(q.robustMaxHeight, closeTo(0.25, 1e-12));
      expect(q.heightMeters, closeTo(0.5, 1e-12));

      // low > high is swapped, not an error.
      final swapped = measureObbVolume(
        box,
        lowQuantile: 0.9,
        highQuantile: 0.1,
      )!;
      expect(swapped.heightMeters, closeTo(0.5, 1e-12));
      expect(swapped.robustMinHeight, closeTo(-0.25, 1e-12));
      expect(swapped.robustMaxHeight, closeTo(0.25, 1e-12));

      // 0.5/0.5 gives a zero-height box even though raw heights span 0.5 m.
      final median = measureObbVolume(
        box,
        lowQuantile: 0.5,
        highQuantile: 0.5,
      )!;
      expect(median.heightMeters, 0.0);
      expect(median.obbVolume, 0.0);
      expect(median.minHeight, closeTo(-0.25, 1e-12));
      expect(median.maxHeight, closeTo(0.25, 1e-12));

      // Quantiles are clamped to [0, 1].
      final clamped = measureObbVolume(
        box,
        lowQuantile: -1.0,
        highQuantile: 2.0,
      )!;
      expect(clamped.robustMinHeight, closeTo(-0.25, 1e-12));
      expect(clamped.robustMaxHeight, closeTo(0.25, 1e-12));
    });

    test('up = +Y: height runs along world Y, width along world Z', () {
      final pts = _boxSurfaceSamples(swapWidthAndHeightAxes: true, yawDeg: 0);
      final r = measureObbVolume(pts, up: _v(0, 1, 0))!;
      expect(r.lengthMeters, closeTo(2.0, 1e-9));
      expect(r.widthMeters, closeTo(1.0, 1e-9));
      expect(r.heightMeters, closeTo(0.5, 1e-9));
      expect(r.yawDegrees, closeTo(0.0, 1e-9));
      expect(r.obbVolume, closeTo(1.0, 1e-9));
      expect(r.baseArea, closeTo(2.0, 1e-9));
      expect(r.aabbVolume, closeTo(1.0, 1e-9));
      expect(r.robustMinHeight, closeTo(-0.25, 1e-9));
      expect(r.robustMaxHeight, closeTo(0.25, 1e-9));
      _expectVec(r.center, vm.Vector3.zero(), 1e-9);
      expect(r.label, '1.000 m³');
    });

    test('up ≈ +X falls back to e1 = +Y, e2 = +Z', () {
      // Local box extents: X = height 0.5, Y = length 2, Z = width 1.
      final pts = _boxSurfaceSamples(
        yawDeg: 0,
      ).map((p) => _v(p.z, p.x, p.y)).toList();
      final r = measureObbVolume(pts, up: _v(1, 0, 0))!;
      expect(r.lengthMeters, closeTo(2.0, 1e-9));
      expect(r.widthMeters, closeTo(1.0, 1e-9));
      expect(r.heightMeters, closeTo(0.5, 1e-9));
      expect(r.yawDegrees, closeTo(0.0, 1e-9));
      expect(r.obbVolume, closeTo(1.0, 1e-9));
      expect(r.baseArea, closeTo(2.0, 1e-9));
      expect(r.aabbVolume, closeTo(1.0, 1e-9));
      expect(r.robustMinHeight, closeTo(-0.25, 1e-9));
      expect(r.robustMaxHeight, closeTo(0.25, 1e-9));
      _expectVec(r.center, vm.Vector3.zero(), 1e-9);
      expect(r.label, '1.000 m³');
    });

    test('zero / non-finite up falls back to +Z', () {
      final pts = _rotatedBoxCorners(yawDeg: 30, center: _v(0, 0, 0.7));
      final reference = measureObbVolume(pts)!;
      for (final up in <vm.Vector3?>[
        null,
        vm.Vector3.zero(),
        vm.Vector3(double.nan, 0, 0),
        vm.Vector3(0, 0, double.infinity),
      ]) {
        final r = measureObbVolume(pts, up: up)!;
        expect(r.lengthMeters, closeTo(reference.lengthMeters, 1e-9));
        expect(r.widthMeters, closeTo(reference.widthMeters, 1e-9));
        expect(r.heightMeters, closeTo(reference.heightMeters, 1e-9));
        expect(r.yawDegrees, closeTo(reference.yawDegrees, 1e-9));
        expect(r.obbVolume, closeTo(reference.obbVolume, 1e-9));
        _expectVec(r.center, reference.center, 1e-9);
      }
    });
  });

  group('autoHorizontalBase', () {
    test('5th percentile with linear interpolation', () {
      final pts = <vm.Vector3>[
        for (var i = 0; i < 10; i++) _v(0, 0, i.toDouble()),
      ];
      expect(autoHorizontalBase(pts), closeTo(0.45, 1e-12)); // 0.05·9 = 0.45
      expect(autoHorizontalBase(pts, percentile: 0.0), closeTo(0.0, 1e-12));
      expect(autoHorizontalBase(pts, percentile: 1.0), closeTo(9.0, 1e-12));
      expect(autoHorizontalBase(pts, percentile: 0.5), closeTo(4.5, 1e-12));
      expect(autoHorizontalBase(pts, percentile: 0.25), closeTo(2.25, 1e-12));
      // Out-of-range percentiles are clamped; NaN falls back to 0.05.
      expect(autoHorizontalBase(pts, percentile: 2.0), closeTo(9.0, 1e-12));
      expect(autoHorizontalBase(pts, percentile: -1.0), closeTo(0.0, 1e-12));
      expect(
        autoHorizontalBase(pts, percentile: double.nan),
        closeTo(0.45, 1e-12),
      );
    });

    test(
      'follows up, falls back to +Z for bad up, ignores non-finite points',
      () {
        final pts = <vm.Vector3>[
          for (var i = 0; i < 11; i++) _v(i * 0.5, i.toDouble(), 100.0),
        ];
        // heights along +Y are 0..10 → 5th percentile at pos 0.5 → 0.5.
        expect(autoHorizontalBase(pts, up: _v(0, 1, 0)), closeTo(0.5, 1e-12));
        expect(autoHorizontalBase(pts), closeTo(100.0, 1e-12));
        // Null / zero / NaN up falls back to +Z.
        expect(
          autoHorizontalBase(pts, up: vm.Vector3.zero()),
          closeTo(100.0, 1e-12),
        );
        expect(
          autoHorizontalBase(pts, up: vm.Vector3(double.nan, 0, 0)),
          closeTo(100.0, 1e-12),
        );
        // Non-finite points are ignored.
        final withJunk = <vm.Vector3>[
          ...pts,
          vm.Vector3(double.nan, 0, 0),
          vm.Vector3(0, double.infinity, 0),
        ];
        expect(
          autoHorizontalBase(withJunk, up: _v(0, 1, 0)),
          closeTo(0.5, 1e-12),
        );
        // A non-normalized up is normalized before projecting.
        expect(autoHorizontalBase(pts, up: _v(0, 5, 0)), closeTo(0.5, 1e-12));
      },
    );

    test('single point, negative heights, empty and all-NaN input', () {
      expect(autoHorizontalBase(<vm.Vector3>[_v(1, 2, 3)]), 3.0);
      expect(
        autoHorizontalBase(<vm.Vector3>[_v(1, 2, -3)]),
        closeTo(-3.0, 1e-12),
      );
      final negative = <vm.Vector3>[
        for (var i = 0; i < 21; i++) _v(0, 0, -2.0 + i * 0.5), // -2 .. 8
      ];
      // 5th percentile: pos = 1.0 → -2 + 0.5 = -1.5.
      expect(autoHorizontalBase(negative), closeTo(-1.5, 1e-12));
      expect(autoHorizontalBase(const <vm.Vector3>[]), isNull);
      expect(
        autoHorizontalBase(<vm.Vector3>[
          vm.Vector3(double.nan, 0, 0),
          vm.Vector3(0, double.nan, 0),
          vm.Vector3(0, 0, double.negativeInfinity),
        ]),
        isNull,
      );
    });
  });

  group('measureHeightfieldVolume', () {
    test('exact 4×3×0.5 slab on 0.1 m cell centres: 6 m³, coverage 100%', () {
      final pts = _cellCenterPoints(heights: const <double>[0.5]); // 1200 pts
      final r = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      expect(r.pointCount, 1200);
      expect(r.validCellCount, 1200);
      expect(r.footprintCellCount, 1200);
      expect(r.volumeAbove, closeTo(6.0, 1e-9));
      expect(r.volumeBelow, 0.0);
      expect(r.netVolume, closeTo(6.0, 1e-9));
      expect(r.projectedArea, closeTo(12.0, 1e-9));
      expect(r.footprintArea, closeTo(12.0, 1e-9));
      expect(r.coverage, closeTo(1.0, 1e-12));
      expect(r.maxHeight, closeTo(0.5, 1e-12));
      expect(r.meanHeight, closeTo(0.5, 1e-12));
      expect(r.gridMeters, 0.1);
      expect(r.topPercentile, 0.9);
      expect(r.baseMode, 'manual');
      expect(r.autoBaseHeight, isNull);
      expect(r.baseHeight, 0.0);
      expect(r.lowCoverage, isFalse);
      expect(r.warnings, isEmpty);
      expect(r.label, '6.000 m³');
      expect(
        r.detailLabel,
        '高度场 · 上方 6.000 m³ · 下方 0.000 m³ · 覆盖 100% · 投影 12.00 m² · '
        '基准 手动 0.000 m · 网格 10 cm · 顶部 90%',
      );
      // Footprint hull: the rectangle through the outer cell centres, lifted
      // onto the base plane (z = 0), open and ordered.
      expect(r.footprintHull, hasLength(4));
      expect(
        _keys(r.footprintHull),
        unorderedEquals(<String>[
          '0.050000,0.050000,0.000000',
          '3.950000,0.050000,0.000000',
          '3.950000,2.950000,0.000000',
          '0.050000,2.950000,0.000000',
        ]),
      );
      expect(_key(r.footprintHull.first), isNot(_key(r.footprintHull.last)));
      for (final p in r.footprintHull) {
        expect(
          p.z,
          closeTo(0.0, 1e-12),
          reason: 'footprint hull lies on the base plane',
        );
      }
    });

    test(
      '4×3 m top slab sampled at 0.05 m on the default 0.08 m grid ≈ 6 m³',
      () {
        final pts = _slabTopSamples(); // 80 × 60 = 4800 points at z = 0.5
        expect(pts, hasLength(4800));
        final r = measureHeightfieldVolume(pts, horizontalBase: 0.0)!;

        // 80×60 samples at 0.05 m cover cell columns 0..49 (50) and rows 0..37
        // (38) on the 0.08 m grid → 1900 valid cells → 1900·0.0064·0.5 = 6.08 m³.
        expect(r.pointCount, 4800);
        expect(r.validCellCount, 1900);
        expect(r.footprintCellCount, 1850); // 50 × 37 centres inside the hull
        expect(r.volumeAbove, closeTo(1900 * 0.0064 * 0.5, 1e-9));
        expect(r.volumeAbove, closeTo(6.08, 1e-9));
        expect(r.volumeAbove, closeTo(6.0, 0.30)); // +1.33 %, inside 5 %
        expect(r.volumeBelow, 0.0);
        expect(r.netVolume, closeTo(6.08, 1e-9));
        expect(r.projectedArea, closeTo(1900 * 0.0064, 1e-9));
        expect(r.projectedArea, closeTo(12.0, 0.3));
        expect(r.footprintArea, closeTo(1850 * 0.0064, 1e-9));
        expect(r.coverage, closeTo(1.0, 1e-12)); // raw 1900/1850 > 1 → clamped
        expect(r.lowCoverage, isFalse);
        expect(r.warnings, isEmpty);
        expect(r.maxHeight, closeTo(0.5, 1e-12));
        expect(r.meanHeight, closeTo(0.5, 1e-12));
        expect(r.gridMeters, 0.08);
        expect(r.baseMode, 'manual');
        expect(r.label, '6.080 m³');
        expect(r.detailLabel, contains('覆盖'));
        expect(r.detailLabel, contains('覆盖 100%'));
        expect(r.detailLabel, contains('基准 手动 0.000 m'));
        expect(r.detailLabel, contains('网格 8 cm'));
        expect(r.detailLabel, contains('顶部 90%'));
        expect(r.detailLabel, contains('投影 12.16 m²'));

        // Footprint hull is the outer sample rectangle lifted onto z = 0.
        expect(r.footprintHull, hasLength(4));
        const expectedCorners = <List<double>>[
          <double>[0.025, 0.025],
          <double>[3.975, 0.025],
          <double>[3.975, 2.975],
          <double>[0.025, 2.975],
        ];
        for (final e in expectedCorners) {
          expect(
            r.footprintHull.any(
              (p) =>
                  (p.x - e[0]).abs() < 1e-9 &&
                  (p.y - e[1]).abs() < 1e-9 &&
                  p.z.abs() < 1e-9,
            ),
            isTrue,
            reason: 'footprint hull should contain (${e[0]}, ${e[1]}, 0)',
          );
        }
      },
    );

    test('grid stability: 5 / 8 / 10 cm grids stay within 2 % of 6 m³', () {
      // The same 4×3 m top surface sampled at 0.05 m, measured on 5, 8 and
      // 10 cm grids (manual base 0). The boundary cells overhang the sampled
      // rectangle slightly, so the staircase volume is 6.00 / 6.08 / 6.00 m³.
      final pts = _slabTopSamples();
      final cases = <double, ({int valid, int footprint, double volume})>{
        0.05: (valid: 4800, footprint: 4800, volume: 6.0),
        0.08: (valid: 1900, footprint: 1850, volume: 6.08),
        0.10: (valid: 1200, footprint: 1200, volume: 6.0),
      };
      final volumes = <double>[];
      for (final entry in cases.entries) {
        final grid = entry.key;
        final expected = entry.value;
        final r = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: grid,
        )!;
        expect(r.gridMeters, grid);
        expect(r.pointCount, 4800);
        expect(
          r.validCellCount,
          expected.valid,
          reason: 'valid cells @ $grid m',
        );
        expect(
          r.footprintCellCount,
          expected.footprint,
          reason: 'footprint cells @ $grid m',
        );
        expect(
          r.volumeAbove,
          closeTo(expected.volume, 1e-9),
          reason: 'staircase volume @ $grid m',
        );
        expect(
          r.volumeAbove,
          closeTo(6.0, 0.12),
          reason: '< 2 % error @ $grid m',
        );
        expect(r.coverage, closeTo(1.0, 1e-12), reason: 'coverage @ $grid m');
        expect(r.lowCoverage, isFalse);
        expect(r.warnings, isEmpty);
        expect(r.maxHeight, closeTo(0.5, 1e-12));
        expect(r.meanHeight, closeTo(0.5, 1e-12));
        expect(r.footprintHull, hasLength(4));
        for (final p in r.footprintHull) {
          expect(p.z, closeTo(0.0, 1e-12));
        }
        expect(r.detailLabel, contains('顶部 90%'));
        expect(r.detailLabel, contains('基准 手动 0.000 m'));
        expect(
          r.footprintCellCount * grid * grid,
          closeTo(r.footprintArea, 1e-12),
        );
        expect(r.validCellCount * grid * grid, closeTo(r.projectedArea, 1e-12));
        volumes.add(r.volumeAbove);
      }
      // Spread between the three grids is at most 0.08 m³ (≈ 1.3 %).
      final minVolume = volumes.reduce(math.min);
      final maxVolume = volumes.reduce(math.max);
      expect(maxVolume - minVolume, lessThan(0.1));
      expect(minVolume, closeTo(6.0, 0.12));
      // The detail labels spell the grid out in centimetres.
      expect(
        measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.05,
        )!.detailLabel,
        contains('网格 5 cm'),
      );
      expect(
        measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.08,
        )!.detailLabel,
        contains('网格 8 cm'),
      );
      expect(
        measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.10,
        )!.detailLabel,
        contains('网格 10 cm'),
      );
    });

    test(
      'automatic horizontal base uses the 5th percentile; shift invariant',
      () {
        final ptsA = _layeredSlabPoints(baseHeight: 0.0, topHeight: 0.5);
        // The samples sit at 0.1 m cell centres, so use a matching 0.1 m grid
        // (default 0.08 m would give 1728 footprint cells and 69 % coverage).
        final a = measureHeightfieldVolume(ptsA, gridMeters: 0.1)!;
        expect(a.pointCount, 12000);
        expect(a.baseMode, 'auto');
        expect(a.autoBaseHeight, closeTo(0.0, 1e-12));
        expect(a.baseHeight, closeTo(0.0, 1e-12));
        expect(a.validCellCount, 1200);
        expect(a.footprintCellCount, 1200);
        expect(a.volumeAbove, closeTo(6.0, 1e-9));
        expect(a.volumeBelow, 0.0);
        expect(a.netVolume, closeTo(6.0, 1e-9));
        expect(a.maxHeight, closeTo(0.5, 1e-12));
        expect(a.meanHeight, closeTo(0.5, 1e-12));
        expect(a.coverage, closeTo(1.0, 1e-12));
        expect(a.lowCoverage, isFalse);
        expect(a.warnings, isEmpty);
        expect(a.label, '6.000 m³');
        expect(
          a.detailLabel,
          '高度场 · 上方 6.000 m³ · 下方 0.000 m³ · 覆盖 100% · 投影 12.00 m² · '
          '基准 自动 0.000 m · 网格 10 cm · 顶部 90%',
        );

        // Shift the whole scene (base points and top points) up by 0.2 m:
        // the automatic base follows, and every relative height is unchanged.
        final ptsB = _layeredSlabPoints(baseHeight: 0.2, topHeight: 0.7);
        final b = measureHeightfieldVolume(ptsB, gridMeters: 0.1)!;
        expect(b.baseMode, 'auto');
        expect(b.autoBaseHeight, closeTo(0.2, 1e-12));
        expect(b.baseHeight, closeTo(0.2, 1e-12));
        expect(b.volumeAbove, closeTo(a.volumeAbove, 1e-9));
        expect(b.volumeBelow, closeTo(a.volumeBelow, 1e-12));
        expect(b.netVolume, closeTo(a.netVolume, 1e-9));
        expect(b.maxHeight, closeTo(a.maxHeight, 1e-12));
        expect(b.meanHeight, closeTo(a.meanHeight, 1e-12));
        expect(b.coverage, closeTo(a.coverage, 1e-12));
        expect(b.detailLabel, contains('基准 自动 0.200 m'));

        // A manual base overrides the automatic percentile; the top points are
        // then 0.3 m above the base → 1200·0.01·0.3 = 3.6 m³.
        final manual = measureHeightfieldVolume(
          ptsA,
          horizontalBase: 0.2,
          gridMeters: 0.1,
        )!;
        expect(manual.baseMode, 'manual');
        expect(manual.autoBaseHeight, isNull);
        expect(manual.baseHeight, closeTo(0.2, 1e-12));
        expect(manual.volumeAbove, closeTo(3.6, 1e-9));
        expect(manual.detailLabel, contains('基准 手动 0.200 m'));
      },
    );

    test('top surface below the base: volumeBelow > 0, net negative', () {
      final pts = _cellCenterPoints(
        cols: 20,
        rows: 20,
        heights: const <double>[-0.3],
      ); // 400 pts over 2×2 m at 0.1 m cell centres
      final r = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      expect(r.pointCount, 400);
      expect(r.validCellCount, 400);
      expect(r.footprintCellCount, 400);
      expect(r.volumeAbove, 0.0);
      expect(r.volumeBelow, closeTo(1.2, 1e-9));
      expect(r.netVolume, closeTo(-1.2, 1e-9));
      expect(r.maxHeight, closeTo(-0.3, 1e-12));
      expect(r.meanHeight, closeTo(-0.3, 1e-12));
      expect(r.projectedArea, closeTo(4.0, 1e-9));
      expect(r.footprintArea, closeTo(4.0, 1e-9));
      expect(r.coverage, closeTo(1.0, 1e-12));
      expect(r.lowCoverage, isFalse);
      expect(r.warnings, isEmpty);
      expect(r.label, '-1.200 m³');
      expect(r.detailLabel, contains('上方 0.000 m³'));
      expect(r.detailLabel, contains('下方 1.200 m³'));
      // The footprint hull is lifted to the base plane (z = 0), not to the
      // measured (below-base) surface.
      expect(r.footprintHull, hasLength(4));
      for (final p in r.footprintHull) {
        expect(p.z, closeTo(0.0, 1e-12));
      }
    });

    test('mixed points above and below the base combine into net volume', () {
      final r = measureHeightfieldVolume(
        _mixedAboveBelowPoints(),
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      // 600 cells at +0.5 m and 600 cells at -0.3 m (0.01 m² each).
      expect(r.pointCount, 1200);
      expect(r.validCellCount, 1200);
      expect(r.footprintCellCount, 1200);
      expect(r.volumeAbove, closeTo(3.0, 1e-9));
      expect(r.volumeBelow, closeTo(1.8, 1e-9));
      expect(r.netVolume, closeTo(1.2, 1e-9));
      expect(r.maxHeight, closeTo(0.5, 1e-12));
      expect(r.meanHeight, closeTo(0.1, 1e-12));
      expect(r.coverage, closeTo(1.0, 1e-12));
      expect(r.lowCoverage, isFalse);
      expect(r.warnings, isEmpty);
      expect(r.label, '1.200 m³');
      expect(r.detailLabel, contains('上方 3.000 m³'));
      expect(r.detailLabel, contains('下方 1.800 m³'));
      expect(r.detailLabel, contains('覆盖 100%'));
    });

    test('three-point sloped base (z = 0.2·x): top = base + 0.5 → ≈ 4 m³', () {
      final top = _slopedTopPoints();
      expect(top, hasLength(3200));
      final base = <vm.Vector3>[_v(0, 0, 0), _v(1, 0, 0.2), _v(0, 1, 0)];
      final r = measureHeightfieldVolume(top, threePointBase: base)!;
      // In the base frame the points are a rectangle in (u, v): 80×40 samples
      // of 0.05 m along the slope → 51×25 valid cells on the 0.08 m grid, with
      // normal height 0.5/√1.04 → 1275·0.0064·0.490290 = 4.00077 m³.
      final normalHeight = 0.5 / math.sqrt(1.04);
      expect(r.baseMode, 'threePoint');
      expect(r.autoBaseHeight, isNull);
      expect(r.baseHeight, closeTo(0.0, 1e-12));
      expect(r.pointCount, 3200);
      expect(r.validCellCount, 1275);
      expect(r.footprintCellCount, 1250);
      expect(r.coverage, closeTo(1.0, 1e-12)); // raw 1275/1250 > 1 → clamped
      expect(r.volumeAbove, closeTo(1275 * 0.0064 * normalHeight, 1e-9));
      expect(r.volumeAbove, closeTo(4.000769, 1e-6));
      expect(r.volumeAbove, closeTo(4.0, 0.08)); // within 2 %
      expect(r.volumeBelow, closeTo(0.0, 1e-12));
      expect(r.netVolume, closeTo(r.volumeAbove, 1e-12));
      expect(r.maxHeight, closeTo(normalHeight, 1e-9));
      expect(r.meanHeight, closeTo(normalHeight, 1e-9));
      expect(r.projectedArea, closeTo(1275 * 0.0064, 1e-9));
      expect(r.footprintArea, closeTo(1250 * 0.0064, 1e-9));
      expect(r.lowCoverage, isFalse);
      expect(r.warnings, isEmpty);
      expect(r.label, '4.001 m³');
      expect(r.detailLabel, contains('基准 三点'));
      expect(r.detailLabel, contains('覆盖 100%'));
      expect(r.detailLabel, contains('网格 8 cm'));
      expect(r.detailLabel, contains('顶部 90%'));
      expect(r.detailLabel, contains('上方 4.001 m³'));

      // Footprint hull vertices lie on the base plane z = 0.2·x.
      expect(r.footprintHull, hasLength(4));
      for (final p in r.footprintHull) {
        expect(p.z, closeTo(0.2 * p.x, 1e-9));
      }

      // threePointBase takes precedence over an explicit horizontalBase.
      final precedence = measureHeightfieldVolume(
        top,
        horizontalBase: 1.0,
        threePointBase: base,
      )!;
      expect(precedence.baseMode, 'threePoint');
      expect(precedence.baseHeight, closeTo(0.0, 1e-12));
      expect(precedence.volumeAbove, closeTo(r.volumeAbove, 1e-9));
      expect(precedence.netVolume, closeTo(r.netVolume, 1e-9));

      // Base-plane origin raised by 0.3 m: geometry unchanged, baseHeight =
      // p1·up = 0.3, and the hull is lifted onto z = 0.2·x + 0.3.
      final raisedTop = <vm.Vector3>[
        for (final p in top) _v(p.x, p.y, p.z + 0.3),
      ];
      final raised = measureHeightfieldVolume(
        raisedTop,
        threePointBase: <vm.Vector3>[
          _v(0, 0, 0.3),
          _v(1, 0, 0.5),
          _v(0, 1, 0.3),
        ],
      )!;
      expect(raised.baseMode, 'threePoint');
      expect(raised.baseHeight, closeTo(0.3, 1e-12));
      expect(raised.volumeAbove, closeTo(r.volumeAbove, 1e-9));
      expect(raised.footprintHull, hasLength(4));
      for (final p in raised.footprintHull) {
        expect(p.z, closeTo(0.2 * p.x + 0.3, 1e-9));
      }
    });

    test(
      'invalid three-point base falls back to the horizontal base with a warning',
      () {
        final pts = _slabTopSamples(); // 4×3 m top at z = 0.5
        final r = measureHeightfieldVolume(
          pts,
          threePointBase: <vm.Vector3>[
            _v(0, 0, 0),
            _v(1, 0, 0),
            _v(2, 0, 0), // collinear
          ],
          horizontalBase: 0.0,
        )!;
        expect(r.baseMode, 'manual');
        expect(r.baseHeight, closeTo(0.0, 1e-12));
        expect(r.autoBaseHeight, isNull);
        expect(r.volumeAbove, closeTo(6.08, 1e-9));
        expect(r.coverage, closeTo(1.0, 1e-12));
        expect(r.lowCoverage, isFalse);
        expect(r.warnings, contains('三点基准无效'));
        expect(r.warnings, isNot(contains('采样不足')));

        // Too few / duplicated points are also unusable as a plane.
        for (final bad in <List<vm.Vector3>>[
          <vm.Vector3>[_v(0, 0, 0), _v(1, 0, 0.2)],
          <vm.Vector3>[_v(0, 0, 0), _v(0, 0, 0), _v(1, 0, 0)],
          <vm.Vector3>[
            _v(0, 0, 0),
            _v(1, 0, 0.2),
            vm.Vector3(double.nan, 0, 0),
          ],
        ]) {
          final fallback = measureHeightfieldVolume(
            pts,
            threePointBase: bad,
            horizontalBase: 0.0,
          )!;
          expect(fallback.baseMode, 'manual');
          expect(fallback.warnings, contains('三点基准无效'));
          expect(fallback.volumeAbove, closeTo(6.08, 1e-9));
        }
      },
    );

    test(
      'coverage warning for a half-missing slab with a full footprint hull',
      () {
        final pts = _holedSlabPoints();
        final r = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
        )!;
        // Left half: 20×30 = 600 cells, plus three corner-only cells at
        // (0, 30), (40, 0), (40, 30) → 603 valid; footprint 40×30 = 1200.
        expect(r.pointCount, 604);
        expect(r.validCellCount, 603);
        expect(r.footprintCellCount, 1200);
        expect(r.coverage, closeTo(603 / 1200, 1e-12));
        expect(r.coverage, closeTo(0.5025, 1e-12));
        expect(r.coverage, lessThan(0.6));
        expect(r.lowCoverage, isTrue);
        expect(r.warnings, contains('采样不足'));
        expect(r.warnings, isNot(contains('点云过少')));
        expect(r.warnings, hasLength(1));
        expect(r.volumeAbove, closeTo(3.015, 1e-9));
        expect(r.volumeBelow, 0.0);
        expect(r.netVolume, closeTo(3.015, 1e-9));
        expect(r.projectedArea, closeTo(6.03, 1e-9));
        expect(r.footprintArea, closeTo(12.0, 1e-9));
        expect(r.label, '3.015 m³');
        expect(r.detailLabel, contains('覆盖 50%'));
        expect(r.detailLabel, contains('采样不足'));
        // The footprint hull still spans the full 4×3 m region.
        expect(r.footprintHull, hasLength(4));
        expect(
          _keys(r.footprintHull),
          unorderedEquals(<String>[
            '0.000000,0.000000,0.000000',
            '4.000000,0.000000,0.000000',
            '4.000000,3.000000,0.000000',
            '0.000000,3.000000,0.000000',
          ]),
        );
      },
    );

    test('coverageWarningThreshold controls the 采样不足 warning', () {
      final pts = _holedSlabPoints(); // coverage 0.5025
      final relaxed = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
        coverageWarningThreshold: 0.4,
      )!;
      expect(relaxed.coverage, closeTo(0.5025, 1e-12));
      expect(relaxed.lowCoverage, isFalse);
      expect(relaxed.warnings, isEmpty);

      final strict = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
        coverageWarningThreshold: 0.6,
      )!;
      expect(strict.lowCoverage, isTrue);
      expect(strict.warnings, contains('采样不足'));
    });

    test(
      'topPercentile uses linear interpolation (0.6 / 0.4 / 0.2 m tops)',
      () {
        final pts = _fiveLowFiveHighPoints(); // 5 × 0.2 m + 5 × 0.6 m per cell
        expect(pts, hasLength(12000));

        final p90 = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          topPercentile: 0.9,
        )!;
        expect(p90.topPercentile, 0.9);
        expect(p90.validCellCount, 1200);
        expect(p90.maxHeight, closeTo(0.6, 1e-12));
        expect(p90.meanHeight, closeTo(0.6, 1e-12));
        expect(p90.volumeAbove, closeTo(7.2, 1e-9)); // 1200·0.01·0.6
        expect(p90.detailLabel, contains('顶部 90%'));
        expect(p90.warnings, isEmpty);

        // Median of [0.2 ×5, 0.6 ×5]: position 4.5 → 0.2 + 0.5·(0.6−0.2) = 0.4.
        final p50 = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          topPercentile: 0.5,
        )!;
        expect(p50.topPercentile, 0.5);
        expect(p50.maxHeight, closeTo(0.4, 1e-12));
        expect(p50.meanHeight, closeTo(0.4, 1e-12));
        expect(p50.volumeAbove, closeTo(4.8, 1e-9)); // 1200·0.01·0.4
        expect(p50.detailLabel, contains('顶部 50%'));

        final p0 = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          topPercentile: 0.0,
        )!;
        expect(p0.topPercentile, 0.0);
        expect(p0.volumeAbove, closeTo(2.4, 1e-9)); // all minima = 0.2 m
        expect(p0.detailLabel, contains('顶部 0%'));

        final p100 = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          topPercentile: 1.0,
        )!;
        expect(p100.topPercentile, 1.0);
        expect(p100.volumeAbove, closeTo(7.2, 1e-9)); // all maxima = 0.6 m
        expect(p100.detailLabel, contains('顶部 100%'));

        // Out-of-range / NaN percentiles are clamped / defaulted.
        final clampedHigh = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          topPercentile: 2.0,
        )!;
        expect(clampedHigh.topPercentile, 1.0);
        expect(clampedHigh.volumeAbove, closeTo(7.2, 1e-9));
        final nanDefault = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          topPercentile: double.nan,
        )!;
        expect(nanDefault.topPercentile, 0.9);
        expect(nanDefault.volumeAbove, closeTo(7.2, 1e-9));
      },
    );

    test('minPointsPerCell drops cells with too few points', () {
      final pts = _doubleCoveredHalfSlabPoints(); // 1800 pts
      expect(pts, hasLength(1800));

      final all = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      expect(all.validCellCount, 1200);
      expect(all.coverage, closeTo(1.0, 1e-12));
      expect(all.volumeAbove, closeTo(6.0, 1e-9));
      expect(all.warnings, isEmpty);

      final twoPlus = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
        minPointsPerCell: 2,
      )!;
      expect(twoPlus.pointCount, 1800);
      expect(twoPlus.validCellCount, 600); // only the doubled left half
      expect(twoPlus.footprintCellCount, 1200);
      expect(twoPlus.coverage, closeTo(0.5, 1e-12));
      expect(twoPlus.lowCoverage, isTrue);
      expect(twoPlus.warnings, contains('采样不足'));
      expect(twoPlus.warnings, isNot(contains('点云过少')));
      expect(twoPlus.volumeAbove, closeTo(3.0, 1e-9));
      expect(twoPlus.projectedArea, closeTo(6.0, 1e-9));
      expect(twoPlus.footprintArea, closeTo(12.0, 1e-9));
      expect(twoPlus.label, '3.000 m³');
      expect(twoPlus.detailLabel, contains('覆盖 50%'));
    });

    test('sparse cloud: 点云过少 warning, exact one-cell measurement', () {
      final pts = <vm.Vector3>[
        _v(0.01, 0.01, 0.5),
        _v(0.09, 0.01, 0.5),
        _v(0.01, 0.09, 0.5),
      ];
      final r = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      expect(r.pointCount, 3);
      expect(r.validCellCount, 1);
      expect(r.footprintCellCount, 1);
      expect(r.coverage, closeTo(1.0, 1e-12));
      expect(r.lowCoverage, isFalse);
      expect(r.warnings, <String>['点云过少']);
      expect(r.volumeAbove, closeTo(0.005, 1e-12));
      expect(r.maxHeight, closeTo(0.5, 1e-12));
      expect(r.meanHeight, closeTo(0.5, 1e-12));
      expect(r.label, '0.005 m³');
      expect(r.detailLabel, contains('点云过少'));
      expect(r.detailLabel, contains('覆盖 100%'));
      expect(r.footprintHull, isNotEmpty);
      expect(r.footprintHull, hasLength(3));
    });

    test(
      'horizontally collinear cloud: zero footprint → coverage 0 and warnings',
      () {
        // Three points in three separate 0.1 m cells along a single line.
        final pts = <vm.Vector3>[
          _v(0.05, 0.05, 0.5),
          _v(0.55, 0.05, 0.5),
          _v(1.05, 0.05, 0.5),
        ];
        final r = measureHeightfieldVolume(
          pts,
          horizontalBase: 0.0,
          gridMeters: 0.1,
        )!;
        expect(r.validCellCount, 3);
        expect(r.footprintCellCount, 0);
        expect(r.footprintArea, 0.0);
        expect(r.coverage, 0.0);
        expect(r.lowCoverage, isTrue);
        expect(r.warnings, containsAll(<String>['采样不足', '点云过少']));
        expect(r.volumeAbove, closeTo(3 * 0.01 * 0.5, 1e-9));
        expect(r.footprintHull, isNotEmpty);
        expect(
          r.footprintHull,
          hasLength(2),
        ); // hull degenerates to the segment
        for (final p in r.footprintHull) {
          expect(p.z, closeTo(0.0, 1e-12));
        }
      },
    );

    test('invalid inputs return null', () {
      final good = _cellCenterPoints(heights: const <double>[0.5]);
      expect(measureHeightfieldVolume(const <vm.Vector3>[]), isNull);
      expect(
        measureHeightfieldVolume(<vm.Vector3>[_v(0, 0, 0), _v(1, 0, 0)]),
        isNull,
      );
      expect(
        measureHeightfieldVolume(<vm.Vector3>[
          _v(0, 0, 0),
          _v(1, 0, 0),
          vm.Vector3(double.nan, 0, 0),
        ]),
        isNull,
      );
      expect(
        measureHeightfieldVolume(<vm.Vector3>[
          _v(0, 0, 0),
          _v(1, 0, 0),
          vm.Vector3(0, double.infinity, 0),
        ]),
        isNull,
      );
      expect(measureHeightfieldVolume(good, gridMeters: 0), isNull);
      expect(measureHeightfieldVolume(good, gridMeters: -0.1), isNull);
      expect(measureHeightfieldVolume(good, gridMeters: double.nan), isNull);
      expect(
        measureHeightfieldVolume(good, gridMeters: double.infinity),
        isNull,
      );

      // Valid cells exist geometrically, but none holds minPointsPerCell=2
      // points → no valid cell → null.
      final spread = <vm.Vector3>[
        _v(0.05, 0.05, 0.5),
        _v(0.55, 0.05, 0.5),
        _v(1.05, 0.05, 0.5),
      ];
      expect(
        measureHeightfieldVolume(
          spread,
          horizontalBase: 0.0,
          gridMeters: 0.1,
          minPointsPerCell: 2,
        ),
        isNull,
      );
    });

    test('up = +Y: height is measured along the supplied up axis', () {
      // Slab over X∈[0,4], Z∈[0,3] with top at Y = 0.5.
      final pts = <vm.Vector3>[
        for (var i = 0; i < 40; i++)
          for (var j = 0; j < 30; j++)
            _v((i + 0.5) * 0.1, 0.5, (j + 0.5) * 0.1),
      ];
      final r = measureHeightfieldVolume(
        pts,
        up: _v(0, 1, 0),
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      expect(r.pointCount, 1200);
      expect(r.validCellCount, 1200);
      expect(r.footprintCellCount, 1200);
      expect(r.volumeAbove, closeTo(6.0, 1e-9));
      expect(r.volumeBelow, 0.0);
      expect(r.projectedArea, closeTo(12.0, 1e-9));
      expect(r.coverage, closeTo(1.0, 1e-12));
      expect(r.baseMode, 'manual');
      expect(r.baseHeight, 0.0);
      expect(r.maxHeight, closeTo(0.5, 1e-12));
      expect(r.label, '6.000 m³');
      // The footprint hull is lifted onto the base plane y = 0.
      expect(r.footprintHull, hasLength(4));
      for (final p in r.footprintHull) {
        expect(p.y, closeTo(0.0, 1e-12));
      }
      expect(r.detailLabel, contains('覆盖 100%'));
      expect(r.detailLabel, contains('网格 10 cm'));
    });

    test('footer: 4×3 m slab with a hole keeps footprint reference values', () {
      // Sanity anchor for footprintArea semantics: footprint area is a cell
      // count × grid² (it can slightly exceed the analytic hull area), while
      // projectedArea is the valid-cell count × grid².
      final pts = _cellCenterPoints(heights: const <double>[0.5]);
      final r = measureHeightfieldVolume(
        pts,
        horizontalBase: 0.0,
        gridMeters: 0.1,
      )!;
      expect(
        r.footprintCellCount * r.gridMeters * r.gridMeters,
        closeTo(12.0, 1e-9),
      );
      expect(
        r.validCellCount * r.gridMeters * r.gridMeters,
        closeTo(12.0, 1e-9),
      );
      expect(r.volumeAbove / r.projectedArea, closeTo(0.5, 1e-12));
    });
  });

  group('measureSection', () {
    test(
      'axis Z: 2×1 m rectangle in XY at the slab centre → 2 m², 2 × 1 m',
      () {
        final pts = <vm.Vector3>[
          _v(0, 0, 0.5),
          _v(2, 0, 0.5),
          _v(2, 1, 0.5),
          _v(0, 1, 0.5),
          _v(1, 0, 0.5), // edge midpoints
          _v(2, 0.5, 0.5),
          _v(1, 1, 0.5),
          _v(0, 0.5, 0.5),
          _v(50, 50, 2.0), // far outside the slab
          _v(0, 0, 0.6), // just outside the 0.05 m slab
        ];
        final r = measureSection(
          pts,
          axis: 'Z',
          position: 0.5,
          thickness: 0.05,
        )!;
        expect(r.axis, 'Z');
        expect(r.position, 0.5);
        expect(r.thickness, 0.05);
        expect(r.pointCount, 8);
        expect(r.hullArea, closeTo(2.0, 1e-12));
        expect(r.width, closeTo(2.0, 1e-12));
        expect(r.height, closeTo(1.0, 1e-12));
        expect(r.perimeter, closeTo(6.0, 1e-12));
        expect(r.label, '2.000 m²');
        expect(
          r.detailLabel,
          'Z 0.500 m · 厚 5 cm · 面积 2.000 m² · 宽 2.000 × 高 1.000 m · 8 点',
        );
        expect(r.hullPoints, hasLength(4));
        expect(
          _keys(r.hullPoints),
          unorderedEquals(<String>[
            '0.000000,0.000000,0.500000',
            '2.000000,0.000000,0.500000',
            '2.000000,1.000000,0.500000',
            '0.000000,1.000000,0.500000',
          ]),
        );
        expect(_key(r.hullPoints.first), isNot(_key(r.hullPoints.last)));
        expect(r.slicePoints, hasLength(8));
        for (final p in r.slicePoints) {
          expect(p.z, closeTo(0.5, 1e-12));
        }
        // The hull is counter-clockwise in (X, Y) for axis Z.
        final hp = r.hullPoints;
        final signedArea2 = <double>[
          for (var i = 0; i < hp.length; i++)
            hp[i].x * hp[(i + 1) % hp.length].y -
                hp[(i + 1) % hp.length].x * hp[i].y,
        ].reduce((a, b) => a + b);
        expect(signedArea2, greaterThan(0.0));
      },
    );

    test('axis X: plane (Y, Z), width = Y extent, height = Z extent', () {
      final pts = <vm.Vector3>[
        _v(1.25, 0, 0),
        _v(1.25, 2, 0),
        _v(1.25, 2, 1),
        _v(1.25, 0, 1),
        _v(1.25, 1, 0),
        _v(1.25, 2, 0.5),
        _v(1.25, 1, 1),
        _v(1.25, 0, 0.5),
        _v(1.4, 0, 0), // outside the slab
        _v(1.1, 100, 100), // outside the slab
      ];
      final r = measureSection(
        pts,
        axis: 'X',
        position: 1.25,
        thickness: 0.05,
      )!;
      expect(r.axis, 'X');
      expect(r.pointCount, 8);
      expect(r.hullArea, closeTo(2.0, 1e-12));
      expect(r.width, closeTo(2.0, 1e-12), reason: 'Y extent (0..2)');
      expect(r.height, closeTo(1.0, 1e-12), reason: 'Z extent (0..1)');
      expect(r.perimeter, closeTo(6.0, 1e-12));
      expect(r.label, '2.000 m²');
      expect(
        r.detailLabel,
        'X 1.250 m · 厚 5 cm · 面积 2.000 m² · 宽 2.000 × 高 1.000 m · 8 点',
      );
      expect(r.hullPoints, hasLength(4));
      for (final p in r.hullPoints) {
        expect(p.x, closeTo(1.25, 1e-12));
      }
      expect(
        _keys(r.hullPoints),
        unorderedEquals(<String>[
          '1.250000,0.000000,0.000000',
          '1.250000,2.000000,0.000000',
          '1.250000,2.000000,1.000000',
          '1.250000,0.000000,1.000000',
        ]),
      );
    });

    test('axis Y: plane (X, Z), width = X extent, height = Z extent', () {
      final pts = <vm.Vector3>[
        _v(0, 0.75, 0),
        _v(2, 0.75, 0),
        _v(2, 0.75, 1),
        _v(0, 0.75, 1),
        _v(1, 0.75, 0),
        _v(2, 0.75, 0.5),
        _v(1, 0.75, 1),
        _v(0, 0.75, 0.5),
        _v(0, 0.85, 0), // outside the slab
      ];
      final r = measureSection(
        pts,
        axis: 'Y',
        position: 0.75,
        thickness: 0.05,
      )!;
      expect(r.axis, 'Y');
      expect(r.pointCount, 8);
      expect(r.hullArea, closeTo(2.0, 1e-12));
      expect(r.width, closeTo(2.0, 1e-12), reason: 'X extent (0..2)');
      expect(r.height, closeTo(1.0, 1e-12), reason: 'Z extent (0..1)');
      expect(r.perimeter, closeTo(6.0, 1e-12));
      expect(
        r.detailLabel,
        'Y 0.750 m · 厚 5 cm · 面积 2.000 m² · 宽 2.000 × 高 1.000 m · 8 点',
      );
      expect(r.hullPoints, hasLength(4));
      for (final p in r.hullPoints) {
        expect(p.y, closeTo(0.75, 1e-12));
      }
      expect(
        _keys(r.hullPoints),
        unorderedEquals(<String>[
          '0.000000,0.750000,0.000000',
          '2.000000,0.750000,0.000000',
          '2.000000,0.750000,1.000000',
          '0.000000,0.750000,1.000000',
        ]),
      );
    });

    test(
      'thickness sensitivity: a thicker slab pulls in points outside the thin slab',
      () {
        final base = <vm.Vector3>[
          _v(0, 0, 0),
          _v(2, 0, 0),
          _v(2, 1, 0),
          _v(0, 1, 0),
        ];
        final extra = <vm.Vector3>[
          _v(-1, 0, 0.04), // 0.04 m off the plane
          _v(-1, 1, 0.04),
          _v(0.5, 0.5, 0.0251), // 0.0251 m off the plane (just outside 0.025)
        ];
        final pts = <vm.Vector3>[...base, ...extra];

        final thin = measureSection(
          pts,
          axis: 'Z',
          position: 0,
          thickness: 0.05,
        )!;
        expect(thin.pointCount, 4);
        expect(thin.hullArea, closeTo(2.0, 1e-12));
        expect(thin.width, closeTo(2.0, 1e-12));
        expect(thin.height, closeTo(1.0, 1e-12));

        final thick = measureSection(
          pts,
          axis: 'Z',
          position: 0,
          thickness: 0.1,
        )!;
        // Half-thickness 0.05 now includes z = 0.04 and z = 0.0251; the hull
        // stretches from x = −1 to x = 2 → 3 × 1 = 3 m².
        expect(thick.pointCount, 7);
        expect(thick.hullArea, closeTo(3.0, 1e-12));
        expect(thick.width, closeTo(3.0, 1e-12));
        expect(thick.height, closeTo(1.0, 1e-12));
        expect(thick.perimeter, closeTo(8.0, 1e-12));
        expect(thick.hullPoints, hasLength(4));
        expect(
          _keys(thick.hullPoints),
          unorderedEquals(<String>[
            '-1.000000,0.000000,0.040000',
            '2.000000,0.000000,0.000000',
            '2.000000,1.000000,0.000000',
            '-1.000000,1.000000,0.040000',
          ]),
        );
      },
    );

    test(
      'points exactly on the slab boundary are included despite float rounding',
      () {
        // thickness 0.05 at z = 0.5 → boundary z = 0.525 and 0.475.
        final upper = <vm.Vector3>[
          _v(0, 0, 0.525),
          _v(2, 0, 0.525),
          _v(2, 1, 0.525),
          _v(0, 1, 0.525),
        ];
        final rUpper = measureSection(
          upper,
          axis: 'Z',
          position: 0.5,
          thickness: 0.05,
        );
        expect(rUpper, isNotNull);
        expect(rUpper!.pointCount, 4);
        expect(rUpper.hullArea, closeTo(2.0, 1e-12));

        final lower = <vm.Vector3>[
          _v(0, 0, 0.475),
          _v(2, 0, 0.475),
          _v(2, 1, 0.475),
          _v(0, 1, 0.475),
          _v(0, 0, 0.4749), // just outside (0.0251 m below the plane)
        ];
        final rLower = measureSection(
          lower,
          axis: 'Z',
          position: 0.5,
          thickness: 0.05,
        )!;
        expect(rLower.pointCount, 4);
        expect(rLower.hullArea, closeTo(2.0, 1e-12));
      },
    );

    test(
      'hullPoints keep their original source-world coordinates (not snapped)',
      () {
        final pts = <vm.Vector3>[
          _v(0, 0, 0.49),
          _v(2, 0, 0.51),
          _v(2, 1, 0.49),
          _v(0, 1, 0.51),
          _v(1, 0.5, 0.5), // interior
        ];
        final r = measureSection(
          pts,
          axis: 'Z',
          position: 0.5,
          thickness: 0.05,
        )!;
        expect(r.pointCount, 5);
        expect(r.hullPoints, hasLength(4));
        expect(
          _keys(r.hullPoints),
          unorderedEquals(<String>[
            '0.000000,0.000000,0.490000',
            '2.000000,0.000000,0.510000',
            '2.000000,1.000000,0.490000',
            '0.000000,1.000000,0.510000',
          ]),
        );
        expect(r.slicePoints, hasLength(5));
        expect(_keys(r.slicePoints), unorderedEquals(_keys(pts)));
        expect(r.hullArea, closeTo(2.0, 1e-12));
      },
    );

    test('slicePoints overlay is capped with a uniform stride', () {
      final pts = <vm.Vector3>[
        _v(0, 0, 0.5), // 0
        _v(2, 0, 0.5), // 1
        _v(2, 1, 0.5), // 2
        _v(0, 1, 0.5), // 3
      ];
      for (var i = 0; i < 16; i++) {
        pts.add(_v(0.2 + 0.1 * i, 0.2 + 0.03 * i, 0.5)); // 4..19, interior
      }
      expect(pts, hasLength(20));

      final capped = measureSection(
        pts,
        axis: 'Z',
        position: 0.5,
        thickness: 0.05,
        maxSliceOverlayPoints: 7,
      )!;
      expect(capped.pointCount, 20);
      expect(capped.hullArea, closeTo(2.0, 1e-12));
      expect(capped.hullPoints, hasLength(4));
      expect(capped.slicePoints, hasLength(7));
      // floor(k·20/7) for k = 0..6 → 0, 2, 5, 8, 11, 14, 17.
      final strideIndices = <int>[0, 2, 5, 8, 11, 14, 17];
      for (var k = 0; k < 7; k++) {
        expect(_key(capped.slicePoints[k]), _key(pts[strideIndices[k]]));
      }
      // The overlay points are a subset of the source points (no synthesis).
      final sourceKeys = _keys(pts).toSet();
      for (final p in capped.slicePoints) {
        expect(sourceKeys, contains(_key(p)));
      }

      // Default cap (1200) keeps everything when the slab is small.
      final defaultCap = measureSection(pts, axis: 'Z', position: 0.5)!;
      expect(defaultCap.slicePoints, hasLength(20));
      expect(defaultCap.pointCount, 20);

      // A cap exactly equal to the point count keeps all points in order.
      final exact = measureSection(
        pts,
        axis: 'Z',
        position: 0.5,
        maxSliceOverlayPoints: 20,
      )!;
      expect(_keys(exact.slicePoints), _keys(pts));

      // Cap 1 → the first point only; cap 0 → empty overlay, measurement intact.
      final one = measureSection(
        pts,
        axis: 'Z',
        position: 0.5,
        maxSliceOverlayPoints: 1,
      )!;
      expect(one.slicePoints, hasLength(1));
      expect(_key(one.slicePoints.single), _key(pts[0]));
      final zero = measureSection(
        pts,
        axis: 'Z',
        position: 0.5,
        maxSliceOverlayPoints: 0,
      )!;
      expect(zero.slicePoints, isEmpty);
      expect(zero.hullArea, closeTo(2.0, 1e-12));
      expect(zero.pointCount, 20);
    });

    test('lower-case / padded axis is accepted and canonicalised', () {
      final pts = <vm.Vector3>[
        _v(0, 0, 0),
        _v(2, 0, 0),
        _v(2, 1, 0),
        _v(0, 1, 0),
        vm.Vector3(double.nan, 0, 0), // non-finite points are ignored
        vm.Vector3(0, double.infinity, 0),
      ];
      final r = measureSection(pts, axis: ' z ', position: 0, thickness: 0.05)!;
      expect(r.axis, 'Z');
      expect(r.pointCount, 4);
      expect(r.hullArea, closeTo(2.0, 1e-12));
      expect(r.slicePoints, hasLength(4));
    });

    test('empty slab and invalid arguments return null', () {
      final pts = <vm.Vector3>[
        _v(0, 0, 2),
        _v(2, 0, 2),
        _v(2, 1, 2),
        _v(0, 1, 2),
      ];
      expect(measureSection(pts, axis: 'Z', position: 0.5), isNull);
      expect(measureSection(pts, axis: 'W', position: 2), isNull);
      expect(measureSection(pts, axis: '', position: 2), isNull);
      expect(measureSection(pts, axis: 'Z', position: double.nan), isNull);
      expect(measureSection(pts, axis: 'Z', position: double.infinity), isNull);
      expect(measureSection(pts, axis: 'Z', position: 2, thickness: 0), isNull);
      expect(
        measureSection(pts, axis: 'Z', position: 2, thickness: -0.1),
        isNull,
      );
      expect(
        measureSection(pts, axis: 'Z', position: 2, thickness: double.nan),
        isNull,
      );
      expect(
        measureSection(pts, axis: 'Z', position: 2, thickness: double.infinity),
        isNull,
      );
      // Degenerate hull: collinear slab points or a single point.
      expect(
        measureSection(
          <vm.Vector3>[_v(0, 0, 0), _v(1, 0, 0), _v(2, 0, 0)],
          axis: 'Z',
          position: 0,
        ),
        isNull,
      );
      expect(
        measureSection(<vm.Vector3>[_v(0, 0, 0)], axis: 'Z', position: 0),
        isNull,
      );
      expect(
        measureSection(const <vm.Vector3>[], axis: 'Z', position: 0),
        isNull,
      );
    });
  });
}
