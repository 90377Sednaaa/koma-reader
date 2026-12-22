import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';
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

/// Three pages of one chapter; [pages] calls are counted to prove the
/// reader never touches the network for a downloaded chapter.
class _CountingSource extends ChapterSource {
  int pagesCallCount = 0;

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
  Future<List<String>> pages(Chapter chapter) async {
    pagesCallCount++;
    return [
      'https://img.example.com/p0.jpg',
      'https://img.example.com/p1.jpg',
      'https://img.example.com/p2.jpg',
    ];
  }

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

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

void main() {
  late Directory root;
  late DownloadStore store;
  late _CountingSource source;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('reader_offline_test');
    store = DownloadStore();
    await store.load();
    source = _CountingSource();
  });

  tearDown(() async {
    DownloadAwareCacheManager.instance = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets('downloaded chapter opens with zero source.pages calls',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Reader bookmark key = 'md' + entry key.
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Chapter 1',
        number: 1,
        pages: [
          'https://img.example.com/p0.jpg',
          'https://img.example.com/p1.jpg',
          'https://img.example.com/p2.jpg',
        ],
        bytes: 3);
    DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
      store: store,
      root: root,
    );

    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(source: source, entry: _entry),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Page list came from the registry, not the source.
    expect(source.pagesCallCount, 0);
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('non-downloaded chapters still resolve through the source',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
      store: store,
      root: root,
    );

    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(source: source, entry: _entry),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(source.pagesCallCount, 1);
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('offline reader falls back to DownloadStore chapters when source.chapters throws',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final throwingSource = _ThrowingChaptersSource();
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Chapter 1',
        number: 1,
        pages: [
          'https://img.example.com/p0.jpg',
          'https://img.example.com/p1.jpg',
        ],
        bytes: 2);

    DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
      store: store,
      root: root,
    );

    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(source: throwingSource, entry: _entry),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Could not load chapters'), findsNothing);
    expect(find.text('1/2'), findsOneWidget);
    expect(throwingSource.pagesCallCount, 0);
  });

  testWidgets('offline reader uses initialChapters passed from detail screen when source throws',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final throwingSource = _ThrowingChaptersSource();
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Chapter 1',
        number: 1,
        pages: [
          'https://img.example.com/p0.jpg',
          'https://img.example.com/p1.jpg',
        ],
        bytes: 2);

    DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
      store: store,
      root: root,
    );

    final initial = [
      Chapter(
          id: 'c1',
          number: 1,
          title: 'Chapter 1',
          publishedAt: DateTime(2025, 2, 6)),
    ];

    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
            source: throwingSource, entry: _entry, initialChapters: initial),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Could not load chapters'), findsNothing);
    expect(find.text('1/2'), findsOneWidget);
    expect(throwingSource.pagesCallCount, 0);
  });

  testWidgets('reader pops cleanly even when Firestore progress write hangs',
      (tester) async {
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _HangingFirestore(),
      localProgress: LocalProgressStore(),
    );

    var popped = false;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                await Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) => ReaderScreen(
                      source: source,
                      entry: _entry,
                    ),
                  ),
                );
                popped = true;
              },
              child: const Text('Open Reader'),
            ),
          ),
        ),
      ),
    ));

    // Tap to open reader
    await tester.tap(find.text('Open Reader'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ReaderScreen), findsOneWidget);

    // Trigger back pop gesture/button
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    // Call handlePop directly
    state.handlePopForTest();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(popped, isTrue);
    expect(find.byType(ReaderScreen), findsNothing);
  });

  testWidgets('reader error screen provides back to details affordance',
      (tester) async {
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    var popped = false;
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                await Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) => ReaderScreen(
                      source: _ThrowingChaptersSource(),
                      entry: _entry,
                    ),
                  ),
                );
                popped = true;
              },
              child: const Text('Open Reader'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open Reader'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Back to Details'), findsOneWidget);
    await tester.tap(find.text('Back to Details'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(popped, isTrue);
    expect(find.byType(ReaderScreen), findsNothing);
  });
}

class _HangingFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) {
    // Hangs indefinitely
    return Completer<void>().future;
  }
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _ThrowingChaptersSource extends ChapterSource {
  int pagesCallCount = 0;
  int chaptersCallCount = 0;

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
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCallCount++;
    throw const SocketException('Failed host lookup');
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    pagesCallCount++;
    throw const SocketException('Offline');
  }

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
