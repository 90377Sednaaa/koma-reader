/// On-device storage for tracker access tokens.
///
/// Tokens are secrets: they go through flutter_secure_storage
/// (Android Keystore-backed encryption), never SharedPreferences and never
/// Firestore. The read/write/delete seams exist so tests can substitute an
/// in-memory backend without touching platform channels.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TrackerTokenStore {
  TrackerTokenStore({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String? value)? write,
    Future<void> Function(String key)? delete,
  })  : _read = read ?? _defaultRead,
        _write = write ?? _defaultWrite,
        _delete = delete ?? _defaultDelete;

  static const String _keyPrefix = 'tracker_token_';
  static const String _refreshPrefix = 'tracker_refresh_';
  static const String _aniListId = 'anilist';

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String? value) _write;
  final Future<void> Function(String key) _delete;

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Future<String?> _defaultRead(String key) => _storage.read(key: key);

  static Future<void> _defaultWrite(String key, String? value) =>
      value == null ? _storage.delete(key: key) : _storage.write(key: key, value: value);

  static Future<void> _defaultDelete(String key) => _storage.delete(key: key);

  static String _keyFor(String trackerId) => '$_keyPrefix$trackerId';
  static String _refreshKeyFor(String trackerId) => '$_refreshPrefix$trackerId';

  Future<String?> readToken(String trackerId) => _read(_keyFor(trackerId));

  Future<void> writeToken(String trackerId, String token) =>
      _write(_keyFor(trackerId), token);

  Future<void> deleteToken(String trackerId) => _delete(_keyFor(trackerId));

  Future<String?> readRefreshToken(String trackerId) =>
      _read(_refreshKeyFor(trackerId));

  Future<void> writeRefreshToken(String trackerId, String token) =>
      _write(_refreshKeyFor(trackerId), token);

  Future<void> deleteRefreshToken(String trackerId) =>
      _delete(_refreshKeyFor(trackerId));

  Future<void> clearTrackerTokens(String trackerId) async {
    await deleteToken(trackerId);
    await deleteRefreshToken(trackerId);
  }

  Future<String?> readAniListToken() => readToken(_aniListId);

  Future<void> writeAniListToken(String token) =>
      writeToken(_aniListId, token);

  Future<void> deleteAniListToken() => deleteToken(_aniListId);
}
