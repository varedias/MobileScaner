// G1 measurement geometry (v0.36): angle, polygon area, OBB / heightfield
// volume and axis-aligned section measurements over an in-memory point cloud.
//
// ## Conventions
//
// * **Source world metres.** Every point, corner, centroid, hull vertex and
//   plane here lives in PCD **source world coordinates** (metres), never in
//   viewer axes (`viewer = (source.x, source.z, -source.y)`). No axis
//   conversion is performed in this file; the caller projects source-world
//   results for display.
// * **Up.** `up` is the world "up" direction and defaults to `+Z` (the SLAM
//   source world is Z-up). A null, non-finite or (near-)zero `up` falls back
//   to `+Z`; any other `up` is normalized before use. "Horizontal" always
//   means perpendicular to `up`.
// * **Pure & in-memory.** This library imports only `dart:math` and
//   `package:vector_math/vector_math_64.dart` — no Flutter, viewer or I/O
//   dependencies. Every function is pure over in-memory lists; results copy
//   their inputs (or build fresh vectors) and expose unmodifiable lists.
// * **Display formats.** Areas are `12.000 m²`, volumes `6.000 m³`, lengths
//   `2.000 m` (3 decimals); angles use 1 decimal. Non-finite values render
//   as `—`.
// * **Safety.** Invalid or degenerate input never throws and never yields a
//   NaN metric: functions return either a safe zeroed result or `null` where
//   documented.
//
// Measurement accuracy is bounded by the point cloud (e.g. 0.08 m voxels);
// the display precision does not claim millimetre accuracy.

import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart' as vm;

// ===========================================================================
// Formatting helpers
// ===========================================================================

/// Formats an area in square metres with 3 decimals, e.g. `12.000 m²`.
/// Non-finite values (NaN / ±infinity) render as `— m²`.
String formatSquareMeters(double m2) {
  if (!m2.isFinite) return '— m²';
  return '${_fixed(m2, 3)} m²';
}

/// Formats a volume in cubic metres with 3 decimals, e.g. `6.000 m³`.
/// Non-finite values (NaN / ±infinity) render as `— m³`.
String formatCubicMeters(double m3) {
  if (!m3.isFinite) return '— m³';
  return '${_fixed(m3, 3)} m³';
}

/// `toStringAsFixed` that never prints a negative zero (`-0.000` → `0.000`).
String _fixed(double value, int digits) {
  var text = value.toStringAsFixed(digits);
  if (text.startsWith('-') && double.parse(text) == 0.0) {
    text = text.substring(1);
  }
  return text;
}

/// Fixed-point text with insignificant trailing zeros removed (`8.00` → `8`,
/// `12.50` → `12.5`).
String _trimmedFixed(double value, int digits) {
  var text = _fixed(value, digits);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  }
  return text;
}

/// `0.08` → `8 cm`, `0.125` → `12.5 cm`.
String _formatCentimeters(double meters) =>
    '${_trimmedFixed(meters * 100.0, 2)} cm';

/// `0.9` → `90%`, `0.925` → `92.5%`.
String _formatPercent(double fraction) =>
    '${_trimmedFixed(fraction * 100.0, 1)}%';

/// `-0.0` → `0.0` so labels never read `-0.000`.
double _cleanZero(double value) => value == 0.0 ? 0.0 : value;

// ===========================================================================
// Shared vector / numeric helpers
// ===========================================================================

const double _degenerateArea = 1e-9;

bool _isFiniteVector(vm.Vector3 v) =>
    v.x.isFinite && v.y.isFinite && v.z.isFinite;

vm.Vector3 _copy(vm.Vector3 v) => vm.Vector3(v.x, v.y, v.z);

vm.Vector3 _cross(vm.Vector3 a, vm.Vector3 b) => vm.Vector3(
  a.y * b.z - a.z * b.y,
  a.z * b.x - a.x * b.z,
  a.x * b.y - a.y * b.x,
);

double _dot(vm.Vector3 a, vm.Vector3 b) => a.x * b.x + a.y * b.y + a.z * b.z;

/// Normalizes [up] defensively. Null, non-finite or near-zero vectors fall
/// back to `+Z` (the source world is Z-up); otherwise the result is a unit
/// vector.
vm.Vector3 _resolveUp(vm.Vector3? up) {
  if (up != null && _isFiniteVector(up) && up.length2 > 1e-12) {
    final normalized = vm.Vector3(up.x, up.y, up.z)..normalize();
    if (_isFiniteVector(normalized) && normalized.length2 > 0.5) {
      return normalized;
    }
  }
  return vm.Vector3(0, 0, 1);
}

/// Orthonormal frame `(e1, e2)` spanning the plane perpendicular to [up].
///
/// `e1` is the normalized projection of world `+X` onto that plane; when
/// `up` is nearly parallel to `±X` it falls back to the projection of `+Y`.
/// `e2 = up × e1`, so `(e1, e2, up)` is right-handed (`e1 × e2 = up`) and for
/// the default `up = +Z` the frame is simply `(+X, +Y)`.
({vm.Vector3 e1, vm.Vector3 e2}) _horizontalBasis(vm.Vector3 up) {
  var e1 = vm.Vector3(1.0 - up.x * up.x, -up.x * up.y, -up.x * up.z);
  if (e1.length2 < 1e-12) {
    // up ≈ ±X: project +Y instead.
    e1 = vm.Vector3(-up.y * up.x, 1.0 - up.y * up.y, -up.y * up.z);
  }
  final len = e1.length;
  if (!(len > 1e-9) || !len.isFinite) {
    // Defensive only: `up` is a finite unit vector so a projection exists.
    return (e1: vm.Vector3(0, 1, 0), e2: _cross(up, vm.Vector3(0, 1, 0)));
  }
  e1 = e1 / len;
  return (e1: e1, e2: _cross(up, e1));
}

/// Linear-interpolation percentile over ascending [sorted] values (the same
/// convention as NumPy's default `linear` method): position `q·(n-1)`.
/// `q` is clamped to `[0, 1]`; a single value returns that value.
double _percentileSorted(List<double> sorted, double q) {
  final n = sorted.length;
  if (n == 0) return 0.0;
  if (n == 1) return sorted[0];
  final qq = q.isFinite ? q.clamp(0.0, 1.0).toDouble() : 0.0;
  final pos = qq * (n - 1);
  final lo = pos.floor();
  final hi = pos.ceil();
  if (lo == hi) return sorted[lo];
  final t = pos - lo;
  return sorted[lo] + (sorted[hi] - sorted[lo]) * t;
}

// ===========================================================================
// Angle
// ===========================================================================

/// Angle at [vertex] between the rays `vertex → a` and `vertex → c`.
///
/// `angleDegrees` is in `[0, 180]` (0 = rays coincide, 90 = perpendicular,
/// 180 = opposite collinear rays, which is a valid measurement).
/// `supplementDegrees = 180 - angleDegrees` for every valid measurement.
class AngleMeasurement {
  const AngleMeasurement({
    required this.a,
    required this.vertex,
    required this.c,
    required this.angleDegrees,
    required this.supplementDegrees,
    required this.isDegenerate,
  });

  /// First ray endpoint (source world, metres).
  final vm.Vector3 a;

  /// Vertex where the angle is measured (source world, metres).
  final vm.Vector3 vertex;

  /// Second ray endpoint (source world, metres).
  final vm.Vector3 c;

  /// Angle at [vertex] in degrees, `0..180`.
  final double angleDegrees;

  /// `180 - angleDegrees` in degrees; `0` when degenerate.
  final double supplementDegrees;

  /// True when a ray is shorter than `1e-9 m` or any input is non-finite;
  /// both angles are then `0` and no angle can be reported.
  final bool isDegenerate;

  /// Primary label: `'90.0°'`, or `'—'` when degenerate.
  String get label => isDegenerate ? '—' : '${_fixed(angleDegrees, 1)}°';

  /// Secondary label: `'补角 90.0°'`, or `'无法计算角度'` when degenerate.
  String get detailLabel =>
      isDegenerate ? '无法计算角度' : '补角 ${_fixed(supplementDegrees, 1)}°';
}

/// Measures the angle at [vertex] between the rays `vertex → a` and
/// `vertex → c`.
///
/// Uses `atan2(|u × v|, u · v)` on the ray vectors, which is stable for very
/// small and near-180° angles and needs no normalization. The measurement is
/// degenerate (`isDegenerate`, both angles `0`) when either ray is shorter
/// than `1e-9 m` or an input coordinate is non-finite. `180°` collinear
/// opposite rays are valid (label `'180.0°'`); rays in the same direction
/// give a valid `0.0°`. Inputs are copied; [a], [vertex] and [c] on the
/// result are snapshots, not aliases.
AngleMeasurement measureAngle(vm.Vector3 a, vm.Vector3 vertex, vm.Vector3 c) {
  final pa = _copy(a);
  final pv = _copy(vertex);
  final pc = _copy(c);
  final u = pa - pv;
  final v = pc - pv;
  final finite =
      _isFiniteVector(pa) && _isFiniteVector(pv) && _isFiniteVector(pc);
  if (!finite || u.length < 1e-9 || v.length < 1e-9) {
    return AngleMeasurement(
      a: pa,
      vertex: pv,
      c: pc,
      angleDegrees: 0.0,
      supplementDegrees: 0.0,
      isDegenerate: true,
    );
  }
  final crossLength = _cross(u, v).length;
  final dot = _dot(u, v);
  var degrees = math.atan2(crossLength, dot) * 180.0 / math.pi;
  if (!degrees.isFinite) degrees = 0.0;
  degrees = degrees.clamp(0.0, 180.0).toDouble();
  if (degrees == 0.0) degrees = 0.0;
  final supplement = (180.0 - degrees).clamp(0.0, 180.0).toDouble();
  return AngleMeasurement(
    a: pa,
    vertex: pv,
    c: pc,
    angleDegrees: _cleanZero(degrees),
    supplementDegrees: _cleanZero(supplement),
    isDegenerate: false,
  );
}

