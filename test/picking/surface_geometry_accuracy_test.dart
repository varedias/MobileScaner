// ignore_for_file: avoid_print
// v0.43 phase-5 accuracy study: synthetic planes (density × noise × view) and
// real PCD samples (local geometry snap vs a larger-neighbourhood reference
// plane). This is a measurement report, NOT a fixed-mm accuracy promise.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

(vm.Vector3, vm.Vector3) _basis(vm.Vector3 n) {
  final ref = n.x.abs() < 0.8 ? vm.Vector3(1, 0, 0) : vm.Vector3(0, 1, 0);
  final u = ref.cross(n)..normalize();
  final v = n.cross(u)..normalize();
  return (u, v);
}

CameraRay _rayAt(
  vm.Vector3 target,
  vm.Vector3 normal, {
  double sinInc = 1.0,
  double distance = 1.2,
}) {
  final n = normal.normalized();
  if (sinInc >= 0.999999) {
    return CameraRay(originSource: target + n * distance, directionSource: -n);
  }
  final (u, _) = _basis(n);
  final dir = (u * math.sqrt(1 - sinInc * sinInc) - n * sinInc).normalized();
  return CameraRay(originSource: target - dir * distance, directionSource: dir);
}

List<ViewerPickCandidate> _plane({
  required vm.Vector3 center,
  required vm.Vector3 normal,
  required double spacing,
  required int n,
  double noiseSigma = 0,
  int seed = 7,
}) {
  final nn = normal.normalized();
  final (u, v) = _basis(nn);
  final rnd = math.Random(seed);
  double gauss() {
    final u1 = math.max(1e-12, rnd.nextDouble());
    final u2 = rnd.nextDouble();
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }

  final out = <ViewerPickCandidate>[];
  var idx = 0;
  for (var iy = 0; iy < n; iy++) {
    for (var ix = 0; ix < n; ix++) {
      final x = (ix - (n - 1) / 2) * spacing;
      final y = (iy - (n - 1) / 2) * spacing;
      final p =
          center +
          u * x +
          v * y +
          nn * (noiseSigma == 0 ? 0 : gauss() * noiseSigma);
      out.add(
        rawCandidate(
          displayIndex: idx++,
          source: p,
          screenDistance: x.abs() + y.abs(),
          depth: 0.5,
        ),
      );
    }
  }
  return out;
}

SurfaceCandidate _group(List<ViewerPickCandidate> pts, String id) =>
    SurfaceCandidate(
      id: id,
      rawCandidates: pts,
      representativeDepthMeters: 1.0,
      geometricQuality: SurfaceQuality(
        score: 0.9,
        rmsSpreadMeters: 0.05,
        maxSpreadMeters: 0.15,
        depthThicknessMeters: 0.02,
      ),
      confidence: 0.9,
    );

double _pct(List<double> values, double frac) {
  if (values.isEmpty) return double.nan;
  final s = List<double>.of(values)..sort();
  final i = ((s.length - 1) * frac).round().clamp(0, s.length - 1);
  return s[i];
}

String _fmt(List<double> mm) {
  if (mm.isEmpty) return 'n/a';
  final med = _pct(mm, 0.5), p95 = _pct(mm, 0.95), max = mm.reduce(math.max);
  return 'med=${med.toStringAsFixed(3)} p95=${p95.toStringAsFixed(3)} max=${max.toStringAsFixed(3)}';
}

