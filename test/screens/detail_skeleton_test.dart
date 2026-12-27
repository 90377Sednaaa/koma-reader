import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
}

class _FakeLocalProgressStore implements LocalProgressStore {
  @override Future<void> load() async {}
  @override Bookmark? get(String key) => null;
  @override List<Bookmark> entries() => const [];
  @override Future<void> upsert(Bookmark bookmark) async {}
  @override Future<void> remove(String key) async {}
  @override Future<void> clear() async {}
}

class _MemRepo implements TrackerRepository {
  @override Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override Stream<TrackerAccount?> watchAccount(String uid, String trackerId) => const Stream.empty();
  @override Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override Future<void> deleteAccount(String uid, String trackerId) async {}
  @override Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) => const Stream.empty();
  @override Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async => const [];
  @override Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override Future<void> deleteMapping(String uid, String trackerId, int trackerMangaId) async {}
}

class _DelayedSource extends ChapterSource {
  _DelayedSource({
    required this.id,
    required this.name,
    required this.completer,
  });

  @override final String id;
  @override final String name;
  @override String get keyPrefix => 'dl';
  @override String? seriesUrl(SourceEntry entry) => 'https://example.com/series';

  final Completer<SourceEntry> completer;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    return [
      Chapter(id: 'c1', title: 'Chapter 1', number: 1.0),
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    return completer.future;
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
  @override Future<List<String>> pages(Chapter chapter) async => const [];
  @override Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async => const [];
}

void main() {
  testWidgets('Renders tags, 2-row details, and synopsis skeletons while loading details', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final completer = Completer<SourceEntry>();
    final stub = _DelayedSource(id: 'delayed', name: 'Delayed', completer: completer);
    final catalog = CatalogProvider(chapterSources: [stub]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: _FakeLocalProgressStore(),
    );
    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    const initialEntry = SourceEntry(
      sourceId: 'delayed',
      key: 'k1',
      title: 'Delayed Title',
      coverUrl: '',
      // genres and description initially empty, simulating initial entry
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.of(ctx).pushNamed('/detail', arguments: initialEntry),
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // While details are pending:
    // 1. Tag/genre chips skeleton should be visible
    expect(find.byKey(const Key('meta_chips_skeleton')), findsOneWidget);

    // 2. Details card skeleton (2 rows) should be visible
    expect(find.byKey(const Key('details_card_skeleton')), findsOneWidget);

    // 3. Synopsis skeleton should be visible
    expect(find.byKey(const Key('synopsis_skeleton')), findsOneWidget);

    // Now complete the details request with real tags and synopsis
    completer.complete(const SourceEntry(
      sourceId: 'delayed',
      key: 'k1',
      title: 'Delayed Title',
      coverUrl: '',
      genres: ['Action', 'Adventure'],
      description: 'This is the loaded synopsis description.',
      authors: ['Famous Author'],
    ));

    // Pump to process async details response
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Skeletons should now be replaced by real content
    expect(find.byKey(const Key('meta_chips_skeleton')), findsNothing);
    expect(find.byKey(const Key('details_card_skeleton')), findsNothing);
    expect(find.byKey(const Key('synopsis_skeleton')), findsNothing);

    // Real content should be visible
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('Adventure'), findsOneWidget);
    expect(find.text('Famous Author'), findsOneWidget);
    expect(find.text('This is the loaded synopsis description.'), findsOneWidget);
  });

  testWidgets('Genre chips wrap to the next line when they overflow',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final completer = Completer<SourceEntry>();
    final stub = _DelayedSource(id: 'delayed', name: 'Delayed', completer: completer);
    final catalog = CatalogProvider(chapterSources: [stub]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: _FakeLocalProgressStore(),
    );
    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    const initialEntry = SourceEntry(
      sourceId: 'delayed',
      key: 'k1',
      title: 'Delayed Title',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.of(ctx).pushNamed('/detail', arguments: initialEntry),
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    const genres = [
      'Action',
      'Adventure',
      'Comedy',
      'Drama',
      'Fantasy',
      'Horror',
      'Romance',
      'Sci-Fi',
      'Slice of Life',
      'Supernatural',
    ];
    completer.complete(const SourceEntry(
      sourceId: 'delayed',
      key: 'k1',
      title: 'Delayed Title',
      coverUrl: '',
      genres: genres,
    ));
    await tester.pump();
    await tester.pumpAndSettle();

    final chips = find.byKey(const Key('detail_genre_chips'));
    expect(chips, findsOneWidget);
    expect(tester.widget(chips), isA<Wrap>());
    expect(find.byKey(const Key('detail_genre_chips_scroll')), findsNothing,
        reason: 'chips must wrap, not hide overflow behind a sideways scroll');

    // Collapsed to 2 rows with a More chip when genres spill onto a 3rd row.
    final moreChip = find.byKey(const Key('detail_genre_more_chip'));
    expect(moreChip, findsOneWidget);
    expect(find.text('Supernatural'), findsNothing);

    // Expanding via the More chip reveals every genre chip cleanly.
    await tester.ensureVisible(moreChip);
    await tester.tap(moreChip);
    await tester.pumpAndSettle();

    for (final genre in genres) {
      expect(find.text(genre), findsOneWidget, reason: '$genre stays visible');
    }

    // At 320dp wide the long genre list cannot fit on one line: the last
    // chip must sit on a lower row than the first.
    final firstTop = tester.getTopLeft(find.text('Action')).dy;
    final lastTop = tester.getTopLeft(find.text('Supernatural')).dy;
    expect(lastTop, greaterThan(firstTop),
        reason: 'overflowing chips move to the next line');

    // Also verifies missing authors fall back to Unknown once details finish.
    expect(find.text('Author'), findsOneWidget);
    expect(find.text('Unknown'), findsOneWidget);

    // Mid-collapse animates the genre chips height smoothly instead of snapping
    // extra chips out into empty air.
    final lessChip = find.byKey(const Key('detail_genre_less_chip'));
    expect(lessChip, findsOneWidget);
    final expandedHeight = tester.getSize(chips).height;

    await tester.tap(lessChip);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    // Container is mid-flight and Supernatural is still mounted while fading out.
    final wrapParentBox = find.ancestor(
      of: chips,
      matching: find.byType(ClipRect),
    );
    expect(wrapParentBox, findsWidgets);
    final midHeight = tester.getSize(wrapParentBox.first).height;
    expect(midHeight, lessThan(expandedHeight));
    expect(find.text('Supernatural'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byKey(const Key('detail_genre_more_chip')), findsOneWidget);
    expect(find.text('Supernatural'), findsNothing);
    expect(tester.getSize(chips).height, lessThan(expandedHeight));
  });
}
