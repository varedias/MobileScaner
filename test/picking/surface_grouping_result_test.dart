import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

const SurfaceGroupingStats _zeroStats = SurfaceGroupingStats(
  inputCandidateCount: 0,
  validCandidateCount: 0,
  analyzedCandidateCount: 0,
  invalidCandidateCount: 0,
  cappedCandidateCount: 0,
  layerCount: 0,
  groupCount: 0,
  spacingEstimateMeters: 0,
  noiseEstimateMeters: 0,
  depthGapThresholdMeters: 0,
  clusterRadiusMeters: 0,
  medianDepthMeters: 0,
  neighborDistanceChecks: 0,
  elapsedMicroseconds: 0,
);

void main() {
  group('DepthLayer — depth-layer diagnostics', () {
    test('stores layer bounds, count and group ids (unmodifiable)', () {
      final ids = <String>['surface-l1-g1', 'surface-l1-g2'];
      final layer = DepthLayer(
        index: 0,
        candidateCount: 32,
        minDepthMeters: 2.0,
        maxDepthMeters: 2.0,
        medianDepthMeters: 2.0,
        groupIds: ids,
      );
      ids.add('mutated');
      expect(layer.index, 0);
      expect(layer.candidateCount, 32);
      expect(layer.minDepthMeters, closeTo(2.0, 1e-12));
      expect(layer.maxDepthMeters, closeTo(2.0, 1e-12));
      expect(layer.medianDepthMeters, closeTo(2.0, 1e-12));
      expect(layer.groupIds, <String>['surface-l1-g1', 'surface-l1-g2']);
      expect(() => layer.groupIds.add('x'), throwsUnsupportedError);
      expect(layer.toString(), contains('DepthLayer'));
    });

    test('rejects negative index/count and inconsistent depth values', () {
      expect(
        () => DepthLayer(
          index: -1,
          candidateCount: 1,
          minDepthMeters: 1,
          maxDepthMeters: 1,
          medianDepthMeters: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => DepthLayer(
          index: 0,
          candidateCount: -1,
          minDepthMeters: 1,
          maxDepthMeters: 1,
          medianDepthMeters: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => DepthLayer(
          index: 0,
          candidateCount: 1,
          minDepthMeters: 2,
          maxDepthMeters: 1,
          medianDepthMeters: 1.5,
        ),
        throwsArgumentError,
      );
      expect(
        () => DepthLayer(
          index: 0,
          candidateCount: 1,
          minDepthMeters: 1,
          maxDepthMeters: 2,
          medianDepthMeters: 3,
        ),
        throwsArgumentError,
      );
      expect(
        () => DepthLayer(
          index: 0,
          candidateCount: 1,
          minDepthMeters: double.nan,
          maxDepthMeters: 1,
          medianDepthMeters: 1,
        ),
        throwsArgumentError,
      );
    });
  });

  group('SurfaceGroupingResult — service output container', () {
    test(
      'is empty with no groups/layers; stats round-trip; groupById null',
      () {
        final r = SurfaceGroupingResult(
          groups: const <SurfaceCandidate>[],
          layers: const <DepthLayer>[],
          stats: _zeroStats,
        );
        expect(r.isEmpty, isTrue);
        expect(r.groups, isEmpty);
        expect(r.layers, isEmpty);
        expect(r.groupById('surface-l1-g1'), isNull);
        expect(r.stats.inputCandidateCount, 0);
        expect(r.toString(), contains('SurfaceGroupingResult'));
      },
    );

    test('freezes groups/layers and resolves groupById', () {
      final raw = rawCandidate(displayIndex: 0, source: vm.Vector3.zero());
      final group = SurfaceCandidate(
        id: 'surface-l1-g1',
        rawCandidates: <ViewerPickCandidate>[raw],
        representativeDepthMeters: 2.0,
      );
      final layer = DepthLayer(
        index: 0,
        candidateCount: 1,
        minDepthMeters: 2.0,
        maxDepthMeters: 2.0,
        medianDepthMeters: 2.0,
        groupIds: <String>['surface-l1-g1'],
      );
      final groups = <SurfaceCandidate>[group];
      final layers = <DepthLayer>[layer];
      final r = SurfaceGroupingResult(
        groups: groups,
        layers: layers,
        stats: _zeroStats,
      );
      groups.add(group);
      layers.add(layer);
      expect(r.groups, hasLength(1));
      expect(r.layers, hasLength(1));
      expect(r.groupById('surface-l1-g1'), same(group));
      expect(r.groupById('nope'), isNull);
      expect(() => r.groups.add(group), throwsUnsupportedError);
      expect(() => r.layers.add(layer), throwsUnsupportedError);
    });
  });
}
