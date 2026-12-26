// Phase 1 / P1-5: ChunkedPointCloud3D only writes the scheduler's submitted
// chunks/indices into the existing typed buffers; counts visible points with
// the same per-point visibility predicate; output matches DynamicPointCloud3D
// when everything is visible.
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:ditredi/ditredi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/chunk_manager.dart';
import 'package:pointtrail_flutter/viewer/chunked_cloud_figure.dart';
import 'package:pointtrail_flutter/viewer/dynamic_cloud_figure.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_render_scheduler.dart';
import 'package:pointtrail_flutter/viewer/viewer_projection.dart';
import 'package:pointtrail_flutter/viewer/visibility_manager.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

Point3D _p(double x, double y, double z, {double width = 2.0}) =>
    Point3D(vm.Vector3(x, y, z), width: width);

/// Same visibility predicate as PointCloudScenePainter for orbit mode
/// (x/y within half viewport, z <= 5000, no near plane).
class _Viewport implements PaintViewPort {
  _Viewport({this.halfW = 100});
  final double halfW;

  @override
  bool isVectorVisible(vm.Vector3 v) {
    if (v.z > kViewerOrbitMaxDepth) return false;
    return v.x >= -halfW && v.x <= halfW && v.y >= -100 && v.y <= 100;
  }

  @override
  bool isLineVisible(vm.Vector3 a, vm.Vector3 b) => true;

  @override
  bool isTriangleVisible(vm.Triangle t) => true;
}

class _Buffers {
  _Buffers(int vertices)
    : vertices = Float32List(vertices * 2),
      colors = Int32List(vertices),
      zIndices = Float32List(vertices ~/ 3);
  final Float32List vertices;
  final Int32List colors;
  final Float32List zIndices;
}

