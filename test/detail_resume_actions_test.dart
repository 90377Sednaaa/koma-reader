import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};
  final mappings = <String, TrackerMangaMapping>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts['$uid/$trackerId'];

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async =>
      accounts['$uid/${account.trackerId}'] = account;

  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove('$uid/$trackerId');

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId) async {
    await Future<void>.delayed(Duration.zero);
    return [...mappings.values.where((m) => m.tracker == trackerId)];
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;

  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

/// Two-chapter source so the detail screen has real rows to long-press.
class _ChapterSource extends ChapterSource {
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
            publishedAt: DateTime(2025, 2, 5, 9, 30)),
        Chapter(
            id: 'c2',
            number: 2,
            title: 'Chapter 2',
            publishedAt: DateTime(2025, 2, 6, 14, 30)),
      ];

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

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

class _EmptyChapterSource extends ChapterSource {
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
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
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
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

class _RecordingBookmarks extends BookmarkProvider {
  _RecordingBookmarks({required super.uid})
      : super(store: _FakeFirestore(), localProgress: LocalProgressStore());

  final clearPinCalls = <String>[];

  @override
  Future<void> clearPin({required String key}) {
    clearPinCalls.add(key);
    return super.clearPin(key: key);
  }
}

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

void main() {
  late _MemRepo repo;
  late _RecordingBookmarks bookmarks;
  TrackerProvider? tracker;

  setUp(() async {
    // Pin the date-format locale so the "Updated at" expectation is
    // deterministic no matter which machine runs the tests.
    Intl.defaultLocale = 'en_US';
    addTearDown(() => Intl.defaultLocale = null);
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    bookmarks = _RecordingBookmarks(uid: 'u');
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 'S1',
        title: 'One Piece',
        coverUrl: '');
    // Progress at Ch. 1, resume pin at Ch. 2: the pin MUST win the
    // resolved resume index handed to the reader.
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'One Piece', coverUrl: ''),
      keyOverride: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      chapterId: 'c1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 0,
      totalPages: 10,
    );
    await bookmarks.setPinnedChapter(
        key: 'mdS1', chapterId: 'c2', chapterIndex: 1);
  });

  Widget pump(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tracker = TrackerProvider(
        uid: 'u',
        bookmarks: bookmarks,
        repository: repo,
        tokenStore: _tokensWith({}));
    tracker!.startListening();
    const pending = SourceEntry(
        sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker!),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [_ChapterSource()])),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: const RouteSettings(arguments: pending),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );
  }

  Future<void> settleFrames(WidgetTester tester) async {
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('Continue button shows where the resume point lands (the pin)',
      (tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    // Last read is Ch. 1 but the pin at Ch. 2 wins the resume index - the
    // floating button must say Continue - Ch. 2, not the last-read label,
    // and never the unread Start.
    expect(find.text('Continue - Ch. 2'), findsOneWidget);
    expect(find.text('Continue - Ch. 1'), findsNothing);
    expect(find.text('Start'), findsNothing);
    // The pinned row carries the inline pin marker beside the chapter label.
    expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
    // The pill must be wide enough for the WHOLE label - the measured
    // width has to match the rendered glyphs or the text truncates
    // (regression guard for the font-mismatch ellipsis bug).
    final RenderParagraph labelParagraph = tester.renderObject<RenderParagraph>(
      find.text('Continue - Ch. 2'),
    );
    expect(
      labelParagraph.getMaxIntrinsicWidth(labelParagraph.size.height),
      lessThanOrEqualTo(labelParagraph.size.width + 0.1),
    );
  });

  testWidgets('Continue label shows chapter only and omits saved page number',
      (tester) async {
    // Mid-chapter on Ch. 1 (page index 7 of 10 -> "p.8"), no pin. The FAB
    // displays only the chapter ('Continue - Ch. 1') without '- p.8' while
    // still resuming at the saved page when tapped.
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'One Piece', coverUrl: ''),
      keyOverride: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      chapterId: 'c1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 7,
      totalPages: 10,
    );
    await bookmarks.clearPin(key: 'mdS1');

    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    expect(find.text('Continue - Ch. 1'), findsOneWidget);
    expect(find.textContaining('- p.8'), findsNothing);
  });

  testWidgets('Continue resumes a finished chapter from its first page',
      (tester) async {
    // A finished chapter stores its LAST page as the position, which sits right
    // next to the FINISHED transition: resuming there opens the reader onto the
    // panel and reads as "the chapter never started".
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'One Piece', coverUrl: ''),
      keyOverride: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      chapterId: 'c1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 9,
      totalPages: 10,
      chapterCompleted: true,
    );
    await bookmarks.clearPin(key: 'mdS1');

    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    await tester.tap(find.byKey(const Key('detail_continue_fab')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final reader = tester.widget<ReaderScreen>(find.byType(ReaderScreen));
    expect(reader.resumePage, 0,
        reason: 'a finished chapter must not resume onto its last page');
  });

  group('formatUpdatedAt', () {
    test('always includes the year and omits publication time', () {
      final now = DateTime.now();
      final label = formatUpdatedAt(DateTime(now.year, 8, 27, 12));
      expect(label, equals('Aug 27, ${now.year}'),
          reason: 'the year must be included and publication time omitted');
      expect(formatUpdatedAt(DateTime(2025, 2, 6, 14, 30)),
          equals('Feb 6, 2025'));
    });
  });

  testWidgets('the details card surfaces the newest chapter as Updated at',
      (tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    // Ch. 2 (c2) is the newest chapter, so its publish date powers the
    // "Updated at" row on the details card (date only, no time).
    expect(find.text('Updated at'), findsOneWidget);
    final updatedRow = find.ancestor(
      of: find.text('Updated at'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: updatedRow, matching: find.text('Feb 6, 2025')),
      findsOneWidget,
    );
    expect(find.textContaining('2:30'), findsNothing);
  });

  testWidgets('long-press sheet offers Remove continue point and clears it',
      (tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    // The pinned row shows the move option; the sheet must also offer
    // removing the continue point entirely.
    await tester.longPress(find.text('Ch. 2'));
    await settleFrames(tester);

    expect(find.byTooltip('Remove continue point'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove continue point'));
    await settleFrames(tester);

    expect(bookmarks.clearPinCalls, contains('mdS1'));
    // Without a pin the resume index falls back to the last-read chapter.
    expect(find.text('Continue - Ch. 1'), findsOneWidget);
    expect(find.text('Continue - Ch. 2'), findsNothing);
    // And the pin marker is gone from the chapter rows.
    expect(find.byIcon(Icons.push_pin_rounded), findsNothing);
  });

  testWidgets('tapping Start FAB when chapters are empty opens reader with initialChapterIndex null', (tester) async {
    final catalog = CatalogProvider(chapterSources: [_EmptyChapterSource()]);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker!),
        ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: const RouteSettings(
                  arguments: SourceEntry(sourceId: 'source_beta', key: 'S9', title: 'One Piece', coverUrl: ''),
                ),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ));
    await settleFrames(tester);

    expect(find.text('Start'), findsOneWidget);
    await tester.tap(find.text('Start'));
    await settleFrames(tester);

    final reader = tester.widget<ReaderScreen>(find.byType(ReaderScreen));
    expect(reader.initialChapterIndex, isNull);
  });

  testWidgets(
      'quick action read FAB uses squircle box with 16dp rounded corners',
      (tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    final fabMaterial = find.byWidgetPredicate((widget) =>
        widget is Material &&
        widget.shape is RoundedRectangleBorder &&
        ((widget.shape as RoundedRectangleBorder).borderRadius ==
            BorderRadius.circular(16)));
    expect(fabMaterial, findsOneWidget);
  });
}