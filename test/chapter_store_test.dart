// test/chapter_store_test.dart
//
// Runs against real SQLite (sqflite_common_ffi) so the schema, the upsert
// merge and the v1 -> v2 backfill are all exercised for real rather than
// against an in-memory stand-in.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/chapter_record.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/koma_database.dart';

/// A database that is genuinely isolated per test.
///
/// `inMemoryDatabasePath` cannot be used here: the ffi factory caches
/// connections by path, so every instance would share one `:memory:` database
/// and tests would see each other's rows.
KomaDatabase _freshDb() {
  final dir = Directory.systemTemp.createTempSync('koma_ch_');
  final db = KomaDatabase(
    factory: databaseFactoryFfi,
    pathOverride: '${dir.path}/koma.db',
  );
  addTearDown(() async {
    try {
      await (await db.open())?.close();
    } catch (_) {}
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return db;
}

ChapterRecord _chapter(
  String chapterId, {
  String key = 'k1',
  String name = '',
  double number = 0,
  bool read = false,
  bool bookmarked = false,
  int page = 0,
  int order = 0,
  int lastReadMs = 0,
  String? scanlator,
}) =>
    ChapterRecord(
      bookmarkKey: key,
      chapterId: chapterId,
      name: name,
      number: number,
      read: read,
      bookmarked: bookmarked,
      lastPageRead: page,
      sourceOrder: order,
      lastReadMs: lastReadMs,
      scanlator: scanlator,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(sqfliteFfiInit);

  test('stores and reads back chapters in source order', () async {
    final store = ChapterStore(database: _freshDb());
    await store.upsertAll([
      _chapter('/ch/2', order: 1, name: 'Ch. 2'),
      _chapter('/ch/1', order: 0, name: 'Ch. 1'),
    ]);

    final rows = await store.forBookmark('k1');
    expect(rows.map((r) => r.chapterId), ['/ch/1', '/ch/2']);
    expect(rows.first.name, 'Ch. 1');
    // Scoped by title.
    expect(await store.forBookmark('other'), isEmpty);
  });

  test('merge never regresses progress and never erases metadata', () async {
    final store = ChapterStore(database: _freshDb());
    await store.upsertAll([
      _chapter(
        '/ch/1',
        name: 'Chapter One',
        number: 1,
        read: true,
        page: 12,
        order: 0,
        lastReadMs: 2000,
        scanlator: 'Group A',
      ),
    ]);

    // An older, sparser copy of the same chapter arrives.
    await store.upsertAll([
      _chapter('/ch/1', page: 4, order: 0, lastReadMs: 1000),
    ]);

    final row = (await store.forBookmark('k1')).single;
    expect(row.read, isTrue, reason: 'read is sticky');
    expect(row.lastPageRead, 12, reason: 'page takes the max');
    expect(row.lastReadMs, 2000, reason: 'timestamp takes the max');
    expect(row.name, 'Chapter One', reason: 'empty name must not win');
    expect(row.number, 1, reason: 'zero number must not win');
    expect(row.scanlator, 'Group A', reason: 'null scanlator must not win');
  });

  test('duplicate chapter ids in one batch fold before writing', () async {
    final store = ChapterStore(database: _freshDb());
    await store.upsertAll([
      _chapter('/ch/1', read: true, page: 3, order: 0),
      _chapter('/ch/1', bookmarked: true, page: 9, order: 0),
    ]);

    final row = (await store.forBookmark('k1')).single;
    expect(row.read, isTrue);
    expect(row.bookmarked, isTrue);
    expect(row.lastPageRead, 9);
  });

  test('per-chapter page progress is kept per chapter, not per series',
      () async {
    final store = ChapterStore(database: _freshDb());
    await store.setPage('k1', '/ch/1', 4);
    await store.setPage('k1', '/ch/2', 17);
    await store.setRead('k1', '/ch/1', read: true);

    final progress = await store.pageProgress('k1');
    expect(progress, {'/ch/1': 4, '/ch/2': 17});
    expect(await store.readChapterIds('k1'), ['/ch/1']);
  });

  test('an older session finishing late cannot move the page backwards',
      () async {
    final store = ChapterStore(database: _freshDb());
    await store.setPage('k1', '/ch/1', 20,
        at: DateTime.utc(2026, 10, 23, 12));
    // A stale write from an earlier session.
    await store.setPage('k1', '/ch/1', 2, at: DateTime.utc(2026, 10, 20, 12));

    final row = (await store.forBookmark('k1')).single;
    expect(row.lastPageRead, 20);
    expect(row.lastReadMs, DateTime.utc(2026, 10, 23, 12).millisecondsSinceEpoch);
  });

  test('setRead(false) clears the page but keeps the row', () async {
    final store = ChapterStore(database: _freshDb());
    await store.setRead('k1', '/ch/1', read: true, page: 8);
    await store.setRead('k1', '/ch/1', read: false);

    final row = (await store.forBookmark('k1')).single;
    expect(row.read, isFalse);
    expect(row.lastPageRead, 0);
  });

  test('recordReading lets a rewind win but keeps read sticky', () async {
    final store = ChapterStore(database: _freshDb());
    await store.recordReading('k1', '/ch/1',
        page: 20, name: 'Ch. 1', chapterCompleted: true);
    await store.recordReading('k1', '/ch/1', page: 3);

    final row = (await store.forBookmark('k1')).single;
    expect(row.lastPageRead, 3,
        reason: 'live reading takes the latest position, not the highest');
    expect(row.read, isTrue, reason: 'finishing a chapter is never undone');
    expect(row.name, 'Ch. 1', reason: 'a null name must not erase the label');
  });

  test('rekey moves rows and merges with the target title', () async {
    final store = ChapterStore(database: _freshDb());
    await store.upsertAll([
      _chapter('/ch/1', key: 'legacy', read: true, page: 5, order: 0),
      _chapter('/ch/1', key: 'canonical', bookmarked: true, page: 9, order: 0),
      _chapter('/ch/2', key: 'legacy', order: 1),
    ]);

    await store.rekey({'legacy': 'canonical'});

    expect(await store.forBookmark('legacy'), isEmpty);
    final rows = await store.forBookmark('canonical');
    expect(rows.map((r) => r.chapterId), ['/ch/1', '/ch/2']);
    expect(rows.first.read, isTrue, reason: 'merged from the legacy row');
    expect(rows.first.bookmarked, isTrue, reason: 'kept from the target row');
    expect(rows.first.lastPageRead, 9);
  });

  test('clearFor only drops the named title', () async {
    final store = ChapterStore(database: _freshDb());
    await store.upsertAll([
      _chapter('/ch/1', key: 'a'),
      _chapter('/ch/1', key: 'b'),
    ]);

    await store.clearFor('a');

    expect(await store.forBookmark('a'), isEmpty);
    expect(await store.forBookmark('b'), hasLength(1));

    await store.deleteAll();
    expect(await store.forBookmark('b'), isEmpty);
  });

  test('a v1 database upgrades and backfills read chapters', () async {
    final dir = Directory.systemTemp.createTempSync('koma_db_');
    addTearDown(() {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final path = '${dir.path}/koma_store_v1.db';

    // Build the database exactly as v1 left it: one kv table, one blob.
    final v1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE kv_store (
              store_key TEXT PRIMARY KEY,
              payload TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    await v1.insert('kv_store', {
      'store_key': 'saved_bookmarks_v1',
      'payload': jsonEncode({
        'k1': {
          'title': 'One Piece',
          'completedChapterIds': ['/ch/1', '/ch/2', '/ch/3'],
          'lastChapterId': '/ch/3',
          'page': 12,
          'updatedAt': '2026-10-23T12:00:00.000Z',
        },
        // A title with a resume point but no completed chapters still gets a
        // row, otherwise its page would be lost in the upgrade.
        'k2': {
          'title': 'Berserk',
          'completedChapterIds': <String>[],
          'lastChapterId': '/b/7',
          'page': 3,
        },
      }),
      'updated_at': 0,
    });
    await v1.close();

    final db = KomaDatabase(factory: databaseFactoryFfi, pathOverride: path);
    final store = ChapterStore(database: db);

    final rows = await store.forBookmark('k1');
    expect(rows.map((r) => r.chapterId), ['/ch/1', '/ch/2', '/ch/3']);
    expect(rows.every((r) => r.read), isTrue);
    expect(rows.last.lastPageRead, 12, reason: 'the resume page follows');
    expect(rows.last.lastReadMs, isNot(0));
    expect(rows.first.lastPageRead, 0);

    final resumeOnly = await store.forBookmark('k2');
    expect(resumeOnly, hasLength(1));
    expect(resumeOnly.single.chapterId, '/b/7');
    expect(resumeOnly.single.read, isFalse,
        reason: 'an in-progress chapter not in completedChapterIds must stay unread');
    expect(resumeOnly.single.lastPageRead, 3);

    // Close so the temp directory can be removed on Windows.
    await (await db.open())?.close();
  });
}
