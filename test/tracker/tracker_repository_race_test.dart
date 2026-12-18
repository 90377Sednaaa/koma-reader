import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DelayedKomaDatabase extends KomaDatabase {
  final Map<String, String> storage = {};
  Completer<void>? readGate;
  Completer<void>? readStarted;

  @override
  Future<String?> readString(
    String key, {
    SharedPreferences? legacyPrefs,
    String? legacyKey,
  }) async {
    readStarted?.complete();
    final gate = readGate;
    if (gate != null) {
      readGate = null;
      await gate.future;
    }
    return storage[key];
  }

  @override
  Future<void> writeString(
    String key,
    String value, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    storage[key] = value;
  }

  @override
  Future<void> remove(
    String key, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    storage.remove(key);
  }
}

TrackerMangaMapping _mapping(int id, String key) => TrackerMangaMapping(
      tracker: 'anilist',
      trackerMangaId: id,
      bookmarkKey: key,
      sourceId: 'local',
      titleSnapshot: 'Title $id',
      progress: 1,
      statusRaw: 'CURRENT',
      remoteUpdatedAt: DateTime.utc(2026, 12, 1),
    );

void main() {
  test('cold fetchMappings does not overwrite concurrent saveMapping cache',
      () async {
    final db = _DelayedKomaDatabase();
    final existing = _mapping(1, 'k1');
    db.storage['tracker_mappings_anilist'] = jsonEncode(
      {existing.documentId: existing.toMap()},
      toEncodable: (obj) => obj is DateTime ? obj.toIso8601String() : obj,
    );
    final repo = LocalTrackerRepository(db: db);

    final readGate = Completer<void>();
    db.readStarted = Completer<void>();
    db.readGate = readGate;

    final fetchFuture = repo.fetchMappings('local', 'anilist');
    await db.readStarted!.future;

    final saveFuture = repo.saveMapping('local', _mapping(2, 'k2'));
    readGate.complete();

    await Future.wait([fetchFuture, saveFuture]);
    // A subsequent save must still see both mappings (no stale cache rollback).
    await repo.saveMapping('local', _mapping(3, 'k3'));

    final all = await repo.fetchMappings('local', 'anilist');
    expect(all.map((m) => m.trackerMangaId).toSet(), {1, 2, 3});
  });
}
