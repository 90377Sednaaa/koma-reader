import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/services/saved_search_store.dart';

class _FeedRecordingSource extends MihonSourceAdapter {
  _FeedRecordingSource()
      : super(
          sourceId: '101',
          sourceName: 'MangaFire',
          baseUrl: 'https://mangafire.to',
        );

  final List<SourceFeed> requestedFeeds = [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    requestedFeeds.add(feed);
    return SourceFeedPage(
      entries: [
        SourceEntry(
          sourceId: id,
          key: 'k_${feed.name}',
          title: '${feed.name} Title',
          coverUrl: '',
        ),
      ],
      hasMore: false,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'SearchScreen defaults to All Sources dropdown and opens Source Picker sheet',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();
    final extAdapter = MihonSourceAdapter(
      sourceId: '12345',
      sourceName: 'Asura Scans',
      baseUrl: 'https://asuracomic.net',
    );
    await catalog.registerExtensionSources([extAdapter]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(),
        ),
      ),
    );
    await tester.pump();

    // Defaults to All Sources via dropdown trigger (no horizontal source chips).
    expect(find.byKey(const ValueKey('search_source_dropdown')), findsOneWidget);
    expect(find.text('All Sources'), findsOneWidget);
    expect(find.text('Asura Scans'), findsNothing);

    // Tapping the dropdown opens the Source Picker bottom sheet.
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('Search source'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);

    // Selecting a source closes the sheet and updates the dropdown trigger.
    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();
    expect(find.text('Search source'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search_source_dropdown')),
        matching: find.text('Asura Scans'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'Filter button is hidden on All Sources and appears after selecting a specific source',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();
    final extAdapter = MihonSourceAdapter(
      sourceId: '12345',
      sourceName: 'Asura Scans',
      baseUrl: 'https://asuracomic.net',
    );
    await catalog.registerExtensionSources([extAdapter]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(),
        ),
      ),
    );
    await tester.pump();

    // Filter button is hidden while on All Sources.
    expect(find.byKey(const ValueKey('search_filter_button')), findsNothing);

    // Pick Asura Scans from the source dropdown.
    await tester.tap(find.byKey(const ValueKey('search_source_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();

    // Now the Filter button appears and opens directly to Asura Scans filters.
    expect(find.byKey(const ValueKey('search_filter_button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search_filter_button')));
    await tester.pumpAndSettle();
    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Apply'), findsOneWidget);
  });

  testWidgets('Empty search field collapses suffixIcon slot to zero width',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(),
        ),
      ),
    );
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.suffixIconConstraints, const BoxConstraints());
    expect(find.byIcon(Icons.close_rounded), findsNothing);

    await tester.enterText(find.byType(TextField), 'berserk');
    await tester.pump();
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(
      tester.getSize(find.byType(IconButton).last).width,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets(
      'openRequest with Latest feed opens Discover scoped to that source on Latest and toggles Popular / List view',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final rec = _FeedRecordingSource();
    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([rec]);

    final openReq = ValueNotifier<
        ({String sourceId, SavedSearch? savedSearch, SourceFeed? feed})?>(
      (sourceId: rec.id, savedSearch: null, feed: SourceFeed.latest),
    );
    addTearDown(openReq.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: MaterialApp(
          home: SearchScreen(openRequest: openReq),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const ValueKey('discover_feed_popular')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover_feed_latest')), findsOneWidget);
    expect(rec.requestedFeeds, contains(SourceFeed.latest));
    expect(rec.requestedFeeds, isNot(contains(SourceFeed.trending)));
    expect(find.text('latest Title'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('discover_feed_popular')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(rec.requestedFeeds, contains(SourceFeed.trending));
    expect(find.text('trending Title'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('discover_layout_toggle')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
  });
}
