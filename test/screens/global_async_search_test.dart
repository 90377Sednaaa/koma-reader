import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/global_source_rail.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/chapter_source.dart';

class _MockSource extends ChapterSource {
  _MockSource({
    required this.id,
    required this.name,
    this.delay = Duration.zero,
    this.results = const [],
  });

  @override
  final String id;
  @override
  final String name;
  final Duration delay;
  final List<SourceEntry> results;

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
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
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

void main() {
  testWidgets('SearchScreen in "all" scope renders async rails and fast source displays before slow source', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fastSource = _MockSource(
      id: 'fast',
      name: 'Fast Source',
      delay: const Duration(milliseconds: 10),
      results: [
        const SourceEntry(sourceId: 'fast', key: 'f1', title: 'Fast Manga Result', coverUrl: ''),
      ],
    );
    final slowSource = _MockSource(
      id: 'slow',
      name: 'Slow Source',
      delay: const Duration(milliseconds: 300),
      results: [
        const SourceEntry(sourceId: 'slow', key: 's1', title: 'Slow Manga Result', coverUrl: ''),
      ],
    );

    final catalog = CatalogProvider(chapterSources: [fastSource, slowSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(initialQuery: 'Manga'),
        ),
      ),
    );

    // Initial pump
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Both rails mounted
    expect(find.byType(GlobalSourceRail), findsNWidgets(2));

    // Fast source finished and rendered its title
    expect(find.text('Fast Manga Result'), findsOneWidget);

    // Slow source result title not yet rendered
    expect(find.text('Slow Manga Result'), findsNothing);

    // Advance time for slow source
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Slow Manga Result'), findsOneWidget);
  });

  testWidgets('Tapping header arrow switches scope to that source', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final source1 = _MockSource(
      id: 'src1',
      name: 'First Source',
      results: [
        const SourceEntry(sourceId: 'src1', key: 'k1', title: 'First Manga', coverUrl: ''),
      ],
    );
    final source2 = _MockSource(
      id: 'src2',
      name: 'Second Source',
      results: const [],
    );

    final catalog = CatalogProvider(chapterSources: [source1, source2]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(initialQuery: 'First'),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Find arrow in the first GlobalSourceRail and tap it
    final arrowFinder = find.descendant(
      of: find.byType(GlobalSourceRail).first,
      matching: find.byIcon(Icons.arrow_forward_rounded),
    );
    expect(arrowFinder, findsOneWidget);
    await tester.tap(arrowFinder);

    // Bounded pump (avoid pumpAndSettle due to shimmers)
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Now scope has switched to First Source, so GlobalSourceRail is replaced by InfiniteSourceGrid
    expect(find.byType(GlobalSourceRail), findsNothing);
  });

  testWidgets('SearchScreen configures scroll onDrag dismiss, zero scrollPadding, and unique rail keys', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final source1 = _MockSource(id: 'src1', name: 'Source 1');
    final source2 = _MockSource(id: 'src2', name: 'Source 2');

    final catalog = CatalogProvider(chapterSources: [source1, source2]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(initialQuery: 'query'),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.scrollPadding, EdgeInsets.zero);

    final listView = tester.widget<ListView>(find.byType(ListView).first);
    expect(listView.keyboardDismissBehavior, ScrollViewKeyboardDismissBehavior.onDrag);

    final rail1 = tester.widget<GlobalSourceRail>(find.byType(GlobalSourceRail).at(0));
    final rail2 = tester.widget<GlobalSourceRail>(find.byType(GlobalSourceRail).at(1));
    expect(rail1.key, isNot(equals(rail2.key)));
    expect((rail1.key as ValueKey).value.toString(), contains('src1'));
    expect((rail2.key as ValueKey).value.toString(), contains('src2'));
  });
}
