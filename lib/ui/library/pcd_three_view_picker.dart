// v0.37 P1+P2 — dedicated three-view point picker for measurement tools.
//
// Three gravity-aligned orthographic views (俯视/正视/侧视) replace the single
// perspective crosshair while picking: points with identical projection in one
// view separate in the others. Candidates are highlighted in ALL views with
// the same point identity; tapping a highlighted candidate in another view
// switches to that exact point.
//
// P2 feature candidates (low-risk, user-confirmed, never auto-applied):
//   * 最高 / 最低 along up (actual point)
//   * OBB 8 corners (synthetic exact corners, when OBB is valid)
//   * 2D convex-hull vertices of each view (actual points, up to 8 per view)
// They are drawn as amber diamonds in every view and can be cycled with 「特征」.
//
// The widget is intentionally lightweight: it does NOT instantiate three
// PointCloudViewerControllers. Reference points are drawn with a stride
// (≤~22k dots per view); hit testing / candidates always scan the complete
// range passed in by the page (selection or all display points).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../measure/g1_geometry.dart';
import '../files/capture_style.dart';

const Color _kBg = Color(0xFF0B1220);
const Color _kPanel = Color(0xFF101A2B);
const Color _kAccent = Color(0xFF22D3EE);
const Color _kFeature = Color(0xFFFFB300);
const Color _kDraft = Color(0xFFFB923C);

/// Orthographic view transform: screen = size/2 + (coord - dataCenter) * scale + pan
/// (screen y is inverted: larger world y is higher on screen).
class ThreeViewTransform {
  const ThreeViewTransform({
    required this.dataCenter,
    required this.scale,
    this.pan = Offset.zero,
  });

  final Offset dataCenter;
  final double scale;
  final Offset pan;

  Offset toScreen(double x, double y, Size size) => Offset(
    size.width / 2 + (x - dataCenter.dx) * scale + pan.dx,
    size.height / 2 - (y - dataCenter.dy) * scale + pan.dy,
  );

  (double, double) toData(Offset local, Size size) {
    final dx = (local.dx - size.width / 2 - pan.dx) / scale + dataCenter.dx;
    final dy = -(local.dy - size.height / 2 - pan.dy) / scale + dataCenter.dy;
    return (dx, dy);
  }

  /// Fits the data bounds into [size] with [padding] screen pixels on each side.
  static ThreeViewTransform fit({
    required double minX,
    required double maxX,
    required double minY,
    required double maxY,
    required Size size,
    double padding = 14,
  }) {
    final spanX = math.max(maxX - minX, 1e-6);
    final spanY = math.max(maxY - minY, 1e-6);
    final availW = math.max(size.width - padding * 2, 8.0);
    final availH = math.max(size.height - padding * 2, 8.0);
    var s = math.min(availW / spanX, availH / spanY);
    if (!s.isFinite || s <= 0) s = 1.0;
    return ThreeViewTransform(
      dataCenter: Offset((minX + maxX) / 2, (minY + maxY) / 2),
      scale: s,
    );
  }
}

class _Pick {
  const _Pick({
    required this.source,
    required this.label,
    this.isFeature = false,
  });

  final vm.Vector3 source;
  final String label;
  final bool isFeature;
}

class _Feature {
  const _Feature({
    required this.source,
    required this.label,
    required this.u,
    required this.v,
    required this.h,
    this.isObb = false,
  });

  final vm.Vector3 source;
  final String label;
  final double u;
  final double v;
  final double h;
  final bool isObb;
}

class PcdThreeViewPicker extends StatefulWidget {
  const PcdThreeViewPicker({
    super.key,
    required this.points,
    required this.up,
    required this.stepLabel,
    required this.token,
    required this.onConfirm,
    required this.onClose,
  });

  /// Range source-world points (selection if active, otherwise all display).
  final List<vm.Vector3> points;

  /// Gravity-up (source world); views are aligned to it.
  final vm.Vector3 up;

  /// e.g. `第 1 点`, `角度 2/3`, `基准 1/3`, `面积 2`.
  final String stepLabel;

  /// Changes when a point is confirmed → candidate selection resets.
  final int token;

  final ValueChanged<vm.Vector3> onConfirm;
  final VoidCallback onClose;

  @override
  State<PcdThreeViewPicker> createState() => _PcdThreeViewPickerState();
}

class _PcdThreeViewPickerState extends State<PcdThreeViewPicker> {
  late List<vm.Vector3> _points;
  late Float32List _u;
  late Float32List _v;
  late Float32List _h;
  late vm.Vector3 _up;
  late vm.Vector3 _e1;
  late vm.Vector3 _e2;

