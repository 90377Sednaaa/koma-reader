import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/updates_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  Future<Directory> makeTempDir(String prefix) async {
    final dir = await Directory.systemTemp.createTemp(prefix);
    addTearDown(() async {
      if (dir.existsSync()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    });
    return dir;
  }

  group('KomaDatabase Option A — WAL tuning & DB v6 migration', () {
    test('configures WAL, synchronous=NORMAL, busy_timeout, and temp_store=MEMORY',
        () async {
      final dir = await makeTempDir('koma_db_pragmas_');
      final dbPath = p.join(dir.path, 'pragmas.db');
      final komaDb = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: dbPath,
      );
      addTearDown(komaDb.close);

      final db = await komaDb.open();
      expect(db, isNotNull);

      final journal = await db!.rawQuery('PRAGMA journal_mode');
      expect(
        journal.first.values.first.toString().toLowerCase(),
        'wal',
      );
      final sync = await db.rawQuery('PRAGMA synchronous');
      // SQLite NORMAL = 1
      expect((sync.first.values.first as num).toInt(), 1);
      final timeout = await db.rawQuery('PRAGMA busy_timeout');
      expect((timeout.first.values.first as num).toInt(), 5000);
      final tempStore = await db.rawQuery('PRAGMA temp_store');
      // SQLite MEMORY = 2
      expect((tempStore.first.values.first as num).toInt(), 2);
    });

    test('v5 -> v6 migrates updates and manga_metadata blobs into indexed tables',
        () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await makeTempDir('koma_db_v5_v6_');
      final dbPath = p.join(dir.path, 'upgrade_v5_to_v6.db');

      // Seed a genuine v5 database with legacy kv_store JSON blobs.
      final v5 = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 5,
          onCreate: (db, _) async {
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
                memo TEXT,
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
            await db.execute('''
              CREATE TABLE reading_events (
                bookmark_key TEXT NOT NULL,
                chapter_id TEXT NOT NULL,
                timestamp_ms INTEGER NOT NULL,
                PRIMARY KEY (bookmark_key, chapter_id)
              )
            ''');
            await db.execute('''
              CREATE TABLE download_titles (
                bookmark_key TEXT PRIMARY KEY,
                source_id TEXT NOT NULL DEFAULT '',
                source_key TEXT NOT NULL DEFAULT '',
                title TEXT NOT NULL DEFAULT '',
                cover_url TEXT NOT NULL DEFAULT '',
                metadata_json TEXT,
                entry_meta_json TEXT,
                all_chapters_json TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE downloads (
                bookmark_key TEXT NOT NULL,
                chapter_id TEXT NOT NULL,
                chapter_label TEXT NOT NULL DEFAULT '',
                chapter_number REAL NOT NULL DEFAULT 0,
                pages_json TEXT NOT NULL DEFAULT '[]',
                groups_json TEXT,
                bytes INTEGER NOT NULL DEFAULT 0,
                downloaded_at_ms INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (bookmark_key, chapter_id)
              )
            ''');
          },
        ),
      );

      final checkedAt = DateTime(2026, 12, 7, 15, 30);
      await v5.insert('kv_store', {
        'store_key': 'persisted_updates',
        'payload': jsonEncode({
          'mihon_1:abc': TitleUpdate(
            key: 'mihon_1:abc',
            title: 'Migrated Series',
            coverUrl: 'https://example.org/cover.jpg',
            malId: 42,
            sourceId: 'mihon_1',
            sourceKey: 'abc',
            newCount: 3,
            started: true,
            latestLabel: 'Ch. 15',
            latestIndex: 14,
            checkedAt: checkedAt,
          ).toJson(),
        }),
        'updated_at': checkedAt.millisecondsSinceEpoch,
      });

      final seededMeta = UnifiedMangaMetadata(
        id: 1001,
        coverUrl: '',
        titleEnglish: 'Migrated Manga',
        titleRomaji: 'Migrated Manga',
        titleUserPreferred: 'Migrated Manga',
        description: 'Migrated from v5 kv_store',
        status: 'RELEASING',
        format: 'MANGA',
      );
      await v5.insert('kv_store', {
        'store_key': 'unified_manga_metadata_cache_v2',
        'payload': jsonEncode({
          'mihon_1:abc': seededMeta.toJson(),
        }),
        'updated_at': checkedAt.millisecondsSinceEpoch,
      });
      await v5.close();

      // Re-open with KomaDatabase (v6) to execute migration + backfill.
      final komaDb = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: dbPath,
      );
      addTearDown(komaDb.close);

      final db = await komaDb.open();
      expect(db, isNotNull);

      // Legacy kv_store blobs must be deleted after backfill.
      final leftoverKv = await db!.query(
        'kv_store',
        where: 'store_key IN (?, ?)',
        whereArgs: const [
          'persisted_updates',
          'unified_manga_metadata_cache_v2',
        ],
      );
      expect(leftoverKv, isEmpty);

      // UpdatesStore hydrates cleanly from the new `updates` table.
      final updatesStore = UpdatesStore(db: komaDb);
      await updatesStore.load();
      final migratedUpdate = updatesStore.all['mihon_1:abc'];
      expect(migratedUpdate, isNotNull);
      expect(migratedUpdate!.title, 'Migrated Series');
      expect(migratedUpdate.newCount, 3);
      expect(migratedUpdate.latestLabel, 'Ch. 15');
      expect(migratedUpdate.started, isTrue);

      // MangaMetadataService hydrates cleanly from the new `manga_metadata` table.
      final metadataService = MangaMetadataService(database: komaDb);
      await metadataService.preload();
      final hydratedMeta = metadataService.getCached('mihon_1', 'abc');
      expect(hydratedMeta, isNotNull);
      expect(hydratedMeta!.id, 1001);
      expect(hydratedMeta.titleEnglish, 'Migrated Manga');
    });

    test('UpdatesStore executes table-backed upsertOne, remove, and prune',
        () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await makeTempDir('koma_updates_table_');
      final komaDb = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: p.join(dir.path, 'updates.db'),
      );
      addTearDown(komaDb.close);

      final store = UpdatesStore(db: komaDb);
      await store.load();

      TitleUpdate makeUpdate(String key, int count) => TitleUpdate(
            key: key,
            title: 'Title $key',
            coverUrl: '',
            malId: 0,
            sourceId: 'local',
            sourceKey: key,
            newCount: count,
            started: false,
            latestLabel: 'Ch. $count',
            latestIndex: count,
            checkedAt: DateTime(2026, 12, 7, 16, 0),
          );

      await store.upsertOne(makeUpdate('k1', 2));
      await store.upsertOne(makeUpdate('k2', 4));
      await store.upsertOne(makeUpdate('k3', 1));

      await store.remove('k2');
      await store.prune({'k1'});

      final reloaded = UpdatesStore(db: komaDb);
      await reloaded.load();
      expect(reloaded.all.keys, ['k1']);
      expect(reloaded.all['k1']!.newCount, 2);
    });

    test('MangaMetadataService persists rows and enforces 500-entry SQL LRU cap',
        () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await makeTempDir('koma_meta_table_');
      final komaDb = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: p.join(dir.path, 'meta.db'),
      );
      addTearDown(komaDb.close);

      // Pre-seed 505 rows directly into `manga_metadata` with ascending timestamps.
      final db = await komaDb.open();
      final batch = db!.batch();
      for (var i = 0; i < 505; i++) {
        batch.insert(KomaDatabase.tableMangaMetadata, {
          'cache_key': 'src:key_$i',
          'payload': jsonEncode(
            UnifiedMangaMetadata(
              id: i + 1,
              coverUrl: '',
              titleEnglish: 'Title $i',
              titleRomaji: 'Title $i',
              titleUserPreferred: 'Title $i',
              description: 'Desc $i',
            ).toJson(),
          ),
          'updated_at_ms': 1000 + i,
        });
      }
      await batch.commit(noResult: true);

      // Write 1 fresh entry through MangaMetadataService -> triggers SQL LRU cap at 500.
      final service = MangaMetadataService(database: komaDb);
      await service.updateCached(
        const SourceEntry(
          sourceId: 'src',
          key: 'newest_key',
          title: 'Newest Title',
          coverUrl: '',
          description: 'Fresh description',
        ),
      );

      final countRows = await db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM ${KomaDatabase.tableMangaMetadata}',
      );
      expect((countRows.first['cnt'] as num).toInt(), 500);

      // Oldest key (`src:key_0`) was evicted; newest key survived.
      final oldest = await db.query(
        KomaDatabase.tableMangaMetadata,
        where: 'cache_key = ?',
        whereArgs: const ['src:key_0'],
      );
      expect(oldest, isEmpty);

      final freshService = MangaMetadataService(database: komaDb);
      await freshService.preload();
      expect(freshService.getCached('src', 'newest_key'), isNotNull);
    });

    test(
        'cleanupOrphanRows and BookmarkProvider.remove prune stale rows without dropping demoted progress',
        () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await makeTempDir('koma_orphans_');
      final komaDb = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: p.join(dir.path, 'orphans.db'),
      );
      addTearDown(komaDb.close);

      final chapters = ChapterStore(database: komaDb);
      final updatesStore = UpdatesStore(db: komaDb);
      await updatesStore.load();

      await chapters.syncSourceChapters('active_key', const [
        Chapter(id: 'c1', number: 1),
      ]);
      await chapters.syncSourceChapters('progress_only_key', const [
        Chapter(id: 'c2', number: 2),
      ]);
      await chapters.syncSourceChapters('orphan_key', const [
        Chapter(id: 'c3', number: 3),
      ]);

      TitleUpdate stubUpdate(String key) => TitleUpdate(
            key: key,
            title: key,
            coverUrl: '',
            malId: 0,
            sourceId: 'local',
            sourceKey: key,
            newCount: 1,
            started: false,
            latestLabel: 'Ch. 1',
            latestIndex: 0,
            checkedAt: DateTime(2026, 12, 7, 17, 0),
          );

      await updatesStore.upsertOne(stubUpdate('active_key'));
      await updatesStore.upsertOne(stubUpdate('progress_only_key'));
      await updatesStore.upsertOne(stubUpdate('orphan_key'));

      final result = await komaDb.cleanupOrphanRows(
        activeBookmarkKeys: {'active_key'},
        preservedProgressKeys: {'progress_only_key'},
      );
      expect(result.updatesDeleted, 2);
      expect(result.chaptersDeleted, 1);

      expect(await chapters.forBookmark('active_key'), hasLength(1));
      expect(await chapters.forBookmark('progress_only_key'), hasLength(1));
      expect(await chapters.forBookmark('orphan_key'), isEmpty);

      final reloadedUpdates = UpdatesStore(db: komaDb);
      await reloadedUpdates.load();
      expect(reloadedUpdates.all.keys, ['active_key']);

      // Verify BookmarkProvider.remove clears chapters when unread, preserves when read.
      final unreadBookmark = Bookmark(
        key: 'unread_rm',
        title: 'Unread Title',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 'unread_rm',
        updatedAt: DateTime(2026, 12, 7),
      );
      final readBookmark = Bookmark(
        key: 'read_rm',
        title: 'Read Title',
        coverUrl: '',
        sourceId: 'local',
        sourceKey: 'read_rm',
        lastChapterId: 'ch1',
        completedChapterIds: const ['ch1'],
        updatedAt: DateTime(2026, 12, 7),
      );
      await chapters.syncSourceChapters('unread_rm', const [
        Chapter(id: 'ch1', number: 1),
      ]);
      await chapters.syncSourceChapters('read_rm', const [
        Chapter(id: 'ch1', number: 1),
      ]);

      final bookmarkStore = BookmarkStore.inMemory(
        seed: [unreadBookmark, readBookmark],
      );
      final updatesProvider = UpdatesProvider(updatesStore: updatesStore);
      await updatesProvider.loadPersisted();
      final provider = BookmarkProvider(
        store: bookmarkStore,
        chapters: chapters,
        onBookmarkRemoved: (key) => updatesProvider.removeByKey(key),
      )..startListening();
      addTearDown(provider.dispose);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      await provider.remove('unread_rm');
      await provider.remove('read_rm');

      expect(await chapters.forBookmark('unread_rm'), isEmpty);
      expect(await chapters.forBookmark('read_rm'), hasLength(1));
    });
  });
}
