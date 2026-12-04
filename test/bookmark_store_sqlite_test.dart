import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/koma_database.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  Future<(KomaDatabase, Directory)> makeDb() async {
    final dir = await Directory.systemTemp.createTemp('koma_bm_sql_');
    final db = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: '${dir.path}/store.db',
    );
    return (db, dir);
  }

  Bookmark sample(String key, String title, {int page = 0}) => Bookmark(
        key: key,
        title: title,
        sourceId: 'mihon_12345',
        sourceKey: '/series/$key',
        page: page,
        categories: const ['Action'],
        completedChapterIds: const ['/ch/1'],
        updatedAt: DateTime.utc(2026, 12, 4),
      );

  test('stores, updates, and deletes individual rows in SQLite bookmarks table',
      () async {
    SharedPreferences.setMockInitialValues({});
    final (db, dir) = await makeDb();
    addTearDown(() async {
      await (await db.open())?.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    final store = BookmarkStore(db: db);
    await store.upsertBookmark(sample('a', 'Alpha', page: 3));
    await store.upsertBookmarks([
      sample('b', 'Beta', page: 7),
      sample('c', 'Gamma', page: 1),
    ]);
    await store.deleteBookmark('b');

    // Fresh store instance reads directly from the bookmarks table.
    final reader = BookmarkStore(db: db);
    final loaded = await reader.loadBookmarks();
    expect(loaded.map((b) => b.key).toSet(), {'a', 'c'});
    expect(loaded.firstWhere((b) => b.key == 'a').page, 3);

    await reader.deleteAllBookmarks(['a', 'c']);
    final afterWipe = await BookmarkStore(db: db).loadBookmarks();
    expect(afterWipe, isEmpty);
  });

  test('upgrades a v2 database and backfills bookmarks from kv_store', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('koma_bm_v2_');
    final path = '${dir.path}/v2.db';

    final v2 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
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
        },
      ),
    );
    await v2.insert('kv_store', {
      'store_key': 'saved_bookmarks_v1',
      'payload': jsonEncode({
        'k1': {
          'title': 'Berserk',
          'sourceId': 'mihon_1',
          'sourceKey': '/series/berserk',
          'page': 15,
          'completedChapterIds': ['/ch/1', '/ch/2'],
          'categories': ['Seinen'],
          'updatedAt': '2026-12-01T10:00:00.000Z',
        },
      }),
      'updated_at': 0,
    });
    await v2.close();

    final db = KomaDatabase(factory: databaseFactoryFfi, pathOverride: path);
    addTearDown(() async {
      await (await db.open())?.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    final store = BookmarkStore(db: db);
    final rows = await store.loadBookmarks();
    expect(rows, hasLength(1));
    expect(rows.single.key, 'k1');
    expect(rows.single.title, 'Berserk');
    expect(rows.single.page, 15);
    expect(rows.single.categories, ['Seinen']);
    expect(rows.single.completedChapterIds, ['/ch/1', '/ch/2']);

    // Clearing the migrated library must NOT resurrect pre-upgrade bookmarks
    // on the next launch.
    await store.deleteAllBookmarks(['k1']);
    final afterRestart = await BookmarkStore(db: db).loadBookmarks();
    expect(afterRestart, isEmpty);
  });
}
