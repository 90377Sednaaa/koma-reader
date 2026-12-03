import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/read_event_store.dart';

void main() {
  sqfliteFfiInit();

  late KomaDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: inMemoryDatabasePath,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('migrates legacy SharedPreferences payload into SQLite and removes legacy key',
      () async {
    SharedPreferences.setMockInitialValues({
      ReadEventStore.storageKey: jsonEncode([
        {
          'ts': '2026-01-15T10:00:00.000Z',
          'k': 'wc:berserk',
          'c': 'ch-1',
        },
      ]),
    });
    final prefs = await SharedPreferences.getInstance();

    final store = ReadEventStore(prefs: prefs, db: db);
    await store.load();

    expect(store.entries.length, 1);
    expect(store.entries.first.bookmarkKey, 'wc:berserk');
    expect(db.isOpen, isTrue);
    // Legacy bulky JSON key was removed from SharedPreferences after migration.
    expect(prefs.getString(ReadEventStore.storageKey), isNull);

    // Subsequent writes land in SQLite, not SharedPreferences.
    await store.record(DateTime.utc(2026, 2, 1), 'wc:berserk', 'ch-2');
    expect(prefs.getString(ReadEventStore.storageKey), isNull);

    final reloaded = ReadEventStore(db: db);
    await reloaded.load();
    expect(reloaded.entries.length, 2);
  });

  test('DownloadStore, LocalProgressStore, and BookmarkStore persist via SQLite',
      () async {
    final dl = DownloadStore(db: db);
    await dl.recordTitle(
      'mihon_1:op',
      title: 'One Piece',
      coverUrl: '',
      sourceId: 'mihon_1',
      sourceKey: 'op',
    );
    await dl.recordChapter(
      'mihon_1:op',
      'ch-100',
      label: 'Ch. 100',
      number: 100,
      pages: const ['https://cdn.example/1.jpg'],
      bytes: 2048,
    );
    final dlReloaded = DownloadStore(db: db);
    await dlReloaded.load();
    expect(dlReloaded.isDownloaded('mihon_1:op', 'ch-100'), isTrue);

    final local = LocalProgressStore(db: db);
    final bookmark = Bookmark(
      key: 'mihon_1:op',
      malId: 13,
      title: 'One Piece',
      coverUrl: '',
      sourceId: 'mihon_1',
      sourceKey: 'op',
      lastChapterId: 'ch-100',
      updatedAt: DateTime.utc(2026, 3, 1),
    );
    await local.upsert(bookmark);
    final localReloaded = LocalProgressStore(db: db);
    await localReloaded.load();
    expect(localReloaded.get('mihon_1:op')?.lastChapterId, 'ch-100');

    final store = BookmarkStore(db: db);
    await store.upsertBookmark(bookmark);
    final storeReloaded = BookmarkStore(db: db);
    final loaded = await storeReloaded.loadBookmarks();
    expect(loaded.length, 1);
    expect(loaded.first.key, 'mihon_1:op');
  });
}