// ===========================================================================
// Area
// ===========================================================================

/// Result of [measurePolygonArea] for an ordered, unclosed list of picked
/// vertices (source world metres).
///
/// * `area3d` is the magnitude of the Newell vector area
///   `0.5·|Σ(pi × p(i+1))|`. It is exact for planar polygons; for a
///   non-planar polygon it is the vector (projected) area, not a triangulated
///   surface area.
/// * `projectedArea` is the unsigned area of the polygon projected onto the
///   horizontal plane perpendicular to `up` (shoelace).
/// * [normal] is the unit normal of the least-squares plane through
///   [centroid] (smallest-eigenvalue eigenvector of the vertex covariance).
///   Its sign is chosen so it points into the same half-space as `up` when
///   the plane is not vertical; for a vertical plane it follows the picked
///   winding (Newell vector).
/// * [isPlanar] is `maxDeviation <= planarityThreshold` where
///   `planarityThreshold = max(0.05 m, 0.02·sqrt(area3d))`. It is `false`
///   for degenerate results.
/// * [selfIntersecting] tests the polygon projected onto the fitted plane
///   for crossings / touches between non-adjacent edges. Zero-length edges
///   and edges sharing a (near-)coincident endpoint are ignored, so repeated
///   consecutive points and a repeated closing point do not cause false
///   positives.
/// * [edgeLengths] has one entry per closed-loop edge: index `i` is the
///   length `|p(i+1) - pi|` (the last entry closes back to vertex 0).
/// * [points] always mirrors the picked input vertices (copies, unclosed).
///   For invalid input (`points.length < 3` or a non-finite coordinate) every
///   metric is zero, [normal] falls back to `up`, [centroid] is the origin,
///   [isDegenerate] is true and the labels report `— m²` /
///   `无法计算面积`. Fewer than 3 points always yields the zeroed form.
class AreaMeasurement {
  const AreaMeasurement({
    required this.points,
    required this.area3d,
    required this.projectedArea,
    required this.perimeter,
    required this.rmsDeviation,
    required this.maxDeviation,
    required this.planarityThreshold,
    required this.isPlanar,
    required this.selfIntersecting,
    required this.isDegenerate,
    required this.edgeLengths,
    required this.normal,
    required this.centroid,
  });

  /// Ordered picked vertices, unclosed (source world, metres).
  final List<vm.Vector3> points;

  /// Newell (vector) area in m² — exact for planar polygons.
  final double area3d;

  /// Unsigned area of the horizontal projection (perpendicular to `up`), m².
  final double projectedArea;

  /// Closed-loop perimeter in metres (`Σ edgeLengths`).
  final double perimeter;

  /// Root-mean-square distance of the vertices to the fitted plane, metres.
  final double rmsDeviation;

  /// Largest distance of a vertex to the fitted plane, metres.
  final double maxDeviation;

  /// Planarity tolerance in metres: `max(0.05, 0.02·sqrt(area3d))`.
  final double planarityThreshold;

  /// `maxDeviation <= planarityThreshold` (false when degenerate).
  final bool isPlanar;

  /// Whether non-adjacent edges cross or touch in the fitted-plane projection.
  final bool selfIntersecting;

  /// True when `< 3` points, a non-finite coordinate, or `area3d < 1e-9`.
  final bool isDegenerate;

  /// Closed-loop edge lengths in metres; length equals `points.length`.
  final List<double> edgeLengths;

  /// Unit normal of the fitted plane; sign convention documented on the type.
  final vm.Vector3 normal;

  /// Mean of the picked vertices (source world, metres).
  final vm.Vector3 centroid;

  /// Primary label: `'12.000 m²'`, or `'— m²'` when degenerate / invalid.
  String get label => isDegenerate ? '— m²' : formatSquareMeters(area3d);

  /// Concise secondary readout, e.g.
  /// `3D 12.000 m² · 水平 12.000 m² · 周长 14.000 m`, plus ` · 非平面` when
  /// the vertices miss the planarity tolerance and ` · 自交` when the picked
  /// outline self-intersects. Degenerate results show `无法计算面积`.
  String get detailLabel {
    if (isDegenerate) return '无法计算面积';
    final buffer = StringBuffer()
      ..write('3D ${formatSquareMeters(area3d)}')
      ..write(' · 水平 ${formatSquareMeters(projectedArea)}')
      ..write(' · 周长 ${_fixed(perimeter, 3)} m');
    if (!isPlanar) buffer.write(' · 非平面');
    if (selfIntersecting) buffer.write(' · 自交');
    return buffer.toString();
  }
}

/// Measures an ordered, unclosed picked polygon (≥ 3 vertices, source world
/// metres) using `up` as the world-up direction (default `+Z`).
///
/// See [AreaMeasurement] for the exact definitions of every metric. A
/// collinear / duplicate-only polygon has `area3d < 1e-9`: its metrics stay
/// finite (zero area, real perimeter / centroid where computable) and it is
/// flagged [AreaMeasurement.isDegenerate] with label `— m²`. Duplicate
/// consecutive vertices are harmless as long as the remaining outline has a
/// non-zero area. `projectedArea` is always `>= 0`.
AreaMeasurement measurePolygonArea(List<vm.Vector3> points, {vm.Vector3? up}) {
  final upNormal = _resolveUp(up);
  final n = points.length;
  final pts = <vm.Vector3>[for (final p in points) _copy(p)];
  final copiedPoints = List<vm.Vector3>.unmodifiable(pts);

  var finite = n >= 3;
  if (finite) {
    for (final p in pts) {
      if (!_isFiniteVector(p)) {
        finite = false;
        break;
      }
    }
  }
  if (!finite) {
    return AreaMeasurement(
      points: copiedPoints,
      area3d: 0.0,
      projectedArea: 0.0,
      perimeter: 0.0,
      rmsDeviation: 0.0,
      maxDeviation: 0.0,
      planarityThreshold: 0.05,
      isPlanar: false,
      selfIntersecting: false,
      isDegenerate: true,
      edgeLengths: const <double>[],
      normal: upNormal,
      centroid: vm.Vector3.zero(),
    );
  }

  // Centroid (mean of the picked vertices).
  var sumX = 0.0, sumY = 0.0, sumZ = 0.0;
  for (final p in pts) {
    sumX += p.x;
    sumY += p.y;
    sumZ += p.z;
  }
  final centroid = vm.Vector3(sumX / n, sumY / n, sumZ / n);

  // Closed-loop edge lengths / perimeter.
  final edgeLengths = <double>[];
  var perimeter = 0.0;
  for (var i = 0; i < n; i++) {
    final length = (pts[(i + 1) % n] - pts[i]).length;
    edgeLengths.add(length);
    perimeter += length;
  }

  // Newell vector area, relative to the centroid for numerical stability.
  var nx = 0.0, ny = 0.0, nz = 0.0;
  for (var i = 0; i < n; i++) {
    final a = pts[i] - centroid;
    final b = pts[(i + 1) % n] - centroid;
    nx += a.y * b.z - a.z * b.y;
    ny += a.z * b.x - a.x * b.z;
    nz += a.x * b.y - a.y * b.x;
  }
  final areaVector = vm.Vector3(nx * 0.5, ny * 0.5, nz * 0.5);
  final area3d = areaVector.length;
  if (!area3d.isFinite) {
    return AreaMeasurement(
      points: copiedPoints,
      area3d: 0.0,
      projectedArea: 0.0,
      perimeter: 0.0,
      rmsDeviation: 0.0,
      maxDeviation: 0.0,
      planarityThreshold: 0.05,
      isPlanar: false,
      selfIntersecting: false,
      isDegenerate: true,
      edgeLengths: const <double>[],
      normal: upNormal,
      centroid: vm.Vector3.zero(),
    );
  }
  final isDegenerate = area3d < _degenerateArea;

  // Horizontal projected area: shoelace in the orthonormal horizontal frame.
  final horizontal = _horizontalBasis(upNormal);
  var shoelace = 0.0;
  for (var i = 0; i < n; i++) {
    final p = pts[i];
    final q = pts[(i + 1) % n];
    final pu = _dot(p, horizontal.e1);
    final pv = _dot(p, horizontal.e2);
    final qu = _dot(q, horizontal.e1);
    final qv = _dot(q, horizontal.e2);
    shoelace += pu * qv - qu * pv;
  }
  final projectedArea = shoelace.abs() * 0.5;

  // Least-squares plane: covariance of the vertices, Jacobi smallest
  // eigenvector → normal through the centroid.
  var normal = _fitPlaneNormal(pts, centroid, upNormal);
  final dotUp = _dot(normal, upNormal);
  if (dotUp < -1e-12) {
    normal = normal * -1.0;
  } else if (dotUp.abs() <= 1e-12 && _dot(normal, areaVector) < 0.0) {
    normal = normal * -1.0;
  }

  // Vertex distances to the fitted plane.
  var sumSquares = 0.0;
  var maxDeviation = 0.0;
  for (final p in pts) {
    final d =
        ((p.x - centroid.x) * normal.x +
                (p.y - centroid.y) * normal.y +
                (p.z - centroid.z) * normal.z)
            .abs();
    sumSquares += d * d;
    if (d > maxDeviation) maxDeviation = d;
  }
  final rmsDeviation = math.sqrt(sumSquares / n);
  final planarityThreshold = math.max(0.05, 0.02 * math.sqrt(area3d));
  final isPlanar = !isDegenerate && maxDeviation <= planarityThreshold;

  // Self-intersection on the fitted-plane projection (non-adjacent edges).
  var selfIntersecting = false;
  if (!isDegenerate) {
    final planeBasis = _horizontalBasis(normal);
    final projected = <_Pt2>[];
    for (var i = 0; i < n; i++) {
      final d = pts[i] - centroid;
      projected.add(
        _Pt2(
          d.x * planeBasis.e1.x + d.y * planeBasis.e1.y + d.z * planeBasis.e1.z,
          d.x * planeBasis.e2.x + d.y * planeBasis.e2.y + d.z * planeBasis.e2.z,
          i,
        ),
      );
    }
    selfIntersecting = _polygonSelfIntersects(projected);
  }

  return AreaMeasurement(
    points: copiedPoints,
    area3d: _cleanZero(area3d),
    projectedArea: _cleanZero(projectedArea),
    perimeter: _cleanZero(perimeter),
    rmsDeviation: _cleanZero(rmsDeviation),
    maxDeviation: _cleanZero(maxDeviation),
    planarityThreshold: planarityThreshold,
    isPlanar: isPlanar,
    selfIntersecting: selfIntersecting,
    isDegenerate: isDegenerate,
    edgeLengths: List<double>.unmodifiable(edgeLengths),
    normal: normal,
    centroid: centroid,
  );
}

