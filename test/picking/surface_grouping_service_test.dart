import 'dart:math' as math;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

final CameraDepthAxis _zAxis = CameraDepthAxis(
  originSource: vm.Vector3.zero(),
  forwardSource: vm.Vector3(0, 0, 1),
);

const SurfaceGroupingService _service = SurfaceGroupingService();

class _Factory {
  int _next = 0;

  ViewerPickCandidate make(
    double x,
    double y,
    double z, {
    double? screenDistance,
    double depth = 0.5,
  }) {
    final i = _next++;
    return rawCandidate(
      displayIndex: i,
      source: vm.Vector3(x, y, z),
      screenDistance: screenDistance ?? math.sqrt(x * x + y * y),
      depth: depth,
      screen: const Offset(400, 180),
    );
  }
}

double _gauss(math.Random rng) {
  final u1 = 1.0 - rng.nextDouble();
  final u2 = rng.nextDouble();
  return math.sqrt(-2.0 * math.log(u1)) * math.cos(2 * math.pi * u2);
}

/// Grid of points on z = z0 + slopeX*x + slopeY*y + gauss(noiseSigma).
List<ViewerPickCandidate> _grid(
  _Factory f, {
  required double z0,
  double baseX = 0,
  double baseY = 0,
  int nx = 5,
  int ny = 5,
  double spacing = 0.06,
  double slopeX = 0,
  double slopeY = 0,
  double noiseSigma = 0,
  int seed = 1,
}) {
  final rng = math.Random(seed);
  final out = <ViewerPickCandidate>[];
  for (var iy = 0; iy < ny; iy++) {
    for (var ix = 0; ix < nx; ix++) {
      final x = baseX + (ix - (nx - 1) / 2) * spacing;
      final y = baseY + (iy - (ny - 1) / 2) * spacing;
      final noise = noiseSigma == 0 ? 0.0 : noiseSigma * _gauss(rng);
      out.add(f.make(x, y, z0 + slopeX * x + slopeY * y + noise));
    }
  }
  return out;
}

class _ListFactory {
  final _Factory _inner = _Factory();
  final List<ViewerPickCandidate> all = <ViewerPickCandidate>[];

  List<ViewerPickCandidate> grid({
    required double z0,
    double baseX = 0,
    double baseY = 0,
    int nx = 5,
    int ny = 5,
    double spacing = 0.06,
  }) {
    final rng = math.Random(99);
    final out = <ViewerPickCandidate>[];
    for (var iy = 0; iy < ny; iy++) {
      for (var ix = 0; ix < nx; ix++) {
        final x = baseX + (ix - (nx - 1) / 2) * spacing;
        final y = baseY + (iy - (ny - 1) / 2) * spacing;
        // Vary screen distance a little so the cap is deterministic.
        final c = _inner.make(x, y, z0, screenDistance: rng.nextDouble() * 10);
        out.add(c);
        all.add(c);
      }
    }
    return out;
  }
}

