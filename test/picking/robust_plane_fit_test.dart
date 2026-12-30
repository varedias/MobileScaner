import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

List<vm.Vector3> _gridZ(
  double z, {
  required int nx,
  required int ny,
  required double spacing,
  double noise = 0,
  int seed = 1,
}) {
  final rnd = math.Random(seed);
  final out = <vm.Vector3>[];
  for (var iy = 0; iy < ny; iy++) {
    for (var ix = 0; ix < nx; ix++) {
      final x = (ix - (nx - 1) / 2) * spacing;
      final y = (iy - (ny - 1) / 2) * spacing;
      final jitter = noise == 0 ? 0.0 : (rnd.nextDouble() * 2 - 1) * noise;
      out.add(vm.Vector3(x, y, z + jitter));
    }
  }
  return out;
}

List<vm.Vector3> _gridX(
  double x, {
  required int ny,
  required int nz,
  double spacing = 0.05,
}) {
  final out = <vm.Vector3>[];
  for (var iz = 0; iz < nz; iz++) {
    for (var iy = 0; iy < ny; iy++) {
      out.add(
        vm.Vector3(
          x,
          (iy - (ny - 1) / 2) * spacing,
          3.0 + (iz - (nz - 1) / 2) * spacing,
        ),
      );
    }
  }
  return out;
}

/// 10×10 in-plane grid with 54 points on z=3.0 and 46 on z=3.0+[gap],
/// interleaved in-plane so any local window sees both layers.
List<vm.Vector3> _twoLevelZ({required double gap}) {
  final out = <vm.Vector3>[];
  for (var iy = 0; iy < 10; iy++) {
    for (var ix = 0; ix < 10; ix++) {
      final flipped =
          (ix == 0 && iy == 1) ||
          (ix == 1 && iy == 0) ||
          (ix == 2 && iy == 1) ||
          (ix == 1 && iy == 2);
      final lower = ((ix + iy) % 2 == 0) || flipped;
      out.add(
        vm.Vector3(
          (ix - 4.5) * 0.05,
          (iy - 4.5) * 0.05,
          3.0 + (lower ? 0.0 : gap),
        ),
      );
    }
  }
  return out;
}