void main() {
  test(
    'ACCURACY synthetic: plane density × noise × view (error to known ground-truth plane point)',
    () {
      const snapper = SurfaceGeometrySnapper();
      final center = vm.Vector3(0, 0, 3);
      final normal = vm.Vector3(0, 0, 1);
      final jitter = math.Random(1234);
      print(
        'ACC synthetic (error = |snap - ray∩true plane|, mm; geometry successes only)',
      );
      print('density noise view_sin | n geom reject | error_mm');
      for (final spacing in <double>[0.02, 0.05, 0.10, 0.20]) {
        final n = spacing <= 0.02
            ? 25
            : spacing <= 0.05
            ? 11
            : spacing <= 0.10
            ? 7
            : 5;
        for (final sigma in <double>[0.0, 0.005, 0.01, 0.02]) {
          final pts = _plane(
            center: center,
            normal: normal,
            spacing: spacing,
            n: n,
            noiseSigma: sigma,
            seed: 100 + (spacing * 1000).round() + (sigma * 10000).round(),
          );
          final constraint = SurfaceLockConstraint.tryFromSurface(
            _group(pts, 'synth-d$spacing-s$sigma'),
          );
          expect(constraint, isNotNull);
          for (final sinInc in <double>[1.0, 0.5, 0.25]) {
            final errors = <double>[];
            var reject = 0;
            var geom = 0;
            const samples = 12;
            for (var k = 0; k < samples; k++) {
              // Jitter target within ±3 cm; still inside local support for all
              // densities (sparse .20 m grid has local hull ≥ ±.2 m).
              final target =
                  center +
                  vm.Vector3(
                    (jitter.nextDouble() - 0.5) * 0.06,
                    (jitter.nextDouble() - 0.5) * 0.06,
                    0,
                  );
              final att = snapper.snap(
                constraint: constraint!,
                ray: _rayAt(target, normal, sinInc: sinInc),
              );
              if (att.success) {
                geom++;
                errors.add((att.snap!.position - target).length * 1000.0);
              } else {
                reject++;
              }
            }
            print(
              'ACC synth d=${spacing.toStringAsFixed(2)}m noise=${sigma.toStringAsFixed(3)}m '
              'view_sin=${sinInc.toStringAsFixed(2)} | n=$samples geom=$geom reject=$reject | '
              '${_fmt(errors)}',
            );
            expect(reject, lessThanOrEqualTo(2));
            if (geom > 0 && sigma == 0) {
              expect(
                _pct(errors, 0.5),
                lessThan(1.0),
                reason: 'clean synthetic plane geometry should be sub-mm',
              );
            }
          }
        }
      }
    },
  );

  test(
    'ACCURACY actual PCD samples: local plane snap vs larger-neighbourhood reference plane, 3 view angles',
    () {
      const snapper = SurfaceGeometrySnapper();
      final samples = <String>[
        'docs/evidence/0.26/L_20261225_115456_H.pcd',
        'docs/evidence/0.21/L_20261224_115817_H.pcd',
      ];
      var totalActual = 0;
      print(
        'ACC actual PCD (error = |snap - target|, target = ray∩reference plane; mm)',
      );
      print(
        'file | anchors view_sin | n geom reject | geom_error_mm | raw_nearest_error_mm | median_local_support/ref_rms_mm',
      );
      for (final rel in samples) {
        final file = File(rel);
        expect(file.existsSync(), isTrue, reason: 'sample PCD present: $rel');
        final pts = _loadPcdBinaryXyz(file);
        expect(pts.length, greaterThan(1000));
        final idx = _SpatialIndex(pts, cell: 0.25);
        var acceptedAnchors = 0;
        var attempts = 0;
        final stride = math.max(1, pts.length ~/ 900);
        for (
          var i = 13;
          i < pts.length && acceptedAnchors < 14 && attempts < 600;
          i += stride
        ) {
          attempts++;
          final anchor = pts[i];
          final refPts = idx.near(anchor, 0.60);
          if (refPts.length < 60) continue;
          final refC = SurfaceLockConstraint.tryFromSurface(
            _group(<ViewerPickCandidate>[
              for (final p in refPts)
                rawCandidate(
                  displayIndex: 0,
                  source: p,
                  screenDistance: 0,
                  depth: 0.5,
                ),
            ], 'ref'),
          );
          if (refC == null || refC.planeRmsMeters > 0.012) continue;
          if (refC.patchRadiusMeters < 0.35) continue;
          final localPts = idx.near(anchor, 0.30);
          if (localPts.length < 24) continue;
          final localC = SurfaceLockConstraint.tryFromSurface(
            _group(<ViewerPickCandidate>[
              for (final p in localPts)
                rawCandidate(
                  displayIndex: 0,
                  source: p,
                  screenDistance: 0,
                  depth: 0.5,
                ),
            ], 'local'),
          );
          if (localC == null ||
              localC.planeRmsMeters > 0.04 ||
              localC.patchRadiusMeters < 0.12) {
            continue;
          }
          acceptedAnchors++;
          final refNormal = refC.plane.normal;
          final target = refC.plane.project(anchor);
          final refRmsMm = refC.planeRmsMeters * 1000;
          for (final sinInc in <double>[1.0, 0.5, 0.25]) {
            final ray = _rayAt(target, refNormal, sinInc: sinInc);
            final att = snapper.snap(constraint: localC, ray: ray);
            final rawErr = _nearestRawToRayError(localC, ray, target);
            final key =
                '${rel.split('/')[2]} view_sin=${sinInc.toStringAsFixed(2)}';
            _actual[key] ??= _ActualBucket();
            final b = _actual[key]!;
            b.n++;
            b.localSupport.add(localC.surface.memberCount);
            b.refRmsMm.add(refRmsMm);
            b.rawErrMm.add(rawErr);
            if (att.success) {
              b.geom++;
              b.geomErrMm.add((att.snap!.position - target).length * 1000.0);
            } else {
              b.reject++;
              b.rejectReasons[att.failure!.name] =
                  (b.rejectReasons[att.failure!.name] ?? 0) + 1;
            }
          }
        }
        print(
          'ACC actual $rel points=${pts.length} accepted_anchors=$acceptedAnchors attempts=$attempts',
        );
        totalActual += acceptedAnchors;
      }
      for (final e in _actual.entries) {
        final b = e.value;
        print(
          'ACC actual ${e.key} | n=${b.n} geom=${b.geom} reject=${b.reject} | '
          'geom_error_mm ${_fmt(b.geomErrMm)} | raw_error_mm ${_fmt(b.rawErrMm)} | '
          'median_local_support=${_pct(b.localSupport.map((v) => v.toDouble()).toList(), 0.5).round()} '
          'median_ref_rms_mm=${_pct(b.refRmsMm, 0.5).toStringAsFixed(2)} '
          'reject=${b.rejectReasons}',
        );
        if (b.geom > 0) {
          expect(_pct(b.geomErrMm, 0.5), greaterThanOrEqualTo(0));
          expect(b.geomErrMm.every((v) => v.isFinite), isTrue);
        }
      }
      expect(
        totalActual,
        greaterThan(0),
        reason: 'at least some planar anchors found in real samples',
      );
    },
  );
}

