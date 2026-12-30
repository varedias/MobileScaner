// Phase 1 / P1-4: PointCloudRenderScheduler / ViewerRenderPlan metrics.
//
// visibleChunkPointCount = Σ chunks passing AABB/frustum (before selection,
// gesture stride, point-level clipping).
// submittedPointCount = visible-chunk points after selection mask + gesture
// stride (exactly what the cloud figure will iterate).
import 'dart:typed_data';

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/chunk_manager.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_render_scheduler.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/visibility_manager.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

Point3D _p(double x, double y, double z) => Point3D(vm.Vector3(x, y, z));

/// 12 points in three 10 m cells:
///   indices 0..4   cluster A (x 0..4)        → chunk 1 (ix 0)
///   indices 5..7   cluster B (x 20..22)      → chunk 2 (ix 2)
///   indices 8..11  cluster C (x -20..-18)    → chunk 0 (ix -2)
/// Chunk order is deterministic by ix: [C, A, B].
({ChunkManager chunks, List<Point3D> points}) _fixture() {
  final points = <Point3D>[
    _p(0, 0, 0),
    _p(1, 0, 0),
    _p(2, 0, 0),
    _p(3, 0, 0),
    _p(4, 0, 0),
    _p(20, 0, 0),
    _p(21, 0, 0),
    _p(22, 0, 0),
    _p(-20, 0, 0),
    _p(-19, 0, 0),
    _p(-18, 0, 0),
    _p(-17, 0, 0),
  ];
  final chunks = ChunkManager(
    config: const ViewerChunkConfig(cellSizeMeters: 10),
  );
  chunks.buildFromDisplayPoints(points);
  expect(chunks.chunks.length, 3);
  expect(chunks.chunks[0].displayIndices.toList(), <int>[8, 9, 10, 11]);
  expect(chunks.chunks[1].displayIndices.toList(), <int>[0, 1, 2, 3, 4]);
  expect(chunks.chunks[2].displayIndices.toList(), <int>[5, 6, 7]);
  return (chunks: chunks, points: points);
}

ViewerFrustum _frustum({double halfWidth = 15, double halfHeight = 100}) =>
    ViewerFrustum.fromViewProjection(
      vm.Matrix4.identity(),
      ViewerClipSpec(
        halfWidth: halfWidth,
        halfHeight: halfHeight,
        depthClip: false,
        maxDepth: kViewerOrbitMaxDepth,
      ),
    )!;

