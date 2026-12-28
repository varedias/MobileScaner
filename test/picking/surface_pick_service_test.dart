import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart'
    show ViewerPickCandidate;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'picking_test_helpers.dart';

final CameraDepthAxis _axis = CameraDepthAxis(
  originSource: vm.Vector3.zero(),
  forwardSource: vm.Vector3(0, 0, 1),
);

/// Build a plane patch of raw candidates around (baseX, baseY, z0) + optional
/// per-point offset. Display indices are caller-controlled so the same points
/// can survive across dynamic updates.
List<ViewerPickCandidate> _patch({
  required double z0,
  double baseX = 0,
  double baseY = 0,
  int nx = 5,
  int ny = 5,
  double spacing = 0.06,
  int startIndex = 0,
  double? anchorZ,
}) {
  final out = <ViewerPickCandidate>[];
  var idx = startIndex;
  for (var iy = 0; iy < ny; iy++) {
    for (var ix = 0; ix < nx; ix++) {
      final x = baseX + (ix - (nx - 1) / 2) * spacing;
      final y = baseY + (iy - (ny - 1) / 2) * spacing;
      final isCenter = ix == nx ~/ 2 && iy == ny ~/ 2;
      out.add(
        rawCandidate(
          displayIndex: idx++,
          source: vm.Vector3(x, y, isCenter && anchorZ != null ? anchorZ : z0),
          screenDistance: isCenter ? 0 : (x - baseX).abs() + (y - baseY).abs(),
          depth: 0.5,
        ),
      );
    }
  }
  return out;
}

SurfaceGroupingStats _stats({
  required int analyzed,
  double spacing = 0.06,
  double noise = 0,
  double clusterRadius = 0.3,
}) => SurfaceGroupingStats(
  inputCandidateCount: analyzed,
  validCandidateCount: analyzed,
  analyzedCandidateCount: analyzed,
  invalidCandidateCount: 0,
  cappedCandidateCount: 0,
  layerCount: 1,
  groupCount: 1,
  spacingEstimateMeters: spacing,
  noiseEstimateMeters: noise,
  depthGapThresholdMeters: 0.12,
  clusterRadiusMeters: clusterRadius,
  medianDepthMeters: 2.0,
  neighborDistanceChecks: 0,
  elapsedMicroseconds: 0,
);

SurfaceCandidate _fixtureGroup({
  required String id,
  required List<ViewerPickCandidate> members,
  double depth = 2.0,
  double quality = 0.85,
  double? planeResidual,
  SurfaceModel? model,
  double rms = 0.05,
  double maxSpread = 0.1,
}) => SurfaceCandidate(
  id: id,
  rawCandidates: members,
  representativeDepthMeters: depth,
  model: model,
  geometricQuality: SurfaceQuality(
    score: quality,
    rmsSpreadMeters: rms,
    maxSpreadMeters: maxSpread,
    depthThicknessMeters: 0.01,
    planeResidualMeters: planeResidual,
  ),
  confidence: quality,
);

SurfaceGroupingResult _fixtureResult(
  List<SurfaceCandidate> groups, {
  double spacing = 0.06,
  double clusterRadius = 0.3,
  int? analyzed,
}) => SurfaceGroupingResult(
  groups: groups,
  layers: const <DepthLayer>[],
  stats: _stats(
    analyzed: analyzed ?? groups.fold<int>(0, (s, g) => s + g.memberCount),
    spacing: spacing,
    clusterRadius: clusterRadius,
  ),
);

