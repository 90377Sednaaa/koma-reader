/// Persistence boundary for tracker accounts and mappings.
///
/// [LocalTrackerRepository] persists tracker accounts and manga mappings
/// locally in SQLite ([KomaDatabase]) with broadcast streams for live UI
/// updates.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/koma_database.dart';
import 'tracker_models.dart';

abstract class TrackerRepository {
  Future<TrackerAccount?> loadAccount(String uid, String trackerId);

  Stream<TrackerAccount?> watchAccount(String uid, String trackerId);

  Future<void> saveAccount(String uid, TrackerAccount account);

  Future<void> deleteAccount(String uid, String trackerId);

  Stream<List<TrackerMangaMapping>> watchMappings(
      String uid, String trackerId);

  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId);

  Future<void> saveMapping(String uid, TrackerMangaMapping mapping);

  Future<void> deleteMapping(
      String uid, String trackerId, int trackerMangaId);
}

class LocalTrackerRepository implements TrackerRepository {
  LocalTrackerRepository({
    KomaDatabase? db,
    SharedPreferences? prefs,
  })  : _dbOverride = db,
        _prefsOverride = prefs;

  final KomaDatabase? _dbOverride;
  final SharedPreferences? _prefsOverride;

  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  final Map<String, StreamController<TrackerAccount?>> _accountControllers = {};
  final Map<String, StreamController<List<TrackerMangaMapping>>>
      _mappingsControllers = {};
  final Map<String, Future<void>> _writeTails = {};
  final Map<String, Map<String, TrackerMangaMapping>> _mappingsCache = {};

  /// Serializes read-modify-write mutations per tracker so parallel workers
  /// (e.g. ImportRunner) never drop sibling mappings on the shared JSON blob.
  Future<T> _serialized<T>(String trackerId, Future<T> Function() action) {
    final prev = _writeTails[trackerId] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = prev.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _writeTails[trackerId] = next;
    return completer.future;
  }

  static String _accountKey(String trackerId) => 'tracker_account_$trackerId';
  static String _mappingsKey(String trackerId) => 'tracker_mappings_$trackerId';

  static Object? _toEncodable(Object? obj) =>
      obj is DateTime ? obj.toIso8601String() : obj;

  StreamController<TrackerAccount?> _accountCtrl(String trackerId) =>
      _accountControllers.putIfAbsent(
        trackerId,
        () => StreamController<TrackerAccount?>.broadcast(),
      );

  StreamController<List<TrackerMangaMapping>> _mappingsCtrl(String trackerId) =>
      _mappingsControllers.putIfAbsent(
        trackerId,
        () => StreamController<List<TrackerMangaMapping>>.broadcast(),
      );

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async {
    final raw = await _db.readString(
      _accountKey(trackerId),
      legacyPrefs: _prefsOverride,
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return TrackerAccount.fromMap(decoded);
      }
    } catch (_) {}
    return null;
  }

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) async* {
    yield await loadAccount(uid, trackerId);
    await for (final value in _accountCtrl(trackerId).stream) {
      yield value;
    }
  }

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {
    final encoded = jsonEncode(account.toMap(), toEncodable: _toEncodable);
    await _db.writeString(
      _accountKey(account.trackerId),
      encoded,
      fallbackPrefs: _prefsOverride,
    );
    if (_accountControllers.containsKey(account.trackerId) &&
        !_accountControllers[account.trackerId]!.isClosed) {
      _accountControllers[account.trackerId]!.add(account);
    }
  }

  @override
  Future<void> deleteAccount(String uid, String trackerId) async {
    await _db.remove(_accountKey(trackerId), fallbackPrefs: _prefsOverride);
    if (_accountControllers.containsKey(trackerId) &&
        !_accountControllers[trackerId]!.isClosed) {
      _accountControllers[trackerId]!.add(null);
    }
  }

  Future<Map<String, TrackerMangaMapping>> _readMappingsMap(
      String trackerId) async {
    final cached = _mappingsCache[trackerId];
    if (cached != null) return Map<String, TrackerMangaMapping>.of(cached);
    final raw = await _db.readString(
      _mappingsKey(trackerId),
      legacyPrefs: _prefsOverride,
    );
    final result = <String, TrackerMangaMapping>{};
    if (raw == null || raw.isEmpty) {
      _mappingsCache[trackerId] = result;
      return Map<String, TrackerMangaMapping>.of(result);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        decoded.forEach((docId, value) {
          if (value is Map<String, dynamic>) {
            result[docId] = TrackerMangaMapping.fromMap(value);
          }
        });
      }
    } catch (_) {}
    _mappingsCache[trackerId] = result;
    return Map<String, TrackerMangaMapping>.of(result);
  }

  Future<void> _writeMappingsMap(
    String trackerId,
    Map<String, TrackerMangaMapping> mappings,
  ) async {
    final payload = {
      for (final entry in mappings.entries) entry.key: entry.value.toMap(),
    };
    final encoded = jsonEncode(payload, toEncodable: _toEncodable);
    await _db.writeString(
      _mappingsKey(trackerId),
      encoded,
      fallbackPrefs: _prefsOverride,
    );
    _mappingsCache[trackerId] = Map<String, TrackerMangaMapping>.of(mappings);
    if (_mappingsControllers.containsKey(trackerId) &&
        !_mappingsControllers[trackerId]!.isClosed) {
      _mappingsControllers[trackerId]!.add(mappings.values.toList(growable: false));
    }
  }

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
      String uid, String trackerId) async* {
    yield await fetchMappings(uid, trackerId);
    await for (final list in _mappingsCtrl(trackerId).stream) {
      yield list;
    }
  }

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId) async {
    final cached = _mappingsCache[trackerId];
    if (cached != null) {
      return cached.values.toList(growable: false);
    }
    final map = await _serialized(
      trackerId,
      () => _readMappingsMap(trackerId),
    );
    return map.values.toList(growable: false);
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) =>
      _serialized(mapping.tracker, () async {
        final map = await _readMappingsMap(mapping.tracker);
        map[mapping.documentId] = mapping;
        await _writeMappingsMap(mapping.tracker, map);
      });

  @override
  Future<void> deleteMapping(
      String uid, String trackerId, int trackerMangaId) =>
      _serialized(trackerId, () async {
        final map = await _readMappingsMap(trackerId);
        if (map.remove('$trackerId:$trackerMangaId') == null) return;
        await _writeMappingsMap(trackerId, map);
      });
}

/// Batched persistence helpers for [LocalTrackerRepository] so backup restores
/// and replace-mode wipes perform one SQLite write per tracker instead of
/// rewriting the entire JSON blob once per title.
extension LocalTrackerRepositoryBatch on LocalTrackerRepository {
  Future<void> saveMappingsBatch(
    String uid,
    List<TrackerMangaMapping> mappings,
  ) async {
    if (mappings.isEmpty) return;
    final byTracker = <String, List<TrackerMangaMapping>>{};
    for (final m in mappings) {
      byTracker.putIfAbsent(m.tracker, () => []).add(m);
    }
    for (final entry in byTracker.entries) {
      await _serialized(entry.key, () async {
        final map = await _readMappingsMap(entry.key);
        for (final m in entry.value) {
          map[m.documentId] = m;
        }
        await _writeMappingsMap(entry.key, map);
      });
    }
  }

  Future<void> clearMappingsForTracker(String uid, String trackerId) =>
      _serialized(trackerId, () async {
        await _writeMappingsMap(trackerId, const {});
      });
}
