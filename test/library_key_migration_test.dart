// test/library_key_migration_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter_record.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/services/backup/backup_sources.dart';
import 'package:koma/services/backup/library_key_migration.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/muted_updates_store.dart';
import 'package:koma/services/read_event_store.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:koma/services/update_known_store.dart';

const _extId = 'mihon_12345';
const _sourceKey = '/series/one-piece';

/// Canonical key the app stores; [legacyKey] is the raw pre-fix form.
final _canonicalKey = Bookmark.keyFor(
  prefix: keyPrefixForSource(_extId),
  key: _sourceKey,
);
final _legacyKey = '${keyPrefixForSource(_extId)}$_sourceKey';

Bookmark _row({
  required String key,
  List<String> completed = const [],
  String lastChapterId = '',
  List<String> categories = const [],
  DateTime? updatedAt,
}) =>
    Bookmark(
      key: key,
      title: 'One Piece',
      sourceId: _extId,
      sourceKey: _sourceKey,
      completedChapterIds: completed,
      lastChapterId: lastChapterId,
      categories: categories,
      updatedAt: updatedAt ?? DateTime.utc(2026, 10, 20),
    );

LibraryKeyMigration _migration(
  BookmarkStore bookmarks, {
  LocalProgressStore? local,
  ReadEventStore? events,
  UpdateKnownStore? known,
  MutedUpdatesStore? muted,
  ReaderPrefsStore? readerPrefs,
  ChapterStore? chapters,
  DownloadStore? downloads,
  Future<Directory?> Function()? root,
}) =>
    LibraryKeyMigration(
      bookmarks: bookmarks,
      localProgress: local ?? LocalProgressStore(),
      readEvents: events ?? ReadEventStore(),
      known: known ?? UpdateKnownStore(),
      muted: muted ?? MutedUpdatesStore(),
      readerPrefs: readerPrefs ?? ReaderPrefsStore(),
      chapters: chapters,
      downloads: downloads,
      downloadsRoot: root,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('collapses a legacy/canonical pair into one canonical row', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarkStore();
    await store.upsertBookmarks([
      _row(key: _legacyKey, completed: ['/ch/1']),
      _row(
        key: _canonicalKey,
        completed: ['/ch/2'],
        updatedAt: DateTime.utc(2026, 10, 21),
      ),
    ]);

    final report = await _migration(store).run();

    expect(report.collapsedGroups, 1);
    expect(report.rekeyedKeys, 1);
    expect(report.rowsDeleted, 1);

    // Read back through a fresh store: the fix has to be on disk, not just in
    // the instance the migration held.
    final rows = await BookmarkStore().loadBookmarks();
    expect(rows, hasLength(1));
    expect(rows.single.key, _canonicalKey);
    expect(rows.single.completedChapterIds, containsAll(['/ch/1', '/ch/2']));
  });

  test('rekeys a lone legacy row and keeps its progress', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarkStore();
    await store.upsertBookmarks([
      _row(
        key: _legacyKey,
        completed: ['/ch/1'],
        lastChapterId: '/ch/1',
        categories: ['Reading'],
      ),
    ]);

    final report = await _migration(store).run();
    expect(report.rekeyedKeys, 1);
    expect(report.collapsedGroups, 0);

    final row = (await BookmarkStore().loadBookmarks()).single;
    expect(row.key, _canonicalKey);
    expect(row.completedChapterIds, ['/ch/1']);
    expect(row.lastChapterId, '/ch/1');
    expect(row.categories, ['Reading']);
  });

  test('running twice does no further work', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _legacyKey, completed: ['/ch/1'])]);

    expect((await _migration(store).run()).didWork, isTrue);
    expect((await _migration(store).run()).didWork, isFalse);
    expect(await BookmarkStore().loadBookmarks(), hasLength(1));
  });

  test('an already-canonical library is a no-op', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _canonicalKey)]);

    final report = await _migration(store).run();
    expect(report.didWork, isFalse);
    expect((await BookmarkStore().loadBookmarks()).single.key, _canonicalKey);
  });

  test('carries every keyed tier onto the canonical key', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _legacyKey)]);

    final events = ReadEventStore();
    await events.load();
    await events.record(DateTime.utc(2026, 10, 20), _legacyKey, '/ch/1');

    final known = UpdateKnownStore();
    await known.put(_legacyKey, 12);

    final muted = MutedUpdatesStore();
    await muted.setMuted(_legacyKey, true);

    final readerPrefs = ReaderPrefsStore();
    await readerPrefs.load();
    await readerPrefs.setMode(_legacyKey, ReaderMode.vertical);

    final local = LocalProgressStore();
    await local.upsert(_row(key: _legacyKey, completed: ['/ch/9']));

    await _migration(
      store,
      local: local,
      events: events,
      known: known,
      muted: muted,
      readerPrefs: readerPrefs,
    ).run();

    expect(events.entries.single.bookmarkKey, _canonicalKey);
    expect(known.get(_canonicalKey), 12);
    expect(known.get(_legacyKey), isNull);
    expect(muted.isMuted(_canonicalKey), isTrue);
    expect(muted.isMuted(_legacyKey), isFalse);
    expect(readerPrefs.modeFor(_canonicalKey), ReaderMode.vertical);
    expect(readerPrefs.modeFor(_legacyKey), isNull);
    expect(local.get(_canonicalKey), isNotNull);
    expect(local.get(_legacyKey), isNull);
  });

  test('never clobbers a canonical override that already exists', () async {
    SharedPreferences.setMockInitialValues({});
    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _legacyKey)]);

    final readerPrefs = ReaderPrefsStore();
    await readerPrefs.load();
    await readerPrefs.setMode(_legacyKey, ReaderMode.ltr);
    await readerPrefs.setMode(_canonicalKey, ReaderMode.vertical);

    await _migration(store, readerPrefs: readerPrefs).run();

    expect(readerPrefs.modeFor(_canonicalKey), ReaderMode.vertical);
    expect(readerPrefs.modeFor(_legacyKey), isNull);
  });

  test('moves the download directory and rekeys the registry', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('koma_dl_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    final legacyDir =
        Directory('${root.path}/${DownloadStore.sanitize(_legacyKey)}');
    Directory('${legacyDir.path}/ch1').createSync(recursive: true);
    File('${legacyDir.path}/ch1/0.jpg').writeAsStringSync('page');

    final downloads = DownloadStore();
    await downloads.recordTitle(
      _legacyKey,
      sourceId: _extId,
      title: 'One Piece',
      coverUrl: '',
    );
    await downloads.recordChapter(
      _legacyKey,
      'ch1',
      label: 'Ch. 1',
      number: 1,
      pages: const ['u'],
      bytes: 4,
    );

    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _legacyKey)]);

    final report = await _migration(
      store,
      downloads: downloads,
      root: () async => root,
    ).run();

    expect(report.downloadDirsMoved, 1);
    // Files moved, not copied and not deleted.
    expect(
      Directory('${root.path}/${DownloadStore.sanitize(_legacyKey)}').existsSync(),
      isFalse,
    );
    final moved =
        File('${root.path}/${DownloadStore.sanitize(_canonicalKey)}/ch1/0.jpg');
    expect(moved.existsSync(), isTrue);
    expect(moved.readAsStringSync(), 'page');
    // Registry follows.
    expect(downloads.isDownloaded(_canonicalKey, 'ch1'), isTrue);
    expect(downloads.isDownloaded(_legacyKey, 'ch1'), isFalse);
  });

  test('merges into an existing download directory without overwriting', () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('koma_dl_');
    addTearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    final legacyDir =
        Directory('${root.path}/${DownloadStore.sanitize(_legacyKey)}');
    final canonicalDir =
        Directory('${root.path}/${DownloadStore.sanitize(_canonicalKey)}');
    Directory('${legacyDir.path}/ch1').createSync(recursive: true);
    Directory('${canonicalDir.path}/ch1').createSync(recursive: true);
    // Same file name in both: the target's copy must survive.
    File('${legacyDir.path}/ch1/0.jpg').writeAsStringSync('stale');
    File('${canonicalDir.path}/ch1/0.jpg').writeAsStringSync('fresh');
    // A chapter only the legacy tree has must be carried over.
    File('${legacyDir.path}/ch1/1.jpg').writeAsStringSync('second');

    final downloads = DownloadStore();
    await downloads.recordTitle(
      _legacyKey,
      sourceId: _extId,
      title: 'One Piece',
      coverUrl: '',
    );
    await downloads.recordChapter(
      _legacyKey,
      'ch1',
      label: 'Ch. 1',
      number: 1,
      pages: const ['u'],
      bytes: 4,
    );

    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _legacyKey)]);

    await _migration(store, downloads: downloads, root: () async => root).run();

    expect(
      File('${canonicalDir.path}/ch1/0.jpg').readAsStringSync(),
      'fresh',
    );
    expect(
      File('${canonicalDir.path}/ch1/1.jpg').readAsStringSync(),
      'second',
    );
    // The file that moved is gone from the source tree. The one that lost to
    // an existing target file is left alone - the migration never deletes a
    // file it did not move, and DownloadService.sweepOrphans() removes the
    // now-unreferenced legacy directory on the next initialize.
    expect(File('${legacyDir.path}/ch1/1.jpg').existsSync(), isFalse);
    expect(File('${legacyDir.path}/ch1/0.jpg').existsSync(), isTrue);
  });

  test('a journalled map finishes the tiers after the rows already moved',
      () async {
    SharedPreferences.setMockInitialValues({});
    // Rows are canonical (a previous run got that far)...
    final store = BookmarkStore();
    await store.upsertBookmarks([_row(key: _canonicalKey)]);
    // ...but a dependent store still holds the legacy key...
    final known = UpdateKnownStore();
    await known.put(_legacyKey, 7);
    // ...and the journal is still in place.
    await KomaDatabase.instance.writeString(
      kKeyMigrationJournalKey,
      jsonEncode({_legacyKey: _canonicalKey}),
    );

    final report = await _migration(store, known: known).run();

    expect(report.resumed, isTrue);
    expect(known.get(_canonicalKey), 7);
    expect(known.get(_legacyKey), isNull);
    expect(
      await KomaDatabase.instance.readString(kKeyMigrationJournalKey),
      isNull,
    );
  });

  // ---------------------------------------------------------------------
  // Libraries restored by a Koma build that keyed a title to a source this
  // build no longer runs. That restore wrote the same title twice: the
  // extension row plus a row under the legacy key prefix, which this build
  // cannot open. Both must collapse into the extension row.
  // ---------------------------------------------------------------------
  group('legacy source rows collapse onto their extension', () {
    const wcId = 2131019126180322627;
    const wcSourceId = 'mihon_2131019126180322627';
    const wcSeriesKey = '/series/01JABC/one-piece';
    final wcKey = Bookmark.keyFor(
      prefix: keyPrefixForSource(wcSourceId),
      key: wcSeriesKey,
    );

    Bookmark builtInRow() => Bookmark(
          key: 'wc01JABC',
          title: 'One Piece',
          coverUrl: 'https://covers.example/op',
          sourceId: 'archived',
          sourceKey: '01JABC',
          lastChapterId: '/chapters/01JC2',
          completedChapterIds: const ['/chapters/01JC1', '/chapters/01JC2'],
          categories: const ['Favorites'],
          updatedAt: DateTime.utc(2026, 10, 1),
        );

    Bookmark extensionRow() => Bookmark(
          key: wcKey,
          title: 'One Piece',
          coverUrl: 'https://covers.example/op',
          sourceId: wcSourceId,
          sourceKey: wcSeriesKey,
          lastChapterId: '/chapters/01JC2',
          page: 9,
          completedChapterIds: const ['/chapters/01JC2'],
          score100: 90,
          updatedAt: DateTime.utc(2026, 11, 1),
        );

    test('an already-duplicated pair becomes exactly one extension row',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = BookmarkStore();
      await store.upsertBookmarks([builtInRow(), extensionRow()]);

      final report = await _migration(store).run();

      final rows = await store.loadBookmarks();
      expect(rows, hasLength(1), reason: 'the dead built-in row is gone');
      final row = rows.single;
      expect(row.key, wcKey);
      expect(row.sourceId, wcSourceId);
      expect(row.sourceKey, wcSeriesKey);
      // Data only the built-in row carried survives the fold.
      expect(row.categories, contains('Favorites'));
      expect(row.page, 9); // newer position wins
      expect(row.score100, 90); // rating is a setting, not a position
      expect(
        row.completedChapterIds,
        containsAll(const ['/chapters/01JC1', '/chapters/01JC2']),
      );
      // The new built-in stub is named by the extension, not the scraper.
      expect(row.title, 'One Piece');
      expect(report.rowsDeleted, 1);
      expect(report.collapsedGroups, 1);
      expect(legacyIdentityForMihonId(wcId)?.keyPrefix, 'wc');
    });

    test('a built-in-only library moves to the extension identity', () async {
      SharedPreferences.setMockInitialValues({});
      final store = BookmarkStore();
      await store.upsertBookmarks([builtInRow()]);
      // Device-local progress and the reading log reference the old key.
      final local = LocalProgressStore();
      await local.upsert(builtInRow());
      final events = ReadEventStore();
      await events.load();
      await events.record(
        DateTime.utc(2026, 10, 2),
        'wc01JABC',
        '/chapters/01JC1',
      );

      await _migration(store, local: local, events: events).run();

      final row = (await store.loadBookmarks()).single;
      expect(row.key, wcKey);
      expect(row.sourceId, wcSourceId);
      expect(row.sourceKey, wcSeriesKey);
      // Chapter ids follow the identity (this shape already matches).
      expect(row.completedChapterIds, contains('/chapters/01JC1'));
      // Unsaved progress moved too, or Continue Reading dangles.
      expect(local.get('wc01JABC'), isNull);
      expect(local.get(wcKey), isNotNull);
      // Reading history points at the surviving document.
      final log = events.entries;
      expect(log, isNotEmpty);
      expect(log.every((e) => e.bookmarkKey == wcKey), isTrue);
    });

    test('a title whose slug drifted still folds onto the extension row',
        () async {
      SharedPreferences.setMockInitialValues({});
      // The extension row's series url carries a slug the built-in row's title
      // can no longer reproduce, so a title-derived key would miss it.
      const driftedKey = '/series/01JABC/one-piece-the-manga';
      final drifted = Bookmark(
        key: Bookmark.keyFor(
          prefix: keyPrefixForSource(wcSourceId),
          key: driftedKey,
        ),
        title: 'One Piece (Official)',
        sourceId: wcSourceId,
        sourceKey: driftedKey,
        completedChapterIds: const ['/chapters/01JC2'],
        updatedAt: DateTime.utc(2026, 11, 1),
      );
      final store = BookmarkStore();
      await store.upsertBookmarks([builtInRow(), drifted]);

      await _migration(store).run();

      final rows = await store.loadBookmarks();
      expect(rows, hasLength(1));
      expect(rows.single.key, drifted.key,
          reason: 'the live extension identity is the survivor');
      expect(rows.single.sourceId, wcSourceId);
      expect(
        rows.single.completedChapterIds,
        containsAll(const ['/chapters/01JC1', '/chapters/01JC2']),
      );
    });

    test('a canonical extension library stays untouched', () async {
      SharedPreferences.setMockInitialValues({});
      final store = BookmarkStore();
      await store.upsertBookmarks([extensionRow()]);

      final report = await _migration(store).run();

      expect(report.didWork, isFalse);
      expect(report.rowsDeleted, 0);
      final rows = await store.loadBookmarks();
      expect(rows, hasLength(1));
      expect(rows.single.key, wcKey);
      expect(rows.single.updatedAt, DateTime.utc(2026, 11, 1));
    });

    test('re-keys ChapterStore rows onto the canonical bookmark key', () async {
      sqfliteFfiInit();
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('koma_mig_ch_');
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: '${tempDir.path}/test.db',
      );
      addTearDown(() async {
        await (await db.open())?.close();
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      final chapters = ChapterStore(database: db);
      await chapters.upsertAll([
        ChapterRecord(
          bookmarkKey: _legacyKey,
          chapterId: '/ch/1',
          read: true,
          lastPageRead: 9,
          sourceOrder: 0,
        ),
      ]);
      final store = BookmarkStore();
      await store.upsertBookmarks([_row(key: _legacyKey, completed: ['/ch/1'])]);

      await _migration(store, chapters: chapters).run();

      expect(await chapters.forBookmark(_legacyKey), isEmpty);
      final moved = await chapters.forBookmark(_canonicalKey);
      expect(moved, hasLength(1));
      expect(moved.single.chapterId, '/ch/1');
      expect(moved.single.lastPageRead, 9);
    });
  });
}
