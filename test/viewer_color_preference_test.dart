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
    'viewer_color_mode preference round-trips valid modes and ignores invalid/absent',
    () async {
      const pref = ViewerColorPreference();
      expect(await pref.load(), isNull);
      await pref.save(ViewerColorMode.cameraDistance);
      expect(await pref.load(), ViewerColorMode.cameraDistance);
      await pref.save(ViewerColorMode.height);
      expect(await pref.load(), ViewerColorMode.height);
      // Corrupt / unknown stored value → null (caller keeps default).
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ViewerColorPreference.storageKey, 'not_a_mode');
      expect(await pref.load(), isNull);
    },
  );

  test(
    'default colour mode stays 距离着色; choosing 相机距离 is saved and restored by a new viewer controller; can switch back',
    () async {
      final c1 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c1.dispose);
      await _settle();
      expect(
        c1.settings.colorMode,
        ViewerColorMode.distance,
        reason: 'new mode must not change the default display setting',
      );
      c1.setColorMode(ViewerColorMode.cameraDistance);
      expect(c1.settings.colorMode, ViewerColorMode.cameraDistance);
      await _settle();

      final c2 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c2.dispose);
      await _settle();
      expect(
        c2.settings.colorMode,
        ViewerColorMode.cameraDistance,
        reason: 'user-selected mode is remembered across controllers',
      );
      // Switching to another mode also persists.
      c2.setColorMode(ViewerColorMode.height);
      await _settle();
      final c3 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c3.dispose);
      await _settle();
      expect(c3.settings.colorMode, ViewerColorMode.height);
      // Back to camera distance.
      c3.setColorMode(ViewerColorMode.cameraDistance);
      await _settle();
      final c4 = PointCloudViewerController(parser: FakePcdParser());
      addTearDown(c4.dispose);
      await _settle();
      expect(c4.settings.colorMode, ViewerColorMode.cameraDistance);
    },
  );

  test(
    'an explicit non-default initial ViewerSettings is not overridden by a saved preference',
    () async {
      const pref = ViewerColorPreference();
      await pref.save(ViewerColorMode.cameraDistance);
      final c = PointCloudViewerController(
        parser: FakePcdParser(),
        settings: ViewerSettings.defaults.copyWith(
          colorMode: ViewerColorMode.flat,
        ),
      );
      addTearDown(c.dispose);
      await _settle();
      expect(
        c.settings.colorMode,
        ViewerColorMode.flat,
        reason: 'explicit constructor/custom host setting wins over saved pref',
      );
    },
  );

  test('restoreDefaults resets to 距离着色 and persists that default', () async {
    final c = PointCloudViewerController(parser: FakePcdParser());
    addTearDown(c.dispose);
    await _settle();
    c.setColorMode(ViewerColorMode.cameraDistance);
    await _settle();
    await c.restoreDefaults();
    await _settle();
    expect(c.settings.colorMode, ViewerColorMode.distance);
    const pref = ViewerColorPreference();
    expect(await pref.load(), ViewerColorMode.distance);
  });
}
