// Connected planar-region fitting for measurement locks (v0.53).
//
// A plane equation is infinite; a measurement surface patch is not. This
// helper grows a 2-D occupancy component from the lock seed inside a residual
// band, refits the plane using only the connected members, and returns a
// compact membership mask. The caller maps the mask to display indices and
// feeds the result into highlight/mesh/picking.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart' as vm;

/// Result of [ConnectedPlaneRegionFitter.fit]. [memberMask] is indexed by the
/// caller's point index and is 1 for members of the seed-connected planar
/// component.
class ConnectedPlaneRegionResult {
  const ConnectedPlaneRegionResult({
    required this.memberMask,
    required this.memberCount,
    required this.cellCount,
    required this.cellSizeMeters,
    required this.areaMeters2,
    required this.centroid,
    required this.normal,
    required this.rmsMeters,
    required this.iterations,
  });

  final Uint8List memberMask;
  final int memberCount;
  final int cellCount;
  final double cellSizeMeters;

  /// Sum of occupied connectivity cells × cellSize² (a grid area estimate).
  final double areaMeters2;
  final vm.Vector3 centroid;
  final vm.Vector3 normal;

  /// RMS of the final connected members about the refined plane.
  final double rmsMeters;
  final int iterations;
}

class ConnectedPlaneRegionFitter {
  const ConnectedPlaneRegionFitter._();

  /// Grows the seed-connected component of [positionAt] points that lie within
  /// [halfBandMeters] of the plane, and refits the plane on that component.
  ///
  /// Points are connected when their projections onto the current plane occupy
  /// the same or an adjacent cell (8-neighbourhood). [cellSizeMeters] should
  /// follow the working point spacing (display voxel spacing / candidate
  /// spacing). Points rejected by [eligibilityMask] are ignored; the core
  /// caller passes the active polygon-selection mask when a selection filter is
  /// in use.
  ///
  /// Returns null when no occupied cell is found near the seed, or when the
  /// seed component is smaller than [minMemberCount] / [minCellCount], or when
  /// the occupancy becomes unreasonably large ([maxCells]).
  static ConnectedPlaneRegionResult? fit({
    required int pointCount,
    required vm.Vector3 Function(int index) positionAt,
    required vm.Vector3 planePoint,
    required vm.Vector3 planeNormal,
    required vm.Vector3 seedPoint,
    required double halfBandMeters,
    required double cellSizeMeters,
    Uint8List? eligibilityMask,
    int maxIterations = 2,
    int minMemberCount = 4,
    int minCellCount = 1,
    int maxCells = 6000000,
  }) {
    if (pointCount <= 0 ||
        !halfBandMeters.isFinite ||
        halfBandMeters <= 0 ||
        !cellSizeMeters.isFinite ||
        cellSizeMeters <= 0 ||
        !_finite(planePoint) ||
        !_finite(seedPoint)) {
      return null;
    }
    final n0 = vm.Vector3.copy(planeNormal);
    if (!_finite(n0) || n0.length2 < 1e-18) return null;
    n0.normalize();
    var currentPoint = vm.Vector3.copy(planePoint);
    var currentNormal = n0;
    _Growth? latest;
    var iterations = 0;
    final limit = math.max(1, maxIterations);
    for (var iter = 0; iter < limit + 1; iter++) {
      final growth = _grow(
        pointCount: pointCount,
        positionAt: positionAt,
        planePoint: currentPoint,
        planeNormal: currentNormal,
        seedPoint: seedPoint,
        halfBandMeters: halfBandMeters,
        cellSizeMeters: cellSizeMeters,
        eligibilityMask: eligibilityMask,
        maxCells: maxCells,
      );
      if (growth == null) break;
      final refined = _refit(growth);
      if (refined == null) {
        latest = growth;
        iterations++;
        break;
      }
      final dot = (refined.$2.dot(currentNormal)).abs().clamp(-1.0, 1.0);
      final shift = (refined.$1 - currentPoint).length;
      latest = growth;
      iterations++;
      currentPoint = refined.$1;
      currentNormal = refined.$2;
      if (iter > 0 && dot > 0.999999 && shift < 1e-4) break;
    }
    if (latest == null) return null;
    final refined = _refit(latest);
    // A plane region needs a real (non-degenerate) final plane; never fall
    // back to the previous iteration's plane or to an unfittable member set.
    if (refined == null) return null;
    final finalPoint = refined.$1;
    final finalNormal = refined.$2;
    if (latest.memberCount < minMemberCount ||
        latest.cellCount < minCellCount) {
      return null;
    }
    final total = latest.count;
    final cx = latest.sumX / total;
    final cy = latest.sumY / total;
    final cz = latest.sumZ / total;
    final xx = latest.sumXX / total - cx * cx;
    final xy = latest.sumXY / total - cx * cy;
    final xz = latest.sumXZ / total - cx * cz;
    final yy = latest.sumYY / total - cy * cy;
    final yz = latest.sumYZ / total - cy * cz;
    final zz = latest.sumZZ / total - cz * cz;
    final covN = vm.Vector3(
      xx * finalNormal.x + xy * finalNormal.y + xz * finalNormal.z,
      xy * finalNormal.x + yy * finalNormal.y + yz * finalNormal.z,
      xz * finalNormal.x + yz * finalNormal.y + zz * finalNormal.z,
    );
    final rms = math.sqrt(math.max(0.0, covN.dot(finalNormal)));
    if (!rms.isFinite) return null;
    if (finalNormal.dot(n0) < 0) finalNormal.negate();
    return ConnectedPlaneRegionResult(
      memberMask: latest.mask,
      memberCount: latest.memberCount,
      cellCount: latest.cellCount,
      cellSizeMeters: cellSizeMeters,
      areaMeters2: latest.cellCount * cellSizeMeters * cellSizeMeters,
      centroid: finalPoint,
      normal: finalNormal,
      rmsMeters: rms,
      iterations: iterations,
    );
  }

