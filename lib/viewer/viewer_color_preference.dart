import 'package:shared_preferences/shared_preferences.dart';

import 'viewer_settings.dart';

/// Persists the user's selected colour mode (0.25: the new `相机距离` mode is a
/// separate option; switching to it is a deliberate user choice and is saved
/// across sessions / live & post viewers).
///
/// All storage failures are swallowed: a missing plugin (unit tests) or a
/// storage error must never break the viewer; the in-memory mode still applies.
class ViewerColorPreference {
  const ViewerColorPreference();

  static const String storageKey = 'viewer_color_mode';

  Future<ViewerColorMode?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(storageKey);
      if (name == null || name.isEmpty) return null;
      for (final mode in ViewerColorMode.values) {
        if (mode.name == name) return mode;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(ViewerColorMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKey, mode.name);
    } catch (_) {
      // Best-effort preference; never fail the viewer.
    }
  }
}
