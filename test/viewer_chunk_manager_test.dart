// Phase 1 / P1-3: ChunkManager (fixed spatial grid, Uint32 indices, no point
// copies, local-only live append, tight AABBs, stats for calibration).
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/chunk_manager.dart';
import 'package:pointtrail_flutter/viewer/visibility_manager.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

Point3D _p(double x, double y, double z) => Point3D(vm.Vector3(x, y, z));

void _expectBounds(
  ViewerAabb b,
  double minX,
  double minY,
  double minZ,
  double maxX,
  double maxY,
  double maxZ,
) {
  expect(b.minX, minX);
  expect(b.minY, minY);
  expect(b.minZ, minZ);
  expect(b.maxX, maxX);
  expect(b.maxY, maxY);
  expect(b.maxZ, maxZ);
}

void _expectAllIndicesExactlyOnce(ChunkManager m, int displayCount) {
  final seen = List<int>.filled(displayCount, 0);
  for (final c in m.chunks) {
    expect(c.displayIndices, isA<Uint32List>());
    for (final i in c.displayIndices) {
      expect(i, inInclusiveRange(0, displayCount - 1));
      seen[i]++;
    }
  }
  for (var i = 0; i < displayCount; i++) {
    expect(seen[i], 1, reason: 'display index $i must be in exactly one chunk');
  }
  expect(m.boxes.length, m.chunks.length);
}