/// Fits the least-squares plane normal of [pts] (whose mean is [centroid])
/// via the 3×3 covariance matrix and returns the unit eigenvector of its
/// smallest eigenvalue. Falls back to [upNormal] for a collapsed cloud.
vm.Vector3 _fitPlaneNormal(
  List<vm.Vector3> pts,
  vm.Vector3 centroid,
  vm.Vector3 upNormal,
) {
  final n = pts.length;
  var xx = 0.0, xy = 0.0, xz = 0.0, yy = 0.0, yz = 0.0, zz = 0.0;
  for (final p in pts) {
    final dx = p.x - centroid.x;
    final dy = p.y - centroid.y;
    final dz = p.z - centroid.z;
    xx += dx * dx;
    xy += dx * dy;
    xz += dx * dz;
    yy += dy * dy;
    yz += dy * dz;
    zz += dz * dz;
  }
  xx /= n;
  xy /= n;
  xz /= n;
  yy /= n;
  yz /= n;
  zz /= n;
  final trace = xx + yy + zz;
  if (!trace.isFinite || trace <= 1e-18) return _copy(upNormal);
  final eigen = _smallestEigenvector(xx, xy, xz, yy, yz, zz);
  if (!_isFiniteVector(eigen) || eigen.length2 < 1e-12) {
    return _copy(upNormal);
  }
  return eigen.normalized();
}

/// Jacobi eigen-decomposition of a real symmetric 3×3 matrix
/// `[[xx, xy, xz], [xy, yy, yz], [xz, yz, zz]]`; returns a unit eigenvector
/// for the smallest eigenvalue. The eigenvector is defined up to sign.
vm.Vector3 _smallestEigenvector(
  double xx,
  double xy,
  double xz,
  double yy,
  double yz,
  double zz,
) {
  final a = <List<double>>[
    <double>[xx, xy, xz],
    <double>[xy, yy, yz],
    <double>[xz, yz, zz],
  ];
  final v = <List<double>>[
    <double>[1.0, 0.0, 0.0],
    <double>[0.0, 1.0, 0.0],
    <double>[0.0, 0.0, 1.0],
  ];

  void rotate(int p, int q) {
    final apq = a[p][q];
    if (apq.abs() < 1e-300) return;
    final theta = 0.5 * math.atan2(2.0 * apq, a[q][q] - a[p][p]);
    final c = math.cos(theta);
    final s = math.sin(theta);
    // A ← Jᵀ A J with J[p][p]=J[q][q]=c, J[p][q]=s, J[q][p]=-s.
    for (var k = 0; k < 3; k++) {
      if (k == p || k == q) continue;
      final akp = a[k][p];
      final akq = a[k][q];
      final nkp = c * akp - s * akq;
      final nkq = s * akp + c * akq;
      a[k][p] = nkp;
      a[p][k] = nkp;
      a[k][q] = nkq;
      a[q][k] = nkq;
    }
    final app = a[p][p];
    final aqq = a[q][q];
    final oldApq = a[p][q];
    a[p][p] = c * c * app - 2.0 * s * c * oldApq + s * s * aqq;
    a[q][q] = s * s * app + 2.0 * s * c * oldApq + c * c * aqq;
    a[p][q] = 0.0;
    a[q][p] = 0.0;
    // V ← V J.
    for (var k = 0; k < 3; k++) {
      final vkp = v[k][p];
      final vkq = v[k][q];
      v[k][p] = c * vkp - s * vkq;
      v[k][q] = s * vkp + c * vkq;
    }
  }

  for (var sweep = 0; sweep < 32; sweep++) {
    final off = a[0][1].abs() + a[0][2].abs() + a[1][2].abs();
    final diag = a[0][0].abs() + a[1][1].abs() + a[2][2].abs();
    if (off <= 1e-15 * (diag > 1e-300 ? diag : 1.0)) break;
    rotate(0, 1);
    rotate(0, 2);
    rotate(1, 2);
  }

  var minIndex = 0;
  for (var i = 1; i < 3; i++) {
    if (a[i][i] < a[minIndex][minIndex]) minIndex = i;
  }
  final result = vm.Vector3(v[0][minIndex], v[1][minIndex], v[2][minIndex]);
  if (!_isFiniteVector(result) || result.length2 < 1e-24) {
    return vm.Vector3(0, 0, 1);
  }
  return result.normalized();
}

/// A 2D point in a plane / projection frame, optionally carrying the index of
/// its source vertex.
class _Pt2 {
  const _Pt2(this.x, this.y, [this.index = -1]);

  final double x;
  final double y;
  final int index;
}

double _cross2(_Pt2 a, _Pt2 b, _Pt2 c) =>
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

/// Andrew monotone-chain convex hull over 2D points.
///
/// Returns the indices (into [pts]) of the hull vertices in counter-clockwise
/// order, open (the first vertex is not repeated). Collinear edge points and
/// near-duplicate coordinates are dropped. Collinear input yields the two
/// extreme points; empty input yields an empty list.
List<int> _convexHullIndices(List<_Pt2> pts) {
  final n = pts.length;
  if (n == 0) return const <int>[];
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (final p in pts) {
    if (p.x < minX) minX = p.x;
    if (p.x > maxX) maxX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.y > maxY) maxY = p.y;
  }
  final extent = math.max(maxX - minX, maxY - minY);
  final scale = extent > 1e-12 ? extent : 1.0;
  // Tolerances are relative to the point-set extent (translation invariant):
  // a cross product of `1e-10·extent²` corresponds to a perpendicular offset
  // of `1e-10·extent`, tiny compared with real geometry.
  final epsCross = 1e-10 * scale * scale;
  final epsCoord = 1e-10 * scale;

  final order = List<int>.generate(n, (i) => i)
    ..sort((i, j) {
      final byX = pts[i].x.compareTo(pts[j].x);
      if (byX != 0) return byX;
      final byY = pts[i].y.compareTo(pts[j].y);
      if (byY != 0) return byY;
      return i.compareTo(j);
    });

  // Merge near-duplicate coordinates (keep the first in sorted order).
  final unique = <int>[];
  for (final idx in order) {
    if (unique.isNotEmpty) {
      final last = pts[unique.last];
      final p = pts[idx];
      if ((p.x - last.x).abs() <= epsCoord &&
          (p.y - last.y).abs() <= epsCoord) {
        continue;
      }
    }
    unique.add(idx);
  }
  if (unique.length <= 2) return unique;

  final lower = <int>[];
  for (final idx in unique) {
    while (lower.length >= 2 &&
        _cross2(pts[lower[lower.length - 2]], pts[lower.last], pts[idx]) <=
            epsCross) {
      lower.removeLast();
    }
    lower.add(idx);
  }
  final upper = <int>[];
  for (var k = unique.length - 1; k >= 0; k--) {
    final idx = unique[k];
    while (upper.length >= 2 &&
        _cross2(pts[upper[upper.length - 2]], pts[upper.last], pts[idx]) <=
            epsCross) {
      upper.removeLast();
    }
    upper.add(idx);
  }
  lower.removeLast();
  upper.removeLast();
  return <int>[...lower, ...upper];
}

