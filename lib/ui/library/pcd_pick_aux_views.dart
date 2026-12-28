// v0.38 — two small auxiliary orthographic views shown while picking with the
// normal 3D PCD viewer: top view (e1–e2) and side view (e1–up), both zoomed to
// a local window around the current candidate point. The main 3D screen and
// all its HUD interactions stay unchanged; these insets are read-only
// (IgnorePointer) and help judge corners / depth / nearby candidates.
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../measure/pick_features.dart';

const Color _kPanel = Color(0xF2101A2B);
const Color _kAccent = Color(0xFF22D3EE);
const Color _kFeature = Color(0xFFFFB300);
const Color _kDraft = Color(0xFFFB923C);

/// Orthographic view transform for the full-screen picker helpers (kept for
/// tests / any future reuse). Screen y is inverted: larger world y is higher.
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
      pan: Offset.zero,
    );
  }
}

/// Two read-only local orthographic insets around [center]:
/// * 俯视: horizontal (e1, e2) ±[halfExtent] m
/// * 侧视: horizontal e1 vs height up, ±[halfExtent] m
///
/// [otherCandidates] are drawn orange; [features] as amber diamonds; the
/// active feature (if [activeFeature] is not null) as a larger cyan diamond.
class PcdPickAuxViews extends StatefulWidget {
  const PcdPickAuxViews({
    super.key,
    required this.points,
    required this.up,
    required this.center,
    required this.otherCandidates,
    this.features = const <PickFeature>[],
    this.activeFeature,
    this.highlightedSurfaceSources = const <vm.Vector3>[],
    this.halfExtent = 0.8,
  });

  /// Complete range source points (selection if active, otherwise all display).
  final List<vm.Vector3> points;
  final vm.Vector3 up;
  final vm.Vector3 center;
  final List<vm.Vector3> otherCandidates;
  final List<PickFeature> features;
  final PickFeature? activeFeature;

  /// Optional v0.41 surface preview: source positions of the active surface's
  /// members; drawn as cyan rings inside the local ±halfExtent window.
  final List<vm.Vector3> highlightedSurfaceSources;
  final double halfExtent;

  @override
  State<PcdPickAuxViews> createState() => _PcdPickAuxViewsState();
}

class _PcdPickAuxViewsState extends State<PcdPickAuxViews> {
  List<Offset> _topPoints = const <Offset>[];
  List<Offset> _sidePoints = const <Offset>[];
  List<Offset> _topOthers = const <Offset>[];
  List<Offset> _sideOthers = const <Offset>[];
  List<({Offset top, Offset side, PickFeature feature})> _featureOffsets =
      const [];
  List<Offset> _topSurface = const <Offset>[];
  List<Offset> _sideSurface = const <Offset>[];
  late vm.Vector3 _up;
  late vm.Vector3 _e1;
  late vm.Vector3 _e2;
  late double _uc;
  late double _vc;
  late double _hc;
  Object? _cacheKey;

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void didUpdateWidget(covariant PcdPickAuxViews oldWidget) {
    super.didUpdateWidget(oldWidget);
    final key = Object.hash(
      identityHashCode(widget.points),
      widget.center.x,
      widget.center.y,
      widget.center.z,
      widget.halfExtent,
      identityHashCode(widget.otherCandidates),
      identityHashCode(widget.features),
      identityHashCode(widget.highlightedSurfaceSources),
    );
    if (key != _cacheKey) _rebuild();
  }

