import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/koma_expressive_progress.dart';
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

class _FakeUpdatesProvider extends UpdatesProvider {
  _FakeUpdatesProvider() : super();

  bool _checking = false;
  int _checked = 0;
  int _total = 0;
  int refreshCalls = 0;
  Completer<void>? pendingRefresh;

  @override
  bool get checking => _checking;

  @override
  int get checkedCount => _checked;

  @override
  int get totalBatchCount => _total;

  void setCheckingState({
    required bool checking,
    int checked = 0,
    int total = 0,
  }) {
    _checking = checking;
    _checked = checked;
    _total = total;
    notifyListeners();
  }

  @override
  Future<void> refresh(
    List<Bookmark> bookmarks, {
    required List<ChapterSource> sources,
    bool force = false,
    Duration? cooldown,
    bool preserveOtherUpdates = false,
    String? scopeLabel,
    bool advanceCursor = false,
    bool respectCategories = true,
  }) async {
    refreshCalls++;
    _checking = true;
    _checked = 1;
    _total = bookmarks.length;
    notifyListeners();
    pendingRefresh = Completer<void>();
    await pendingRefresh!.future;
    _checking = false;
    notifyListeners();
  }
}

void main() {
  late BookmarkProvider bookmarks;
  late _FakeUpdatesProvider updates;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    for (var i = 0; i < 14; i++) {
      await bookmarks.toggleEntry(
        key: 'md$i',
        sourceId: 'source_beta',
        sourceKey: 'k$i',
        title: 'Title $i',
        coverUrl: '',
      );
    }
    updates = _FakeUpdatesProvider();
  });

  Widget buildApp(WidgetTester tester) {
    tester.view.physicalSize = const Size(420, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(),
        ),
        ChangeNotifierProvider<UpdatesProvider>.value(value: updates),
      ],
      child: MaterialApp(home: LibraryScreen(onExplore: (_) {})),
    );
  }

  Future<void> pumpFrames(WidgetTester tester, [int count = 10]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets(
      'Checking updates banner has balanced padding and hides on scroll down / shows on scroll up',
      (tester) async {
    updates.setCheckingState(checking: true, checked: 20, total: 37);

    await tester.pumpWidget(buildApp(tester));
    await pumpFrames(tester);
    await tester.tap(find.text('Saved'));
    await pumpFrames(tester);

    expect(find.text('Checking updates (20/37)'), findsOneWidget);

    final padWidget = tester.widget<Padding>(
      find.byKey(const ValueKey('library_update_banner_padding')),
    );
    final insets = padWidget.padding.resolve(TextDirection.ltr);
    expect(insets.top, greaterThanOrEqualTo(10));
    expect(insets.bottom, greaterThanOrEqualTo(10));

    AnimatedAlign alignWidget() => tester.widget<AnimatedAlign>(
          find.byKey(const ValueKey('library_update_banner_align')),
        );
    AnimatedOpacity opacityWidget() => tester.widget<AnimatedOpacity>(
          find.byKey(const ValueKey('library_update_banner_opacity')),
        );

    expect(alignWidget().heightFactor, 1.0);
    expect(opacityWidget().opacity, 1.0);

    // Scroll down: banner animates hidden.
    await tester.drag(find.byType(GridView), const Offset(0, -300));
    await pumpFrames(tester);

    expect(alignWidget().heightFactor, 0.0);
    expect(opacityWidget().opacity, 0.0);

    // Scroll up: banner animates back in.
    await tester.drag(find.byType(GridView), const Offset(0, 180));
    await pumpFrames(tester);

    expect(alignWidget().heightFactor, 1.0);
    expect(opacityWidget().opacity, 1.0);
  });

  testWidgets(
      'Pull-to-refresh triggers update check without blocking RefreshIndicator',
      (tester) async {
    await tester.pumpWidget(buildApp(tester));
    await pumpFrames(tester);
    await tester.tap(find.text('Saved'));
    await pumpFrames(tester);

    // Pull down on the Saved grid to trigger RefreshIndicator (GridView now
    // spans the full viewport behind the overlaid top bar, so its pull
    // threshold scales with the taller viewportDimension).
    await tester.fling(find.byType(GridView), const Offset(0, 420), 800);
    await pumpFrames(tester, 14);

    expect(updates.refreshCalls, 1);
    expect(find.textContaining('Checking updates'), findsOneWidget);

    // Only one KomaCircularProgressIndicator should be rendered (the banner's),
    // not a second floating RefreshProgressIndicator spinner.
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(find.byType(KomaCircularProgressIndicator), findsOneWidget);

    updates.pendingRefresh?.complete();
    await pumpFrames(tester);
  });
}