void main() {
  group('CameraDepthAxis', () {
    test('depth is forward · (p - origin) in source metres', () {
      final axis = CameraDepthAxis(
        originSource: vm.Vector3(0, 0, 1),
        forwardSource: vm.Vector3(0, 0, 2),
      );
      expect(axis.forwardSource.length, closeTo(1, 1e-12));
      expect(axis.depthOf(vm.Vector3(0, 0, 4)), closeTo(3, 1e-12));
      expect(axis.depthOf(vm.Vector3(5, -3, 1)), closeTo(0, 1e-12));
      expect(axis.depthOf(vm.Vector3(0, 0, 0)), closeTo(-1, 1e-12));
      // Input/output vectors are defensive copies.
      final origin = vm.Vector3(0, 0, 1);
      final fwd = vm.Vector3(0, 0, 1);
      final axis2 = CameraDepthAxis(originSource: origin, forwardSource: fwd);
      origin.setValues(9, 9, 9);
      fwd.setValues(9, 9, 9);
      expect(axis2.originSource.z, closeTo(1, 1e-12));
      expect(axis2.forwardSource.z, closeTo(1, 1e-12));
      axis2.forwardSource.setValues(0, 0, 0);
      expect(axis2.forwardSource.z, closeTo(1, 1e-12));
      expect(axis2.depthOf(vm.Vector3(0, 0, 4)), closeTo(3, 1e-12));
    });

    test('rejects non-finite origins / zero or non-finite forward', () {
      expect(
        () => CameraDepthAxis(
          originSource: vm.Vector3(double.nan, 0, 0),
          forwardSource: vm.Vector3(0, 0, 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => CameraDepthAxis(
          originSource: vm.Vector3.zero(),
          forwardSource: vm.Vector3.zero(),
        ),
        throwsArgumentError,
      );
      expect(
        () => CameraDepthAxis(
          originSource: vm.Vector3.zero(),
          forwardSource: vm.Vector3(0, double.infinity, 0),
        ),
        throwsArgumentError,
      );
    });
  });

  group('SurfaceGroupingService — depth layering + local clustering', () {
    test('single dense plane → one layer / one group, support > 12 preserved', () {
      final f = _Factory();
      final pts = _grid(f, z0: 2.0, nx: 6, ny: 6, spacing: 0.06);
      expect(pts.length, 36);
      final r = _service.analyze(pts, camera: _zAxis);
      expect(r.layers, hasLength(1));
      expect(r.groups, hasLength(1));
      expect(r.groups.single.id, 'surface-l1-g1');
      expect(r.groups.single.label, '层 1 · 组 1');
      expect(r.groups.single.memberCount, 36);
      expect(r.groups.single.displayIndices, hasLength(36));
      expect(r.groups.single.representativeDepthMeters, closeTo(2.0, 1e-9));
      expect(r.groups.single.centroid.x, closeTo(0, 1e-9));
      expect(r.groups.single.centroid.y, closeTo(0, 1e-9));
      expect(r.groups.single.centroid.z, closeTo(2.0, 1e-9));
      expect(r.groups.single.kind, SurfaceKind.unknown);
      expect(r.groups.single.model, isNull);
      expect(r.groups.single.planeModel, isNull);
      expect(r.groups.single.geometricQuality, isNotNull);
      expect(r.groups.single.geometricQuality!.planeResidualMeters, isNull);
      expect(
        r.groups.single.confidence,
        closeTo(r.groups.single.geometricQuality!.score, 1e-12),
      );
      expect(r.groups.single.geometricQuality!.score, inInclusiveRange(0, 1));
      expect(r.layers.single.groupIds, <String>['surface-l1-g1']);
      expect(r.layers.single.candidateCount, 36);
      expect(r.layers.single.minDepthMeters, closeTo(2.0, 1e-9));
      expect(r.layers.single.maxDepthMeters, closeTo(2.0, 1e-9));
      expect(r.layers.single.medianDepthMeters, closeTo(2.0, 1e-9));

      expect(r.stats.inputCandidateCount, 36);
      expect(r.stats.validCandidateCount, 36);
      expect(r.stats.invalidCandidateCount, 0);
      expect(r.stats.analyzedCandidateCount, 36);
      expect(r.stats.cappedCandidateCount, 0);
      expect(r.stats.layerCount, 1);
      expect(r.stats.groupCount, 1);
      expect(r.stats.spacingEstimateMeters, closeTo(0.06, 0.012));
      expect(r.stats.noiseEstimateMeters, lessThan(1e-6));
      expect(r.stats.depthGapThresholdMeters, closeTo(0.12, 0.025));
      expect(r.stats.medianDepthMeters, closeTo(2.0, 1e-9));
      expect(r.stats.neighborDistanceChecks, greaterThan(0));
      // Raw identity + source coordinates are preserved (sorted by displayIndex).
      expect(r.groups.single.rawCandidates, hasLength(36));
      expect(r.groups.single.displayIndices, List<int>.generate(36, (i) => i));
      for (var i = 0; i < 36; i++) {
        expect(identical(r.groups.single.rawCandidates[i], pts[i]), isTrue);
        expect(
          (r.groups.single.rawCandidates[i].sourcePosition -
                  pts[i].sourcePosition)
              .length,
          closeTo(0, 1e-12),
        );
      }
      expect(r.groupById('surface-l1-g1'), same(r.groups.single));
      expect(r.groupById('missing'), isNull);
      debugPrint(
        '[phase2][single-plane] layers=${r.layers.length} groups=${r.groups.length} '
        'support=${r.groups.single.memberCount} score=${r.groups.single.geometricQuality!.score.toStringAsFixed(3)} '
        'spacing=${r.stats.spacingEstimateMeters.toStringAsFixed(4)} '
        'noise=${r.stats.noiseEstimateMeters.toStringAsFixed(4)} '
        'gapT=${r.stats.depthGapThresholdMeters.toStringAsFixed(4)} '
        'us=${r.stats.elapsedMicroseconds}',
      );
    });

    test('two parallel planes (front/back) → two layers / two groups', () {
      final f = _Factory();
      final pts = <ViewerPickCandidate>[
        ..._grid(f, z0: 2.0, nx: 5, ny: 5, spacing: 0.06),
        ..._grid(f, z0: 2.4, nx: 5, ny: 5, spacing: 0.06),
      ];
      final r = _service.analyze(pts, camera: _zAxis);
      expect(r.layers, hasLength(2));
      expect(r.groups, hasLength(2));
      expect(r.groups.map((g) => g.id).toList(), <String>[
        'surface-l1-g1',
        'surface-l2-g1',
      ]);
      expect(r.layers[0].medianDepthMeters, closeTo(2.0, 1e-9));
      expect(r.layers[1].medianDepthMeters, closeTo(2.4, 1e-9));
      expect(r.layers[0].candidateCount, 25);
      expect(r.layers[1].candidateCount, 25);
      expect(r.layers[0].groupIds, <String>['surface-l1-g1']);
      expect(r.layers[1].groupIds, <String>['surface-l2-g1']);
      expect(r.groups[0].memberCount, 25);
      expect(r.groups[1].memberCount, 25);
      expect(r.groups[0].representativeDepthMeters, closeTo(2.0, 1e-9));
      expect(r.groups[1].representativeDepthMeters, closeTo(2.4, 1e-9));
      expect(r.groups[0].centroid.z, closeTo(2.0, 1e-9));
      expect(r.groups[1].centroid.z, closeTo(2.4, 1e-9));
      // Front group uses indices 0..24, back group 25..49.
      expect(r.groups[0].displayIndices, List<int>.generate(25, (i) => i));
      expect(r.groups[1].displayIndices, List<int>.generate(25, (i) => 25 + i));
      debugPrint(
        '[phase2][two-planes] layers=${r.layers.length} groups=${r.groups.length} '
        'depths=${r.groups.map((g) => g.representativeDepthMeters!.toStringAsFixed(2)).join('/')} '
        'support=${r.groups.map((g) => g.memberCount).join('/')} '
        'gapT=${r.stats.depthGapThresholdMeters.toStringAsFixed(4)} '
        'us=${r.stats.elapsedMicroseconds}',
      );
    });

    test('noisy front/back parallel planes still split into two layers', () {
      final f = _Factory();
      final pts = <ViewerPickCandidate>[
        ..._grid(
          f,
          z0: 2.0,
          nx: 5,
          ny: 5,
          spacing: 0.06,
          noiseSigma: 0.02,
          seed: 3,
        ),
        ..._grid(
          f,
          z0: 2.4,
          nx: 5,
          ny: 5,
          spacing: 0.06,
          noiseSigma: 0.02,
          seed: 4,
        ),
      ];
      final r = _service.analyze(pts, camera: _zAxis);
      expect(r.layers, hasLength(2));
      expect(r.groups, hasLength(2));
      expect(r.groups[0].representativeDepthMeters, closeTo(2.0, 0.04));
      expect(r.groups[1].representativeDepthMeters, closeTo(2.4, 0.04));
      expect(r.groups[0].memberCount, 25);
      expect(r.groups[1].memberCount, 25);
      expect(r.stats.noiseEstimateMeters, greaterThan(0.005));
      expect(r.stats.layerCount, 2);
      debugPrint(
        '[phase2][noisy-two-planes] layers=${r.layers.length} groups=${r.groups.length} '
        'depths=${r.groups.map((g) => g.representativeDepthMeters!.toStringAsFixed(2)).join('/')} '
        'noise=${r.stats.noiseEstimateMeters.toStringAsFixed(4)} '
        'gapT=${r.stats.depthGapThresholdMeters.toStringAsFixed(4)} '
        'us=${r.stats.elapsedMicroseconds}',
      );
    });

    test('three planes at different depths → three layers / three groups', () {
      final f = _Factory();
      final pts = <ViewerPickCandidate>[
        ..._grid(f, z0: 2.0, nx: 4, ny: 4, spacing: 0.08),
        ..._grid(f, z0: 2.35, nx: 4, ny: 4, spacing: 0.08),
        ..._grid(f, z0: 2.8, nx: 4, ny: 4, spacing: 0.08),
      ];
      final r = _service.analyze(pts, camera: _zAxis);
      expect(r.layers, hasLength(3));
      expect(r.groups, hasLength(3));
      expect(r.groups.map((g) => g.id).toList(), <String>[
        'surface-l1-g1',
        'surface-l2-g1',
        'surface-l3-g1',
      ]);
      for (var i = 0; i < 3; i++) {
        expect(r.groups[i].memberCount, 16);
        expect(
          r.groups[i].representativeDepthMeters,
          closeTo(<double>[2.0, 2.35, 2.8][i], 1e-9),
        );
        expect(r.layers[i].candidateCount, 16);
        expect(
          r.layers[i].minDepthMeters,
          closeTo(<double>[2.0, 2.35, 2.8][i], 1e-9),
        );
        expect(
          r.layers[i].maxDepthMeters,
          closeTo(<double>[2.0, 2.35, 2.8][i], 1e-9),
        );
      }
      debugPrint(
        '[phase2][three-planes] layers=${r.layers.length} groups=${r.groups.length} '
        'depths=${r.layers.map((l) => l.medianDepthMeters.toStringAsFixed(2)).join('/')} '
        'gapT=${r.stats.depthGapThresholdMeters.toStringAsFixed(4)} '
        'us=${r.stats.elapsedMicroseconds}',
      );
    });

    test('continuous tilted plane → one layer / one group (no false split)', () {
      final f = _Factory();
      final pts = _grid(
        f,
        z0: 2.0,
        nx: 7,
        ny: 7,
        spacing: 0.06,
        slopeX: 0.8,
        slopeY: 0.25,
      );
      final r = _service.analyze(pts, camera: _zAxis);
      expect(r.layers, hasLength(1));
      expect(r.groups, hasLength(1));
      expect(r.groups.single.memberCount, 49);
      final layer = r.layers.single;
      // The surface spans a real depth range (≈0.29m) yet stays one layer.
      expect(layer.maxDepthMeters - layer.minDepthMeters, greaterThan(0.2));
      expect(layer.minDepthMeters, lessThan(1.9));
      expect(layer.maxDepthMeters, greaterThan(2.1));
      expect(r.groups.single.representativeDepthMeters, closeTo(2.0, 0.03));
      expect(r.stats.noiseEstimateMeters, lessThan(0.005));
      expect(
        r.groups.single.geometricQuality!.depthThicknessMeters,
        greaterThan(0.2),
      );
      debugPrint(
        '[phase2][tilted-plane] layers=${r.layers.length} groups=${r.groups.length} '
        'depthRange=${layer.minDepthMeters.toStringAsFixed(3)}..${layer.maxDepthMeters.toStringAsFixed(3)} '
        'gapT=${r.stats.depthGapThresholdMeters.toStringAsFixed(4)} '
        'noise=${r.stats.noiseEstimateMeters.toStringAsFixed(4)} '
        'us=${r.stats.elapsedMicroseconds}',
      );
    });

    test(
      'same depth, two spatially separated structures → one layer, two groups',
      () {
        final f = _Factory();
        final pts = <ViewerPickCandidate>[
          ..._grid(f, z0: 2.0, baseX: -0.5, nx: 4, ny: 4, spacing: 0.06),
          ..._grid(f, z0: 2.0, baseX: 0.5, nx: 4, ny: 4, spacing: 0.06),
        ];
        final r = _service.analyze(pts, camera: _zAxis);
        expect(r.layers, hasLength(1));
        expect(r.layers.single.candidateCount, 32);
        expect(r.groups, hasLength(2));
        expect(r.groups.map((g) => g.id).toList(), <String>[
          'surface-l1-g1',
          'surface-l1-g2',
        ]);
        expect(r.layers.single.groupIds, <String>[
          'surface-l1-g1',
          'surface-l1-g2',
        ]);
        expect(r.groups[0].memberCount, 16);
        expect(r.groups[1].memberCount, 16);
        expect(r.groups[0].centroid.x, closeTo(-0.5, 1e-9));
        expect(r.groups[1].centroid.x, closeTo(0.5, 1e-9));
        expect(r.groups[0].centroid.z, closeTo(2.0, 1e-9));
        expect(r.groups[1].centroid.z, closeTo(2.0, 1e-9));
        expect(r.groups[0].representativeDepthMeters, closeTo(2.0, 1e-9));
        expect(r.groups[1].representativeDepthMeters, closeTo(2.0, 1e-9));
        // Same depth: layers must not pretend these are different depth bands.
        expect(r.layers.single.minDepthMeters, closeTo(2.0, 1e-9));
        expect(r.layers.single.maxDepthMeters, closeTo(2.0, 1e-9));
        debugPrint(
          '[phase2][same-depth-two-structures] layers=${r.layers.length} groups=${r.groups.length} '
          'centroidsX=${r.groups.map((g) => g.centroid.x.toStringAsFixed(2)).join('/')} '
          'support=${r.groups.map((g) => g.memberCount).join('/')} '
          'clusterR=${r.stats.clusterRadiusMeters.toStringAsFixed(4)} '
          'us=${r.stats.elapsedMicroseconds}',
        );
      },
    );

    test(
      'sparse tilted cloud → one layer / one group without noise over-splitting',
      () {
        final f = _Factory();
        final pts = _grid(
          f,
          z0: 2.0,
          nx: 3,
          ny: 2,
          spacing: 0.35,
          slopeX: 0.5,
          slopeY: 0.2,
        );
        expect(pts.length, 6);
        final r = _service.analyze(pts, camera: _zAxis);
        expect(r.layers, hasLength(1));
        expect(r.groups, hasLength(1));
        expect(r.groups.single.memberCount, 6);
        expect(r.layers.single.candidateCount, 6);
        expect(
          r.layers.single.maxDepthMeters - r.layers.single.minDepthMeters,
          greaterThan(0.2),
        );
        expect(r.groups.single.geometricQuality!.score, greaterThan(0.4));
        expect(r.groups.single.representativeDepthMeters, closeTo(2.0, 0.1));
        debugPrint(
          '[phase2][sparse-tilted] layers=${r.layers.length} groups=${r.groups.length} '
          'support=${r.groups.single.memberCount} '
          'depthRange=${r.layers.single.minDepthMeters.toStringAsFixed(3)}..${r.layers.single.maxDepthMeters.toStringAsFixed(3)} '
          'spacing=${r.stats.spacingEstimateMeters.toStringAsFixed(3)} '
          'gapT=${r.stats.depthGapThresholdMeters.toStringAsFixed(3)} '
          'clusterR=${r.stats.clusterRadiusMeters.toStringAsFixed(3)} '
          'us=${r.stats.elapsedMicroseconds}',
        );
      },
    );

    test(
      'noisy plane stays one layer / one group; quality & noise reflect noise',
      () {
        final cleanF = _Factory();
        final clean = _grid(cleanF, z0: 2.0, nx: 6, ny: 6, spacing: 0.06);
        final noisyF = _Factory();
        final noisy = _grid(
          noisyF,
          z0: 2.0,
          nx: 6,
          ny: 6,
          spacing: 0.06,
          noiseSigma: 0.025,
          seed: 7,
        );
        final cleanR = _service.analyze(clean, camera: _zAxis);
        final noisyR = _service.analyze(noisy, camera: _zAxis);
        expect(noisyR.layers, hasLength(1));
        expect(noisyR.groups, hasLength(1));
        expect(noisyR.groups.single.memberCount, 36);
        expect(noisyR.layers.single.candidateCount, 36);
        expect(noisyR.stats.noiseEstimateMeters, greaterThan(0.005));
        expect(
          noisyR.stats.noiseEstimateMeters,
          greaterThan(cleanR.stats.noiseEstimateMeters * 5),
        );
        expect(noisyR.groups.single.centroid.z, closeTo(2.0, 0.02));
        expect(
          noisyR.groups.single.representativeDepthMeters,
          closeTo(2.0, 0.02),
        );
        expect(
          noisyR.groups.single.geometricQuality!.score,
          lessThan(cleanR.groups.single.geometricQuality!.score),
        );
        expect(noisyR.groups.single.geometricQuality!.score, greaterThan(0.4));
        expect(
          noisyR.groups.single.geometricQuality!.planeResidualMeters,
          isNull,
        );
        expect(
          noisyR.stats.depthGapThresholdMeters,
          greaterThan(cleanR.stats.depthGapThresholdMeters),
        );
        debugPrint(
          '[phase2][noisy-plane] layers=${noisyR.layers.length} groups=${noisyR.groups.length} '
          'noise=${noisyR.stats.noiseEstimateMeters.toStringAsFixed(4)} '
          'cleanNoise=${cleanR.stats.noiseEstimateMeters.toStringAsFixed(4)} '
          'quality=${noisyR.groups.single.geometricQuality!.score.toStringAsFixed(3)} '
          'cleanQuality=${cleanR.groups.single.geometricQuality!.score.toStringAsFixed(3)} '
          'us=${noisyR.stats.elapsedMicroseconds}',
        );
      },
    );

    test('no valid candidates → empty result, zero stats, no throw', () {
      final empty = _service.analyze(
        const <ViewerPickCandidate>[],
        camera: _zAxis,
      );
      expect(empty.groups, isEmpty);
      expect(empty.layers, isEmpty);
      expect(empty.isEmpty, isTrue);
      expect(empty.stats.inputCandidateCount, 0);
      expect(empty.stats.validCandidateCount, 0);
      expect(empty.stats.analyzedCandidateCount, 0);
      expect(empty.stats.layerCount, 0);
      expect(empty.stats.groupCount, 0);
      expect(empty.stats.neighborDistanceChecks, 0);
      expect(empty.stats.elapsedMicroseconds, greaterThanOrEqualTo(0));

      final bad = <ViewerPickCandidate>[
        rawCandidate(displayIndex: 0, source: vm.Vector3(double.nan, 0, 0)),
        rawCandidate(
          displayIndex: 1,
          source: vm.Vector3(0, double.infinity, 0),
        ),
        rawCandidate(
          displayIndex: 2,
          source: vm.Vector3(0, 0, double.negativeInfinity),
        ),
      ];
      final r = _service.analyze(bad, camera: _zAxis);
      expect(r.groups, isEmpty);
      expect(r.layers, isEmpty);
      expect(r.stats.inputCandidateCount, 3);
      expect(r.stats.validCandidateCount, 0);
      expect(r.stats.invalidCandidateCount, 3);
      expect(r.stats.analyzedCandidateCount, 0);
      expect(r.stats.layerCount, 0);
      expect(r.stats.groupCount, 0);
    });

    test(
      'deterministic IDs & grouping under shuffled input / repeated runs',
      () {
        final f = _Factory();
        final pts = <ViewerPickCandidate>[
          ..._grid(f, z0: 2.0, baseX: -0.5, nx: 3, ny: 3, spacing: 0.06),
          ..._grid(f, z0: 2.0, baseX: 0.5, nx: 3, ny: 3, spacing: 0.06),
          ..._grid(f, z0: 2.5, baseX: 0, nx: 3, ny: 3, spacing: 0.06),
        ];
        final a = _service.analyze(pts, camera: _zAxis);
        final b = _service.analyze(pts, camera: _zAxis);
        expect(
          a.groups.map((g) => g.id).toList(),
          b.groups.map((g) => g.id).toList(),
        );
        final shuffled = List<ViewerPickCandidate>.of(pts)
          ..shuffle(math.Random(3));
        final c = _service.analyze(shuffled, camera: _zAxis);
        expect(
          c.groups.map((g) => g.id).toList(),
          a.groups.map((g) => g.id).toList(),
        );
        expect(
          c.layers.map((l) => l.groupIds).toList(),
          a.layers.map((l) => l.groupIds).toList(),
        );
        for (var i = 0; i < a.groups.length; i++) {
          expect(c.groups[i].displayIndices, a.groups[i].displayIndices);
          expect(c.groups[i].memberCount, a.groups[i].memberCount);
          expect(
            c.groups[i].representativeDepthMeters,
            closeTo(a.groups[i].representativeDepthMeters!, 1e-12),
          );
          expect(
            c.groups[i].geometricQuality!.score,
            closeTo(a.groups[i].geometricQuality!.score, 1e-12),
          );
        }
      },
    );

    test(
      'candidate-count cap bounds analysis; every analysed candidate lands in exactly one group',
      () {
        final lf = _ListFactory();
        // 3 planes × 400 = 1200 candidates; default analysis cap = 1024.
        lf.grid(z0: 2.0, nx: 20, ny: 20, spacing: 0.05);
        lf.grid(z0: 2.5, nx: 20, ny: 20, spacing: 0.05);
        lf.grid(z0: 3.0, nx: 20, ny: 20, spacing: 0.05);
        expect(lf.all.length, 1200);
        final r = _service.analyze(lf.all, camera: _zAxis);
        expect(r.stats.inputCandidateCount, 1200);
        expect(r.stats.validCandidateCount, 1200);
        expect(r.stats.invalidCandidateCount, 0);
        expect(r.stats.analyzedCandidateCount, 1024);
        expect(r.stats.cappedCandidateCount, 176);
        expect(r.groups, isNotEmpty);
        final seen = <int>{};
        for (final g in r.groups) {
          for (final c in g.rawCandidates) {
            expect(
              seen.add(c.displayIndex),
              isTrue,
              reason: 'candidate must appear in exactly one group',
            );
          }
        }
        expect(seen.length, 1024);
        // Result order: layer index ascending, then group order; all groupIds match.
        expect(
          r.groups.map((g) => g.id).toSet(),
          r.layers.expand((l) => l.groupIds).toSet(),
        );
        expect(r.stats.groupCount, r.groups.length);
        expect(r.stats.layerCount, r.layers.length);
        debugPrint(
          '[phase2][cap-1200] input=1200 analyzed=${r.stats.analyzedCandidateCount} '
          'capped=${r.stats.cappedCandidateCount} layers=${r.layers.length} groups=${r.groups.length} '
          'checks=${r.stats.neighborDistanceChecks} elapsed=${r.stats.elapsedMicroseconds}us',
        );
      },
    );
  });
}