/// Whether the closed polygon [pts] has a crossing or touching pair of
/// non-adjacent edges (in the supplied 2D projection).
///
/// "Adjacent" is by polygon index, and edges that share a (near-)coincident
/// endpoint are also treated as adjacent so that a closed ring supplied with
/// a repeated first point is not misreported. Zero-length edges are ignored.
/// A vertex of one edge touching the interior of a non-adjacent edge, and
/// collinear overlapping non-adjacent edges, count as self-intersection.
bool _polygonSelfIntersects(List<_Pt2> pts) {
  final n = pts.length;
  if (n < 4) return false;
  var minX = double.infinity, maxX = -double.infinity;
  var minY = double.infinity, maxY = -double.infinity;
  for (final p in pts) {
    if (p.x < minX) minX = p.x;
    if (p.x > maxX) maxX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.y > maxY) maxY = p.y;
  }
  final extent = math.max(maxX - minX, maxY - minY);
  final eps = 1e-9 * math.max(1.0, extent);

  bool close(_Pt2 a, _Pt2 b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return dx * dx + dy * dy <= eps * eps;
  }

  bool onSegment(_Pt2 a, _Pt2 b, _Pt2 p) =>
      p.x >= math.min(a.x, b.x) - eps &&
      p.x <= math.max(a.x, b.x) + eps &&
      p.y >= math.min(a.y, b.y) - eps &&
      p.y <= math.max(a.y, b.y) + eps;

  int sign(double value) => value > eps ? 1 : (value < -eps ? -1 : 0);

  /// Signed perpendicular distance of [p] from the line `a → b` (positive on
  /// the left of `a → b`); zero for a zero-length edge.
  double side(_Pt2 a, _Pt2 b, _Pt2 p) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (!(len > eps)) return 0.0;
    return (dx * (p.y - a.y) - dy * (p.x - a.x)) / len;
  }

  for (var i = 0; i < n; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % n];
    for (var j = i + 1; j < n; j++) {
      // Skip index-adjacent edges (including the wrap-around pair 0 / n-1).
      if (j == i + 1 || (i == 0 && j == n - 1)) continue;
      final c = pts[j];
      final d = pts[(j + 1) % n];
      // Edges sharing a near-coincident endpoint are adjacent; this also
      // tolerates a closed ring whose last vertex repeats the first one.
      if (close(a, c) || close(a, d) || close(b, c) || close(b, d)) continue;
      final lenAB = math.sqrt(
        (b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y),
      );
      final lenCD = math.sqrt(
        (d.x - c.x) * (d.x - c.x) + (d.y - c.y) * (d.y - c.y),
      );
      if (lenAB <= eps || lenCD <= eps) continue; // ignore zero-length edges

      final s1 = sign(side(a, b, c));
      final s2 = sign(side(a, b, d));
      final s3 = sign(side(c, d, a));
      final s4 = sign(side(c, d, b));
      // Proper crossing: endpoints of each edge strictly on opposite sides
      // of the other edge's line.
      if (s1 * s2 < 0 && s3 * s4 < 0) return true;
      // Endpoint touching the other segment (T-junction or collinear overlap;
      // a single-point touch of collinear edges is covered too).
      if ((s1 == 0 && onSegment(a, b, c)) ||
          (s2 == 0 && onSegment(a, b, d)) ||
          (s3 == 0 && onSegment(c, d, a)) ||
          (s4 == 0 && onSegment(c, d, b))) {
        return true;
      }
    }
  }
  return false;
}

// ===========================================================================
// OBB volume
// ===========================================================================

/// Result of [measureObbVolume]: an oriented bounding box of the point cloud
/// in source-world metres, with its long horizontal axis, robust heights along
/// `up`, and the axis-aligned box as a comparison baseline.
///
/// ## Corner order (overlay-ready)
///
/// [corners] has exactly 8 source-world points:
///
/// * `0..3` — bottom rectangle at [robustMinHeight], in order
///   `(-u,-v)`, `(+u,-v)`, `(+u,+v)`, `(-u,+v)` (counter-clockwise seen from
///   above);
/// * `4..7` — the same four corners at [robustMaxHeight].
///
/// Here `u` is the unit horizontal long axis (`lengthMeters`) and `v` the
/// unit horizontal short axis (`widthMeters`, 90° counter-clockwise from `u`).
/// Box edges are `0-1, 1-2, 2-3, 3-0`, `4-5, 5-6, 6-7, 7-4` and
/// `0-4, 1-5, 2-6, 3-7`.
///
/// ## Yaw convention
///
/// [yawDegrees] is the direction of the (undirected) long axis in the
/// horizontal frame: the angle of `u` measured from `e1` towards `e2`, where
/// `e1` is the normalized horizontal projection of world `+X` (falling back
/// to the projection of `+Y` when `up ≈ ±X`) and `e2 = up × e1`. For the
/// default `up = +Z` this is simply the angle from world `+X` towards `+Y`,
/// counter-clockwise in the XY plane. It is normalized to `[0, 180)`: because
/// the long axis is undirected, a box rotated `-30°` reports `150.0°` (the
/// same axis), and a square reports the orientation of the minimum-area
/// rectangle found first (its long axis is a tie).
class ObbVolumeResult {
  const ObbVolumeResult({
    required this.corners,
    required this.center,
    required this.lengthMeters,
    required this.widthMeters,
    required this.heightMeters,
    required this.yawDegrees,
    required this.obbVolume,
    required this.baseArea,
    required this.aabbVolume,
    required this.minHeight,
    required this.maxHeight,
    required this.robustMinHeight,
    required this.robustMaxHeight,
    required this.pointCount,
    required this.hullVertexCount,
  });

  /// The 8 source-world OBB corners; see the corner-order convention above.
  final List<vm.Vector3> corners;

  /// Source-world centre of the OBB: horizontal rectangle centre at the
  /// mid-height `(robustMinHeight + robustMaxHeight) / 2`.
  final vm.Vector3 center;

  /// Long horizontal edge length in metres (`lengthMeters >= widthMeters`).
  final double lengthMeters;

  /// Short horizontal edge length in metres.
  final double widthMeters;

  /// Robust height along `up`: `robustMaxHeight - robustMinHeight`, metres.
  final double heightMeters;

  /// Long-axis yaw in degrees, `[0, 180)`; see the yaw convention above.
  final double yawDegrees;

  /// `lengthMeters × widthMeters × heightMeters`, m³.
  final double obbVolume;

  /// `lengthMeters × widthMeters`, m².
  final double baseArea;

  /// Baseline axis-aligned box volume, m³: extents of all points in the
  /// horizontal `(e1, e2)` frame times the **raw** height range
  /// `maxHeight - minHeight` (so vertical outliers inflate it).
  final double aabbVolume;

  /// Raw minimum point height along `up`, metres.
  final double minHeight;

  /// Raw maximum point height along `up`, metres.
  final double maxHeight;

  /// Low robust height along `up`: the [lowQuantile] quantile of the point
  /// heights (linear interpolation), metres.
  final double robustMinHeight;

  /// High robust height along `up`: the [highQuantile] quantile, metres.
  final double robustMaxHeight;

  /// Number of input points.
  final int pointCount;

  /// Number of vertices on the 2D convex hull of the horizontal projection
  /// (collinear edge points excluded).
  final int hullVertexCount;

  /// Primary label: the OBB volume, e.g. `'1.000 m³'`.
  String get label => formatCubicMeters(obbVolume);

  /// Concise secondary readout, e.g.
  /// `长 2.000 × 宽 1.000 × 高 0.500 m · 底面积 2.000 m² · 方向 30.0° · AABB 2.083 m³`
  /// (always includes the AABB comparison).
  String get detailLabel =>
      '长 ${_fixed(lengthMeters, 3)} × 宽 ${_fixed(widthMeters, 3)} × '
      '高 ${_fixed(heightMeters, 3)} m'
      ' · 底面积 ${formatSquareMeters(baseArea)}'
      ' · 方向 ${_fixed(yawDegrees, 1)}°'
      ' · AABB ${formatCubicMeters(aabbVolume)}';
}

