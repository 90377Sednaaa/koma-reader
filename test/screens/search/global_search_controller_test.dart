import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/search/global_search_controller.dart';
import 'package:koma/screens/search/global_source_rail.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ControlledMockSource extends ChapterSource {
  _ControlledMockSource({
    required this.id,
    required this.name,
    this.onSearch,
  });

  @override
  final String id;
  @override
  final String name;
  final Future<SourceFeedPage> Function(String query)? onSearch;
  int callCount = 0;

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
    callCount++;
    if (onSearch != null) return onSearch!(query);
    return const SourceFeedPage.empty();
  }

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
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
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('concurrency never exceeds 5 simultaneous searches across 15 sources',
      () async {
    var active = 0;
    var peak = 0;

    final sources = List.generate(15, (i) {
      return _ControlledMockSource(
        id: 'src_$i',
        name: 'Source ${i.toString().padLeft(2, '0')}',
        onSearch: (q) async {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 15));
          active--;
          return SourceFeedPage(
            entries: [
              SourceEntry(
                sourceId: 'src_$i',
                key: 'k_$i',
                title: 'Match $i',
                coverUrl: '',
              ),
            ],
            hasMore: false,
          );
        },
      );
    });

    final controller = GlobalSearchController();
    addTearDown(controller.dispose);

    await controller.search('Naruto', sources);

    expect(peak, lessThanOrEqualTo(GlobalSearchController.defaultMaxConcurrency));
    expect(peak, GlobalSearchController.defaultMaxConcurrency);
    for (final s in sources) {
      expect(controller.resultFor(s.id).status, GlobalRailStatus.success);
    }
  });

  test('starting a new query ignores late completions from previous query',
      () async {
    final firstCompleter = Completer<SourceFeedPage>();
    final source = _ControlledMockSource(
      id: 'slow',
      name: 'Slow Source',
      onSearch: (q) {
        if (q == 'Old') return firstCompleter.future;
        return Future.value(
          const SourceFeedPage(
            entries: [
              SourceEntry(
                sourceId: 'slow',
                key: 'new_1',
                title: 'New Result',
                coverUrl: '',
              ),
            ],
            hasMore: false,
          ),
        );
      },
    );

    final controller = GlobalSearchController();
    addTearDown(controller.dispose);

    final firstRun = controller.search('Old', [source]);
    // Immediately start a newer query before the first resolves.
    await controller.search('New', [source]);

    expect(controller.resultFor('slow').entries.single.title, 'New Result');

    // Resolve the stale query late — it must not overwrite the newer result.
    firstCompleter.complete(
      const SourceFeedPage(
        entries: [
          SourceEntry(
            sourceId: 'slow',
            key: 'old_1',
            title: 'Stale Result',
            coverUrl: '',
          ),
        ],
        hasMore: false,
      ),
    );
    await firstRun;

    expect(controller.resultFor('slow').entries.single.title, 'New Result');
  });

  test(
      'non-empty sources float above loading and empty; hideEmpty and pinnedOnly reuse cached results',
      () async {
    final loadingCompleter = Completer<SourceFeedPage>();

    final emptySrc = _ControlledMockSource(
      id: 'alpha',
      name: 'Alpha Empty',
      onSearch: (_) async => const SourceFeedPage.empty(),
    );
    final loadingSrc = _ControlledMockSource(
      id: 'beta',
      name: 'Beta Loading',
      onSearch: (_) => loadingCompleter.future,
    );
    final hitUnpinned = _ControlledMockSource(
      id: 'gamma',
      name: 'Gamma Hit',
      onSearch: (_) async => const SourceFeedPage(
        entries: [
          SourceEntry(
              sourceId: 'gamma', key: 'g1', title: 'Hit G', coverUrl: ''),
        ],
        hasMore: false,
      ),
    );
    final hitPinned = _ControlledMockSource(
      id: 'zeta',
      name: 'Zeta Pinned Hit',
      onSearch: (_) async => const SourceFeedPage(
        entries: [
          SourceEntry(
              sourceId: 'zeta', key: 'z1', title: 'Hit Z', coverUrl: ''),
        ],
        hasMore: false,
      ),
    );

    final controller = GlobalSearchController();
    addTearDown(controller.dispose);
    await controller.togglePinSource('zeta');

    final searchFuture = controller.search(
      'One Piece',
      [emptySrc, loadingSrc, hitUnpinned, hitPinned],
    );

    // Let fast mocks settle while beta stays loading.
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Order: pinned success -> unpinned success -> loading -> empty
    expect(
      controller.orderedSources.map((s) => s.id).toList(),
      ['zeta', 'gamma', 'beta', 'alpha'],
    );

    final callsBeforeToggles =
        emptySrc.callCount + hitUnpinned.callCount + hitPinned.callCount;

    // Hide empty removes alpha without re-fetching.
    await controller.setHideEmpty(true);
    expect(
      controller.orderedSources.map((s) => s.id).toList(),
      ['zeta', 'gamma', 'beta'],
    );
    expect(controller.hiddenEmptyCount, 1);

    // Pinned only filters to zeta without re-fetching.
    await controller.setPinnedOnly(true);
    expect(controller.orderedSources.map((s) => s.id).toList(), ['zeta']);

    expect(
      emptySrc.callCount + hitUnpinned.callCount + hitPinned.callCount,
      callsBeforeToggles,
    );

    // Preferences persisted to SharedPreferences.
    final reloaded = GlobalSearchController();
    addTearDown(reloaded.dispose);
    await reloaded.loadPreferences();
    expect(reloaded.hideEmpty, isTrue);
    expect(reloaded.pinnedOnly, isTrue);
    expect(reloaded.isPinned('zeta'), isTrue);

    loadingCompleter.complete(const SourceFeedPage.empty());
    await searchFuture;
  });

  testWidgets('SearchScreen Hide empty toggle hides empty rails without re-querying',
      (tester) async {
    final hitSource = _ControlledMockSource(
      id: 'hit',
      name: 'Hit Source',
      onSearch: (_) async => const SourceFeedPage(
        entries: [
          SourceEntry(
            sourceId: 'hit',
            key: 'h1',
            title: 'Found Title',
            coverUrl: '',
          ),
        ],
        hasMore: false,
      ),
    );
    final emptySource = _ControlledMockSource(
      id: 'empty',
      name: 'Empty Source',
      onSearch: (_) async => const SourceFeedPage.empty(),
    );

    final catalog = CatalogProvider(chapterSources: [emptySource, hitSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: SearchScreen(initialQuery: 'Found'),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Both rails rendered, with Hit Source sorted first.
    expect(find.byType(GlobalSourceRail), findsNWidgets(2));
    final firstRail =
        tester.widget<GlobalSourceRail>(find.byType(GlobalSourceRail).first);
    expect(firstRail.source.id, 'hit');

    final callsBefore = hitSource.callCount + emptySource.callCount;

    // Hide empty chip is moved to Settings, not shown inline on SearchScreen.
    expect(find.byKey(const ValueKey('search_hide_empty_toggle')), findsNothing);

    // Toggling Hide empty via Settings preference immediately hides empty rails
    // without re-querying any sources.
    await GlobalSearchController.setHideEmptyGlobal(true);
    await tester.pump();

    expect(find.byType(GlobalSourceRail), findsOneWidget);
    expect(find.text('Found Title'), findsOneWidget);
    expect(hitSource.callCount + emptySource.callCount, callsBefore);

    await GlobalSearchController.setHideEmptyGlobal(false);
    await tester.pump();
  });
}
