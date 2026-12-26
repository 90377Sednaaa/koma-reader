import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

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
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Clock {
  DateTime now = DateTime(2026, 8, 24);
}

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

Future<void> settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('AniList import card renders de-cramped action row and bottom padding', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MemRepo();
    repo.account = const TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: '',
        connectionState: TrackerConnectionState.connected);
    final tokens = {'tracker_token_anilist': 'tok'};
    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress:
        LocalProgressStore());
    final catalog = CatalogProvider(chapterSources: [
      _MatchableSource('source_alpha', [wcOnePieceEntry]),
      _MatchableSource('source_gamma', const []),
    ]);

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

    // Verify ListView clips cleanly below filter/toolbar chrome and keeps FAB clearance
    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.clipBehavior, Clip.hardEdge);
    final padding = listView.padding as EdgeInsets;
    expect(padding.bottom, greaterThanOrEqualTo(110.0));
    expect(tester.takeException(), isNull);

    // Expand One Piece tile
    await tester.tap(find.widgetWithText(ExpansionTile, 'One Piece'));
    await settleFrames(tester);

    // Verify 'Selected: SourceAlpha' label is GONE
    expect(find.textContaining('Selected:'), findsNothing);

    // Verify action button displays 'Import from SourceAlpha'
    expect(find.widgetWithText(FilledButton, 'Import from SourceAlpha'), findsOneWidget);

    // Verify adjacent search button exists
    expect(find.byIcon(Icons.search_rounded), findsWidgets);
  });
}
