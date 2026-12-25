import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/point_cloud_viewer.dart';
import 'package:pointtrail_flutter/viewer/viewer_color_preference.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_pcd_parser.dart';

Future<void> _settle() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'viewer_color_mode preference round-trips the 0.26 modes and ignores invalid/absent values',
    () async {
      const pref = ViewerColorPreference();
      expect(await pref.load(), isNull);
      // 0.26: distance, height, flat — the separate 0.25 cameraDistance mode is
      // gone (distance itself is now the dynamic camera-distance ramp).
      expect(ViewerColorMode.values, <ViewerColorMode>[
        ViewerColorMode.distance,
        ViewerColorMode.height,
        ViewerColorMode.flat,
      ]);
      await pref.save(ViewerColorMode.distance);
      expect(await pref.load(), ViewerColorMode.distance);
      await pref.save(ViewerColorMode.height);
      expect(await pref.load(), ViewerColorMode.height);
      await pref.save(ViewerColorMode.flat);
      expect(await pref.load(), ViewerColorMode.flat);
      // Corrupt / unknown stored value → null (caller keeps default).
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ViewerColorPreference.storageKey, 'not_a_mode');
      expect(await pref.load(), isNull);
    },
  );

  test(
    'legacy 0.25 saved cameraDistance is ignored: preference loads null and a new controller falls back to 距离着色',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ViewerColorPreference.storageKey, 'cameraDistance');
      const pref = ViewerColorPreference();
      expect(
        await pref.load(),
        isNull,
        reason: 'the removed 0.25 mode name must not resolve to an enum value',
      );

      final c = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c.dispose);
      await _settle();
      expect(
        c.settings.colorMode,
        ViewerColorMode.distance,
        reason:
            'old cameraDistance data falls back to the redesigned distance mode',
      );
    },
  );

  test(
    'default colour mode stays 距离着色; choosing 高度着色/单色 is saved and restored by a new viewer controller; can switch back',
    () async {
      final c1 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c1.dispose);
      await _settle();
      expect(
        c1.settings.colorMode,
        ViewerColorMode.distance,
        reason: 'new mode must not change the default display setting',
      );
      c1.setColorMode(ViewerColorMode.height);
      expect(c1.settings.colorMode, ViewerColorMode.height);
      await _settle();

      final c2 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c2.dispose);
      await _settle();
      expect(
        c2.settings.colorMode,
        ViewerColorMode.height,
        reason: 'user-selected mode is remembered across controllers',
      );
      // Switching to another mode also persists.
      c2.setColorMode(ViewerColorMode.flat);
      await _settle();
      final c3 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c3.dispose);
      await _settle();
      expect(c3.settings.colorMode, ViewerColorMode.flat);
      // Back to distance.
      c3.setColorMode(ViewerColorMode.distance);
      await _settle();
      final c4 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c4.dispose);
      await _settle();
      expect(c4.settings.colorMode, ViewerColorMode.distance);
    },
  );

  test(
    'an explicit non-default initial ViewerSettings is not overridden by a saved preference; an untouched default does restore the saved choice',
    () async {
      const pref = ViewerColorPreference();
      await pref.save(ViewerColorMode.height);
      final explicit = PointCloudViewerController(
        parser: FakePcdParser(),
        settings: ViewerSettings.defaults.copyWith(
          colorMode: ViewerColorMode.flat,
        ),
      );
      addTearDown(explicit.dispose);
      await _settle();
      expect(
        explicit.settings.colorMode,
        ViewerColorMode.flat,
        reason: 'explicit constructor/custom host setting wins over saved pref',
      );

      final defaulted = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(defaulted.dispose);
      await _settle();
      expect(
        defaulted.settings.colorMode,
        ViewerColorMode.height,
        reason: 'untouched default picks up the saved height mode',
      );
    },
  );

  test('restoreDefaults resets to 距离着色 and persists that default', () async {
    final c = PointCloudViewerController(parser: FakePcdParser());
    addTearDown(c.dispose);
    await _settle();
    c.setColorMode(ViewerColorMode.flat);
    await _settle();
    expect(c.settings.colorMode, ViewerColorMode.flat);
    await c.restoreDefaults();
    await _settle();
    expect(c.settings.colorMode, ViewerColorMode.distance);
    const pref = ViewerColorPreference();
    expect(await pref.load(), ViewerColorMode.distance);

    // A new controller now sees the persisted distance default.
    final c2 = PointCloudViewerController(parser: FakePcdParser());
    addTearDown(c2.dispose);
    await _settle();
    expect(c2.settings.colorMode, ViewerColorMode.distance);
  });
}
