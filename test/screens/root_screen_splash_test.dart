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
import 'package:koma/screens/root_screen.dart';
import 'package:koma/screens/splash_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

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

class _StubSource extends ChapterSource {
  @override
  String get id => 'stub_source';
  @override
  String get name => 'Stub Source';
  @override
  String get keyPrefix => 'st';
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
      const SourceFeedPage.empty();
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

Widget _wrapRoot(Widget root) {
  final catalog = CatalogProvider(chapterSources: [_StubSource()]);
  final bookmarks = BookmarkProvider(
    store: BookmarkStore.inMemory(),
    localProgress: LocalProgressStore(),
  );
  final tracker = TrackerProvider(
    bookmarks: bookmarks,
    repository: _MemRepo(),
    tokenStore: TrackerTokenStore(read: (_) async => null),
  );
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider(create: (_) => UpdatesProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
    ],
    child: MaterialApp(
      theme: AppTheme.pureDark,
      home: root,
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('RootScreen shows SplashScreen initially', (tester) async {
    await tester.pumpWidget(
      _wrapRoot(const RootScreen(splashDuration: Duration(milliseconds: 1000))),
    );
    await tester.pump();

    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(SplashScreen), findsOneWidget);

    // Clear timer before teardown
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('RootScreen transitions to HomeShell when splash finishes',
      (tester) async {
    await tester.pumpWidget(
      _wrapRoot(const RootScreen(splashDuration: Duration(milliseconds: 500))),
    );
    await tester.pump();

    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);
  });

  testWidgets(
      'RootScreen defaults to 1s splashDuration, dissolves smoothly, and respects ready flag',
      (tester) async {
    final catalog = CatalogProvider(chapterSources: [_StubSource()]);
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
    final theme = ThemeProvider();
    addTearDown(() {
      catalog.dispose();
      bookmarks.dispose();
      tracker.dispose();
      updates.dispose();
      theme.dispose();
    });

    Widget buildApp({required bool ready, Duration splashDuration = const Duration(milliseconds: 1000)}) =>
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
            ChangeNotifierProvider<UpdatesProvider>.value(value: updates),
            ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: RootScreen(ready: ready, splashDuration: splashDuration),
          ),
        );

    // Still holds SplashScreen at 700ms even when ready is true (minimum 1s hold).
    await tester.pumpWidget(buildApp(ready: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);

    // After 1000ms, AnimatedSwitcher cross-dissolves SplashScreen -> HomeShell
    // over KomaDurations.medium3 (350ms), overlapping both mid-transition.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.byType(HomeShell), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(SplashScreen), findsNothing);

    // Also verifies ready: false holds past 0ms when bootstrap is still running.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(buildApp(ready: false, splashDuration: Duration.zero));
    await tester.pump();
    expect(find.byType(SplashScreen), findsOneWidget);

    await tester.pumpWidget(buildApp(ready: true, splashDuration: Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(HomeShell), findsOneWidget);
  });
}