/// Measures a robust oriented bounding box for [points] (source world metres)
/// using `up` as the height direction (default `+Z`).
///
/// ## Method
///
/// 1. Normalize `up` and build the horizontal frame `(e1, e2)` described on
///    [ObbVolumeResult] (`e1` = projected `+X`, `e2 = up × e1`).
/// 2. Project all points to `(e1, e2)`; Andrew's monotone chain gives the 2D
///    convex hull. Every point participates, so an extreme horizontal outlier
///    expands the hull (and the box) — only vertical outliers are robust.
/// 3. Rotating calipers: evaluate the bounding rectangle aligned with each
///    hull edge and keep the minimum-area one. The longer side is `length`,
///    the shorter `width`; `yawDegrees` is the long-axis direction in
///    `[0, 180)` (see [ObbVolumeResult]).
/// 4. Heights along `up`: raw min/max for [ObbVolumeResult.minHeight] /
///    [ObbVolumeResult.maxHeight], and linear-interpolation quantiles
///    ([lowQuantile], [highQuantile], defaults 1 % / 99 %) for the robust
///    range used by the OBB. A far vertical outlier therefore leaves the OBB
///    volume unchanged while inflating `aabbVolume`.
/// 5. `aabbVolume` uses the extents of all points in the `(e1, e2)` frame
///    times the raw height range; when the box is axis-aligned in that frame
///    it equals `obbVolume`.
///
/// Quantiles are clamped to `[0, 1]`; if `lowQuantile > highQuantile` they
/// are swapped. Returns `null` for fewer than 3 points, any non-finite point
/// coordinate or quantile, a degenerate horizontal hull (fewer than 3 hull
/// vertices / zero projected area), or non-finite heights. A flat set of
/// points with a real horizontal hull is valid and yields a zero-volume box.
ObbVolumeResult? measureObbVolume(
  List<vm.Vector3> points, {
  vm.Vector3? up,
  double lowQuantile = 0.01,
  double highQuantile = 0.99,
}) {
  final n = points.length;
  if (n < 3) return null;
  for (final p in points) {
    if (!_isFiniteVector(p)) return null;
  }
  if (!lowQuantile.isFinite || !highQuantile.isFinite) return null;
  var qLow = lowQuantile.clamp(0.0, 1.0).toDouble();
  var qHigh = highQuantile.clamp(0.0, 1.0).toDouble();
  if (qLow > qHigh) {
    final swap = qLow;
    qLow = qHigh;
    qHigh = swap;
  }

  final upNormal = _resolveUp(up);
  final horizontal = _horizontalBasis(upNormal);
  final e1 = horizontal.e1;
  final e2 = horizontal.e2;

  final us = List<double>.filled(n, 0.0);
  final vs = List<double>.filled(n, 0.0);
  final hs = List<double>.filled(n, 0.0);
  var minUExtent = double.infinity, maxUExtent = -double.infinity;
  var minVExtent = double.infinity, maxVExtent = -double.infinity;
  for (var i = 0; i < n; i++) {
    final p = points[i];
    final u = _dot(p, e1);
    final v = _dot(p, e2);
    final h = _dot(p, upNormal);
    if (!u.isFinite || !v.isFinite || !h.isFinite) return null;
    us[i] = u;
    vs[i] = v;
    hs[i] = h;
    if (u < minUExtent) minUExtent = u;
    if (u > maxUExtent) maxUExtent = u;
    if (v < minVExtent) minVExtent = v;
    if (v > maxVExtent) maxVExtent = v;
  }

  // 2D convex hull of the horizontal projection.
  final projected = <_Pt2>[for (var i = 0; i < n; i++) _Pt2(us[i], vs[i], i)];
  final hull = _convexHullIndices(projected);
  if (hull.length < 3) return null;
  final hullPts = <_Pt2>[for (final i in hull) projected[i]];
  // Reject a numerically collapsed hull (relative area, translation invariant).
  final origin = hullPts[0];
  var hullArea2 = 0.0;
  for (var k = 1; k + 1 < hullPts.length; k++) {
    final a = hullPts[k];
    final b = hullPts[k + 1];
    hullArea2 +=
        (a.x - origin.x) * (b.y - origin.y) -
        (a.y - origin.y) * (b.x - origin.x);
  }
  if (!(hullArea2.abs() * 0.5 > 1e-12)) return null;

  // Rotating calipers: for every hull edge evaluate the bounding rectangle
  // aligned with that edge; keep the smallest area.
  final h = hullPts.length;
  var bestArea = double.infinity;
  var bestDirX = 1.0, bestDirY = 0.0;
  for (var i = 0; i < h; i++) {
    final a = hullPts[i];
    final b = hullPts[(i + 1) % h];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (!(len > 1e-15)) continue;
    final ex = dx / len;
    final ey = dy / len;
    final px = -ey;
    final py = ex;
    var minD = double.infinity, maxD = -double.infinity;
    var minP = double.infinity, maxP = -double.infinity;
    for (final p in hullPts) {
      final d = p.x * ex + p.y * ey;
      final q = p.x * px + p.y * py;
      if (d < minD) minD = d;
      if (d > maxD) maxD = d;
      if (q < minP) minP = q;
      if (q > maxP) maxP = q;
    }
    final extD = maxD - minD;
    final extP = maxP - minP;
    final area = extD * extP;
    final tolerance = bestArea.isFinite ? 1e-12 * math.max(1.0, bestArea) : 0.0;
    if (area < bestArea - tolerance) {
      bestArea = area;
      if (extD >= extP) {
        bestDirX = ex;
        bestDirY = ey;
      } else {
        bestDirX = px;
        bestDirY = py;
      }
    }
  }
  if (!bestArea.isFinite) return null;

  // Canonical long-axis yaw in [0, 180): the axis is undirected.
  var yaw = (math.atan2(bestDirY, bestDirX) * 180.0 / math.pi) % 180.0;
  if (yaw < 0.0) yaw += 180.0;
  if (yaw >= 180.0) yaw -= 180.0;
  if (yaw == 0.0) yaw = 0.0;

  var rad = yaw * math.pi / 180.0;
  var ux = math.cos(rad);
  var uy = math.sin(rad);
  var vx = -uy;
  var vy = ux;
  var extents = _projectExtents(us, vs, ux, uy, vx, vy);
  var length = extents.maxU - extents.minU;
  var width = extents.maxV - extents.minV;
  if (length < width) {
    // Rounding-level tie break for near-square rectangles: make the u axis
    // the long one (rotate the axes by +90°; yaw stays a valid orientation).
    yaw = (yaw + 90.0) % 180.0;
    if (yaw == 0.0) yaw = 0.0;
    rad = yaw * math.pi / 180.0;
    ux = math.cos(rad);
    uy = math.sin(rad);
    vx = -uy;
    vy = ux;
    extents = _projectExtents(us, vs, ux, uy, vx, vy);
    length = extents.maxU - extents.minU;
    width = extents.maxV - extents.minV;
  }
  final centerU = (extents.minU + extents.maxU) / 2.0;
  final centerV = (extents.minV + extents.maxV) / 2.0;

  // Robust heights along up.
  final sortedHeights = List<double>.of(hs)..sort();
  final minHeight = sortedHeights.first;
  final maxHeight = sortedHeights.last;
  final robustMinHeight = _percentileSorted(sortedHeights, qLow);
  final robustMaxHeight = _percentileSorted(sortedHeights, qHigh);
  if (!minHeight.isFinite ||
      !maxHeight.isFinite ||
      !robustMinHeight.isFinite ||
      !robustMaxHeight.isFinite) {
    return null;
  }
  final heightMeters = math.max(0.0, robustMaxHeight - robustMinHeight);

  final obbVolume = math.max(0.0, length) * math.max(0.0, width) * heightMeters;
  final baseArea = math.max(0.0, length) * math.max(0.0, width);
  final aabbVolume =
      (maxUExtent - minUExtent) *
      (maxVExtent - minVExtent) *
      math.max(0.0, maxHeight - minHeight);

  // Source-world axes and corners. 0..3 = bottom at robustMinHeight,
  // 4..7 = top at robustMaxHeight, in (-u,-v), (+u,-v), (+u,+v), (-u,+v).
  final uAxis = e1 * ux + e2 * uy;
  final vAxis = e1 * vx + e2 * vy;
  // `centerU` / `centerV` are coordinates along the rotated axes `uAxis` /
  // `vAxis`, so rebuild the horizontal centre from those axes (not from
  // `e1` / `e2`).
  final centerHorizontal = uAxis * centerU + vAxis * centerV;
  final center =
      centerHorizontal + upNormal * ((robustMinHeight + robustMaxHeight) / 2.0);
  vm.Vector3 corner(double signU, double signV, double height) =>
      centerHorizontal +
      uAxis * (signU * length / 2.0) +
      vAxis * (signV * width / 2.0) +
      upNormal * height;
  final corners = <vm.Vector3>[
    corner(-1.0, -1.0, robustMinHeight),
    corner(1.0, -1.0, robustMinHeight),
    corner(1.0, 1.0, robustMinHeight),
    corner(-1.0, 1.0, robustMinHeight),
    corner(-1.0, -1.0, robustMaxHeight),
    corner(1.0, -1.0, robustMaxHeight),
    corner(1.0, 1.0, robustMaxHeight),
    corner(-1.0, 1.0, robustMaxHeight),
  ];

  return ObbVolumeResult(
    corners: List<vm.Vector3>.unmodifiable(corners),
    center: center,
    lengthMeters: math.max(0.0, length),
    widthMeters: math.max(0.0, width),
    heightMeters: heightMeters,
    yawDegrees: yaw,
    obbVolume: obbVolume,
    baseArea: baseArea,
    aabbVolume: aabbVolume,
    minHeight: minHeight,
    maxHeight: maxHeight,
    robustMinHeight: robustMinHeight,
    robustMaxHeight: robustMaxHeight,
    pointCount: n,
    hullVertexCount: hull.length,
  );
}

/// Extents of the points `(us[i], vs[i])` projected onto orthonormal axes
/// `(ux, uy)` and `(vx, vy)` in the horizontal 2D frame.
({double minU, double maxU, double minV, double maxV}) _projectExtents(
  List<double> us,
  List<double> vs,
  double ux,
  double uy,
  double vx,
  double vy,
) {
  var minU = double.infinity, maxU = -double.infinity;
  var minV = double.infinity, maxV = -double.infinity;
  for (var i = 0; i < us.length; i++) {
    final pu = us[i] * ux + vs[i] * uy;
    final pv = us[i] * vx + vs[i] * vy;
    if (pu < minU) minU = pu;
    if (pu > maxU) maxU = pu;
    if (pv < minV) minV = pv;
    if (pv > maxV) maxV = pv;
  }
  return (minU: minU, maxU: maxU, minV: minV, maxV: maxV);
}

// ===========================================================================
// Heightfield volume
// ===========================================================================