void main() {
  group('SurfacePickService — Auto Surface Snap recommendation', () {
    test('auto picks frontmost valid plane; options ordered front-to-back', () {
      final svc = SurfacePickService();
      final pts = <ViewerPickCandidate>[
        ..._patch(z0: 2.4, startIndex: 0),
        ..._patch(z0: 2.0, startIndex: 100),
      ];
      final st = svc.updateFromCandidates(pts, camera: _axis);
      expect(st.hasReliableSurface, isTrue);
      expect(st.validSurfaceCount, 2);
      expect(st.options.map((o) => o.surface.id).toList(), <String>[
        'surface-l1-g1',
        'surface-l2-g1',
      ]);
      expect(
        st.options[0].evaluation.representativeDepthMeters,
        closeTo(2.0, 0.01),
      );
      expect(
        st.options[1].evaluation.representativeDepthMeters,
        closeTo(2.4, 0.01),
      );
      expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
      expect(st.manualSelectedSurfaceId, isNull);
      expect(st.activeSurfaceId, 'surface-l1-g1');
      expect(st.activeIndex, 0);
      expect(st.origin, SurfaceSelectionOrigin.auto);
      expect(st.isManualOverride, isFalse);
      expect(st.isLocked, isFalse);
      expect(st.canSwitch, isTrue);
      final ev = st.options[0].evaluation;
      expect(ev.isValid, isTrue);
      expect(ev.supportCount, 25);
      expect(ev.requiredSupportCount, 6);
      expect(ev.continuity, greaterThan(0.9));
      expect(ev.clusterQuality, greaterThan(0.7));
      expect(ev.frontness, closeTo(1.0, 1e-9));
      expect(ev.score, inInclusiveRange(0, 1));
      expect(st.options[1].evaluation.frontness, closeTo(0.0, 1e-9));
      expect(
        st.options[0].evaluation.score,
        greaterThan(st.options[1].evaluation.score!),
      );
      expect(st.snapResult, isNotNull);
      expect(st.snapResult!.kind, GeometricPickKind.surfacePoint);
      expect(st.snapResult!.surfaceCandidates.single, same(st.activeSurface));
      expect(st.snapResult!.anchorRawCandidate, same(st.anchorRawCandidate));
      expect(st.snapResult!.position.z, closeTo(2.0, 0.02));
      expect(st.snapResult!.label, '表面 1/2');
    });

    test(
      'same-depth surfaces: not simple depth/ID order — support decides auto',
      () {
        final svc = SurfacePickService();
        // Left patch 3×3 (9 support), right patch 5×5 (25 support), same depth.
        final pts = <ViewerPickCandidate>[
          ..._patch(z0: 2.0, baseX: -0.5, nx: 3, ny: 3, startIndex: 0),
          ..._patch(z0: 2.0, baseX: 0.5, nx: 5, ny: 5, startIndex: 100),
        ];
        final st = svc.updateFromCandidates(pts, camera: _axis);
        expect(st.validSurfaceCount, 2);
        // Both same representative depth → frontness equal; support wins.
        for (final o in st.options) {
          expect(o.evaluation.frontness, closeTo(1.0, 1e-9));
        }
        final right = st.options.firstWhere((o) => o.surface.centroid.x > 0);
        final left = st.options.firstWhere((o) => o.surface.centroid.x < 0);
        expect(right.surface.memberCount, 25);
        expect(left.surface.memberCount, 9);
        expect(right.evaluation.supportCount, 25);
        expect(st.autoRecommendedSurfaceId, right.surface.id);
        expect(st.autoRecommendedSurfaceId, isNot('surface-l1-g1'));
        expect(right.evaluation.score, greaterThan(left.evaluation.score!));
        // Options tie-break by score: stronger surface is surface 1.
        expect(st.options.first.surface.id, right.surface.id);
        expect(st.activeIndex, 0);
      },
    );

    test(
      'noise isolated near the crosshair is filtered; valid behind surface wins',
      () {
        final svc = SurfacePickService();
        // 2-point isolated group at depth 1.4 (front) + valid 5×5 plane at 2.0.
        final pts = <ViewerPickCandidate>[
          ..._patch(
            z0: 1.4,
            nx: 2,
            ny: 1,
            spacing: 0.06,
            startIndex: 300,
            anchorZ: 1.4,
          ),
          ..._patch(z0: 2.0, startIndex: 0),
        ];
        final st = svc.updateFromCandidates(pts, camera: _axis);
        expect(st.validSurfaceCount, 1);
        expect(st.evaluations, isNotEmpty);
        final rejected = st.evaluations.where((e) => !e.isValid).toList();
        expect(rejected, hasLength(1));
        expect(
          rejected.single.rejectionReasons,
          contains(SurfaceRejectionReason.insufficientSupport),
        );
        expect(rejected.single.score, isNull);
        expect(st.autoRecommendedSurfaceId, st.options.single.surface.id);
        expect(
          st.options.single.evaluation.representativeDepthMeters,
          closeTo(2.0, 0.01),
        );
      },
    );

    test(
      'noise-only candidates → no reliable surface (null auto, no arbitrary pick)',
      () {
        final svc = SurfacePickService();
        final pts = _patch(z0: 2.0, nx: 2, ny: 1, spacing: 0.06, startIndex: 0);
        final st = svc.updateFromCandidates(pts, camera: _axis);
        expect(st.hasReliableSurface, isFalse);
        expect(st.isEmpty, isTrue);
        expect(st.validSurfaceCount, 0);
        expect(st.autoRecommendedSurfaceId, isNull);
        expect(st.activeSurfaceId, isNull);
        expect(st.activeIndex, -1);
        expect(st.origin, SurfaceSelectionOrigin.none);
        expect(st.snapResult, isNull);
        expect(st.canSwitch, isFalse);
        expect(st.isLocked, isFalse);
        expect(st.evaluations.single.isValid, isFalse);
        expect(
          st.evaluations.single.rejectionReasons,
          contains(SurfaceRejectionReason.insufficientSupport),
        );
      },
    );

    test(
      'validity filters low continuity / low cluster quality / poor fit; valid wins',
      () {
        final rawOk = _patch(z0: 2.0, startIndex: 0); // 25 compact support
        final rawSmall = _patch(
          z0: 1.5,
          startIndex: 100,
        ); // 25 but will override? use subset
        final smallMembers = rawSmall
            .take(6)
            .toList(); // support 6 passes absolute at analyzed...
        // Make the low-quality group support large enough via same 25 members.
        final rawChain = <ViewerPickCandidate>[
          for (var i = 0; i < 8; i++)
            rawCandidate(
              displayIndex: 200 + i,
              source: vm.Vector3(i * 0.2, 0, 1.7),
              screenDistance: i.toDouble(),
            ),
        ];
        final ok = _fixtureGroup(
          id: 'ok',
          members: rawOk,
          depth: 2.0,
          quality: 0.9,
        );
        final lowQ = _fixtureGroup(
          id: 'lowQ',
          members: rawSmall,
          depth: 1.8,
          quality: 0.1,
        );
        final thin = _fixtureGroup(
          id: 'thin',
          members: rawChain,
          depth: 1.6,
          quality: 0.9,
        );
        final poorFit = _fixtureGroup(
          id: 'poorFit',
          members: smallMembers,
          depth: 1.9,
          quality: 0.9,
          planeResidual: 0.08,
        );
        // clusterRadius 0.25: chain members only touch immediate neighbours →
        // continuity (1+2+...+2+1)/(8*4)=14/32=.4375 < .5.
        final st = SurfacePickService().updateFromGrouping(
          _fixtureResult(
            <SurfaceCandidate>[lowQ, thin, poorFit, ok],
            clusterRadius: 0.25,
            analyzed: 25 + 25 + 8 + 6,
          ),
        );
        final byId = <String, SurfacePickEvaluation>{
          for (final e in st.evaluations) e.surfaceId: e,
        };
        expect(
          byId['lowQ']!.rejectionReasons,
          contains(SurfaceRejectionReason.lowClusterQuality),
        );
        expect(
          byId['thin']!.rejectionReasons,
          contains(SurfaceRejectionReason.lowContinuity),
        );
        expect(byId['thin']!.continuity, closeTo(14 / 32, 1e-9));
        expect(
          byId['poorFit']!.rejectionReasons,
          contains(SurfaceRejectionReason.poorPlaneFit),
        );
        expect(byId['poorFit']!.fitQuality, 0);
        expect(byId['ok']!.isValid, isTrue);
        expect(byId['ok']!.fitQuality, isNull);
        expect(st.options.map((o) => o.surface.id).toList(), <String>['ok']);
        expect(st.autoRecommendedSurfaceId, 'ok');
      },
    );

    test(
      'plane fit quality when available contributes to score and snapping',
      () {
        final members = _patch(z0: 2.0, startIndex: 0, anchorZ: 2.01);
        final plane = PlaneModel(
          pointOnPlane: vm.Vector3(0, 0, 2.0),
          normal: vm.Vector3(0, 0, 1),
        );
        final good = _fixtureGroup(
          id: 'fit-good',
          members: members,
          depth: 2.0,
          quality: 0.8,
          planeResidual: 0.01, // fitQuality = 1 - .01/.05 = .8
          model: plane,
        );
        final st = SurfacePickService().updateFromGrouping(
          _fixtureResult(<SurfaceCandidate>[good], analyzed: 25),
        );
        final ev = st.options.single.evaluation;
        expect(ev.hasFitQuality, isTrue);
        expect(ev.fitQuality, closeTo(0.8, 1e-9));
        final r = st.snapResult!;
        expect(r.kind, GeometricPickKind.planeProjection);
        expect(r.model, same(plane));
        expect(r.position.z, closeTo(2.0, 1e-9));
        final anchor = st.anchorRawCandidate!;
        expect(anchor.sourcePosition.z, closeTo(2.01, 1e-9));
        expect(r.residualMeters, closeTo(0.01, 1e-9));
        expect(r.anchorRawCandidate, same(anchor));
        expect(r.surfaceCandidates.single, same(good));
        expect(r.label, '表面 1/1');
        expect(r.confidence, closeTo(ev.score!, 1e-9));
      },
    );

    test('empty candidates → explicit empty state', () {
      final svc = SurfacePickService();
      final st = svc.updateFromCandidates(
        const <ViewerPickCandidate>[],
        camera: _axis,
      );
      expect(st.isEmpty, isTrue);
      expect(st.options, isEmpty);
      expect(st.evaluations, isEmpty);
      expect(st.autoRecommendedSurfaceId, isNull);
      expect(st.manualSelectedSurfaceId, isNull);
      expect(st.activeSurfaceId, isNull);
      expect(st.activeIndex, -1);
      expect(st.origin, SurfaceSelectionOrigin.none);
      expect(st.isLocked, isFalse);
      expect(st.canSwitch, isFalse);
      expect(st.snapResult, isNull);
      expect(st.analyzedCandidateCount, 0);
    });
  });

  group('SurfacePickService — manual switching & state', () {
    test(
      '3 surfaces: next/prev switch SurfaceCandidate, auto stays distinct',
      () {
        final svc = SurfacePickService();
        final pts = <ViewerPickCandidate>[
          ..._patch(z0: 2.0, startIndex: 0),
          ..._patch(z0: 2.35, startIndex: 100),
          ..._patch(z0: 2.8, startIndex: 200),
        ];
        var st = svc.updateFromCandidates(pts, camera: _axis);
        expect(st.validSurfaceCount, 3);
        expect(st.options.map((o) => o.surface.id).toList(), <String>[
          'surface-l1-g1',
          'surface-l2-g1',
          'surface-l3-g1',
        ]);
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(st.activeIndex, 0);
        final autoAnchor = st.anchorRawCandidate!;
        final autoSnap = st.snapResult!.position;

        expect(svc.selectNextSurface(), isTrue);
        st = svc.state;
        expect(st.manualSelectedSurfaceId, 'surface-l2-g1');
        expect(
          st.autoRecommendedSurfaceId,
          'surface-l1-g1',
          reason: 'auto recommendation is kept distinct from manual choice',
        );
        expect(st.activeSurfaceId, 'surface-l2-g1');
        expect(st.activeIndex, 1);
        expect(st.origin, SurfaceSelectionOrigin.manual);
        expect(st.isManualOverride, isTrue);
        expect(st.isLocked, isFalse);
        expect(st.anchorRawCandidate, isNot(same(autoAnchor)));
        expect(st.anchorRawCandidate!.sourcePosition.z, closeTo(2.35, 0.02));
        expect(st.snapResult!.label, '表面 2/3');
        expect(st.snapResult!.position.z, closeTo(2.35, 0.02));
        expect(st.snapResult!.position, isNot(autoSnap));

        expect(svc.selectNextSurface(), isTrue);
        expect(svc.state.activeIndex, 2);
        expect(svc.state.activeSurfaceId, 'surface-l3-g1');
        expect(svc.state.snapResult!.label, '表面 3/3');

        // Cyclic next wraps to 1; previous from 1 wraps to 3.
        expect(svc.selectNextSurface(), isTrue);
        expect(svc.state.activeIndex, 0);
        expect(svc.state.manualSelectedSurfaceId, 'surface-l1-g1');
        expect(svc.state.origin, SurfaceSelectionOrigin.manual);
        expect(svc.selectPreviousSurface(), isTrue);
        expect(svc.state.activeIndex, 2);
        expect(svc.state.manualSelectedSurfaceId, 'surface-l3-g1');

        expect(svc.selectSurface('surface-l2-g1'), isTrue);
        expect(svc.state.manualSelectedSurfaceId, 'surface-l2-g1');
        expect(svc.selectSurface('missing'), isFalse);
        expect(svc.state.manualSelectedSurfaceId, 'surface-l2-g1');

        expect(svc.clearManualSelection(), isTrue);
        st = svc.state;
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.origin, SurfaceSelectionOrigin.auto);
        expect(st.activeSurfaceId, 'surface-l1-g1');
        expect(st.activeIndex, 0);
        expect(svc.clearManualSelection(), isFalse);
      },
    );

    test('single valid surface → no switch state; next/prev are no-ops', () {
      final svc = SurfacePickService();
      final st = svc.updateFromCandidates(
        _patch(z0: 2.0, startIndex: 0),
        camera: _axis,
      );
      expect(st.validSurfaceCount, 1);
      expect(st.canSwitch, isFalse);
      expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
      expect(st.activeIndex, 0);
      expect(st.origin, SurfaceSelectionOrigin.auto);
      expect(svc.selectNextSurface(), isFalse);
      expect(svc.selectPreviousSurface(), isFalse);
      expect(svc.selectSurface('surface-l1-g1'), isFalse);
      expect(svc.state.manualSelectedSurfaceId, isNull);
      expect(svc.state.origin, SurfaceSelectionOrigin.auto);
    });

    test('dynamic candidates: auto follows valid best; empty/noise → none', () {
      final svc = SurfacePickService();
      final front = _patch(z0: 2.0, startIndex: 0);
      final back = _patch(z0: 2.4, startIndex: 100);
      var st = svc.updateFromCandidates(<ViewerPickCandidate>[
        ...front,
        ...back,
      ], camera: _axis);
      expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
      expect(st.activeIndex, 0);

      // Front plane disappears → auto moves to back (now layer 1).
      st = svc.updateFromCandidates(back, camera: _axis);
      expect(st.validSurfaceCount, 1);
      expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
      expect(
        st.options.single.evaluation.representativeDepthMeters,
        closeTo(2.4, 0.01),
      );
      expect(st.origin, SurfaceSelectionOrigin.auto);

      // Only noise → no reliable candidate (never arbitrary).
      st = svc.updateFromCandidates(
        _patch(z0: 1.5, nx: 2, ny: 1, startIndex: 300),
        camera: _axis,
      );
      expect(st.hasReliableSurface, isFalse);
      expect(st.autoRecommendedSurfaceId, isNull);
      expect(st.activeSurfaceId, isNull);
      expect(st.origin, SurfaceSelectionOrigin.none);

      // Empty pool.
      st = svc.updateFromCandidates(
        const <ViewerPickCandidate>[],
        camera: _axis,
      );
      expect(st.isEmpty, isTrue);
      expect(st.autoRecommendedSurfaceId, isNull);
    });

    test(
      'dynamic groups: manual follows same display members across reorder/ID shift; clears when gone',
      () {
        final svc = SurfacePickService();
        final oldFront = _patch(z0: 2.0, startIndex: 0);
        final oldBack = _patch(z0: 2.4, startIndex: 100);
        var st = svc.updateFromCandidates(<ViewerPickCandidate>[
          ...oldFront,
          ...oldBack,
        ], camera: _axis);
        expect(st.validSurfaceCount, 2);
        expect(svc.selectNextSurface(), isTrue); // manual = old back
        expect(svc.state.manualSelectedSurfaceId, 'surface-l2-g1');
        expect(svc.state.activeSurfaceId, 'surface-l2-g1');

        // New closer valid plane inserted at depth 1.5 (new display indices).
        final newFront = _patch(z0: 1.5, startIndex: 500);
        final poolWithNew = <ViewerPickCandidate>[
          ...newFront,
          ...oldFront,
          ...oldBack,
        ];
        st = svc.updateFromCandidates(poolWithNew, camera: _axis);
        expect(st.validSurfaceCount, 3);
        // New auto = new closest surface; old front now layer 2, old back layer 3.
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(
          st.autoRecommendedOption!.surface.centroid.z,
          closeTo(1.5, 0.02),
        );
        // Manual follows the old back members → new ID surface-l3-g1, index 2.
        expect(st.manualSelectedSurfaceId, 'surface-l3-g1');
        expect(st.activeSurfaceId, 'surface-l3-g1');
        expect(st.activeIndex, 2);
        expect(st.origin, SurfaceSelectionOrigin.manual);
        expect(st.activeSurface!.centroid.z, closeTo(2.4, 0.02));
        expect(st.autoRecommendedSurfaceId, isNot(st.activeSurfaceId));
        expect(st.isLocked, isFalse);

        // Old back disappears → manual lost → auto (new front) takes over.
        st = svc.updateFromCandidates(<ViewerPickCandidate>[
          ...newFront,
          ...oldFront,
        ], camera: _axis);
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.origin, SurfaceSelectionOrigin.auto);
        expect(st.autoRecommendedSurfaceId, 'surface-l1-g1');
        expect(st.activeSurface!.centroid.z, closeTo(1.5, 0.02));
      },
    );

    test(
      'dynamic groups: manual clears when only one valid surface remains',
      () {
        final svc = SurfacePickService();
        final front = _patch(z0: 2.0, startIndex: 0);
        final back = _patch(z0: 2.4, startIndex: 100);
        svc.updateFromCandidates(<ViewerPickCandidate>[
          ...front,
          ...back,
        ], camera: _axis);
        expect(svc.selectNextSurface(), isTrue);
        expect(svc.state.manualSelectedSurfaceId, 'surface-l2-g1');
        expect(svc.state.origin, SurfaceSelectionOrigin.manual);

        final st = svc.updateFromCandidates(back, camera: _axis);
        expect(st.validSurfaceCount, 1);
        expect(st.canSwitch, isFalse);
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.origin, SurfaceSelectionOrigin.auto);
        expect(st.activeIndex, 0);
        expect(st.isLocked, isFalse);
      },
    );

    test(
      'manual clears when the selected surface becomes invalid (support drops)',
      () {
        final svc = SurfacePickService();
        final front = _patch(z0: 2.0, startIndex: 0);
        final back = _patch(z0: 2.4, startIndex: 100);
        svc.updateFromCandidates(<ViewerPickCandidate>[
          ...front,
          ...back,
        ], camera: _axis);
        expect(svc.selectNextSurface(), isTrue); // manual = back (25 members)
        // Now only 3 of the old back members survive → invalid / no valid options.
        final st = svc.updateFromCandidates(
          back.take(3).toList(),
          camera: _axis,
        );
        expect(st.hasReliableSurface, isFalse);
        expect(st.manualSelectedSurfaceId, isNull);
        expect(st.origin, SurfaceSelectionOrigin.none);
        expect(st.autoRecommendedSurfaceId, isNull);
      },
    );
  });
}
