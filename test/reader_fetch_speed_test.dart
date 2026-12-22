import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/chapter_record.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

class _NoopBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _GatedChapterListSource extends ChapterSource {
  _GatedChapterListSource({required this.chaptersCompleter});

  final Completer<List<Chapter>> chaptersCompleter;
  final List<Chapter> requestedPagesFor = [];

  @override
  String get id => 'slow_src';
  @override
  String get name => 'Slow';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) => chaptersCompleter.future;

  @override
  Future<List<String>> pages(Chapter chapter) async {
    requestedPagesFor.add(chapter);
    return [
      'https://example.com/${chapter.id}/p1.jpg',
      'https://example.com/${chapter.id}/p2.jpg',
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

class _InMemoryChapterStore extends ChapterStore {
  final Map<String, List<Chapter>> _byKey = {};

  @override
  Future<List<Chapter>> cachedChaptersFor(String bookmarkKey) async =>
      List<Chapter>.from(_byKey[bookmarkKey] ?? const <Chapter>[]);

  @override
  Future<void> syncSourceChapters(
    String bookmarkKey,
    List<Chapter> chapters,
  ) async {
    _byKey[bookmarkKey] = List<Chapter>.from(chapters);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ChapterStore memo & SQLite v5 migration', () {
    test('upgrades a v4 chapters table by adding memo without losing progress',
        () async {
      final dir = Directory.systemTemp.createTempSync('koma_v4_');
      addTearDown(() {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final path = '${dir.path}/koma_store_v1.db';

      final v4 = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 4,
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
                PRIMARY KEY (bookmark_key, chapter_id)
              )
            ''');
          },
        ),
      );
      await v4.insert('chapters', {
        'bookmark_key': 'mdseries',
        'chapter_id': '/ch/1',
        'name': 'Ch. 1',
        'number': 1.0,
        'read': 1,
        'bookmarked': 1,
        'last_page_read': 14,
        'source_order': 0,
        'date_upload_ms': 1000,
        'last_read_ms': 2000,
        'read_duration_ms': 5000,
      });
      await v4.close();

      final db = KomaDatabase(factory: databaseFactoryFfi, pathOverride: path);
      final store = ChapterStore(database: db);

      // Existing row survived migration with null memo
      final before = await store.forBookmark('mdseries');
      expect(before, hasLength(1));
      expect(before.single.read, isTrue);
      expect(before.single.lastPageRead, 14);
      expect(before.single.memo, isNull);

      // syncSourceChapters populates memo while preserving read/bookmark/progress
      await store.syncSourceChapters('mdseries', [
        Chapter(
          id: '/ch/1',
          number: 1.0,
          title: 'Chapter 1',
          scanlator: 'Group A',
          publishedAt: DateTime.fromMillisecondsSinceEpoch(1000),
          memo: '{"token":"abc"}',
        ),
        Chapter(
          id: '/ch/2',
          number: 2.0,
          title: 'Chapter 2',
          memo: '{"token":"def"}',
        ),
      ]);

      final after = await store.forBookmark('mdseries');
      expect(after, hasLength(2));
      expect(after[0].read, isTrue);
      expect(after[0].bookmarked, isTrue);
      expect(after[0].lastPageRead, 14);
      expect(after[0].readDurationMs, 5000);
      expect(after[0].memo, '{"token":"abc"}');
      expect(after[1].memo, '{"token":"def"}');
      expect(after[1].sourceOrder, 1);

      final reconstructed = await store.cachedChaptersFor('mdseries');
      expect(reconstructed.map((c) => c.id), ['/ch/1', '/ch/2']);
      expect(reconstructed[0].memo, '{"token":"abc"}');
      expect(reconstructed[1].memo, '{"token":"def"}');

      await (await db.open())?.close();
    });

    test('ChapterRecord.mergedWith preserves existing memo when incoming memo is null',
        () {
      const stored = ChapterRecord(
        bookmarkKey: 'k1',
        chapterId: '/ch/1',
        name: 'Ch. 1',
        number: 1,
        memo: '{"k":"v"}',
      );
      const sparse = ChapterRecord(
        bookmarkKey: 'k1',
        chapterId: '/ch/1',
        read: true,
      );
      final merged = stored.mergedWith(sparse);
      expect(merged.read, isTrue);
      expect(merged.memo, '{"k":"v"}');
    });
  });

  group('ReaderScreen SQLite-first cold open', () {
    testWidgets(
        'opens page 1 immediately from ChapterStore while source.chapters() is still in flight',
        (tester) async {
      final store = _InMemoryChapterStore();
      await store.syncSourceChapters('mdtitle-1', const [
        Chapter(id: 'c1', number: 1.0, title: 'Ch. 1', memo: '{"m":1}'),
        Chapter(id: 'c2', number: 2.0, title: 'Ch. 2', memo: '{"m":2}'),
      ]);

      final chaptersCompleter = Completer<List<Chapter>>();
      final source = _GatedChapterListSource(
        chaptersCompleter: chaptersCompleter,
      );
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _NoopBookmarkStore(),
        localProgress: LocalProgressStore(),
      );

      await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: ReaderScreen(
            entry: const SourceEntry(
              sourceId: 'slow_src',
              key: 'title-1',
              title: 'Cached Title',
              coverUrl: 'https://example.com/c.jpg',
            ),
            source: source,
            chapterStore: store,
          ),
        ),
      ));

      // Let ChapterStore load + early page fetch run while source.chapters() is STILL pending.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      expect(chaptersCompleter.isCompleted, isFalse);
      expect(source.requestedPagesFor, isNotEmpty,
          reason:
              'Reader must fetch pages from ChapterStore before getChapters completes');
      expect(source.requestedPagesFor.first.id, 'c1');
      expect(source.requestedPagesFor.first.memo, '{"m":1}');
      expect(find.byType(MangaPagedViewer), findsOneWidget);

      // Now let the background chapter refresh arrive with a new chapter 3.
      chaptersCompleter.complete(const [
        Chapter(id: 'c1', number: 1.0, title: 'Ch. 1', memo: '{"m":1}'),
        Chapter(id: 'c2', number: 2.0, title: 'Ch. 2', memo: '{"m":2}'),
        Chapter(id: 'c3', number: 3.0, title: 'Ch. 3', memo: '{"m":3}'),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Background refresh persisted the newly discovered chapter 3 into ChapterStore.
      final persisted = await store.cachedChaptersFor('mdtitle-1');
      expect(persisted.map((c) => c.id), ['c1', 'c2', 'c3']);
      expect(persisted[2].memo, '{"m":3}');
    });
  });

  group('Batched resolvePageUrls IPC', () {
    const channel = MethodChannel('koma/mihon_extension');

    tearDown(() {
      MihonExtensionService.debugMockAndroid = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('MihonSourceAdapter.resolvePageUrls batches unresolved pages into one IPC call',
        () async {
      MihonExtensionService.debugMockAndroid = true;
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'resolvePageUrls') {
          return <int, String>{
            1: 'https://cdn.example/img1.jpg',
            2: 'https://cdn.example/img2.jpg',
          };
        }
        return null;
      });

      final adapter = MihonSourceAdapter(
        sourceId: '999',
        sourceName: 'BatchSource',
        baseUrl: 'https://example.com',
        lang: 'en',
        service: MihonExtensionService.instance,
      );

      final result = await adapter.resolvePageUrls(const [
        MihonPageRef(
          index: 0,
          pageUrl: 'https://example.com/p0',
          imageUrl: 'https://cdn.example/img0.jpg',
        ),
        MihonPageRef(index: 1, pageUrl: 'https://example.com/p1'),
        MihonPageRef(index: 2, pageUrl: 'https://example.com/p2'),
      ]);

      expect(result, {
        0: 'https://cdn.example/img0.jpg',
        1: 'https://cdn.example/img1.jpg',
        2: 'https://cdn.example/img2.jpg',
      });
      // Only 1 IPC hop for the 2 unresolved pages (page 0 was already resolved).
      expect(calls, hasLength(1));
      expect(calls.single.method, 'resolvePageUrls');
      final sentPages = (calls.single.arguments as Map)['pages'] as List;
      expect(sentPages, hasLength(2));
    });

    test('resolvePageUrls falls back to resolvePageUrl when host lacks batch method',
        () async {
      MihonExtensionService.debugMockAndroid = true;
      final singleCalls = <int>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'resolvePageUrls') {
          throw MissingPluginException('resolvePageUrls not implemented');
        }
        if (call.method == 'resolvePageUrl') {
          final idx = (call.arguments as Map)['index'] as int;
          singleCalls.add(idx);
          return 'https://cdn.example/fallback_$idx.jpg';
        }
        return null;
      });

      final resolved = await MihonExtensionService.instance.resolvePageUrls(
        sourceId: '999',
        pages: const [
          {'index': 1, 'url': 'https://example.com/p1'},
          {'index': 2, 'url': 'https://example.com/p2'},
        ],
      );

      expect(singleCalls, [1, 2]);
      expect(resolved, {
        1: 'https://cdn.example/fallback_1.jpg',
        2: 'https://cdn.example/fallback_2.jpg',
      });
    });
  });
}
