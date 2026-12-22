import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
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
          String uid, String trackerId) async =>
      const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async {}
}

/// N-chapter source. The [ChapterSource.chapters] contract is oldest
/// first; the detail screen flips that into its newest-first display.
class _CountChapterSource extends ChapterSource {
  _CountChapterSource(this.count);

  final int count;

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
        for (var i = 1; i <= count; i++)
          Chapter(
              id: 'c$i',
              number: i.toDouble(),
              title: 'Chapter $i',
              publishedAt: DateTime(2025, 2, i, 9, 30)),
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

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

Future<void> pumpDetail(WidgetTester tester, {int chapterCount = 6}) async {
  Intl.defaultLocale = 'en_US';
  addTearDown(() => Intl.defaultLocale = null);
  SharedPreferences.setMockInitialValues({});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await bookmarks.ensureLocalProgressLoaded();
  await bookmarks.toggleEntry(
      key: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      title: 'One Piece',
      coverUrl: '');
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
  // Two later chapters read: the unread filter must drop exactly these.
  await bookmarks.setChaptersRead(
      key: 'mdS1', chapterIds: ['c5', 'c6'], read: true);

  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}));
  tracker.startListening();
  const pending =
      SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(
              chapterSources: [_CountChapterSource(chapterCount)])),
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
  ));
  await settleFrames(tester);
}

