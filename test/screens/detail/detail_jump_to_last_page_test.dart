import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/chapter_page_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
    String uid,
    String trackerId,
  ) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
    String uid,
    String trackerId,
  ) async =>
      const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
    String uid,
    String trackerId,
    int trackerMangaId,
  ) async {}
}

class _LongChapterSource extends ChapterSource {
  _LongChapterSource(this.seedChapters, {this.similarEntries = const []});

  final List<Chapter> seedChapters;
  final List<SourceEntry> similarEntries;

  @override
  String get id => 'test_long_src';
  @override
  String get name => 'Long Source';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => seedChapters;

  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async => similarEntries;

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  testWidgets(
    'Jump to Page stays on partial last page (Page 9 of 9) when opened from bottom page selector',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      // 245 chapters at 30/page = 9 pages; pages 1..8 have 30 rows (~1800px),
      // page 9 (last page) has only 5 rows (~300px) -> Chapters 1..5.
      final chapters = List<Chapter>.generate(
        245,
        (i) => Chapter(
          id: 'ch_${i + 1}',
          number: (i + 1).toDouble(),
          title: 'Chapter ${i + 1}',
          publishedAt: DateTime(2025, 1, 1),
        ),
      );
      final source = _LongChapterSource(chapters);
      final entry = const SourceEntry(
        sourceId: 'test_long_src',
        key: 'long-series',
        title: 'Long Series',
        coverUrl: '',
      );

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _NoopBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();
      final catalog = CatalogProvider(chapterSources: [source]);
      final tokens = <String, String>{};
      final tracker = TrackerProvider(
        uid: 'u',
        bookmarks: bookmarks,
        repository: _MemRepo(),
        tokenStore: TrackerTokenStore(
          read: (k) async => tokens[k],
          write: (k, v) async => v == null ? tokens.remove(k) : tokens[k] = v,
          delete: (k) async => tokens.remove(k),
        ),
      );
      tracker.startListening();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
            ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  settings: RouteSettings(arguments: entry),
                  builder: (_) => const MangaDetailScreen(),
                ),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      // Page 1 displays newest chapters 216-245.
      expect(find.text('216-245'), findsAtLeastNWidgets(1));

      // Scroll down to the bottom page selector of Page 1 (~2000px down).
      final scrollView = find.byType(CustomScrollView).first;
      await tester.drag(scrollView, const Offset(0, -1800));
      await tester.pumpAndSettle();
      await tester.drag(scrollView, const Offset(0, -600));
      await tester.pumpAndSettle();

      // Open "Jump to Page" from the bottom page selector.
      final bottomRangePill = find.text('216-245').last;
      await tester.ensureVisible(bottomRangePill);
      await tester.pumpAndSettle();
      await tester.tap(bottomRangePill);
      await tester.pumpAndSettle();

      expect(find.byType(ChapterPagePickerSheet), findsOneWidget);
      expect(find.text('Jump to Page'), findsOneWidget);

      // Scroll inside the Jump to Page sheet to reveal Page 9 (last page).
      final pickerList = find.descendant(
        of: find.byType(ChapterPagePickerSheet),
        matching: find.byType(ListView),
      );
      await tester.drag(pickerList, const Offset(0, -600));
      await tester.pumpAndSettle();

      expect(find.text('Page 9'), findsOneWidget);
      await tester.tap(find.text('Page 9'));
      await tester.pumpAndSettle();

      // Must land on Page 9 (Chapters 1-5), NOT snap back to Page 1 (216-245)!
      expect(find.text('1-5'), findsAtLeastNWidgets(1));
      expect(find.text('216-245'), findsNothing);