/// Result of [measureHeightfieldVolume]: a single-top-surface height field
/// over a regular grid in the base plane, in source-world metres.
///
/// ## Model
///
/// The base plane is either horizontal (perpendicular to `up`, at an explicit
/// or automatic height) or the plane through three picked points. Points are
/// expressed in the orthonormal base-plane frame `(a, b, n)` as `(u, v, h)`
/// with `n` pointing upward; each occupied grid cell contributes its top
/// height `h` = the [topPercentile] quantile of its points' heights. The
/// signed cell volume is `top · gridMeters²`; cells with a negative top
/// contribute to [volumeBelow], cells with a positive top to [volumeAbove].
/// [netVolume] is `volumeAbove - volumeBelow`.
///
/// Cells with fewer than `minPointsPerCell` points are not valid and are
/// ignored. If no valid cell remains, the measurement is `null`.
///
/// [footprintCellCount] counts grid cell **centres** inside the 2D convex
/// hull of all points' `(u, v)` coordinates (boundary included);
/// [footprintArea] = `footprintCellCount · grid²`. [projectedArea] is the
/// valid-cell area `validCellCount · grid²`. [coverage] is
/// `validCellCount / footprintCellCount` clamped to `[0, 1]` (`0` when the
/// footprint has no cells; boundary cells can make the raw ratio exceed 1).
/// [lowCoverage] is `coverage < coverageWarningThreshold`.
///
/// [warnings] holds short Chinese tags, in this order where applicable:
/// `'采样不足'` (low coverage), `'点云过少'` (`validCellCount < 4` or
/// `pointCount < 10`), `'三点基准无效'` (a `threePointBase` was supplied but
/// could not define a plane, so the horizontal base was used instead). It is
/// empty for a healthy measurement.
///
/// [footprintHull] is the ordered 2D convex hull polygon of the range points
/// (open: the first vertex is not repeated), converted back to source-world
/// 3D **on the base plane**: `origin + a·u + b·v`. It is non-empty whenever
/// the input has at least one point (it may hold fewer than 3 vertices for a
/// horizontally collinear cloud; the footprint then has no cells).
class HeightfieldResult {
  const HeightfieldResult({
    required this.volumeAbove,
    required this.volumeBelow,
    required this.netVolume,
    required this.projectedArea,
    required this.footprintArea,
    required this.coverage,
    required this.maxHeight,
    required this.meanHeight,
    required this.validCellCount,
    required this.footprintCellCount,
    required this.pointCount,
    required this.gridMeters,
    required this.topPercentile,
    required this.baseMode,
    required this.autoBaseHeight,
    required this.baseHeight,
    required this.lowCoverage,
    required this.warnings,
    required this.footprintHull,
  });

  /// `Σ max(top, 0) · cellArea` over valid cells, m³.
  final double volumeAbove;

  /// `Σ max(-top, 0) · cellArea` over valid cells, m³.
  final double volumeBelow;

  /// `volumeAbove - volumeBelow`, m³ (negative = net below the base).
  final double netVolume;

  /// `validCellCount · gridMeters²`, m².
  final double projectedArea;

  /// `footprintCellCount · gridMeters²`, m².
  final double footprintArea;

  /// `validCellCount / footprintCellCount` clamped to `[0, 1]`; `0` when the
  /// footprint has no cells.
  final double coverage;

  /// Largest signed cell top over valid cells, metres (`top` along the base
  /// normal, relative to the base plane).
  final double maxHeight;

  /// Mean signed cell top over valid cells, metres.
  final double meanHeight;

  /// Number of occupied grid cells with at least `minPointsPerCell` points.
  final int validCellCount;

  /// Number of grid cell centres inside the 2D convex hull footprint.
  final int footprintCellCount;

  /// Number of input points.
  final int pointCount;

  /// Grid cell size in metres (as requested).
  final double gridMeters;

  /// Top-surface percentile used per cell, clamped to `[0, 1]`.
  final double topPercentile;

  /// Resolved base mode: `'auto'` (horizontal, automatic 5th percentile),
  /// `'manual'` (horizontal, explicit `horizontalBase`) or `'threePoint'`
  /// (plane through [threePointBase]). A non-null but unusable
  /// `threePointBase` falls back to the horizontal path.
  final String baseMode;

  /// Automatic horizontal base height (the 5th percentile of the point
  /// heights along `up`) when [baseMode] is `'auto'`; otherwise `null`.
  final double? autoBaseHeight;

  /// Resolved base-plane offset along `up`: for horizontal modes the plane's
  /// height (`p · up`); for `'threePoint'` the height of the plane origin
  /// `p1 · up` (heights there are measured from the plane, not from this
  /// offset). May be shown next to [baseMode].
  final double baseHeight;

  /// `coverage < coverageWarningThreshold`.
  final bool lowCoverage;

  /// Short Chinese warning tags; empty when nothing is wrong. See the type
  /// docs for the exact set and order.
  final List<String> warnings;

  /// Ordered, open 2D convex hull polygon of the footprint converted to
  /// source-world 3D on the base plane (no repeated closing vertex).
  final List<vm.Vector3> footprintHull;

  /// Primary label: the net volume, e.g. `'6.000 m³'`.
  String get label => formatCubicMeters(netVolume);

  /// Concise secondary readout, e.g.
  /// `高度场 · 上方 6.000 m³ · 下方 0.000 m³ · 覆盖 100% · 投影 12.00 m² · 基准 自动 -0.040 m · 网格 8 cm · 顶部 90%`
  /// — always includes coverage, method/base mode, grid and top percentile;
  /// warning tags are appended when present.
  String get detailLabel {
    final baseText = switch (baseMode) {
      'auto' => '自动 ${_fixed(baseHeight, 3)} m',
      'manual' => '手动 ${_fixed(baseHeight, 3)} m',
      _ => '三点',
    };
    final buffer = StringBuffer()
      ..write('高度场 · 上方 ${formatCubicMeters(volumeAbove)}')
      ..write(' · 下方 ${formatCubicMeters(volumeBelow)}')
      ..write(' · 覆盖 ${(coverage * 100.0).round()}%')
      ..write(' · 投影 ${_fixed(projectedArea, 2)} m²')
      ..write(' · 基准 $baseText')
      ..write(' · 网格 ${_formatCentimeters(gridMeters)}')
      ..write(' · 顶部 ${_formatPercent(topPercentile)}');
    for (final warning in warnings) {
      buffer.write(' · $warning');
    }
    return buffer.toString();
  }
}

/// Automatic horizontal base plane offset: the [percentile] (default 5 %)
/// of the point heights `p · up`, with linear interpolation. `up` is
/// normalized defensively (fallback `+Z`, see the file conventions);
/// non-finite points are skipped. Returns `null` when no finite point exists.
/// [percentile] is clamped to `[0, 1]`; a non-finite percentile uses `0.05`.
double? autoHorizontalBase(
  List<vm.Vector3> points, {
  vm.Vector3? up,
  double percentile = 0.05,
}) {
  final upNormal = _resolveUp(up);
  final q = percentile.isFinite ? percentile.clamp(0.0, 1.0).toDouble() : 0.05;
  final heights = <double>[];
  for (final p in points) {
    if (!_isFiniteVector(p)) continue;
    heights.add(_dot(p, upNormal));
  }
  if (heights.isEmpty) return null;
  heights.sort();
  return _percentileSorted(heights, q);
}

/// A resolved three-point base plane: origin `p1`, orthonormal in-plane axes
/// `a` (towards `p2`, projected) and `b = n × a`, with unit `normal n`
/// oriented so `n · up >= 0` (positive whenever the plane is not vertical).
class _ThreePointPlane {
  const _ThreePointPlane({
    required this.origin,
    required this.a,
    required this.b,
    required this.normal,
  });

  final vm.Vector3 origin;
  final vm.Vector3 a;
  final vm.Vector3 b;
  final vm.Vector3 normal;
}

/// Resolves `threePointBase` into a plane frame, or `null` when it is not
/// exactly three finite, distinct, non-collinear points.
_ThreePointPlane? _resolveThreePointBase(
  List<vm.Vector3>? base,
  vm.Vector3 upNormal,
) {
  if (base == null || base.length != 3) return null;
  final p1 = base[0];
  final p2 = base[1];
  final p3 = base[2];
  if (!_isFiniteVector(p1) || !_isFiniteVector(p2) || !_isFiniteVector(p3)) {
    return null;
  }
  final edge1 = p2 - p1;
  final edge2 = p3 - p1;
  final len1 = edge1.length;
  final len2 = edge2.length;
  if (!(len1 > 1e-9) || !(len2 > 1e-9)) return null;
  final rawNormal = _cross(edge1, edge2);
  final rawLen = rawNormal.length;
  if (!(rawLen > 1e-9 * math.max(1.0, len1 * len2))) return null;
  var normal = rawNormal / rawLen;
  if (_dot(normal, upNormal) < 0.0) normal = normal * -1.0;
  // In-plane unit axis from p1 towards p2, projected onto the plane.
  var a = edge1 - normal * _dot(edge1, normal);
  if (a.length2 < 1e-18) {
    a = edge2 - normal * _dot(edge2, normal);
  }
  final aLen = a.length;
  if (!(aLen > 1e-9) || !aLen.isFinite) return null;
  a = a / aLen;
  final b = _cross(normal, a).normalized();
  if (!_isFiniteVector(b) || b.length2 < 0.5) return null;
  return _ThreePointPlane(origin: _copy(p1), a: a, b: b, normal: normal);
}

