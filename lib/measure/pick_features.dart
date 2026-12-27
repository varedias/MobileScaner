// v0.38 P2 — reliable feature candidates for point picking (user-confirmed,
// never auto-applied): highest/lowest along up, OBB 8 corners (synthetic exact
// corners when OBB is valid), 2D convex-hull vertices per orthographic view
// (actual range points, sampled for speed; up to 8 per view).
import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

import 'g1_geometry.dart';

class PickFeature {
  const PickFeature({
    required this.source,
    required this.label,
    this.isObb = false,
  });

  final vm.Vector3 source;
  final String label;
  final bool isObb;
}

/// Builds the P2 feature candidate list for [points] (source metres, complete
/// range: current selection or all display). Gravity-aligned basis is the same
/// as the auxiliary top/side views (e1 = +X projected horizontally, e2 = up×e1).
List<PickFeature> buildPickFeatures(
  List<vm.Vector3> points, {
  required vm.Vector3 up,
  int maxHullPerView = 8,
  int maxFeatures = 48,
}) {
  if (points.isEmpty) return const <PickFeature>[];
  final u = _normalized(up);
  final e1 = _horizontal(u);
  final e2 = u.cross(e1)..normalize();
  final out = <PickFeature>[];
  void add(PickFeature f) {
    if (out.length < maxFeatures) out.add(f);
  }

  double hOf(vm.Vector3 p) => p.dot(u);
  var hi = 0;
  var lo = 0;
  for (var i = 1; i < points.length; i++) {
    if (hOf(points[i]) > hOf(points[hi])) hi = i;
    if (hOf(points[i]) < hOf(points[lo])) lo = i;
  }
  add(PickFeature(source: vm.Vector3.copy(points[hi]), label: '最高'));
  if (lo != hi) {
    add(PickFeature(source: vm.Vector3.copy(points[lo]), label: '最低'));
  }
  final obb = measureObbVolume(points, up: u);
  if (obb != null) {
    for (var i = 0; i < obb.corners.length; i++) {
      add(
        PickFeature(
          source: vm.Vector3.copy(obb.corners[i]),
          label: 'OBB ${i + 1}',
          isObb: true,
        ),
      );
    }
  }
  // 2D hull vertices per view, sampled (<= 12k points).
  final n = points.length;
  final stride = math.max(1, n ~/ 12000);
  final sample = <int>[];
  for (var i = 0; i < n; i += stride) {
    sample.add(i);
  }
  if (sample.length > 3) {
    final seen = <String>{
      for (final f in out)
        '${(f.source.x * 100).round()}/${(f.source.y * 100).round()}/${(f.source.z * 100).round()}',
    };
    for (var view = 0; view < 3; view++) {
      final pts = <(double, double)>[
        for (final i in sample) _coord(points[i], view, e1, e2, u),
      ];
      final hull = _convexHullIndices(pts);
      if (hull.isEmpty) continue;
      final names = const <String>['俯视', '正视', '侧视'];
      final take = math.min(maxHullPerView, hull.length);
      for (var k = 0; k < take; k++) {
        final idx = sample[hull[(k * hull.length / take).floor()]];
        final key =
            '${(points[idx].x * 100).round()}/${(points[idx].y * 100).round()}/${(points[idx].z * 100).round()}';
        if (!seen.add(key)) continue;
        add(
          PickFeature(
            source: vm.Vector3.copy(points[idx]),
            label: '${names[view]}轮廓',
          ),
        );
      }
    }
  }
  return List<PickFeature>.unmodifiable(out);
}

vm.Vector3 _normalized(vm.Vector3 v) {
  final c = vm.Vector3.copy(v);
  if (!c.x.isFinite || !c.y.isFinite || !c.z.isFinite || c.length2 < 1e-12) {
    return vm.Vector3(0, 0, 1);
  }
  return c..normalize();
}

vm.Vector3 _horizontal(vm.Vector3 up) {
  var e = vm.Vector3(1, 0, 0) - up * up.x;
  if (e.length2 < 1e-9) e = vm.Vector3(0, 1, 0) - up * up.y;
  if (e.length2 < 1e-9) e = vm.Vector3(0, 0, 1) - up * up.z;
  return e..normalize();
}

(double, double) _coord(
  vm.Vector3 p,
  int view,
  vm.Vector3 e1,
  vm.Vector3 e2,
  vm.Vector3 up,
) {
  final u = p.dot(e1);
  final v = p.dot(e2);
  final h = p.dot(up);
  switch (view) {
    case 0:
      return (u, v);
    case 1:
      return (u, h);
    default:
      return (v, h);
  }
}

List<int> _convexHullIndices(List<(double, double)> pts) {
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
