import 'package:flutter_test/flutter_test.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubMihonService extends MihonExtensionService {
  _StubMihonService({
    this.popularReply = const {'entries': <dynamic>[], 'hasMore': false},
  });

  Map<String, dynamic> popularReply;
  int popularCalls = 0;
  int searchCalls = 0;

  @override
  Future<Map<String, dynamic>> getPopular(
    String sourceId, {
    int page = 1,
  }) async {
    popularCalls++;
    return popularReply;
  }

  @override
  Future<Map<String, dynamic>> getLatest(
    String sourceId, {
    int page = 1,
  }) async {
    return const {'entries': <dynamic>[], 'hasMore': false};
  }

  @override
  Future<Map<String, dynamic>> search(
    String sourceId,
    String query, {
    int page = 1,
    List<Map<String, dynamic>> filters = const [],
  }) async {
    searchCalls++;
    return const {'entries': <dynamic>[], 'hasMore': false};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'MihonSourceAdapter.discover surfaces native error on SourceFeedPage and CatalogProvider preserves it',
    () async {
      final service = _StubMihonService(
        popularReply: const {
          'entries': <dynamic>[],
          'hasMore': false,
          'error': 'Source blocked by Cloudflare (interactive challenge)',
        },
      );
      final adapter = MihonSourceAdapter(
        sourceId: '999',
        sourceName: 'ExampleSource',
        baseUrl: 'https://example.test',
        service: service,
      );

      final direct = await adapter.discover(page: 1, feed: SourceFeed.trending);
      expect(direct.entries, isEmpty);
      expect(
        direct.error,
        contains('Cloudflare'),
      );

      final catalog = CatalogProvider();
      addTearDown(catalog.dispose);
      await catalog.registerExtensionSources([adapter]);

      final page = await catalog.searchPage(
        '',
        page: 1,
        scope: {adapter.id},
        browseFeed: SourceFeed.trending,
      );
      expect(page.entries, isEmpty);
      expect(page.error, contains('Cloudflare'));
    },
  );

  test(
    'CatalogProvider.searchPage ignores filters saved on other sources when browsing a scoped source',
    () async {
      final serviceA = _StubMihonService();
      final serviceB = _StubMihonService(
        popularReply: const {
          'entries': [
            {
              'url': '/manga/1',
              'title': 'Popular Hit',
              'thumbnail_url': '',
            },
          ],
          'hasMore': false,
        },
      );
      final sourceA = MihonSourceAdapter(
        sourceId: '101',
        sourceName: 'Source A',
        baseUrl: 'https://a.example.test',
        service: serviceA,
      );
      final sourceB = MihonSourceAdapter(
        sourceId: '202',
        sourceName: 'Source B',
        baseUrl: 'https://b.example.test',
        service: serviceB,
      );

      final catalog = CatalogProvider();
      addTearDown(catalog.dispose);
      await catalog.registerExtensionSources([sourceA, sourceB]);

      final page = await catalog.searchPage(
        '',
        page: 1,
        scope: {sourceB.id},
        mihonFilters: {
          sourceA.id: [
            {'type': 'CheckBox', 'name': 'Action', 'state': true},
          ],
        },
        browseFeed: SourceFeed.trending,
      );

      expect(serviceB.popularCalls, 1);
      expect(serviceB.searchCalls, 0);
      expect(page.entries.map((e) => e.title), ['Popular Hit']);
    },
  );

  testWidgets(
    'SearchScreen shows real extension error with Retry and Open in WebView instead of "No titles match your filters"',
    (tester) async {
      final service = _StubMihonService(
        popularReply: const {
          'entries': <dynamic>[],
          'hasMore': false,
          'error': 'Source blocked by Cloudflare: https://example.test',
        },
      );
      final adapter = MihonSourceAdapter(
        sourceId: '777',
        sourceName: 'ExampleSource',
        baseUrl: 'https://example.test',
        service: service,
      );

      final catalog = CatalogProvider();
      addTearDown(catalog.dispose);
      await catalog.registerExtensionSources([adapter]);

      final openRequest =
          ValueNotifier<({String sourceId, SourceFeed? feed})?>((
        sourceId: adapter.id,
        feed: SourceFeed.trending,
      ));
      addTearDown(openRequest.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: SearchScreen(openRequest: openRequest),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No titles match your filters'), findsNothing);
      expect(find.textContaining('Cloudflare'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('discover_error_webview_button')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'SearchScreen shows unfiltered empty message (not "No titles match your filters") when an unfiltered source returns empty',
    (tester) async {
      final service = _StubMihonService(
        popularReply: const {'entries': <dynamic>[], 'hasMore': false},
      );
      final adapter = MihonSourceAdapter(
        sourceId: '778',
        sourceName: 'ExampleSource',
        baseUrl: 'https://example.test',
        service: service,
      );

      final catalog = CatalogProvider();
      addTearDown(catalog.dispose);
      await catalog.registerExtensionSources([adapter]);

      final openRequest =
          ValueNotifier<({String sourceId, SourceFeed? feed})?>((
        sourceId: adapter.id,
        feed: SourceFeed.trending,
      ));
      addTearDown(openRequest.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: SearchScreen(openRequest: openRequest),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No titles match your filters'), findsNothing);
      expect(
        find.text('No titles available from ExampleSource right now'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'SearchScreen explains when Comic Preferences hid all titles from a scoped source',
    (tester) async {
      final prefsStore = MangaPreferencesStore();
      await prefsStore.load();
      await prefsStore.setTypeHidden('manhwa', hidden: true);

      final service = _StubMihonService(
        popularReply: const {
          'entries': [
            {
              'url': '/manga/solo',
              'title': 'Solo Manhwa',
              'genre': 'Manhwa, Action',
              'thumbnail_url': '',
            },
          ],
          'hasMore': false,
        },
      );
      final adapter = MihonSourceAdapter(
        sourceId: '779',
        sourceName: 'ExampleSource',
        baseUrl: 'https://example.test',
        service: service,
      );

      final catalog = CatalogProvider(mangaPreferences: prefsStore);
      addTearDown(catalog.dispose);
      await catalog.registerExtensionSources([adapter]);

      final openRequest =
          ValueNotifier<({String sourceId, SourceFeed? feed})?>((
        sourceId: adapter.id,
        feed: SourceFeed.trending,
      ));
      addTearDown(openRequest.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: SearchScreen(openRequest: openRequest),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No titles match your filters'), findsNothing);
      expect(
        find.text(
          'Titles from ExampleSource were hidden by your Comic Preferences.',
        ),
        findsOneWidget,
      );
      expect(find.text('Comic Preferences'), findsOneWidget);
    },
  );
}