/// Measures the volume between a base plane and a single-top-surface height
/// field of [points] (source world metres) on a regular grid.
///
/// ## Base plane
///
/// * When [threePointBase] is exactly 3 finite, distinct, non-collinear
///   points, their plane is the base (this takes precedence over
///   [horizontalBase]): origin `p1`, normal oriented so `n · up > 0`,
///   `a = normalize((p2 - p1) projected onto the plane)`, `b = n × a`, and
///   `u = rel·a`, `v = rel·b`, `h = rel·n` with `rel = p - p1`. A non-null
///   but unusable `threePointBase` is ignored (with warning `'三点基准无效'`)
///   and the horizontal path is used.
/// * Otherwise the base is horizontal: the plane perpendicular to `up` at
///   [horizontalBase] (`baseMode = 'manual'`), or, when that is null or
///   non-finite, at the 5th percentile of the point heights
///   (`baseMode = 'auto'`, [HeightfieldResult.autoBaseHeight]); `origin =
///   up · baseHeight`, `a = e1`, `b = e2`, `n = up`, and `h = p·up - base`.
///
/// ## Grid
///
/// Cell indices are `floor(u / gridMeters)`, `floor(v / gridMeters)`; every
/// occupied cell gathers its points' signed heights. The cell top is the
/// [topPercentile] quantile (linear interpolation; a single point is its own
/// top). Cells with fewer than [minPointsPerCell] points are ignored. The
/// valid count is therefore a cell count, not a point count —
/// [HeightfieldResult.projectedArea] can exceed the convex hull area.
///
/// Footprint: the 2D convex hull of all `(u, v)` points; every grid cell whose
/// centre lies inside or on that hull (dense scan over the bounding cells,
/// boundary inclusive) is a footprint cell. Footprint hull vertices are
/// returned in source-world 3D on the base plane as
/// [HeightfieldResult.footprintHull] (open, ordered).
///
/// Returns `null` for fewer than 3 points, any non-finite point coordinate,
/// a non-finite or non-positive [gridMeters], or when no valid cell remains.
/// [topPercentile] and [coverageWarningThreshold] are clamped to `[0, 1]`;
/// a non-finite [topPercentile] uses `0.90` and a non-finite threshold uses
/// `0.60`; [minPointsPerCell] is at least `1`.
///
/// Warnings: `'采样不足'` when `coverage < coverageWarningThreshold`,
/// `'点云过少'` when `validCellCount < 4 || pointCount < 10`, and
/// `'三点基准无效'` on the fallback described above.
HeightfieldResult? measureHeightfieldVolume(
  List<vm.Vector3> points, {
  vm.Vector3? up,
  double gridMeters = 0.08,
  double topPercentile = 0.90,
  double? horizontalBase,
  List<vm.Vector3>? threePointBase,
  int minPointsPerCell = 1,
  double coverageWarningThreshold = 0.60,
}) {
  final pointCount = points.length;
  if (pointCount < 3) return null;
  for (final p in points) {
    if (!_isFiniteVector(p)) return null;
  }
  if (!gridMeters.isFinite || gridMeters <= 0.0) return null;

  final upNormal = _resolveUp(up);
  final warnings = <String>[];
  final topQ = topPercentile.isFinite
      ? topPercentile.clamp(0.0, 1.0).toDouble()
      : 0.90;
  final minPoints = minPointsPerCell < 1 ? 1 : minPointsPerCell;
  final warnThreshold = coverageWarningThreshold.isFinite
      ? coverageWarningThreshold.clamp(0.0, 1.0).toDouble()
      : 0.60;

  // ---- Resolve the base plane and the orthonormal frame (a, b, n). --------
  final threePoint = _resolveThreePointBase(threePointBase, upNormal);
  final bool threePointInvalid = threePointBase != null && threePoint == null;
  final vm.Vector3 origin;
  final vm.Vector3 a;
  final vm.Vector3 b;
  final vm.Vector3 n;
  final String baseMode;
  final double? autoBaseHeight;
  final double baseHeight;
  if (threePoint != null) {
    n = threePoint.normal;
    origin = threePoint.origin;
    a = threePoint.a;
    b = threePoint.b;
    baseMode = 'threePoint';
    autoBaseHeight = null;
    baseHeight = _dot(origin, upNormal);
  } else {
    final horizontal = _horizontalBasis(upNormal);
    n = upNormal;
    a = horizontal.e1;
    b = horizontal.e2;
    double resolvedBase;
    if (horizontalBase != null && horizontalBase.isFinite) {
      baseMode = 'manual';
      resolvedBase = horizontalBase;
      autoBaseHeight = null;
    } else {
      baseMode = 'auto';
      final auto = autoHorizontalBase(points, up: upNormal, percentile: 0.05);
      if (auto == null || !auto.isFinite) return null;
      resolvedBase = auto;
      autoBaseHeight = auto;
    }
    baseHeight = resolvedBase;
    origin = upNormal * resolvedBase;
  }

  // ---- Express every point in the base frame. ------------------------------
  final us = List<double>.filled(pointCount, 0.0);
  final vs = List<double>.filled(pointCount, 0.0);
  final hs = List<double>.filled(pointCount, 0.0);
  var minU = double.infinity, maxU = -double.infinity;
  var minV = double.infinity, maxV = -double.infinity;
  for (var i = 0; i < pointCount; i++) {
    final p = points[i];
    final rx = p.x - origin.x;
    final ry = p.y - origin.y;
    final rz = p.z - origin.z;
    final u = rx * a.x + ry * a.y + rz * a.z;
    final v = rx * b.x + ry * b.y + rz * b.z;
    final h = rx * n.x + ry * n.y + rz * n.z;
    if (!u.isFinite || !v.isFinite || !h.isFinite) return null;
    us[i] = u;
    vs[i] = v;
    hs[i] = h;
    if (u < minU) minU = u;
    if (u > maxU) maxU = u;
    if (v < minV) minV = v;
    if (v > maxV) maxV = v;
  }

  // ---- Bin points into grid cells; compute per-cell tops. ------------------
  final cells = <(int, int), List<double>>{};
  for (var i = 0; i < pointCount; i++) {
    final ci = (us[i] / gridMeters).floor();
    final cj = (vs[i] / gridMeters).floor();
    cells.putIfAbsent((ci, cj), () => <double>[]).add(hs[i]);
  }
  final cellArea = gridMeters * gridMeters;
  var validCellCount = 0;
  var volumeAbove = 0.0;
  var volumeBelow = 0.0;
  var maxHeight = -double.infinity;
  var sumTops = 0.0;
  for (final values in cells.values) {
    if (values.length < minPoints) continue;
    values.sort();
    final top = _percentileSorted(values, topQ);
    if (!top.isFinite) continue;
    validCellCount++;
    if (top > 0.0) {
      volumeAbove += top * cellArea;
    } else {
      volumeBelow += -top * cellArea;
    }
    if (top > maxHeight) maxHeight = top;
    sumTops += top;
  }
  if (validCellCount == 0) return null;

  // ---- Footprint: convex hull of all (u, v), cell centres inside it. -------
  final projected = <_Pt2>[
    for (var i = 0; i < pointCount; i++) _Pt2(us[i], vs[i], i),
  ];
  final hull = _convexHullIndices(projected);
  final hullPts = <_Pt2>[for (final i in hull) projected[i]];
  final footprintCellCount = _countFootprintCells(
    hullPts,
    gridMeters,
    minU,
    maxU,
    minV,
    maxV,
  );
  final footprintArea = footprintCellCount * cellArea;
  final coverage = footprintCellCount == 0
      ? 0.0
      : math.min(1.0, validCellCount / footprintCellCount);
  final lowCoverage = coverage < warnThreshold;

  if (lowCoverage) warnings.add('采样不足');
  if (validCellCount < 4 || pointCount < 10) warnings.add('点云过少');
  if (threePointInvalid) warnings.add('三点基准无效');

  // Ordered open hull polygon, lifted back to source-world 3D on the base
  // plane: origin + a·u + b·v.
  final footprintHull = <vm.Vector3>[
    for (final p in hullPts) origin + a * p.x + b * p.y,
  ];

  return HeightfieldResult(
    volumeAbove: _cleanZero(volumeAbove),
    volumeBelow: _cleanZero(volumeBelow),
    netVolume: _cleanZero(volumeAbove - volumeBelow),
    projectedArea: validCellCount * cellArea,
    footprintArea: footprintArea,
    coverage: coverage,
    maxHeight: maxHeight,
    meanHeight: sumTops / validCellCount,
    validCellCount: validCellCount,
    footprintCellCount: footprintCellCount,
    pointCount: pointCount,
    gridMeters: gridMeters,
    topPercentile: topQ,
    baseMode: baseMode,
    autoBaseHeight: autoBaseHeight,
    baseHeight: baseHeight,
    lowCoverage: lowCoverage,
    warnings: List<String>.unmodifiable(warnings),
    footprintHull: List<vm.Vector3>.unmodifiable(footprintHull),
  );
}

