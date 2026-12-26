import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/unified_feed_controller.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/feed_config_store.dart';
import 'package:koma/services/koma_feed_snapshot_store.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/saved_search_store.dart';

class _PaginatedSource extends ChapterSource {
  _PaginatedSource(this.pagesByNumber);

  final Map<int, List<SourceEntry>> pagesByNumber;
  final List<int> requestedPages = [];

  @override
  String get id => 'paginated_ext';
  @override
  String get name => 'Paginated Source';
  @override
  String get keyPrefix => 'pe';

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    requestedPages.add(page);
    return SourceFeedPage(
      entries: pagesByNumber[page] ?? const [],
      hasMore: pagesByNumber.containsKey(page + 1),
    );
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

SourceEntry _entry(String key, {required String format, List<String> genres = const []}) =>
    SourceEntry(
      sourceId: 'paginated_ext',
      key: key,
      title: 'Title $key',
      coverUrl: '',
      format: format,
      genres: genres,
    );

void main() {
  test('UnifiedFeedController paginates up to 4 pages when Comic Preferences filter a rail', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = MangaPreferencesStore();
    await prefs.load();
    await prefs.setTypeHidden('manhwa', hidden: true);
    await prefs.setTypeHidden('manhua', hidden: true);
    await prefs.setGenreHidden("Boys' Love", hidden: true);

    // Page 1..4 each have 4 matching manga + 6 filtered manhwa/Yaoi entries.
    final pages = <int, List<SourceEntry>>{
      for (var p = 1; p <= 4; p++)
        p: [
          for (var i = 0; i < 4; i++) _entry('m-$p-$i', format: 'manga'),
          for (var i = 0; i < 4; i++) _entry('w-$p-$i', format: 'manhwa'),
          _entry('bl-$p-0', format: 'manga', genres: const ['Yaoi']),
          _entry('bl-$p-1', format: 'manga', genres: const ['BL']),
        ],
    };

    final source = _PaginatedSource(pages);
    final catalog = CatalogProvider(
      chapterSources: [source],
      mangaPreferences: prefs,
    );
    addTearDown(catalog.dispose);

    final feedConfig = FeedConfigStore();
    await feedConfig.load();
    await feedConfig.add(
      const FeedEntryConfig(
        id: 'feed-1',
        sourceId: 'paginated_ext',
        kind: FeedKind.popular,
        label: 'Popular',
      ),
    );

    final controller = UnifiedFeedController(
      feedConfigStore: feedConfig,
      savedSearchStore: SavedSearchStore(),
      snapshotStore: KomaFeedSnapshotStore(),
      catalog: catalog,
    );
    addTearDown(controller.dispose);

    await controller.refresh([source], force: true);

    expect(source.requestedPages, [1, 2, 3, 4]);
    expect(controller.rails, hasLength(1));
    expect(controller.rails.first.entries, hasLength(16));
    expect(
      controller.rails.first.entries.every((e) => e.key.startsWith('m-')),
      isTrue,
    );
  });
}
