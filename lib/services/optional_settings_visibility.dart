import 'package:shared_preferences/shared_preferences.dart';

abstract final class OptionalSettingsVisibility {
  static const preferenceKey = 'optional_settings_visible';

  // Read legacy backups and preserve the previous log-cleanup default.
  static bool read(SharedPreferences prefs) =>
      prefs.getBool(preferenceKey) ?? false;
}
