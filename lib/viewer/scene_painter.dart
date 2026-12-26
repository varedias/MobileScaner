// Single-instance scene painter for the embedded Capture PCD viewer.
//
// The projection/matrix maths, figure painting and `drawVertices` call are
// ported from ditredi 1.0.4's `CanvasModelPainter`
// (lib/src/painter/canvas_model_painter.dart). We do NOT use the stock
// `DiTreDi` widget here: its `build()` constructs a new `CanvasModelPainter`
// whose constructor does `_controller.addListener(() { _isDirty = true; })`
// and never removes that listener. With a live host that rebuilds constantly
// (350 ms status polls, 2 s snapshots, selection, gestures) every rebuild would
// leak a multi-megabyte painter + its typed buffers on the camera controller
// until the process OOMs. Instead one `PointCloudScenePainter` is created per
// `PointCloudViewer` State and kept for the widget lifetime; it repaints via
// `super(repaint: Listenable.merge([sceneRepaint, camera]))` (RenderCustomPaint
// attaches/detaches that listener; there is no manual addListener here) and
// reuses its typed vertex/colour/z-index buffers across paints, reallocating
// only when the vertex count changes.
//
// Only the flat draw path (`supportZIndex: false`, as configured by the
// Capture controller) is implemented — the viewer config always disables
// z-index sorting.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ditredi/ditredi.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'viewer_perf_probe.dart';
import 'viewer_projection.dart';

/// Counts how many [PointCloudScenePainter] instances have been constructed.
/// Regression tests assert this stays at 1 while the viewer is rebuilt,
/// notified and interacted with (a leaking implementation grew it per build).
int scenePainterCreations = 0;

/// Owns the ditredi projection and paints the current figures into one reused
/// vertex buffer. One instance per [PointCloudViewer] State.
class PointCloudScenePainter extends CustomPainter implements PaintViewPort {
  PointCloudScenePainter({
    required this.camera,
    required this.config,
    required List<Model3D> Function() figuresBuilder,
    required vm.Aabb3 Function() boundsBuilder,
    required Listenable repaint,
    bool Function()? perspectiveBuilder,
    vm.Matrix4? Function()? matrixOverrideBuilder,
    bool Function()? depthClipBuilder,
  }) : _figuresBuilder = figuresBuilder,
       _boundsBuilder = boundsBuilder,
       _usePerspective = perspectiveBuilder ?? (() => config.perspective),
       _matrixOverrideBuilder = matrixOverrideBuilder,
       _depthClip = depthClipBuilder ?? (() => false),
       super(repaint: repaint) {
    scenePainterCreations++;
  }

  /// Shared ditredi camera (rotation / translation / userScale / modelScale).
  final DiTreDiController camera;

  /// Viewer config (default point width / colours; projection comes from
  /// [_usePerspective] so 正交/透视 can be toggled without recreating the
  /// painter).
  final DiTreDiConfig config;

  /// Live projection getter: true = perspective, false = orthographic (0.24
  /// default). Read on every paint so toggling 透视投影 only needs a repaint.
  final bool Function() _usePerspective;

  /// 0.26: optional full-matrix override for the first-person camera
  /// (origin / live device-follow). Returns null when no first-person camera is
  /// active → the original orbit/Euler matrix path below is used unchanged.
  final vm.Matrix4? Function()? _matrixOverrideBuilder;

  /// 0.26: first-person matrices map depth to NDC [−1, 1] (near/far planes), so
  /// visibility must additionally require z within that range. Free-orbit
  /// projection keeps its original pixel-space z / viewport behaviour.
  final bool Function() _depthClip;

  final List<Model3D> Function() _figuresBuilder;
  final vm.Aabb3 Function() _boundsBuilder;

  final vm.Matrix4 _matrix = vm.Matrix4.zero();
  final ui.Paint _paint = ui.Paint()..isAntiAlias = true;

  // Reused across paints; reallocated only when the vertex count changes.
  Float32List _vertices = Float32List(0);
  Int32List _colors = Int32List(0);
  Float32List _zIndices = Float32List(0);

  double _viewPortWidth = 0;
  double _viewPortHeight = 0;

  /// Number of times [paint] ran (tests: camera gestures must trigger repaints
  /// without recreating the painter).
  int paintCount = 0;

  /// Vertex count of the last painted frame (tests / diagnostics).
  int lastVertexCount = 0;

  @override
  void paint(Canvas canvas, Size size) {
    // P2-0 probe wrapper: the real implementation is below; without the
    // PT_PERF_PROBE dart-define this is a single false branch and does not
    // change paints/allocations on the disabled path.
    if (!ViewerPerfProbe.enabled) {
      _paintImpl(canvas, size);
      return;
    }
    final sw = Stopwatch()..start();
    _paintImpl(canvas, size);
    ViewerPerfProbe.event(
      'paint',
      sw.elapsedMicroseconds,
      fields: <String, int>{'vertices': lastVertexCount},
    );
  }