void main() {
  group('P1-3 ChunkManager — spatial fixed grid', () {
    test(
      'empty display → no chunks; first live append picks liveCellMeters and covers all indices',
      () {
        final m = ChunkManager(
          config: const ViewerChunkConfig(
            liveCellMeters: 2.0,
            cellSizeMeters: null,
          ),
        );
        m.buildFromDisplayPoints(const <Point3D>[]);
        expect(m.chunks, isEmpty);
        expect(m.hasChunks, isFalse);
        final pts = <Point3D>[
          _p(0.2, 0.3, 0.4),
          _p(0.9, 0.1, 0.0),
          _p(7, 0, 0),
        ];
        m.appendDisplayRange(pts, startIndex: 0, count: 3);
        expect(m.cellSizeMeters, 2.0);
        expect(m.displayPointCount, 3);
        _expectAllIndicesExactlyOnce(m, 3);
        expect(
          m.chunks.length,
          2,
          reason: 'points at x≈0 and x=7 must be in different 2 m cells',
        );
        // Identify the chunk holding index 0 and check tight bounds (not the
        // full 2 m grid cell).
        final c0 = m.chunks.firstWhere((c) => c.displayIndices.contains(0));
        _expectBounds(c0.bounds, 0.2, 0.1, 0.0, 0.9, 0.3, 0.4);
      },
    );

    test(
      'v0.56 hierarchical sampling: a short prefix covers all octants before densifying',
      () {
        final pts = <Point3D>[
          for (var iz = 0; iz < 4; iz++)
            for (var iy = 0; iy < 4; iy++)
              for (var ix = 0; ix < 4; ix++) _p(ix * 0.1, iy * 0.1, iz * 0.1),
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 2.0),
        );
        m.setHierarchicalSampling(true);
        m.buildFromDisplayPoints(pts);
        expect(m.chunks, hasLength(1));
        final order = m.chunks.single.samplingOrder;
        expect(order, hasLength(64));
        expect(order.toSet(), hasLength(64));
        // Root centre + level-1 representative must touch every octant of the
        // cube before any octant gets a second-level point.
        final octants = <int>{};
        for (final idx in order.take(9)) {
          final p = pts[idx].position;
          octants.add(
            (p.x >= 0.15 ? 4 : 0) |
                (p.y >= 0.15 ? 2 : 0) |
                (p.z >= 0.15 ? 1 : 0),
          );
        }
        expect(octants, hasLength(8));
      },
    );

    test(
      'v0.56 partial-level prefixes spread across opposite octants instead of filling one corner',
      () {
        final pts = <Point3D>[
          for (var iz = 0; iz < 8; iz++)
            for (var iy = 0; iy < 8; iy++)
              for (var ix = 0; ix < 8; ix++) _p(ix * 0.1, iy * 0.1, iz * 0.1),
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 2.0),
        );
        m.setHierarchicalSampling(true);
        m.buildFromDisplayPoints(pts);
        final order = m.chunks.single.samplingOrder;
        // Prefix 1 (root) + 8 (level 1) + 8 (the first partial level-2 set).
        final levelOneOctants = <int>{};
        for (final idx in order.skip(9).take(8)) {
          final p = pts[idx].position;
          levelOneOctants.add(
            (p.x >= 0.35 ? 4 : 0) |
                (p.y >= 0.35 ? 2 : 0) |
                (p.z >= 0.35 ? 1 : 0),
          );
        }
        expect(
          levelOneOctants,
          hasLength(8),
          reason:
              'a partially selected level must not be confined to one spatial corner',
        );
      },
    );

    test(
      'v0.57 partial-level round-robin alternates every axis half inside each coarse octant',
      () {
        final pts = <Point3D>[
          for (var iz = 0; iz < 8; iz++)
            for (var iy = 0; iy < 8; iy++)
              for (var ix = 0; ix < 8; ix++) _p(ix * 0.1, iy * 0.1, iz * 0.1),
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 2.0),
        );
        m.setHierarchicalSampling(true);
        m.buildFromDisplayPoints(pts);
        final order = m.chunks.single.samplingOrder;
        // Root + eight coarse octants, then four round-robin children per
        // coarse octant (32 level-2 points).
        final halfCoverage = <int, Set<String>>{};
        for (final idx in order.skip(9).take(32)) {
          final p = pts[idx].position;
          final root =
              (p.x >= 0.35 ? 4 : 0) |
              (p.y >= 0.35 ? 2 : 0) |
              (p.z >= 0.35 ? 1 : 0);
          // Classify each child against its coarse parent's centre (0.175 for
          // the lower root octant, 0.525 for the upper one), not against the
          // global 0.35 plane.
          final cx = (root & 4) != 0 ? 0.525 : 0.175;
          final cy = (root & 2) != 0 ? 0.525 : 0.175;
          final cz = (root & 1) != 0 ? 0.525 : 0.175;
          final set = halfCoverage.putIfAbsent(root, () => <String>{});
          set.add(p.x >= cx ? 'x+' : 'x-');
          set.add(p.y >= cy ? 'y+' : 'y-');
          set.add(p.z >= cz ? 'z+' : 'z-');
        }
        expect(halfCoverage.keys.toSet(), <int>{0, 1, 2, 3, 4, 5, 6, 7});
        for (final entry in halfCoverage.entries) {
          expect(
            entry.value,
            containsAll(<String>['x+', 'x-', 'y+', 'y-', 'z+', 'z-']),
            reason:
                'coarse octant ${entry.key} must not put its partial children '
                'only into one axis half',
          );
        }
      },
    );

    test(
      'v0.57 deeper partial levels stay spread across all coarse octants',
      () {
        final pts = <Point3D>[
          for (var iz = 0; iz < 16; iz++)
            for (var iy = 0; iy < 16; iy++)
              for (var ix = 0; ix < 16; ix++) _p(ix * 0.1, iy * 0.1, iz * 0.1),
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 2.0),
        );
        m.setHierarchicalSampling(true);
        m.buildFromDisplayPoints(pts);
        final order = m.chunks.single.samplingOrder;
        // 1 root + 8 level-1 + 64 level-2 = 73; the next 8 points are the
        // first partial level-3 cells. They must hit every coarse octant, not
        // fill one corner of the chunk.
        final octants = <int>{};
        for (final idx in order.skip(73).take(8)) {
          final p = pts[idx].position;
          octants.add(
            (p.x >= 0.75 ? 4 : 0) |
                (p.y >= 0.75 ? 2 : 0) |
                (p.z >= 0.75 ? 1 : 0),
          );
        }
        expect(
          octants,
          hasLength(8),
          reason:
              'a partially selected deep level must still cover the whole chunk',
        );
      },
    );

    test(
      'chunks are spatial, not array-order: interleaved points group by cell; tight AABB; all indices once',
      () {
        // Interleave two distant spatial clusters in the input list.
        final pts = <Point3D>[
          _p(0, 0, 0),
          _p(20, 0, 0),
          _p(0.5, 0.5, 0.5),
          _p(20.5, 0.5, 0.5),
          _p(1.0, 0, 0),
          _p(21.0, 0, 0),
          _p(1.2, 1.2, 1.2),
          _p(21.2, 1.2, 1.2),
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 4.0),
        );
        m.buildFromDisplayPoints(pts);
        expect(m.cellSizeMeters, 4.0);
        expect(
          m.chunks.length,
          2,
          reason: 'two clusters 20 m apart → two 4 m cells',
        );
        _expectAllIndicesExactlyOnce(m, pts.length);
        // Cluster near origin: indices 0,2,4,6; other cluster: 1,3,5,7.
        final a = m.chunks.firstWhere((c) => c.displayIndices.contains(0));
        final b = m.chunks.firstWhere((c) => c.displayIndices.contains(1));
        expect(a.displayIndices.toList()..sort(), <int>[0, 2, 4, 6]);
        expect(b.displayIndices.toList()..sort(), <int>[1, 3, 5, 7]);
        // Tight AABB from actual points (min 0 … max 1.2), not cell bounds.
        _expectBounds(a.bounds, 0, 0, 0, 1.2, 1.2, 1.2);
        _expectBounds(b.bounds, 20, 0, 0, 21.2, 1.2, 1.2);
        // Grid keys differ on x; chunk order is deterministic by grid coords.
        expect(a.ix, lessThan(b.ix));
        expect(a.id, lessThan(b.id));
        // boxes are aligned with chunks and identical objects.
        expect(identical(m.boxes[m.chunks.indexOf(a)], a.bounds), isTrue);
      },
    );

    test(
      'negative coordinates and far outliers stay covered with correct AABBs',
      () {
        final pts = <Point3D>[
          _p(-33.25, -12.5, -4.75),
          _p(-32.9, -12.1, -4.1),
          _p(0, 0, 0),
          _p(99.5, 40.25, 17.5),
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 3.0),
        );
        m.buildFromDisplayPoints(pts);
        _expectAllIndicesExactlyOnce(m, 4);
        // -33.25/3=-11.08→-12 and -32.9/3=-10.97→-11 are different cells.
        expect(m.chunks.length, 4);
        final c0 = m.chunks.firstWhere((c) => c.displayIndices.contains(0));
        _expectBounds(c0.bounds, -33.25, -12.5, -4.75, -33.25, -12.5, -4.75);
        final c1 = m.chunks.firstWhere((c) => c.displayIndices.contains(1));
        _expectBounds(c1.bounds, -32.9, -12.1, -4.1, -32.9, -12.1, -4.1);
        final far = m.chunks.firstWhere((c) => c.displayIndices.contains(3));
        _expectBounds(far.bounds, 99.5, 40.25, 17.5, 99.5, 40.25, 17.5);
        expect(far.ix, greaterThan(c1.ix));
        expect(c1.ix, greaterThan(c0.ix));
      },
    );

    test(
      'auto cell = clamp(maxExtent / cbrt(targetChunks), minCell, maxCell); explicit cell is clamped',
      () {
        const cfg = ViewerChunkConfig(
          /// Explicit null = auto cbrt candidate (the calibrated default is
          /// now a fixed 2 m grid; P1-8).
          cellSizeMeters: null,
          minCellMeters: 0.75,
          maxCellMeters: 8.0,
          targetPointsPerChunk: 12000,
          minChunks: 128,
          maxChunks: 2048,
        );
        // 100k points → ceil(100000/12000)=9 → clamped to minChunks 128.
        final c1 = cfg.resolveCellSize(
          displayPointCount: 100000,
          maxExtentMeters: 40,
        );
        expect(c1, closeTo(40 / 5.039684, 1e-5)); // cbrt(128)=5.039684
        // 1M points → 84 → still minChunks 128 → same cell for same extent.
        expect(
          cfg.resolveCellSize(displayPointCount: 1000000, maxExtentMeters: 40),
          closeTo(c1, 1e-9),
        );
        // Huge count → target chunks clamped to maxChunks 2048 → cbrt(2048).
        final big = cfg.resolveCellSize(
          displayPointCount: 50000000,
          maxExtentMeters: 40,
        );
        expect(big, closeTo(40 / 12.699208, 1e-4)); // cbrt(2048)=12.699208
        // Degenerate extent is treated as 1 m (never NaN/0).
        final tiny = cfg.resolveCellSize(
          displayPointCount: 10,
          maxExtentMeters: 0,
        );
        expect(tiny, greaterThanOrEqualTo(0.75));
        expect(tiny.isFinite, isTrue);
        // Explicit cell overrides the formula but is still clamped.
        const fixed = ViewerChunkConfig(cellSizeMeters: 4.0);
        expect(
          fixed.resolveCellSize(
            displayPointCount: 1000000,
            maxExtentMeters: 40,
          ),
          4.0,
        );
        const huge = ViewerChunkConfig(
          cellSizeMeters: 100.0,
          maxCellMeters: 8.0,
        );
        expect(
          huge.resolveCellSize(displayPointCount: 10, maxExtentMeters: 5),
          8.0,
        );
      },
    );

    test(
      'stats(): chunk count, min/avg/P95/max, index bytes; P95 is nearest-rank',
      () {
        // One 3 m cell per point cluster: create 20 points at x=0,1,...19 → 20
        // single-point chunks when cell<1? Use cell 1.0 and integer x; each
        // integer x lands in its own cell; add duplicates in the same cell.
        final pts = <Point3D>[
          for (var i = 0; i < 20; i++) _p(i.toDouble(), 0, 0),
          for (var k = 0; k < 5; k++) _p(0.1, 0.1, 0.1), // same cell as x=0
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(
            cellSizeMeters: 0.5,
            minCellMeters: 0.1,
          ),
        );
        m.buildFromDisplayPoints(pts);
        // cell 0.5 → x=0..19 each separate (0.5 width); x=0 cluster has 1+5=6;
        // x=1..19 each 1 → 20 chunks total; counts: [6,1×19].
        expect(m.chunks.length, 20);
        final s = m.stats();
        expect(s.chunkCount, 20);
        expect(s.pointCount, 25);
        expect(s.minPoints, 1);
        expect(s.maxPoints, 6);
        expect(s.averagePoints, 25 / 20);
        // nearest-rank ceil(0.95*20)-1 = 18 → sorted counts [1×19, 6] → index 18
        // is still 1 (P95 = 1); max is the single 6-point chunk.
        expect(s.p95Points, 1);
        expect(s.estimatedIndexBytes, 25 * 4);
        expect(s.cellSizeMeters, 0.5);
      },
    );

    test('clear drops chunks and counters; rebuild works after clear', () {
      final m = ChunkManager(
        config: const ViewerChunkConfig(cellSizeMeters: 4),
      );
      m.buildFromDisplayPoints([_p(0, 0, 0), _p(5, 0, 0)]);
      expect(m.chunks.length, 2);
      final builds = m.debugBuildCount;
      m.clear();
      expect(m.chunks, isEmpty);
      expect(m.boxes, isEmpty);
      expect(m.displayPointCount, 0);
      expect(m.debugBuildCount, builds);
      m.buildFromDisplayPoints([_p(1, 1, 1)]);
      expect(m.chunks.length, 1);
      expect(m.debugBuildCount, builds + 1);
      _expectAllIndicesExactlyOnce(m, 1);
      expect(m.chunks.single.id, 0, reason: 'ids reset with full rebuild');
    });
  });

  group('P1-3 ChunkManager — live local append', () {
    test(
      'append touches only the affected chunks; untouched chunks keep identity, indices and bounds; no full rebuild',
      () {
        final pts = <Point3D>[
          _p(0, 0, 0), _p(0.5, 0.2, 0.1), // cell A (cell 4 m)
          _p(20, 0, 0), _p(20.4, 0.4, 0.4), // cell B
          _p(-20, 0, 0), // cell C
        ];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 4),
        );
        m.buildFromDisplayPoints(pts);
        _expectAllIndicesExactlyOnce(m, 5);
        expect(m.chunks.length, 3);
        final buildsBefore = m.debugBuildCount;
        final chunkA = m.chunks.firstWhere((c) => c.displayIndices.contains(0));
        final chunkB = m.chunks.firstWhere((c) => c.displayIndices.contains(2));
        final chunkC = m.chunks.firstWhere((c) => c.displayIndices.contains(4));
        final aIndicesBefore = chunkA.displayIndices;
        final aBoundsBefore = chunkA.bounds;
        final bIndicesBefore = chunkB.displayIndices;
        final bBoundsBefore = chunkB.bounds;
        final cIndicesBefore = chunkC.displayIndices;
        final cBoundsBefore = chunkC.bounds;

        // Append: two points into cell A, one into cell B, two into a new cell D.
        pts.addAll(<Point3D>[
          _p(1.0, 0.5, 0.2),
          _p(2.0, 0.5, 0.2),
          _p(21.0, 1.0, 1.0),
          _p(40.0, 0, 0),
          _p(41.0, 1, 1),
        ]);
        final start = 5;
        m.appendDisplayRange(pts, startIndex: start, count: 5);
        expect(
          m.debugBuildCount,
          buildsBefore,
          reason: 'append must not full-rebuild',
        );
        expect(m.displayPointCount, 10);
        _expectAllIndicesExactlyOnce(m, 10);

        // Untouched chunk C keeps exact identity, index array and bounds object.
        final chunkCAfter = m.chunks.firstWhere((c) => c.id == chunkC.id);
        expect(identical(chunkCAfter, chunkC), isTrue);
        expect(identical(chunkCAfter.displayIndices, cIndicesBefore), isTrue);
        expect(identical(chunkCAfter.bounds, cBoundsBefore), isTrue);
        expect(
          identical(m.boxes[m.chunks.indexOf(chunkCAfter)], cBoundsBefore),
          isTrue,
        );

        // A is touched: same chunk object/id, new array + new bounds object.
        final chunkAAfter = m.chunks.firstWhere((c) => c.id == chunkA.id);
        expect(identical(chunkAAfter, chunkA), isTrue);
        expect(chunkAAfter.displayIndices, isNot(same(aIndicesBefore)));
        expect(chunkAAfter.displayIndices.toList()..sort(), <int>[0, 1, 5, 6]);
        expect(identical(chunkAAfter.bounds, aBoundsBefore), isFalse);
        _expectBounds(chunkAAfter.bounds, 0, 0, 0, 2.0, 0.5, 0.2);
        expect(
          identical(m.boxes[m.chunks.indexOf(chunkAAfter)], chunkAAfter.bounds),
          isTrue,
        );

        // B touched: old [2,3] + new [7].
        final chunkBAfter = m.chunks.firstWhere((c) => c.id == chunkB.id);
        expect(identical(chunkBAfter.displayIndices, bIndicesBefore), isFalse);
        expect(identical(chunkBAfter.bounds, bBoundsBefore), isFalse);
        expect(chunkBAfter.displayIndices.toList()..sort(), <int>[2, 3, 7]);
        _expectBounds(chunkBAfter.bounds, 20, 0, 0, 21.0, 1.0, 1.0);
        expect(
          identical(m.boxes[m.chunks.indexOf(chunkBAfter)], chunkBAfter.bounds),
          isTrue,
        );

        // New chunk D appended with indices 8,9; id fresh > all existing ids.
        expect(m.chunks.length, 4);
        final d = m.chunks.last;
        expect(d.displayIndices.toList()..sort(), <int>[8, 9]);
        expect(d.id, greaterThan(chunkC.id));
        expect(d.ix, greaterThan(chunkC.ix));
        _expectBounds(d.bounds, 40, 0, 0, 41, 1, 1);
        expect(identical(m.boxes.last, d.bounds), isTrue);
      },
    );

    test(
      'many small local appends: every index once, incremental bounds correct, no full rebuild',
      () {
        final pts = <Point3D>[];
        final m = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 2.0),
        );
        m.buildFromDisplayPoints(pts);
        final builds = m.debugBuildCount;
        var next = 0;
        for (var tick = 0; tick < 10; tick++) {
          final added = <Point3D>[
            for (var k = 0; k < 20; k++)
              _p(
                (next + k) * 0.37,
                ((next + k) * 0.11) % 5,
                ((next + k) * 0.07) % 3,
              ),
          ];
          final start = pts.length;
          pts.addAll(added);
          next += added.length;
          m.appendDisplayRange(pts, startIndex: start, count: added.length);
          expect(m.debugBuildCount, builds);
          _expectAllIndicesExactlyOnce(m, pts.length);
        }
        // Verify each chunk's AABB is exactly the bounds of its indexed points.
        for (final c in m.chunks) {
          var minX = double.infinity,
              minY = double.infinity,
              minZ = double.infinity;
          var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
          var maxZ = double.negativeInfinity;
          for (final i in c.displayIndices) {
            final p = pts[i].position;
            if (p.x < minX) minX = p.x;
            if (p.x > maxX) maxX = p.x;
            if (p.y < minY) minY = p.y;
            if (p.y > maxY) maxY = p.y;
            if (p.z < minZ) minZ = p.z;
            if (p.z > maxZ) maxZ = p.z;
          }
          _expectBounds(c.bounds, minX, minY, minZ, maxX, maxY, maxZ);
        }
      },
    );

    test('append with count 0 / out-of-range guard is a no-op', () {
      final m = ChunkManager(
        config: const ViewerChunkConfig(cellSizeMeters: 4),
      );
      final pts = <Point3D>[_p(0, 0, 0)];
      m.buildFromDisplayPoints(pts);
      m.appendDisplayRange(pts, startIndex: 1, count: 0);
      expect(m.chunks.length, 1);
      expect(m.chunks.single.displayIndices.toList(), <int>[0]);
    });
  });

  // P1-8: default calibrated from real 279k + synthetic 1M measurements
  // (docs/evidence/phase1/p1-8.md). Auto cbrt remains an explicit opt-in.
  test(
    'calibrated default config is a fixed 2.0 m grid; explicit null still uses auto cbrt',
    () {
      const cfg = ViewerChunkConfig();
      expect(cfg.cellSizeMeters, 2.0);
      expect(cfg.liveCellMeters, 2.0);
      expect(
        cfg.resolveCellSize(displayPointCount: 509544, maxExtentMeters: 40),
        2.0,
      );
      // 5 m extent, 2 m cells → 3 cells per axis (floor(x/2)+1 → 0,2,4).
      final m = ChunkManager();
      m.buildFromDisplayPoints(<Point3D>[
        _p(0, 0, 0),
        _p(1.5, 0, 0),
        _p(2.0, 0, 0),
        _p(4.5, 0, 0),
      ]);
      expect(m.cellSizeMeters, 2.0);
      expect(m.chunks.length, 3);
      final auto = ChunkManager(
        config: const ViewerChunkConfig(cellSizeMeters: null),
      );
      auto.buildFromDisplayPoints(<Point3D>[_p(0, 0, 0), _p(1.5, 0, 0)]);
      expect(auto.cellSizeMeters, isNot(2.0));
      expect(
        auto.cellSizeMeters,
        closeTo(0.75, 1e-9),
        reason: 'auto cbrt for tiny extents clamps to minCellMeters',
      );
    },
  );
}