void main() {
  group('RobustPlaneFit', () {
    test(
      'dense plane with outliers keeps the clean plane and good fit stats',
      () {
        final points = _gridZ(3.0, nx: 25, ny: 25, spacing: 0.04, noise: 0.004);
        final rnd = math.Random(99);
        for (var i = 0; i < 50; i++) {
          points.add(
            vm.Vector3(
              (rnd.nextDouble() * 2 - 1) * 0.5,
              (rnd.nextDouble() * 2 - 1) * 0.5,
              3.0 +
                  (rnd.nextBool() ? 1 : -1) * (0.07 + rnd.nextDouble() * 0.08),
            ),
          );
        }
        final outcome = RobustPlaneFit.fit(
          points,
          requiredPoint: vm.Vector3(0.02, -0.03, 3.001),
        );
        expect(outcome.success, isTrue, reason: outcome.detail);
        final fit = outcome.fit!;
        expect(fit.inlierCount, greaterThanOrEqualTo(620));
        expect(fit.inlierRatio, greaterThan(0.90));
        expect(fit.plane.normal.z.abs(), greaterThan(0.999));
        expect(fit.plane.pointOnPlane.z, closeTo(3.0, 0.01));
        expect(fit.rmsMeters, lessThan(0.006));
        expect(fit.maxResidualMeters, lessThanOrEqualTo(0.03));
        expect(fit.coverageCells, greaterThan(30));
        expect(fit.inPlaneStdMinMeters, greaterThan(0.25));

        // Deterministic: same input + seed produce the same inlier set/geometry.
        final again = RobustPlaneFit.fit(
          points,
          requiredPoint: vm.Vector3(0.02, -0.03, 3.001),
        ).fit!;
        expect(again.inlierIndices, fit.inlierIndices);
        expect(again.centroid.x, closeTo(fit.centroid.x, 1e-12));
        expect(again.plane.normal.z, closeTo(fit.plane.normal.z, 1e-12));
      },
    );

    test(
      'mixed corner planes: finds the dominant plane instead of averaging them',
      () {
        final horizontal = _gridZ(3.0, nx: 20, ny: 15, spacing: 0.05);
        final vertical = _gridX(0.4, ny: 10, nz: 12, spacing: 0.05);
        final points = <vm.Vector3>[...horizontal, ...vertical];
        final outcome = RobustPlaneFit.fit(points);
        expect(outcome.success, isTrue, reason: outcome.detail);
        final fit = outcome.fit!;
        // Vertical points crossing the horizontal plane within the tolerance also
        // count as inliers (they genuinely lie near the selected plane).
        expect(fit.inlierCount, greaterThanOrEqualTo(300));
        expect(fit.inlierCount, lessThan(points.length));
        expect(fit.plane.normal.z.abs(), greaterThan(0.999));
        expect(fit.plane.normal.x.abs(), lessThan(0.01));
        expect(fit.inlierRatio, closeTo(320 / 420, 0.001));
      },
    );

    test('a dense clump does not beat a broader lower-count plane', () {
      final broad = _gridZ(3.0, nx: 20, ny: 20, spacing: 0.05);
      final clump = <vm.Vector3>[
        for (var i = 0; i < 50; i++)
          vm.Vector3(
            0.1 + (i % 5) * 0.01,
            0.1 + ((i ~/ 5) % 5) * 0.01,
            3.12 + ((i ~/ 25) * 0.01),
          ),
      ];
      final outcome = RobustPlaneFit.fit(<vm.Vector3>[...broad, ...clump]);
      expect(outcome.success, isTrue, reason: outcome.detail);
      final fit = outcome.fit!;
      expect(fit.inlierCount, 400);
      expect(fit.plane.normal.z.abs(), greaterThan(0.999));
      expect(fit.plane.pointOnPlane.z, closeTo(3.0, 1e-6));
    });

    test(
      'seed gate keeps the plane under the crosshair rather than a background plane',
      () {
        final front = _gridZ(3.0, nx: 10, ny: 10, spacing: 0.04); // 100 points
        final back = _gridZ(3.4, nx: 20, ny: 20, spacing: 0.05); // 400 points
        final config = const RobustPlaneFitConfig(
          seedToleranceMeters: 0.05,
          minInlierRatio: 0.15,
        );
        final outcome = RobustPlaneFit.fit(
          <vm.Vector3>[...front, ...back],
          config: config,
          requiredPoint: vm.Vector3.zero()..z = 3.0,
        );
        expect(outcome.success, isTrue, reason: outcome.detail);
        final fit = outcome.fit!;
        expect(fit.plane.pointOnPlane.z, closeTo(3.0, 0.01));
        expect(fit.inlierCount, 100);
      },
    );

    test('non-planar/random sets are rejected (no fake plane from noise)', () {
      final rnd = math.Random(2026);
      final points = <vm.Vector3>[
        for (var i = 0; i < 80; i++)
          vm.Vector3(
            (rnd.nextDouble() * 2 - 1) * 0.3,
            (rnd.nextDouble() * 2 - 1) * 0.3,
            (rnd.nextDouble() * 2 - 1) * 0.3,
          ),
      ];
      final outcome = RobustPlaneFit.fit(points);
      expect(outcome.success, isFalse);
      expect(outcome.failure, isNotNull);
    });

    test('collinear points are rejected', () {
      final points = <vm.Vector3>[
        for (var i = 0; i < 20; i++) vm.Vector3(i * 0.05, 0, 3),
      ];
      final outcome = RobustPlaneFit.fit(points);
      expect(outcome.success, isFalse);
    });

    test('graded fit: clean plane is high; a 7 cm rough spread is medium', () {
      final clean = RobustPlaneFit.fitGraded(
        _gridZ(3.0, nx: 10, ny: 10, spacing: 0.05),
      );
      expect(clean.success, isTrue, reason: clean.detail);
      final cleanFit = clean.fit!;
      expect(cleanFit.quality, PlaneFitQuality.high);
      expect(cleanFit.thresholdMeters, 0.03);
      expect(cleanFit.inlierRatio, 1.0);

      // Uniform ±7 cm thickness about the plane: the best 3 cm band holds
      // <60%, the 5 cm band holds >55% with RMS <4 cm.
      final medium = RobustPlaneFit.fitGraded(
        _gridZ(3.0, nx: 20, ny: 20, spacing: 0.025, noise: 0.07, seed: 7),
        requiredPoint: vm.Vector3.zero()..z = 3.0,
      );
      expect(medium.success, isTrue, reason: medium.detail);
      final fit = medium.fit!;
      expect(fit.quality, PlaneFitQuality.medium);
      expect(fit.thresholdMeters, 0.05);
      expect(fit.inlierCount, greaterThanOrEqualTo(220));
      expect(fit.inlierRatio, greaterThanOrEqualTo(0.55));
      expect(fit.rmsMeters, greaterThan(0.02));
      expect(fit.rmsMeters, lessThanOrEqualTo(0.04));
      expect(fit.plane.normal.z.abs(), greaterThan(0.99));
      expect(fit.plane.pointOnPlane.z, closeTo(3.0, 0.05));
    });

    test(
      'graded fit: a 7.2 cm second layer is rejected as high/medium and accepted as low',
      () {
        final outcome = RobustPlaneFit.fitGraded(
          _twoLevelZ(gap: 0.072),
          requiredPoint: vm.Vector3.zero()..z = 3.0,
        );
        expect(outcome.success, isTrue, reason: outcome.detail);
        final fit = outcome.fit!;
        expect(fit.quality, PlaneFitQuality.low);
        expect(fit.thresholdMeters, 0.08);
        expect(fit.inlierCount, 100);
        expect(fit.inlierRatio, closeTo(1.0, 1e-9));
        expect(fit.rmsMeters, closeTo(math.sqrt(0.46) * 0.072, 1e-3));
        expect(fit.rmsMeters, greaterThan(0.04));
      },
    );

    test(
      'graded fit: a 54/46 two-plane mix 16 cm apart is rejected at every grade',
      () {
        final outcome = RobustPlaneFit.fitGraded(
          _twoLevelZ(gap: 0.16),
          requiredPoint: vm.Vector3.zero()..z = 3.0,
        );
        expect(outcome.success, isFalse);
        expect(outcome.failure, RobustPlaneFitFailure.lowInlierRatio);
        expect(outcome.detail, contains('55%'));
      },
    );

    test('graded fit still rejects random and collinear sets', () {
      final rnd = math.Random(2026);
      final random = <vm.Vector3>[
        for (var i = 0; i < 80; i++)
          vm.Vector3(
            (rnd.nextDouble() * 2 - 1) * 0.3,
            (rnd.nextDouble() * 2 - 1) * 0.3,
            (rnd.nextDouble() * 2 - 1) * 0.3,
          ),
      ];
      final randomOutcome = RobustPlaneFit.fitGraded(random);
      expect(randomOutcome.success, isFalse, reason: randomOutcome.detail);
      final collinear = <vm.Vector3>[
        for (var i = 0; i < 20; i++) vm.Vector3(i * 0.05, 0, 3),
      ];
      final collinearOutcome = RobustPlaneFit.fitGraded(collinear);
      expect(
        collinearOutcome.success,
        isFalse,
        reason: collinearOutcome.detail,
      );
    });

    test('forced precision never auto-upgrades or downgrades', () {
      final clean = _gridZ(3.0, nx: 10, ny: 10, spacing: 0.05);
      final seed = vm.Vector3.zero()..z = 3.0;

      final high = RobustPlaneFit.fitForQuality(
        clean,
        quality: PlaneFitQuality.high,
        requiredPoint: seed,
      );
      expect(high.success, isTrue, reason: high.detail);
      expect(high.fit!.quality, PlaneFitQuality.high);
      expect(high.fit!.thresholdMeters, 0.03);

      // A perfectly clean plane forced to medium/low is still labelled with
      // the requested grade (no automatic upgrade).
      final medium = RobustPlaneFit.fitForQuality(
        clean,
        quality: PlaneFitQuality.medium,
        requiredPoint: seed,
      );
      expect(medium.success, isTrue, reason: medium.detail);
      expect(medium.fit!.quality, PlaneFitQuality.medium);
      expect(medium.fit!.thresholdMeters, 0.05);
      final low = RobustPlaneFit.fitForQuality(
        clean,
        quality: PlaneFitQuality.low,
        requiredPoint: seed,
      );
      expect(low.success, isTrue, reason: low.detail);
      expect(low.fit!.quality, PlaneFitQuality.low);
      expect(low.fit!.thresholdMeters, 0.08);

      // Uniform ±7 cm rough data: high must fail rather than silently falling
      // back to a lower grade; medium and low are chosen explicitly.
      final rough = _gridZ(
        3.0,
        nx: 20,
        ny: 20,
        spacing: 0.025,
        noise: 0.07,
        seed: 7,
      );
      final roughHigh = RobustPlaneFit.fitForQuality(
        rough,
        quality: PlaneFitQuality.high,
        requiredPoint: seed,
      );
      expect(roughHigh.success, isFalse);
      expect(roughHigh.failure, RobustPlaneFitFailure.lowInlierRatio);
      final roughMedium = RobustPlaneFit.fitForQuality(
        rough,
        quality: PlaneFitQuality.medium,
        requiredPoint: seed,
      );
      expect(roughMedium.success, isTrue, reason: roughMedium.detail);
      expect(roughMedium.fit!.quality, PlaneFitQuality.medium);
      expect(roughMedium.fit!.thresholdMeters, 0.05);
      final roughLow = RobustPlaneFit.fitForQuality(
        rough,
        quality: PlaneFitQuality.low,
        requiredPoint: seed,
      );
      expect(roughLow.success, isTrue, reason: roughLow.detail);
      expect(roughLow.fit!.quality, PlaneFitQuality.low);
      expect(roughLow.fit!.thresholdMeters, 0.08);
    });
  });
}
