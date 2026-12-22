import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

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

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

void main() {
  late BookmarkProvider bookmarks;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdA', sourceId: 'source_beta', sourceKey: 'a',
        title: 'Berserk', coverUrl: '');
    await bookmarks.toggleEntry(
        key: 'mdB', sourceId: 'source_beta', sourceKey: 'b',
        title: 'One Piece', coverUrl: '');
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

  Future<void> settleFrames(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> openAllOrSaved(WidgetTester tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);
    await tester.tap(find.text('Saved'));
    await settleFrames(tester);
  }

  testWidgets('no category tabs while no title carries one',
      (tester) async {
    await openAllOrSaved(tester);

    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Berserk'), findsOneWidget);
  });

  testWidgets('categories appear as swipeable tabs and filter the grid',
      (tester) async {
    await bookmarks.setCategories(key: 'mdA', categories: ['Reading']);
    await openAllOrSaved(tester);

    // Scrollable tabs show Continue, Saved, and each category.
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);

    // Swiping left from Saved navigates into Reading.
    await tester.fling(find.byType(TabBarView), const Offset(-500, 0), 1800);
    await settleFrames(tester);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);

    // Tapping Saved restores the full grid.
    await tester.tap(find.text('Saved'));
    await settleFrames(tester);
    expect(find.text('One Piece'), findsOneWidget);
  });

  testWidgets('hiding category tabs keeps swipe navigation and updates top-bar title',
      (tester) async {
    SharedPreferences.setMockInitialValues({'koma_lib_show_category_tabs': false});
    await bookmarks.setCategories(key: 'mdA', categories: ['Reading']);
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    // TabBar is hidden; title starts on Continue (index 0).
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library_hidden_tabs_title_trigger')),
      findsOneWidget,
    );

    // Swipe left -> Saved ('Library'), swipe left again -> 'Reading'.
    await tester.fling(find.byType(TabBarView), const Offset(-500, 0), 1800);
    await settleFrames(tester);
    expect(find.text('Library'), findsOneWidget);

    await tester.fling(find.byType(TabBarView), const Offset(-500, 0), 1800);
    await settleFrames(tester);
    expect(find.text('Reading'), findsOneWidget);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);
  });

  testWidgets('selection-bar Categories applies the checked set to every '
      'selected title', (tester) async {
    await bookmarks.setCategories(key: 'mdA', categories: ['Reading']);
    await openAllOrSaved(tester);

    // Long-press starts a selection; add the second card.
    await tester.longPress(find.text('Berserk'));
    await settleFrames(tester);
    await tester.tap(find.text('One Piece'));
    await settleFrames(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('library_selection_count')))
          .data,
      '2',
    );

    await tester.tap(find.text('Categories'));
    await settleFrames(tester);
    // Intersection start: only mdA has Reading, so nothing is checked yet.
    expect(find.byType(CheckboxListTile), findsOneWidget);

    // Check Reading, add a brand-new category, apply.
    await tester.tap(find.descendant(
      of: find.byType(CheckboxListTile),
      matching: find.text('Reading'),
    ));
    await tester.enterText(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      ),
      'Queued',
    );
    await tester.tap(find.text('Add'));
    await settleFrames(tester);
    await tester.tap(find.text('Apply'));
    await settleFrames(tester);

    // Apply sorts the membership case-insensitively.
    expect(bookmarks.forKey('mdA')!.categories, ['Queued', 'Reading']);
    expect(bookmarks.forKey('mdB')!.categories, ['Queued', 'Reading']);
    // Both category tabs surfaced; selection ended.
    expect(find.text('Queued'), findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);
    expect(find.byKey(const ValueKey('library_selection_count')), findsNothing);
  });

  testWidgets('clearing every member retires a derived-only category', (tester) async {
    await bookmarks.setCategories(key: 'mdA', categories: ['Solo']);
    await openAllOrSaved(tester);
    expect(find.text('Solo'), findsOneWidget);

    await tester.longPress(find.text('Berserk'));
    await settleFrames(tester);
    await tester.tap(find.text('Categories'));
    await settleFrames(tester);
    await tester.tap(find.descendant(
      of: find.byType(CheckboxListTile),
      matching: find.text('Solo'),
    )); // uncheck
    await tester.tap(find.text('Apply'));
    await settleFrames(tester);

    // A derived-only category (not explicitly created in CategoriesScreen)
    // vanishes when its last member is cleared.
    expect(bookmarks.categoryNames, isEmpty);
    expect(find.text('Solo'), findsNothing);
    expect(find.text('All'), findsNothing);
  });

  testWidgets('sheet stays usable above a simulated keyboard', (tester) async {
    await openAllOrSaved(tester);
    await tester.longPress(find.text('Berserk'));
    await settleFrames(tester);
    await tester.tap(find.text('Categories'));
    await settleFrames(tester);

    expect(find.byKey(const ValueKey('category_sheet_handle')),
        findsOneWidget);

    // Keyboard rises (viewport 1400 -> its top edge sits at 900): the
    // sheet must lift with it, keeping Apply visible and tappable.
    tester.view.viewInsets =
        const FakeViewPadding(bottom: 500, left: 0, top: 0, right: 0);
    await settleFrames(tester);

    final applyBottom = tester.getBottomRight(find.text('Apply')).dy;
    expect(applyBottom, lessThan(900));
    await tester.tap(find.text('Apply'));
    await settleFrames(tester);
    expect(find.byKey(const ValueKey('library_selection_count')), findsNothing);
  });
}