_Buffers _paint(Model3D figure, PaintViewPort viewport, {vm.Matrix4? matrix}) {
  final n = figure.verticesCount();
  final b = _Buffers(n);
  const config = DiTreDiConfig(defaultPointWidth: 1.5);
  final controller = DiTreDiController();
  figure.paint(
    config,
    controller,
    viewport,
    figure,
    matrix ?? vm.Matrix4.identity(),
    0,
    b.zIndices,
    b.colors,
    b.vertices,
  );
  controller.dispose();
  return b;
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
  group('P1-5 ChunkedPointCloud3D', () {
    test(
      'all visible: vertices/colours identical to DynamicPointCloud3D; one shared buffer layout',
      () {
        // All in the same 10 m cell → one chunk, so chunk order == display
        // order and output can be compared vertex-for-vertex with Dynamic.
        final points = <Point3D>[
          _p(0, 0, 0),
          _p(1, 2, 0),
          _p(2, 1, 1),
          _p(3, 0.5, 2),
          _p(4, 4, 4),
        ];
        final cm = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 10),
        );
        cm.buildFromDisplayPoints(points);
        final scheduler = PointCloudRenderScheduler();
        final plan = scheduler.update(chunkManager: cm, frustum: null);
        expect(plan.submittedPointCount, 5);
        final buf = Int32List.fromList(<int>[
          0xFFFFE600,
          0xFF4AEBFF,
          0xFF1E6BFF,
          0xFF66B0FF,
          0xFFAFD6FF,
        ]);
        final viewport = _Viewport();
        final matrix = vm.Matrix4.translationValues(1.5, -2.0, 0);
        final chunked = ChunkedPointCloud3D(
          points: points,
          chunks: cm.chunks,
          plan: plan,
          colorProvider: () => buf,
          onVisiblePointCount: (_) {},
        );
        final dynamic = DynamicPointCloud3D(
          points: points,
          colorProvider: () => buf,
        );
        expect(chunked.verticesCount(), 5 * 6);
        expect(dynamic.verticesCount(), 5 * 6);
        final a = _paint(chunked, viewport, matrix: matrix);
        final b = _paint(dynamic, viewport, matrix: matrix);
        expect(a.vertices, orderedEquals(b.vertices));
        expect(a.colors, orderedEquals(b.colors));
        expect(chunked.lastVisiblePointCount, 5);
      },
    );

    test(
      'only visible-chunk points are transformed/written; colour looked up by display index; selection mask filters',
      () {
        // Chunk A = indices 0..4 (x 0..4, cell 10 → ix 0); B = 5..7 (x 20..22).
        final points = <Point3D>[
          _p(0, 0, 0),
          _p(1, 0, 0),
          _p(2, 0, 0),
          _p(3, 0, 0),
          _p(4, 0, 0),
          _p(20, 0, 0),
          _p(21, 0, 0),
          _p(22, 0, 0),
        ];
        final cm = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 10),
        );
        cm.buildFromDisplayPoints(points);
        final scheduler = PointCloudRenderScheduler();
        final buf = Int32List(8);
        for (var i = 0; i < 8; i++) {
          buf[i] = 0xFF000000 | (i * 0x010203);
        }
        final mask = Uint8List(8)
          ..[1] = 1
          ..[3] = 1;
        final plan = scheduler.update(
          chunkManager: cm,
          frustum: _frustum(),
          selectedMask: mask,
        );
        expect(plan.visibleChunkPointCount, 5);
        expect(plan.submittedPointCount, 2);
        var visibleCb = -1;
        final fig = ChunkedPointCloud3D(
          points: points,
          chunks: cm.chunks,
          plan: plan,
          colorProvider: () => buf,
          selectedMask: mask,
          onVisiblePointCount: (n) => visibleCb = n,
        );
        expect(fig.verticesCount(), 2 * 6);
        // halfW 2.5: point 1 (x=1) visible, point 3 (x=3) clipped.
        final viewport = _Viewport(halfW: 2.5);
        final out = _paint(fig, viewport);
        expect(fig.lastVisiblePointCount, 1);
        expect(visibleCb, 1);
        // Two submitted slots: index 1 then index 3; width 2.0 → dx 1.0.
        // Slot 0 (point x=1): quad [0,2] × [-1,1]; slot 1 (x=3, clipped): zeros.
        expect(out.vertices.sublist(0, 12), <double>[
          0,
          -1,
          0,
          1,
          2,
          1,
          2,
          1,
          2,
          -1,
          0,
          -1,
        ]);
        for (var k = 0; k < 12; k++) {
          expect(
            out.vertices[12 + k],
            0.0,
            reason: 'clipped point writes zero-area vertices',
          );
        }
        // Colors use display indices 1 and 3 (not submitted slots 0/1).
        expect(out.colors.sublist(0, 6), List<int>.filled(6, buf[1]));
        // Clipped point: colours are not written (zero), same as Dynamic.
        expect(out.colors.sublist(6, 12), List<int>.filled(6, 0));
        // Chunk B is not visited at all.
        expect(
          plan.visibleChunkIndices.sublist(0, plan.visibleChunkCount),
          <int>[0],
        );
      },
    );

    test(
      'P2.7 stable gesture budget: figure paints the scheduler\'s stable prefix list (not a global ordinal stride)',
      () {
        final points = <Point3D>[
          _p(0, 0, 0),
          _p(1, 0, 0),
          _p(2, 0, 0),
          _p(3, 0, 0),
          _p(4, 0, 0),
        ];
        final cm = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 10),
        );
        cm.buildFromDisplayPoints(points);
        final scheduler = PointCloudRenderScheduler();
        final plan = scheduler.update(
          chunkManager: cm,
          frustum: null,
          interacting: true,
          interactionPointLimit: 2,
        );
        // P2.7: 5 candidates, budget 2, one chunk → base 1 + 1 extra = prefix
        // of the chunk's stable hash samplingOrder (2 of 5). The figure paints
        // exactly those indices; no ordinal modulo, and order comes from the
        // scheduler's explicit list.
        expect(plan.stableSampling, isTrue);
        expect(plan.submittedStride, 3);
        expect(plan.submittedPointCount, 2);
        expect(plan.submittedIndexCount, 2);
        final submitted = plan.submittedDisplayIndices.sublist(0, 2);
        expect(submitted, cm.chunks.single.samplingOrder.sublist(0, 2));
        final buf = Int32List(5)..fillRange(0, 5, 0xFF123456);
        final fig = ChunkedPointCloud3D(
          points: points,
          chunks: cm.chunks,
          plan: plan,
          colorProvider: () => buf,
        );
        expect(fig.verticesCount(), 2 * 6);
        final out = _paint(fig, _Viewport());
        // Identity matrix, width 2 → dx 1: each emitted point is a 2×2 quad at
        // its own x; verify both emitted indices in order.
        for (var sPos = 0; sPos < 2; sPos++) {
          final x = submitted[sPos].toDouble();
          final base = sPos * 12;
          expect(
            out.vertices.sublist(base, base + 12),
            <double>[
              x - 1,
              -1,
              x - 1,
              1,
              x + 1,
              1,
              x + 1,
              1,
              x + 1,
              -1,
              x - 1,
              -1,
            ],
            reason:
                'quad #$sPos for submitted display index ${submitted[sPos]}',
          );
        }
        expect(fig.lastVisiblePointCount, 2);
      },
    );

    test(
      'static colour fallback (no dynamic buffer) uses base point colours; null colour falls back to config.defaultColorPoints',
      () {
        final points = <Point3D>[
          Point3D(
            vm.Vector3(0, 0, 0),
            color: const Color(0xFFFF0000),
            width: 2.0,
          ),
          Point3D(vm.Vector3(1, 0, 0), width: 2.0),
          Point3D(
            vm.Vector3(2, 0, 0),
            color: const Color(0xFF00FF00),
            width: 2.0,
          ),
        ];
        final cm = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 10),
        );
        cm.buildFromDisplayPoints(points);
        final scheduler = PointCloudRenderScheduler();
        final plan = scheduler.update(chunkManager: cm, frustum: null);
        final fig = ChunkedPointCloud3D(
          points: points,
          chunks: cm.chunks,
          plan: plan,
          colorProvider: () => null,
        );
        final out = _paint(fig, _Viewport());
        expect(
          out.colors.sublist(0, 6),
          List<int>.filled(6, 0xFFFF0000.toSigned(32)),
        );
        expect(
          out.colors.sublist(6, 12),
          List<int>.filled(6, 0xFFC8C8C8.toSigned(32)),
        );
        expect(
          out.colors.sublist(12, 18),
          List<int>.filled(6, 0xFF00FF00.toSigned(32)),
        );
      },
    );

    test(
      'submittedPointCount always equals verticesCount()/6; callback reports only visible cloud points',
      () {
        final points = <Point3D>[
          _p(0, 0, 0),
          _p(1, 0, 0),
          _p(2, 0, 0),
          _p(3, 0, 0),
          _p(4, 0, 0),
          _p(20, 0, 0),
          _p(21, 0, 0),
        ];
        final cm = ChunkManager(
          config: const ViewerChunkConfig(cellSizeMeters: 10),
        );
        cm.buildFromDisplayPoints(points);
        final scheduler = PointCloudRenderScheduler();
        final buf = Int32List(7);
        var callback = -1;
        final fig = ChunkedPointCloud3D(
          points: points,
          chunks: cm.chunks,
          plan: scheduler.plan,
          colorProvider: () => buf,
          onVisiblePointCount: (n) => callback = n,
        );
        // Partial view: only chunk A visible (5 points); viewport clips x>2.5 →
        // points 0..2 visible (3), 3..4 clipped.
        scheduler.update(chunkManager: cm, frustum: _frustum());
        expect(fig.verticesCount(), 5 * 6);
        _paint(fig, _Viewport(halfW: 2.5));
        expect(fig.lastVisiblePointCount, 3);
        expect(callback, 3);
        // All chunks visible; viewport clips B (x 20..21) → still 3.
        scheduler.update(chunkManager: cm, frustum: null);
        expect(fig.verticesCount(), 7 * 6);
        _paint(fig, _Viewport(halfW: 2.5));
        expect(fig.lastVisiblePointCount, 3);
        // Gesture stride with limit 2 on 7 candidates → stride 4 → 2 submitted
        // (indices 0, 4); both visible in a wide viewport.
        scheduler.update(
          chunkManager: cm,
          frustum: null,
          interacting: true,
          interactionPointLimit: 2,
        );
        expect(fig.verticesCount(), 2 * 6);
        _paint(fig, _Viewport());
        expect(fig.lastVisiblePointCount, 2);
        expect(callback, 2);
      },
    );
  });
}
