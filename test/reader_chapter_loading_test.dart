import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/chapter_view_options.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_prewarm_service.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/chapter_view_preferences.dart';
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

/// A saved row plus a deliberately slow write. The old reader awaited this
/// write before it even asked the source for the next chapter's page list,
/// so a cold chapter switch spent the whole write doing nothing on screen.
class _SlowFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => Stream<List<Bookmark>>.value([
        Bookmark(
          key: 'mdS1',
          title: 'Soloist',
          sourceId: 'source_beta',
          sourceKey: 'S1',
          lastChapterId: 'c1',
          lastChapterLabel: 'Ch. 1',
          totalPages: 3,
          chapterCount: 3,
        ),
      ]);

  @override
  Future<void> upsertBookmark(Bookmark bookmark) =>
      Future<void>.delayed(const Duration(milliseconds: 600));

  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Three chapters. Chapter two and three page lists are gated so a test can
/// hold a chapter switch in flight and inspect what the reader shows.
class _GatedSource extends ChapterSource {
  final Completer<List<String>> chapterTwo = Completer<List<String>>();
  final Completer<List<String>> chapterThree = Completer<List<String>>();
  final List<String> requested = [];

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
        for (var i = 1; i <= 3; i++)
          Chapter(
            id: 'c$i',
            number: i.toDouble(),
            title: 'Chapter $i',
            publishedAt: DateTime(2025, 2, 4 + i),
          ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) {
    requested.add(chapter.id);
    if (chapter.id == 'c2') return chapterTwo.future;
    if (chapter.id == 'c3') return chapterThree.future;
    return Future<List<String>>.value([
      for (var i = 0; i < 3; i++) 'https://example.com/p${chapter.id}-$i.jpg',
    ]);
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

  static List<String> threePages(String id) => [
        for (var i = 0; i < 3; i++) 'https://example.com/p$id-$i.jpg',
      ];
}

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

const _bannerKey = ValueKey('reader_chapter_loading_banner');

Future<void> _pumpReader(
  WidgetTester tester,
  _GatedSource source, {
  bool slowWrites = false,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final bookmarks = BookmarkProvider(
    uid: 'u',
    store: slowWrites ? _SlowFirestore() : _FakeFirestore(),
    localProgress: LocalProgressStore(),
  );
  bookmarks.startListening();
  await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
    value: bookmarks,
    child: MaterialApp(home: ReaderScreen(source: source, entry: _entry)),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _settleSwitch(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 300));
  // _waitForPagerIdle has an 800ms safety net; clear it deterministically.
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  setUp(() {
    // The prewarm cache is process-global: a chapter completed by an earlier
    // test would otherwise open warm here and never show a loading banner.
    ChapterPrewarmService.instance.clear();
  });

  testWidgets('an uncached chapter switch shows a loading banner without '
      'blanking the current chapter', (tester) async {
    final source = _GatedSource();
    await _pumpReader(tester, source);

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, 0);
    expect(state.debugLoadingChapterLabel, isNull);

    unawaited(state.debugOpenChapter(1));
    await tester.pump();

    expect(find.byKey(_bannerKey), findsOneWidget);
    expect(find.text('Loading Ch. 2…'), findsOneWidget);
    expect(state.debugLoadingChapterLabel, 'Ch. 2');
    // The outgoing chapter is still on screen behind the banner.
    expect(find.text('1/3'), findsOneWidget);

    source.chapterTwo.complete(_GatedSource.threePages('c2'));
    await _settleSwitch(tester);

    expect(find.byKey(_bannerKey), findsNothing);
    expect(state.debugLoadingChapterLabel, isNull);
    expect(state.debugChapterIndex, 1);
  });

  testWidgets('a chapter that takes longer than three seconds says so',
      (tester) async {
    final source = _GatedSource();
    await _pumpReader(tester, source);

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    unawaited(state.debugOpenChapter(1));
    await tester.pump();

    expect(state.debugChapterLoadSlow, isFalse);
    await tester.pump(const Duration(seconds: 3));

    expect(state.debugChapterLoadSlow, isTrue);
    expect(find.text('Still loading Ch. 2…'), findsOneWidget);

    source.chapterTwo.complete(_GatedSource.threePages('c2'));
    await _settleSwitch(tester);
    expect(find.byKey(_bannerKey), findsNothing);
  });

