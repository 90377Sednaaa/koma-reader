import 'package:flutter/material.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  final mappings = <String, TrackerMangaMapping>{};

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
      String uid, String trackerId) async {
    await Future<void>.delayed(Duration.zero);
    return [...mappings.values.where((m) => m.tracker == trackerId)];
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async {}
}

class _FakeSource extends ChapterSource {
  @override
  String get id => 'source_beta';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

/// Decorated Container box around [inner] - the pill's visual rect. [inner]
/// itself counts: the status pill's decorated Container carries the
/// `status-button` key directly.
Rect _pillRect(WidgetTester tester, Finder inner) {
  final start = inner.evaluate().first;
  Element? match;
  final self = start.widget;
  if (self is Container && self.decoration is BoxDecoration) {
    match = start;
  } else {
    start.visitAncestorElements((ancestor) {
      final w = ancestor.widget;
      if (w is Container && w.decoration is BoxDecoration) {
        match = ancestor;
        return false;
      }
      return true;
    });
  }
  final pill = match;
  expect(pill, isNotNull, reason: 'pill should be a decorated Container');
  return tester.getRect(find.byElementPredicate((e) => identical(e, pill)));
}

void main() {
  testWidgets('tracker + status pills align with the chapters card',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MemRepo()
      ..mappings['anilist:30013'] = TrackerMangaMapping(
          tracker: 'anilist',
          trackerMangaId: 30013,
          bookmarkKey: 'mdS1',
          sourceId: 'source_beta',
          sourceKey: 'S1',
          state: TrackerMappingState.ok);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 'S1',
        title: 'One Piece',
        coverUrl: '');
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    tracker.startListening();

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const entry = SourceEntry(
        sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [_FakeSource()])),
      ],
      child: MaterialApp(
        theme: AppTheme.pureDark,
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: const RouteSettings(arguments: entry),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ));
    // Bounded flush: looping loaders on the details card would spin
    // pumpAndSettle forever.
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    final trackerText = find.text('Tracker: AniList');
    expect(trackerText, findsOneWidget,
        reason: 'seeded mapping should render the tracker pill');
    final trackerPill = _pillRect(tester, trackerText);
    final statusPill = _pillRect(tester, find.byKey(const Key('status-button')));
    final chaptersCard = _pillRect(
        tester,
        // The header InkWell is a direct child of the chapters card, which
        // keeps the anchor unambiguous (the details card can also render a
        // 'Chapters' label when metadata exists).
        find.ancestor(
            of: find.text('Chapters'), matching: find.byType(InkWell)));

    // The pills share the chapters card's horizontal inset instead of
    // hugging the screen edge.
    expect(trackerPill.left, chaptersCard.left,
        reason: 'tracker pill must line up with the chapters card');
    expect(statusPill.left, greaterThanOrEqualTo(trackerPill.right),
        reason: 'status pill sits to the right of the tracker pill');

    // The two pills read as one row: equal heights, shared vertical center.
    expect(trackerPill.height, statusPill.height);
    expect(trackerPill.center.dy, statusPill.center.dy);

    // Rating pill aligns on the exact same row and height.
    final ratingPill =
        _pillRect(tester, find.byKey(const Key('rating-button')));
    expect(ratingPill.left, greaterThanOrEqualTo(statusPill.right));
    expect(ratingPill.height, statusPill.height);
    expect(ratingPill.center.dy, statusPill.center.dy);
    expect(find.text('Rate'), findsOneWidget);
  });

  testWidgets('tapping Rate opens 0.5-step rating sheet and saves score locally',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MemRepo();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      title: 'One Piece',
      coverUrl: '',
    );
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    tracker.startListening();

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const entry = SourceEntry(
        sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [_FakeSource()])),
      ],
      child: MaterialApp(
        theme: AppTheme.pureDark,
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: const RouteSettings(arguments: entry),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ));
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.tap(find.byKey(const Key('rating-button')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.text('Rate manga'), findsOneWidget);
    // Tap quick-pick "8" then "+0.5" -> "8.5 / 10"
    await tester.tap(find.byKey(const Key('rating-quick-8')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('rating-increment')));
    await tester.pump();
    expect(find.text('8.5 / 10'), findsOneWidget);

    await tester.tap(find.byKey(const Key('rating-save-button')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(bookmarks.progressFor('mdS1')?.score100, 85);
    expect(find.text('8.5 / 10'), findsOneWidget);
  });
}
