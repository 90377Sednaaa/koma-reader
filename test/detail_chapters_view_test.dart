import 'package:material_ui/material_ui.dart';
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
import 'package:koma/widgets/glass/glass.dart';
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

/// Source whose chapters carry a release origin and whose series page
/// carries a synopsis.
class _ViewChapterSource extends ChapterSource {
  _ViewChapterSource({this.synopsis = '', this.seedChapters = const []});

  final String synopsis;
  final List<Chapter> seedChapters;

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
  Future<SourceEntry> details(SourceEntry entry) async => entry.copyWith(
        description: synopsis.isEmpty ? null : synopsis,
      );
}

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

Future<void> settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 14; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<BookmarkProvider> _pumpDetail(
  WidgetTester tester, {
  required _ViewChapterSource source,
  Future<void> Function(BookmarkProvider)? seedBookmarks,
}) async {
  SharedPreferences.setMockInitialValues({});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await bookmarks.ensureLocalProgressLoaded();
  if (seedBookmarks != null) {
    await seedBookmarks(bookmarks);
  }
  final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}));
  tracker.startListening();

  const pending =
      SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');

  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(chapterSources: [source])),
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
  return bookmarks;
}

/// A synopsis long enough to overflow the collapsed synopsis height.
const String _longSynopsis =
    'Kairu Mitsushima, a middle-aged fighting game player who had his life '
    'changed after meeting the "living legend" of the fighting game world, '
    'Daigo Umehara, is reincarnated into the body of a young boy and given '
    'a second chance at everything he once thought he understood about the '
    'world of competitive martial arts, his old instincts, his old rivals '
    'and the old scars he carried from a career that ended too early.';

