import 'dart:async';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A source whose response is released manually, so two overlapping
/// searches can be completed in a controlled (reverse) order.
class _GatedSource extends ChapterSource {
  _GatedSource(this.gates);

  final Map<String, Completer<SourceFeedPage>> gates;

  @override
  String get id => 'source_beta';
  @override
  String get name => 'SourceBeta';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) =>
      (gates[query] ??= Completer<SourceFeedPage>()).future;

  @override
  Future<List<SourceEntry>> search(String q,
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
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];
  @override
  Future<List<String>> pages(Chapter c) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry e) async => e;
}

SourceFeedPage _page(String title) => SourceFeedPage(
      entries: [
        SourceEntry(sourceId: 'source_beta', key: title, title: title, coverUrl: ''),
      ],
      hasMore: false,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a slower older unified search cannot overwrite a newer result',
      () async {
    // Pre-create the gates: unifiedSearch awaits preference loading before
    // it reaches the source, so the map would otherwise still be empty.
    final gates = <String, Completer<SourceFeedPage>>{
      'old query': Completer<SourceFeedPage>(),
      'new query': Completer<SourceFeedPage>(),
    };
    final provider = CatalogProvider(chapterSources: [_GatedSource(gates)]);
    await provider.loadPrimarySource();

    final slow = provider.unifiedSearch('old query');
    final fast = provider.unifiedSearch('new query');

    gates['new query']!.complete(_page('Fresh'));
    await fast;
    expect(provider.unifiedResults.single.title, 'Fresh');
    expect(provider.unifiedSearching, isFalse);

    // The first search finishes last. It must be discarded entirely,
    // including its `finally` which used to clear the spinner mid-flight.
    gates['old query']!.complete(_page('Stale'));
    await slow;

    expect(provider.unifiedResults.single.title, 'Fresh');
    expect(provider.unifiedSearching, isFalse);
  });

  test('clearing the query invalidates an in-flight search', () async {
    final gates = <String, Completer<SourceFeedPage>>{
      'typed': Completer<SourceFeedPage>(),
    };
    final provider = CatalogProvider(chapterSources: [_GatedSource(gates)]);
    await provider.loadPrimarySource();

    final inFlight = provider.unifiedSearch('typed');
    await provider.unifiedSearch('');

    gates['typed']!.complete(_page('Too late'));
    await inFlight;

    expect(provider.unifiedResults, isEmpty);
    expect(provider.unifiedSearching, isFalse);
  });
}
