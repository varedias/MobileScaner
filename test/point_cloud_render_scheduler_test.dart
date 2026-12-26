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
        expect(plan.submittedStride, 2, reason: 'ceil(12/10)');
        expect(plan.submittedPointCount, 6);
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
        // Static budget 5 on 12 candidates → stride ceil(12/5)=3 → 4 submitted.
        var plan = s.update(
          chunkManager: f.chunks,
          frustum: null,
          staticPointLimit: 5,
        );
        expect(plan.interacting, isFalse);
        expect(plan.pointBudget, 5);
        expect(plan.visibleChunkPointCount, 12);
        expect(plan.submittedStride, 3);
        expect(plan.submittedPointCount, 4);
        expect(plan.submittedPointCount, lessThan(plan.visibleChunkPointCount));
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
        // 12/10 → stride 2 → 6 submitted; visibleChunkPointCount unchanged.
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
        expect(plan.submittedPointCount, 6);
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
}
