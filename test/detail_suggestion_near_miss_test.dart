import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/metadata/suggestion_match_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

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

/// A source whose search returns whatever the test hands it, so the title
/// matcher can be made to refuse a hit the source really does list.
class _StubSource extends ChapterSource {
  _StubSource({this.hits = const []});

  final List<SourceEntry> hits;

  int searchCalls = 0;
  int chaptersCalls = 0;
  final List<String> queries = [];

  @override
  String get id => 'sample_ext';
  @override
  String get name => 'Sample';
  @override
  String get keyPrefix => 'se';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    searchCalls++;
    queries.add(q);
    return hits;
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCalls++;
    return [Chapter(id: '${entry.key}-c1', number: 1, title: 'Chapter 1')];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://example.invalid/p0.jpg'];
}

void main() {
  late Directory root;

  const providerChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    Intl.defaultLocale = 'en_US';
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('detail_near_miss_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, (call) async {
      switch (call.method) {
        case 'getTemporaryDirectory':
        case 'getApplicationDocumentsDirectory':
        case 'getApplicationSupportDirectory':
          return root.path;
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, null);
    SuggestionMatchStore.instanceForTesting = (null);
    Intl.defaultLocale = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> pumpDetail(
    WidgetTester tester, {
    required ChapterSource source,
    required DetailArgs args,
  }) async {
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    tester.view.physicalSize = const Size(900, 1800);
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

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [source]),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const MangaDetailScreen(),
                    settings: RouteSettings(arguments: args),
                  ),
                );
              });
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  // A suggestion is an AniList record, so its title is a translation of what
  // the source lists. This pair is exactly what the old screen reported as
  // "No source carries this title yet." while the source had it all along.
  const suggestion = Manga(
    id: 119257,
    title: 'Omniscient Reader',
    titleEnglish: 'Omniscient Reader',
    coverUrl: '',
  );
  const nearMiss = SourceEntry(
    sourceId: 'sample_ext',
    key: 'orv',
    title: "Omniscient Reader's Viewpoint",
    coverUrl: '',
  );

  testWidgets(
      'a refused search hit is offered for a manual pick, not reported as missing',
      (tester) async {
    SuggestionMatchStore.instanceForTesting = (SuggestionMatchStore(seed: const {}));
    final source = _StubSource(hits: const [nearMiss]);

    await pumpDetail(
      tester,
      source: source,
      args: const DetailArgs(
        manga: suggestion,
        preferredSourceId: 'sample_ext',
      ),
    );

    expect(source.searchCalls, greaterThan(0));
    expect(find.text('No source carries this title yet.'), findsNothing);
    expect(find.text('No exact match found.'), findsOneWidget);
    expect(find.textContaining('1 similar title'), findsOneWidget);
    expect(find.text('Choose the right title'), findsOneWidget);
  });

  testWidgets('picking a near miss loads its chapters and is remembered',
      (tester) async {
    final store = SuggestionMatchStore(seed: const {});
    SuggestionMatchStore.instanceForTesting = (store);
    final source = _StubSource(hits: const [nearMiss]);

    await pumpDetail(
      tester,
      source: source,
      args: const DetailArgs(
        manga: suggestion,
        preferredSourceId: 'sample_ext',
      ),
    );

    await tester.tap(find.text('Choose the right title'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // The sheet lists the hit the matcher refused.
    expect(find.text("Omniscient Reader's Viewpoint"), findsWidgets);
    await tester.tap(find.text("Omniscient Reader's Viewpoint").last);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }

    expect(find.textContaining('Ch. 1'), findsOneWidget);
    expect(source.chaptersCalls, 1);
    // Remembered under the suggestion's own title, so the next visit skips
    // the search entirely.
    expect(
      store.lookup(sourceId: 'sample_ext', title: 'Omniscient Reader'),
      isNotNull,
    );
  });

  testWidgets('a source with no hits at all still says it carries nothing',
      (tester) async {
    SuggestionMatchStore.instanceForTesting = (SuggestionMatchStore(seed: const {}));
    final source = _StubSource();

    await pumpDetail(
      tester,
      source: source,
      args: const DetailArgs(
        manga: suggestion,
        preferredSourceId: 'sample_ext',
      ),
    );

    expect(find.text('No source carries this title yet.'), findsOneWidget);
    expect(find.text('Choose the right title'), findsNothing);
  });

  testWidgets('a remembered pick resolves without searching again',
      (tester) async {
    final store = SuggestionMatchStore(seed: const {});
    SuggestionMatchStore.instanceForTesting = (store);
    await store.remember(
      sourceId: 'sample_ext',
      title: 'Omniscient Reader',
      entryKey: 'orv',
      entryTitle: "Omniscient Reader's Viewpoint",
    );
    final source = _StubSource(hits: const [nearMiss]);

    await pumpDetail(
      tester,
      source: source,
      args: const DetailArgs(
        manga: suggestion,
        preferredSourceId: 'sample_ext',
      ),
    );

    expect(source.searchCalls, 0);
    expect(source.chaptersCalls, 1);
    expect(find.textContaining('Ch. 1'), findsOneWidget);
  });

  group('Suggestions section', () {
    testWidgets('an empty lookup keeps its section and offers a retry',
        (tester) async {
      SuggestionMatchStore.instanceForTesting =
          SuggestionMatchStore(seed: const {});
      final source = _StubSource(hits: const [nearMiss]);

      await pumpDetail(
        tester,
        source: source,
        args: const DetailArgs(
          manga: suggestion,
          preferredSourceId: 'sample_ext',
        ),
      );

      // The rail does not vanish when there is nothing to show.
      expect(find.text('Suggestions'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('suggestions_empty')),
        findsOneWidget,
      );
      expect(find.text('No suggestions for this title'), findsOneWidget);

      // "Check again" is a real retry, and an empty answer keeps the section
      // (and its action) in place instead of removing them.
      await tester.tap(find.byKey(const ValueKey('suggestions_empty_retry')));
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      expect(
        find.byKey(const ValueKey('suggestions_empty')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('suggestions_empty_retry')),
        findsOneWidget,
      );
    });
  });

  group('SuggestionMatchStore', () {
    test('lookup normalizes punctuation and case', () async {
      final store = SuggestionMatchStore(seed: const {});
      await store.remember(
        sourceId: 's1',
        title: 'Omniscient Reader',
        entryKey: 'k1',
        entryTitle: 'Omniscient Reader',
      );
      expect(
        store.lookup(sourceId: 's1', title: 'omniscient  reader!'),
        isNotNull,
      );
      // Scoped per source: another source has its own key for this title.
      expect(store.lookup(sourceId: 's2', title: 'Omniscient Reader'), isNull);
    });

    test('ignores empty identities instead of storing a wildcard', () async {
      final store = SuggestionMatchStore(seed: const {});
      await store.remember(
        sourceId: '',
        title: 'Anything',
        entryKey: 'k1',
      );
      await store.remember(
        sourceId: 's1',
        title: '   ',
        entryKey: 'k1',
      );
      await store.remember(
        sourceId: 's1',
        title: 'Anything',
        entryKey: '',
      );
      expect(store.entries, isEmpty);
    });
  });

  group('Bidirectional single-title alias fallback', () {
    testWidgets(
      'resolves Romaji-only suggestion on English-only source and English-only suggestion on Romaji-only source even when AniList metadata is off',
      (tester) async {
        SuggestionMatchStore.instanceForTesting =
            SuggestionMatchStore(seed: const {});
        final metaService = MangaMetadataService(
          resolveRemote: (query) async {
            if (query == 'Sousou no Frieren' ||
                query == "Frieren: Beyond Journey's End") {
              return const [
                UnifiedMangaMetadata(
                  id: 118586,
                  coverUrl: '',
                  titleEnglish: "Frieren: Beyond Journey's End",
                  titleRomaji: 'Sousou no Frieren',
                  titleUserPreferred: 'Sousou no Frieren',
                ),
              ];
            }
            return const [];
          },
        );
        await metaService.setUseAniListMetadata(false);
        MangaMetadataService.instanceForTesting = metaService;
        addTearDown(MangaMetadataService.resetInstanceForTesting);

        // 1. Romaji-only suggestion -> source only returns results for English.
        final englishOnlySource = _QueryMatchSource(
          byQuery: const {
            "Frieren: Beyond Journey's End": [
              SourceEntry(
                sourceId: 'sample_ext',
                key: 'frieren-en',
                title: "Frieren: Beyond Journey's End",
                coverUrl: '',
              ),
            ],
          },
        );
        await pumpDetail(
          tester,
          source: englishOnlySource,
          args: const DetailArgs(
            manga: Manga(
              id: 0,
              title: 'Sousou no Frieren',
              coverUrl: '',
            ),
            preferredSourceId: 'sample_ext',
          ),
        );
        expect(find.textContaining('Ch. 1'), findsOneWidget);
        expect(englishOnlySource.chaptersCalls, 1);

        // 2. English-only suggestion -> source only returns results for Romaji.
        final romajiOnlySource = _QueryMatchSource(
          byQuery: const {
            'Sousou no Frieren': [
              SourceEntry(
                sourceId: 'sample_ext',
                key: 'frieren-ro',
                title: 'Sousou no Frieren',
                coverUrl: '',
              ),
            ],
          },
        );
        await pumpDetail(
          tester,
          source: romajiOnlySource,
          args: const DetailArgs(
            manga: Manga(
              id: 0,
              title: "Frieren: Beyond Journey's End",
              coverUrl: '',
            ),
            preferredSourceId: 'sample_ext',
          ),
        );
        expect(find.textContaining('Ch. 1'), findsOneWidget);
        expect(romajiOnlySource.chaptersCalls, 1);
      },
    );
  });
}

class _QueryMatchSource extends _StubSource {
  _QueryMatchSource({required this.byQuery});

  final Map<String, List<SourceEntry>> byQuery;

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    searchCalls++;
    queries.add(q);
    return byQuery[q] ?? const [];
  }
}
