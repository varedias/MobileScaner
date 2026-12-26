import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_pipeline.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

int _r(int argb) => (argb >> 16) & 0xFF;
int _g(int argb) => (argb >> 8) & 0xFF;
int _b(int argb) => argb & 0xFF;
int _a(int argb) => (argb >> 24) & 0xFF;
int _u32(int argb) => argb & 0xFFFFFFFF;

double _luma(int argb) =>
    0.2126 * _r(argb) + 0.7152 * _g(argb) + 0.0722 * _b(argb);

/// HSV saturation (0..1) and hue (degrees, 0..360) of an opaque ARGB colour.
({double saturation, double hue}) _hsv(int argb) {
  final r = _r(argb).toDouble();
  final g = _g(argb).toDouble();
  final b = _b(argb).toDouble();
  final maxC = math.max(r, math.max(g, b));
  final minC = math.min(r, math.min(g, b));
  final delta = maxC - minC;
  final sat = maxC <= 0 ? 0.0 : delta / maxC;
  double hue;
  if (delta <= 1e-9) {
    hue = 0;
  } else if (maxC == r) {
    hue = 60 * (((g - b) / delta) % 6);
  } else if (maxC == g) {
    hue = 60 * (((b - r) / delta) + 2);
  } else {
    hue = 60 * (((r - g) / delta) + 4);
  }
  if (hue < 0) hue += 360;
  return (saturation: sat, hue: hue);
}

