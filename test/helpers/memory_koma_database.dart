import 'package:koma/services/koma_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory stand-in for [KomaDatabase] so store tests need neither sqflite
/// nor a temp file.
///
/// Only the string KV surface is overridden - that is the whole API the
/// caches use. [writes] counts persisted writes so a test can assert that a
/// read path did not silently re-persist.
class MemoryKomaDatabase extends KomaDatabase {
  final Map<String, String> rows = {};
  int writes = 0;

  @override
  Future<String?> readString(
    String key, {
    SharedPreferences? legacyPrefs,
    String? legacyKey,
  }) async =>
      rows[key];

  @override
  Future<void> writeString(
    String key,
    String value, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    rows[key] = value;
    writes++;
  }

  @override
  Future<void> remove(
    String key, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    rows.remove(key);
  }
}
