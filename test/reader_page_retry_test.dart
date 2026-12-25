import 'dart:async';
import 'dart:typed_data';

import 'package:file/file.dart' as fs;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Cache manager whose downloads always fail asynchronously through the
/// normal [BaseCacheManager.getFileStream] path - the same route a real
/// network failure takes - so page images render the failure affordance
/// deterministically inside the FakeAsync test zone.
class _FailingCacheManager implements BaseCacheManager {
  static final _error = Exception('test: page download failed');

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    await Future<void>.delayed(Duration.zero);
    throw _error;
  }

  @override
  Future<fs.File> getSingleFile(String url,
          {String? key, Map<String, String>? headers}) =>
      Future<fs.File>.error(_error);

  @override
  Stream<FileInfo> getFile(String url,
          {String? key, Map<String, String>? headers}) =>
      Stream<FileInfo>.error(_error);

  @override
  Future<FileInfo> downloadFile(String url,
          {String? key,
          Map<String, String>? authHeaders,
          bool force = false}) =>
      Future<FileInfo>.error(_error);

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      null;

  @override
  Future<FileInfo?> getFileFromMemory(String key) async => null;

  @override
  Future<fs.File> putFile(String url, Uint8List fileBytes,
          {String? key,
          String? eTag,
          Duration maxAge = const Duration(days: 30),
          String fileExtension = 'file'}) =>
      Future<fs.File>.error(_error);

  @override
  Future<fs.File> putFileStream(String url, Stream<List<int>> source,
          {String? key,
          String? eTag,
          Duration maxAge = const Duration(days: 30),
          String fileExtension = 'file'}) =>
      Future<fs.File>.error(_error);

  @override
  Future<void> removeFile(String key) async {}

  @override
  Future<void> emptyCache() async {}

  @override
  Future<void> dispose() async {}
}

/// One chapter of three pages whose images can never load.
class _PageSource extends ChapterSource {
  @override
  String get id => 'source_beta';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
            id: 'c1',
            number: 1,
            title: 'Chapter 1',
            publishedAt: DateTime(2025, 2, 6, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.invalid/p0.jpg',
        'https://example.invalid/p1.jpg',
        'https://example.invalid/p2.jpg',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async {
    return const [];
  }

  @override
  Future<SourceFeedPage> discover(
      {int page = 1,
      SourceFeed feed = SourceFeed.latest,
      Map<String, dynamic> extraParams = const {}}) async {
    return const SourceFeedPage.empty();
  }
}

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

/// Retry button key for logical page [page] at reload generation [gen].
Finder _retryButton(int page, int gen) =>
    find.byKey(ValueKey('reader_page_retry_$page-$gen'));

Future<void> _pump(WidgetTester tester, {bool vertical = false}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(
      vertical ? {'reader_mode': 'vertical'} : {});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
    ],
    child: MaterialApp(
      home: ReaderScreen(
        source: _PageSource(),
        entry: _entry,
        pageCacheManager: _FailingCacheManager(),
      ),
    ),
  ));
  // Let the chapter list + page batch land, then the image loads fail
  // through the failing cache manager. Explicit pumps, NOT pumpAndSettle:
  // looping loaders never settle in this screen.
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('paged mode: failed page offers Retry and reloads that page',
      (tester) async {
    await _pump(tester);

    // The failure affordance replaces the page body.
    expect(find.text('Page failed to load'), findsOneWidget);
    expect(_retryButton(0, 0), findsOneWidget);

    // Tapping Retry re-attempts THIS page under a new generation key.
    await tester.tap(_retryButton(0, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_retryButton(0, 1), findsOneWidget);

    // Position and chrome untouched: still page 1 of 3.
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('vertical mode: failed page offers Retry and reloads that page',
      (tester) async {
    await _pump(tester, vertical: true);

    // The failure affordance of THIS page replaces its body. The vertical
    // list also builds the next tile (it is partly on screen), and that one
    // may fail too - so the assertion is scoped to the page under test.
    expect(
      find.descendant(
        of: find.ancestor(
          of: _retryButton(0, 0),
          matching: find.byType(ReaderPageRetryView),
        ),
        matching: find.text('Page failed to load'),
      ),
      findsOneWidget,
    );
    expect(_retryButton(0, 0), findsOneWidget);

    await tester.tap(_retryButton(0, 0));
    // The panel the reader tapped leaves on the first frame - the reload
    // publishes its loading state before it starts - and only comes back
    // (under the new generation) once the retried image has settled again.
    await tester.pump(const Duration(milliseconds: 100));
    expect(_retryButton(0, 0), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_retryButton(0, 1), findsOneWidget);

    // Still in scroll mode on the same page.
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('vertical mode: tapping retry on page 1 triggers retry for page 1',
      (tester) async {
    await _pump(tester, vertical: true);

    // Scroll down so page 1 is visible on screen
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(_retryButton(1, 0), findsOneWidget);

    await tester.tap(_retryButton(1, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(_retryButton(1, 1), findsOneWidget);
  });

  testWidgets('retry rotates to fallback mirror url when source supports it',
      (tester) async {
    final failingManager = _FailingCacheManager();
    final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore());

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: _PageSourceWithFallback(),
          entry: _entry,
          pageCacheManager: failingManager,
        ),
      ),
    ));

    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(_retryButton(0, 0), findsOneWidget);
    // Initial page image key has original url
    expect(
      find.byKey(const ValueKey('https://example.invalid/p0.jpg#0')),
      findsOneWidget,
    );

    // Tap retry
    await tester.tap(_retryButton(0, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // Page image key is now updated to the rotated mirror URL
    expect(
      find.byKey(const ValueKey('https://example.invalid/p0.jpg#mirror1#1')),
      findsOneWidget,
    );
  });

  testWidgets('tapping Retry swaps the failed panel for a spinner immediately',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: _PageSource(),
          entry: _entry,
          pageCacheManager: _SlowRetryCacheManager(),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Page failed to load'), findsOneWidget);

    // One frame after the tap the failure panel is gone and the page is
    // visibly loading - the cache eviction it used to wait on takes 300ms,
    // so this can only pass when the reload is published first.
    await tester.tap(_retryButton(0, 0));
    await tester.pump();
    expect(find.text('Page failed to load'), findsNothing);
    expect(
      find.byKey(const ValueKey('reader_page_loading')),
      findsOneWidget,
    );

    // The reload itself still runs to completion.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(_retryButton(0, 1), findsOneWidget);
  });

  testWidgets('tapping Retry does NOT reveal top and bottom bars',
      (tester) async {
    await _pump(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugOverlayVisible, isFalse);

    await tester.tap(_retryButton(0, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(state.debugOverlayVisible, isFalse);
  });
}

/// Keeps the retried page in flight long enough to see the loading state, and
/// takes its time dropping the failed copy - the exact window where a Retry
/// tap used to look like it did nothing.
class _SlowRetryCacheManager extends _FailingCacheManager {
  static const _loadDelay = Duration(milliseconds: 600);
  static const _evictDelay = Duration(milliseconds: 300);

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    await Future<void>.delayed(_loadDelay);
    throw Exception('test: slow page failure');
  }

  @override
  Future<void> removeFile(String key) async {
    await Future<void>.delayed(_evictDelay);
  }
}

class _PageSourceWithFallback extends _PageSource {
  @override
  String fallbackPageUrl(String url, int attempt) => '$url#mirror$attempt';
}

