import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/chapter_view_options.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/library/library_pipeline.dart';
import 'package:koma/screens/profile/download_queue_screen.dart';
import 'package:koma/services/backup/auto_backup_service.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_pages.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/mal/mal_oauth.dart';
import 'package:koma/tracker/sync/sync_engine.dart';
import 'package:koma/tracker/tracker_rate_limiter.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeChapterSource extends ChapterSource {
  _FakeChapterSource(this.id, {this.pagesCompleter});

  @override
  final String id;
  final Completer<List<String>>? pagesCompleter;

  @override
  String get name => id;
  @override
  String get keyPrefix => id;
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async {
    if (pagesCompleter != null) return pagesCompleter!.future;
    return const ['https://example.invalid/1.jpg'];
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

void main() {
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('P0.6 Library query persistence & category safety', () {
    test('LibraryQuery saves and loads non-search fields only', () async {
      const saved = LibraryQuery(
        search: 'should not persist',
        sort: LibrarySort.unreadCount,
        ascending: true,
        statusFilters: {'Reading', 'Completed'},
        downloadedOnly: true,
        unreadOnly: true,
        startedOnly: true,
        trackedOnly: true,
        newChaptersOnly: true,
      );
      await saved.save();

      final loaded = await LibraryQuery.load();
      expect(loaded.search, isEmpty);
      expect(loaded.sort, LibrarySort.unreadCount);
      expect(loaded.ascending, isTrue);
      expect(loaded.statusFilters, {'Reading', 'Completed'});
      expect(loaded.downloadedOnly, isTrue);
      expect(loaded.unreadOnly, isTrue);
      expect(loaded.startedOnly, isTrue);
      expect(loaded.trackedOnly, isTrue);
      expect(loaded.newChaptersOnly, isTrue);
    });

    test('applyBulkCategoryDelta preserves untouched partial categories',
        () async {
      final store = BookmarkStore.inMemory();
      final provider = BookmarkProvider(
        uid: 'u',
        store: store,
        localProgress: LocalProgressStore(),
      );
      await provider.restoreBookmarks([
        Bookmark(
          key: 'a',
          title: 'Alpha',
          categories: const ['Action', 'Shared'],
        ),
        Bookmark(
          key: 'b',
          title: 'Beta',
          categories: const ['Shared', 'KeepMe'],
        ),
      ]);

      await provider.applyBulkCategoryDelta(
        keys: const ['a', 'b'],
        toAdd: const {'Favorites'},
        toRemove: const {'shared'},
      );

      expect(provider.forKey('a')?.categories, ['Action', 'Favorites']);
      expect(provider.forKey('b')?.categories, ['Favorites', 'KeepMe']);
    });

    test('renameCategory and deleteCategory match case-insensitively', () async {
      final store = BookmarkStore.inMemory();
      final provider = BookmarkProvider(
        uid: 'u',
        store: store,
        localProgress: LocalProgressStore(),
      );
      await provider.restoreBookmarks([
        Bookmark(
          key: 'a',
          title: 'Alpha',
          categories: const ['Shonen', 'Drama'],
        ),
        Bookmark(
          key: 'b',
          title: 'Beta',
          categories: const ['shonen', 'Comedy'],
        ),
      ]);

      await provider.renameCategory('SHONEN', 'Action');
      expect(provider.forKey('a')?.categories, ['Action', 'Drama']);
      expect(provider.forKey('b')?.categories, ['Action', 'Comedy']);

      await provider.deleteCategory('ACTION');
      expect(provider.forKey('a')?.categories, ['Drama']);
      expect(provider.forKey('b')?.categories, ['Comedy']);
    });
  });

  group('P0.7 Chapter bookmarks, filter, and slice ordering', () {
    test('bookmarkedOnly round-trips JSON and filters chapters', () {
      const options = ChapterViewOptions(bookmarkedOnly: true);
      expect(options.isFiltered, isTrue);
      final restored = ChapterViewOptions.fromJson(options.toJson());
      expect(restored, options);

      final chapters = [
        const Chapter(id: 'c1', number: 1),
        const Chapter(id: 'c2', number: 2),
        const Chapter(id: 'c3', number: 3),
      ];
      final filtered = filterChaptersForView(
        chapters,
        options,
        isBookmarked: (c) => c.id == 'c2',
      );
      expect(filtered.map((c) => c.id), ['c2']);
    });

    test('sliceChapterPage contract matches newest-first and oldest-first views',
        () {
      final asc = [
        const Chapter(id: 'c1', number: 1),
        const Chapter(id: 'c2', number: 2),
        const Chapter(id: 'c3', number: 3),
      ];
      final newestFirst = sliceChapterPage(chapters: asc, page: 1);
      final oldestFirst =
          sliceChapterPage(chapters: asc.reversed.toList(), page: 1);

      expect(newestFirst.map((c) => c.id), ['c3', 'c2', 'c1']);
      expect(oldestFirst.map((c) => c.id), ['c1', 'c2', 'c3']);
    });

    test('ChapterStore.setBookmarked persists bookmark flag in SQLite',
        () async {
      final dir = await Directory.systemTemp.createTemp('koma_ch_bm_');
      addTearDown(() => dir.delete(recursive: true));
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: '${dir.path}/test.db',
      );
      addTearDown(db.close);
      final store = ChapterStore(database: db);

      await store.setBookmarked('bk1', 'ch1', bookmarked: true);
      var rows = await store.byChapterId('bk1');
      expect(rows['ch1']?.bookmarked, isTrue);

      await store.setBookmarked('bk1', 'ch1', bookmarked: false);
      rows = await store.byChapterId('bk1');
      expect(rows['ch1']?.bookmarked, isFalse);
    });
  });

  group('P0.8 Download queue persistence, Wi-Fi gate & multi-active UI', () {
    test('persists queue and restores it via restorePersistedQueue', () async {
      final dir = await Directory.systemTemp.createTemp('koma_dl_q_');
      addTearDown(() => dir.delete(recursive: true));
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: '${dir.path}/test.db',
      );
      addTearDown(db.close);
      final source = _FakeChapterSource('src1');
      final store1 = DownloadStore(db: db);
      final svc1 = DownloadService(
        store: store1,
        root: dir,
        database: db,
        sources: [source],
        canDownloadNow: () async => false,
        fetcher: (_, _) async => Uint8List.fromList([0xFF, 0xD8, 0xFF]),
      );
      await svc1.initialize();
      await svc1.setWifiOnly(true);

      await svc1.enqueue(
        'src1:m1',
        source,
        const SourceEntry(
          sourceId: 'src1',
          key: 'm1',
          title: 'Test Manga',
          coverUrl: '',
        ),
        const [Chapter(id: 'c1', number: 1, title: 'Ch 1')],
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(svc1.pausedReason, 'Waiting for Wi-Fi');
      expect(svc1.queueItems.length, 1);

      final store2 = DownloadStore(db: db);
      final svc2 = DownloadService(
        store: store2,
        root: dir,
        database: db,
        sources: [source],
        canDownloadNow: () async => false,
      );
      final restored = await svc2.restorePersistedQueue();
      expect(restored, 1);
      expect(svc2.queueItems.single.chapterId, 'c1');
      expect(svc2.wifiOnly, isTrue);

      svc1.dispose();
      svc2.dispose();
    });

    testWidgets('DownloadQueueScreen renders all activeItems cards',
        (tester) async {
      final gate1 = Completer<List<String>>();
      final gate2 = Completer<List<String>>();
      final s1 = _FakeChapterSource('s1', pagesCompleter: gate1);
      final s2 = _FakeChapterSource('s2', pagesCompleter: gate2);
      late Directory dir;
      late DownloadService service;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('koma_dl_ui_');
        service = DownloadService(
          store: DownloadStore(),
          root: dir,
          sources: [s1, s2],
          fetcher: (_, _) async => Uint8List.fromList([0xFF, 0xD8, 0xFF]),
        );
        await service.initialize();
        await service.enqueue(
          's1:m1',
          s1,
          const SourceEntry(sourceId: 's1', key: 'm1', title: 'Manga One', coverUrl: ''),
          const [Chapter(id: 'c1', number: 1)],
        );
        await service.enqueue(
          's2:m2',
          s2,
          const SourceEntry(sourceId: 's2', key: 'm2', title: 'Manga Two', coverUrl: ''),
          const [Chapter(id: 'c2', number: 2)],
        );
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<DownloadService>.value(
          value: service,
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const DownloadQueueScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Now Downloading (2)'), findsOneWidget);
      expect(find.byKey(const ValueKey('active_s1:m1_c1')), findsOneWidget);
      expect(find.byKey(const ValueKey('active_s2:m2_c2')), findsOneWidget);

      await tester.runAsync(() async {
        gate1.complete(const []);
        gate2.complete(const []);
        await service.clearQueue();
        service.dispose();
        await dir.delete(recursive: true);
      });
    });
  });

  group('P0.9 Multi-tracker outbox, rate limiter & MAL PKCE persistence', () {
    test('PendingTrackerPush defaults trackerId to anilist and keeps distinct keys',
        () {
      final legacy = PendingTrackerPush.fromJson({
        'uid': 'u1',
        'bookmarkKey': 'b1',
        'mediaId': 42,
        'progress': 5,
        'updatedAtMs': 100,
      });
      expect(legacy, isNotNull);
      expect(legacy!.trackerId, 'anilist');
      expect(legacy.outboxKey, 'anilist:b1');

      const mal = PendingTrackerPush(
        trackerId: 'mal',
        uid: 'u1',
        bookmarkKey: 'b1',
        mediaId: 99,
        progress: 7,
        status: TrackerStatus.reading,
        updatedAtMs: 200,
      );
      final roundTrip = PendingTrackerPush.fromJson(mal.toJson());
      expect(roundTrip?.trackerId, 'mal');
      expect(roundTrip?.outboxKey, 'mal:b1');
      expect(roundTrip?.status, TrackerStatus.reading);
    });

    test('TrackerRateLimiter paces requests and retries 429 with Retry-After',
        () async {
      final delays = <Duration>[];
      var calls = 0;
      var currentTime = DateTime(2026, 1, 1);
      final limiter = TrackerRateLimiter(
        minInterval: const Duration(milliseconds: 350),
        delay: (d) async {
          delays.add(d);
          currentTime = currentTime.add(d);
        },
        now: () => currentTime,
      );

      final res1 = await limiter.run(() async {
        calls++;
        if (calls == 1) {
          return http.Response('', 429, headers: const {'retry-after': '2'});
        }
        return http.Response('ok', 200);
      });
      expect(res1.statusCode, 200);
      expect(calls, 2);
      expect(delays.first, const Duration(seconds: 2));

      final res2 = await limiter.run(() async {
        calls++;
        return http.Response('ok2', 200);
      });
      expect(res2.statusCode, 200);
      expect(delays.last, const Duration(milliseconds: 350));
    });

    test('MAL PKCE verifier persists, enforces 15-min TTL, and clears',
        () async {
      final t0 = DateTime(2026, 6, 1, 12, 0);
      await savePendingMalPkceVerifier('verifier-123', now: t0);
      expect(
        await loadPendingMalPkceVerifier(
          now: t0.add(const Duration(minutes: 5)),
        ),
        'verifier-123',
      );
      expect(
        await loadPendingMalPkceVerifier(
          now: t0.add(const Duration(minutes: 16)),
        ),
        isNull,
      );
      await savePendingMalPkceVerifier('verifier-456', now: t0);
      await clearPendingMalPkceVerifier();
      expect(await loadPendingMalPkceVerifier(now: t0), isNull);
    });
  });

  group('P0.10 Backup libraryId, field 105, atomic tx & verification', () {
    test('toMihonBackup sets libraryId from remoteEntryId not mediaId', () {
      final backup = KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: '1.1.0',
        createdAt: DateTime(2026, 6, 1),
        saved: [
          Bookmark(
            key: 'mihon_10:m1',
            title: 'One Piece',
            sourceId: 'mihon_10',
            sourceKey: 'm1',
          ),
        ],
        trackerMappings: const [
          BackupTrackerMapping(
            bookmarkKey: 'mihon_10:m1',
            tracker: 'anilist',
            remoteId: 30013,
            remoteEntryId: '98765',
          ),
        ],
      );
      final mihon = toMihonBackup(backup);
      final tracking = mihon.manga.single.tracking.single;
      expect(tracking.mediaId, 30013);
      expect(tracking.libraryId, 98765);
    });

    test('Backup proto field 105 round-trips source preferences and skips unknown',
        () {
      final original = MihonBackup(
        sourcePreferences: const [
          MihonBackupSourcePreferences(
            sourceKey: 'source_12345',
            prefs: [
              MihonBackupPreference(
                key: 'lang',
                type: 'eu.kanade.tachiyomi.data.backup.models.StringPreferenceValue',
                value: 'en',
              ),
              MihonBackupPreference(
                key: 'nsfw',
                type: 'eu.kanade.tachiyomi.data.backup.models.BooleanPreferenceValue',
                value: true,
              ),
              MihonBackupPreference(
                key: 'timeout',
                type: 'eu.kanade.tachiyomi.data.backup.models.LongPreferenceValue',
                value: 30,
              ),
              MihonBackupPreference(
                key: 'ignored',
                type: 'eu.kanade.tachiyomi.data.backup.models.UnknownPreferenceValue',
                value: 'noop',
              ),
            ],
          ),
        ],
      );
      final bytes = gzipBackup(encodeMihonBackup(
        original,
        komaPayloadJson: jsonEncode({'schemaVersion': 1}),
      ));
      final decoded = decodeBackupBytes(bytes);
      expect(decoded.mihon.sourcePreferences.length, 1);
      final prefs = decoded.mihon.sourcePreferences.single;
      expect(prefs.sourceKey, 'source_12345');
      expect(prefs.prefs.length, 3);
      expect(prefs.prefs[0].value, 'en');
      expect(prefs.prefs[1].value, true);
      expect(prefs.prefs[2].value, 30);
    });

    test('KomaDatabase.runInTransaction rolls back SQLite writes on error',
        () async {
      final dir = await Directory.systemTemp.createTemp('koma_tx_');
      addTearDown(() => dir.delete(recursive: true));
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: '${dir.path}/tx.db',
      );
      addTearDown(db.close);
      final store = BookmarkStore(db: db);
      final chStore = ChapterStore(database: db);

      await store.upsertBookmark(Bookmark(key: 'orig', title: 'Original'));
      await chStore.setBookmarked('orig', 'c1', bookmarked: true);

      await expectLater(
        db.runInTransaction(() async {
          await store.deleteAllBookmarks(const ['orig']);
          await chStore.deleteAll();
          throw StateError('simulated crash mid-restore');
        }),
        throwsA(isA<StateError>()),
      );

      final reopened = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: '${dir.path}/tx.db',
      );
      addTearDown(reopened.close);
      final raw = await (await reopened.open())!.query(
        KomaDatabase.tableBookmarks,
      );
      expect(raw.length, 1);
      expect(raw.first['key'], 'orig');
      final chRows = await ChapterStore(database: reopened).byChapterId('orig');
      expect(chRows['c1']?.bookmarked, isTrue);
    });

    test('verifyWrittenBackupFile rejects empty and corrupt backup files',
        () async {
      final dir = await Directory.systemTemp.createTemp('koma_bk_verify_');
      addTearDown(() => dir.delete(recursive: true));
      final empty = File('${dir.path}/empty.tachibk')..writeAsBytesSync(const []);
      await expectLater(
        AutoBackupService.verifyWrittenBackupFile(
          empty,
          format: AutoBackupFormat.tachibk,
        ),
        throwsA(isA<BackupFormatException>()),
      );

      final corrupt = File('${dir.path}/bad.tachibk')
        ..writeAsBytesSync(const [1, 2, 3, 4]);
      await expectLater(
        AutoBackupService.verifyWrittenBackupFile(
          corrupt,
          format: AutoBackupFormat.tachibk,
        ),
        throwsA(isA<Object>()),
      );
    });
  });
}