final Map<String, _ActualBucket> _actual = <String, _ActualBucket>{};

class _ActualBucket {
  int n = 0;
  int geom = 0;
  int reject = 0;
  final List<double> geomErrMm = <double>[];
  final List<double> rawErrMm = <double>[];
  final List<int> localSupport = <int>[];
  final List<double> refRmsMm = <double>[];
  final Map<String, int> rejectReasons = <String, int>{};
}

double _nearestRawToRayError(
  SurfaceLockConstraint constraint,
  CameraRay ray,
  vm.Vector3 target,
) {
  final o = ray.originSource;
  final d = ray.directionSource;
  ViewerPickCandidate? best;
  var bestDist = double.infinity;
  for (final raw in constraint.surface.rawCandidates) {
    final p = raw.sourcePosition;
    final t = (p - o).dot(d);
    if (t <= 1e-6) continue;
    final q = o + d * t;
    final dist = (p - q).length;
    if (dist < bestDist) {
      bestDist = dist;
      best = raw;
    }
  }
  if (best == null) return double.nan;
  return (best.sourcePosition - target).length * 1000.0;
}

/// Minimal reader for the repository's sample binary PCDs (FIELDS x y z ...,
/// float32). Avoids pulling the Flutter PCD parser into the geometry bench.
List<vm.Vector3> _loadPcdBinaryXyz(File file) {
  final bytes = file.readAsBytesSync();
  final headEnd = _indexOfAscii(bytes, 'DATA binary\n');
  final header = String.fromCharCodes(bytes.sublist(0, headEnd + 12));
  if (headEnd < 0) {
    throw StateError('unsupported PCD (not binary): ${file.path}');
  }
  final fieldsLine = RegExp(
    r'FIELDS\s+([^\r\n]+)',
  ).firstMatch(header)!.group(1)!;
  final sizesLine = RegExp(r'SIZE\s+([^\r\n]+)').firstMatch(header)!.group(1)!;
  final countsLine = RegExp(r'COUNT\s+([^\r\n]+)').firstMatch(header);
  final pointsLine = RegExp(r'POINTS\s+(\d+)').firstMatch(header)!;
  final fields = fieldsLine.trim().split(RegExp(r'\s+'));
  final sizes = sizesLine.trim().split(RegExp(r'\s+')).map(int.parse).toList();
  final counts = countsLine == null
      ? List<int>.filled(fields.length, 1)
      : countsLine
            .group(1)!
            .trim()
            .split(RegExp(r'\s+'))
            .map(int.parse)
            .toList();
  final xi = fields.indexOf('x'),
      yi = fields.indexOf('y'),
      zi = fields.indexOf('z');
  if (xi < 0 || yi < 0 || zi < 0 || sizes.any((s) => s != 4)) {
    throw StateError('unsupported sample PCD layout');
  }
  var stride = 0, xo = 0, yo = 0, zo = 0;
  for (var i = 0; i < fields.length; i++) {
    final sz = sizes[i] * counts[i];
    if (i == xi) xo = stride;
    if (i == yi) yo = stride;
    if (i == zi) zo = stride;
    stride += sz;
  }
  final dataOff = headEnd + 'DATA binary\n'.length;
  final count = int.parse(pointsLine.group(1)!);
  final bd = ByteData.sublistView(bytes);
  final out = <vm.Vector3>[];
  for (var i = 0; i < count; i++) {
    final base = dataOff + i * stride;
    if (base + stride > bytes.length) break;
    final x = bd.getFloat32(base + xo, Endian.little);
    final y = bd.getFloat32(base + yo, Endian.little);
    final z = bd.getFloat32(base + zo, Endian.little);
    if (x.isFinite && y.isFinite && z.isFinite) out.add(vm.Vector3(x, y, z));
  }
  return out;
}

