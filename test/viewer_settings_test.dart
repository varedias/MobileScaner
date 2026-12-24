import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';

void main() {
  group('ViewerSettings defaults & copyWith', () {
    test(
      'Capture defaults: 1.2 px, distance colouring, pure black, axes + trajectory on, standard voxel density',
      () {
        const s = ViewerSettings.defaults;
        expect(s.pointWidth, 1.2);
        expect(s.colorMode, ViewerColorMode.distance);
        expect(s.background, ViewerBackground.black);
        expect(s.showAxes, isTrue);
        expect(s.showTrajectory, isTrue);
        expect(s.density, ViewerDensity.standard);
        expect(kViewerDefaultDensity, ViewerDensity.standard);
        expect(kViewerDefaultPointWidth, 1.2);
        // Density is spatial (voxel spacing, metres) — never a point-count cap.
        expect(ViewerDensity.sparse.voxelMeters, 0.40);
        expect(ViewerDensity.standard.voxelMeters, 0.25);
        expect(ViewerDensity.dense.voxelMeters, 0.15);
        expect(ViewerDensity.ultra.voxelMeters, 0.08);
        expect(ViewerDensity.values, <ViewerDensity>[
          ViewerDensity.sparse,
          ViewerDensity.standard,
          ViewerDensity.dense,
          ViewerDensity.ultra,
        ]);
        expect(kViewerSnapshotInterval, const Duration(milliseconds: 2000));
        expect(kViewerSnapshotFileName, 'pointtrail_viewer_snapshot.pcd');
        expect(ViewerBackground.black.colorValue, 0xFF000000);
        expect(ViewerBackground.deepBlue.colorValue, 0xFF060B12);
      },
    );

    test(
      'copyWith snaps point width to 0.1 steps; copies density & trajectory',
      () {
        const s = ViewerSettings.defaults;
        expect(s.copyWith(pointWidth: 2.34).pointWidth, 2.3);
        expect(s.copyWith(pointWidth: 4.96).pointWidth, 5.0);
        expect(s.copyWith(pointWidth: 0.2).pointWidth, 1.0);
        expect(s.copyWith(pointWidth: double.nan).pointWidth, 1.2);
        expect(
          s.copyWith(density: ViewerDensity.sparse).density,
          ViewerDensity.sparse,
        );
        expect(s.copyWith(showTrajectory: false).showTrajectory, isFalse);

        final custom = s.copyWith(
          pointWidth: 3.0,
          colorMode: ViewerColorMode.height,
          background: ViewerBackground.deepBlue,
          showAxes: false,
          showTrajectory: false,
          density: ViewerDensity.ultra,
        );
        expect(custom.pointWidth, 3.0);
        expect(custom.colorMode, ViewerColorMode.height);
        expect(custom.background, ViewerBackground.deepBlue);
        expect(custom.showAxes, isFalse);
        expect(custom.showTrajectory, isFalse);
        expect(custom.density, ViewerDensity.ultra);
        expect(custom, isNot(s));
        expect(custom, custom.copyWith());
        expect(custom.hashCode, custom.copyWith().hashCode);
        expect(const ViewerSettings().toString(), contains('width: 1.2'));
        expect(custom.toString(), contains('density: ultra'));
        expect(custom.toString(), contains('trajectory: false'));
      },
    );

    test('snap point-width helper', () {
      expect(snapViewerPointWidth(1.0), 1.0);
      expect(snapViewerPointWidth(1.25), 1.3);
      expect(snapViewerPointWidth(5.0), 5.0);
      expect(snapViewerPointWidth(9.0), 5.0);
    });

    test('enum labels', () {
      expect(ViewerColorMode.distance.label, '距离着色');
      expect(ViewerColorMode.height.label, '高度着色');
      expect(ViewerColorMode.flat.label, '单色');
      expect(ViewerBackground.black.label, '纯黑');
      expect(ViewerBackground.deepBlue.label, '深蓝');
      expect(ViewerDensity.sparse.chipLabel, '稀疏 0.40m');
      expect(ViewerDensity.standard.chipLabel, '标准 0.25m');
      expect(ViewerDensity.dense.chipLabel, '密集 0.15m');
      expect(ViewerDensity.ultra.chipLabel, '超密 0.08m');
    });
  });

  group('colour mapping (Capture maths)', () {
    test('distance colour is HSV hue 240→0 at full saturation/value', () {
      expect(
        viewerDistanceColor(0.0),
        const HSVColor.fromAHSV(1, 240, 1, 1).toColor(),
      );
      expect(
        viewerDistanceColor(1.0),
        const HSVColor.fromAHSV(1, 0, 1, 1).toColor(),
      );
      expect(
        viewerDistanceColor(0.25),
        const HSVColor.fromAHSV(1, 180, 1, 1).toColor(),
      );
      expect(
        viewerDistanceColor(0.5),
        const HSVColor.fromAHSV(1, 120, 1, 1).toColor(),
      );
      expect(
        viewerDistanceColor(0.75),
        const HSVColor.fromAHSV(1, 60, 1, 1).toColor(),
      );
      // Near = pure blue-ish, far = pure red; clamped outside 0..1.
      expect(viewerDistanceColor(-3).b, 1.0);
      expect(viewerDistanceColor(9).r, 1.0);
      expect(viewerDistanceColor(0.0), isNot(viewerDistanceColor(1.0)));
      expect(viewerDistanceColor(0.5).g, 1.0);
    });

    test('height colour interpolates teal → orange', () {
      expect(viewerHeightColor(0.0), const Color(0xFF1FC7D9));
      expect(viewerHeightColor(1.0), const Color(0xFFFFA63B));
      expect(viewerHeightColor(-1.0), const Color(0xFF1FC7D9));
      expect(viewerHeightColor(2.0), const Color(0xFFFFA63B));
      final mid = viewerHeightColor(0.5);
      expect(mid, isNot(viewerHeightColor(0.0)));
      expect(mid, isNot(viewerHeightColor(1.0)));
    });
  });

  group('viewer legend', () {
    test(
      'distance: text + Capture blue→cyan→green→yellow→red gradient + near/far labels',
      () {
        final legend = viewerLegendFor(
          mode: ViewerColorMode.distance,
          minDistance: 0.0,
          maxDistance: 37.912,
          zMin: -4.46,
          zMax: 37.91,
        );
        expect(legend.text, '距离着色 · 0.00 ~ 37.91 m');
        expect(legend.colors, <int>[
          0xFF2196F3,
          0xFF00BCD4,
          0xFF4CAF50,
          0xFFFFEB3B,
          0xFFF44336,
        ]);
        expect(legend.lowLabel, '近 0.00 m');
        expect(legend.highLabel, '远 37.91 m');
      },
    );

    test('height: Z height text + teal→orange gradient, no end labels', () {
      final legend = viewerLegendFor(
        mode: ViewerColorMode.height,
        minDistance: 1.0,
        maxDistance: 9.0,
        zMin: -4.46,
        zMax: 37.91,
      );
      expect(legend.text, 'Z 高度 · -4.46 ~ 37.91 m');
      expect(legend.colors, <int>[0xFF1FC7D9, 0xFFFFA63B]);
      expect(legend.lowLabel, isNull);
      expect(legend.highLabel, isNull);
    });

    test('flat: solid white legend', () {
      final legend = viewerLegendFor(
        mode: ViewerColorMode.flat,
        minDistance: 0,
        maxDistance: 1,
        zMin: 0,
        zMax: 1,
      );
      expect(legend.text, '单色 · #FFFFFF');
      expect(legend.colors, <int>[0xFFFFFFFF, 0xFFFFFFFF]);
      expect(
        legend,
        viewerLegendFor(
          mode: ViewerColorMode.flat,
          minDistance: 5,
          maxDistance: 99,
          zMin: -5,
          zMax: 99,
        ),
      );
      expect(
        legend,
        isNot(
          viewerLegendFor(
            mode: ViewerColorMode.distance,
            minDistance: 0,
            maxDistance: 1,
            zMin: 0,
            zMax: 1,
          ),
        ),
      );
    });
  });
}
