import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/measure/measure_geometry.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  group('measurePointPair — two-point length (v0.30)', () {
    test('3-4-5 straight distance with default world up (+Z)', () {
      final r = measurePointPair(vm.Vector3.zero(), vm.Vector3(3, 4, 0));
      expect(r.distanceMeters, closeTo(5.0, 1e-12));
      expect(r.horizontalMeters, closeTo(5.0, 1e-12));
      expect(r.verticalMeters, closeTo(0.0, 1e-12));
      expect(r.slopePercent, closeTo(0.0, 1e-12));
      expect(r.slopeDegrees, closeTo(0.0, 1e-12));
      expect(r.label, '5.000 m');
      expect(r.detailLabel, '水平 5.000 m · 高差 +0.000 m · 坡度 0.0%');
    });

    test('horizontal / vertical split follows the supplied up direction', () {
      final r = measurePointPair(
        vm.Vector3(0, 0, 0),
        vm.Vector3(3, 4, 5),
        up: vm.Vector3(0, 0, 1),
      );
      expect(r.distanceMeters, closeTo(7.0710678118654755, 1e-12));
      expect(r.horizontalMeters, closeTo(5.0, 1e-12));
      expect(r.verticalMeters, closeTo(5.0, 1e-12));
      expect(r.slopePercent, closeTo(100.0, 1e-12));
      expect(r.slopeDegrees, closeTo(45.0, 1e-12));
      expect(r.label, '7.071 m');

      final tilted = measurePointPair(
        vm.Vector3(0, 0, 0),
        vm.Vector3(3, 4, 5),
        up: vm.Vector3(0, 1, 0),
      );
      expect(tilted.distanceMeters, closeTo(r.distanceMeters, 1e-12));
      expect(tilted.verticalMeters, closeTo(4.0, 1e-12));
      expect(tilted.horizontalMeters, closeTo(5.830951894845301, 1e-12));
    });

    test(
      'downward height difference is signed; zero horizontal run is handled',
      () {
        final down = measurePointPair(
          vm.Vector3(1, 2, 5),
          vm.Vector3(1, 2, 2),
          up: vm.Vector3(0, 0, 1),
        );
        expect(down.distanceMeters, closeTo(3.0, 1e-12));
        expect(down.horizontalMeters, closeTo(0.0, 1e-12));
        expect(down.verticalMeters, closeTo(-3.0, 1e-12));
        expect(down.slopePercent, double.infinity);
        expect(down.slopeDegrees, closeTo(-90.0, 1e-12));
        expect(down.detailLabel, contains('高差 -3.000 m'));
      },
    );

    test(
      'degenerate/duplicate points, bad up and non-finite inputs are safe',
      () {
        final same = measurePointPair(vm.Vector3(2, 2, 2), vm.Vector3(2, 2, 2));
        expect(same.distanceMeters, 0.0);
        expect(same.isDegenerate, isTrue);

        final badUp = measurePointPair(
          vm.Vector3.zero(),
          vm.Vector3(3, 4, 0),
          up: vm.Vector3(double.nan, 0, 0),
        );
        expect(badUp.distanceMeters, closeTo(5.0, 1e-12));
        expect(badUp.horizontalMeters, closeTo(5.0, 1e-12));

        final zeroUp = measurePointPair(
          vm.Vector3.zero(),
          vm.Vector3(0, 0, 2),
          up: vm.Vector3.zero(),
        );
        expect(
          zeroUp.verticalMeters,
          closeTo(2.0, 1e-12),
          reason: 'falls back to +Z',
        );

        expect(formatMeters(double.infinity), '— m');
        expect(formatMeters(double.nan), '— m');
      },
    );

    test('length record keeps id / name and source points verbatim', () {
      final r = measurePointPair(vm.Vector3(1, 2, 3), vm.Vector3(4, 6, 3));
      final rec = LengthRecord(id: 7, result: r);
      expect(rec.name, '长度 7');
      expect(rec.result.a.x, 1);
      expect(rec.result.b.y, 6);
      expect(rec.result.distanceMeters, closeTo(5.0, 1e-12));
    });
  });
}