  static _Growth? _grow({
    required int pointCount,
    required vm.Vector3 Function(int index) positionAt,
    required vm.Vector3 planePoint,
    required vm.Vector3 planeNormal,
    required vm.Vector3 seedPoint,
    required double halfBandMeters,
    required double cellSizeMeters,
    Uint8List? eligibilityMask,
    required int maxCells,
  }) {
    final (u, v) = _basis(planeNormal);
    final occupied = <int>{};
    final px = planePoint.x, py = planePoint.y, pz = planePoint.z;
    final nx = planeNormal.x, ny = planeNormal.y, nz = planeNormal.z;
    final ux = u.x, uy = u.y, uz = u.z;
    final vx = v.x, vy = v.y, vz = v.z;
    final invCell = 1.0 / cellSizeMeters;
    for (var i = 0; i < pointCount; i++) {
      if (eligibilityMask != null &&
          (i >= eligibilityMask.length || eligibilityMask[i] == 0)) {
        continue;
      }
      final p = positionAt(i);
      if (!_finite(p)) continue;
      final dx = p.x - px, dy = p.y - py, dz = p.z - pz;
      final residual = dx * nx + dy * ny + dz * nz;
      if (!residual.isFinite || residual.abs() > halfBandMeters + 1e-12) {
        continue;
      }
      final cx = ((dx * ux + dy * uy + dz * uz) * invCell).floor();
      final cy = ((dx * vx + dy * vy + dz * vz) * invCell).floor();
      occupied.add(_cellKey(cx, cy));
      if (occupied.length > maxCells) return null;
    }
    if (occupied.isEmpty) return null;

    // Seed cell: use the nearest occupied cell within a spacing-scaled radius.
    final sdx = seedPoint.x - px,
        sdy = seedPoint.y - py,
        sdz = seedPoint.z - pz;
    final sx = (sdx * ux + sdy * uy + sdz * uz) * invCell;
    final sy = (sdx * vx + sdy * vy + sdz * vz) * invCell;
    final scx = sx.floor();
    final scy = sy.floor();
    final searchCells = math.max(
      3,
      (math.max(0.30, cellSizeMeters * 3) * invCell).ceil(),
    );
    int? seedKey;
    var best = double.infinity;
    for (var oy = -searchCells; oy <= searchCells; oy++) {
      for (var ox = -searchCells; ox <= searchCells; ox++) {
        final key = _cellKey(scx + ox, scy + oy);
        if (!occupied.contains(key)) continue;
        final dx = (scx + ox + 0.5) - sx;
        final dy = (scy + oy + 0.5) - sy;
        final d2 = dx * dx + dy * dy;
        if (d2 < best) {
          best = d2;
          seedKey = key;
        }
      }
    }
    if (seedKey == null) return null;

    final visited = <int>{seedKey};
    final queue = <int>[seedKey];
    var head = 0;
    while (head < queue.length) {
      final key = queue[head++];
      final cx = _cellX(key);
      final cy = _cellY(key);
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final other = _cellKey(cx + dx, cy + dy);
          if (visited.contains(other) || !occupied.contains(other)) continue;
          visited.add(other);
          queue.add(other);
        }
      }
      if (visited.length > maxCells) return null;
    }

    final mask = Uint8List(pointCount);
    var count = 0;
    var sumX = 0.0, sumY = 0.0, sumZ = 0.0;
    var sumXX = 0.0, sumXY = 0.0, sumXZ = 0.0;
    var sumYY = 0.0, sumYZ = 0.0, sumZZ = 0.0;
    for (var i = 0; i < pointCount; i++) {
      if (eligibilityMask != null &&
          (i >= eligibilityMask.length || eligibilityMask[i] == 0)) {
        continue;
      }
      final p = positionAt(i);
      if (!_finite(p)) continue;
      final dx = p.x - px, dy = p.y - py, dz = p.z - pz;
      final residual = dx * nx + dy * ny + dz * nz;
      if (!residual.isFinite || residual.abs() > halfBandMeters + 1e-12) {
        continue;
      }
      final cx = ((dx * ux + dy * uy + dz * uz) * invCell).floor();
      final cy = ((dx * vx + dy * vy + dz * vz) * invCell).floor();
      if (!visited.contains(_cellKey(cx, cy))) continue;
      mask[i] = 1;
      count++;
      sumX += p.x;
      sumY += p.y;
      sumZ += p.z;
      sumXX += p.x * p.x;
      sumXY += p.x * p.y;
      sumXZ += p.x * p.z;
      sumYY += p.y * p.y;
      sumYZ += p.y * p.z;
      sumZZ += p.z * p.z;
    }
    if (count == 0) return null;
    return _Growth(
      mask: mask,
      count: count,
      memberCount: count,
      cellCount: visited.length,
      sumX: sumX,
      sumY: sumY,
      sumZ: sumZ,
      sumXX: sumXX,
      sumXY: sumXY,
      sumXZ: sumXZ,
      sumYY: sumYY,
      sumYZ: sumYZ,
      sumZZ: sumZZ,
    );
  }

  /// Refits centroid + smallest-eigenvalue normal from the region sums.
  /// Returns null when the region is degenerate (too few points / zero spread).
  static (vm.Vector3, vm.Vector3)? _refit(_Growth g) {
    if (g.count < 3) return null;
    final n = g.count;
    final cx = g.sumX / n, cy = g.sumY / n, cz = g.sumZ / n;
    final xx = g.sumXX / n - cx * cx;
    final xy = g.sumXY / n - cx * cy;
    final xz = g.sumXZ / n - cx * cz;
    final yy = g.sumYY / n - cy * cy;
    final yz = g.sumYZ / n - cy * cz;
    final zz = g.sumZZ / n - cz * cz;
    final normal = _smallestEigenvector(xx, xy, xz, yy, yz, zz);
    if (normal == null || !_finite(normal) || normal.length2 < 1e-18) {
      return null;
    }
    normal.normalize();
    if (!normal.x.isFinite) return null;
    return (vm.Vector3(cx, cy, cz), normal);
  }

  static (vm.Vector3, vm.Vector3) _basis(vm.Vector3 normal) {
    final ref = normal.x.abs() < 0.8
        ? vm.Vector3(1, 0, 0)
        : vm.Vector3(0, 1, 0);
    final u = ref.cross(normal)..normalize();
    final v = normal.cross(u)..normalize();
    return (u, v);
  }

  // Signed 2-D cell keys packed into a non-negative int. Coordinates beyond
  // ±1,000,000 cells are clamped; at 0.02 m cells that is ±20 km.
  static const int _cellBias = 1000000;
  static int _cellKey(int cx, int cy) {
    final x = cx.clamp(-_cellBias + 1, _cellBias - 1) + _cellBias;
    final y = cy.clamp(-_cellBias + 1, _cellBias - 1) + _cellBias;
    return (x << 32) | y;
  }

  static int _cellX(int key) => (key >> 32) - _cellBias;
  static int _cellY(int key) => (key & 0xFFFFFFFF) - _cellBias;
}