void main() {
  group('P1-4 PointCloudRenderScheduler — plan metrics', () {
    test(
      'AABB culling: visibleChunkPointCount counts visible chunks only; submitted == visible when no selection/gesture',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        final plan = s.update(chunkManager: f.chunks, frustum: _frustum());
        expect(plan.usesChunkPath, isTrue);
        expect(plan.allVisible, isFalse);
        expect(plan.visibleChunkCount, 1);
        expect(
          plan.visibleChunkPointCount,
          5,
          reason: 'only cluster A is in ±15 x',
        );
        expect(plan.submittedStride, 1);
        expect(plan.submittedPointCount, 5);
        expect(plan.visibleChunkIndices.sublist(0, 1), <int>[1]);
        // total display is unchanged & visible ≤ display.
        expect(f.chunks.displayPointCount, 12);
        expect(
          plan.submittedPointCount,
          lessThanOrEqualTo(plan.visibleChunkPointCount),
        );
        expect(plan.visibleChunkPointCount, lessThanOrEqualTo(12));
      },
    );

    test(
      'null / unusable frustum → allVisible fallback (all chunks visible, no hiding)',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        var plan = s.update(chunkManager: f.chunks, frustum: null);
        expect(plan.usesChunkPath, isTrue);
        expect(plan.allVisible, isTrue);
        expect(plan.visibleChunkCount, 3);
        expect(plan.visibleChunkPointCount, 12);
        expect(plan.submittedPointCount, 12);
        expect(plan.visibleChunkIndices.sublist(0, 3), <int>[0, 1, 2]);
        // Invalid clip → null frustum from factory → same fallback.
        expect(
          ViewerFrustum.fromViewProjection(
            vm.Matrix4.identity(),
            const ViewerClipSpec(
              halfWidth: 0,
              halfHeight: 100,
              depthClip: false,
            ),
          ),
          isNull,
        );
        plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          interacting: true,
          interactionPointLimit: 10,
        );
        expect(plan.allVisible, isTrue);
        expect(
          plan.visibleChunkPointCount,
          12,
          reason: 'LOD never changes chunk count',
        );
        // P2.7 stable quotas fill the budget: 3 chunks base 1 each + remaining
        // 7 by weight → quotas [4,3,3] → 10 submitted (not legacy stride 2→6).
        expect(plan.submittedStride, 2, reason: 'effective ceil(12/10)');
        expect(plan.submittedPointCount, 10);
        expect(plan.stableSampling, isTrue);
        expect(plan.submittedIndexCount, 10);
      },
    );

    test(
      'no chunks / null manager → usesChunkPath=false fallback; clear resets plan',
      () {
        final s = PointCloudRenderScheduler();
        final empty = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 4),
        );
        var plan = s.update(chunkManager: empty, frustum: null);
        expect(plan.usesChunkPath, isFalse);
        expect(plan.visibleChunkPointCount, 0);
        expect(plan.submittedPointCount, 0);
        plan = s.update(chunkManager: null, frustum: null);
        expect(plan.usesChunkPath, isFalse);
        expect(plan.allVisible, isTrue);
        final g1 = plan.generation;
        s.clear();
        expect(plan.usesChunkPath, isFalse);
        expect(plan.visibleChunkCount, 0);
        expect(plan.generation, g1);
      },
    );

    test(
      'gesture LOD stride is computed from candidates; metrics stay distinct',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        // Visible chunk A has 5 points; limit 2 → stride ceil(5/2)=3.
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          interacting: true,
          interactionPointLimit: 2,
        );
        expect(plan.visibleChunkPointCount, 5);
        expect(plan.submittedStride, 3);
        expect(plan.submittedPointCount, 2, reason: 'ordinals 0,3 of 5');
        // Limit >= candidates → stride 1, submitted == visible.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          interacting: true,
          interactionPointLimit: 5,
        );
        expect(plan.submittedStride, 1);
        expect(plan.submittedPointCount, 5);
        // Not interacting → never stride even with tiny limit.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          interacting: false,
          interactionPointLimit: 1,
        );
        expect(plan.submittedStride, 1);
        expect(plan.submittedPointCount, 5);
      },
    );

    test(
      'selection mask filters submitted points only (computed on the full display indices); visibleChunkPointCount unchanged',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        final mask = Uint8List(12);
        mask[0] = 1; // A
        mask[4] = 1; // A
        mask[6] = 1; // B
        mask[9] = 1; // C
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          selectedMask: mask,
        );
        expect(plan.visibleChunkCount, 1);
        expect(
          plan.visibleChunkPointCount,
          5,
          reason: 'mask must not alter chunk-level counts',
        );
        expect(
          plan.submittedPointCount,
          2,
          reason: 'only A indices 0 and 4 are selected & visible',
        );
        expect(plan.submittedStride, 1);

        // Selection + gesture: candidates are selected∩visible = 2; limit 1 → stride 2.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          selectedMask: mask,
          interacting: true,
          interactionPointLimit: 1,
        );
        expect(plan.visibleChunkPointCount, 5);
        expect(plan.submittedStride, 2);
        expect(plan.submittedPointCount, 1);

        // All-selected mask with a null frustum (all visible): 12 candidates → 4 selected.
        final all = Uint8List(12)..fillRange(0, 12, 1);
        plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          selectedMask: all,
        );
        expect(plan.visibleChunkPointCount, 12);
        expect(plan.submittedPointCount, 12);
        // Selection mask with no visible candidates → submitted 0, chunk path stays.
        final noneInView = Uint8List(12);
        noneInView[6] = 1; // B only, outside the viewport
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          selectedMask: noneInView,
        );
        expect(plan.usesChunkPath, isTrue);
        expect(plan.visibleChunkPointCount, 5);
        expect(plan.submittedPointCount, 0);
      },
    );

    test(
      'P2-2 static quality budget caps non-interacting candidates; interaction uses its own budget; <= budget stays full',
      () {
        final f = _fixture(); // 12 points
        final s = PointCloudRenderScheduler();
        // P2.7 static budget 5 on 12 candidates, 3 chunks: base 1 each, then
        // remaining 2 by weight → quotas [2,2,1] → 5 submitted (fills budget,
        // instead of legacy stride ceil(12/5)=3 → 4).
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          staticPointLimit: 5,
        );
        expect(plan.interacting, isFalse);
        expect(plan.pointBudget, 5);
        expect(plan.visibleChunkPointCount, 12);
        expect(plan.submittedStride, 3);
        expect(plan.submittedPointCount, 5);
        expect(plan.submittedPointCount, lessThan(plan.visibleChunkPointCount));
        expect(plan.stableSampling, isTrue);
        // Candidates == budget → stride 1, submitted == visible.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          staticPointLimit: 12,
        );
        expect(plan.pointBudget, 12);
        expect(plan.submittedStride, 1);
        expect(plan.submittedPointCount, 12);
        // Above budget → full again.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          staticPointLimit: 20,
        );
        expect(plan.submittedStride, 1);
        expect(plan.submittedPointCount, 12);
        // Interacting: interaction budget (10) wins over static budget (2):
        // stable quotas fill 10 (effective stride ceil(12/10)=2);
        // visibleChunkPointCount unchanged.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          interacting: true,
          interactionPointLimit: 10,
          staticPointLimit: 2,
        );
        expect(plan.interacting, isTrue);
        expect(plan.pointBudget, 10);
        expect(plan.visibleChunkPointCount, 12);
        expect(plan.submittedStride, 2);
        expect(plan.submittedPointCount, 10);
        // Static budget also applies to selected candidates only, while visible
        // chunk count stays the full chunk-level metric.
        final mask = Uint8List(12);
        for (final i in <int>[0, 1, 2, 3, 4]) {
          mask[i] = 1;
        }
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          selectedMask: mask,
          staticPointLimit: 3,
        );
        expect(plan.interacting, isFalse);
        expect(plan.visibleChunkPointCount, 5);
        expect(plan.submittedStride, 2, reason: 'ceil(5 selected / 3)');
        expect(plan.submittedPointCount, 3);
      },
    );

    test(
      'reuses the plan object and its visible-chunk index buffer across updates; generation increments',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        final first = s.update(chunkManager: f.chunks, frustum: null);
        final firstBuffer = first.visibleChunkIndices;
        final g1 = first.generation;
        final second = s.update(chunkManager: f.chunks, frustum: _frustum());
        expect(identical(first, second), isTrue);
        expect(second.generation, g1 + 1);
        expect(
          identical(second.visibleChunkIndices, firstBuffer),
          isTrue,
          reason: 'capacity for 3 chunks was allocated on the first call',
        );
        expect(second.visibleChunkPointCount, 5);
        // Re-run with the same inputs → same metrics.
        final third = s.update(chunkManager: f.chunks, frustum: _frustum());
        expect(identical(third, second), isTrue);
        expect(third.visibleChunkPointCount, 5);
        expect(third.submittedPointCount, 5);
      },
    );
  });

  group('P2.7 stable world-cell submission', () {
    Set<int> submittedSet(ViewerRenderPlan plan) => {
      for (var i = 0; i < plan.submittedIndexCount; i++)
        plan.submittedDisplayIndices[i],
    };

    int countIn(Set<int> set, List<int> chunkIndices) =>
        chunkIndices.where(set.contains).length;

    test(
      'quotas fill the budget continuously; submitted indices are prefixes of each chunk hash order; append to one chunk leaves OTHER chunks selected set unchanged',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(halfWidth: 40),
          staticPointLimit: 5,
        );
        // 3 visible chunks, 12 candidates, budget 5. Sticky quota allocator:
        // base 1 each, +2 headroom distributed by extra-count weight
        // (remainders A .889 / C .667) → quotas C=2, A=2, B=1.
        expect(plan.stableSampling, isTrue);
        expect(plan.pointBudget, 5);
        expect(plan.submittedPointCount, 5);
        expect(plan.submittedIndexCount, 5);
        expect(plan.submittedStride, 3, reason: 'effective ceil(12/5)');
        expect(plan.submittedPointCount, lessThan(plan.visibleChunkPointCount));
        final chunks = f.chunks.chunks;
        // C = chunk 0 (indices 8..11), A = chunk 1 (0..4), B = chunk 2 (5..7).
        expect(
          countIn(submittedSet(plan), chunks[0].displayIndices.toList()),
          2,
        );
        expect(
          countIn(submittedSet(plan), chunks[1].displayIndices.toList()),
          2,
        );
        expect(
          countIn(submittedSet(plan), chunks[2].displayIndices.toList()),
          1,
        );
        // Every chunk's submitted indices are exactly the prefix of its stable
        // hash samplingOrder (per-chunk, not a global ordinal phase).
        for (final c in chunks) {
          final selected = [
            for (var i = 0; i < plan.submittedIndexCount; i++)
              if (c.displayIndices.contains(plan.submittedDisplayIndices[i]))
                plan.submittedDisplayIndices[i],
          ];
          expect(selected, c.samplingOrder.sublist(0, selected.length));
        }
        final beforeB = {
          for (final i in chunks[2].samplingOrder)
            if (submittedSet(plan).contains(i)) i,
        };
        final beforeC = {
          for (final i in chunks[0].samplingOrder)
            if (submittedSet(plan).contains(i)) i,
        };
        expect(beforeB, isNotEmpty);
        expect(beforeC, isNotEmpty);

        // Append 3 new points to chunk A only (x=30? no: x=4.5..5.5 stays in
        // chunk A's 10 m cell). Chunks C and B are untouched by the append.
        final points = <Point3D>[
          ...f.points,
          _p(4.5, 0, 0),
          _p(5.0, 0, 0),
          _p(5.5, 0, 0),
        ];
        f.chunks.appendDisplayRange(points, startIndex: 12, count: 3);
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(halfWidth: 40),
          staticPointLimit: 5,
        );
        expect(plan.submittedPointCount, 5);
        expect(f.chunks.chunks[1].lastAppendEpoch, f.chunks.appendEpoch);
        final after = submittedSet(plan);
        for (final i in beforeB) {
          expect(
            after.contains(i),
            isTrue,
            reason:
                'append to chunk A must not disturb chunk B selected prefix',
          );
        }
        for (final i in beforeC) {
          expect(
            after.contains(i),
            isTrue,
            reason:
                'append to chunk A must not disturb chunk C selected prefix',
          );
        }
        // Old relative order in untouched chunks is preserved too.
        expect(
          [
            for (final i in plan.submittedDisplayIndices.sublist(
              0,
              plan.submittedIndexCount,
            ))
              if (chunks[2].displayIndices.contains(i)) i,
          ],
          [
            for (final i in chunks[2].samplingOrder)
              if (beforeB.contains(i)) i,
          ],
        );
        // A's prefix is re-derived from its new stable order (new points may
        // enter by hash priority; old A tails may leave) — never global rephase.
        final aSelected = [
          for (var i = 0; i < plan.submittedIndexCount; i++)
            if (chunks[1].displayIndices.contains(
              plan.submittedDisplayIndices[i],
            ))
              plan.submittedDisplayIndices[i],
        ];
        expect(aSelected, chunks[1].samplingOrder.sublist(0, aSelected.length));
      },
    );

    test(
      'frontier append into a NEW visible chunk gets its reserved share; non-frontier chunks keep quota except a bounded tail trim; total stays at budget',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(halfWidth: 40),
          staticPointLimit: 5,
        );
        expect(plan.submittedPointCount, 5);
        final chunks = f.chunks.chunks;
        final beforeB = {
          for (final i in chunks[2].samplingOrder)
            if (submittedSet(plan).contains(i)) i,
        };
        final beforeA = {
          for (final i in chunks[1].samplingOrder)
            if (submittedSet(plan).contains(i)) i,
        };

        // New frontier at x=30..31 → a NEW chunk D. (ViewerChunkConfig clamps
        // the explicit 10 m cell to maxCellMeters=8 m; 30..31 stays in one
        // 8 m cell ix=3; choose all three inside it.)
        final points = <Point3D>[
          ...f.points,
          _p(30.0, 0, 0),
          _p(30.5, 0, 0),
          _p(31.0, 0, 0),
        ];
        f.chunks.appendDisplayRange(points, startIndex: 12, count: 3);
        expect(chunks.length, 4);
        final d = chunks[3];
        expect(d.lastAppendEpoch, f.chunks.appendEpoch);
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(halfWidth: 40),
          staticPointLimit: 5,
        );
        // Budget 5: old sticky quotas C=2,A=2,B=1. New frontier D (3 pts)
        // gets base 1 + reserved share (10% of 5 → 1) = 1; total 6 → trim 1
        // from the largest non-frontier quota (C 2→1). A and B untouched.
        final after = submittedSet(plan);
        expect(plan.submittedPointCount, 5);
        expect(plan.visibleChunkCount, 4);
        expect(
          after.contains(d.samplingOrder[0]),
          isTrue,
          reason: 'frontier chunk D must get its reserved quota immediately',
        );
        expect(countIn(after, d.displayIndices.toList()), 1);
        for (final i in beforeA) {
          expect(after.contains(i), isTrue);
        }
        for (final i in beforeB) {
          expect(after.contains(i), isTrue);
        }
        // C lost exactly its tail (largest non-frontier quota trimmed first).
        expect(countIn(after, chunks[0].displayIndices.toList()), 1);
        expect(plan.submittedPointCount, lessThanOrEqualTo(plan.pointBudget));
        expect(plan.submittedStride, greaterThan(1));
      },
    );

    test(
      'live-follow culling hysteresis: chunks leaving the frustum are held for visibilityHoldFrames then dropped; hold=0 is exact Phase 1 culling',
      () {
        final f = _fixture();
        final s = PointCloudRenderScheduler();
        // Frame 1: all chunks raw-visible (null frustum).
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          visibilityHoldFrames: 2,
        );
        expect(plan.visibleChunkCount, 3);
        expect(plan.rawVisibleChunkCount, 3);
        expect(plan.submittedPointCount, 12);
        // Frame 2: only chunk A is raw-visible; C and B are held (last seen 1).
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          visibilityHoldFrames: 2,
        );
        expect(plan.rawVisibleChunkCount, 1);
        expect(plan.visibleChunkCount, 3, reason: 'C and B held for 2 frames');
        // Frame 3: still within hold (frame - lastSeen = 2 <= 2).
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          visibilityHoldFrames: 2,
        );
        expect(plan.rawVisibleChunkCount, 1);
        expect(plan.visibleChunkCount, 3);
        // Frame 4: expired (frame - lastSeen = 3 > 2) → only raw-visible A.
        plan = s.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          visibilityHoldFrames: 2,
        );
        expect(plan.rawVisibleChunkCount, 1);
        expect(plan.visibleChunkCount, 1);
        expect(plan.visibleChunkPointCount, 5);
        expect(plan.submittedPointCount, 5);

        // Static/non-live frames pass hold=0: exact culling immediately.
        final s2 = PointCloudRenderScheduler();
        s2.update(
          chunkManager: f.chunks,
          frustum: null,
          visibilityHoldFrames: 0,
        );
        final strict = s2.update(
          chunkManager: f.chunks,
          frustum: _frustum(),
          visibilityHoldFrames: 0,
        );
        expect(strict.rawVisibleChunkCount, 1);
        expect(strict.visibleChunkCount, 1);
        expect(strict.visibleChunkPointCount, 5);
      },
    );

    test(
      'budget fill is continuous (no integer-stride density cliff): 3001 candidates → exactly 1000 submitted; adding 500 more keeps 1000 (not a sudden half-density set)',
      () {
        final points = <Point3D>[
          for (var i = 0; i < 3001; i++) _p(i * 0.001, 0, 0),
        ];
        final cm = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 10),
        );
        cm.buildFromDisplayPoints(points);
        final s = PointCloudRenderScheduler();
        var plan = s.update(
          chunkManager: cm,
          frustum: null,
          staticPointLimit: 1000,
        );
        expect(plan.submittedPointCount, 1000);
        expect(plan.submittedStride, 4, reason: 'effective ceil(3001/1000)');
        expect(plan.pointBudget, 1000);
        final before = {
          for (var i = 0; i < plan.submittedIndexCount; i++)
            plan.submittedDisplayIndices[i],
        };
        // 500 more points in the SAME chunk and frontier: budget stays 1000
        // (old code would jump from stride 4→1k-ish to a different density /
        // global rephase). The set is retained (hash-prefix boundary only).
        final more = <Point3D>[...points];
        for (var i = 0; i < 500; i++) {
          final x = i * 0.001; // same positions → same voxel/chunk, new indices
          more.add(_p(x, 0, 0));
        }
        // Note: duplicate positions are allowed by ChunkManager (it buckets
        // indices, not points); candidates grow 3001 → 3501.
        cm.appendDisplayRange(more, startIndex: 3001, count: 500);
        plan = s.update(
          chunkManager: cm,
          frustum: null,
          staticPointLimit: 1000,
        );
        expect(plan.submittedPointCount, 1000);
        expect(plan.pointBudget, 1000);
        final after = {
          for (var i = 0; i < plan.submittedIndexCount; i++)
            plan.submittedDisplayIndices[i],
        };
        var retained = 0;
        for (final i in before) {
          if (after.contains(i)) retained++;
        }
        // Hash-priority insertion of 500 new points into the SAME chunk
        // displaces ~500 * (1000/3501) ≈ 143 old prefix points; the other
        // ~857 old selected points stay, and the budget stays continuously at
        // 1000 (no integer-stride cliff / half-density set). New points get
        // their proportional/frontier hash share (~143 shown immediately).
        expect(
          retained,
          greaterThanOrEqualTo(800),
          reason: 'old prefix largely retained; bounded hash displacement only',
        );
        expect(after.length - retained, inInclusiveRange(100, 200));
      },
    );
  });
  test(
    'v0.32 uniformInteraction: evenly spaced subset in candidate order, not hash-random',
    () {
      final f = _fixture();
      final s = PointCloudRenderScheduler();
      // Candidate ordinal order = visible chunk order [C(8..11), A(0..4), B(5..7)]
      // = [8, 9, 10, 11, 0, 1, 2, 3, 4, 5, 6, 7]; budget 4 of 12.
      final plan = s.update(
        chunkManager: f.chunks,
        frustum: null,
        interacting: true,
        interactionPointLimit: 4,
        uniformInteraction: true,
      );
      expect(plan.stableSampling, isTrue);
      expect(plan.interacting, isTrue);
      expect(plan.submittedPointCount, 4);
      expect(
        plan.submittedDisplayIndices
            .sublist(0, plan.submittedIndexCount)
            .toList(),
        <int>[10, 1, 4, 7],
        reason:
            'Bresenham stride selects every 3rd ordinal evenly (not hash order)',
      );
      // Static / non-uniform calls keep the P2.7 stable-hash path: the same
      // budget must not accidentally use the uniform branch when the flag is false.
      final stable = s.update(
        chunkManager: f.chunks,
        frustum: null,
        interacting: true,
        interactionPointLimit: 4,
      );
      expect(stable.submittedPointCount, 4);
      expect(stable.interacting, isTrue);
    },
  );

  test(
    'v0.58 hierarchical post-view water-fills a uniform per-chunk cap (10 each here)',
    () {
      final points = <Point3D>[
        for (final baseX in const <double>[-20, 0, 20])
          for (var iz = 0; iz < 3; iz++)
            for (var iy = 0; iy < 3; iy++)
              for (var ix = 0; ix < 3; ix++)
                _p(baseX + ix * 0.1, iy * 0.1, iz * 0.1),
      ];
      final cm = ChunkManager(
        config: const ViewerChunkConfig(cellSizeMeters: 8),
      );
      cm.setHierarchicalSampling(true);
      cm.buildFromDisplayPoints(points);
      expect(cm.chunks, hasLength(3));
      expect(cm.chunks.every((c) => c.pointCount == 27), isTrue);

      // 81 candidates, budget 30 → the largest uniform cap fitting the budget
      // is 10 per chunk; every chunk keeps its first ten hierarchical points.
      final plan = PointCloudRenderScheduler().update(
        chunkManager: cm,
        frustum: null,
        staticPointLimit: 30,
      );
      expect(plan.submittedPointCount, 30);
      final selected = <int>{
        for (var i = 0; i < plan.submittedIndexCount; i++)
          plan.submittedDisplayIndices[i],
      };
      for (final chunk in cm.chunks) {
        var count = 0;
        for (final index in chunk.displayIndices) {
          if (selected.contains(index)) count++;
        }
        expect(
          count,
          10,
          reason: 'chunk #${chunk.id} must get the uniform cap',
        );
        for (var i = 0; i < 9; i++) {
          expect(
            selected.contains(chunk.samplingOrder[i]),
            isTrue,
            reason:
                'first nine hierarchical points cover the root + all octants',
          );
        }
      }
    },
  );

  test(
    'v0.58 density cap keeps sparse chunks whole and thins dense chunks equally',
    () {
      final points = <Point3D>[
        // Sparse 8 m cell: only three points.
        _p(0, 0, 0),
        _p(0.1, 0, 0),
        _p(0.2, 0, 0),
        // Two dense 8 m cells: 100 points each.
        for (var i = 0; i < 100; i++)
          _p(20 + (i % 10) * 0.05, (i ~/ 10) * 0.05, 0),
        for (var i = 0; i < 100; i++)
          _p(-20 - (i % 10) * 0.05, (i ~/ 10) * 0.05, 0),
      ];
      final cm = ChunkManager(
        config: const ViewerChunkConfig(cellSizeMeters: 8),
      );
      cm.setHierarchicalSampling(true);
      cm.buildFromDisplayPoints(points);
      expect(cm.chunks, hasLength(3));
      final sparse = cm.chunks.firstWhere((c) => c.pointCount == 3);
      final dense = cm.chunks.where((c) => c.pointCount == 100).toList();
      expect(dense, hasLength(2));

      // Budget 53 → cap 25: 3 sparse points + 25 + 25. The old proportional
      // quota thinned the sparse chunk too and left dense chunks much denser.
      final plan = PointCloudRenderScheduler().update(
        chunkManager: cm,
        frustum: null,
        staticPointLimit: 53,
      );
      expect(plan.submittedPointCount, 53);
      final selected = <int>{
        for (var i = 0; i < plan.submittedIndexCount; i++)
          plan.submittedDisplayIndices[i],
      };
      expect(
        sparse.displayIndices.every(selected.contains),
        isTrue,
        reason: 'a sparse chunk below the cap must keep every point',
      );
      for (final chunk in dense) {
        var count = 0;
        for (final index in chunk.displayIndices) {
          if (selected.contains(index)) count++;
        }
        expect(count, 25, reason: 'each equally dense chunk gets the same cap');
      }
    },
  );
}