  testWidgets('the page-list request starts before a slow progress write '
      'finishes', (tester) async {
    final source = _GatedSource();
    await _pumpReader(tester, source, slowWrites: true);

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    // Chapter three is NOT a neighbour of chapter one, so nothing has asked
    // for its page list yet.
    expect(source.requested, isNot(contains('c3')));

    unawaited(state.debugOpenChapter(2));
    // No time advanced: a 600ms Firestore write cannot have completed.
    await tester.pump();

    expect(source.requested, contains('c3'),
        reason: 'the fetch must not wait behind the progress write');
    expect(find.byKey(_bannerKey), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    source.chapterThree.complete(_GatedSource.threePages('c3'));
    await _settleSwitch(tester);
    expect(find.byKey(_bannerKey), findsNothing);
  });

  testWidgets('a stalled page-list request times out into a retryable error',
      (tester) async {
    final source = _GatedSource();
    await _pumpReader(tester, source);

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    unawaited(state.debugOpenChapter(1));
    await tester.pump();
    expect(find.byKey(_bannerKey), findsOneWidget);

    // 25s reader-level bound. The gated future never resolves.
    await tester.pump(const Duration(seconds: 26));

    expect(find.byKey(_bannerKey), findsNothing);
    expect(find.textContaining('taking too long'), findsOneWidget);
    expect(state.debugLoadingChapterLabel, isNull);
  });

  group('Chapter View filter enforcement in ReaderScreen', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('reader_filter_test');
    });

    tearDown(() async {
      DownloadAwareCacheManager.instance = null;
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    testWidgets(
        'hiddenOrigins filters out Official chapters across live refresh and navigation',
        (tester) async {
      final source = _MixedOriginSource();
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();

      await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: ReaderScreen(
            source: source,
            entry: _entry,
            initialChapters: source.seedChapters,
            allChapters: source.seedChapters,
            hiddenOrigins: const {kOfficialOrigin},
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      // Only unofficial chapters survive even after _loadChapters fetches all 4.
      expect(
        state.debugChapters?.map((c) => c.id).toList(),
        ['u1', 'u2'],
      );
      expect(state.debugChapterIndex, 0);

      // Stepping to next chapter goes straight to u2, never o1 or o2.
      await state.debugOpenChapter(1);
      await _settleSwitch(tester);
      expect(state.debugChapterIndex, 1);

      // Saved bookmark index maps back to canonical unfiltered index (3 for u2)
      // so toggling filters later never corrupts reading position.
      final progress = bookmarks.progressFor('mdS1');
      expect(progress?.lastChapterId, 'u2');
      expect(progress?.lastChapterIndex, 3);
      expect(progress?.chapterCount, 4);
    });

    testWidgets(
        'downloadedOnly restricts reader chapters to downloaded ones only',
        (tester) async {
      final source = _MixedOriginSource();
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();
      final store = DownloadStore();
      await store.load();
      await store.recordTitle(
        'mdS1',
        sourceId: 'source_beta',
        title: 'Soloist',
        coverUrl: '',
      );
      await store.recordChapter(
        'mdS1',
        'u1',
        label: 'Ch. 1',
        number: 1,
        pages: const [
          'https://example.com/u1-0.jpg',
          'https://example.com/u1-1.jpg',
        ],
        bytes: 2,
      );
      DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
        store: store,
        root: tempRoot,
      );

      await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: ReaderScreen(
            source: source,
            entry: _entry,
            downloadedOnly: true,
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.debugChapters?.map((c) => c.id).toList(), ['u1']);
    });

    testWidgets(
        'adopts persisted per-title ChapterViewPreferences when opened directly',
        (tester) async {
      final source = _MixedOriginSource();
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = ChapterViewPreferencesStore();
      await prefs.save(
        'mdS1',
        const ChapterViewOptions(hiddenOrigins: {kOfficialOrigin}),
      );

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();

      await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: ReaderScreen(source: source, entry: _entry),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.debugChapters?.map((c) => c.id).toList(), ['u1', 'u2']);
    });

    testWidgets(
        'shows clear filter message when active filters hide every chapter',
        (tester) async {
      final source = _MixedOriginSource();
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();

      await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: ReaderScreen(
            source: source,
            entry: _entry,
            hiddenOrigins: const {kOfficialOrigin, kUnofficialOrigin},
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Chapter view filter'), findsOneWidget);
    });
  });
}

class _MixedOriginSource extends ChapterSource {
  final List<Chapter> seedChapters = const [
    Chapter(id: 'o1', number: 1, title: 'Ch. 1', official: true),
    Chapter(id: 'u1', number: 1, title: 'Ch. 1', official: false),
    Chapter(id: 'o2', number: 2, title: 'Ch. 2', official: true),
    Chapter(id: 'u2', number: 2, title: 'Ch. 2', official: false),
  ];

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
  Future<List<Chapter>> chapters(SourceEntry entry) async => seedChapters;

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/${chapter.id}-0.jpg',
        'https://example.com/${chapter.id}-1.jpg',
      ];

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
