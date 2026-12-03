import 'dart:convert';
import 'dart:io';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/anilist/anilist_models.dart';
import 'package:koma/tracker/sync/sync_engine.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Clock {
  DateTime now = DateTime(2026, 8, 24);
}

/// In-memory TrackerRepository.
class _MemRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};
  final mappings = <String, TrackerMangaMapping>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts['$uid/$trackerId'];

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async =>
      accounts['$uid/${account.trackerId}'] = account;

  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove('$uid/$trackerId');

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId) async {
    await Future<void>.delayed(Duration.zero);
    return [
      ...mappings.values.where((m) => m.tracker == trackerId),
    ];
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;

  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

/// Source whose search always returns [results]; chapter lists come from
/// [numbers] so position resolution has real ids/labels to bind.
class _MatchableSource extends ChapterSource {
  _MatchableSource(this.results);

  final List<SourceEntry> results;
  List<double> numbers = [];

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
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      results;

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();

  // Ids mirror app labels: integral numbers render without a ".0" tail.
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        for (final n in numbers)
          Chapter(
              id: n == n.truncateToDouble() ? 'c${n.truncate()}' : 'c$n',
              number: n),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [];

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

/// GraphQL responses keyed by query content; the OAuth token endpoint
/// returns a canned access token so completeConnect's exchange succeeds.
MockClient viewerClient({int status = 200}) => MockClient((r) async {
      if (r.url.path.endsWith('/oauth/token')) {
        return http.Response(
            jsonEncode({
              'access_token': 'tok',
              'expires_in': 31536000,
              'token_type': 'Bearer',
            }),
            200);
      }
      if (status != 200) {
        return http.Response(
            '{"errors":[{"message":"Invalid token","status":400}]}', status);
      }
      return http.Response(
          File('test/fixtures/anilist/viewer.json').readAsStringSync(), 200);
    });

MockClient libraryMock() => MockClient((r) async {
      if (r.url.path.endsWith('/oauth/token')) {
        return http.Response(
            jsonEncode({
              'access_token': 'tok',
              'expires_in': 31536000,
              'token_type': 'Bearer',
            }),
            200);
      }
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if ((body['query'] as String).contains('Viewer')) {
        return http.Response(
            File('test/fixtures/anilist/viewer.json').readAsStringSync(), 200);
      }
      return http.Response(
          File('test/fixtures/anilist/library.json').readAsStringSync(), 200);
    });

void main() {
  late _MemRepo repo;
  late Map<String, String> tokens;
  late BookmarkProvider bookmarks;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    tokens = {};
    bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore(),
        localProgress: LocalProgressStore());
    await bookmarks.ensureLocalProgressLoaded();
  });

  // The clock seam mirrors the sync-engine suites: AniListApiClient spaces
  // requests >=2100 ms apart, which must not be REAL wall-clock waits here.
  Future<TrackerProvider> build(
    http.Client client, {
    CatalogProvider? catalog,
    TrackerSettingsStore? settings,
  }) async {
    final store = settings ?? TrackerSettingsStore();
    await store.load();
    final clock = _Clock();
    return TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      catalog: catalog,
      api: AniListApiClient(
        client: client,
        now: () => clock.now,
        sleep: (d) async => clock.now = clock.now.add(d),
      ),
      repository: repo,
      tokenStore: _tokensWith(tokens),
      settings: store,
    );
  }

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('completeConnect stores the token and account', () async {
    final provider = await build(viewerClient());
    final ok = await provider.completeConnect('auth-code', clientSecret: 'test-secret');
    expect(ok, isTrue);
    expect(tokens['tracker_token_anilist'], 'tok');
    expect(provider.account!.username, 'KomaReader');
    expect(provider.account!.trackerUserId, 845211);
    expect(provider.isConnected, isTrue);
  });

  test('completeConnect with an invalid token surfaces an error', () async {
    final provider = await build(viewerClient(status: 400));
    final ok = await provider.completeConnect('bad-code', clientSecret: 'test-secret');
    expect(ok, isFalse);
    expect(provider.lastError, contains('Invalid token'));
    expect(tokens.containsKey('tracker_token_anilist'), isFalse);
  });

  test('syncNow reconciles and applies positions through BookmarkProvider',
      () async {
    await bookmarks.toggleEntry(
        key: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 's1',
        title: 'One Piece',
        coverUrl: '');
    // The pull starts with an EMPTY mapping table (unmatchedCount stays 3),
    // so auto-import performs the mdS1 <-> One Piece(30013) link during the
    // cycle: the scripted source answers every search with an exact-title
    // match keyed to S1. Its chapter list lets resolvePendingPosition bind
    // remote progress 1155 onto the saved row through applyTrackerPosition.
    final settings = TrackerSettingsStore();
    await settings.load();
    settings.autoImportNew = true;
    final source = _MatchableSource(const [
      SourceEntry(
          sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: ''),
    ]);
    source.numbers = [1149, 1150, 1155];
    final provider = await build(
      libraryMock(),
      catalog: CatalogProvider(chapterSources: [source]),
      settings: settings,
    );
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');

    // Joins the connect-triggered startup cycle - exactly one pull runs.
    await provider.syncNow();
    await settle(); // best-effort position resolution lands

    expect(provider.lastReport!.unmatchedCount, 3);
    expect(bookmarks.progressFor('mdS1')!.lastChapterLabel, 'Ch. 1155');
    expect(provider.mappingFor('mdS1')!.progress, 1155);
  });

  test('a pulled remote advance moves an existing mapped bookmark', () async {
    // Exercises the pull -> applyPosition glue directly: mapping and saved
    // row exist BEFORE connecting, auto-import stays off, and the reconcile
    // loop itself must retarget mdS1 from 1150 to chapter 1155.
    await bookmarks.toggleEntry(
        key: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 's1',
        title: 'One Piece',
        coverUrl: '');
    repo.mappings['anilist:30013'] = TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: 30013,
        bookmarkKey: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 's1',
        titleSnapshot: 'One Piece',
        statusRaw: 'CURRENT',
        progress: 1150,
        lastPushedProgress: 1150,
        state: TrackerMappingState.ok);
    final source = _MatchableSource(const []);
    source.numbers = [1149, 1150, 1155];
    final provider = await build(
      libraryMock(),
      catalog: CatalogProvider(chapterSources: [source]),
    );
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');

    // Joins the connect-triggered startup cycle - exactly one pull runs.
    await provider.syncNow();

    // One Piece (30013) is mapped now, so only the other two entries are
    // unmatched; the position and refreshed mapping cache landed in-app.
    expect(provider.lastReport!.unmatchedCount, 2);
    expect(bookmarks.progressFor('mdS1')!.lastChapterLabel, 'Ch. 1155');
    expect(provider.mappingFor('mdS1')!.progress, 1155);
  });

  test('disconnect keeps mappings but drops account and token', () async {
    final provider = await build(viewerClient());
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');
    repo.mappings['anilist:30013'] = TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: 30013,
        bookmarkKey: 'mdS1',
        state: TrackerMappingState.ok);

    await provider.disconnect();

    expect(provider.account, isNull);
    expect(tokens.containsKey('tracker_token_anilist'), isFalse);
    expect(repo.mappings['anilist:30013'], isNotNull);
  });

  test('reading a completed chapter while connected queues a push', () async {
    // AniList tracking is library-gated: save the title first, otherwise a
    // read keeps only a device-local resume point and never reaches AniList.
    await bookmarks.toggleEntry(
      key: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 's1',
      title: 'One Piece',
      coverUrl: '',
    );
    // Engine under provider control uses REAL timers in production; this
    // test only asserts the event reaches the engine path by observing the
    // mapping bookkeeping after forcing the debounce via engine seam:
    final settings = TrackerSettingsStore();
    await settings.load();
    settings.autoSyncProgress = true;
    void Function()? fireDebounce;
    final engine = SyncEngine(
      api: AniListApiClient(client: MockClient((r) async {
        return http.Response(
            File('test/fixtures/anilist/save_entry.json').readAsStringSync(),
            200);
      })),
      repository: repo,
      tokens: _tokensWith({'tracker_token_anilist': 't'}),
      settings: settings,
      schedule: (_, cb) => fireDebounce = cb,
    );
    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      api: AniListApiClient(client: viewerClient()),
      repository: repo,
      tokenStore: _tokensWith(tokens),
      settings: settings,
      engine: engine,
    );
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');
    repo.mappings['anilist:30013'] = TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: 30013,
        bookmarkKey: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 's1',
        titleSnapshot: 'One Piece',
        statusRaw: anilistStatusFor(TrackerStatus.reading),
        progress: 24,
        lastPushedProgress: 24,
        mediaChapters: 100,
        state: TrackerMappingState.ok);

    await bookmarks.saveProgress(
      manga: const Manga(id: 7, title: 'One Piece', coverUrl: ''),
      chapterId: 'c25',
      chapterLabel: 'Ch. 25',
      chapterIndex: 0,
      page: 0,
      totalPages: 16,
      sourceId: 'source_beta',
      sourceKey: 's1',
      keyOverride: 'mdS1',
      chapterCompleted: true,
    );
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    fireDebounce!();
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(repo.mappings['anilist:30013']!.lastPushedProgress, 25);
  });

  // ------------------------------------------------------------------
  // manual status -> AniList even when the title is not tracked yet
  // ------------------------------------------------------------------

  /// Mock client for status-mirroring flows: OAuth token exchange, Viewer,
  /// media search and SaveMediaListEntry, dispatched by query content.
  MockClient statusMock({String? searchJson}) => MockClient((r) async {
        if (r.url.path.endsWith('/oauth/token')) {
          return http.Response(
              jsonEncode({
                'access_token': 'tok',
                'expires_in': 31536000,
                'token_type': 'Bearer',
              }),
              200);
        }
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('Viewer')) {
          return http.Response(
              File('test/fixtures/anilist/viewer.json').readAsStringSync(),
              200);
        }
        if (query.contains('SaveMediaListEntry')) {
          return http.Response(
              jsonEncode({
                'data': {
                  'SaveMediaListEntry': {
                    'id': 1,
                    'mediaId': 1,
                    'status': 'CURRENT',
                    'progress': 0,
                  }
                }
              }),
              200);
        }
        if (query.contains('Page')) {
          return http.Response(searchJson ?? '{"data":{"Page":{"media":[]}}}',
              200);
        }
        return http.Response('{}', 200);
      });

  Map<String, Object?> searchMediaJson(
    int id,
    String title, {
    List<String> synonyms = const [],
  }) => {
        'id': id,
        'chapters': null,
        'volumes': null,
        'synonyms': synonyms,
        'title': {
          'romaji': title,
          'english': title,
          'native': title,
          'userPreferred': title,
        },
        'coverImage': {'large': 'https://example.test/$id.jpg'},
      };

  test('reading an unsaved title never tracks it; saving does', () async {
    final provider = await build(statusMock(
      searchJson: jsonEncode({
        'data': {
          'Page': {
            'media': [searchMediaJson(21, 'Unsaved Series')],
          }
        }
      }),
    ));
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');

    // A read on a title that was never saved must stay device-local.
    await bookmarks.saveProgress(
      manga: const Manga(id: 9, title: 'Unsaved Series', coverUrl: ''),
      chapterId: 'c1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 0,
      totalPages: 12,
      sourceId: 'source_beta',
      sourceKey: 'unsaved',
      keyOverride: 'mdUnsaved',
      chapterCompleted: true,
    );
    await settle();

    expect(repo.mappings, isEmpty,
        reason: 'an unsaved read must not create an AniList mapping');

    // Saving the title to the library is the moment it becomes trackable.
    await bookmarks.toggleEntry(
      key: 'mdUnsaved',
      sourceId: 'source_beta',
      sourceKey: 'unsaved',
      title: 'Unsaved Series',
      coverUrl: '',
    );
    await settle();

    expect(repo.mappings['anilist:21'], isNotNull,
        reason: 'the save should create the tracker mapping');
    expect(repo.mappings['anilist:21']!.bookmarkKey, 'mdUnsaved');
  });

  test('manual status auto-tracks an unmapped title via its AniList id',
      () async {
    await bookmarks.toggleEntry(
        key: 'mdK1',
        sourceId: 'source_beta',
        sourceKey: 'k1',
        title: 'Berserk',
        coverUrl: '');
    final provider = await build(statusMock());
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');
    expect(provider.isConnected, isTrue);

    await provider.statusAndTrackIfNeeded(
      bookmarkKey: 'mdK1',
      status: TrackerStatus.reading,
      title: 'Berserk',
      externalAniListId: '30013',
    );
    await settle();

    final mapping = repo.mappings['anilist:30013'];
    expect(mapping, isNotNull,
        reason: 'the untracked title should be auto-mapped');
    expect(mapping!.bookmarkKey, 'mdK1');
    expect(mapping.sourceId, 'source_beta');
    expect(mapping.statusRaw, 'CURRENT',
        reason: 'the pushed status lands on the fresh mapping');
    expect(provider.mappingFor('mdK1'), isNotNull);
  });

  test('manual status searches AniList and auto-tracks an exact title match',
      () async {
    await bookmarks.toggleEntry(
        key: 'mdK2',
        sourceId: 'source_beta',
        sourceKey: 'k2',
        title: 'One Piece',
        coverUrl: '');
    final provider = await build(statusMock(
        searchJson: jsonEncode({
      'data': {
        'Page': {
          'media': [searchMediaJson(21, 'One Piece')],
        }
      }
    })));
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');

    await provider.statusAndTrackIfNeeded(
      bookmarkKey: 'mdK2',
      status: TrackerStatus.completed,
      title: 'One Piece',
    );
    await settle();

    final mapping = repo.mappings['anilist:21'];
    expect(mapping, isNotNull,
        reason: 'the exact search hit should become the mapping');
    expect(mapping!.bookmarkKey, 'mdK2');
    expect(mapping.statusRaw, 'COMPLETED');
  });

  test('an ambiguous search match never auto-tracks', () async {
    await bookmarks.toggleEntry(
        key: 'mdK3',
        sourceId: 'source_beta',
        sourceKey: 'k3',
        title: 'Berserk',
        coverUrl: '');
    final provider = await build(statusMock(
        searchJson: jsonEncode({
      'data': {
        'Page': {
          'media': [
            searchMediaJson(31, 'Naruto'),
            searchMediaJson(32, 'Boruto'),
          ],
        }
      }
    })));
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');

    await provider.statusAndTrackIfNeeded(
      bookmarkKey: 'mdK3',
      status: TrackerStatus.planToRead,
      title: 'Berserk',
    );
    await settle();

    expect(repo.mappings, isEmpty,
        reason: 'no trustworthy match -> status stays local-only');
    expect(provider.mappingFor('mdK3'), isNull);
  });

  test('status push without an account never auto-tracks', () async {
    await bookmarks.toggleEntry(
        key: 'mdK4',
        sourceId: 'source_beta',
        sourceKey: 'k4',
        title: 'Berserk',
        coverUrl: '');
    final provider = await build(statusMock());
    // No completeConnect: account is null, so isConnected is false.
    await provider.statusAndTrackIfNeeded(
      bookmarkKey: 'mdK4',
      status: TrackerStatus.reading,
      title: 'Berserk',
      externalAniListId: '30013',
    );
    await settle();

    expect(repo.mappings, isEmpty,
        reason: 'disconnected accounts keep statuses local-only');
  });

  test('auto-track folds curly quotes before searching AniList', () async {
    const curly =
        'Loved by the Protagonist-sama\u2019s Little Sister, but '
        'She\u2019s Definitely a Yandere';
    // AniList returns ZERO results for U+2019 queries (verified live); the
    // real entry carries the ASCII title as a synonym - so a folded query
    // must reach the wire and match it exactly.
    const asciiSynonym =
        "Loved by the Protagonist-sama's Little Sister, but She's "
        'Definitely a Yandere';
    String? lastSearch;
    final recordingMock = MockClient((r) async {
      if (r.url.path.endsWith('/oauth/token')) {
        return http.Response(
            jsonEncode({
              'access_token': 'tok',
              'expires_in': 31536000,
              'token_type': 'Bearer',
            }),
            200);
      }
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
            File('test/fixtures/anilist/viewer.json').readAsStringSync(), 200);
      }
      if (query.contains('Page')) {
        final variables = body['variables'] as Map<String, dynamic>?;
        lastSearch = variables?['search']?.toString();
        return http.Response(
            jsonEncode({
              'data': {
                'Page': {
                  'media': [
                    searchMediaJson(214505,
                        'Shujinkou-sama no Imouto ni Aisareteiru '
                            'kedo, Shikkari Yandere.',
                        synonyms: [asciiSynonym]),
                  ],
                }
              }
            }),
            200);
      }
      if (query.contains('SaveMediaListEntry')) {
        return http.Response(
            jsonEncode({
              'data': {
                'SaveMediaListEntry': {
                  'id': 1,
                  'mediaId': 214505,
                  'status': 'CURRENT',
                  'progress': 0,
                }
              }
            }),
            200);
      }
      return http.Response('{}', 200);
    });

    await bookmarks.toggleEntry(
        key: 'mdK9',
        sourceId: 'source_gamma',
        sourceKey: 'loved-by-the-protagonist-samas-little-sister-'
            'but-shes-definitely-a-yandere.27898',
        title: curly,
        coverUrl: '');
    final provider = await build(recordingMock);
    await provider.completeConnect('auth-code', clientSecret: 'test-secret');

    await provider.statusAndTrackIfNeeded(
      bookmarkKey: 'mdK9',
      status: TrackerStatus.reading,
      title: curly,
    );
    await settle();

    expect(lastSearch, isNotNull);
    expect(lastSearch!.contains('\u2019'), isFalse,
        reason: 'curly quotes must be folded before the AniList query');
    expect(lastSearch, contains("Protagonist-sama's"));
    expect(provider.mappingFor('mdK9'), isNotNull,
        reason: 'the folded query finds the real entry and auto-tracks it');
  });

  test('auto-track finds an adult title when the leading token is '
      'misspelled', () async {
    // Live example: SourceAlpha calls this "Deliheal ..." while AniList's
    // Romaji is "Deriheru ...". AniList also marks it adult. The full-query
    // search and the first-token retry both miss; dropping the leading token
    // finds the real entry, and the typo-tolerant score accepts it.
    await bookmarks.toggleEntry(
      key: 'wcDeliheal',
      sourceId: 'source_alpha',
      sourceKey: '01KYA1SF6MQCRNC4E1E3K5J7YK',
      title: 'Deliheal Yondara Moto Doukyuusei ga Kita',
      coverUrl: '',
    );
    final searches = <String>[];
    final mock = MockClient((r) async {
      if (r.url.path.endsWith('/oauth/token')) {
        return http.Response(
            jsonEncode({
              'access_token': 'tok',
              'expires_in': 31536000,
              'token_type': 'Bearer',
            }),
            200);
      }
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
            File('test/fixtures/anilist/viewer.json').readAsStringSync(), 200);
      }
      if (query.contains('MediaListCollection')) {
        return http.Response(
            '{"data":{"MediaListCollection":{"lists":[]}}}', 200);
      }
      if (query.contains('Page')) {
        final search = (body['variables'] as Map<String, dynamic>?)?['search']
                ?.toString() ??
            '';
        searches.add(search);
        final media = search == 'Yondara Moto Doukyuusei ga Kita'
            ? [
                searchMediaJson(
                    215076, 'Deriheru Yondara Moto Doukyuusei ga Kita'),
              ]
            : const <Map<String, Object?>>[];
        return http.Response(
            jsonEncode({
              'data': {
                'Page': {'media': media}
              }
            }),
            200);
      }
      if (query.contains('SaveMediaListEntry')) {
        return http.Response(
            jsonEncode({
              'data': {
                'SaveMediaListEntry': {
                  'id': 1,
                  'mediaId': 215076,
                  'status': 'CURRENT',
                  'progress': 0,
                }
              }
            }),
            200);
      }
      return http.Response('{}', 200);
    });
    final provider = await build(mock);
    await provider.completeConnect(
        'auth-code', clientSecret: 'test-secret');
    await provider.syncNow();

    await provider.statusAndTrackIfNeeded(
      bookmarkKey: 'wcDeliheal',
      status: TrackerStatus.reading,
      title: 'Deliheal Yondara Moto Doukyuusei ga Kita',
      sourceId: 'source_alpha',
      sourceKey: '01KYA1SF6MQCRNC4E1E3K5J7YK',
    );
    await settle();

    expect(searches, contains('Yondara Moto Doukyuusei ga Kita'));
    expect(provider.mappingFor('wcDeliheal'), isNotNull,
        reason: 'the shortened query finds the real AniList entry');
    expect(repo.mappings['anilist:215076'], isNotNull);
    expect(repo.mappings['anilist:215076']!.statusRaw, 'CURRENT');
  });

  test('importMedia applies the AniList status onto the local bookmark immediately',
      () async {
    final source = _MatchableSource(const []);
    final provider = await build(
      viewerClient(),
      catalog: CatalogProvider(chapterSources: [source]),
    );
    final entry = AniListMediaListEntry(
      id: 99,
      media: const AniListMedia(
        id: 104246,
        totalChapters: 24,
        totalVolumes: 3,
        titleRomaji: 'Hikikomari',
        titleEnglish: 'Hikikomari',
        titleNative: '',
        titleUserPreferred: 'Hikikomari',
        synonyms: [],
        coverUrl: 'https://example.test/cover.jpg',
      ),
      statusRaw: 'COMPLETED',
      progress: 24,
      progressVolumes: 3,
      score100: 90,
      notes: '',
      startedAt: null,
      completedAt: null,
      remoteUpdatedAt: DateTime(2026, 8, 24),
    );

    await provider.importMedia(
      entry: entry,
      chosen: const SourceEntry(
        sourceId: 'source_beta',
        key: 'hiki-1',
        title: 'Hikikomari',
        coverUrl: '',
      ),
    );

    expect(bookmarks.progressFor('mdhiki-1')?.status, 'completed');
  });
}
