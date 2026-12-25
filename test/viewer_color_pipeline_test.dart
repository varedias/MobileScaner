import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

int _r(int argb) => (argb >> 16) & 0xFF;
int _g(int argb) => (argb >> 8) & 0xFF;
int _b(int argb) => argb & 0xFF;
int _a(int argb) => (argb >> 24) & 0xFF;

void main() {
  group('CameraDistanceColors — continuous 3-stop ramp', () {
    test('stops: near bright yellow → mid blue → far dark blue; all opaque', () {
      expect(CameraDistanceColors.at(0), CameraDistanceColors.nearArgb);
      expect(CameraDistanceColors.at(0.5), CameraDistanceColors.midArgb);
      expect(CameraDistanceColors.at(1), CameraDistanceColors.farArgb);
      // Clamping and non-finite t never produce transparent / invalid colours.
      expect(CameraDistanceColors.at(-5), CameraDistanceColors.nearArgb);
      expect(CameraDistanceColors.at(9), CameraDistanceColors.farArgb);
      expect(
        CameraDistanceColors.at(double.nan),
        CameraDistanceColors.nearArgb,
      );
      for (final t in <double>[0, 0.01, 0.24, 0.49, 0.5, 0.51, 0.75, 0.99, 1]) {
        final c = CameraDistanceColors.at(t);
        expect(_a(c), 0xFF, reason: 'all camera-distance colours are opaque');
      }
    });

    test(
      'no colour discontinuity: adjacent samples change by small channel steps',
      () {
        var prev = CameraDistanceColors.at(0);
        var maxStep = 0;
        var nearYellowCount = 0;
        for (var i = 1; i <= 200; i++) {
          final c = CameraDistanceColors.at(i / 200);
          maxStep = math.max(
            maxStep,
            math.max(
              (_r(c) - _r(prev)).abs(),
              math.max((_g(c) - _g(prev)).abs(), (_b(c) - _b(prev)).abs()),
            ),
          );
          final dr = (_r(c) - _r(prev)).abs();
          final dg = (_g(c) - _g(prev)).abs();
          final db = (_b(c) - _b(prev)).abs();
          expect(
            math.max(dr, math.max(dg, db)),
            lessThanOrEqualTo(4),
            reason: 'ramp must be smooth (no hard band switch)',
          );
          prev = c;
          if (i <= 5) nearYellowCount++;
        }
        expect(maxStep, lessThanOrEqualTo(4));
        expect(nearYellowCount, 5);
        // Near end is bright yellowish (R high, G high, B lower than both);
        // far end is dark blue (B highest, overall dark).
        final near = CameraDistanceColors.at(0);
        expect(_r(near), greaterThan(200));
        expect(_g(near), greaterThan(180));
        expect(_b(near), lessThan(_r(near)));
        final far = CameraDistanceColors.at(1);
        expect(_b(far), greaterThan(_r(far)));
        expect(_r(far) + _g(far) + _b(far), lessThan(220));
        // Middle is clearly blue (B dominant).
        final mid = CameraDistanceColors.at(0.5);
        expect(_b(mid), greaterThan(_r(mid)));
        expect(_b(mid), greaterThan(_g(mid)));
      },
    );
  });

  group('CameraDistanceColorMapper — dynamic P10/P90 anchors + smoothing', () {
    test(
      'anchors come from the current distance distribution (not fixed bands) and map near→yellow / far→dark blue',
      () {
        final mapper = CameraDistanceColorMapper();
        final d1 = <double>[
          for (var i = 0; i < 1000; i++) 2.0 + i * 0.02, // 2 .. ~22 m
        ];
        mapper.updateAnchorsFromSample(d1);
        expect(mapper.hasAnchors, isTrue);
        expect(mapper.near, closeTo(4.0, 0.2)); // P10 ≈ 4
        expect(mapper.far, closeTo(20.0, 0.2)); // P90 ≈ 20
        expect(mapper.colorFor(mapper.near), CameraDistanceColors.at(0));
        expect(mapper.colorFor(mapper.far), CameraDistanceColors.at(1));
        expect(mapper.tFor(0), 0);
        expect(mapper.tFor(12), closeTo(0.5, 0.05));

        // A different scene distribution moves the anchors dynamically.
        final mapper2 = CameraDistanceColorMapper();
        mapper2.updateAnchorsFromSample(<double>[
          for (var i = 0; i < 1000; i++) 8.0 + i * 0.01, // 8 .. ~18 m
        ]);
        expect(mapper2.near, closeTo(9.0, 0.2));
        expect(mapper2.far, closeTo(17.0, 0.2));
        expect(mapper2.near, greaterThan(mapper.near));
        expect(mapper2.far, lessThan(mapper.far));
      },
    );

    test(
      'anchor updates are smoothed (no jump/flicker) after first init; hue follows camera movement',
      () {
        final mapper = CameraDistanceColorMapper(anchorSmoothing: 0.2);
        mapper.updateAnchorsFromSample(<double>[
          for (var i = 0; i < 100; i++) 1.0 + i * 0.1, // 1..10.9
        ]);
        final near0 = mapper.near, far0 = mapper.far;
        mapper.updateAnchorsFromSample(<double>[
          for (var i = 0; i < 100; i++)
            4.0 + i * 0.1, // 4..13.9 → anchors jump up
        ]);
        expect(mapper.near, greaterThan(near0));
        expect(
          mapper.near,
          lessThan(near0 + (4.0 - near0) * 0.9),
          reason: 'anchors ease toward the new distribution',
        );
        expect(mapper.far, greaterThan(far0));
        expect(mapper.far, lessThan(far0 + (13.0 - far0) * 0.9));
        // Moving the camera changes distances → colour of a fixed point changes.
        final before = mapper.colorFor(6.0);
        for (var k = 0; k < 30; k++) {
          mapper.updateAnchorsFromSample(<double>[
            for (var i = 0; i < 100; i++) 9.0 + i * 0.1,
          ]);
        }
        final after = mapper.colorFor(6.0);
        expect(after, isNot(before));
        expect(_a(after), 0xFF);
        expect(mapper.near, closeTo(10.0, 0.5));
      },
    );

    test(
      'degenerate/tiny distance span is widened; empty sample keeps previous anchors',
      () {
        final mapper = CameraDistanceColorMapper();
        expect(mapper.hasAnchors, isFalse);
        final ok = mapper.updateAnchorsFromSample(<double>[
          5.0,
          5.0,
          5.0,
          5.01,
          5.02,
        ]);
        expect(ok, isTrue);
        expect(mapper.far - mapper.near, greaterThanOrEqualTo(0.75 - 1e-9));
        expect(mapper.colorFor(mapper.near), CameraDistanceColors.nearArgb);
        expect(mapper.colorFor(mapper.far), CameraDistanceColors.farArgb);
        final near = mapper.near, far = mapper.far;
        expect(mapper.updateAnchorsFromSample(<double>[]), isTrue);
        expect(mapper.near, near);
        expect(mapper.far, far);
        final fresh = CameraDistanceColorMapper();
        expect(fresh.updateAnchorsFromSample(<double>[]), isFalse);
        expect(fresh.hasAnchors, isFalse);
        expect(_a(fresh.colorFor(3.0)), 0xFF);
        fresh.reset();
        expect(fresh.hasAnchors, isFalse);
      },
    );

    test(
      'all sampled distances produce opaque colours (far points stay visible, never transparent)',
      () {
        final mapper = CameraDistanceColorMapper();
        mapper.updateAnchorsFromSample(<double>[
          for (var i = 0; i < 500; i++) 1.0 + i * 0.04,
        ]);
        for (final d in <double>[0, 0.5, 1, 5, 10, 20, 100, 1000]) {
          expect(_a(mapper.colorFor(d)), 0xFF);
        }
      },
    );
  });

  group('FocusColorModulator — highlight/dim without hiding', () {
    test(
      'focused points are brighter/highlighted; non-focused dimmed & desaturated; ALL stay opaque',
      () {
        final samples = <int>[
          0xFFFFE84D, // camera-distance near yellow
          0xFF2F7BFF, // mid blue
          0xFF0B1F5C, // far dark blue
          0xFFFF5A5A, // red
          0xFF35C879, // green
          0xFFFFFFFF, // white
          0xFF000000, // black
        ];
        for (final base in samples) {
          final hi = FocusColorModulator.apply(base, focused: true);
          final dim = FocusColorModulator.apply(base, focused: false);
          expect(_a(hi), 0xFF);
          expect(_a(dim), 0xFF);
          final lumHi = 0.2126 * _r(hi) + 0.7152 * _g(hi) + 0.0722 * _b(hi);
          final lumBase =
              0.2126 * _r(base) + 0.7152 * _g(base) + 0.0722 * _b(base);
          final lumDim = 0.2126 * _r(dim) + 0.7152 * _g(dim) + 0.0722 * _b(dim);
          if (base != 0xFFFFFFFF && base != 0xFF000000) {
            expect(
              lumHi,
              greaterThan(lumBase),
              reason: 'focused colour must be brighter than base',
            );
            expect(
              lumDim,
              lessThan(lumBase),
              reason: 'non-focused colour must be dimmer than base',
            );
          }
        }
        // Dimming never reduces a point to fully transparent (alpha stays FF).
        expect(_a(FocusColorModulator.apply(0xFF000000, focused: false)), 0xFF);
      },
    );

    test(
      'Focus sphere membership: world-space fixed radius, boundary inclusive, default 0.6 m',
      () {
        expect(kViewerFocusDefaultRadiusMeters, 0.6);
        const state = ViewerFocusState(
          enabled: true,
          centerViewer: null,
          radiusMeters: 0.6,
        );
        expect(state.hasSelection, isFalse);
        expect(state.contains(vm.Vector3.zero()), isFalse);
        final focus = ViewerFocusState(
          enabled: true,
          centerViewer: vm.Vector3(1, 2, 3),
          radiusMeters: 0.6,
        );
        expect(focus.contains(vm.Vector3(1, 2, 3)), isTrue);
        expect(focus.contains(vm.Vector3(1.3, 2.4, 3.0)), isTrue); // 0.5 m
        expect(focus.contains(vm.Vector3(1.6, 2, 3)), isTrue); // boundary 0.6
        expect(focus.contains(vm.Vector3(1.61, 2, 3)), isFalse);
        expect(focus.contains(vm.Vector3(1, 2, 10)), isFalse);
        // Fixed in world/viewer space: changing camera does not change it.
        final moved = focus.copyWith(enabled: true);
        expect(moved.centerViewer, focus.centerViewer);
      },
    );
  });
}
