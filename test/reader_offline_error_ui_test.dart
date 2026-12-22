import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _TestPagesSource extends ChapterSource {
  _TestPagesSource({
    required this.chapterList,
    required this.onPages,
  });

  final List<Chapter> chapterList;
  final Future<List<String>> Function(Chapter chapter) onPages;

  @override
  String get id => 'source_beta';
  @override
  String get name => 'SourceBeta';
  @override
  String get keyPrefix => 'md';
  @override
  String? seriesUrl(SourceEntry entry) => 'https://source_beta.org/title/${entry.key}';
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => chapterList;
  @override
  Future<List<String>> pages(Chapter chapter) => onPages(chapter);
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
}

const _entry = SourceEntry(
  sourceId: 'source_beta',
  key: 'S1',
  title: 'Soloist',
  coverUrl: '',
);

final _ch1 = Chapter(
  id: 'c1',
  number: 1,
  title: 'Chapter 1',
  publishedAt: DateTime(2025, 2, 1),
);

final _ch2 = Chapter(
  id: 'c2',
  number: 2,
  title: 'Chapter 2',
  publishedAt: DateTime(2025, 2, 8),
);

void main() {
  late Directory root;
  late DownloadStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('reader_offline_error_ui');
    store = DownloadStore();
    await store.load();
    onlineCheckOverride = null;
  });

  tearDown(() async {
    onlineCheckOverride = null;
    DownloadAwareCacheManager.instance = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets(
    'offline undownloaded chapter with other downloads shows End of downloaded chapters, hides Open series page, and keeps Back to Details tappable',
    (tester) async {
      onlineCheckOverride = () async => false;

      await store.recordTitle(
        'mdS1',
        sourceId: 'source_beta',
        title: 'Soloist',
        coverUrl: '',
      );
      await store.recordChapter(
        'mdS1',
        'c1',
        pages: const ['https://img.example.com/p0.jpg'],
        bytes: 1024,
        number: 1,
        label: 'Chapter 1',
      );
      DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
        store: store,
        root: root,
      );

      final source = _TestPagesSource(
        chapterList: [_ch1, _ch2],
        onPages: (_) async => const [],
      );
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      var popped = false;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    await Navigator.of(ctx).push(
                      MaterialPageRoute(
                        builder: (_) => ReaderScreen(
                          source: source,
                          entry: _entry,
                          initialChapters: [_ch1, _ch2],
                          initialChapterIndex: 1,
                        ),
                      ),
                    );
                    popped = true;
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('End of downloaded chapters'), findsOneWidget);
      expect(find.textContaining("isn't downloaded yet"), findsOneWidget);
      expect(find.text('This chapter has no pages yet.'), findsNothing);
      expect(find.text('Open series page'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Back to Details'), findsOneWidget);

      await tester.tap(find.text('Back to Details'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(popped, isTrue);
    },
  );

  testWidgets(
    'offline undownloaded chapter with zero downloads shows No chapter downloaded and hides Open series page',
    (tester) async {
      onlineCheckOverride = () async => false;

      final source = _TestPagesSource(
        chapterList: [_ch1],
        onPages: (_) async => throw const SocketException('Network unreachable'),
      );
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: ReaderScreen(
              source: source,
              entry: _entry,
              initialChapters: [_ch1],
              initialChapterIndex: 0,
            ),
          ),
        ),
      );

      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('No chapter downloaded'), findsOneWidget);
      expect(find.textContaining("You're offline"), findsOneWidget);
      expect(find.text('Open series page'), findsNothing);
    },
  );

  testWidgets(
    'known-offline monitor short-circuits directly to No chapter downloaded without calling source.pages',
    (tester) async {
      onlineCheckOverride = () async => false;
      final controller = StreamController<List<ConnectivityResult>>();
      final monitor = ConnectivityMonitor(streamOverride: controller.stream)
        ..start();
      controller.add([ConnectivityResult.none]);
      await Future<void>.microtask(() {});
      addTearDown(() async {
        await monitor.dispose();
        await controller.close();
      });

      var pagesCalled = 0;
      final source = _TestPagesSource(
        chapterList: [_ch1],
        onPages: (_) async {
          pagesCalled++;
          throw StateError('should not fetch pages while known offline');
        },
      );
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ConnectivityMonitor>.value(value: monitor),
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: ReaderScreen(
              source: source,
              entry: _entry,
              initialChapters: [_ch1],
              initialChapterIndex: 0,
            ),
          ),
        ),
      );

      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(pagesCalled, 0);
      expect(find.text('No chapter downloaded'), findsOneWidget);
      expect(find.text('Open series page'), findsNothing);
    },
  );

  testWidgets(
    'online reader error renders Retry, Back to Details, and Open series page with uniform equal width and 44dp height',
    (tester) async {
      onlineCheckOverride = () async => true;

      final source = _TestPagesSource(
        chapterList: [_ch1],
        onPages: (_) async => const [],
      );
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: ReaderScreen(
              source: source,
              entry: _entry,
              initialChapters: [_ch1],
              initialChapterIndex: 0,
            ),
          ),
        ),
      );

      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('Chapter unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Back to Details'), findsOneWidget);
      expect(find.text('Open series page'), findsOneWidget);

      final retryBox = tester.getSize(
        find.byKey(const ValueKey('reader_error_retry_button')),
      );
      final backBox = tester.getSize(
        find.byKey(const ValueKey('reader_error_back_button')),
      );
      final seriesBox = tester.getSize(
        find.byKey(const ValueKey('reader_error_series_button')),
      );

      expect(retryBox.width, closeTo(backBox.width, 0.5));
      expect(backBox.width, closeTo(seriesBox.width, 0.5));
      expect(retryBox.height, closeTo(44, 0.5));
      expect(backBox.height, closeTo(44, 0.5));
      expect(seriesBox.height, closeTo(44, 0.5));
    },
  );
}
