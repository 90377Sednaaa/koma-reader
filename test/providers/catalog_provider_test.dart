import 'dart:convert';

import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/catalog_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CatalogProvider integration', () {
    test('defaults to LocalSource with no bundled remote scrapers', () {
      final catalog = CatalogProvider();
      expect(catalog.sources.length, 1);

      final local = catalog.sourceFor(LocalSource.sourceId);
      expect(local, isNotNull);
      expect(local, isA<LocalSource>());
      expect(local!.keyPrefix, 'local:');
      expect(
        catalog.preferenceGenres,
        containsAll(['Action', 'Fantasy', 'Romance', 'Sci-Fi', 'Slice of Life']),
      );
    });

    test('loadHome pages feeds when Manga Preferences filter results below threshold', () async {
      final fakeSource = _PagingTestChapterSource();
      final prefs = MangaPreferencesStore();
      await prefs.setTypeHidden('manhwa', hidden: true);

      final catalog = CatalogProvider(
        chapterSources: [fakeSource],
        mangaPreferences: prefs,
      );

      await catalog.loadHome(bookmarks: const []);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(catalog.homeNewReleases.length, greaterThanOrEqualTo(16));
      expect(catalog.homeNewReleases.first.key, 'k1');
      expect(catalog.homeRecommended.isNotEmpty, isTrue);
    });

    test('searchPage sweeps all 32 entries on a page without truncating at 24', () async {
      final prefs = MangaPreferencesStore();
      await prefs.load();
      await prefs.setTypeHidden('manhwa', hidden: true);

      var queriedCount = 0;
      final api = AniListApiClient(
        minInterval: Duration.zero,
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final vars = body['variables'] as Map<String, dynamic>;
          queriedCount += vars.length;
          return http.Response(
            jsonEncode({
              'data': {
                for (final key in vars.keys) key: {'media': []},
              }
            }),
            200,
          );
        }),
      );
      final metaService = MangaMetadataService(apiClient: api);
      MangaMetadataService.instanceForTesting = metaService;
      addTearDown(MangaMetadataService.resetInstanceForTesting);

      final entries = [
        for (var i = 1; i <= 32; i++)
          SourceEntry(
            sourceId: 'mihon_1',
            key: '/s/$i',
            title: 'Untagged Title $i',
            coverUrl: '',
          ),
      ];
      final source = _CaptureParamsSource('mihon_1', entries: entries);
      final provider = CatalogProvider(
        chapterSources: [source],
        mangaPreferences: prefs,
      );

      await provider.searchPage('Title', page: 1);
      await pumpEventQueue();
      expect(queriedCount, 32);
    });

    test('CatalogProvider reactively prunes untagged community entries when MangaMetadataService resolves their format', () async {
      final prefs = MangaPreferencesStore();
      await prefs.load();
      await prefs.setTypeHidden('manhwa', hidden: true);

      final metaService = MangaMetadataService(
        resolveRemote: (q) async => const [
          UnifiedMangaMetadata(
            id: 101,
            titleEnglish: 'Solo Leveling',
            coverUrl: '',
            format: 'Manhwa',
          ),
        ],
        resolveRemoteById: (_) async => null,
      );
      MangaMetadataService.instanceForTesting = metaService;
      addTearDown(MangaMetadataService.resetInstanceForTesting);

      final communitySource = _CaptureParamsSource(
        'mihon_1',
        entries: const [
          SourceEntry(
            sourceId: 'mihon_1',
            key: '/s/solo',
            title: 'Solo Leveling',
            coverUrl: '',
          ),
          SourceEntry(
            sourceId: 'mihon_1',
            key: '/s/op',
            title: 'One Piece',
            coverUrl: '',
            format: 'manga',
          ),
        ],
      );

      final provider = CatalogProvider(
        chapterSources: [communitySource],
        mangaPreferences: prefs,
      );
      await provider.setPrimarySource('mihon_1');
      await provider.loadHome();

      // Initially painted fast before AniList resolves
      expect(provider.homeTrending.map((e) => e.title), contains('Solo Leveling'));

      await metaService.resolveMetadata(
        const SourceEntry(
          sourceId: 'mihon_1',
          key: '/s/solo',
          title: 'Solo Leveling',
          coverUrl: '',
        ),
      );

      // CatalogProvider reactively prunes Solo Leveling from homeTrending!
      expect(provider.homeTrending.map((e) => e.title), ['One Piece']);
    });
  });
}

class _CaptureParamsSource extends ChapterSource {
  _CaptureParamsSource(this.id, {this.entries = const []});

  @override
  final String id;
  final List<SourceEntry> entries;
  Map<String, dynamic> lastSearchParams = const {};

  @override
  String get name => id;
  @override
  String get keyPrefix => id;
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      SourceFeedPage(entries: page == 1 ? entries : const [], hasMore: false);

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    int page = 1,
    Map<String, dynamic> extraParams = const {},
  }) async {
    lastSearchParams = extraParams;
    return SourceFeedPage(entries: entries, hasMore: false);
  }

  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async => entries;
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

class _PagingTestChapterSource extends ChapterSource {
  @override
  String get id => 'test_source';
  @override
  String get name => 'Test Source';
  @override
  String get keyPrefix => 'ts';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const ['Action', 'Manhwa'];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    if (page == 1) {
      return SourceFeedPage(
        entries: [
          SourceEntry(sourceId: id, key: 'k1', title: 'Manga 1', coverUrl: '', format: 'manga'),
          for (var i = 2; i <= 10; i++)
            SourceEntry(sourceId: id, key: 'k$i', title: 'Manhwa $i', coverUrl: '', format: 'manhwa'),
        ],
        hasMore: true,
      );
    }
    if (page == 2) {
      return SourceFeedPage(
        entries: [
          for (var i = 11; i <= 25; i++)
            SourceEntry(sourceId: id, key: 'k$i', title: 'Manga $i', coverUrl: '', format: 'manga'),
        ],
        hasMore: false,
      );
    }
    return const SourceFeedPage.empty();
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

