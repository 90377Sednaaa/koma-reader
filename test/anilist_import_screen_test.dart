import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/integrations/anilist_import_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Clock {
  DateTime now = DateTime(2026, 8, 24);
}

/// In-memory TrackerRepository - plumbing shared with the provider suites;
/// [account] is a plain field so tests can stage a connected tracker
/// before the first paint.
class _MemRepo implements TrackerRepository {
  TrackerAccount? account;
  final mappings = <String, TrackerMangaMapping>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      account;

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount value) async =>
      account = value;

  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      account = null;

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
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

/// Source whose search always returns [results]; chapter lists stay empty
/// so position resolution after an import is a harmless no-op.
class _MatchableSource extends ChapterSource {
  _MatchableSource(this.id, this.results);

  @override
  final String id;
  final List<SourceEntry> results;

  @override
  String get name => switch (id) {
        'source_alpha' => 'SourceAlpha',
        'source_gamma' => 'SourceGamma',
        _ => id,
      };
  @override
  String get keyPrefix => switch (id) {
        'source_alpha' => 'wc',
        'source_gamma' => 'mk',
        _ => id.substring(0, 2),
      };
  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      results;

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

MockClient libraryMock() => MockClient((r) async {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if ((body['query'] as String).contains('Viewer')) {
        return http.Response(
            File('test/fixtures/anilist/viewer.json').readAsStringSync(), 200);
      }
      return http.Response(
          File('test/fixtures/anilist/library.json').readAsStringSync(), 200);
    });

const wcOnePieceEntry = SourceEntry(
    sourceId: 'source_alpha', key: 'one-piece', title: 'One Piece',
    coverUrl: '');

void main() {
  late _MemRepo repo;
  late Map<String, String> tokens;
  late BookmarkProvider bookmarks;
  late CatalogProvider catalog;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    repo.account = const TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: '',
        connectionState: TrackerConnectionState.connected);
    tokens = {'tracker_token_anilist': 'tok'};
    bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress:
        LocalProgressStore());
    // One source that carries One Piece and one that does not, so the
    // availability row exercises both dot states.
    catalog = CatalogProvider(chapterSources: [
      _MatchableSource('source_alpha', [wcOnePieceEntry]),
      _MatchableSource('source_gamma', const []),
    ]);
  });

  // The clock seam mirrors the sync-engine suites: AniListApiClient spaces
  // requests >=2100 ms apart, which must not be REAL wall-clock waits here.
  Future<TrackerProvider> pumpScreen(WidgetTester tester) async {
    // Hydrate the local tier HERE, inside the widget-test zone: setUp runs
    // outside FakeAsync, and a future created there never resumes its
    // awaiters once testWidgets starts (Dart 3.13 zone semantics), which
    // used to stall every toggleEntry during import.
    await bookmarks.ensureLocalProgressLoaded();
    final store = TrackerSettingsStore();
    await store.load();
    final clock = _Clock();
    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      catalog: catalog,
      api: AniListApiClient(
        client: libraryMock(),
        now: () => clock.now,
        sleep: (d) async => clock.now = clock.now.add(d),
      ),
      repository: repo,
      tokenStore: _tokensWith(tokens),
      settings: store,
    );
    // Hydrate before the first paint so fetchLibraryEntries sees the
    // staged account + token instead of degrading to an empty library.
    // FakeAsync note: raw `Future.delayed` NEVER completes inside a
    // testWidgets zone (timers need pumped fake time), so the six
    // event-loop turns go through tester.pump instead.
    provider.startListening();
    for (var i = 0; i < 6; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: provider),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(home: AniListImportScreen()),
      ),
    );
    await settleFrames(tester);
    return provider;
  }

  testWidgets('lists every AniList entry with filter chips', (tester) async {
    await pumpScreen(tester);

    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Berserk of Gluttony'), findsOneWidget);
    expect(find.text('Hikikomari Kyoukai no Mononoke-hime'), findsOneWidget);

    await tester.tap(find.text('Reading'));
    await settleFrames(tester);
    expect(find.text('Berserk of Gluttony'), findsNothing); // REPEATING raw
    expect(find.text('One Piece'), findsOneWidget); // CURRENT stays
  });

  testWidgets('expanding discovers sources and importing maps the title',
      (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byType(ExpansionTile).first);
    await settleFrames(tester);

    // One found dot (SourceAlpha carries One Piece), one not-found dot.
    final wcDot = tester.widget<Icon>(
        find.byKey(const Key('src-dot-source_alpha')));
    expect(wcDot.icon, Icons.check_circle);
    final mkDot = tester.widget<Icon>(
        find.byKey(const Key('src-dot-source_gamma')));
    expect(mkDot.icon, Icons.cancel);

    // Dropdown seeds from the catalog primary source (settings empty).
    expect(find.text('SourceAlpha'), findsOneWidget);

    // Bulk import action is available without requiring manual expansion.
    expect(find.text('Bulk import'), findsOneWidget);

    await tester.tap(find.text('Import from SourceAlpha'));
    await settleFrames(tester);

    expect(repo.mappings.containsKey('anilist:30013'), isTrue);
    expect(bookmarks.isBookmarkedKey(
        Bookmark.keyFor(prefix: 'wc', key: wcOnePieceEntry.key)), isTrue);
    expect(find.text('Imported'), findsOneWidget);
    expect(tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Imported')).onPressed, isNull);
  });

  testWidgets('expanding title with no matches displays centered empty state',
      (tester) async {
    await pumpScreen(tester);

    // Expand Berserk of Gluttony (which has no matches on any source)
    await tester.tap(find.widgetWithText(ExpansionTile, 'Berserk of Gluttony'));
    await settleFrames(tester);

    final notFoundTextFinder = find.text('Not found on any source yet.');
    expect(notFoundTextFinder, findsOneWidget);
    final textWidget = tester.widget<Text>(notFoundTextFinder);
    expect(textWidget.textAlign, TextAlign.center);

    // Centered "Search manually" button is visible
    final searchButtonFinder = find.widgetWithText(InkWell, 'Search manually');
    expect(searchButtonFinder, findsOneWidget);
  });

  testWidgets('source pills render source names and allow tapping to select or search',
      (tester) async {
    await pumpScreen(tester);

    // Expand One Piece
    await tester.tap(find.widgetWithText(ExpansionTile, 'One Piece'));
    await settleFrames(tester);

    // Named pills exist for each source
    expect(find.text('SourceAlpha'), findsWidgets);
    expect(find.text('SourceGamma'), findsOneWidget);

    // Tapping unmatched SourceGamma opens the manual search sheet
    await tester.tap(find.text('SourceGamma'));
    await settleFrames(tester);

    expect(find.textContaining('Match "One Piece"'), findsOneWidget);
  });

  testWidgets(
      'Bulk import checklist defaults to active lists, skips unchecked statuses, and runs ImportRunner',
      (tester) async {
    await pumpScreen(tester);

    // Bulk import FAB is immediately visible without expanding any row first.
    expect(find.byKey(const Key('bulk_import_fab')), findsOneWidget);
    await tester.tap(find.byKey(const Key('bulk_import_fab')));
    await settleFrames(tester);

    expect(find.text('Choose lists to import'), findsOneWidget);
    // Uncheck Rereading so only CURRENT ("One Piece") is imported from the fixture.
    final repeatingRow = find.byKey(const Key('checklist-status-REPEATING'));
    if (repeatingRow.evaluate().isNotEmpty) {
      await tester.tap(repeatingRow);
      await settleFrames(tester);
    }

    await tester.tap(find.byKey(const Key('confirm_checklist_import')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // The summary sheet opens with "Import Summary" and only checked titles processed.
    expect(find.text('Import Summary'), findsOneWidget);
    expect(find.textContaining('Imported (1)'), findsOneWidget);
    expect(repo.mappings.containsKey('anilist:30013'), isTrue);
  });

  testWidgets(
      'per-title checkbox switches FAB to Import selected (N) and imports only checked manga',
      (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('select-entry-30013')));
    await settleFrames(tester);

    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Import selected (1)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('import_selected_fab')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Import Summary'), findsOneWidget);
    expect(find.textContaining('Imported (1)'), findsOneWidget);
    expect(repo.mappings.containsKey('anilist:30013'), isTrue);
  });

  testWidgets('pre-marks entries already present in Koma library',
      (tester) async {
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: Bookmark.keyFor(prefix: 'wc', key: wcOnePieceEntry.key),
      sourceId: 'source_alpha',
      sourceKey: wcOnePieceEntry.key,
      title: 'One Piece',
      coverUrl: '',
    );

    await pumpScreen(tester);

    expect(find.byKey(const Key('in-library-30013')), findsOneWidget);
    expect(find.text('In library'), findsOneWidget);
  });
}

/// Bounded frame flush instead of pumpAndSettle: cover placeholders keep
/// looping shimmer animations alive while network images are pending under
/// the test binding, which would spin pumpAndSettle forever.
Future<void> settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}
