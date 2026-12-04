import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/read_event_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('DB v3 -> v4 upgrade backfills reading_events and downloads and deletes legacy kv_store blobs',
      () async {
    final tmp = await Directory.systemTemp.createTemp('koma_v4_upgrade_');
    addTearDown(() => tmp.delete(recursive: true));
    final dbPath = p.join(tmp.path, 'koma_v3.db');

    // 1. Create a v3 database with legacy reading_events and downloads blobs.
    final v3Db = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE kv_store (
              store_key TEXT PRIMARY KEY,
              payload TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE chapters (
              bookmark_key TEXT NOT NULL,
              chapter_id TEXT NOT NULL,
              name TEXT NOT NULL DEFAULT '',
              number REAL NOT NULL DEFAULT 0,
              scanlator TEXT,
              read INTEGER NOT NULL DEFAULT 0,
              bookmarked INTEGER NOT NULL DEFAULT 0,
              last_page_read INTEGER NOT NULL DEFAULT 0,
              source_order INTEGER NOT NULL DEFAULT 0,
              date_upload_ms INTEGER NOT NULL DEFAULT 0,
              last_read_ms INTEGER NOT NULL DEFAULT 0,
              read_duration_ms INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (bookmark_key, chapter_id)
            )
          ''');
          await db.execute('''
            CREATE TABLE bookmarks (
              key TEXT PRIMARY KEY,
              payload TEXT NOT NULL,
              updated_at_ms INTEGER NOT NULL DEFAULT 0
            )
          ''');
        },
      ),
    );

    final legacyEvents = jsonEncode([
      {
        'ts': '2026-01-10T10:00:00.000Z',
        'k': 'mihon_1:berserk',
        'c': 'ch_1',
      },
      {
        'ts': '2026-01-11T12:00:00.000Z',
        'k': 'mihon_1:berserk',
        'c': 'ch_2',
      },
    ]);
    final legacyDownloads = jsonEncode({
      'mihon_1:berserk': {
        'sourceId': 'mihon_1',
        'sourceKey': 'berserk',
        'title': 'Berserk',
        'coverUrl': 'https://example.com/cover.jpg',
        'chapters': {
          'ch_1': {
            'label': 'Ch. 1',
            'number': 1.0,
            'pages': ['https://cdn.example.com/1.jpg'],
            'groups': [
              ['https://cdn.example.com/1.jpg']
            ],
            'bytes': 4096,
            'downloadedAt': 1700000000000,
          },
        },
      },
    });

    await v3Db.insert('kv_store', {
      'store_key': 'reading_events',
      'payload': legacyEvents,
      'updated_at': 1000,
    });
    await v3Db.insert('kv_store', {
      'store_key': 'downloads',
      'payload': legacyDownloads,
      'updated_at': 1000,
    });
    await v3Db.close();

    // 2. Reopen via KomaDatabase (v4) and verify backfill + legacy deletion.
    final komaDb = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: dbPath,
    );
    addTearDown(() => komaDb.close());

    final sql = await komaDb.open();
    expect(sql, isNotNull);

    // Legacy blobs were deleted during onUpgrade.
    final leftoverKv = await sql!.query(
      'kv_store',
      where: 'store_key IN (?, ?)',
      whereArgs: const ['reading_events', 'downloads'],
    );
    expect(leftoverKv, isEmpty);

    // Stores read migrated rows cleanly.
    final eventStore = ReadEventStore(db: komaDb);
    await eventStore.load();
    expect(eventStore.entries.length, 2);
    expect(eventStore.entries.first.chapterId, 'ch_1');

    final dlStore = DownloadStore(db: komaDb);
    await dlStore.load();
    expect(dlStore.isDownloaded('mihon_1:berserk', 'ch_1'), isTrue);
    expect(dlStore.bytesForChapter('mihon_1:berserk', 'ch_1'), 4096);
    expect(
      dlStore.pageGroupsFor('mihon_1:berserk', 'ch_1'),
      [
        ['https://cdn.example.com/1.jpg']
      ],
    );

    // 3. Clearing both stores stays empty across DB reopen (no resurrection).
    await eventStore.clear();
    await dlStore.clearAll();
    await komaDb.close();

    final reopened = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: dbPath,
    );
    addTearDown(() => reopened.close());

    final eventStore2 = ReadEventStore(db: reopened);
    await eventStore2.load();
    expect(eventStore2.entries, isEmpty);

    final dlStore2 = DownloadStore(db: reopened);
    await dlStore2.load();
    expect(dlStore2.titles, isEmpty);
  });

  test('rekey works atomically in SQLite for ReadEventStore and DownloadStore',
      () async {
    final tmp = await Directory.systemTemp.createTemp('koma_v4_rekey_');
    addTearDown(() => tmp.delete(recursive: true));
    final dbPath = p.join(tmp.path, 'koma_rekey.db');

    final komaDb = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: dbPath,
    );

    final eventStore = ReadEventStore(db: komaDb);
    await eventStore.record(DateTime.utc(2026, 2, 1), 'old:key', 'ch_1');
    await eventStore.record(DateTime.utc(2026, 2, 2), 'new:key', 'ch_1');
    await eventStore.record(DateTime.utc(2026, 2, 3), 'old:key', 'ch_2');
    await eventStore.rekey({'old:key': 'new:key'});

    final dlStore = DownloadStore(db: komaDb);
    await dlStore.recordTitle(
      'old:key',
      sourceId: 'old',
      title: 'Series',
      coverUrl: 'https://example.com/c.jpg',
    );
    await dlStore.recordChapter(
      'old:key',
      'ch_1',
      label: 'Ch 1',
      number: 1,
      pages: const ['https://cdn.example.com/a.jpg'],
      bytes: 100,
    );
    await dlStore.recordTitle(
      'new:key',
      sourceId: 'new',
      title: 'Series New',
      coverUrl: 'https://example.com/c2.jpg',
    );
    await dlStore.recordChapter(
      'new:key',
      'ch_2',
      label: 'Ch 2',
      number: 2,
      pages: const ['https://cdn.example.com/b.jpg'],
      bytes: 200,
    );
    await dlStore.rekey({'old:key': 'new:key'});

    await komaDb.close();

    // Reopen and verify persisted state.
    final reopened = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: dbPath,
    );
    addTearDown(() => reopened.close());

    final eventsAfter = ReadEventStore(db: reopened);
    await eventsAfter.load();
    expect(eventsAfter.entries.length, 2);
    expect(eventsAfter.entries.every((e) => e.bookmarkKey == 'new:key'), isTrue);
    expect(eventsAfter.entries.map((e) => e.chapterId).toSet(), {'ch_1', 'ch_2'});

    final dlAfter = DownloadStore(db: reopened);
    await dlAfter.load();
    expect(dlAfter.titleOf('old:key'), isNull);
    expect(dlAfter.isDownloaded('new:key', 'ch_1'), isTrue);
    expect(dlAfter.isDownloaded('new:key', 'ch_2'), isTrue);
    expect(dlAfter.bytesFor('new:key'), 300);
  });
}
