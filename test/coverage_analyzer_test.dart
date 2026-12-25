import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/coverage_analyzer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// World gravity pointing down, in viewer coordinates. With
/// `viewerPoint = (source.x, source.z, -source.y)` a z-up viewer world has
/// gravity along viewer -Z, so `up = -normalize(g) = (0, 0, 1)`.
final vm.Vector3 gDown = vm.Vector3(0, 0, -9.81);

/// [count] raw points inside the 1 m cell `(ix, iy)` (centre at
/// `(ix+0.5, iy+0.5)`, default height 0). Offsets stay within ±0.19 m of the
/// centre so every point lands in that cell. More than 400 points repeat
/// positions on purpose (raw points are never deduped).
List<vm.Vector3> denseCell(int ix, int iy, {int count = 150, double z = 0}) {
  final cx = ix + 0.5;
  final cy = iy + 0.5;
  final points = <vm.Vector3>[];
  for (var k = 0; k < count; k++) {
    final dx = ((k % 20) - 9.5) * 0.02;
    final dy = (((k ~/ 20) % 20) - 9.5) * 0.02;
    points.add(vm.Vector3(cx + dx, cy + dy, z));
  }
  return points;
}

/// Dense rectangular block of 1 m cells `ix0..ix1 × iy0..iy1`.
List<vm.Vector3> denseBlock(
  int ix0,
  int ix1,
  int iy0,
  int iy1, {
  int count = 150,
  double z = 0,
}) {
  final points = <vm.Vector3>[];
  for (var iy = iy0; iy <= iy1; iy++) {
    for (var ix = ix0; ix <= ix1; ix++) {
      points.addAll(denseCell(ix, iy, count: count, z: z));
    }
  }
  return points;
}

/// One pose at horizontal `(u, v)` (viewer x/y for z-up gravity), height 1.5 m.
CoveragePose poseAt(double u, double v, double t) =>
    CoveragePose(position: vm.Vector3(u, v, 1.5), time: t);

/// Poses all at `(u, v)` with the given timestamps.
List<CoveragePose> posesAt(
  List<double> times, {
  double u = 1.5,
  double v = 1.5,
}) => [for (final t in times) poseAt(u, v, t)];

/// 3×3 dense block (cells 0..2 × 0..2, every cell near `(1.5, 1.5)`).
List<vm.Vector3> dense3x3({int count = 200}) =>
    denseBlock(0, 2, 0, 2, count: count);

/// Two visits to `(1.5, 1.5)` separated by far more than the 3 s pass gap.
List<CoveragePose> twoVisits() =>
    posesAt(const <double>[0, 0.5, 1.0, 10.0, 10.5, 11.0]);

/// 10×10 dense block (`ix, iy = 0..9`, 150 raw points each = 15 000) plus a
/// far 2×2 dense island (`ix, iy = 15..16`, 150 each = 600).
///
/// Two trajectory passes visit the dense block along `v = 2, 6, 10` at integer
/// `u = 0..9` (30 poses per pass, 0.5 s apart, pass 2 starts 45.5 s later).
/// The far island is at least 7.1 m from every pose.
///
/// With the default 1 m config this yields: R_eval = 3.0 m (P95 near, clamped),
/// 100 sufficient, 4 weak (far island), 44 noEvidence (16-cell ring around the
/// 10×10 block; all within 3 m of a pose), 12 unknown (ring around the far
/// island; all beyond 3 m), 160 candidate cells in total.
({List<vm.Vector3> points, List<CoveragePose> poses}) floorScenario() {
  final points = <vm.Vector3>[];
  for (var iy = 0; iy < 10; iy++) {
    for (var ix = 0; ix < 10; ix++) {
      points.addAll(denseCell(ix, iy, count: 150));
    }
  }
  for (var iy = 15; iy <= 16; iy++) {
    for (var ix = 15; ix <= 16; ix++) {
      points.addAll(denseCell(ix, iy, count: 150));
    }
  }
  final poses = <CoveragePose>[];
  void addPass(double start) {
    var t = start;
    for (final v in const <double>[2, 6, 10]) {
      for (var u = 0; u <= 9; u++) {
        poses.add(poseAt(u.toDouble(), v, t));
        t += 0.5;
      }
    }
  }

  addPass(0);
  addPass(60);
  return (points: points, poses: poses);
}

/// 100×100 cells × 10 raw points = 100 000 points; 300 poses in two passes
/// covering five horizontal lines. Candidate set = 100×100 occupied + its
/// 404-cell ring = 10 404 (below the default maxCells cap).
({List<vm.Vector3> points, List<CoveragePose> poses}) bigCloud() {
  final points = <vm.Vector3>[];
  for (var iy = 0; iy < 100; iy++) {
    for (var ix = 0; ix < 100; ix++) {
      final cx = ix + 0.5;
      final cy = iy + 0.5;
      for (var k = 0; k < 10; k++) {
        points.add(
          vm.Vector3(cx + ((k % 5) - 2) * 0.05, cy + ((k ~/ 5) - 1) * 0.05, 0),
        );
      }
    }
  }
  final poses = <CoveragePose>[];
  void addPass(double start) {
    var t = start;
    for (final v in const <double>[10, 30, 50, 70, 90]) {
      for (var k = 0; k < 30; k++) {
        poses.add(poseAt(k * 3.4, v, t));
        t += 0.5;
      }
    }
  }

  addPass(0);
  addPass(200);
  return (points: points, poses: poses);
}

/// Stable textual signature of a full result, used for determinism and
/// accumulator-vs-pure comparisons.
String signature(CoverageResult r) {
  final b = StringBuffer()
    ..write('avail=${r.available};reason=${r.reason};cell=${r.cellMeters};')
    ..write('range=${r.evaluationRangeMeters.toStringAsFixed(9)};')
    ..write('baseline=${r.baselineHeight.toStringAsFixed(9)};')
    ..write('pose=${r.poseCount};passes=${r.trajectoryPassCount};')
    ..write('cand=${r.candidateCellCount};trunc=${r.cellsTruncated};')
    ..write('ignored=${r.ignoredPointCount};total=${r.totalPointCount};')
    ..write(
      'counts=${r.sufficientCount}/${r.weakCount}/${r.noEvidenceCount}/${r.unknownCount};',
    );
  for (final c in r.cells) {
    b.write(
      '[${c.ix},${c.iy}:${c.coverage.name},${c.pointCount},${c.passCount},'
      '${c.neighborMedianCount.toStringAsFixed(6)},'
      '${c.nearestPoseDistance.toStringAsFixed(6)},'
      '${c.nearestPoseHorizontalDistance.toStringAsFixed(6)},'
      '${c.center.x.toStringAsFixed(6)},${c.center.y.toStringAsFixed(6)},'
      '${c.center.z.toStringAsFixed(6)},${c.halfExtent.toStringAsFixed(6)}]',
    );
  }
  return b.toString();
}

/// Asserts the documented orthonormal, gravity-horizontal, right-handed basis
/// and that every cell centre lies on the baseline plane.
void expectValidBasis(CoverageResult r, vm.Vector3 gravity) {
  final up = r.upViewer!;
  final len = math.sqrt(
    gravity.x * gravity.x + gravity.y * gravity.y + gravity.z * gravity.z,
  );
  expect(up.x, closeTo(-gravity.x / len, 1e-12));
  expect(up.y, closeTo(-gravity.y / len, 1e-12));
  expect(up.z, closeTo(-gravity.z / len, 1e-12));
  expect(up.length, closeTo(1.0, 1e-9));
  expect(r.cells, isNotEmpty);
  final axisU = r.cells.first.axisU;
  final axisV = r.cells.first.axisV;
  expect(axisU.length, closeTo(1.0, 1e-9));
  expect(axisV.length, closeTo(1.0, 1e-9));
  expect(axisU.dot(up), closeTo(0.0, 1e-9));
  expect(axisV.dot(up), closeTo(0.0, 1e-9));
  expect(axisU.dot(axisV), closeTo(0.0, 1e-9));
  // Right-handed: axisU × axisV = up.
  final cross = axisU.cross(axisV);
  expect(cross.x, closeTo(up.x, 1e-9));
  expect(cross.y, closeTo(up.y, 1e-9));
  expect(cross.z, closeTo(up.z, 1e-9));
  for (final c in r.cells) {
    expect(c.axisU, same(axisU));
    expect(c.axisV, same(axisV));
    expect(c.halfExtent, closeTo(r.cellMeters / 2, 1e-12));
    expect(c.center.dot(up), closeTo(r.baselineHeight, 1e-9));
    final rel = c.center - up * r.baselineHeight;
    expect(rel.dot(axisU), closeTo((c.ix + 0.5) * r.cellMeters, 1e-9));
    expect(rel.dot(axisV), closeTo((c.iy + 0.5) * r.cellMeters, 1e-9));
  }
}