  final List<_Feature> _features = <_Feature>[];
  List<_Pick> _candidates = const <_Pick>[];
  int _active = 0;
  int _featureCursor = -1;

  final List<ThreeViewTransform?> _transforms =
      List<ThreeViewTransform?>.filled(3, null);
  final List<Size> _viewSizes = List<Size>.filled(3, Size.zero);
  ThreeViewTransform? _scaleStart;
  Offset _scaleStartFocal = Offset.zero;

  static const List<String> _viewKeys = <String>['top', 'front', 'side'];
  static const List<String> _viewTitles = <String>['俯视', '正视', '侧视'];
  static const List<String> _viewSubtitles = <String>['水平面', 'e1–高度', 'e2–高度'];

  @override
  void initState() {
    super.initState();
    _loadPoints();
  }

  @override
  void didUpdateWidget(covariant PcdThreeViewPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.points, widget.points) ||
        oldWidget.up != widget.up) {
      _loadPoints();
      return;
    }
    if (oldWidget.token != widget.token) {
      _candidates = const <_Pick>[];
      _active = 0;
      _featureCursor = -1;
    }
  }

  void _loadPoints() {
    _points = widget.points;
    final n = _points.length;
    _u = Float32List(n);
    _v = Float32List(n);
    _h = Float32List(n);
    _up = _normalizedUp(widget.up);
    _e1 = _firstHorizontal(_up);
    _e2 = _up.cross(_e1)..normalize();
    for (var i = 0; i < n; i++) {
      final p = _points[i];
      _u[i] = p.dot(_e1);
      _v[i] = p.dot(_e2);
      _h[i] = p.dot(_up);
    }
    _transforms.fillRange(0, 3, null);
    _viewSizes.fillRange(0, 3, Size.zero);
    _candidates = const <_Pick>[];
    _active = 0;
    _featureCursor = -1;
    _buildFeatures();
  }

  static vm.Vector3 _normalizedUp(vm.Vector3 up) {
    final v = vm.Vector3.copy(up);
    if (!v.x.isFinite || !v.y.isFinite || !v.z.isFinite || v.length2 < 1e-12) {
      return vm.Vector3(0, 0, 1);
    }
    return v..normalize();
  }

  static vm.Vector3 _firstHorizontal(vm.Vector3 up) {
    var e = vm.Vector3(1, 0, 0) - up * up.x;
    if (e.length2 < 1e-9) {
      e = vm.Vector3(0, 1, 0) - up * up.y;
    }
    if (e.length2 < 1e-9) {
      e = vm.Vector3(0, 0, 1) - up * up.z;
    }
    return e..normalize();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  (double, double) _coord(int view, int i) {
    switch (view) {
      case 0:
        return (_u[i], _v[i]);
      case 1:
        return (_u[i], _h[i]);
      default:
        return (_v[i], _h[i]);
    }
  }

  (double, double) _featureCoord(int view, _Feature f) {
    switch (view) {
      case 0:
        return (f.u, f.v);
      case 1:
        return (f.u, f.h);
      default:
        return (f.v, f.h);
    }
  }

  void _buildFeatures() {
    _features.clear();
    if (_points.isEmpty) return;
    var hi = 0;
    var lo = 0;
    for (var i = 1; i < _points.length; i++) {
      if (_h[i] > _h[hi]) hi = i;
      if (_h[i] < _h[lo]) lo = i;
    }
    _addFeature(
      _Feature(
        source: vm.Vector3.copy(_points[hi]),
        label: '最高',
        u: _u[hi],
        v: _v[hi],
        h: _h[hi],
      ),
    );
    if (lo != hi) {
      _addFeature(
        _Feature(
          source: vm.Vector3.copy(_points[lo]),
          label: '最低',
          u: _u[lo],
          v: _v[lo],
          h: _h[lo],
        ),
      );
    }
    // OBB corners (synthetic, exact corners of the oriented bounding box).
    final obb = measureObbVolume(_points, up: _up);
    if (obb != null) {
      for (var i = 0; i < obb.corners.length; i++) {
        final c = obb.corners[i];
        _addFeature(
          _Feature(
            source: vm.Vector3.copy(c),
            label: 'OBB ${i + 1}',
            u: c.dot(_e1),
            v: c.dot(_e2),
            h: c.dot(_up),
            isObb: true,
          ),
        );
      }
    }
    // 2D convex-hull vertices of each view (actual range points, sampled for
    // speed; up to 8 per view).
    final n = _points.length;
    final stride = math.max(1, n ~/ 12000);
    final sample = <int>[];
    for (var i = 0; i < n; i += stride) {
      sample.add(i);
    }
    if (sample.length > 3) {
      final seen = <String>{
        for (final f in _features)
          '${(f.source.x * 100).round()}/${(f.source.y * 100).round()}/${(f.source.z * 100).round()}',
      };
      for (var view = 0; view < 3; view++) {
        final pts = <(double, double)>[for (final i in sample) _coord(view, i)];
        final hull = _convexHullIndices(pts);
        if (hull.isEmpty) continue;
        final take = math.min(8, hull.length);
        for (var k = 0; k < take; k++) {
          final localIdx = hull[(k * hull.length / take).floor()];
          final idx = sample[localIdx];
          final key =
              '${(_points[idx].x * 100).round()}/${(_points[idx].y * 100).round()}/${(_points[idx].z * 100).round()}';
          if (!seen.add(key)) continue;
          _addFeature(
            _Feature(
              source: vm.Vector3.copy(_points[idx]),
              label: '${_viewTitles[view]}轮廓',
              u: _u[idx],
              v: _v[idx],
              h: _h[idx],
            ),
          );
        }
      }
    }
  }

  void _addFeature(_Feature f) {
    if (_features.length >= 48) return;
    _features.add(f);
  }

  static List<int> _convexHullIndices(List<(double, double)> pts) {
    if (pts.length < 3) return const <int>[];
    final order = List<int>.generate(pts.length, (i) => i)
      ..sort((a, b) {
        final c = pts[a].$1.compareTo(pts[b].$1);
        return c != 0 ? c : pts[a].$2.compareTo(pts[b].$2);
      });
    double cross(int o, int a, int b) =>
        (pts[a].$1 - pts[o].$1) * (pts[b].$2 - pts[o].$2) -
        (pts[a].$2 - pts[o].$2) * (pts[b].$1 - pts[o].$1);
    final lower = <int>[];
    for (final i in order) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, i) <= 0) {
        lower.removeLast();
      }
      lower.add(i);
    }
    final upper = <int>[];
    for (var k = order.length - 1; k >= 0; k--) {
      final i = order[k];
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, i) <= 0) {
        upper.removeLast();
      }
      upper.add(i);
    }
    lower.removeLast();
    upper.removeLast();
    return <int>[...lower, ...upper];
  }

  ThreeViewTransform _ensureTransform(int view, Size size) {
    final existing = _transforms[view];
    if (existing != null && _viewSizes[view] == size) return existing;
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (var i = 0; i < _points.length; i++) {
      final (x, y) = _coord(view, i);
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    final t = ThreeViewTransform.fit(
      minX: minX.isFinite ? minX : 0,
      maxX: maxX.isFinite ? maxX : 1,
      minY: minY.isFinite ? minY : 0,
      maxY: maxY.isFinite ? maxY : 1,
      size: size,
    );
    _transforms[view] = t;
    _viewSizes[view] = size;
    return t;
  }

  void _selectFeature(int index) {
    final f = _features[index];
    setState(() {
      _featureCursor = index;
      _candidates = <_Pick>[
        _Pick(source: f.source, label: '特征 · ${f.label}', isFeature: true),
      ];
      _active = 0;
    });
  }

  void _cycleFeature() {
    if (_features.isEmpty) return;
    final next = (_featureCursor + 1) % _features.length;
    _selectFeature(next);
  }

  void _cycleCandidate() {
    if (_candidates.length > 1) {
      setState(() => _active = (_active + 1) % _candidates.length);
      return;
    }
    // A single tapped candidate (or none): cycle reliable feature candidates.
    _cycleFeature();
  }

  void _confirm() {
    if (_candidates.isEmpty) return;
    widget.onConfirm(
      _candidates[_active.clamp(0, _candidates.length - 1)].source,
    );
  }

  void _onTap(int view, Offset local, Size size) {
    final t = _ensureTransform(view, size);
    // 1) existing candidate marker in this view (cross-view candidate picking)
    for (var i = 0; i < _candidates.length; i++) {
      final (x, y) = _sourceCoord(view, _candidates[i].source);
      final s = t.toScreen(x, y, size);
      if ((s - local).distance <= 14) {
        setState(() => _active = i);
        return;
      }
    }
    // 2) P2 feature marker in this view
    for (var i = 0; i < _features.length; i++) {
      final f = _features[i];
      final (x, y) = _featureCoord(view, f);
      final s = t.toScreen(x, y, size);
      if ((s - local).distance <= 12) {
        _selectFeature(i);
        return;
      }
    }
    // 3) fresh candidate search around the tapped position in this view
    final picked = <({int index, double d2})>[];
    for (var i = 0; i < _points.length; i++) {
      final (x, y) = _coord(view, i);
      final s = t.toScreen(x, y, size);
      final dx = s.dx - local.dx;
      final dy = s.dy - local.dy;
      final d2 = dx * dx + dy * dy;
      if (d2 <= 22 * 22) picked.add((index: i, d2: d2));
    }
    picked.sort((a, b) {
      final c = a.d2.compareTo(b.d2);
      return c != 0 ? c : a.index.compareTo(b.index);
    });
    final take = math.min(12, picked.length);
    setState(() {
      _featureCursor = -1;
      _candidates = <_Pick>[
        for (var k = 0; k < take; k++)
          _Pick(source: _points[picked[k].index], label: '候选 ${k + 1}/$take'),
      ];
      _active = 0;
    });
  }

  (double, double) _sourceCoord(int view, vm.Vector3 p) {
    final u = p.dot(_e1);
    final v = p.dot(_e2);
    final h = p.dot(_up);
    switch (view) {
      case 0:
        return (u, v);
      case 1:
        return (u, h);
      default:
        return (v, h);
    }
  }

  String get _candidateText {
    if (_candidates.isEmpty) return '点选';
    if (_candidates[_active].isFeature) return _candidates[_active].label;
    if (_candidates.length == 1) return '候选 1/1';
    return '候选 ${_active + 1}/${_candidates.length}';
  }

  String get _coordsText {
    if (_candidates.isEmpty) return 'X —  Y —  Z —';
    final p = _candidates[_active].source;
    return 'X ${p.x.toStringAsFixed(2)}  Y ${p.y.toStringAsFixed(2)}  Z ${p.z.toStringAsFixed(2)} m';
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    return Material(
      key: const ValueKey<String>('pcd-three-view-picker'),
      color: _kBg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          8 + insets.left,
          6 + insets.top,
          8 + insets.right,
          6 + insets.bottom,
        ),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '三视图选点 · ${widget.stepLabel}',
                    key: const ValueKey<String>('three-view-step'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                _PickerButton(
                  key: const ValueKey<String>('three-view-feature'),
                  label: '特征',
                  icon: Icons.auto_awesome_rounded,
                  onTap: _features.isEmpty ? null : _cycleFeature,
                ),
                const SizedBox(width: 5),
                _PickerButton(
                  key: const ValueKey<String>('three-view-next'),
                  label: '换一个',
                  icon: Icons.swap_horiz_rounded,
                  onTap: _candidates.isEmpty && _features.isEmpty
                      ? null
                      : _cycleCandidate,
                ),
                const SizedBox(width: 5),
                _PickerButton(
                  key: const ValueKey<String>('three-view-confirm'),
                  label: '确认',
                  icon: Icons.check_rounded,
                  primary: true,
                  onTap: _candidates.isEmpty ? null : _confirm,
                ),
                const SizedBox(width: 5),
                _PickerButton(
                  key: const ValueKey<String>('three-view-close'),
                  label: '返回',
                  icon: Icons.close_rounded,
                  onTap: widget.onClose,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Text(
                  _candidateText,
                  key: const ValueKey<String>('three-view-candidate'),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _kAccent,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _coordsText,
                    key: const ValueKey<String>('three-view-coords'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const Text(
                  '◆ 特征  ● 候选',
                  style: TextStyle(fontSize: 10, color: Colors.white38),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Row(
                children: <Widget>[
                  for (var view = 0; view < 3; view++) ...<Widget>[
                    if (view > 0) const SizedBox(width: 6),
                    Expanded(
                      child: _ThreeViewPanel(
                        viewKey: _viewKeys[view],
                        title: _viewTitles[view],
                        subtitle: _viewSubtitles[view],
                        view: view,
                        state: this,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThreeViewPanel extends StatelessWidget {
  const _ThreeViewPanel({
    required this.viewKey,
    required this.title,
    required this.subtitle,
    required this.view,
    required this.state,
  });

  final String viewKey;
  final String title;
  final String subtitle;
  final int view;
  final _PcdThreeViewPickerState state;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final transform = size.width > 0 && size.height > 0
            ? state._ensureTransform(view, size)
            : const ThreeViewTransform(dataCenter: Offset.zero, scale: 1);
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _kPanel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                CustomPaint(
                  painter: _ThreeViewPainter(
                    state: state,
                    view: view,
                    transform: transform,
                    size: size,
                  ),
                ),
                Positioned(
                  left: 6,
                  top: 5,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xCC0B1220),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: GestureDetector(
                    key: ValueKey<String>('three-view-$viewKey'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => state._onTap(view, d.localPosition, size),
                    onScaleStart: (d) {
                      state._scaleStart = transform;
                      state._scaleStartFocal = d.localFocalPoint;
                    },
                    onScaleUpdate: (d) {
                      final start = state._scaleStart;
                      if (start == null) return;
                      final newScale = (start.scale * d.scale)
                          .clamp(start.scale * 0.25, start.scale * 40)
                          .toDouble();
                      final (fx, fy) = start.toData(
                        state._scaleStartFocal,
                        size,
                      );
                      final pan =
                          d.localFocalPoint -
                          Offset(size.width / 2, size.height / 2) -
                          Offset(
                            (fx - start.dataCenter.dx) * newScale,
                            -(fy - start.dataCenter.dy) * newScale,
                          );
                      state._transforms[view] = ThreeViewTransform(
                        dataCenter: start.dataCenter,
                        scale: newScale,
                        pan: pan,
                      );
                      state._refresh();
                    },
                    onScaleEnd: (_) => state._scaleStart = null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ThreeViewPainter extends CustomPainter {
  _ThreeViewPainter({
    required this.state,
    required this.view,
    required this.transform,
    required this.size,
  });

  final _PcdThreeViewPickerState state;
  final int view;
  final ThreeViewTransform transform;
  final Size size;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final n = state._points.length;
    if (n == 0) return;
    final stride = math.max(1, n ~/ 22000);
    final local = <Offset>[];
    for (var i = 0; i < n; i += stride) {
      final (x, y) = state._coord(view, i);
      local.add(transform.toScreen(x, y, canvasSize));
    }
    canvas.drawPoints(
      PointMode.points,
      local,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.58)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );

    // P2 feature candidates: amber diamonds (synth OBB corners included).
    final activeSource = state._candidates.isEmpty
        ? null
        : state._candidates[state._active].source;
    final activeIsFeature =
        state._candidates.isNotEmpty &&
        state._candidates[state._active].isFeature;
    for (final f in state._features) {
      final (x, y) = state._featureCoord(view, f);
      final p = transform.toScreen(x, y, canvasSize);
      final bool active =
          activeIsFeature &&
          activeSource != null &&
          (activeSource - f.source).length < 1e-5;
      _diamond(
        canvas,
        p,
        active ? _kAccent : _kFeature,
        radius: active ? 7.5 : 5.5,
      );
    }

    // Cross-view candidates: all candidates shown; active ring larger.
    for (var i = 0; i < state._candidates.length; i++) {
      final c = state._candidates[i];
      final (x, y) = state._sourceCoord(view, c.source);
      final p = transform.toScreen(x, y, canvasSize);
      final bool active = i == state._active;
      _ring(
        canvas,
        p,
        active ? _kAccent : _kDraft,
        radius: active ? 8.5 : 5.0,
        fill: active,
      );
      if (active) {
        canvas.drawCircle(p, 2.5, Paint()..color = _kAccent);
      }
    }
  }

  void _diamond(Canvas canvas, Offset p, Color color, {double radius = 5.5}) {
    final path = Path()
      ..moveTo(p.dx, p.dy - radius)
      ..lineTo(p.dx + radius, p.dy)
      ..lineTo(p.dx, p.dy + radius)
      ..lineTo(p.dx - radius, p.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xE60B1220));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    canvas.drawCircle(p, 1.6, Paint()..color = color);
  }

  void _ring(
    Canvas canvas,
    Offset p,
    Color color, {
    double radius = 5,
    bool fill = false,
  }) {
    canvas.drawCircle(
      p,
      radius + 2.5,
      Paint()..color = const Color(0xE60B1220),
    );
    if (fill) {
      canvas.drawCircle(
        p,
        radius,
        Paint()..color = color.withValues(alpha: 0.22),
      );
    }
    canvas.drawCircle(
      p,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = fill ? 2.2 : 1.6
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _ThreeViewPainter oldDelegate) => true;
}

class _PickerButton extends StatelessWidget {
  const _PickerButton({
    super.key,
    required this.label,
    required this.icon,
    this.primary = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final bg = primary
        ? (enabled ? CaptureColors.primary : CaptureColors.borderStrong)
        : Colors.white.withValues(alpha: enabled ? 0.10 : 0.04);
    final fg = primary
        ? Colors.white
        : (enabled ? Colors.white : Colors.white38);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
