import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceEntry _entry(String title) =>
    SourceEntry(sourceId: 'good', key: title, title: title, coverUrl: '');

abstract class _BaseSource extends ChapterSource {
  _BaseSource(this.id);

  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];
  @override
  Future<List<String>> pages(Chapter c) async => const [];
}

class _ThrowingSource extends _BaseSource {
  _ThrowingSource(super.id);

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async {
    throw Exception('SocketException: Failed host lookup');
  }
}

class _QuietFailureSource extends _BaseSource {
  _QuietFailureSource(super.id);

  @override
  String? get lastError => "Couldn't reach example.com: the request timed out.";

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async =>
      const SourceFeedPage.empty();
}

class _GoodSource extends _BaseSource {
  _GoodSource() : super('good');

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async =>
      SourceFeedPage(entries: [_entry('Berserk')], hasMore: false);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('SourceFeedPage.failed is distinguishable from a real empty page', () {
    const failed = SourceFeedPage.failed('network down');
    expect(failed.hasError, isTrue);
    expect(failed.entries, isEmpty);
    expect(failed.hasMore, isFalse);
    expect(const SourceFeedPage.empty().hasError, isFalse);
  });

  test('a thrown source error becomes a failed page with readable copy',
      () async {
    final provider = CatalogProvider(chapterSources: [_ThrowingSource('wc')]);
    await provider.loadPrimarySource();

    final page = await provider.searchPage('berserk');

    expect(page.hasError, isTrue);
    expect(page.error, contains('connection'));
    expect(page.error, isNot(contains('SocketException')));
  });

  test('a swallowed scraper error is surfaced instead of "no results"',
      () async {
    final provider = CatalogProvider(chapterSources: [_QuietFailureSource('wc')]);
    await provider.loadPrimarySource();

    final page = await provider.searchPage('berserk');

    expect(page.hasError, isTrue);
    expect(page.error, contains('timed out'));
  });

  test('one dead source never blanks the good result from another', () async {
    final provider = CatalogProvider(
      chapterSources: [_QuietFailureSource('wc'), _GoodSource()],
    );
    await provider.loadPrimarySource();

    final page = await provider.searchPage('berserk');

    expect(page.error, isNull);
    expect(page.entries.single.title, 'Berserk');
  });
}