  void _rebuild() {
    final up = _normalized(widget.up);
    final e1 = _horizontal(up);
    final e2 = up.cross(e1)..normalize();
    _up = up;
    _e1 = e1;
    _e2 = e2;
    final c = widget.center;
    _uc = c.dot(e1);
    _vc = c.dot(e2);
    _hc = c.dot(up);
    final r = widget.halfExtent;
    final top = <Offset>[];
    final side = <Offset>[];
    for (final p in widget.points) {
      final du = p.dot(e1) - _uc;
      if (du.abs() > r) continue;
      final dv = p.dot(e2) - _vc;
      final dh = p.dot(up) - _hc;
      if (dv.abs() <= r) top.add(Offset(du, dv));
      if (dh.abs() <= r) side.add(Offset(du, dh));
    }
    _topPoints = top;
    _sidePoints = side;
    _topOthers = <Offset>[
      for (final p in widget.otherCandidates)
        Offset(p.dot(e1) - _uc, p.dot(e2) - _vc),
    ];
    _sideOthers = <Offset>[
      for (final p in widget.otherCandidates)
        Offset(p.dot(e1) - _uc, p.dot(up) - _hc),
    ];
    _featureOffsets = <({Offset top, Offset side, PickFeature feature})>[
      for (final f in widget.features)
        (
          top: Offset(f.source.dot(e1) - _uc, f.source.dot(e2) - _vc),
          side: Offset(f.source.dot(e1) - _uc, f.source.dot(up) - _hc),
          feature: f,
        ),
    ];
    _topSurface = <Offset>[
      for (final p in widget.highlightedSurfaceSources)
        if ((p.dot(e1) - _uc).abs() <= r && (p.dot(e2) - _vc).abs() <= r)
          Offset(p.dot(e1) - _uc, p.dot(e2) - _vc),
    ];
    _sideSurface = <Offset>[
      for (final p in widget.highlightedSurfaceSources)
        if ((p.dot(e1) - _uc).abs() <= r && (p.dot(up) - _hc).abs() <= r)
          Offset(p.dot(e1) - _uc, p.dot(up) - _hc),
    ];
    _cacheKey = Object.hash(
      identityHashCode(widget.points),
      widget.center.x,
      widget.center.y,
      widget.center.z,
      widget.halfExtent,
      identityHashCode(widget.otherCandidates),
      identityHashCode(widget.features),
      identityHashCode(widget.highlightedSurfaceSources),
    );
  }

  static vm.Vector3 _normalized(vm.Vector3 v) {
    final c = vm.Vector3.copy(v);
    if (!c.x.isFinite || !c.y.isFinite || !c.z.isFinite || c.length2 < 1e-12) {
      return vm.Vector3(0, 0, 1);
    }
    return c..normalize();
  }

  static vm.Vector3 _horizontal(vm.Vector3 up) {
    var e = vm.Vector3(1, 0, 0) - up * up.x;
    if (e.length2 < 1e-9) e = vm.Vector3(0, 1, 0) - up * up.y;
    if (e.length2 < 1e-9) e = vm.Vector3(0, 0, 1) - up * up.z;
    return e..normalize();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Row(
        key: const ValueKey<String>('pick-aux-views'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _AuxPanel(
            key: const ValueKey<String>('pick-aux-top'),
            title: '俯视',
            points: _topPoints,
            others: _topOthers,
            features: _featureOffsets,
            activeFeature: widget.activeFeature,
            surface: _topSurface,
            topView: true,
            halfExtent: widget.halfExtent,
            e1: _e1,
            e2: _e2,
            up: _up,
            showE2: true,
          ),
          const SizedBox(width: 6),
          _AuxPanel(
            key: const ValueKey<String>('pick-aux-side'),
            title: '侧视',
            points: _sidePoints,
            others: _sideOthers,
            features: _featureOffsets,
            activeFeature: widget.activeFeature,
            surface: _sideSurface,
            topView: false,
            halfExtent: widget.halfExtent,
            e1: _e1,
            e2: _e2,
            up: _up,
            showE2: false,
          ),
        ],
      ),
    );
  }
}

class _AuxPanel extends StatelessWidget {
  const _AuxPanel({
    super.key,
    required this.title,
    required this.points,
    required this.others,
    required this.features,
    required this.activeFeature,
    required this.surface,
    required this.topView,
    required this.halfExtent,
    required this.e1,
    required this.e2,
    required this.up,
    required this.showE2,
  });

