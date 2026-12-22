import 'package:material_ui/material_ui.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/library/library_screen.dart';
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

/// In-memory TrackerRepository (copied verbatim from
/// test/sync_engine_push_test.dart).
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
    return [
      ...mappings.values.where((m) => m.tracker == trackerId),
    ];
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;

  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

void main() {
  late BookmarkProvider bookmarks;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(),
        localProgress: LocalProgressStore());
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdA', sourceId: 'source_beta', sourceKey: 'a',
        title: 'Berserk', coverUrl: '');
    await bookmarks.toggleEntry(
        key: 'mdB', sourceId: 'source_beta', sourceKey: 'b',
        title: 'One Piece', coverUrl: '');
    await bookmarks.saveProgress(
      manga: const Manga(id: 1, title: 'One Piece', coverUrl: ''),
      chapterId: 'c9', chapterLabel: 'Ch. 9', chapterIndex: 8,
      page: 0, totalPages: 20,
      sourceId: 'source_beta', sourceKey: 'b', keyOverride: 'mdB',
      chapterCompleted: true,
    );
    await bookmarks.setStatus(key: 'mdA', status: 'reading');
  });

  Widget pump(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}),
    );
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: const [])),
      ],
      child: MaterialApp(home: LibraryScreen(onExplore: (_) {})),
    );
  }

  /// Bounded frame flush instead of pumpAndSettle: cover placeholders keep
  /// looping shimmer animations alive while network images resolve under
  /// the test binding, which would spin pumpAndSettle forever.
  Future<void> settleFrames(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// The grid tests target the SAVED tab's cards (Berserk has no progress,
  /// so it never appears under Continue); TabBarView builds only the active
  /// page, so jump there before asserting.
  Future<void> openSaved(WidgetTester tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);
    await tester.tap(find.text('Saved'));
    await settleFrames(tester);
  }

  testWidgets('Saved grid renders two columns without a Resume chip',
      (tester) async {
    await openSaved(tester);

    expect(find.byType(GridView), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.textContaining('Ch.'), findsWidgets);
  });

  testWidgets('search field narrows the grid', (tester) async {
    await openSaved(tester);

    // Search is collapsed by default; tapping the top-bar icon reveals it.
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byIcon(Icons.search_rounded));
    await settleFrames(tester);
    await tester.enterText(find.byType(TextField), 'piece');
    await settleFrames(tester);

    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Berserk'), findsNothing);
  });

  testWidgets('no-results state offers clearing filters', (tester) async {
    await openSaved(tester);

    await tester.tap(find.byIcon(Icons.search_rounded));
    await settleFrames(tester);
    await tester.enterText(find.byType(TextField), 'zzz');
    await settleFrames(tester);

    // A filtered empty grid is honest about it - not "Nothing saved yet".
    expect(find.text('No titles match'), findsOneWidget);
    expect(find.text('Nothing saved yet'), findsNothing);
    expect(find.text('Berserk'), findsNothing);

    await tester.tap(find.text('Clear filters'));
    await settleFrames(tester);

    expect(find.text('No titles match'), findsNothing);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
  });

  testWidgets('status filter sheet narrows to matching titles',
      (tester) async {
    await openSaved(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    // Filter tab opens first with both quick filters and status pills.
    await tester.tap(find.text('Reading'));
    await settleFrames(tester);
    await tester.binding.handlePopRoute();
    await settleFrames(tester);

    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);
  });

  testWidgets('sort by title reorders the grid', (tester) async {
    await openSaved(tester);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    await settleFrames(tester);
    await tester.tap(find.text('Sort'));
    await settleFrames(tester);
    await tester.tap(find.text('Alphabetically'));
    await settleFrames(tester);
    // Picks commit live; pop closes the sheet.
    await tester.binding.handlePopRoute();
    await settleFrames(tester);

    final titles = find.text('Berserk').evaluate().single;
    final onePiece = find.text('One Piece').evaluate().single;
    expect(titles.renderObject!.attached, isTrue);
    // Two-column grid: with only two titles the reorder lands horizontally
    // (both share row 0). Under the default recent-sort One Piece leads,
    // so Berserk sitting left proves Alphabetically applied.
    final berserkPos = tester.getTopLeft(find.byWidget(titles.widget));
    final piecePos = tester.getTopLeft(find.byWidget(onePiece.widget));
    expect(berserkPos.dy, piecePos.dy);
    expect(berserkPos.dx, lessThan(piecePos.dx));
  });

  testWidgets('long-press selects and the bar bulk-removes Saved titles',
      (tester) async {
    await openSaved(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library_item_count_badge')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    // Long-press enters selection and marks the pressed card.
    await tester.longPress(find.byKey(const Key('lib-card-mdA')));
    await settleFrames(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library_selection_count'))).data,
      '1',
    );

    // Tapping another card in selection mode adds it (no navigation).
    await tester.tap(find.byKey(const Key('lib-card-mdB')));
    await settleFrames(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library_selection_count'))).data,
      '2',
    );

    await tester.tap(find.text('Remove'));
    await settleFrames(tester);

    // Bulk removal is destructive: it now asks for confirmation first.
    expect(find.text('Remove 2 titles?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settleFrames(tester);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library_item_count_badge')),
        matching: find.text('0'),
      ),
      findsOneWidget,
    );
    expect(find.text('Nothing saved yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('library_selection_count')), findsNothing);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
  });

  testWidgets('cancel exits selection without removing anything',
      (tester) async {
    await openSaved(tester);

    await tester.longPress(find.byKey(const Key('lib-card-mdA')));
    await settleFrames(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library_selection_count'))).data,
      '1',
    );

    await tester.tap(find.byIcon(Icons.close_rounded));
    await settleFrames(tester);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library_item_count_badge')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.byKey(const ValueKey('library_selection_count')), findsNothing);
  });

  testWidgets('Continue tab long-press clears the reading position only',
      (tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);
    // Continue tab is the default page; only One Piece has progress there.
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Berserk'), findsNothing);

    await tester.longPress(find.byKey(const Key('lib-card-mdB')));
    await settleFrames(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library_selection_count'))).data,
      '1',
    );

    await tester.tap(find.text('Clear'));
    await settleFrames(tester);

    // Dropped from Continue, but the save itself survives.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library_item_count_badge')),
        matching: find.text('0'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Saved'));
    await settleFrames(tester);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
  });

  testWidgets('SelectionBar offers Select All and Deselect All toggle',
      (tester) async {
    await openSaved(tester);

    // Long press first item to enter selection
    await tester.longPress(find.byKey(const Key('lib-card-mdA')));
    await settleFrames(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library_selection_count'))).data,
      '1',
    );

    // Tap Select All
    final selectAllBtn = find.byIcon(Icons.select_all_rounded);
    expect(selectAllBtn, findsOneWidget);
    await tester.tap(selectAllBtn);
    await settleFrames(tester);

    // Both items are now selected
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library_selection_count'))).data,
      '2',
    );
    expect(find.byIcon(Icons.deselect_rounded), findsOneWidget);

    // Tap Deselect All
    await tester.tap(find.byIcon(Icons.deselect_rounded));
    await settleFrames(tester);

    // Selection is cleared
    expect(find.byKey(const ValueKey('library_selection_count')), findsNothing);
  });

  testWidgets('selection bar floats over full-height grid in Stack',
      (tester) async {
    await openSaved(tester);

    final gridBefore = tester.getSize(find.byType(GridView));

    await tester.longPress(find.byKey(const Key('lib-card-mdA')));
    await settleFrames(tester);

    // Grid size does not shrink when selection activates
    final gridAfter = tester.getSize(find.byType(GridView));
    expect(gridAfter.height, gridBefore.height);

    // Floating selection bar is mounted in a Positioned over the Grid
    expect(
      find.byKey(const ValueKey('library_floating_selection_bar')),
      findsOneWidget,
    );
  });
}
