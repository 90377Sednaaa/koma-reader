import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/widgets/infinite_source_grid.dart';

SourceEntry _entry(int i) => SourceEntry(
      sourceId: 'test',
      key: 'k$i',
      title: 'Title $i',
      coverUrl: '',
    );

List<SourceEntry> _batch(int from, int to) =>
    [for (var i = from; i <= to; i++) _entry(i)];

Widget _host(Future<SourceFeedPage> Function(int) loader) => MaterialApp(
      home: Scaffold(
        body: InfiniteSourceGrid(loader: loader),
      ),
    );

/// Scrolls the lazy grid until [finder] matches something that is built.
Future<void> _reveal(
  WidgetTester tester,
  Finder finder, {
  double delta = 400,
  int maxSteps = 40,
}) async {
  for (var step = 0; step < maxSteps; step++) {
    await tester.pump(const Duration(milliseconds: 60));
    if (finder.evaluate().isNotEmpty) return;
    await tester.drag(find.byType(GridView).first, Offset(0, -delta));
  }
  fail('never revealed $finder');
}

void main() {
  testWidgets('filter-shrunk pages keep loading while the source has more',
      (tester) async {
    // Page 1 carries only 21 entries - the count a Manga Preferences
    // filter can shrink a 32-row SourceGamma page down to. The old
    // "fewer than pageSize items" heuristic treated that as the end of
    // the catalog; the source's own hasMore signal must keep the grid
    // scrolling.
    final calls = <int>[];
    Future<SourceFeedPage> loader(int page) async {
      calls.add(page);
      return switch (page) {
        1 => SourceFeedPage(entries: _batch(1, 21), hasMore: true),
        2 => SourceFeedPage(entries: _batch(22, 42), hasMore: true),
        _ => const SourceFeedPage.empty(),
      };
    }

    await tester.pumpWidget(_host(loader));
    await tester.pump(); // page 1 lands
    expect(calls, [1]);

    await tester.drag(find.byType(GridView), const Offset(0, -9000));
    await tester.pump(); // page 2 requested and appended
    await tester.pump(const Duration(milliseconds: 100));
    // The responsive column count changes how many rows fit on screen, so
    // a single big drag can legitimately chain into page 3. The contract
    // under test is "page 2 was requested", not "only two calls happened".
    expect(calls.take(2).toList(), [1, 2],
        reason: 'a 21-item page with hasMore:true must load the next page');

    // Let the BouncingScrollPhysics overscroll spring from the -9000 drag
    // settle back to maxScrollExtent before revealing the last item.
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Lazy grid: page-2 tiles only mount once the viewport reaches them.
    await _reveal(tester, find.text('Title 42'));
    expect(find.text('Title 42'), findsOneWidget,
        reason: 'page 2 items must be appended to the grid');

    // Drain StaggerIn entrance timers so nothing is pending at teardown.
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('hasMore:false ends the list even with entries left',
      (tester) async {
    final calls = <int>[];
    Future<SourceFeedPage> loader(int page) async {
      calls.add(page);
      return switch (page) {
        1 => SourceFeedPage(entries: _batch(1, 21), hasMore: false),
        _ => const SourceFeedPage.empty(),
      };
    }

    await tester.pumpWidget(_host(loader));
    await tester.pump();
    expect(calls, [1]);

    await tester.drag(find.byType(GridView), const Offset(0, -9000));
    await tester.pump();
    // Let the BouncingScrollPhysics overscroll-restore animate to rest so
    // no late frames mount new items afterward.
    await tester.pump(const Duration(milliseconds: 600));
    expect(calls, [1], reason: 'hasMore:false must not fetch page 2');

    // Drain StaggerIn entrance timers so nothing is pending at teardown.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('an empty page ends the list even if hasMore claims more',
      (tester) async {
    final calls = <int>[];
    Future<SourceFeedPage> loader(int page) async {
      calls.add(page);
      return switch (page) {
        1 => SourceFeedPage(entries: _batch(1, 21), hasMore: true),
        2 => const SourceFeedPage(entries: [], hasMore: true),
        _ => const SourceFeedPage.empty(),
      };
    }

    await tester.pumpWidget(_host(loader));
    await tester.pump();
    await tester.drag(find.byType(GridView), const Offset(0, -9000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(calls, [1, 2]);

    // Still at the bottom: the defensive stop must not fetch again.
    await tester.drag(find.byType(GridView), const Offset(0, -2000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(calls, [1, 2], reason: 'empty page must end the list');

    // Drain StaggerIn entrance timers so nothing is pending at teardown.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a failed later page shows Retry instead of endless skeletons',
      (tester) async {
    final calls = <int>[];
    Future<SourceFeedPage> loader(int page) async {
      calls.add(page);
      return switch (page) {
        1 => SourceFeedPage(entries: _batch(1, 21), hasMore: true),
        _ => const SourceFeedPage.failed(
            "Couldn't reach example.com: the request timed out."),
      };
    }

    await tester.pumpWidget(_host(loader));
    await tester.pump();
    expect(calls, [1]);

    await tester.drag(find.byType(GridView), const Offset(0, -9000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Retry'), findsOneWidget,
        reason: 'a page > 1 failure must be visible and actionable');
    expect(find.textContaining('timed out'), findsOneWidget);

    // No auto-retry storm while the error is showing.
    await tester.drag(find.byType(GridView), const Offset(0, -2000));
    await tester.pump();
    expect(calls, [1, 2]);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(calls, [1, 2, 2],
        reason: 'Retry must re-request the failed page, not skip to page 3');

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a failed first page shows the reason and a Retry button',
      (tester) async {
    Future<SourceFeedPage> loader(int page) async =>
        const SourceFeedPage.failed(
            "Couldn't reach example.com: the request timed out.");

    await tester.pumpWidget(_host(loader));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('timed out'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('reactively prunes entries hidden by newly-resolved AniList metadata and loads next page when low', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = MangaPreferencesStore();
    await prefs.load();
    await prefs.setTypeHidden('manhwa', hidden: true);

    final completer = Completer<List<UnifiedMangaMetadata>>();
    final metaService = MangaMetadataService(
      resolveRemote: (_) => completer.future,
      resolveRemoteById: (_) async => null,
    );
    MangaMetadataService.instanceForTesting = metaService;
    addTearDown(MangaMetadataService.resetInstanceForTesting);

    final catalog = CatalogProvider(
      chapterSources: const [],
      mangaPreferences: prefs,
    );

    final calls = <int>[];
    Future<SourceFeedPage> loader(int page) async {
      calls.add(page);
      if (page == 1) {
        return const SourceFeedPage(
          entries: [
            SourceEntry(sourceId: 'mihon_1', key: 'solo', title: 'Solo Leveling', coverUrl: ''),
            SourceEntry(sourceId: 'mihon_1', key: 'op', title: 'One Piece', coverUrl: '', format: 'manga'),
          ],
          hasMore: true,
        );
      }
      return const SourceFeedPage(
        entries: [
          SourceEntry(sourceId: 'mihon_1', key: 'bleach', title: 'Bleach', coverUrl: '', format: 'manga'),
        ],
        hasMore: false,
      );
    }

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          home: Scaffold(body: InfiniteSourceGrid(loader: loader)),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);

    completer.complete(const [
      UnifiedMangaMetadata(
        id: 501,
        titleEnglish: 'Solo Leveling',
        coverUrl: '',
        format: 'Manhwa',
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Solo Leveling'), findsNothing);
    expect(find.text('One Piece'), findsOneWidget);
    expect(calls, [1, 2]);
    expect(find.text('Bleach'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('continues loading when CatalogProvider filters an entire page down to empty with hasMore:true', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = MangaPreferencesStore();
    await prefs.load();
    await prefs.setTypeHidden('manhwa', hidden: true);

    final source = _TwoPageFilteredSource();
    final catalog = CatalogProvider(
      chapterSources: [source],
      mangaPreferences: prefs,
    );
    await catalog.setPrimarySource(source.id);

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          home: Scaffold(
            body: InfiniteSourceGrid(
              loader: (page) => catalog.loadSection(CatalogSection.popularWeek, page),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(source.pagesRequested, [1, 2]);
    expect(find.text('Real Manga Page 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}

class _TwoPageFilteredSource extends ChapterSource {
  final List<int> pagesRequested = [];

  @override
  String get id => 'filtered_test';
  @override
  String get name => 'Filtered Test';
  @override
  String get keyPrefix => 'ft';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    pagesRequested.add(page);
    if (page == 1) {
      return const SourceFeedPage(
        entries: [
          SourceEntry(sourceId: 'filtered_test', key: 'm1', title: 'Manhwa 1', coverUrl: '', format: 'manhwa'),
          SourceEntry(sourceId: 'filtered_test', key: 'm2', title: 'Manhwa 2', coverUrl: '', format: 'manhwa'),
        ],
        hasMore: true,
      );
    }
    return const SourceFeedPage(
      entries: [
        SourceEntry(sourceId: 'filtered_test', key: 'j1', title: 'Real Manga Page 2', coverUrl: '', format: 'manga'),
      ],
      hasMore: false,
    );
  }

  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async => const [];
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}