Map<String, CoverageCell> byCoord(CoverageResult r) => {
  for (final c in r.cells) '${c.ix},${c.iy}': c,
};

bool hasOccupiedNeighbour(Map<String, CoverageCell> cells, int ix, int iy) {
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      if (dx == 0 && dy == 0) {
        continue;
      }
      final n = cells['${ix + dx},${iy + dy}'];
      if (n != null && n.pointCount > 0) {
        return true;
      }
    }
  }
  return false;
}

void main() {
  // -------------------------------------------------------------------------
  // 1. Unavailable inputs.
  // -------------------------------------------------------------------------
  group('unavailable inputs', () {
    test('missing gravity → unavailable, Chinese reason, no cells', () {
      final points = denseBlock(0, 2, 0, 2);
      final poses = posesAt(const <double>[0, 0.5, 1.0]);
      final r = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: null,
      );
      expect(r.available, isFalse);
      expect(r.reason, isNotEmpty);
      expect(r.reason, contains('重力'));
      expect(r.cells, isEmpty);
      expect(
        r.sufficientCount + r.weakCount + r.noEvidenceCount + r.unknownCount,
        0,
      );
      expect(r.upViewer, isNull);
      expect(r.evaluationRangeMeters, 0);
      expect(r.baselineHeight, 0);
      expect(r.poseCount, 3);
    });

    test('zero / too-small / non-finite gravity → unavailable', () {
      final points = denseBlock(0, 2, 0, 2);
      final poses = posesAt(const <double>[0, 0.5, 1.0]);
      final badGravities = <vm.Vector3>[
        vm.Vector3(0, 0, 0),
        vm.Vector3(0.02, 0, -0.05), // |g| ≈ 0.054 < 0.1
        vm.Vector3(double.nan, 0, -9.81),
        vm.Vector3(0, double.infinity, -9.81),
      ];
      for (final g in badGravities) {
        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: g,
        );
        expect(r.available, isFalse, reason: '$g');
        expect(r.reason, isNotEmpty, reason: '$g');
        expect(r.cells, isEmpty, reason: '$g');
        expect(r.upViewer, isNull, reason: '$g');
        expect(r.evaluationRangeMeters, 0, reason: '$g');
        expect(r.poseCount, 3, reason: '$g');
      }
    });

    test('no poses / a single valid pose / non-finite poses → unavailable', () {
      final points = denseBlock(0, 2, 0, 2);
      final poseSets = <List<CoveragePose>>[
        const <CoveragePose>[],
        <CoveragePose>[poseAt(1.5, 1.5, 0)],
        <CoveragePose>[
          CoveragePose(position: vm.Vector3(double.nan, 0, 0), time: 0),
          poseAt(1.5, 1.5, 1),
        ],
        <CoveragePose>[
          CoveragePose(position: vm.Vector3(1, 1, 1), time: double.nan),
          poseAt(1.5, 1.5, 1),
        ],
      ];
      for (var i = 0; i < poseSets.length; i++) {
        final poses = poseSets[i];
        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(r.available, isFalse, reason: 'case $i');
        expect(r.reason, isNotEmpty, reason: 'case $i');
        expect(r.reason, contains('位姿'), reason: 'case $i');
        expect(r.cells, isEmpty, reason: 'case $i');
        expect(
          r.sufficientCount + r.weakCount + r.noEvidenceCount + r.unknownCount,
          0,
          reason: 'case $i',
        );
        expect(r.poseCount, lessThan(2), reason: 'case $i');
        // Gravity is valid, so the orientation is still reported.
        expect(r.upViewer, isNotNull, reason: 'case $i');
        expect(r.baselineHeight, 0, reason: 'case $i');
      }
    });

    test('empty point cloud / only non-finite points → unavailable', () {
      final poses = posesAt(const <double>[0, 0.5, 1.0]);
      final empty = analyzeCoverage(
        points: const <vm.Vector3>[],
        poses: poses,
        gravityViewer: gDown,
      );
      expect(empty.available, isFalse);
      expect(empty.reason, contains('点云'));
      expect(empty.cells, isEmpty);
      expect(empty.upViewer, isNotNull);
      expect(empty.poseCount, 3);

      final nonFinite = analyzeCoverage(
        points: <vm.Vector3>[
          vm.Vector3(double.nan, 0, 0),
          vm.Vector3(0, double.infinity, 0),
          vm.Vector3(0, 0, double.negativeInfinity),
        ],
        poses: poses,
        gravityViewer: gDown,
      );
      expect(nonFinite.available, isFalse);
      expect(nonFinite.reason, contains('点云'));
      expect(nonFinite.cells, isEmpty);
      expect(nonFinite.totalPointCount, 0);
      expect(nonFinite.ignoredPointCount, 3);
      expect(nonFinite.upViewer, isNotNull);
      expect(nonFinite.poseCount, 3);
    });
  });

  // -------------------------------------------------------------------------
  // 2. Gravity-horizontal basis and grid geometry.
  // -------------------------------------------------------------------------
  group('gravity-horizontal basis & grid geometry', () {
    test(
      'z-up gravity → up=(0,0,1), axisU=(1,0,0), axisV=(0,1,0), centres on baseline',
      () {
        final points = dense3x3();
        final poses = twoVisits();
        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(r.available, isTrue);
        expect(r.reason, isEmpty);
        expect(r.upViewer!.x, closeTo(0, 1e-12));
        expect(r.upViewer!.y, closeTo(0, 1e-12));
        expect(r.upViewer!.z, closeTo(1, 1e-12));
        final first = r.cells.first;
        expect(first.axisU.x, closeTo(1, 1e-12));
        expect(first.axisU.y, closeTo(0, 1e-12));
        expect(first.axisU.z, closeTo(0, 1e-12));
        expect(first.axisV.x, closeTo(0, 1e-12));
        expect(first.axisV.y, closeTo(1, 1e-12));
        expect(first.axisV.z, closeTo(0, 1e-12));
        expect(r.baselineHeight, closeTo(0, 1e-12));
        expectValidBasis(r, gDown);

        // Cell (ix, iy) centre in viewer coords = ((ix+0.5), (iy+0.5), baseline).
        for (final c in r.cells) {
          expect(c.center.x, closeTo((c.ix + 0.5) * r.cellMeters, 1e-9));
          expect(c.center.y, closeTo((c.iy + 0.5) * r.cellMeters, 1e-9));
          expect(c.center.z, closeTo(r.baselineHeight, 1e-9));
          expect(c.halfExtent, closeTo(0.5, 1e-12));
        }
        final occupied = r.cells.where((c) => c.pointCount > 0).toList();
        expect(occupied, hasLength(9));
        expect(occupied.map((c) => '${c.ix},${c.iy}').toSet(), {
          '0,0', '1,0', '2,0', //
          '0,1', '1,1', '2,1', //
          '0,2', '1,2', '2,2', //
        });
        expect(occupied.every((c) => c.pointCount == 200), isTrue);
        expect(r.sufficientCount, 9);
      },
    );

    test(
      'baselineHeight is the P10 of point heights; height stats span the full column',
      () {
        // 1000 raw points in cell (0,0): 100 at each height 0..9 m.
        final points = <vm.Vector3>[];
        for (var h = 0; h < 10; h++) {
          for (var k = 0; k < 100; k++) {
            points.add(vm.Vector3(0.5, 0.5, h.toDouble()));
          }
        }
        final r = analyzeCoverage(
          points: points,
          // Pose (1.5, 1.5, 1.5): √2 m horizontally from the column centre.
          poses: twoVisits(),
          gravityViewer: gDown,
        );
        expect(r.available, isTrue);
        // P10 index = round((1000 - 1) × 0.10) = 100 → the 101st smallest
        // height = 1.0.
        expect(r.baselineHeight, closeTo(1.0, 1e-12));
        final c = r.cells.firstWhere((cell) => cell.ix == 0 && cell.iy == 0);
        expect(c.pointCount, 1000);
        expect(c.minHeight, closeTo(0.0, 1e-12));
        expect(c.maxHeight, closeTo(9.0, 1e-12));
        expect(c.meanHeight, closeTo(4.5, 1e-12));
        // Centre drawn on the baseline plane, not at the column mid-height.
        expect(c.center.z, closeTo(1.0, 1e-12));
        // One isolated column (no occupied neighbour) → weak; never a
        // completion claim.
        expect(c.coverage, CoverageClass.weak);
        expect(c.neighborMedianCount, 0.0);
      },
    );

    test(
      'tilted gravity: orthonormal right-handed basis, P10 baseline along up, grid indices in the basis',
      () {
        // |g| = 5 → up = (-0.6, 0, 0.8): neither viewer-Z nor viewer-X.
        final g = vm.Vector3(3, 0, -4);
        // Probe with a trivial cloud just to learn the deterministic basis.
        final probe = analyzeCoverage(
          points: <vm.Vector3>[
            vm.Vector3(0, 0, 0),
            vm.Vector3(0.2, 0.2, 0),
            vm.Vector3(0.5, 0.5, 0),
          ],
          poses: <CoveragePose>[poseAt(0.2, 0.2, 0), poseAt(0.2, 0.2, 1)],
          gravityViewer: g,
        );
        expect(probe.available, isTrue);
        final up = probe.upViewer!;
        final axisU = probe.cells.first.axisU;
        final axisV = probe.cells.first.axisV;
        expect(up.x, closeTo(-0.6, 1e-9));
        expect(up.y, closeTo(0, 1e-9));
        expect(up.z, closeTo(0.8, 1e-9));

        // 3×3 dense block lying on the tilted "floor" plane at height 0.7 m.
        const floorHeight = 0.7;
        final points = <vm.Vector3>[];
        for (var iy = 0; iy < 3; iy++) {
          for (var ix = 0; ix < 3; ix++) {
            for (var k = 0; k < 150; k++) {
              final du = ((k % 20) - 9.5) * 0.02;
              final dv = (((k ~/ 20) % 20) - 9.5) * 0.02;
              final u = ix + 0.5 + du;
              final v = iy + 0.5 + dv;
              points.add(axisU * u + axisV * v + up * floorHeight);
            }
          }
        }
        // Two visits, 1.5 m above the floor at (u, v) = (1.5, 1.5).
        final poses = <CoveragePose>[
          for (final t in const <double>[0, 0.5, 1.0, 10.0, 10.5, 11.0])
            CoveragePose(
              position: axisU * 1.5 + axisV * 1.5 + up * 2.2,
              time: t,
            ),
        ];

        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: g,
        );
        expect(r.available, isTrue);
        expect(r.upViewer!.x, closeTo(-0.6, 1e-9));
        expect(r.upViewer!.y, closeTo(0, 1e-9));
        expect(r.upViewer!.z, closeTo(0.8, 1e-9));
        expectValidBasis(r, g);
        expect(r.baselineHeight, closeTo(floorHeight, 1e-9));
        // Basis is shared/deterministic across the two calls.
        expect(r.cells.first.axisU.x, closeTo(axisU.x, 1e-12));
        expect(r.cells.first.axisV.y, closeTo(axisV.y, 1e-12));

        final occupied = r.cells.where((c) => c.pointCount > 0).toList();
        expect(occupied, hasLength(9));
        expect(occupied.map((c) => '${c.ix},${c.iy}').toSet(), {
          '0,0', '1,0', '2,0', //
          '0,1', '1,1', '2,1', //
          '0,2', '1,2', '2,2', //
        });
        for (final c in occupied) {
          expect(c.pointCount, 150);
          expect(c.center.dot(up), closeTo(floorHeight, 1e-9));
          final rel = c.center - up * floorHeight;
          expect(rel.dot(axisU), closeTo((c.ix + 0.5) * r.cellMeters, 1e-9));
          expect(rel.dot(axisV), closeTo((c.iy + 0.5) * r.cellMeters, 1e-9));
        }
        // The geometry is identical in the basis: R_eval clamps to 3 m and all
        // nine dense supported cells (two passes) are sufficient.
        expect(r.evaluationRangeMeters, 3.0);
        expect(r.sufficientCount, 9);
      },
    );

    test(
      'up nearly parallel to viewer +X still yields a valid horizontal basis',
      () {
        // Gravity pointing down along -X → up = +X → the helper switches to +Y.
        final g = vm.Vector3(-9.81, 0, 0);
        final probe = analyzeCoverage(
          points: <vm.Vector3>[vm.Vector3(0, 0, 0), vm.Vector3(0, 1, 0)],
          poses: <CoveragePose>[
            CoveragePose(position: vm.Vector3(0, 0, 0), time: 0),
            CoveragePose(position: vm.Vector3(0, 0, 1), time: 1),
          ],
          gravityViewer: g,
        );
        expect(probe.available, isTrue);
        final up = probe.upViewer!;
        final axisU = probe.cells.first.axisU;
        final axisV = probe.cells.first.axisV;
        expect(up.x, closeTo(1, 1e-12));
        expect(up.y, closeTo(0, 1e-12));
        expect(up.z, closeTo(0, 1e-12));

        final points = <vm.Vector3>[];
        for (var iy = 0; iy < 2; iy++) {
          for (var ix = 0; ix < 2; ix++) {
            for (var k = 0; k < 150; k++) {
              final du = ((k % 20) - 9.5) * 0.02;
              final dv = (((k ~/ 20) % 20) - 9.5) * 0.02;
              points.add(
                axisU * (ix + 0.5 + du) + axisV * (iy + 0.5 + dv) + up * 0.5,
              );
            }
          }
        }
        final poses = <CoveragePose>[
          for (final t in const <double>[0, 0.5, 10.0, 10.5])
            CoveragePose(
              position: axisU * 1.0 + axisV * 1.0 + up * 1.8,
              time: t,
            ),
        ];
        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: g,
        );
        expect(r.available, isTrue);
        expect(r.upViewer!.x, closeTo(1, 1e-12));
        expectValidBasis(r, g);
        expect(r.baselineHeight, closeTo(0.5, 1e-9));
        final occupied = r.cells.where((c) => c.pointCount > 0).toList();
        expect(occupied, hasLength(4));
        for (final c in occupied) {
          expect(c.pointCount, 150);
          expect(c.center.dot(up), closeTo(0.5, 1e-9));
        }
      },
    );
  });

  // -------------------------------------------------------------------------
  // 3. Classification on a synthetic floor scan.
  // -------------------------------------------------------------------------
  group('classification on synthetic floor scan', () {
    test(
      'four classes: dense multi-pass, far dense, nearby gap, far gap; open space never enumerated',
      () {
        final s = floorScenario();
        final r = analyzeCoverage(
          points: s.points,
          poses: s.poses,
          gravityViewer: gDown,
        );
        expect(r.available, isTrue);
        expect(r.reason, isEmpty);
        expect(r.cellMeters, 1.0);
        expect(
          r.evaluationRangeMeters,
          3.0,
        ); // P95 near → clamped to lower bound
        expect(r.baselineHeight, 0.0);
        expect(r.poseCount, 60);
        expect(r.trajectoryPassCount, 2);
        expect(r.totalPointCount, 15600);
        expect(r.ignoredPointCount, 0);
        expect(r.candidateCellCount, 160);
        expect(r.cells, hasLength(160));
        expect(r.cellsTruncated, isFalse);
        expect(r.sufficientCount, 100);
        expect(r.weakCount, 4);
        expect(r.noEvidenceCount, 44);
        expect(r.unknownCount, 12);
        expect(
          r.sufficientCount + r.weakCount + r.noEvidenceCount + r.unknownCount,
          r.cells.length,
        );

        final cells = byCoord(r);
        expect(cells, hasLength(160));

        // Dense block near the trajectory, crossed twice → sufficient.
        for (final coord in const <String>[
          '0,0',
          '4,4',
          '9,9',
          '5,5',
          '9,0',
          '0,9',
        ]) {
          final c = cells[coord]!;
          expect(c.coverage, CoverageClass.sufficient, reason: coord);
          expect(c.pointCount, 150, reason: coord);
          expect(c.passCount, 2, reason: coord);
          expect(c.neighborMedianCount, 150.0, reason: coord);
          expect(
            c.nearestPoseHorizontalDistance,
            lessThanOrEqualTo(0.6 * r.evaluationRangeMeters + 1e-9),
            reason: coord,
          );
          expect(c.minHeight, closeTo(0, 1e-12));
          expect(c.maxHeight, closeTo(0, 1e-12));
          expect(c.meanHeight, closeTo(0, 1e-12));
          expect(
            c.nearestPoseDistance,
            greaterThanOrEqualTo(c.nearestPoseHorizontalDistance),
          );
          expect(c.center.z, closeTo(r.baselineHeight, 1e-9));
        }

        // Far dense island: 150 raw points and 3 dense neighbours, but no pose
        // within R_eval → weak (never sufficient, never "unscanned").
        for (final coord in const <String>[
          '15,15',
          '16,15',
          '15,16',
          '16,16',
        ]) {
          final c = cells[coord]!;
          expect(c.coverage, CoverageClass.weak, reason: coord);
          expect(c.pointCount, 150, reason: coord);
          expect(c.passCount, 0, reason: coord);
          expect(c.neighborMedianCount, 150.0, reason: coord);
          expect(
            c.nearestPoseHorizontalDistance,
            greaterThan(r.evaluationRangeMeters),
            reason: coord,
          );
        }

        // Red: empty cell adjacent to the dense block AND within R_eval.
        for (final coord in const <String>[
          '-1,2',
          '10,2',
          '-1,-1',
          '10,-1',
          '-1,10',
          '10,10',
        ]) {
          final c = cells[coord]!;
          expect(c.coverage, CoverageClass.noEvidence, reason: coord);
          expect(c.pointCount, 0, reason: coord);
          expect(c.passCount, greaterThanOrEqualTo(1), reason: coord);
          expect(c.minHeight, isNull, reason: coord);
          expect(c.maxHeight, isNull, reason: coord);
          expect(c.meanHeight, isNull, reason: coord);
          expect(
            c.nearestPoseHorizontalDistance,
            lessThanOrEqualTo(r.evaluationRangeMeters + 1e-9),
            reason: coord,
          );
          expect(
            hasOccupiedNeighbour(cells, c.ix, c.iy),
            isTrue,
            reason: coord,
          );
        }

        // Grey: empty cell adjacent to the far island, no pose within R_eval.
        for (final coord in const <String>[
          '14,15',
          '14,16',
          '15,14',
          '16,17',
          '17,17',
        ]) {
          final c = cells[coord]!;
          expect(c.coverage, CoverageClass.unknown, reason: coord);
          expect(c.pointCount, 0, reason: coord);
          expect(c.passCount, 0, reason: coord);
          expect(
            c.nearestPoseHorizontalDistance,
            greaterThan(r.evaluationRangeMeters),
            reason: coord,
          );
          expect(
            hasOccupiedNeighbour(cells, c.ix, c.iy),
            isTrue,
            reason: coord,
          );
        }

        // Open space is NOT enumerated, even when it is within R_eval of a pose:
        // (11,10) is 2.55 m from pose (9,10) but not adjacent to any occupied cell.
        for (final coord in const <String>[
          '11,10',
          '10,11',
          '12,12',
          '13,15',
          '-3,0',
          '20,20',
        ]) {
          expect(cells.containsKey(coord), isFalse, reason: coord);
        }

        // Invariants over the complete candidate list.
        for (final c in r.cells) {
          final coord = '${c.ix},${c.iy}';
          final occupied = c.pointCount > 0;
          switch (c.coverage) {
            case CoverageClass.sufficient:
            case CoverageClass.weak:
              expect(occupied, isTrue, reason: coord);
              expect(c.minHeight, isNotNull, reason: coord);
              expect(c.maxHeight, isNotNull, reason: coord);
              expect(c.meanHeight, isNotNull, reason: coord);
            case CoverageClass.noEvidence:
              expect(occupied, isFalse, reason: coord);
              expect(c.passCount, greaterThan(0), reason: coord);
              expect(
                c.nearestPoseHorizontalDistance,
                lessThanOrEqualTo(r.evaluationRangeMeters + 1e-9),
                reason: coord,
              );
              expect(
                hasOccupiedNeighbour(cells, c.ix, c.iy),
                isTrue,
                reason: coord,
              );
            case CoverageClass.unknown:
              expect(occupied, isFalse, reason: coord);
              expect(c.passCount, 0, reason: coord);
              expect(
                c.nearestPoseHorizontalDistance,
                greaterThan(r.evaluationRangeMeters),
                reason: coord,
              );
              expect(
                hasOccupiedNeighbour(cells, c.ix, c.iy),
                isTrue,
                reason: coord,
              );
          }
          // Grid geometry applies to every emitted cell (occupied or empty).
          expect(c.center.z, closeTo(r.baselineHeight, 1e-9), reason: coord);
          expect(c.halfExtent, closeTo(0.5, 1e-12), reason: coord);
          if (!occupied) {
            expect(c.neighborMedianCount, greaterThan(0), reason: coord);
          }
        }
        // Empty ring cells still report their occupied neighbours' median.
        expect(cells['-1,2']!.neighborMedianCount, 150.0);
        expect(cells['14,15']!.neighborMedianCount, 150.0);
        // An empty cell with exactly one occupied neighbour: (10,0) touches (9,0).
        expect(cells['10,0']!.coverage, CoverageClass.noEvidence);
        expect(cells['10,0']!.neighborMedianCount, 150.0);
      },
    );
  });

  // -------------------------------------------------------------------------
  // 4. Pass counting and data-driven R_eval.
  // -------------------------------------------------------------------------
  group('pass counting & data-driven evaluation range', () {
    test('single pass vs two visits > passGapSeconds vs continuous loop', () {
      final points = dense3x3();
      final single = analyzeCoverage(
        points: points,
        poses: posesAt(const <double>[0, 0.5, 1.0, 1.5]),
        gravityViewer: gDown,
      );
      final twoVisitsResult = analyzeCoverage(
        points: points,
        poses: posesAt(const <double>[0, 0.5, 1.0, 6.0, 6.5, 7.0]),
        gravityViewer: gDown,
      );
      final loop = analyzeCoverage(
        points: points,
        poses: posesAt([for (var i = 0; i <= 20; i++) i * 0.5]),
        gravityViewer: gDown,
      );

      CoverageCell centre(CoverageResult r) =>
          r.cells.firstWhere((c) => c.ix == 1 && c.iy == 1);

      expect(single.trajectoryPassCount, 1);
      expect(centre(single).passCount, 1);
      expect(centre(single).coverage, CoverageClass.weak);
      expect(single.sufficientCount, 0);
      expect(single.weakCount, 9);

      expect(twoVisitsResult.trajectoryPassCount, 2);
      expect(centre(twoVisitsResult).passCount, 2);
      expect(centre(twoVisitsResult).coverage, CoverageClass.sufficient);
      expect(twoVisitsResult.sufficientCount, 9);

      expect(loop.trajectoryPassCount, 1);
      expect(centre(loop).passCount, 1);
      expect(centre(loop).coverage, CoverageClass.weak);
      expect(loop.sufficientCount, 0);

      for (final r in [single, twoVisitsResult, loop]) {
        expect(r.evaluationRangeMeters, closeTo(3.0, 1e-9));
        expect(r.cells.where((c) => c.pointCount > 0), hasLength(9));
      }
    });

    test(
      'pass boundary is strict (gap == passGapSeconds is one pass, +0.01 s splits)',
      () {
        final points = dense3x3();

        // Pass 1 ends at t = 1.0, pass 2 starts at t = 4.0 → gap exactly 3.0 s.
        final exact = analyzeCoverage(
          points: points,
          poses: posesAt(const <double>[0, 0.5, 1.0, 4.0, 4.5, 5.0]),
          gravityViewer: gDown,
        );
        expect(exact.trajectoryPassCount, 1);
        expect(
          exact.cells.firstWhere((c) => c.ix == 1 && c.iy == 1).passCount,
          1,
        );
        expect(exact.sufficientCount, 0);

        final over = analyzeCoverage(
          points: points,
          poses: posesAt(const <double>[0, 0.5, 1.0, 4.01, 4.5, 5.0]),
          gravityViewer: gDown,
        );
        expect(over.trajectoryPassCount, 2);
        expect(
          over.cells.firstWhere((c) => c.ix == 1 && c.iy == 1).passCount,
          2,
        );
        expect(over.sufficientCount, 9);
      },
    );

    test(
      'a second visit that stays far away does not add a pass for the block',
      () {
        final points = dense3x3();
        final poses = <CoveragePose>[
          ...posesAt(const <double>[0, 0.5, 1.0]),
          // Second pass 40 m away: time gap > 3 s, but no pose within R_eval.
          for (final t in const <double>[10.0, 10.5, 11.0])
            CoveragePose(position: vm.Vector3(30, 30, 1.5), time: t),
        ];
        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(r.available, isTrue);
        expect(r.trajectoryPassCount, 2);
        expect(r.evaluationRangeMeters, closeTo(3.0, 1e-9));
        final centre = r.cells.firstWhere((c) => c.ix == 1 && c.iy == 1);
        expect(centre.passCount, 1);
        expect(centre.coverage, CoverageClass.weak);
        expect(r.sufficientCount, 0);
      },
    );

    test(
      'R_eval is the P95 of point→nearest-pose horizontal distance, clamped to [3, 25] m',
      () {
        final nearPoints = denseBlock(0, 2, 0, 2, count: 150);
        final farPoints = denseBlock(6, 8, 6, 8, count: 150);
        final poses = twoVisits();

        double independentP95(List<vm.Vector3> pts) {
          final ds = <double>[
            for (final p in pts)
              math.sqrt((p.x - 1.5) * (p.x - 1.5) + (p.y - 1.5) * (p.y - 1.5)),
          ]..sort();
          return ds[((ds.length - 1) * 0.95).round()];
        }

        final nearP95 = independentP95(nearPoints);
        final farP95 = independentP95(farPoints);
        final near = analyzeCoverage(
          points: nearPoints,
          poses: poses,
          gravityViewer: gDown,
        );
        final far = analyzeCoverage(
          points: farPoints,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(near.available, isTrue);
        expect(far.available, isTrue);
        expect(nearP95, lessThan(3.0));
        expect(
          near.evaluationRangeMeters,
          3.0,
        ); // clamped up to the lower bound
        expect(farP95, greaterThan(3.0));
        expect(farP95, lessThan(25.0));
        expect(far.evaluationRangeMeters, closeTo(farP95, 1e-6));
        expect(
          far.evaluationRangeMeters,
          greaterThan(near.evaluationRangeMeters),
        );

        // Same 3×3 dense shape near the pose → all sufficient.
        expect(near.sufficientCount, 9);

        // Moved 6 m away: R_eval grew with the data (≈ P95), every occupied
        // cell is now far relative to the near limit → weak even though dense
        // and crossed twice.
        final farOccupied = far.cells.where((c) => c.pointCount > 0).toList();
        expect(farOccupied, hasLength(9));
        final nearLimit = 0.6 * far.evaluationRangeMeters;
        for (final c in farOccupied) {
          expect(c.coverage, CoverageClass.weak);
          expect(c.pointCount, 150);
          expect(
            c.nearestPoseHorizontalDistance,
            greaterThan(nearLimit),
            reason: '${c.ix},${c.iy}',
          );
        }
        expect(far.sufficientCount, 0);
        // The cell nearest to the trajectory is inside R_eval → both visits count.
        final nearestCell = farOccupied.firstWhere(
          (c) => c.ix == 6 && c.iy == 6,
        );
        expect(nearestCell.passCount, 2);
        expect(
          nearestCell.nearestPoseHorizontalDistance,
          closeTo(math.sqrt(50), 1e-9),
        );

        // Upper clamp: a block ~55 m away pushes the P95 far beyond 25 m, so
        // R_eval saturates at the configured 25 m ceiling.
        final veryFar = analyzeCoverage(
          points: denseBlock(40, 42, 40, 42, count: 150),
          poses: poses,
          gravityViewer: gDown,
        );
        expect(veryFar.available, isTrue);
        expect(veryFar.evaluationRangeMeters, 25.0);
        expect(veryFar.cells.where((c) => c.pointCount > 0), hasLength(9));
        expect(veryFar.sufficientCount, 0);
        for (final c in veryFar.cells.where((c) => c.pointCount > 0)) {
          expect(c.coverage, CoverageClass.weak);
          expect(c.nearestPoseHorizontalDistance, greaterThan(25.0));
          expect(c.passCount, 0);
        }
      },
    );

    test(
      'a larger evaluationRangeSampleCount does not change R_eval for a small cloud',
      () {
        final points = dense3x3();
        final poses = twoVisits();
        final a = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
          config: const CoverageConfig(evaluationRangeSampleCount: 500),
        );
        final b = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        // P95 is clamped to 3.0 for this cloud either way; both stay available.
        expect(a.available, isTrue);
        expect(
          a.evaluationRangeMeters,
          closeTo(b.evaluationRangeMeters, 1e-12),
        );
        expect(a.cells, hasLength(b.cells.length));
      },
    );
  });

  // -------------------------------------------------------------------------
  // 5. Full raw points, immutability, local support.
  // -------------------------------------------------------------------------
  group('raw points, immutability & local support', () {
    test(
      'counts every raw point (no dedupe/voxel) and does not mutate inputs',
      () {
        final points = denseBlock(0, 2, 0, 2, count: 500); // 9 × 500 = 4500
        final poses = <CoveragePose>[
          poseAt(1.5, 1.5, 0),
          poseAt(1.5, 1.5, 0.5),
          poseAt(1.5, 1.5, 10),
          poseAt(1.5, 1.5, 10.5),
        ];
        final pointSnapshot = [for (final p in points) '${p.x},${p.y},${p.z}'];
        final poseSnapshot = [
          for (final p in poses)
            '${p.position.x},${p.position.y},${p.position.z},${p.time}',
        ];
        expect(points, hasLength(4500));
        expect(poses, hasLength(4));

        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(r.available, isTrue);
        expect(r.totalPointCount, 4500);
        expect(r.ignoredPointCount, 0);
        final occupied = r.cells.where((c) => c.pointCount > 0).toList();
        expect(occupied, hasLength(9));
        for (final c in occupied) {
          // 500 raw points per column, including the repeated positions the
          // generator produces beyond 400 — nothing is deduped or voxelised.
          expect(c.pointCount, 500);
          expect(c.coverage, CoverageClass.sufficient);
        }
        expect(r.sufficientCount, 9);
        expect(
          occupied.fold<int>(0, (sum, c) => sum + c.pointCount),
          points.length,
        );

        // Inputs are untouched: same length, same order, same values, no
        // points removed, no vectors moved.
        expect(points, hasLength(4500));
        expect([for (final p in points) '${p.x},${p.y},${p.z}'], pointSnapshot);
        // The analyzer only reads its inputs: unmodifiable lists work too and
        // produce exactly the same result.
        final unmodifiable = analyzeCoverage(
          points: List<vm.Vector3>.unmodifiable(points),
          poses: List<CoveragePose>.unmodifiable(poses),
          gravityViewer: gDown,
        );
        expect(signature(unmodifiable), signature(r));
        expect(poses, hasLength(4));
        expect([
          for (final p in poses)
            '${p.position.x},${p.position.y},${p.position.z},${p.time}',
        ], poseSnapshot);
      },
    );

    test(
      'unsorted pose input is sorted internally without mutating the caller list',
      () {
        final points = dense3x3();
        final unsorted = <CoveragePose>[
          poseAt(1.5, 1.5, 10.0),
          poseAt(1.5, 1.5, 0.0),
          poseAt(1.5, 1.5, 10.5),
          poseAt(1.5, 1.5, 0.5),
        ];
        final before = [for (final p in unsorted) p.time];
        final r = analyzeCoverage(
          points: points,
          poses: unsorted,
          gravityViewer: gDown,
        );
        expect([for (final p in unsorted) p.time], before);
        expect(r.trajectoryPassCount, 2);
        expect(r.sufficientCount, 9);
        expect(r.cells.firstWhere((c) => c.ix == 1 && c.iy == 1).passCount, 2);
        // Ties keep input order and stay in one pass.
        final tied = <CoveragePose>[
          poseAt(1.5, 1.5, 0.5),
          poseAt(1.5, 1.5, 0.5),
          poseAt(1.5, 1.5, 0.5),
          poseAt(1.5, 1.5, 0.5),
        ];
        final tr = analyzeCoverage(
          points: dense3x3(),
          poses: tied,
          gravityViewer: gDown,
        );
        expect(tr.trajectoryPassCount, 1);
        expect(tr.cells.firstWhere((c) => c.ix == 1 && c.iy == 1).passCount, 1);
      },
    );

    test(
      'non-finite points/poses and absurd outliers are skipped without crashing',
      () {
        final points = <vm.Vector3>[
          ...denseBlock(0, 2, 0, 2, count: 200), // 1800 finite points
          vm.Vector3(double.nan, 0, 0),
          vm.Vector3(0, double.infinity, 0),
          vm.Vector3(0, 0, double.negativeInfinity),
          vm.Vector3(1e12, 0, 0), // far beyond the internal cell-index range
        ];
        final poses = <CoveragePose>[
          ...posesAt(const <double>[0, 0.5, 10.0, 10.5]),
          CoveragePose(position: vm.Vector3(double.nan, 0, 0), time: 1),
          CoveragePose(position: vm.Vector3(1, 1, 1), time: double.nan),
        ];
        final r = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(r.available, isTrue);
        expect(r.totalPointCount, 1800);
        expect(r.ignoredPointCount, 4);
        expect(r.poseCount, 4);
        expect(r.trajectoryPassCount, 2);
        expect(r.sufficientCount, 9);
        expect(r.cells.where((c) => c.pointCount > 0), hasLength(9));
        // The outlier never produced a cell near u ≈ 1e12.
        expect(
          r.cells.every((c) => c.ix.abs() < 100 && c.iy.abs() < 100),
          isTrue,
        );
      },
    );

    test(
      'isolated dense cell is weak by local support; support rules are tunable',
      () {
        // --- Isolated dense cell: 150 raw points, 2 passes, close to pose, but
        // all 8 neighbours are empty → median 0 → weak despite the density.
        final isolated = denseCell(0, 0, count: 150);
        final isolatedPoses =
            twoVisits(); // pose (1.5, 1.5) is √2 m from (0.5, 0.5)
        final base = analyzeCoverage(
          points: isolated,
          poses: isolatedPoses,
          gravityViewer: gDown,
        );
        final iso = base.cells.firstWhere((c) => c.ix == 0 && c.iy == 0);
        expect(iso.pointCount, 150);
        expect(iso.passCount, 2);
        expect(iso.nearestPoseHorizontalDistance, closeTo(math.sqrt(2), 1e-9));
        expect(iso.neighborMedianCount, 0.0);
        expect(iso.coverage, CoverageClass.weak);
        expect(base.sufficientCount, 0);
        expect(base.weakCount, 1);

        // Disabling the isolation guard explicitly turns the very same cell green.
        final unguarded = analyzeCoverage(
          points: isolated,
          poses: isolatedPoses,
          gravityViewer: gDown,
          config: const CoverageConfig(
            weakPointCount: 0,
            minNeighborSupportFraction: 0,
          ),
        );
        expect(
          unguarded.cells.firstWhere((c) => c.ix == 0 && c.iy == 0).coverage,
          CoverageClass.sufficient,
        );

        // --- Two adjacent dense cells support each other: median = 150.
        final pair = <vm.Vector3>[
          ...denseCell(5, 0, count: 150),
          ...denseCell(6, 0, count: 150),
        ];
        final pairPoses = <CoveragePose>[
          for (final t in const <double>[0, 0.5, 10.0, 10.5])
            poseAt(6.0, 0.5, t),
        ];
        final pairDefault = analyzeCoverage(
          points: pair,
          poses: pairPoses,
          gravityViewer: gDown,
        );
        expect(pairDefault.sufficientCount, 2);
        expect(
          pairDefault.cells
              .firstWhere((c) => c.ix == 5 && c.iy == 0)
              .neighborMedianCount,
          150.0,
        );
        // A high absolute support floor vetoes both cells.
        final pairStrict = analyzeCoverage(
          points: pair,
          poses: pairPoses,
          gravityViewer: gDown,
          config: const CoverageConfig(weakPointCount: 200),
        );
        expect(pairStrict.sufficientCount, 0);
        expect(pairStrict.weakCount, 2);
        expect(
          pairStrict.cells.firstWhere((c) => c.ix == 5 && c.iy == 0).coverage,
          CoverageClass.weak,
        );

        // --- Mixed block: dense (0,0) with 150 pts surrounded by 30-pt cells.
        // Neighbour median = 30; default floor max(12, 30) = 30 → sufficient.
        final mixed = <vm.Vector3>[
          ...denseCell(0, 0, count: 150),
          ...denseCell(1, 0, count: 30),
          ...denseCell(0, 1, count: 30),
          ...denseCell(1, 1, count: 30),
        ];
        final mixedPoses = twoVisits();
        final mixedDefault = analyzeCoverage(
          points: mixed,
          poses: mixedPoses,
          gravityViewer: gDown,
        );
        final dense = mixedDefault.cells.firstWhere(
          (c) => c.ix == 0 && c.iy == 0,
        );
        expect(dense.pointCount, 150);
        expect(dense.neighborMedianCount, 30.0);
        expect(dense.coverage, CoverageClass.sufficient);
        expect(mixedDefault.sufficientCount, 1);
        expect(mixedDefault.weakCount, 3); // the three 30-pt cells are sparse

        final mixedRelative = analyzeCoverage(
          points: mixed,
          poses: mixedPoses,
          gravityViewer: gDown,
          config: const CoverageConfig(minNeighborSupportFraction: 0.5),
        );
        expect(
          mixedRelative.cells
              .firstWhere((c) => c.ix == 0 && c.iy == 0)
              .coverage,
          CoverageClass.weak,
        );
        expect(mixedRelative.sufficientCount, 0);

        final mixedAbsFloor = analyzeCoverage(
          points: mixed,
          poses: mixedPoses,
          gravityViewer: gDown,
          config: const CoverageConfig(weakPointCount: 100),
        );
        expect(
          mixedAbsFloor.cells
              .firstWhere((c) => c.ix == 0 && c.iy == 0)
              .coverage,
          CoverageClass.weak,
        );
        expect(mixedAbsFloor.sufficientCount, 0);
      },
    );
  });

  // -------------------------------------------------------------------------
  // 6. Config tunables.
  // -------------------------------------------------------------------------
  group('config tunables', () {
    test('cellMeters re-bins the same raw points into coarser columns', () {
      final points = denseBlock(0, 2, 0, 2, count: 200); // 9 cells, 1800 pts
      final poses = twoVisits();
      final fine = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
      );
      final coarse = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
        config: const CoverageConfig(cellMeters: 2.0),
      );
      expect(fine.cellMeters, 1.0);
      expect(coarse.cellMeters, 2.0);
      expect(fine.sufficientCount, 9);

      final fineOccupied = fine.cells.where((c) => c.pointCount > 0).toList();
      final coarseOccupied = coarse.cells
          .where((c) => c.pointCount > 0)
          .toList();
      expect(fineOccupied, hasLength(9));
      expect(coarseOccupied, hasLength(4)); // 3×3 1 m cells → 2×2 2 m cells
      expect(coarseOccupied.map((c) => '${c.ix},${c.iy}').toSet(), {
        '0,0',
        '1,0',
        '0,1',
        '1,1',
      });
      expect(coarseOccupied.every((c) => c.halfExtent == 1.0), isTrue);
      expect(
        {for (final c in coarseOccupied) '${c.ix},${c.iy}': c.pointCount},
        {'0,0': 800, '1,0': 400, '0,1': 400, '1,1': 200},
      );
      expect(coarseOccupied.fold<int>(0, (sum, c) => sum + c.pointCount), 1800);
      expect(fine.totalPointCount, coarse.totalPointCount);
      // R_eval only depends on points/poses, not on the grid size.
      expect(
        coarse.evaluationRangeMeters,
        closeTo(fine.evaluationRangeMeters, 1e-12),
      );
      expect(coarse.cells.length, lessThan(fine.cells.length));

      // The 2 m cell centred at (3,3) is 2.12 m from pose (1.5,1.5) > 1.8 m
      // near limit → weak; the one at (1,1) is 0.71 m → sufficient.
      expect(
        coarseOccupied.firstWhere((c) => c.ix == 0 && c.iy == 0).coverage,
        CoverageClass.sufficient,
      );
      expect(
        coarseOccupied.firstWhere((c) => c.ix == 1 && c.iy == 1).coverage,
        CoverageClass.weak,
      );
    });

    test(
      'sufficientPointCount changes sufficient vs weak without changing raw counts',
      () {
        final points = denseBlock(0, 2, 0, 2, count: 200);
        final poses = twoVisits();
        final base = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        final strict = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
          config: const CoverageConfig(sufficientPointCount: 250),
        );
        final loose = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
          config: const CoverageConfig(sufficientPointCount: 100),
        );
        expect(base.sufficientCount, 9);
        expect(strict.sufficientCount, 0);
        expect(strict.weakCount, 9);
        expect(loose.sufficientCount, 9);
        final strictOccupied = strict.cells
            .where((c) => c.pointCount > 0)
            .toList();
        expect(strictOccupied, hasLength(9));
        for (final c in strictOccupied) {
          expect(c.pointCount, 200); // raw evidence unchanged
          expect(c.passCount, 2);
          expect(c.coverage, CoverageClass.weak);
        }
        expect(
          strict.evaluationRangeMeters,
          closeTo(base.evaluationRangeMeters, 1e-12),
        );
      },
    );

    test('passGapSeconds changes passCount and therefore the class', () {
      final points = dense3x3();
      // Two visits with a 5 s gap.
      final poses = posesAt(const <double>[0, 0.5, 1.0, 6.0, 6.5, 7.0]);
      final defaultGap = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
      );
      final wideGap = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
        config: const CoverageConfig(passGapSeconds: 6.0),
      );
      final narrowGap = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
        config: const CoverageConfig(passGapSeconds: 4.0),
      );
      expect(defaultGap.trajectoryPassCount, 2);
      expect(narrowGap.trajectoryPassCount, 2);
      expect(wideGap.trajectoryPassCount, 1);
      int centrePasses(CoverageResult r) =>
          r.cells.firstWhere((c) => c.ix == 1 && c.iy == 1).passCount;
      expect(centrePasses(defaultGap), 2);
      expect(centrePasses(narrowGap), 2);
      expect(centrePasses(wideGap), 1);
      expect(defaultGap.sufficientCount, 9);
      expect(narrowGap.sufficientCount, 9);
      expect(wideGap.sufficientCount, 0);
      expect(wideGap.weakCount, 9);
      expect(wideGap.evaluationRangeMeters, closeTo(3.0, 1e-9));
    });

    test(
      'nearRangeFraction tunes the proximity requirement for sufficient',
      () {
        final points = denseBlock(0, 2, 0, 2, count: 200);
        final poses = twoVisits(); // at (1.5, 1.5)
        final base = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        // R_eval = 3.0 → near limit 0.4 × 3.0 = 1.2 m. Cell centres are at 0 m
        // (centre), 1.0 m (edge-mid cells) and 1.41 m (corners) from the pose.
        final tight = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
          config: const CoverageConfig(nearRangeFraction: 0.4),
        );
        expect(base.sufficientCount, 9);
        expect(tight.sufficientCount, 5);
        expect(tight.weakCount, 4);
        final cells = byCoord(tight);
        expect(cells['1,1']!.coverage, CoverageClass.sufficient);
        for (final coord in const <String>['1,0', '0,1', '2,1', '1,2']) {
          expect(
            cells[coord]!.coverage,
            CoverageClass.sufficient,
            reason: coord,
          );
          expect(
            cells[coord]!.nearestPoseHorizontalDistance,
            closeTo(1.0, 1e-9),
          );
        }
        for (final coord in const <String>['0,0', '2,0', '0,2', '2,2']) {
          expect(cells[coord]!.coverage, CoverageClass.weak, reason: coord);
          expect(
            cells[coord]!.nearestPoseHorizontalDistance,
            closeTo(math.sqrt(2), 1e-9),
          );
        }
      },
    );

    test(
      'maxCells caps the returned list by priority while class counts stay accurate',
      () {
        final points = denseBlock(0, 2, 0, 2, count: 200);
        final poses = twoVisits();
        final full = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
        );
        expect(full.candidateCellCount, 25);
        expect(full.cells, hasLength(25));
        expect(full.cellsTruncated, isFalse);
        expect(full.sufficientCount, 9);
        expect(full.noEvidenceCount, 16);
        expect(full.weakCount + full.unknownCount, 0);

        final capped = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
          config: const CoverageConfig(maxCells: 5),
        );
        expect(capped.cells, hasLength(5));
        expect(capped.cellsTruncated, isTrue);
        expect(capped.candidateCellCount, 25);
        expect(capped.sufficientCount, 9);
        expect(capped.noEvidenceCount, 16);
        expect(capped.weakCount + capped.unknownCount, 0);
        expect(
          capped.sufficientCount +
              capped.weakCount +
              capped.noEvidenceCount +
              capped.unknownCount,
          25,
        );
        // Priority keeps observed cells first: the five green cells nearest to
        // the trajectory (distance 0 m, then the four edge-mid cells at 1.0 m),
        // emitted in row-major order.
        expect(
          capped.cells.every((c) => c.coverage == CoverageClass.sufficient),
          isTrue,
        );
        expect(capped.cells.every((c) => c.pointCount == 200), isTrue);
        expect(capped.cells.map((c) => '${c.ix},${c.iy}').toList(), [
          '1,0',
          '0,1',
          '1,1',
          '2,1',
          '1,2',
        ]);

        // maxCells: 0 disables the cap.
        final unlimited = analyzeCoverage(
          points: points,
          poses: poses,
          gravityViewer: gDown,
          config: const CoverageConfig(maxCells: 0),
        );
        expect(unlimited.cells, hasLength(25));
        expect(unlimited.cellsTruncated, isFalse);
      },
    );

    test('degenerate config values are sanitised instead of throwing', () {
      final points = denseBlock(0, 2, 0, 2, count: 200);
      final poses = twoVisits();
      final r = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
        config: const CoverageConfig(
          cellMeters: 0,
          passGapSeconds: -1,
          nearRangeFraction: 5,
          sufficientPointCount: 0,
          evaluationRangeSampleCount: 0,
          minEvaluationRangeMeters: 20,
          maxEvaluationRangeMeters: 5,
          maxCells: -3,
        ),
      );
      expect(r.available, isTrue);
      expect(r.cellMeters, 1.0); // 0 → fallback 1.0
      // min 20 > max 5 → max is raised to 20; P95 ≈ 1.4 → clamped to 20.
      expect(r.evaluationRangeMeters, 20.0);
      expect(r.cells, hasLength(25)); // maxCells -3 → 0 → unlimited
      // nearRangeFraction 5 → 1.0 → near limit 20 m → all nine dense cells qualify.
      expect(r.sufficientCount, 9);
      expect(r.cellsTruncated, isFalse);

      final nanCell = analyzeCoverage(
        points: points,
        poses: poses,
        gravityViewer: gDown,
        config: const CoverageConfig(cellMeters: double.nan),
      );
      expect(nanCell.available, isTrue);
      expect(nanCell.cellMeters, 1.0);
      expect(nanCell.sufficientCount, 9);
    });
  });

  // -------------------------------------------------------------------------
  // 7. Determinism & performance.
  // -------------------------------------------------------------------------
  group('determinism & performance', () {
    test('100k points + 300 poses: deterministic, bounded, and fast enough', () {
      final cloud = bigCloud();
      expect(cloud.points, hasLength(100000));
      expect(cloud.poses, hasLength(300));

      final coldWatch = Stopwatch()..start();
      final first = analyzeCoverage(
        points: cloud.points,
        poses: cloud.poses,
        gravityViewer: gDown,
      );
      coldWatch.stop();

      final warmWatch = Stopwatch()..start();
      final second = analyzeCoverage(
        points: cloud.points,
        poses: cloud.poses,
        gravityViewer: gDown,
      );
      warmWatch.stop();

      debugPrint(
        'coverage perf: 100k points / 300 poses → cold ${coldWatch.elapsedMilliseconds} ms, '
        'warm ${warmWatch.elapsedMilliseconds} ms (JIT, debug test runner)',
      );

      expect(first.available, isTrue);
      expect(first.totalPointCount, 100000);
      expect(first.ignoredPointCount, 0);
      expect(first.poseCount, 300);
      expect(first.trajectoryPassCount, 2);
      expect(first.candidateCellCount, 10404);
      expect(first.cells, hasLength(10404));
      expect(first.cellsTruncated, isFalse);
      // 10 raw points per cell < sufficientPointCount 120 → all occupied weak.
      expect(first.weakCount, 10000);
      expect(first.sufficientCount, 0);
      expect(first.noEvidenceCount + first.unknownCount, 404);
      expect(
        first.sufficientCount +
            first.weakCount +
            first.noEvidenceCount +
            first.unknownCount,
        first.cells.length,
      );
      expect(first.evaluationRangeMeters, inInclusiveRange(3.0, 25.0));
      expect(
        first.cells.every((c) => c.pointCount == 10 || c.pointCount == 0),
        isTrue,
      );

      // Deterministic: identical input twice → identical result (counts and
      // every cell's class/counts/distances/centre).
      expect(signature(second), signature(first));
      expect(second.sufficientCount, first.sufficientCount);
      expect(second.weakCount, first.weakCount);
      expect(second.noEvidenceCount, first.noEvidenceCount);
      expect(second.unknownCount, first.unknownCount);

      // Generous bound: catches accidental O(n²) regressions without making
      // CI timing flaky. The measured warm time is printed above.
      expect(warmWatch.elapsedMilliseconds, lessThan(5000));
      expect(coldWatch.elapsedMilliseconds, lessThan(10000));
    });
  });

  // -------------------------------------------------------------------------
  // 8. CoverageAccumulator.
  // -------------------------------------------------------------------------
  group('CoverageAccumulator', () {
    test(
      'chunked addPoints/setPoses matches analyzeCoverage at every step; reset works',
      () {
        final scenario = floorScenario();
        const poseSteps = <int>[20, 40, 60];
        const chunk = 5200;
        final acc = CoverageAccumulator(gravityViewer: gDown);

        for (var step = 0; step < 3; step++) {
          final start = step * chunk;
          final end = math.min((step + 1) * chunk, scenario.points.length);
          acc.addPoints(scenario.points.sublist(start, end));
          acc.setPoses(scenario.poses.sublist(0, poseSteps[step]));

          final actual = acc.analyze();
          final expected = analyzeCoverage(
            points: scenario.points.sublist(0, end),
            poses: scenario.poses.sublist(0, poseSteps[step]),
            gravityViewer: gDown,
          );
          expect(signature(actual), signature(expected), reason: 'step $step');
          expect(actual.sufficientCount, expected.sufficientCount);
          expect(actual.weakCount, expected.weakCount);
          expect(actual.noEvidenceCount, expected.noEvidenceCount);
          expect(actual.unknownCount, expected.unknownCount);
          expect(actual.cells, hasLength(expected.cells.length));
        }

        final finalResult = acc.analyze();
        expect(finalResult.available, isTrue);
        expect(finalResult.sufficientCount, 100);
        expect(finalResult.weakCount, 4);
        expect(finalResult.noEvidenceCount, 44);
        expect(finalResult.unknownCount, 12);
        expect(finalResult.totalPointCount, 15600);

        // Repeated analyze without changes is stable.
        expect(signature(acc.analyze()), signature(finalResult));

        // reset clears accumulated points AND poses.
        acc.reset(gravityViewer: gDown);
        final empty = acc.analyze();
        expect(empty.available, isFalse);
        expect(empty.cells, isEmpty);
        expect(empty.reason, isNotEmpty);
        expect(empty.totalPointCount, 0);

        // Re-scanning after reset reproduces the pure result.
        acc.addPoints(scenario.points);
        acc.setPoses(scenario.poses);
        expect(signature(acc.analyze()), signature(finalResult));
      },
    );

    test(
      'accumulator: incremental points, setGravity without clearing, reset(gravity null) and config replacement',
      () {
        final points = denseBlock(0, 2, 0, 2, count: 200);
        final poses = twoVisits();
        final acc = CoverageAccumulator(
          config: const CoverageConfig(cellMeters: 1.0),
          gravityViewer: gDown,
        );
        acc.addPoints(points);
        acc.setPoses(poses);
        final r1 = acc.analyze();
        expect(r1.available, isTrue);
        expect(r1.sufficientCount, 9);

        // Adding points later extends the already-binned columns.
        final extra = denseCell(0, 0, count: 100);
        acc.addPoints(extra);
        final r2 = acc.analyze();
        final pure2 = analyzeCoverage(
          points: <vm.Vector3>[...points, ...extra],
          poses: poses,
          gravityViewer: gDown,
        );
        expect(signature(r2), signature(pure2));
        expect(
          r2.cells.firstWhere((c) => c.ix == 0 && c.iy == 0).pointCount,
          300,
        );

        // Clearing gravity makes the result unavailable WITHOUT dropping the
        // accumulated points/poses; restoring it reuses them.
        acc.setGravity(null);
        final noGravity = acc.analyze();
        expect(noGravity.available, isFalse);
        expect(noGravity.reason, contains('重力'));
        expect(noGravity.cells, isEmpty);
        acc.setGravity(gDown);
        expect(signature(acc.analyze()), signature(r2));

        // reset() without gravity clears everything and stays unavailable …
        acc.reset();
        expect(acc.analyze().available, isFalse);
        expect(acc.analyze().reason, contains('重力'));
        acc.addPoints(points);
        acc.setPoses(poses);
        expect(acc.analyze().available, isFalse); // still no gravity
        // … and setGravity afterwards recovers, matching the pure analysis.
        acc.setGravity(gDown);
        expect(
          signature(acc.analyze()),
          signature(
            analyzeCoverage(points: points, poses: poses, gravityViewer: gDown),
          ),
        );

        // reset(config: ...) replaces the config (and clears data).
        acc.reset(
          gravityViewer: gDown,
          config: const CoverageConfig(cellMeters: 2.0),
        );
        final cleared = acc.analyze();
        expect(cleared.available, isFalse);
        expect(cleared.cellMeters, 2.0);
        expect(cleared.totalPointCount, 0);
        acc.addPoints(points);
        acc.setPoses(poses);
        expect(
          signature(acc.analyze()),
          signature(
            analyzeCoverage(
              points: points,
              poses: poses,
              gravityViewer: gDown,
              config: const CoverageConfig(cellMeters: 2.0),
            ),
          ),
        );
        expect(acc.analyze().sufficientCount, 3);
        expect(acc.analyze().weakCount, 1);
      },
    );

    test(
      'accumulator reports unavailable without gravity before any reset',
      () {
        final acc = CoverageAccumulator();
        acc.addPoints(dense3x3());
        acc.setPoses(twoVisits());
        final r = acc.analyze();
        expect(r.available, isFalse);
        expect(r.reason, contains('重力'));
        expect(r.cells, isEmpty);
        expect(r.poseCount, 6);
      },
    );
  });
}
