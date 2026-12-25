import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home_shell.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/screens/updates/updates_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/updates_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/pill_nav_bar.dart';

class _FakePendingUpdateExtService extends MihonExtensionService {
  @override
  int get pendingUpdateCount => 1;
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
    return mappings.values.where((m) => m.tracker == trackerId).toList();
  }
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

class _FakeSource extends ChapterSource {
  _FakeSource(this.id);
  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => '$id:';

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.trending,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage(entries: [], hasMore: false);
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

Future<void> _settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'HomeShell replaces PillNavBar with selection bar when Library card is long-pressed',
      (tester) async {
    tester.view.physicalSize = const Size(599, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    await bookmarks.toggleEntry(
      key: 'extA',
      title: 'Solo Leveling',
      coverUrl: '',
      sourceId: 'sample_ext',
      sourceKey: 'solo-leveling',
    );

    final tracker = TrackerProvider(
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(read: (_) async => null),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider(create: (_) => UpdatesProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: const MaterialApp(
          home: HomeShell(),
        ),
      ),
    );

    await _settleFrames(tester);

    // Verify PillNavBar is initially visible
    expect(find.byType(PillNavBar), findsOneWidget);
    expect(find.byKey(const ValueKey('shell_pill_nav_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('library_bottom_selection_bar')), findsNothing);

    // Switch to Library tab (index 1)
    await tester.tap(find.text('Library'));
    await _settleFrames(tester);

    // Tap Saved tab in Library
    await tester.tap(find.text('Saved'));
    await _settleFrames(tester);

    // PillNavBar is still visible
    expect(find.byKey(const ValueKey('shell_pill_nav_bar')), findsOneWidget);
    expect(find.text('Solo Leveling'), findsOneWidget);

    // Long press the card to activate selection mode
    await tester.longPress(find.text('Solo Leveling'));
    await _settleFrames(tester);

    // PillNavBar is replaced by the selection bar in bottomNavigationBar
    expect(find.byKey(const ValueKey('shell_pill_nav_bar')), findsNothing);
    expect(find.byKey(const ValueKey('library_bottom_selection_bar')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library_bottom_selection_bar')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    ); // 1 item selected

    // Tap cancel (X) on selection bar to exit selection mode
    await tester.tap(find.byIcon(Icons.close_rounded));
    await _settleFrames(tester);

    // PillNavBar returns!
    expect(find.byKey(const ValueKey('shell_pill_nav_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('library_bottom_selection_bar')), findsNothing);
  });

  testWidgets('HomeShell mounts secondary tabs lazily on first visit and keeps them alive',
      (tester) async {
    tester.view.physicalSize = const Size(599, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final tracker = TrackerProvider(
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(read: (_) async => null),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider(create: (_) => UpdatesProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: const MaterialApp(
          home: HomeShell(),
        ),
      ),
    );
    await _settleFrames(tester);

    // Frame 0: only Home is mounted; secondary tabs are not in the tree yet.
    expect(find.byType(UpdatesScreen, skipOffstage: false), findsNothing);
    expect(find.byType(LibraryScreen, skipOffstage: false), findsNothing);
    expect(find.byType(ProfileScreen, skipOffstage: false), findsNothing);

    // Visit Library -> only Library mounts.
    await tester.tap(find.text('Library'));
    await _settleFrames(tester);
    expect(find.byType(LibraryScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(UpdatesScreen, skipOffstage: false), findsNothing);
    expect(find.byType(ProfileScreen, skipOffstage: false), findsNothing);

    // Return to Home -> Library stays alive offstage.
    await tester.tap(find.text('Home'));
    await _settleFrames(tester);
    expect(find.byType(LibraryScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets(
      'HomeShell tablet NavigationRail shows Updates badge and Profile update dot',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final prevExt = MihonExtensionService.instance;
    MihonExtensionService.setInstanceForTesting(_FakePendingUpdateExtService());
    addTearDown(() => MihonExtensionService.setInstanceForTesting(prevExt));

    final now = DateTime.now();
    SharedPreferences.setMockInitialValues({
      UpdatesStore.storageKey: jsonEncode({
        'extA': TitleUpdate(
          key: 'extA',
          title: 'Solo Leveling',
          coverUrl: '',
          malId: 0,
          sourceId: 'sample_ext',
          sourceKey: 'solo-leveling',
          newCount: 1,
          started: false,
          latestLabel: 'Ch. 2',
          latestIndex: 1,
          checkedAt: now,
          chapters: [
            ChapterUpdateEntry(
              chapterId: 'ch2',
              label: 'Ch. 2',
              chapterNumber: 2,
              chapterIndex: 1,
              detectedAt: now,
            ),
          ],
        ).toJson(),
      }),
    });

    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final tracker = TrackerProvider(
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(read: (_) async => null),
    );
    final updates = UpdatesProvider();
    await updates.loadPersisted();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<UpdatesProvider>.value(value: updates),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: const MaterialApp(
          home: HomeShell(),
        ),
      ),
    );
    await _settleFrames(tester);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byKey(const Key('rail_updates_badge')), findsOneWidget);
    expect(find.byKey(const Key('rail_profile_update_dot')), findsOneWidget);
  });
}
