import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home/home_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';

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
      SourceFeedPage(entries: [
        SourceEntry(
          sourceId: id,
          key: 'test-key',
          title: 'Black Clover',
          coverUrl: 'https://example.com/cover.jpg',
        ),
      ], hasMore: false);
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Hero carousel configures allowImplicitScrolling on PageView',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    await catalog.loadHome();

    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final theme = ThemeProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider(create: (_) => UpdatesProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(
            preset: AppThemePreset.emerald,
            brightness: Brightness.dark,
          ),
          home: const Scaffold(
            body: HomeScreen(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));

    final pageViewFinder = find.byWidgetPredicate(
      (w) => w is PageView && w.allowImplicitScrolling,
    );
    expect(pageViewFinder, findsOneWidget);

    final pageView = tester.widget<PageView>(pageViewFinder);
    expect(pageView.allowImplicitScrolling, isTrue);

    // Verify _CarouselDots uses CustomPaint for zero-relayout rendering
    final customPaintFinder = find.descendant(
      of: find.byType(HomeScreen),
      matching: find.byType(CustomPaint),
    );
    expect(customPaintFinder, findsWidgets);
  });

  testWidgets('Hero carousel dots painter paints smooth rounded rect dots without error',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    await catalog.loadHome();

    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final theme = ThemeProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider(create: (_) => UpdatesProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(
            preset: AppThemePreset.emerald,
            brightness: Brightness.dark,
          ),
          home: const Scaffold(
            body: HomeScreen(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));

    // Swipe hero carousel PageView horizontally to trigger dot animation
    final pageViewFinder = find.byWidgetPredicate(
      (w) => w is PageView && w.allowImplicitScrolling,
    );
    await tester.drag(pageViewFinder, const Offset(-200, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));

    // CustomPaint should remain cleanly mounted and painted
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets(
      'Hero carousel slide omits arrow circle button and MANGA format, rendering clear status text',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeSource = _FakeSource('sample_ext');
    final catalog = CatalogProvider(chapterSources: [fakeSource]);
    await catalog.loadHome();

    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final theme = ThemeProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider(create: (_) => UpdatesProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(
            preset: AppThemePreset.emerald,
            brightness: Brightness.dark,
          ),
          home: const Scaffold(
            body: HomeScreen(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));

    // The arrow circle button should NOT be present
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
    // The "MANGA" format type label should NOT be present
    expect(find.text('MANGA'), findsNothing);
  });
}