  void _paintImpl(Canvas canvas, Size size) {
    paintCount++;
    final figures = _figuresBuilder();
    if (figures.isEmpty) {
      lastVertexCount = 0;
      return;
    }
    final bounds = _boundsBuilder();

    _viewPortWidth = size.width / 2;
    _viewPortHeight = size.height / 2;
    if (_viewPortWidth <= 0 || _viewPortHeight <= 0) return;

    // Mirror CanvasModelPainter._setupBounds: the model scale is derived from
    // the supplied bounds so it tracks the latest scene (pivot / cloud changes).
    // Shared with the controller's picking/selection matrix and the render
    // scheduler's ViewerFrustum so drawing and culling use the same projection.
    prepareViewerCameraScale(
      camera,
      bounds,
      viewportWidth: size.width,
      viewportHeight: size.height,
    );

    _matrix.setIdentity();
    final override = _matrixOverrideBuilder?.call();
    if (override != null) {
      // 0.25 device-pose camera: camera basis (right/up/−forward) around the
      // device position; pivot-relative vertices arrive already translated by
      // -pivot (pivot == device pose position). No orbit Euler involved.
      _matrix.setFrom(override);
    } else {
      // Phase 1: same shared builder as the controller's picking / selection
      // matrix and the scheduler's ViewerFrustum (viewer_projection.dart).
      _matrix.setFrom(
        composeOrbitViewMatrix(camera, bounds, perspective: _usePerspective()),
      );
    }

    var verticesCount = 0;
    for (final figure in figures) {
      verticesCount += figure.verticesCount();
    }
    lastVertexCount = verticesCount;
    if (verticesCount <= 0) return;

    // Reuse the typed buffers; only resize when the frame's vertex count
    // changes (e.g. snapshot load, selection filter, interaction downsample).
    if (_vertices.length != verticesCount * 2) {
      _vertices = Float32List(verticesCount * 2);
    }
    if (_colors.length != verticesCount) {
      _colors = Int32List(verticesCount);
    }
    final zIndexCount = verticesCount ~/ 3;
    if (_zIndices.length != zIndexCount) {
      _zIndices = Float32List(zIndexCount);
    }

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(_viewPortWidth, _viewPortHeight);

    var vertexIndex = 0;
    for (final figure in figures) {
      figure.paint(
        config,
        camera,
        this,
        figure,
        _matrix,
        vertexIndex,
        _zIndices,
        _colors,
        _vertices,
      );
      vertexIndex += figure.verticesCount();
    }

    // Flat draw (Capture sets supportZIndex: false): vertices + colours are
    // submitted exactly like ditredi's CanvasModelPainter._drawFlat.
    canvas.drawVertices(
      ui.Vertices.raw(ui.VertexMode.triangles, _vertices, colors: _colors),
      BlendMode.dst,
      _paint,
    );
    canvas.restore();
  }

  // --- PaintViewPort (same visibility rules as CanvasModelPainter) -----------

  @override
  bool isVectorVisible(vm.Vector3 vector) {
    if (_depthClip()) {
      // First-person near/far planes (NDC z ∈ [−1,1]) + viewport bounds.
      if (!(vector.z >= -1.000001 && vector.z <= 1.000001)) return false;
    } else if (vector.z > kViewerOrbitMaxDepth) {
      return false;
    }
    return vector.x >= -_viewPortWidth &&
        vector.x <= _viewPortWidth &&
        vector.y >= -_viewPortHeight &&
        vector.y <= _viewPortHeight;
  }

  @override
  bool isLineVisible(vm.Vector3 a, vm.Vector3 b) {
    if (a.x < -_viewPortWidth && b.x < -_viewPortWidth) return false;
    if (a.x > _viewPortWidth && b.x > _viewPortWidth) return false;
    if (a.y < -_viewPortHeight && b.y < -_viewPortHeight) return false;
    if (a.y > _viewPortHeight && b.y > _viewPortHeight) return false;
    if (_depthClip()) {
      if (a.z < -1.000001 || a.z > 1.000001) return false;
      if (b.z < -1.000001 || b.z > 1.000001) return false;
    } else if (a.z > kViewerOrbitMaxDepth || b.z > kViewerOrbitMaxDepth) {
      return false;
    }
    return true;
  }

  @override
  bool isTriangleVisible(vm.Triangle t) {
    return isLineVisible(t.point0, t.point1) ||
        isLineVisible(t.point1, t.point2) ||
        isLineVisible(t.point2, t.point0);
  }

  @override
  bool shouldRepaint(covariant PointCloudScenePainter oldDelegate) {
    // A rebuilt State always creates a new painter instance → repaint. While
    // the same instance is attached, repaints come from the `repaint`
    // Listenable (scene changes + camera), never from host rebuilds.
    return oldDelegate != this;
  }
}