/// Counts grid cell centres inside (or on the boundary of) a convex polygon.
///
/// [hull] is a counter-clockwise 2D convex polygon. Because it is convex and
/// counter-clockwise, a point is inside or on the boundary exactly when it
/// lies on the left side of (or on) every edge. A dense scan over the
/// bounding grid cells is used; the boundary tolerance is `1e-9 · scale`
/// metres.
int _countFootprintCells(
  List<_Pt2> hull,
  double gridMeters,
  double minU,
  double maxU,
  double minV,
  double maxV,
) {
  final h = hull.length;
  if (h < 3) return 0;
  final iMin = (minU / gridMeters).floor();
  final iMax = (maxU / gridMeters).floor();
  final jMin = (minV / gridMeters).floor();
  final jMax = (maxV / gridMeters).floor();
  if (iMax < iMin || jMax < jMin) return 0;

  var scale = 1.0;
  for (final p in hull) {
    if (p.x.abs() > scale) scale = p.x.abs();
    if (p.y.abs() > scale) scale = p.y.abs();
  }
  final eps = 1e-9 * scale;

  // Precompute the half-plane data of every hull edge.
  final edgeAx = List<double>.filled(h, 0.0);
  final edgeAy = List<double>.filled(h, 0.0);
  final edgeDx = List<double>.filled(h, 0.0);
  final edgeDy = List<double>.filled(h, 0.0);
  final edgeTol = List<double>.filled(h, 0.0);
  for (var k = 0; k < h; k++) {
    final p = hull[k];
    final q = hull[(k + 1) % h];
    edgeAx[k] = p.x;
    edgeAy[k] = p.y;
    edgeDx[k] = q.x - p.x;
    edgeDy[k] = q.y - p.y;
    edgeTol[k] = eps * math.sqrt(edgeDx[k] * edgeDx[k] + edgeDy[k] * edgeDy[k]);
  }

  var count = 0;
  for (var ci = iMin; ci <= iMax; ci++) {
    final cx = (ci + 0.5) * gridMeters;
    for (var cj = jMin; cj <= jMax; cj++) {
      final cy = (cj + 0.5) * gridMeters;
      var inside = true;
      for (var k = 0; k < h; k++) {
        final cross =
            edgeDx[k] * (cy - edgeAy[k]) - edgeDy[k] * (cx - edgeAx[k]);
        if (cross < -edgeTol[k]) {
          inside = false;
          break;
        }
      }
      if (inside) count++;
    }
  }
  return count;
}

// ===========================================================================
// Axis-aligned slab section
// ===========================================================================

/// Result of [measureSection]: the convex hull of the points inside an
/// axis-aligned slab, projected onto the plane perpendicular to the axis.
///
/// * [axis] is the canonical `'X'`, `'Y'` or `'Z'` slice axis.
/// * [hullArea] is the shoelace area of the 2D convex hull; [width] and
///   [height] are its extents in the plane:
///   * axis `X` → plane `(Y, Z)`: width = Y extent, height = Z extent;
///   * axis `Y` → plane `(X, Z)`: width = X extent, height = Z extent;
///   * axis `Z` → plane `(X, Y)`: width = X extent, height = Y extent.
/// * [hullPoints] is the ordered convex hull polygon in **source-world 3D**
///   (original point coordinates, open: the first vertex is not repeated).
/// * [slicePoints] are the source points inside the slab (original
///   coordinates) for overlay; at most `maxSliceOverlayPoints` of them, in
///   original order when everything fits, otherwise uniformly strided.
/// * [pointCount] is the number of slab points before any overlay cap.
class SectionMeasurement {
  const SectionMeasurement({
    required this.axis,
    required this.position,
    required this.thickness,
    required this.pointCount,
    required this.hullArea,
    required this.width,
    required this.height,
    required this.perimeter,
    required this.hullPoints,
    required this.slicePoints,
  });

  /// Canonical slice axis: `'X'`, `'Y'` or `'Z'`.
  final String axis;

  /// Slab centre along [axis] (source-world metres).
  final double position;

  /// Slab thickness in metres (as requested; the slab is
  /// `|p[axis] - position| <= thickness / 2`).
  final double thickness;

  /// Number of source points inside the slab (before the overlay cap).
  final int pointCount;

  /// Area of the 2D convex hull of the slab points, m².
  final double hullArea;

  /// Extent of the hull along the first in-plane axis (see the type docs).
  final double width;

  /// Extent of the hull along the second in-plane axis (see the type docs).
  final double height;

  /// Perimeter of the 2D convex hull, metres.
  final double perimeter;

  /// Ordered convex hull polygon in source-world 3D, open (no closing repeat).
  final List<vm.Vector3> hullPoints;

  /// Slab points for overlay (source-world 3D), capped to the requested
  /// maximum; see the type docs.
  final List<vm.Vector3> slicePoints;

  /// Primary label: the hull area, e.g. `'2.000 m²'`.
  String get label => formatSquareMeters(hullArea);

  /// Concise secondary readout, e.g.
  /// `X 1.250 m · 厚 5 cm · 面积 2.000 m² · 宽 2.000 × 高 1.000 m · 8 点`.
  String get detailLabel =>
      '$axis ${_fixed(position, 3)} m'
      ' · 厚 ${_formatCentimeters(thickness)}'
      ' · 面积 ${formatSquareMeters(hullArea)}'
      ' · 宽 ${_fixed(width, 3)} × 高 ${_fixed(height, 3)} m'
      ' · $pointCount 点';
}

double _axisCoordinate(vm.Vector3 p, int axisIndex) =>
    axisIndex == 0 ? p.x : (axisIndex == 1 ? p.y : p.z);

/// Measures the convex hull of the points inside an axis-aligned slab.
///
/// [axis] accepts `'X'`, `'Y'` or `'Z'` (case-insensitive, trimmed; the
/// canonical upper-case letter is stored). The slab contains every finite
/// point with `|p[axis] - position| <= thickness / 2 + ε`, where the tiny ε
/// (`1e-9 · max(1, |position| + thickness / 2)`) keeps points that sit
/// exactly on the slab boundary from being lost to floating-point rounding.
/// Slab points are projected onto the other two world axes, their 2D convex
/// hull is computed with Andrew's monotone chain (collinear edge points
/// dropped), and [SectionMeasurement.hullArea] / [SectionMeasurement.perimeter]
/// / extents are measured on that hull.
///
/// [SectionMeasurement.hullPoints] keeps the original 3D coordinates of the
/// hull vertices (not projected coordinates) and is open/ordered; the hull
/// order is counter-clockwise in the `(width axis, height axis)` plane.
/// [SectionMeasurement.slicePoints] contains every slab point when there are
/// at most [maxSliceOverlayPoints]; otherwise indices `floor(k·n / cap)` for
/// `k = 0..cap-1` give a uniform stride of exactly `cap` points. A cap of
/// zero or less yields an empty overlay list.
///
/// Returns `null` for an unknown axis, non-finite [position] or [thickness],
/// `thickness <= 0`, an empty slab, a degenerate hull (fewer than 3 hull
/// vertices) or a hull area below `1e-9 m²`.
SectionMeasurement? measureSection(
  List<vm.Vector3> points, {
  required String axis,
  required double position,
  double thickness = 0.05,
  int maxSliceOverlayPoints = 1200,
}) {
  final canonicalAxis = axis.trim().toUpperCase();
  final (int widthIndex, int heightIndex, int sliceIndex) indices =
      switch (canonicalAxis) {
        'X' => (1, 2, 0),
        'Y' => (0, 2, 1),
        'Z' => (0, 1, 2),
        _ => (-1, -1, -1),
      };
  if (indices.$1 < 0) return null;
  if (!position.isFinite) return null;
  if (!thickness.isFinite || thickness <= 0.0) return null;
  final widthIndex = indices.$1;
  final heightIndex = indices.$2;
  final sliceIndex = indices.$3;

  final half = thickness / 2.0;
  final tolerance = 1e-9 * math.max(1.0, position.abs() + half);
  final slab = <vm.Vector3>[];
  for (final p in points) {
    if (!_isFiniteVector(p)) continue;
    final offset = _axisCoordinate(p, sliceIndex) - position;
    if (offset.abs() <= half + tolerance) slab.add(_copy(p));
  }
  if (slab.isEmpty) return null;

  final projected = <_Pt2>[
    for (var i = 0; i < slab.length; i++)
      _Pt2(
        _axisCoordinate(slab[i], widthIndex),
        _axisCoordinate(slab[i], heightIndex),
        i,
      ),
  ];
  final hull = _convexHullIndices(projected);
  if (hull.length < 3) return null;
  final hullPts = <_Pt2>[for (final i in hull) projected[i]];

  var area2 = 0.0;
  var perimeter = 0.0;
  var minW = double.infinity, maxW = -double.infinity;
  var minH = double.infinity, maxH = -double.infinity;
  for (var k = 0; k < hullPts.length; k++) {
    final p = hullPts[k];
    final q = hullPts[(k + 1) % hullPts.length];
    area2 += p.x * q.y - q.x * p.y;
    final dx = q.x - p.x;
    final dy = q.y - p.y;
    perimeter += math.sqrt(dx * dx + dy * dy);
    if (p.x < minW) minW = p.x;
    if (p.x > maxW) maxW = p.x;
    if (p.y < minH) minH = p.y;
    if (p.y > maxH) maxH = p.y;
  }
  final hullArea = area2.abs() * 0.5;
  if (!hullArea.isFinite || hullArea < _degenerateArea) return null;
  final width = maxW - minW;
  final height = maxH - minH;

  // Overlay points: everything when it fits, otherwise a uniform stride.
  final cap = maxSliceOverlayPoints < 0 ? 0 : maxSliceOverlayPoints;
  final List<vm.Vector3> overlay;
  if (cap == 0) {
    overlay = const <vm.Vector3>[];
  } else if (slab.length <= cap) {
    overlay = slab;
  } else {
    overlay = <vm.Vector3>[
      for (var k = 0; k < cap; k++) slab[(k * slab.length / cap).floor()],
    ];
  }

  return SectionMeasurement(
    axis: canonicalAxis,
    position: position,
    thickness: thickness,
    pointCount: slab.length,
    hullArea: _cleanZero(hullArea),
    width: _cleanZero(width),
    height: _cleanZero(height),
    perimeter: _cleanZero(perimeter),
    hullPoints: List<vm.Vector3>.unmodifiable(<vm.Vector3>[
      for (final i in hull) slab[i],
    ]),
    slicePoints: List<vm.Vector3>.unmodifiable(overlay),
  );
}