  final String title;
  final List<Offset> points;
  final List<Offset> others;
  final List<({Offset top, Offset side, PickFeature feature})> features;
  final PickFeature? activeFeature;
  final List<Offset> surface;
  final bool topView;
  final double halfExtent;
  final vm.Vector3 e1;
  final vm.Vector3 e2;
  final vm.Vector3 up;
  final bool showE2;

  static const double _w = 104;
  static const double _h = 84;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: _w,
        height: _h,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CustomPaint(
              painter: _AuxPainter(
                points: points,
                others: others,
                features: features,
                activeFeature: activeFeature,
                surface: surface,
                topView: topView,
                halfExtent: halfExtent,
              ),
            ),
            Positioned(
              left: 5,
              top: 4,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC0B1220),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuxPainter extends CustomPainter {
  _AuxPainter({
    required this.points,
    required this.others,
    required this.features,
    required this.activeFeature,
    required this.surface,
    required this.topView,
    required this.halfExtent,
  });

  final List<Offset> points;
  final List<Offset> others;
  final List<({Offset top, Offset side, PickFeature feature})> features;
  final PickFeature? activeFeature;
  final List<Offset> surface;
  final bool topView;
  final double halfExtent;

  Offset _toScreen(Offset local, Size size) {
    final scale = math.min(
      (size.width - 8) / (2 * halfExtent),
      (size.height - 8) / (2 * halfExtent),
    );
    return Offset(
      size.width / 2 + local.dx * scale,
      size.height / 2 - local.dy * scale,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(9),
    );
    canvas.drawRRect(r, Paint()..color = _kPanel);
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.16),
    );
    // Local axes through the candidate centre.
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawLine(
      Offset(0, c.dy),
      Offset(size.width, c.dy),
      Paint()..color = Colors.white.withValues(alpha: 0.10),
    );
    canvas.drawLine(
      Offset(c.dx, 0),
      Offset(c.dx, size.height),
      Paint()..color = Colors.white.withValues(alpha: 0.10),
    );
    // Nearby range points (local ±halfExtent window).
    final dots = <Offset>[for (final p in points) _toScreen(p, size)];
    canvas.drawPoints(
      PointMode.points,
      dots,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.62)
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
    // v0.41 active surface preview: cyan rings over the active surface's
    // members inside the local window (other surfaces remain orange rings).
    for (final local in surface) {
      final p = _toScreen(local, size);
      canvas.drawCircle(p, 4.2, Paint()..color = const Color(0xE60B1220));
      canvas.drawCircle(
        p,
        3.2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = _kAccent.withValues(alpha: 0.95),
      );
    }
    // Feature candidates (amber diamonds; active one cyan & larger).
    for (final f in features) {
      final local = topView ? f.top : f.side;
      if (local.dx.abs() > halfExtent || local.dy.abs() > halfExtent) continue;
      final p = _toScreen(local, size);
      final active =
          activeFeature != null && activeFeature!.label == f.feature.label;
      _diamond(
        canvas,
        p,
        active ? _kAccent : _kFeature,
        radius: active ? 6.0 : 4.2,
      );
    }
    // Other candidates (orange rings) — visible for 换一个 disambiguation.
    for (final o in others) {
      if (o.dx.abs() > halfExtent || o.dy.abs() > halfExtent) continue;
      final p = _toScreen(o, size);
      canvas.drawCircle(p, 5.0, Paint()..color = const Color(0xE60B1220));
      canvas.drawCircle(
        p,
        3.8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = _kDraft,
      );
    }
    // Active candidate at the centre.
    canvas.drawCircle(
      c,
      7.0,
      Paint()..color = _kAccent.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      c,
      6.0,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = _kAccent,
    );
    canvas.drawCircle(c, 2.2, Paint()..color = _kAccent);
  }

  void _diamond(Canvas canvas, Offset p, Color color, {double radius = 4.5}) {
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
        ..strokeWidth = 1.8,
    );
    canvas.drawCircle(p, 1.3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _AuxPainter oldDelegate) => true;
}
