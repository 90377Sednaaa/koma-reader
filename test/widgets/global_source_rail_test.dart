import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/global_source_rail.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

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
    if (shouldFail) {
      throw Exception('Network failed');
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

/// A community extension whose search is behind a Cloudflare challenge. Only
/// these errors are actionable: the rail must offer the solve flow, while a
/// plain dead host keeps the generic Retry.
class _CloudflareBlockedAdapter extends MihonSourceAdapter {
  _CloudflareBlockedAdapter()
      : super(
          sourceId: '4242',
          sourceName: 'ManhuaUS',
          baseUrl: 'https://manhuaus.com',
        );

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    int page = 1,
    Map<String, dynamic> extraParams = const {},
  }) async {
    throw const MihonSourceCallException('Source blocked by Cloudflare');
  }
}

void main() {
  testWidgets('a Cloudflare-blocked community rail offers Solve, not just Retry', (tester) async {
    final source = _CloudflareBlockedAdapter();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GlobalSourceRail(
          source: source,
          query: 'One Piece',
          onOpenSource: () {},
        ),
      ),
    ));

    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Blocked by a Cloudflare challenge'), findsOneWidget);
    expect(find.text('Solve challenge'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('GlobalSourceRail displays loading shimmer then results on success', (tester) async {
    final source = _FakeSource(
      id: 'src1',
      name: 'Source One',
      delay: const Duration(milliseconds: 20),
      results: [
        const SourceEntry(sourceId: 'src1', key: 'k1', title: 'One Piece', coverUrl: 'https://example.com/c1.jpg'),
      ],
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GlobalSourceRail(
          source: source,
          query: 'One',
          onOpenSource: () {},
        ),
      ),
    ));

    // Initially loads
    expect(find.text('Source One'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));

    // Resolves to results
    expect(find.text('One Piece'), findsOneWidget);
  });

  testWidgets('GlobalSourceRail displays "No results found" when empty', (tester) async {
    final source = _FakeSource(id: 'src2', name: 'Source Two', results: const []);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GlobalSourceRail(
          source: source,
          query: 'Nonexistent',
          onOpenSource: () {},
        ),
      ),
    ));

    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('No results found'), findsOneWidget);
  });

  testWidgets('GlobalSourceRail displays error and allows retry', (tester) async {
    final source = _FakeSource(id: 'src3', name: 'Source Three', shouldFail: true);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GlobalSourceRail(
          source: source,
          query: 'Error test',
          onOpenSource: () {},
        ),
      ),
    ));

    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Could not search source'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('Tapping arrow invokes onOpenSource', (tester) async {
    var opened = false;
    final source = _FakeSource(id: 'src4', name: 'Source Four', results: const []);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GlobalSourceRail(
          source: source,
          query: 'Test',
          onOpenSource: () => opened = true,
        ),
      ),
    ));

    await tester.pump(const Duration(milliseconds: 50));
    final arrowFinder = find.byIcon(Icons.arrow_forward_rounded);
    expect(arrowFinder, findsOneWidget);
    await tester.tap(arrowFinder);
    expect(opened, isTrue);
  });

  testWidgets('GlobalSourceRail reactively prunes entries resolved as hidden format and shows Hidden by Manga Preferences', (tester) async {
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

    final source = _FakeSource(
      id: 'mihon_1',
      name: 'Community Source',
      results: const [
        SourceEntry(sourceId: 'mihon_1', key: 'solo', title: 'Solo Leveling', coverUrl: ''),
      ],
    );
    final catalog = CatalogProvider(
      chapterSources: [source],
      mangaPreferences: prefs,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          home: Scaffold(
            body: GlobalSourceRail(
              source: source,
              query: 'Solo',
              onOpenSource: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Solo Leveling'), findsOneWidget);

    completer.complete(const [
      UnifiedMangaMetadata(
        id: 501,
        titleEnglish: 'Solo Leveling',
        coverUrl: '',
        format: 'Manhwa',
      ),
    ]);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Solo Leveling'), findsNothing);
    expect(find.text('Hidden by Comic Preferences'), findsOneWidget);
  });

  testWidgets('GlobalSourceRail ignores stale response when query updates mid-flight', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = MangaPreferencesStore();
    await prefs.load();
    await prefs.setTypeHidden('manhwa', hidden: true);

    final oldCompleter = Completer<SourceFeedPage>();
    final newCompleter = Completer<SourceFeedPage>();
    final source = _QueryRoutingSource(
      id: 'mihon_1',
      name: 'Community Source',
      handler: (query) => query == 'Old' ? oldCompleter.future : newCompleter.future,
    );
    final catalog = CatalogProvider(
      chapterSources: [source],
      mangaPreferences: prefs,
    );
    final metaService = MangaMetadataService(
      resolveRemote: (_) async => const [],
      resolveRemoteById: (_) async => null,
    );
    MangaMetadataService.instanceForTesting = metaService;
    addTearDown(MangaMetadataService.resetInstanceForTesting);

    Widget buildHost(String q) => ChangeNotifierProvider<CatalogProvider>.value(
          value: catalog,
          child: MaterialApp(
            home: Scaffold(
              body: GlobalSourceRail(
                source: source,
                query: q,
                onOpenSource: () {},
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildHost('Old'));
    await tester.pumpWidget(buildHost('New'));

    newCompleter.complete(const SourceFeedPage(
      entries: [
        SourceEntry(sourceId: 'mihon_1', key: 'new1', title: 'New Manga', coverUrl: '', format: 'manga'),
      ],
      hasMore: false,
    ));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('New Manga'), findsOneWidget);

    // Late arrival of Old must NOT clobber _rawEntries when prefs/metadata later notify.
    oldCompleter.complete(const SourceFeedPage(
      entries: [
        SourceEntry(sourceId: 'mihon_1', key: 'old1', title: 'Old Result', coverUrl: '', format: 'manga'),
      ],
      hasMore: false,
    ));
    await tester.pump(const Duration(milliseconds: 50));
    catalog.notifyMangaPreferencesChanged();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('New Manga'), findsOneWidget);
    expect(find.text('Old Result'), findsNothing);
  });
}

class _QueryRoutingSource extends _FakeSource {
  _QueryRoutingSource({
    required super.id,
    required super.name,
    required this.handler,
  });

  final Future<SourceFeedPage> Function(String query) handler;

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    int page = 1,
    Map<String, dynamic> extraParams = const {},
  }) =>
      handler(query);
}