int _indexOfAscii(List<int> bytes, String needle) {
  final n = needle.codeUnits;
  for (var i = 0; i <= bytes.length - n.length && i < 2000; i++) {
    var ok = true;
    for (var j = 0; j < n.length; j++) {
      if (bytes[i + j] != n[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

class _SpatialIndex {
  _SpatialIndex(this.points, {this.cell = 0.25}) {
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final key = _key(
        (p.x / cell).floor(),
        (p.y / cell).floor(),
        (p.z / cell).floor(),
      );
      (_buckets[key] ??= <int>[]).add(i);
    }
  }

  final List<vm.Vector3> points;
  final double cell;
  final Map<int, List<int>> _buckets = <int, List<int>>{};

  static int _key(int ix, int iy, int iz) =>
      (ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791);

  List<vm.Vector3> near(vm.Vector3 center, double radius) {
    final minX = ((center.x - radius) / cell).floor();
    final maxX = ((center.x + radius) / cell).floor();
    final minY = ((center.y - radius) / cell).floor();
    final maxY = ((center.y + radius) / cell).floor();
    final minZ = ((center.z - radius) / cell).floor();
    final maxZ = ((center.z + radius) / cell).floor();
    final r2 = radius * radius;
    final out = <vm.Vector3>[];
    for (var ix = minX; ix <= maxX; ix++) {
      for (var iy = minY; iy <= maxY; iy++) {
        for (var iz = minZ; iz <= maxZ; iz++) {
          final bucket = _buckets[_key(ix, iy, iz)];
          if (bucket == null) continue;
          for (final i in bucket) {
            final p = points[i];
            if ((p - center).length2 <= r2) out.add(p);
          }
        }
      }
    }
    return out;
  }
}