Future<void> settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 14; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('order toggle flips the chapter rows', (tester) async {
    await pumpDetail(tester);

    // Newest-first default (source contract flipped): Ch. 6 above Ch. 1.
    expect(
        tester.getRect(find.text('Ch. 6')).top,
        lessThan(
            tester.getRect(find.text('Ch. 1')).top));

    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await settleFrames(tester);

    // Oldest-first view: Ch. 1 above Ch. 6.
    expect(
        tester.getRect(find.text('Ch. 1')).top,
        lessThan(
            tester.getRect(find.text('Ch. 6')).top));
  });

  testWidgets('unread filter hides read chapters', (tester) async {
    await pumpDetail(tester);

    await tester.tap(find.text('Unread'));
    await settleFrames(tester);

    // c5 and c6 were marked read in the harness - only they disappear.
    expect(find.text('Ch. 5'), findsNothing);
    expect(find.text('Ch. 6'), findsNothing);
    expect(find.text('Ch. 1'), findsOneWidget);
    expect(find.text('Ch. 4'), findsOneWidget);
  });

  testWidgets('control row keeps its height when Reset appears',
      (tester) async {
    await pumpDetail(tester);

    // First visible row (newest-first) sits right under the control row.
    final rowBefore = tester.getRect(find.text('Ch. 6')).top;

    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await settleFrames(tester);

    // Reset appeared (a filter is active) but the control row must NOT
    // grow: the first visible row (now Ch. 1, ascending) keeps its top.
    expect(find.text('Reset'), findsOneWidget);
    final rowAfter = tester.getRect(find.text('Ch. 1')).top;
    expect(rowAfter, rowBefore);
  });

  testWidgets('chapter list renders flat up to 30 rows per page without nested scrolling',
      (tester) async {
    // 120 chapters: flat page shows 30 rows (30 * 60px) using NeverScrollableScrollPhysics.
    await pumpDetail(tester, chapterCount: 120);
    final listFinder = find.ancestor(
        of: find.text('Ch. 15'), matching: find.byType(ListView));
    expect(listFinder, findsOneWidget);
    expect(tester.getRect(listFinder).height, closeTo(30 * 60.0, 1.0));
    expect(
      tester.widget<ListView>(listFinder).physics,
      isA<NeverScrollableScrollPhysics>(),
    );
  });

  testWidgets('short lists shrink instead of leaving dead space',
      (tester) async {
    await pumpDetail(tester, chapterCount: 6);
    final listFinder = find.ancestor(
        of: find.text('Ch. 6'), matching: find.byType(ListView));
    expect(listFinder, findsOneWidget);
    expect(tester.getRect(listFinder).height, closeTo(6 * 60.0, 1.0));
  });

  testWidgets('flipping the order lands back at the top of the list',
      (tester) async {
    await pumpDetail(tester, chapterCount: 120);

    // Scroll the chapter list down a few rows first.
    final list = find.descendant(
      of: find.byType(MangaDetailScreen),
      matching: find.byType(ListView),
    ).first;
    await tester.drag(list, const Offset(0, -400));
    await settleFrames(tester);
    final listTop = tester.getRect(list).top;

    await tester.tap(find.byIcon(Icons.swap_vert_rounded));
    await settleFrames(tester);

    // Ascending order + scroll reset: Ch. 1 is the first visible row.
    final ch1 = tester.getRect(find.text('Ch. 1')).top;
    expect(ch1 - listTop, inInclusiveRange(0, 60));
  });

  testWidgets(
      'chapter batch pager renders top and bottom bars, centers rangeLabel, and opens picker',
      (tester) async {
    await pumpDetail(tester, chapterCount: 120);

    final leftChevron = find.byIcon(Icons.chevron_left_rounded);
    final rightChevron = find.byIcon(Icons.chevron_right_rounded);
    expect(leftChevron, findsNWidgets(2));
    expect(rightChevron, findsNWidgets(2));
    expect(find.byIcon(Icons.arrow_drop_down_rounded), findsNothing);

    final pagerRow = find.ancestor(
      of: leftChevron.first,
      matching: find.byType(Row),
    ).first;
    final pill = find.descendant(
      of: pagerRow,
      matching: find.byType(Expanded),
    ).first;
    final labelFinder = find.descendant(
      of: pill,
      matching: find.byType(Text),
    );
    expect(labelFinder, findsOneWidget);
    expect(tester.widget<Text>(labelFinder).textAlign, TextAlign.center);
    expect(
      tester.getCenter(labelFinder).dx,
      closeTo(tester.getCenter(pill).dx, 1.0),
    );

    // Secondary page count '$page / $pageCount' should be removed
    expect(find.textContaining(RegExp(r'\d+\s*/\s*\d+')), findsNothing);

    await tester.tap(pill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Jump to Page'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
      'chapter rows show published date in subtitle and omit redundant Chapter X titles',
      (tester) async {
    await pumpDetail(tester, chapterCount: 6);

    // Chapter 1 has redundant title 'Chapter 1' -> 'Chapter 1' should NOT be displayed
    expect(find.text('Ch. 1'), findsOneWidget);
    expect(find.text('Chapter 1'), findsNothing);

    // Formatted date (Feb 1, 2025) should be present in the subtitle
    expect(find.text('Feb 1, 2025'), findsOneWidget);
  });

  testWidgets(
      'chapter rows append unique titles to label beside Ch. X',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await bookmarks.ensureLocalProgressLoaded();
    final tracker = TrackerProvider(
        uid: 'u',
        bookmarks: bookmarks,
        repository: _MemRepo(),
        tokenStore: _tokensWith({}));
    tracker.startListening();

    const pending = SourceEntry(
        sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(
                chapterSources: [_UniqueTitleChapterSource()])),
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
    ));
    await settleFrames(tester);

    // Should display 'Ch. 50 - The Final Battle'
    expect(find.text('Ch. 50 - The Final Battle'), findsOneWidget);
    // Subtitle displays published date (and Updated at now shares date-only format)
    expect(find.text('Feb 1, 2025'), findsAtLeastNWidgets(1));
  });
}

class _UniqueTitleChapterSource extends _CountChapterSource {
  _UniqueTitleChapterSource() : super(1);

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
          id: 'c50',
          number: 50.0,
          title: 'The Final Battle',
          publishedAt: DateTime(2025, 2, 1, 9, 30),
        ),
      ];
}