void main() {
  testWidgets('chapter rows label official and unofficial releases',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(
            id: 'c1',
            number: 12,
            title: 'Chapter 12',
            publishedAt: null,
            official: true,
          ),
          Chapter(
            id: 'c2',
            number: 11,
            title: 'Chapter 11',
            publishedAt: null,
            official: false,
          ),
        ],
      ),
    );

    // The origin sits beside the publish date, so two releases of the
    // same chapter can be told apart.
    expect(find.text('Official'), findsOneWidget);
    expect(find.text('Unofficial'), findsOneWidget);
  });

  testWidgets('the view sheet switches the rows to the chapter number display',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 12, title: 'The Final Battle'),
        ],
      ),
    );

    // Default view: the source title.
    expect(find.text('Ch. 12 - The Final Battle'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);

    await tester.tap(find.text('Display'));
    await settleFrames(tester);

    await tester.tap(find.text('Chapter number'));
    await settleFrames(tester);

    // Close the sheet and look at the rows behind it.
    Navigator.of(tester.element(find.text('Chapter number'))).pop();
    await settleFrames(tester);

    expect(find.text('Chapter 12'), findsOneWidget);
    expect(find.text('Ch. 12 - The Final Battle'), findsNothing);
  });

  testWidgets('a short synopsis hides the read more affordance',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(synopsis: 'A short summary.'),
    );

    expect(find.text('Synopsis'), findsOneWidget);
    expect(find.text('Read more'), findsNothing);
  });

  testWidgets('a long synopsis expands when its body is tapped',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(synopsis: _longSynopsis),
    );

    expect(find.text('Read more'), findsOneWidget);

    // The body itself is the expand target, not only the link.
    await tester.tap(find.text(_longSynopsis));
    await settleFrames(tester);

    expect(find.text('Show less'), findsOneWidget);
  });

  testWidgets('show less animates the synopsis height instead of snapping',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(synopsis: _longSynopsis),
    );

    final body = find.text(_longSynopsis);
    final collapsed = tester.getSize(body).height;
    expect(collapsed, lessThan(100));

    await tester.tap(find.text('Read more'));
    await settleFrames(tester);
    final expanded = tester.getSize(body).height;
    expect(expanded, greaterThan(collapsed + 20));

    // Part-way into the collapse the clip must still be between the two
    // heights. The old implementation swapped the constraint on the first
    // frame, which cut the extra lines instantly and only animated the
    // empty space below them.
    await tester.ensureVisible(find.text('Show less'));
    await tester.pump();
    await tester.tap(find.text('Show less'));
    await tester.pump(); // let the animation ticker start
    await tester.pump(const Duration(milliseconds: 90));
    final mid = tester.getSize(body).height;
    expect(mid, lessThan(expanded));
    expect(mid, greaterThan(collapsed));
    // Single rotating chevron stays mounted without duplicating during label crossfade.
    expect(
      find.descendant(
        of: find.byKey(const Key('detail_synopsis_toggle')),
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      ),
      findsOneWidget,
    );

    await settleFrames(tester);
    expect(tester.getSize(body).height, closeTo(collapsed, 1.0));
  });

  testWidgets('the drawer swipes between Filter, Sort and Display',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 12, title: 'The Final Battle'),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    expect(find.text('Downloaded only'), findsOneWidget);

    // PageScrollPhysics snaps back unless the drag passes half a page, so
    // these are flings rather than short drags (the sheet is ~full width).
    await tester.fling(
      find.text('Downloaded only'),
      const Offset(-500, 0),
      1200,
    );
    await settleFrames(tester);
    expect(find.text('Ascending'), findsOneWidget);
    expect(find.text('Downloaded only'), findsNothing);

    await tester.fling(find.text('Ascending'), const Offset(-500, 0), 1200);
    await settleFrames(tester);
    expect(find.text('Source title'), findsOneWidget);

    // Swiping the other way returns to the previous tab.
    await tester.fling(find.text('Source title'), const Offset(500, 0), 1200);
    await settleFrames(tester);
    expect(find.text('Descending'), findsOneWidget);
  });

  testWidgets('drawer edits are live: toggles compose and rows update in place',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 12, title: 'The Final Battle'),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);

    // Two toggles in a row must compose. The second one used to be built
    // from the stale snapshot captured when the sheet opened, silently
    // reverting the first.
    final switches = find.byType(Switch);
    expect(switches, findsNWidgets(3));
    await tester.tap(switches.at(0));
    await settleFrames(tester);
    await tester.tap(switches.at(1));
    await settleFrames(tester);

    expect(
      tester.widgetList<Switch>(switches).map((s) => s.value).toList(),
      [true, true, false],
    );

    // The change reaches the chapter list immediately, while the sheet is
    // still open - no Apply button and no need to dismiss it first.
    await tester.tap(find.text('Display'));
    await settleFrames(tester);
    await tester.tap(find.text('Chapter number'));
    await settleFrames(tester);

    expect(find.text('Chapter 12'), findsOneWidget);
    expect(find.text('Save as default for this title'), findsOneWidget);
  });

  testWidgets('the drawer is content-sized and tabs swap on tap',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 12, title: 'The Final Battle'),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);

    // Filter is the visible tab, and the sheet is only as tall as its
    // rows. The old PageView reserved 85% of the 1600dp test surface
    // even though every tab is a handful of rows.
    expect(find.text('Downloaded only'), findsOneWidget);
    expect(
      tester.getSize(find.byType(KomaGlassSheet)).height,
      lessThan(600),
    );

    await tester.tap(find.text('Sort'));
    await settleFrames(tester);
    expect(find.text('Ascending'), findsOneWidget);
    expect(find.text('Descending'), findsOneWidget);
    expect(find.text('Downloaded only'), findsNothing);
    expect(
      tester.getSize(find.byType(KomaGlassSheet)).height,
      lessThan(600),
    );

    await tester.tap(find.text('Display'));
    await settleFrames(tester);
    expect(find.text('Source title'), findsOneWidget);
    expect(find.text('Chapter number'), findsOneWidget);
    expect(
      tester.getSize(find.byType(KomaGlassSheet)).height,
      lessThan(600),
    );
  });

  testWidgets('chapter rows leave air between the title and its release line',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 12, title: 'Chapter 12', official: true),
        ],
      ),
    );

    final title = tester.getRect(find.text('Ch. 12'));
    final origin = tester.getRect(find.text('Official'));

    // Both lines used to butt against each other.
    expect(origin.top - title.bottom, greaterThanOrEqualTo(2));
  });

  testWidgets('the scanlator picker expands inline without a second sheet',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 1, scanlator: 'Official'),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    expect(find.byType(KomaGlassSheet), findsOneWidget);

    await tester.tap(find.text('Scanlator'));
    await settleFrames(tester);

    // One route, one sheet: the checkboxes live INSIDE the chapter drawer
    // rather than on a second ModalRoute stacked on top of it.
    expect(find.byType(KomaGlassSheet), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(
      find.ancestor(
        of: find.byType(CheckboxListTile).first,
        matching: find.byType(KomaGlassSheet),
      ),
      findsOneWidget,
    );

    // Done only collapses the panel; it never pops a route.
    await tester.tap(find.text('Done'));
    await settleFrames(tester);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byType(KomaGlassSheet), findsOneWidget);
  });

  testWidgets('the scanlator picker folds release-type spellings into one row',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'c1', number: 1, scanlator: 'Official'),
          Chapter(id: 'c2', number: 2, scanlator: 'official'),
          Chapter(id: 'c3', number: 3, scanlator: 'Unofficial'),
          Chapter(id: 'c4', number: 4, scanlator: 'unofficial'),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    await tester.tap(find.text('Scanlator'));
    await settleFrames(tester);

    // Community extensions sometimes spell the release type in `scanlator`.
    // Two rows (Official, Unofficial), never four.
    final tiles = find.byType(CheckboxListTile);
    expect(tiles, findsNWidgets(2));
    expect(find.descendant(of: tiles, matching: find.text('Official')),
        findsOneWidget);
    expect(find.descendant(of: tiles, matching: find.text('Unofficial')),
        findsOneWidget);
    expect(find.descendant(of: tiles, matching: find.text('official')),
        findsNothing);

    // A canonical origin covers every spelling: hiding it hides both rows.
    await tester
        .tap(find.descendant(of: tiles, matching: find.text('Official')));
    await settleFrames(tester);
    await tester.tap(find.text('Done'));
    await settleFrames(tester);

    expect(find.text('Ch. 1'), findsNothing);
    expect(find.text('Ch. 2'), findsNothing);
    expect(find.text('Ch. 3'), findsOneWidget);
    expect(find.text('Ch. 4'), findsOneWidget);
  });

  testWidgets(
      'hiding Official opens ReaderScreen with only Unofficial chapters and shows active filter badges',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'o1', number: 1, title: 'Ch. 1', official: true),
          Chapter(id: 'u1', number: 1, title: 'Ch. 1', official: false),
          Chapter(id: 'o2', number: 2, title: 'Ch. 2', official: true),
          Chapter(id: 'u2', number: 2, title: 'Ch. 2', official: false),
        ],
      ),
    );

    // Unfiltered: no active dot, chapter pill shows total count 4.
    expect(find.byKey(const ValueKey('chapter_view_active_dot')), findsNothing);
    expect(find.text('4'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    await tester.tap(find.text('Scanlator'));
    await settleFrames(tester);

    final tiles = find.byType(CheckboxListTile);
    await tester
        .tap(find.descendant(of: tiles, matching: find.text('Official')));
    await settleFrames(tester);
    Navigator.of(tester.element(find.text('Done'))).pop();
    await settleFrames(tester);

    // Filtered: active dot on tune icon and chapter pill shows 2 of 4.
    expect(
        find.byKey(const ValueKey('chapter_view_active_dot')), findsOneWidget);
    expect(find.text('2 of 4'), findsOneWidget);

    // Tap Unofficial Ch. 1 -> ReaderScreen receives ONLY Unofficial chapters.
    await tester.tap(find.text('Ch. 1'));
    await settleFrames(tester);

    final reader = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(reader.debugChapters?.map((c) => c.id).toList(), ['u1', 'u2']);
    expect(reader.debugChapterIndex, 0);
  });

  testWidgets(
      'Continue FAB resumes matching Unofficial chapter when last-read Official chapter is hidden',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'o1', number: 1, title: 'Ch. 1', official: true),
          Chapter(id: 'u1', number: 1, title: 'Ch. 1', official: false),
          Chapter(id: 'o2', number: 2, title: 'Ch. 2', official: true),
          Chapter(id: 'u2', number: 2, title: 'Ch. 2', official: false),
        ],
      ),
      seedBookmarks: (bookmarks) async {
        await bookmarks.saveProgress(
          manga: const Manga(id: 0, title: 'One Piece', coverUrl: ''),
          keyOverride: 'mdS1',
          sourceId: 'source_beta',
          sourceKey: 'S1',
          chapterId: 'o2',
          chapterLabel: 'Ch. 2',
          chapterIndex: 2,
          page: 0,
          totalPages: 10,
        );
      },
    );

    // Hide Official releases.
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    await tester.tap(find.text('Scanlator'));
    await settleFrames(tester);
    final tiles = find.byType(CheckboxListTile);
    await tester
        .tap(find.descendant(of: tiles, matching: find.text('Official')));
    await settleFrames(tester);
    Navigator.of(tester.element(find.text('Done'))).pop();
    await settleFrames(tester);

    // Tap Continue FAB -> opens u2 (index 1 in [u1, u2]), never hidden o2.
    await tester.tap(find.byKey(const Key('detail_continue_fab')));
    await settleFrames(tester);

    final reader = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(reader.debugChapters?.map((c) => c.id).toList(), ['u1', 'u2']);
    expect(reader.debugChapterIndex, 1);
  });

  testWidgets(
      'Select All and Mark Previous Read only affect visible filtered chapters',
      (tester) async {
    final bookmarks = await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'o1', number: 1, title: 'Ch. 1', official: true),
          Chapter(id: 'u1', number: 1, title: 'Ch. 1', official: false),
          Chapter(id: 'o2', number: 2, title: 'Ch. 2', official: true),
          Chapter(id: 'u2', number: 2, title: 'Ch. 2', official: false),
        ],
      ),
    );

    // Hide Official releases.
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    await tester.tap(find.text('Scanlator'));
    await settleFrames(tester);
    final tiles = find.byType(CheckboxListTile);
    await tester
        .tap(find.descendant(of: tiles, matching: find.text('Official')));
    await settleFrames(tester);
    Navigator.of(tester.element(find.text('Done'))).pop();
    await settleFrames(tester);

    // Long-press Ch. 2 (u2) and tap Select All -> only 2 selected (u1, u2).
    await tester.longPress(find.text('Ch. 2'));
    await settleFrames(tester);
    await tester.tap(find.byKey(const ValueKey('selection_select_all_button')));
    await settleFrames(tester);

    expect(find.text('2 selected'), findsOneWidget);

    // Mark selected as read -> only u1 and u2 become completed, never o1/o2.
    await tester.tap(find.byTooltip('Mark selected as read'));
    await settleFrames(tester);

    final completed = bookmarks.progressFor('mdS1')?.completedChapterIds ?? [];
    expect(completed, containsAll(['u1', 'u2']));
    expect(completed, isNot(contains('o1')));
    expect(completed, isNot(contains('o2')));
  });

  testWidgets(
      'Chapter view sheet supports 1-tap Only isolation, counts, Show all, and Reset',
      (tester) async {
    await _pumpDetail(
      tester,
      source: _ViewChapterSource(
        seedChapters: const [
          Chapter(id: 'o1', number: 1, title: 'Ch. 1', official: true),
          Chapter(id: 'o2', number: 2, title: 'Ch. 2', official: true),
          Chapter(id: 'u1', number: 1, title: 'Ch. 1', official: false),
        ],
      ),
    );

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    await tester.tap(find.text('Scanlator'));
    await settleFrames(tester);

    // Hint informs user that origin/downloaded filters govern reading too.
    expect(find.textContaining('apply while reading'), findsOneWidget);

    // 1-tap "Only" next to Unofficial hides Official in one tap.
    await tester.tap(find.byKey(const ValueKey('origin_only_unofficial')));
    await settleFrames(tester);

    // Subtitle immediately reflects "Unofficial only" and "Show all" appears.
    expect(find.text('Unofficial only'), findsOneWidget);
    expect(find.text('Show all'), findsOneWidget);

    // Sheet-level Reset restores all filters live.
    await tester.tap(find.byKey(const ValueKey('chapter_view_sheet_reset')));
    await settleFrames(tester);

    expect(find.text('Showing official and unofficial releases'), findsOneWidget);
    expect(find.text('Show all'), findsNothing);
  });
}
