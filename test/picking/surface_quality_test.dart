import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/picking/picking.dart';

void main() {
  group('SurfaceQuality — per-group geometric quality value object', () {
    test(
      'stores score/components; planeResidual is optional (null in phase 2)',
      () {
        final q = SurfaceQuality(
          score: 0.85,
          rmsSpreadMeters: 0.12,
          maxSpreadMeters: 0.31,
          depthThicknessMeters: 0.05,
        );
        expect(q.score, closeTo(0.85, 1e-12));
        expect(q.rmsSpreadMeters, closeTo(0.12, 1e-12));
        expect(q.maxSpreadMeters, closeTo(0.31, 1e-12));
        expect(q.depthThicknessMeters, closeTo(0.05, 1e-12));
        expect(q.planeResidualMeters, isNull);
        expect(q.toString(), contains('SurfaceQuality'));
      },
    );

    test(
      'accepts boundary scores 0/1 and zero spreads; optional planeResidual',
      () {
        final zero = SurfaceQuality(
          score: 0,
          rmsSpreadMeters: 0,
          maxSpreadMeters: 0,
          depthThicknessMeters: 0,
        );
        expect(zero.score, 0);
        expect(zero.planeResidualMeters, isNull);
        final one = SurfaceQuality(
          score: 1,
          rmsSpreadMeters: 0,
          maxSpreadMeters: 0,
          depthThicknessMeters: 0,
          planeResidualMeters: 0,
        );
        expect(one.score, 1);
        expect(one.planeResidualMeters, 0);
      },
    );

    test(
      'rejects invalid score / spreads / depthThickness / planeResidual',
      () {
        SurfaceQuality build({
          double score = 0.5,
          double rms = 0.1,
          double maxSpread = 0.2,
          double thick = 0.05,
          double? residual,
        }) => SurfaceQuality(
          score: score,
          rmsSpreadMeters: rms,
          maxSpreadMeters: maxSpread,
          depthThicknessMeters: thick,
          planeResidualMeters: residual,
        );

        for (final bad in <double>[
          -0.001,
          1.001,
          double.nan,
          double.infinity,
        ]) {
          expect(() => build(score: bad), throwsArgumentError);
        }
        for (final bad in <double>[-0.001, double.nan, double.infinity]) {
          expect(() => build(rms: bad), throwsArgumentError);
          expect(() => build(maxSpread: bad), throwsArgumentError);
          expect(() => build(thick: bad), throwsArgumentError);
          expect(() => build(residual: bad), throwsArgumentError);
        }
      },
    );
  });
}
