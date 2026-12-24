import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/models/visual_settings.dart';

void main() {
  group('VisualSettings', () {
    test('defaults mirror the contract example exactly', () {
      const s = VisualSettings.defaults;
      expect(s.toJson(), <String, dynamic>{
        'visible': true,
        'grid': true,
        'axes': true,
        'legend': true,
        'autoRange': true,
        'invert': false,
        'clip': false,
        'orthographic': false,
        'trajectory': true,
        'trajectoryMarkers': true,
        'trajectoryColor': 4294953822,
        'trajectoryWidth': 3.0,
        'mode': 0,
        'palette': 0,
        'shape': 0,
        'background': 0,
        'view': 0,
        'budget': 0,
        'flatColor': 4284741316,
        'pointSize': 3.0,
        'alpha': 1.0,
        'min': -2.0,
        'max': 6.0,
        'clipMin': -2.0,
        'clipMax': 6.0,
        'gridStep': 1.0,
        'gridZ': 0.0,
      });
    });

    test('serialises exactly the 27 contract keys', () {
      expect(VisualSettings.defaults.toJson().keys.toSet(), <String>{
        'visible',
        'grid',
        'axes',
        'legend',
        'autoRange',
        'invert',
        'clip',
        'orthographic',
        'trajectory',
        'trajectoryMarkers',
        'trajectoryColor',
        'trajectoryWidth',
        'mode',
        'palette',
        'shape',
        'background',
        'view',
        'budget',
        'flatColor',
        'pointSize',
        'alpha',
        'min',
        'max',
        'clipMin',
        'clipMax',
        'gridStep',
        'gridZ',
      });
      expect(VisualSettings.defaults.toJson(), hasLength(27));
    });

    test('round-trips every key unchanged', () {
      const custom = VisualSettings(
        visible: false,
        grid: false,
        axes: false,
        legend: false,
        autoRange: false,
        invert: true,
        clip: true,
        orthographic: true,
        trajectory: false,
        trajectoryMarkers: false,
        trajectoryColor: 0xFFFF0000,
        trajectoryWidth: 5.5,
        mode: ColorMode.intensity,
        palette: ColorPalette.rainbow,
        shape: PointShape.square,
        background: SceneBackground.light,
        view: CameraView.side,
        budget: 500000,
        flatColor: 0xFF112233,
        pointSize: 7.0,
        alpha: 0.35,
        min: 0.0,
        max: 255.0,
        clipMin: -1.5,
        clipMax: 12.25,
        gridStep: 5.0,
        gridZ: -0.5,
      );
      final encoded = custom.toJson();
      final decoded = VisualSettings.fromJson(encoded);
      expect(decoded, custom);
      expect(decoded.toJson(), encoded);
      expect(decoded.mode, ColorMode.intensity);
      expect(decoded.palette, ColorPalette.rainbow);
      expect(decoded.shape, PointShape.square);
      expect(decoded.background, SceneBackground.light);
      expect(decoded.view, CameraView.side);
      expect(decoded.budget, 500000);
    });

    test('missing or malformed fields fall back to defaults', () {
      final s = VisualSettings.fromJson(<String, dynamic>{
        'visible': 'definitely',
        'mode': 99,
        'palette': -3,
        'shape': 'x',
        'background': 42,
        'view': null,
        'budget': 12345,
        'pointSize': 'NaN',
        'alpha': 0.5,
        'min': 'oops',
        'gridStep': 0,
        'legend': 0,
      });
      expect(s.visible, isTrue);
      expect(s.mode, ColorMode.zHeight);
      expect(s.palette, ColorPalette.tealOrange);
      expect(s.shape, PointShape.circle);
      expect(s.background, SceneBackground.deepBlue);
      expect(s.view, CameraView.free);
      expect(s.budget, 0);
      expect(s.pointSize, 3.0);
      expect(s.alpha, 0.5);
      expect(s.min, -2.0);
      expect(s.gridStep, 0.0);
      expect(s.legend, isFalse);
    });

    test('null / non-map input yields contract defaults', () {
      expect(VisualSettings.fromJson(null), VisualSettings.defaults);
      expect(VisualSettings.fromJson('nope'), VisualSettings.defaults);
      expect(VisualSettings.fromJson(<int>[1, 2, 3]), VisualSettings.defaults);
      expect(
        VisualSettings.fromJson(<String, dynamic>{}),
        VisualSettings.defaults,
      );
    });

    test('accepts numeric strings and 0/1 booleans', () {
      final s = VisualSettings.fromJson(<String, dynamic>{
        'mode': '1',
        'palette': 2,
        'shape': 1,
        'background': '3',
        'view': 2,
        'budget': '1000000',
        'pointSize': '5',
        'alpha': '0.25',
        'invert': 1,
        'clip': 'true',
        'gridStep': '2',
        'gridZ': '-1.25',
      });
      expect(s.mode, ColorMode.intensity);
      expect(s.palette, ColorPalette.grayscale);
      expect(s.shape, PointShape.square);
      expect(s.background, SceneBackground.light);
      expect(s.view, CameraView.front);
      expect(s.budget, 1000000);
      expect(s.pointSize, 5.0);
      expect(s.alpha, 0.25);
      expect(s.invert, isTrue);
      expect(s.clip, isTrue);
      expect(s.gridStep, 2.0);
      expect(s.gridZ, -1.25);
    });

    test('copyWith replaces only the requested fields', () {
      const base = VisualSettings.defaults;
      final next = base.copyWith(
        visible: false,
        palette: ColorPalette.rainbow,
        pointSize: 8.5,
        view: CameraView.top,
        clipMin: -4,
        gridZ: 1.5,
      );
      expect(next.visible, isFalse);
      expect(next.palette, ColorPalette.rainbow);
      expect(next.pointSize, 8.5);
      expect(next.view, CameraView.top);
      expect(next.clipMin, -4.0);
      expect(next.gridZ, 1.5);
      // Untouched fields keep their values.
      expect(next.grid, base.grid);
      expect(next.legend, base.legend);
      expect(next.mode, base.mode);
      expect(next.alpha, base.alpha);
      expect(next.budget, base.budget);
      expect(next.trajectoryColor, base.trajectoryColor);
      expect(next, isNot(base));
      expect(base.copyWith(), base);
    });

    test('flatColorHex renders six uppercase hex digits', () {
      expect(VisualSettings.defaults.flatColorHex, '#63F6C4');
      expect(
        VisualSettings.defaults.copyWith(flatColor: 0xFF0000AA).flatColorHex,
        '#0000AA',
      );
    });

    test('uses value equality and hash codes', () {
      final a = VisualSettings.defaults.copyWith(pointSize: 6);
      final b = VisualSettings.fromJson(a.toJson());
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == a.copyWith(pointSize: 7), isFalse);
    });
  });

  group('labels and option tables', () {
    test('RenderBudget exposes the exact contract values and labels', () {
      expect(RenderBudget.values, <int>[
        25000,
        50000,
        100000,
        500000,
        1000000,
        2000000,
        5000000,
        0,
      ]);
      expect(RenderBudget.labelFor(25000), '2.5 万点');
      expect(RenderBudget.labelFor(50000), '5 万点');
      expect(RenderBudget.labelFor(100000), '10 万点');
      expect(RenderBudget.labelFor(500000), '50 万点');
      expect(RenderBudget.labelFor(1000000), '100 万点');
      expect(RenderBudget.labelFor(2000000), '200 万点');
      expect(RenderBudget.labelFor(5000000), '500 万点');
      expect(RenderBudget.labelFor(0), '全部');
      expect(
        RenderBudget.values.every(RenderBudget.labels.containsKey),
        isTrue,
      );
      expect(RenderBudget.normalize(25000), 25000);
      expect(RenderBudget.normalize('5000000'), 5000000);
      expect(RenderBudget.normalize(12345), 0);
      expect(RenderBudget.normalize(null), 0);
    });

    test('enum labels match the bridge contract', () {
      expect(ColorMode.values.map((m) => m.label).toList(), <String>[
        'Z 高度',
        '反射强度',
        '单色',
        'X 坐标',
        'Y 坐标',
      ]);
      expect(ColorMode.values.map((m) => m.wireValue).toList(), <int>[
        0,
        1,
        2,
        3,
        4,
      ]);
      expect(ColorPalette.values.map((p) => p.label).toList(), <String>[
        '青橙',
        '彩虹',
        '灰度',
      ]);
      expect(PointShape.values.map((s) => s.label).toList(), <String>[
        '圆点',
        '方点',
      ]);
      expect(SceneBackground.values.map((b) => b.label).toList(), <String>[
        '深蓝',
        '深灰',
        '纯黑',
        '浅色',
      ]);
      expect(CameraView.values.map((v) => v.label).toList(), <String>[
        '自由',
        '俯视',
        '正视',
        '侧视',
      ]);
      expect(CameraView.top.wireValue, 1);
      expect(SceneBackground.light.isLight, isTrue);
      expect(SceneBackground.deepBlue.isLight, isFalse);
      expect(SceneBackground.light.previewColor, 0xFFE9EEF2);
    });

    test('unknown enum wire values fall back to the first option', () {
      expect(ColorMode.fromWire(null), ColorMode.zHeight);
      expect(ColorMode.fromWire(99), ColorMode.zHeight);
      expect(ColorPalette.fromWire(-1), ColorPalette.tealOrange);
      expect(PointShape.fromWire('7'), PointShape.circle);
      expect(SceneBackground.fromWire('bad'), SceneBackground.deepBlue);
      expect(CameraView.fromWire(3), CameraView.side);
    });

    test('grid steps use the expected values and labels', () {
      expect(GridSteps.values, <double>[0.5, 1, 2, 5, 10]);
      expect(GridSteps.labelFor(0.5), '0.5 m');
      expect(GridSteps.labelFor(1), '1 m');
      expect(GridSteps.labelFor(10), '10 m');
    });
  });
}
