import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_android/shared_preferences_android.dart';

/// Tiny async key/value store for analytics state (ids, consent, offline queue).
abstract class AnalyticsStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

class MemoryAnalyticsStore implements AnalyticsStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> remove(String key) async => data.remove(key);
}

/// Backed by shared_preferences. On Android it uses its own file
/// (`v2_analytics.xml`) that is excluded from Auto Backup, so a reinstall (or a
/// restore to a new phone) starts with a fresh install_id.
class PrefsAnalyticsStore implements AnalyticsStore {
  PrefsAnalyticsStore()
    : _prefs = SharedPreferencesAsync(
        options: const SharedPreferencesAsyncAndroidOptions(
          backend: SharedPreferencesAndroidBackendLibrary.SharedPreferences,
          originalSharedPreferencesOptions:
              AndroidSharedPreferencesStoreOptions(fileName: 'v2_analytics'),
        ),
      );

  final SharedPreferencesAsync _prefs;
  static const _p = 'v2a.';

  @override
  Future<String?> read(String key) async {
    try {
      return await _prefs.getString('$_p$key');
    } catch (e) {
      if (kDebugMode) debugPrint('[analytics] store read failed: $e');
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _prefs.setString('$_p$key', value);
    } catch (e) {
      if (kDebugMode) debugPrint('[analytics] store write failed: $e');
    }
  }

  @override
  Future<void> remove(String key) async {
    try {
      await _prefs.remove('$_p$key');
    } catch (_) {}
  }
}