      // Jumping from Page 9 to Page 8 (6-35) and then clicking Next (>) from
      // the bottom selector must also stay on Page 9 (1-5).
      await tester.tap(find.text('1-5').last);
      await tester.pumpAndSettle();
      final pickerList2 = find.descendant(
        of: find.byType(ChapterPagePickerSheet),
        matching: find.byType(ListView),
      );
      await tester.drag(pickerList2, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Page 8'));
      await tester.pumpAndSettle();
      expect(find.text('6-35'), findsAtLeastNWidgets(1));

      await tester.drag(scrollView, const Offset(0, -1800));
      await tester.pumpAndSettle();
      final bottomNextBtn = find.byTooltip('Next page').last;
      await tester.ensureVisible(bottomNextBtn);
      await tester.pumpAndSettle();
      await tester.tap(bottomNextBtn);
      await tester.pumpAndSettle();

      expect(find.text('1-5'), findsAtLeastNWidgets(1));
      expect(find.text('216-245'), findsNothing);
    },
  );

  testWidgets(
    'Jump to Page from bottom selector keeps partial Page 9 visible above Similar Series',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final chapters = List<Chapter>.generate(
        245,
        (i) => Chapter(
          id: 'ch_${i + 1}',
          number: (i + 1).toDouble(),
          title: 'Chapter ${i + 1}',
          publishedAt: DateTime(2025, 1, 1),
        ),
      );
      final similar = List<SourceEntry>.generate(
        6,
        (i) => SourceEntry(
          sourceId: 'test_long_src',
          key: 'sim_$i',
          title: 'Similar Title $i',
          coverUrl: '',
        ),
      );
      final source = _LongChapterSource(chapters, similarEntries: similar);
      final entry = const SourceEntry(
        sourceId: 'test_long_src',
        key: 'long-series-sim',
        title: 'Long Series With Similar',
        coverUrl: '',
      );

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _NoopBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();
      final catalog = CatalogProvider(chapterSources: [source]);
      final tokens = <String, String>{};
      final tracker = TrackerProvider(
        uid: 'u',
        bookmarks: bookmarks,
        repository: _MemRepo(),
        tokenStore: TrackerTokenStore(
          read: (k) async => tokens[k],
          write: (k, v) async => v == null ? tokens.remove(k) : tokens[k] = v,
          delete: (k) async => tokens.remove(k),
        ),
      );
      tracker.startListening();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
            ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  settings: RouteSettings(arguments: entry),
                  builder: (_) => const MangaDetailScreen(),
                ),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      // Scroll down to bottom page selector of Page 1.
      final scrollView = find.byType(CustomScrollView).first;
      await tester.drag(scrollView, const Offset(0, -1800));
      await tester.pumpAndSettle();
      await tester.drag(scrollView, const Offset(0, -600));
      await tester.pumpAndSettle();

      final bottomRangePill = find.text('216-245').last;
      await tester.ensureVisible(bottomRangePill);
      await tester.pumpAndSettle();
      await tester.tap(bottomRangePill);
      await tester.pumpAndSettle();

      final pickerList = find.descendant(
        of: find.byType(ChapterPagePickerSheet),
        matching: find.byType(ListView),
      );
      await tester.drag(pickerList, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Page 9'));
      await tester.pumpAndSettle();

      // Page 9 must be active AND visibly positioned within the viewport (not
      // stranded above Similar Series).
      expect(find.text('1-5'), findsAtLeastNWidgets(1));
      final cardTop = tester.getTopLeft(find.byKey(const ValueKey('detail_chapters_card'))).dy;
      expect(cardTop, greaterThanOrEqualTo(-20.0));
      expect(cardTop, lessThan(400.0));
    },
  );

  testWidgets(
    'ChapterPagePickerSheet formats ascending chapter ranges low-to-high',
    (tester) async {
      final chapters = List<Chapter>.generate(
        245,
        (i) => Chapter(
          id: 'ch_${i + 1}',
          number: (i + 1).toDouble(),
          title: 'Chapter ${i + 1}',
        ),
      );
      // In ascending view, _ChaptersCard passes reversed chapters to the picker.
      final ascendingOrdered = chapters.reversed.toList();
      int? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChapterPagePickerSheet(
              currentPage: 1,
              totalPages: 9,
              chapters: ascendingOrdered,
              ascending: true,
              onPageSelected: (p) => picked = p,
            ),
          ),
        ),
      );

      expect(find.text('Chapters: 1-30'), findsOneWidget);
      final pickerList = find.descendant(
        of: find.byType(ChapterPagePickerSheet),
        matching: find.byType(ListView),
      );
      await tester.drag(pickerList, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('Chapters: 241-245'), findsOneWidget);
      await tester.tap(find.text('Page 9'));
      await tester.pumpAndSettle();
      expect(picked, 9);
    },
  );
}