class _Growth {
  const _Growth({
    required this.mask,
    required this.count,
    required this.memberCount,
    required this.cellCount,
    required this.sumX,
    required this.sumY,
    required this.sumZ,
    required this.sumXX,
    required this.sumXY,
    required this.sumXZ,
    required this.sumYY,
    required this.sumYZ,
    required this.sumZZ,
  });

  final Uint8List mask;
  final int count;
  final int memberCount;
  final int cellCount;
  final double sumX, sumY, sumZ;
  final double sumXX, sumXY, sumXZ, sumYY, sumYZ, sumZZ;
}

bool _finite(vm.Vector3 v) => v.x.isFinite && v.y.isFinite && v.z.isFinite;

vm.Vector3? _smallestEigenvector(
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
    <double>[1, 0, 0],
    <double>[0, 1, 0],
    <double>[0, 0, 1],
  ];
  for (var iter = 0; iter < 24; iter++) {
    var p = 0, q = 1;
    var maxOff = a[0][1].abs();
    if (a[0][2].abs() > maxOff) {
      maxOff = a[0][2].abs();
      p = 0;
      q = 2;
    }
    if (a[1][2].abs() > maxOff) {
      maxOff = a[1][2].abs();
      p = 1;
      q = 2;
    }
    if (maxOff < 1e-18) break;
    final app = a[p][p], aqq = a[q][q], apq = a[p][q];
    final phi = 0.5 * math.atan2(2 * apq, aqq - app);
    final cs = math.cos(phi), sn = math.sin(phi);
    for (var k = 0; k < 3; k++) {
      if (k == p || k == q) continue;
      final akp = a[k][p], akq = a[k][q];
      final np = cs * akp - sn * akq;
      final nq = sn * akp + cs * akq;
      a[k][p] = np;
      a[p][k] = np;
      a[k][q] = nq;
      a[q][k] = nq;
    }
    final newPP = cs * cs * app - 2 * sn * cs * apq + sn * sn * aqq;
    final newQQ = sn * sn * app + 2 * sn * cs * apq + cs * cs * aqq;
    a[p][p] = newPP;
    a[q][q] = newQQ;
    a[p][q] = 0;
    a[q][p] = 0;
    for (var k = 0; k < 3; k++) {
      final vkp = v[k][p], vkq = v[k][q];
      v[k][p] = cs * vkp - sn * vkq;
      v[k][q] = sn * vkp + cs * vkq;
    }
  }
  var idx = 0;
  if (a[1][1] < a[idx][idx]) idx = 1;
  if (a[2][2] < a[idx][idx]) idx = 2;
  final n = vm.Vector3(v[0][idx], v[1][idx], v[2][idx]);
  if (!_finite(n) || n.length2 < 1e-24) return null;
  return n;
}

/// Locked, seed-connected planar region (v0.53). [memberDisplayIndices] is a
/// sorted list of display indices at [inputPointCount] (0 = a locally built
/// fixture region where only membership matters, not a live display set).
class SurfacePlanarRegion {
  const SurfacePlanarRegion({
    required this.memberDisplayIndices,
    required this.memberCount,
    required this.cellCount,
    required this.cellSizeMeters,
    required this.areaMeters2,
    required this.centroidSource,
    required this.normalSource,
    required this.rmsMeters,
    required this.iterations,
    required this.inputPointCount,
  });

  final Uint32List memberDisplayIndices;
  final int memberCount;
  final int cellCount;
  final double cellSizeMeters;
  final double areaMeters2;
  final vm.Vector3 centroidSource;
  final vm.Vector3 normalSource;
  final double rmsMeters;
  final int iterations;
  final int inputPointCount;

  /// Binary-search membership on the sorted display-index list.
  bool containsDisplayIndex(int displayIndex) {
    var lo = 0, hi = memberDisplayIndices.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final v = memberDisplayIndices[mid];
      if (v == displayIndex) return true;
      if (v < displayIndex) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return false;
  }
}
