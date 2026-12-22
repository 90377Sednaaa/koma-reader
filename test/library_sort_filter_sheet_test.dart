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
/// test/library_categories_test.dart).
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
    await bookmarks.setCategories(key: 'mdA', categories: ['Reading']);
  });

  Future<void> pumpLibrary(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: const [])),
      ],
      child: MaterialApp(home: LibraryScreen(onExplore: (_) {})),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// The screen hosts its own Continue/Saved TabBarView, so grid
  /// assertions and pager drags must be scoped or pre-switched.
  Future<void> openSavedAndSheet(WidgetTester tester) async {
    await pumpLibrary(tester);
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Finder sheetTabView() => find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TabBarView),
      );

  testWidgets('one button replaces the sort/filter pair and opens three tabs',
      (tester) async {
    await pumpLibrary(tester);

    // The old icon pair is gone; a single tune icon remains.
    expect(find.byIcon(Icons.sort_rounded), findsNothing);
    expect(find.byIcon(Icons.filter_list_rounded), findsNothing);
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.text('Filter & display'), findsOneWidget);
    // Filter tab lands first with quick filters + status pills.
    expect(find.text('Downloaded'), findsOneWidget);
    expect(find.text('Unread'), findsOneWidget);
    expect(find.text('Plan to read'), findsOneWidget);
  });

  testWidgets('tabs switch across Filter, Sort, and Display', (tester) async {
    await pumpLibrary(tester);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Swipe left to Sort tab
    await tester.drag(sheetTabView(), const Offset(-400, 0));
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Alphabetically'), findsOneWidget);
    expect(find.text('Total chapters'), findsOneWidget);

    // Swipe left again to Display tab
    await tester.drag(sheetTabView(), const Offset(-400, 0));
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Compact grid'), findsOneWidget);
    expect(find.text('Comfortable grid'), findsOneWidget);
    expect(find.text('Cover-only grid'), findsOneWidget);
    expect(find.text('List'), findsOneWidget);
  });

  testWidgets('sort pick applies live with no Done button and sheet dismisses on pop',
      (tester) async {
    await openSavedAndSheet(tester);

    expect(find.text('Done'), findsNothing);

    await tester.tap(find.text('Sort'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('Alphabetically'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // No auto-close: the user can keep adjusting across tabs...
    expect(find.text('Filter & display'), findsOneWidget);
    // ...and the reorder already landed behind the sheet (two-column
    // grid, both titles on row 0; A-Z puts Berserk on the left).
    final berserkPos = tester.getTopLeft(find.text('Berserk'));
    final piecePos = tester.getTopLeft(find.text('One Piece'));
    expect(berserkPos.dy, piecePos.dy);
    expect(berserkPos.dx, lessThan(piecePos.dx));

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Filter & display'), findsNothing);
  });

  testWidgets('status pills commit live, Clear sits in header, and Sort preserves active filters',
      (tester) async {
    await openSavedAndSheet(tester);

    // Only mdA carries the Reading status.
    await bookmarks.setStatus(key: 'mdA', status: 'reading');
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Clear is hidden until a filter is active.
    expect(find.byKey(const ValueKey('library_filter_clear_button')),
        findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Reading'),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Clear now appears in the top header beside "Filter & display" (above tabs).
    final clearBtn = find.byKey(const ValueKey('library_filter_clear_button'));
    expect(clearBtn, findsOneWidget);
    final headerY = tester.getCenter(find.text('Filter & display')).dy;
    final clearY = tester.getCenter(clearBtn).dy;
    expect((clearY - headerY).abs(), lessThan(12));

    // Switch to Sort tab and pick Alphabetically -> must NOT wipe out the Reading filter!
    await tester.tap(find.text('Sort'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('Alphabetically'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);
  });

  testWidgets('Display tab switches between List and Cover-only grid live',
      (tester) async {
    await openSavedAndSheet(tester);

    await tester.tap(find.text('Display'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.tap(find.text('List'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.byType(GridView), findsNothing);
    expect(find.text('Berserk'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
  });
}