double _hueDiff(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

void main() {
  group('CameraDistanceColors — continuous 5-stop yellow → blue → light-blue', () {
    test(
      'stops: vivid yellow → cyan bridge → saturated blue → lighter blue → light blue; all opaque',
      () {
        expect(CameraDistanceColors.nearArgb, 0xFFFFE600);
        expect(CameraDistanceColors.cyanArgb, 0xFF4AEBFF);
        expect(CameraDistanceColors.midArgb, 0xFF1E6BFF);
        expect(CameraDistanceColors.lightMidArgb, 0xFF66B0FF);
        expect(CameraDistanceColors.farArgb, 0xFFAFD6FF);
        expect(CameraDistanceColors.legendArgb, <int>[
          CameraDistanceColors.nearArgb,
          CameraDistanceColors.cyanArgb,
          CameraDistanceColors.midArgb,
          CameraDistanceColors.lightMidArgb,
          CameraDistanceColors.farArgb,
        ]);
        // The legend constants used by the HUD are the same new ramp (the old
        // blue→red rainbow is gone).
        expect(kDistanceLegendColors, CameraDistanceColors.legendArgb);
        expect(kCameraDistanceLegendColors, CameraDistanceColors.legendArgb);

        expect(CameraDistanceColors.at(0), CameraDistanceColors.nearArgb);
        expect(CameraDistanceColors.at(0.22), CameraDistanceColors.cyanArgb);
        expect(CameraDistanceColors.at(0.5), CameraDistanceColors.midArgb);
        expect(
          CameraDistanceColors.at(0.78),
          CameraDistanceColors.lightMidArgb,
        );
        expect(CameraDistanceColors.at(1), CameraDistanceColors.farArgb);
        // Clamping and non-finite t never produce transparent / invalid colours.
        expect(CameraDistanceColors.at(-5), CameraDistanceColors.nearArgb);
        expect(CameraDistanceColors.at(9), CameraDistanceColors.farArgb);
        expect(
          CameraDistanceColors.at(double.nan),
          CameraDistanceColors.nearArgb,
        );
        expect(
          CameraDistanceColors.at(double.infinity),
          CameraDistanceColors.nearArgb,
        );
        for (final t in <double>[
          0,
          0.01,
          0.11,
          0.22,
          0.36,
          0.49,
          0.5,
          0.51,
          0.64,
          0.78,
          0.9,
          0.99,
          1,
        ]) {
          final c = CameraDistanceColors.at(t);
          expect(_a(c), 0xFF, reason: 'all camera-distance colours are opaque');
        }
      },
    );

    test(
      'ramp is continuous (no hard band switch), never grey, and fades yellow → blue → light blue',
      () {
        var prev = CameraDistanceColors.at(0);
        var maxStep = 0;
        var minSpread = 255;
        for (var i = 1; i <= 200; i++) {
          final t = i / 200;
          final c = CameraDistanceColors.at(t);
          final step = math.max(
            (_r(c) - _r(prev)).abs(),
            math.max((_g(c) - _g(prev)).abs(), (_b(c) - _b(prev)).abs()),
          );
          maxStep = math.max(maxStep, step);
          expect(
            step,
            lessThanOrEqualTo(7),
            reason: 'ramp must be smooth at t=$t (no hard band switch)',
          );
          // No muddy olive/grey segment: every sample keeps a clear chroma
          // spread between its strongest and weakest channel.
          final int spread =
              math.max<int>(_r(c), math.max<int>(_g(c), _b(c))) -
              math.min<int>(_r(c), math.min<int>(_g(c), _b(c)));
          minSpread = math.min(minSpread, spread);
          expect(
            spread,
            greaterThanOrEqualTo(70),
            reason: 't=$t must stay chromatic, never grey (spread $spread)',
          );
          expect(_a(c), 0xFF);
          prev = c;
        }
        expect(maxStep, lessThanOrEqualTo(7));
        expect(minSpread, greaterThanOrEqualTo(70));

        // Near end: vivid bright yellow (R & G high, B low; blue is the weakest).
        final near = CameraDistanceColors.at(0);
        expect(_r(near), greaterThan(240));
        expect(_g(near), greaterThan(210));
        expect(_b(near), lessThan(20));
        expect(_hsv(near).saturation, greaterThan(0.9));
        expect(_hsv(near).hue, inInclusiveRange(48, 60));

        // Middle: saturated blue (B dominant, clearly not cyan/light).
        final mid = CameraDistanceColors.at(0.5);
        expect(_b(mid), greaterThan(_r(mid)));
        expect(_b(mid), greaterThan(_g(mid)));
        expect(_r(mid), lessThan(60));
        expect(_hsv(mid).saturation, greaterThan(0.8));

        // The first half moves from yellow (R>B) through cyan into blue (B>R):
        // red falls monotonically toward mid, blue rises.
        expect(_r(CameraDistanceColors.at(0.1)), lessThan(_r(near)));
        expect(_b(CameraDistanceColors.at(0.1)), greaterThan(_b(near)));
        expect(
          _b(CameraDistanceColors.at(0.22)),
          greaterThan(_r(CameraDistanceColors.at(0.22))),
          reason: 'cyan bridge already lives on the blue side of the ramp',
        );
        expect(
          _r(CameraDistanceColors.at(0.25)),
          greaterThan(_r(mid)),
          reason: 'red keeps falling from the cyan bridge to saturated blue',
        );
        expect(
          _g(CameraDistanceColors.at(0.25)),
          greaterThan(_g(mid)),
          reason: 'green keeps falling from cyan to saturated blue',
        );

        // Far end: clear LIGHT blue — blue-dominant, still visibly blue, bright
        // (never dark blue, never white, never transparent).
        final far = CameraDistanceColors.at(1);
        expect(_b(far), 0xFF);
        expect(_b(far), greaterThan(_g(far)));
        expect(_g(far), greaterThan(_r(far)));
        expect(_r(far), greaterThan(140), reason: 'far end must not be dark');
        expect(_r(far) + _g(far) + _b(far), greaterThan(600));
        expect(_r(far), lessThan(240), reason: 'far end must not be white');
        expect(_hsv(far).saturation, greaterThan(0.25));
        // Mid → far gets lighter (not darker): total channel sum rises.
        expect(
          _r(far) + _g(far) + _b(far),
          greaterThan(_r(mid) + _g(mid) + _b(mid)),
        );
        expect(_r(far), greaterThan(_r(mid)));
        expect(_g(far), greaterThan(_g(mid)));
      },
    );
  });

  group('CameraDistanceColorMapper — dynamic P10/P90 anchors + smoothing', () {
    test(
      'anchors come from the current distance distribution (not fixed bands) and map near→yellow / far→light blue',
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
        expect(
          mapper.colorFor(mapper.far),
          CameraDistanceColors.farArgb,
          reason: 'the far anchor is the light-blue end, not dark blue',
        );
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
        // Same physical distance, different colour: the ramp is relative to
        // the current distribution, never fixed metre bands.
        expect(
          mapper2.colorFor(9.0),
          isNot(mapper.colorFor(9.0)),
          reason: '12 m is mid-ramp in scene 1 but near-end in scene 2',
        );
        expect(mapper2.colorFor(mapper2.near), CameraDistanceColors.nearArgb);
        expect(mapper2.colorFor(mapper2.far), CameraDistanceColors.farArgb);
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
        // Far anchor = light blue with full alpha (not dark, not white, not pale
        // transparent).
        expect(mapper.colorFor(1000), CameraDistanceColors.farArgb);
        expect(_b(mapper.colorFor(1000)), 0xFF);
        expect(_r(mapper.colorFor(1000)), greaterThan(140));
      },
    );
  });

  group('FocusColorModulator — cyan highlight / retained-hue dim, no hiding', () {
    const samples = <int>[
      0xFFFFE600, // distance near: vivid yellow
      0xFF4AEBFF, // distance bridge: cyan
      0xFF1E6BFF, // distance mid: saturated blue
      0xFF66B0FF, // distance light-mid: lighter blue
      0xFFAFD6FF, // distance far: light blue
      0xFFFF5A5A, // red
      0xFF35C879, // green
      0xFF0B1F5C, // dark blue
    ];

    test(
      'focused points are EXACTLY the vivid cyan highlight (opaque), whatever the base colour',
      () {
        expect(FocusColorModulator.highlightArgb, 0xFF45F2FF);
        // Vivid: bright and strongly cyan (G & B high, R clearly lower).
        final hi = FocusColorModulator.highlightArgb;
        expect(_a(hi), 0xFF);
        expect(_g(hi), greaterThan(230));
        expect(_b(hi), greaterThan(240));
        expect(_r(hi), lessThan(120));
        expect(_hsv(hi).saturation, greaterThan(0.6));
        for (final base in <int>[...samples, 0xFFFFFFFF, 0xFF000000]) {
          final out = FocusColorModulator.apply(base, focused: true);
          expect(_u32(out), FocusColorModulator.highlightArgb);
        }
      },
    );

    test(
      'non-focused points keep their base hue with reduced brightness/saturation; ALL stay opaque',
      () {
        for (final base in samples) {
          final dim = FocusColorModulator.apply(base, focused: false);
          expect(_a(dim), 0xFF, reason: 'alpha stays opaque');
          // Dimmer overall...
          expect(
            _luma(dim),
            lessThan(_luma(base)),
            reason: 'non-focused colour must be dimmer than base',
          );
          // ...but the hue is retained (not greyed out): hue shift is tiny and
          // saturation stays close to the base saturation.
          final hb = _hsv(base);
          final hd = _hsv(dim);
          expect(
            _hueDiff(hb.hue, hd.hue),
            lessThan(2.0),
            reason: 'non-focused hue must be retained for base $base',
          );
          expect(
            hd.saturation,
            greaterThan(hb.saturation * 0.9),
            reason: 'non-focused colour keeps its chroma (not grey) for $base',
          );
          // Explicit formula: HSV-ish brightness ×0.42, saturation ×0.92 around
          // luminance, rounded per channel.
          final lum = _luma(base);
          int ch(int v) =>
              ((lum + (v - lum) * FocusColorModulator.dimSaturation) *
                      FocusColorModulator.dimBrightness)
                  .round()
                  .clamp(0, 255);
          final expected =
              0xFF000000 |
              (ch(_r(base)) << 16) |
              (ch(_g(base)) << 8) |
              ch(_b(base));
          expect(
            _u32(dim),
            expected,
            reason: 'dim formula must be deterministic for base $base',
          );
        }
        expect(FocusColorModulator.dimBrightness, 0.42);
        expect(FocusColorModulator.dimSaturation, 0.92);
        // A neutral base cannot gain a hue; it simply dims (opaque grey).
        final dimWhite = FocusColorModulator.apply(0xFFFFFFFF, focused: false);
        expect(_a(dimWhite), 0xFF);
        expect(_r(dimWhite), lessThan(200));
        expect(_r(dimWhite), _g(dimWhite));
        expect(_g(dimWhite), _b(dimWhite));
        // Black stays opaque (never transparent).
        expect(_a(FocusColorModulator.apply(0xFF000000, focused: false)), 0xFF);
      },
    );

    test(
      'Focus sphere membership: world-space fixed radius, boundary inclusive, default 1.2 m',
      () {
        expect(kViewerFocusDefaultRadiusMeters, 1.2);
        // Default state itself carries the 1.2 m radius.
        final defaults = ViewerFocusState(
          enabled: true,
          centerViewer: vm.Vector3(1, 2, 3),
        );
        expect(defaults.radiusMeters, 1.2);
        expect(
          defaults.contains(vm.Vector3(2.2, 2, 3)),
          isTrue,
        ); // boundary 1.2
        expect(defaults.contains(vm.Vector3(2.21, 2, 3)), isFalse);
        // New default is wider than the old 0.6 m: 0.9 m is inside now.
        expect(defaults.contains(vm.Vector3(1.9, 2, 3)), isTrue);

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

        final wider = focus.copyWith(radiusMeters: 1.2);
        expect(wider.contains(vm.Vector3(1.6, 2, 3)), isTrue);
        expect(wider.contains(vm.Vector3(2.2, 2, 3)), isTrue); // boundary 1.2
        expect(wider.contains(vm.Vector3(2.21, 2, 3)), isFalse);

        // Fixed in world/viewer space: changing camera does not change it.
        final moved = focus.copyWith(enabled: true);
        expect(moved.centerViewer, focus.centerViewer);
      },
    );
  });

  group('viewerLegendFor — 0.26 distance legend', () {
    test(
      'distance legend text/labels/colours describe the new yellow→blue→light-blue ramp',
      () {
        final legend = viewerLegendFor(
          mode: ViewerColorMode.distance,
          minDistance: 1.41,
          maxDistance: 12.82,
          zMin: -1,
          zMax: 4.5,
        );
        expect(legend.text, '距离着色 · 近亮黄 → 蓝 → 远浅蓝');
        expect(legend.lowLabel, '近');
        expect(legend.highLabel, '远');
        expect(legend.colors, CameraDistanceColors.legendArgb);
        // No old rainbow / grey / dark-blue legend remains.
        expect(legend.colors, isNot(contains(0xFF0B1F5C)));
        expect(legend.colors.first, CameraDistanceColors.nearArgb);
        expect(legend.colors.last, CameraDistanceColors.farArgb);
        expect(legend.text, isNot(contains('相机距离')));
        expect(legend.text, isNot(contains('~')));
      },
    );

    test('height and flat legends are unchanged', () {
      final height = viewerLegendFor(
        mode: ViewerColorMode.height,
        minDistance: 0,
        maxDistance: 1,
        zMin: -1,
        zMax: 4.5,
      );
      expect(height.text, 'Z 高度 · -1.00 ~ 4.50 m');
      expect(height.colors, kHeightLegendColors);
      final flat = viewerLegendFor(
        mode: ViewerColorMode.flat,
        minDistance: 0,
        maxDistance: 1,
        zMin: 0,
        zMax: 1,
      );
      expect(flat.text, '单色 · #FFFFFF');
    });
  });

  // Phase 0.5: the optimized at() removed the per-call _rgb() List<int>
  // allocations. This reference keeps the exact legacy list-based formula and
  // asserts bit-identical ARGB for the stops, boundaries and 10k samples.
  test(
    'Phase 0.5 at() is bit-identical to the legacy _rgb list-based formula',
    () {
      const stopT = <double>[0.0, 0.22, 0.50, 0.78, 1.0];
      const stopArgb = <int>[
        CameraDistanceColors.nearArgb,
        CameraDistanceColors.cyanArgb,
        CameraDistanceColors.midArgb,
        CameraDistanceColors.lightMidArgb,
        CameraDistanceColors.farArgb,
      ];
      int lerp(int a, int b, double t) =>
          (a + (b - a) * t).round().clamp(0, 255);
      List<int> rgb(int argb) => <int>[
        (argb >> 16) & 0xFF,
        (argb >> 8) & 0xFF,
        argb & 0xFF,
      ];
      int legacyAt(double t) {
        final tt = t.isFinite ? t.clamp(0.0, 1.0) : 0.0;
        var i = 0;
        while (i < stopT.length - 2 && tt > stopT[i + 1]) {
          i++;
        }
        final t0 = stopT[i], t1 = stopT[i + 1];
        final u = t1 <= t0 ? 0.0 : ((tt - t0) / (t1 - t0)).clamp(0.0, 1.0);
        final a = rgb(stopArgb[i]);
        final b = rgb(stopArgb[i + 1]);
        final r = lerp(a[0], b[0], u);
        final g = lerp(a[1], b[1], u);
        final bl = lerp(a[2], b[2], u);
        return 0xFF000000 | (r << 16) | (g << 8) | bl;
      }

      final samples = <double>[
        ...stopT,
        for (final e in stopT) ...<double>[e - 1e-9, e + 1e-9],
        -5.0,
        -1e-9,
        -0.0,
        1.0000000001,
        2.0,
        1e9,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        for (var i = 0; i <= 10000; i++) i / 10000.0,
      ];
      for (final t in samples) {
        expect(
          CameraDistanceColors.at(t),
          legacyAt(t),
          reason: 'at($t) must stay bit-identical to the legacy formula',
        );
      }
    },
  );
}
