import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/models/chapter.dart';

class FakeSource extends ChapterSource {
  FakeSource(this.id);

  @override
  final String id;

  @override
  String get name => id;

  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Future<List<SourceEntry>> search(String query,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];
}

void main() {
  test('primary source is first in preference order', () async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider(chapterSources: [
      FakeSource('source_alpha'),
      FakeSource('source_beta'),
      FakeSource('source_gamma'),
    ]);
    await catalog.loadPrimarySource();

    expect(catalog.primarySourceId, 'source_alpha');
    expect(catalog.orderedSources.map((s) => s.id), [
      'source_alpha',
      'source_beta',
      'source_gamma',
    ]);

    await catalog.setPrimarySource('source_gamma');
    expect(catalog.primarySourceId, 'source_gamma');
    expect(catalog.orderedSources.first.id, 'source_gamma');
    expect(catalog.primarySource.id, 'source_gamma');
  });

  test('stored invalid source falls back to SourceAlpha', () async {
    SharedPreferences.setMockInitialValues({'primary_source_id': 'unknown'});
    final catalog = CatalogProvider(chapterSources: [
      FakeSource('source_alpha'),
      FakeSource('source_beta'),
    ]);
    await catalog.loadPrimarySource();
    expect(catalog.primarySourceId, 'source_alpha');
  });

  test('source selection survives a new provider instance', () async {
    SharedPreferences.setMockInitialValues({});
    final first = CatalogProvider(chapterSources: [
      FakeSource('source_alpha'),
      FakeSource('source_beta'),
    ]);
    await first.setPrimarySource('source_beta');

    final second = CatalogProvider(chapterSources: [
      FakeSource('source_alpha'),
      FakeSource('source_beta'),
    ]);
    await second.loadPrimarySource();
    expect(second.primarySourceId, 'source_beta');
  });
}
