import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Thin key-value wrapper over SharedPreferences (localStorage on web,
/// NSUserDefaults on iOS, SharedPreferences on Android).
class LocalStorage {
  LocalStorage(this._prefs);
  final SharedPreferences _prefs;

  static Future<LocalStorage> open() async =>
      LocalStorage(await SharedPreferences.getInstance());

  /// Returns decoded JSON or null if missing/corrupt.
  Object? readJson(String key) {
    final s = _prefs.getString(key);
    if (s == null) return null;
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  Future<void> writeJson(String key, Object? value) =>
      _prefs.setString(key, jsonEncode(value));

  String? getString(String key) => _prefs.getString(key);
  Future<void> setString(String key, String v) => _prefs.setString(key, v);
  Future<void> remove(String key) => _prefs.remove(key);
}

/// Storage keys, scoped by profile and wallet.
class StorageKeys {
  static const session = 'v1:session.profile';
  static String rule(String profile, String wallet) =>
      'v1:$profile:rule:$wallet';
  static String checkpoint(String profile, String wallet) =>
      'v1:$profile:ckpt:$wallet';
  static String inbox(String profile) => 'v1:$profile:inbox';
}
