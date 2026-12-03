import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeCaseSensitiveSource extends ChapterSource {
  FakeCaseSensitiveSource(this.id);

  @override
  final String id;
  final List<String> queriedTerms = [];

  @override
  String get name => id;
  @override
  String get keyPrefix => id.substring(0, 2);
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async {
    queriedTerms.add(query);
    if (query == 'Black Clover') {
      return SourceFeedPage(
        entries: [
          SourceEntry(
              sourceId: id, key: 'bc', title: 'Black Clover', coverUrl: ''),
        ],
        hasMore: false,
      );
    }
    return const SourceFeedPage.empty();
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];
  @override
  Future<List<String>> pages(Chapter c) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry e) async => e;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('merge dedupes by normalized title across sources', () {
    final merged = mergeSourceEntries([
      const SourceEntry(
          sourceId: 'source_a', key: 'a', title: 'One Piece!', coverUrl: ''),
      const SourceEntry(
          sourceId: 'source_b', key: 'b', title: 'one  piece', coverUrl: ''),
      const SourceEntry(
          sourceId: 'source_b', key: 'c', title: 'Berserk', coverUrl: ''),
    ]);
    expect(merged.length, 2);
    expect(merged.first.title, 'One Piece!');
    expect(merged.any((e) => e.title == 'Berserk'), isTrue);
  });

  test('merge is stable when a source returns nothing', () {
    final merged = mergeSourceEntries(const [
      SourceEntry(
          sourceId: 'source_a', key: 'a', title: 'Frieren', coverUrl: ''),
    ]);
    expect(merged.length, 1);
  });

  test('no filters + no query stays a no-op', () async {
    final src = FakeCaseSensitiveSource('source_a');
    final catalog = CatalogProvider(chapterSources: [src]);

    final page = await catalog.searchPage('');
    expect(page.entries, isEmpty);
    expect(src.queriedTerms, isEmpty);
  });

  test('searchPage retries with Title Case if initial lowercase query yields no hits',
      () async {
    final source = FakeCaseSensitiveSource('source_a');
    final catalog = CatalogProvider(chapterSources: [source]);
    final page = await catalog.searchPage('black clover');
    expect(page.entries, isNotEmpty);
    expect(source.queriedTerms, contains('Black Clover'));
  });
}
