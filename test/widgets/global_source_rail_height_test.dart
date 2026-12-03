import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/global_source_rail.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSource extends ChapterSource {
  _FakeSource({
    required this.id,
    required this.name,
    this.delay = Duration.zero,
    this.shouldFail = false,
    this.results = const [],
  });

  @override
  final String id;
  @override
  final String name;
  final Duration delay;
  final bool shouldFail;
  final List<SourceEntry> results;

  /// How many times the rail asked this source for results.
  int calls = 0;

  @override
  String get keyPrefix => id;
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    int page = 1,
    Map<String, dynamic> extraParams = const {},
  }) async {
    calls++;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    if (shouldFail) throw Exception('Network failed');
    return SourceFeedPage(entries: results, hasMore: false);
  }

  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async => results;
  @override
  Future<SourceFeedPage> discover({int page = 1, SourceFeed feed = SourceFeed.latest, Map<String, dynamic> extraParams = const {}}) async => const SourceFeedPage.empty();
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async => const [];
}

Future<void> _pumpRail(WidgetTester tester, _FakeSource source) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        // A ListView lays its children out with unbounded height, so the rail
        // must be measured the same way - inside a Scaffold body a Column would
        // simply fill the viewport and hide the instability.
        body: SingleChildScrollView(
          child: GlobalSourceRail(
            source: source,
            query: 'query',
            onOpenSource: () {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('rail footprint is identical while loading and when empty',
      (tester) async {
    final source = _FakeSource(
      id: 'empty',
      name: 'Empty Source',
      delay: const Duration(milliseconds: 50),
    );
    await _pumpRail(tester, source);

    final loading = tester.getSize(find.byType(GlobalSourceRail));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('No results found'), findsOneWidget);
    final empty = tester.getSize(find.byType(GlobalSourceRail));

    expect(empty.height, loading.height,
        reason: 'an empty rail must not collapse the scroll extent under the '
            'reader - that is the bottom-of-list jitter');
  });

  testWidgets('rail footprint is identical while loading and with results',
      (tester) async {
    final source = _FakeSource(
      id: 'results',
      name: 'Results Source',
      delay: const Duration(milliseconds: 50),
      results: [
        const SourceEntry(
          sourceId: 'results',
          key: 'k1',
          title: 'One Piece',
          coverUrl: 'https://example.com/c1.jpg',
        ),
      ],
    );
    await _pumpRail(tester, source);

    final loading = tester.getSize(find.byType(GlobalSourceRail));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('One Piece'), findsOneWidget);
    final success = tester.getSize(find.byType(GlobalSourceRail));

    expect(success.height, loading.height,
        reason: 'a resolved rail must not grow the extent');
  });

  testWidgets('rail footprint is identical while loading and on error',
      (tester) async {
    final source = _FakeSource(
      id: 'error',
      name: 'Error Source',
      delay: const Duration(milliseconds: 50),
      shouldFail: true,
    );
    await _pumpRail(tester, source);

    final loading = tester.getSize(find.byType(GlobalSourceRail));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Could not search source'), findsOneWidget);
    final error = tester.getSize(find.byType(GlobalSourceRail));

    expect(error.height, loading.height,
        reason: 'an error rail must not move the rest of the list');
  });

  testWidgets('scrolling a resolved rail away and back does not re-fetch it',
      (tester) async {
    final sources = List.generate(
      6,
      (i) => _FakeSource(id: 's$i', name: 'Source $i'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView.builder(
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            itemCount: sources.length,
            itemBuilder: (_, i) => GlobalSourceRail(
              source: sources[i],
              // Title case, so the empty-result title-case retry never fires.
              query: 'Query',
              onOpenSource: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Only the rails in the viewport were built so far; each searched once.
    expect(sources[0].calls, 1);

    // Leave the first rails far behind, then return to the top.
    await tester.drag(find.byType(ListView).first, const Offset(0, -1600));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.drag(find.byType(ListView).first, const Offset(0, 1600));
    await tester.pump(const Duration(milliseconds: 50));

    expect([for (final s in sources) s.calls], [1, 1, 1, 1, 1, 1],
        reason: 'a re-mount would show the loading skeleton again and move '
            'the scroll extent');
  });

  testWidgets(
      'results hidden by Manga Preferences say so instead of "No results"',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = MangaPreferencesStore();
    await prefs.load();
    await prefs.setTypeHidden('manhwa', hidden: true);
    final catalog = CatalogProvider(
      chapterSources: const [],
      mangaPreferences: prefs,
    );
    addTearDown(catalog.dispose);

    final source = _FakeSource(
      id: 'tagged',
      name: 'Tagged Source',
      delay: const Duration(milliseconds: 50),
      results: [
        const SourceEntry(
          sourceId: 'tagged',
          key: 'k1',
          title: 'Solo Leveling',
          coverUrl: '',
          // Blob-shaped tag, the spelling community extensions use.
          genres: ['Action, Manhwa'],
        ),
      ],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GlobalSourceRail(
                source: source,
                query: 'Query',
                onOpenSource: () {},
              ),
            ),
          ),
        ),
      ),
    );
    final loading = tester.getSize(find.byType(GlobalSourceRail));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Hidden by Manga Preferences'), findsOneWidget);
    expect(find.text('No results found'), findsNothing,
        reason: 'the source answered - this device chose not to show it');
    expect(find.text('Solo Leveling'), findsNothing);
    expect(tester.getSize(find.byType(GlobalSourceRail)).height, loading.height,
        reason: 'a preference hide must use the same rail slot');
  });
}
