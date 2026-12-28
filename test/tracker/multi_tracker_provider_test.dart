import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/kitsu/kitsu_tracker_api.dart';
import 'package:koma/tracker/mal/mal_jikan_client.dart';
import 'package:koma/tracker/mal/mal_tracker_api.dart';
import 'package:koma/tracker/mangaupdates/mangaupdates_tracker_api.dart';
import 'package:koma/tracker/sync/sync_engine.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/tracker/tracker_token_store.dart';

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
    String uid,
    String trackerId,
  ) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
    String uid,
    String trackerId,
  ) async =>
      [...mappings.values.where((m) => m.tracker == trackerId)];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;
  @override
  Future<void> deleteMapping(
    String uid,
    String trackerId,
    int trackerMangaId,
  ) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

class _FakeBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _StubSource extends ChapterSource {
  @override
  String get id => 'ext';
  @override
  String get name => 'Ext';
  @override
  String get keyPrefix => 'ext';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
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
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        for (var i = 1; i <= 50; i++) Chapter(id: 'c$i', number: i.toDouble()),
      ];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('connects all 4 trackers zero-secret, binds all 4 to one manga, fans out updates, and isolates 401', () async {
    var aniListSaved = 0;
    var malPatches = 0;
    var kitsuPatches = 0;
    var muUpdates = 0;
    var muFailWith401 = false;

    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
          jsonEncode({
            'data': {'Viewer': {'id': 1, 'name': 'AlUser', 'avatar': {'large': ''}}},
          }),
          200,
        );
      }
      if (query.contains('SaveMediaListEntry')) {
        aniListSaved++;
        return http.Response(
          jsonEncode({'data': {'SaveMediaListEntry': {'id': 10}}}),
          200,
        );
      }
      return http.Response(
        jsonEncode({'data': {'MediaListCollection': {'lists': []}}}),
        200,
      );
    });

    final malMock = MockClient((req) async {
      if (req.url.path.endsWith('/oauth2/token')) {
        return http.Response(jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}), 200);
      }
      if (req.url.path.endsWith('/users/@me')) {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        malPatches++;
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });

    final kitsuMock = MockClient((req) async {
      if (req.url.path == '/api/oauth/token') {
        return http.Response(jsonEncode({'access_token': 'k_tok', 'refresh_token': 'k_ref'}), 200);
      }
      if (req.url.path == '/api/edge/users') {
        return http.Response(jsonEncode({'data': [{'id': '3', 'attributes': {'name': 'KUser'}}]}), 200);
      }
      if (req.url.path == '/api/edge/library-entries' && req.method == 'POST') {
        kitsuPatches++;
        return http.Response(jsonEncode({'data': {'id': 'le_99'}}), 201);
      }
      if (req.url.path == '/api/edge/library-entries/le_99' && req.method == 'PATCH') {
        kitsuPatches++;
        return http.Response(jsonEncode({'data': {'id': 'le_99'}}), 200);
      }
      return http.Response('{"data":[]}', 200);
    });

    final muMock = MockClient((req) async {
      if (muFailWith401) return http.Response('expired', 401);
      if (req.url.path == '/v1/account/login') {
        return http.Response(jsonEncode({'context': {'session_token': 'mu_tok', 'uid': 4}}), 200);
      }
      if (req.url.path == '/v1/account/profile') {
        return http.Response(jsonEncode({'user_id': 4, 'username': 'MuUser'}), 200);
      }
      if (req.url.path.startsWith('/v1/lists/series') && req.method == 'POST') {
        muUpdates++;
        return http.Response('{}', 200);
      }
      if (req.url.path.endsWith('/rating')) {
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });

    final tokenMap = <String, String>{};
    final tokens = TrackerTokenStore(
      read: (k) async => tokenMap[k],
      write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
      delete: (k) async => tokenMap.remove(k),
    );
    final settings = TrackerSettingsStore();
    await settings.load();
    settings.syncRatings = true;

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'ext:solo',
      sourceId: 'ext',
      sourceKey: 'solo',
      title: 'Solo Leveling',
      coverUrl: '',
    );

    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      kitsuApi: KitsuTrackerApiClient(client: kitsuMock),
      mangaUpdatesApi: MangaUpdatesTrackerApiClient(client: muMock),
      repository: _MemRepo(),
      tokenStore: tokens,
      settings: settings,
    );
    addTearDown(provider.dispose);

    // Zero-secret connect for all 4 trackers!
    expect(await provider.completeConnect('implicit_al_token'), isTrue);
    expect(await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'), isTrue);
    expect(await provider.connectKitsu(username: 'k', password: 'secret'), isTrue);
    expect(await provider.connectMangaUpdates(username: 'm', password: 'secret'), isTrue);

    expect(tokenMap.values, isNot(contains('secret')));
    expect(provider.connectedTrackers, TrackerServiceId.values);

    // Bind all 4 trackers to the SAME bookmark.
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.anilist,
      bookmarkKey: 'ext:solo',
      target: const TrackerSearchResult(
        service: TrackerServiceId.anilist,
        remoteId: 105398,
        title: 'Solo Leveling',
      ),
    );
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.mal,
      bookmarkKey: 'ext:solo',
      target: const TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: 121496,
        title: 'Solo Leveling',
      ),
    );
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.kitsu,
      bookmarkKey: 'ext:solo',
      target: const TrackerSearchResult(
        service: TrackerServiceId.kitsu,
        remoteId: 40870,
        title: 'Solo Leveling',
      ),
    );
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.mangaupdates,
      bookmarkKey: 'ext:solo',
      target: const TrackerSearchResult(
        service: TrackerServiceId.mangaupdates,
        remoteId: 50741911589,
        title: 'Solo Leveling',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(provider.mappingsForBookmark('ext:solo'), hasLength(4));

    // Fan out status + score simultaneously.
    await provider.pushStatusFor(
      bookmarkKey: 'ext:solo',
      status: TrackerStatus.completed,
    );
    await provider.pushScoreFor(
      bookmarkKey: 'ext:solo',
      score100: 90,
    );
    expect(aniListSaved, greaterThanOrEqualTo(2));
    expect(malPatches, greaterThanOrEqualTo(2));
    expect(kitsuPatches, greaterThanOrEqualTo(2));
    expect(muUpdates, greaterThanOrEqualTo(2));

    // 401 on MangaUpdates isolates reconnectNeeded to MU only.
    muFailWith401 = true;
    await provider.updateTrackerEntry(
      service: TrackerServiceId.mangaupdates,
      bookmarkKey: 'ext:solo',
      progress: 50,
    );
    expect(
      provider.accountFor(TrackerServiceId.mangaupdates)?.connectionState,
      TrackerConnectionState.reconnectNeeded,
    );
    expect(provider.isConnectedTo(TrackerServiceId.anilist), isTrue);
    expect(provider.isConnectedTo(TrackerServiceId.mal), isTrue);
    expect(provider.isConnectedTo(TrackerServiceId.kitsu), isTrue);

    // Unlinking one tracker leaves the other 3 linked.
    await provider.unlinkTrackerFromBookmark(
      service: TrackerServiceId.mal,
      bookmarkKey: 'ext:solo',
    );
    expect(
      provider.mappingsForBookmark('ext:solo').map((m) => m.tracker),
      ['anilist', 'kitsu', 'mangaupdates'],
    );
  });

  test('completeConnect with isImplicitToken skips token exchange even when secret is set', () async {
    var exchangedCode = false;
    final aniListMock = MockClient((req) async {
      if (req.url.path.contains('/oauth/token')) {
        exchangedCode = true;
        return http.Response('should not be called', 500);
      }
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        expect(req.headers['Authorization'], 'Bearer implicit_jwt');
        return http.Response(
          jsonEncode({
            'data': {'Viewer': {'id': 1, 'name': 'AlUser', 'avatar': {'large': ''}}},
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({'data': {'MediaListCollection': {'lists': []}}}),
        200,
      );
    });

    final tokenMap = <String, String>{};
    final provider = TrackerProvider(
      uid: 'u',
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: TrackerSettingsStore(),
    );
    addTearDown(provider.dispose);

    final ok = await provider.completeConnect(
      'implicit_jwt',
      clientSecret: 'leftover-secret',
      isImplicitToken: true,
    );
    expect(ok, isTrue);
    expect(exchangedCode, isFalse);
    expect(tokenMap.values, contains('implicit_jwt'));
  });

  test('bindTrackerToBookmark awaits Kitsu POST so immediate update sends PATCH', () async {
    final kitsuCalls = <String>[];
    final kitsuMock = MockClient((req) async {
      kitsuCalls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/api/oauth/token') {
        return http.Response(
          jsonEncode({'access_token': 'k_tok', 'refresh_token': 'k_ref'}),
          200,
        );
      }
      if (req.url.path == '/api/edge/users') {
        return http.Response(
          jsonEncode({
            'data': [{'id': '3', 'attributes': {'name': 'KUser'}}],
          }),
          200,
        );
      }
      if (req.url.path == '/api/edge/library-entries' && req.method == 'POST') {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return http.Response(jsonEncode({'data': {'id': 'le_42'}}), 201);
      }
      if (req.url.path == '/api/edge/library-entries/le_42' &&
          req.method == 'PATCH') {
        return http.Response(jsonEncode({'data': {'id': 'le_42'}}), 200);
      }
      return http.Response('{"data":[]}', 200);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'ext:kitsu-race',
      sourceId: 'ext',
      sourceKey: 'kitsu-race',
      title: 'Kitsu Race',
      coverUrl: '',
    );

    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      kitsuApi: KitsuTrackerApiClient(client: kitsuMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.connectKitsu(username: 'k', password: 'secret'),
      isTrue,
    );
    final bound = await provider.bindTrackerToBookmark(
      service: TrackerServiceId.kitsu,
      bookmarkKey: 'ext:kitsu-race',
      target: const TrackerSearchResult(
        service: TrackerServiceId.kitsu,
        remoteId: 40870,
        title: 'Kitsu Race',
      ),
    );
    expect(bound?.remoteEntryId, 'le_42');

    final updated = await provider.updateTrackerEntry(
      service: TrackerServiceId.kitsu,
      bookmarkKey: 'ext:kitsu-race',
      progress: 5,
    );
    expect(updated, isTrue);
    expect(
      kitsuCalls.where((c) => c == 'POST /api/edge/library-entries'),
      hasLength(1),
    );
    expect(
      kitsuCalls.where((c) => c == 'PATCH /api/edge/library-entries/le_42'),
      hasLength(1),
    );
  });

  test('updateTrackerEntry catches AniList 401 and marks reconnectNeeded', () async {
    var failWith401 = false;
    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
          jsonEncode({
            'data': {'Viewer': {'id': 1, 'name': 'AlUser', 'avatar': {'large': ''}}},
          }),
          200,
        );
      }
      if (query.contains('SaveMediaListEntry')) {
        if (failWith401) {
          return http.Response(
            jsonEncode({'errors': [{'message': 'Invalid token', 'status': 401}]}),
            401,
          );
        }
        return http.Response(
          jsonEncode({'data': {'SaveMediaListEntry': {'id': 10}}}),
          200,
        );
      }
      return http.Response(
        jsonEncode({'data': {'MediaListCollection': {'lists': []}}}),
        200,
      );
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'ext:al-auth',
      sourceId: 'ext',
      sourceKey: 'al-auth',
      title: 'Auth Test',
      coverUrl: '',
    );

    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.completeConnect('al_tok', isImplicitToken: true),
      isTrue,
    );
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.anilist,
      bookmarkKey: 'ext:al-auth',
      target: const TrackerSearchResult(
        service: TrackerServiceId.anilist,
        remoteId: 105398,
        title: 'Auth Test',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    failWith401 = true;
    final ok = await provider.updateTrackerEntry(
      service: TrackerServiceId.anilist,
      bookmarkKey: 'ext:al-auth',
      progress: 12,
    );
    expect(ok, isFalse);
    expect(provider.needsReconnect, isTrue);
  });

  test('secondary outbox flushes on reconnect when AniList is disconnected', () async {
    final malPatchedProgress = <int>[];
    final malMock = MockClient((req) async {
      if (req.url.path.endsWith('/oauth2/token')) {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path.endsWith('/users/@me')) {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        final params = Uri.splitQueryString(req.body);
        final numRead = int.tryParse(params['num_chapters_read'] ?? '') ?? 0;
        malPatchedProgress.add(numRead);
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'ext:mal-only',
      sourceId: 'ext',
      sourceKey: 'mal-only',
      title: 'MAL Only',
      coverUrl: '',
    );

    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);
    final monitor = ConnectivityMonitor(
      streamOverride: connectivity.stream,
      checkOverride: () async => [ConnectivityResult.none],
    );

    final repo = _MemRepo();
    final engine = SyncEngine(
      api: AniListApiClient(
        client: MockClient((_) async => http.Response('{}', 500)),
        minInterval: Duration.zero,
      ),
      repository: repo,
      tokens: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
      outboxDb: KomaDatabase.instance,
    );

    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      malApi: MalTrackerApiClient(client: malMock),
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
      engine: engine,
      connectivityMonitor: monitor,
    );
    provider.startListening();
    addTearDown(provider.dispose);

    // Connect MAL only (AniList stays disconnected).
    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    expect(provider.isConnected, isFalse);
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.mal,
      bookmarkKey: 'ext:mal-only',
      target: const TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: 999,
        title: 'MAL Only',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    await engine.enqueueExternalPush(
      PendingTrackerPush(
        trackerId: 'mal',
        uid: 'u',
        bookmarkKey: 'ext:mal-only',
        mediaId: 999,
        progress: 7,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );

    // Reconnect triggers secondary outbox flush without AniList.
    connectivity.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(malPatchedProgress, contains(7));
    expect(await engine.pendingExternalPushes(), isEmpty);
  });

  test('fanOutSecondaryProgress uses event.chapterNumber when chapterLabel has no number', () async {
    final malPatchedProgress = <int>[];
    final malMock = MockClient((req) async {
      if (req.url.path.endsWith('/oauth2/token')) {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path.endsWith('/users/@me')) {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        final params = Uri.splitQueryString(req.body);
        final numRead = int.tryParse(params['num_chapters_read'] ?? '') ?? 0;
        malPatchedProgress.add(numRead);
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'ext:num-fallback',
      sourceId: 'ext',
      sourceKey: 'num-fallback',
      title: 'Number Fallback',
      coverUrl: '',
    );

    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      malApi: MalTrackerApiClient(client: malMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.mal,
      bookmarkKey: 'ext:num-fallback',
      target: const TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: 1234,
        title: 'Number Fallback',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    // Label has no parseable number; chapterNumber 12.5 should floor to 12.
    await bookmarks.setChaptersRead(
      key: 'ext:num-fallback',
      chapterIds: const ['ep-bonus'],
      read: true,
      chapterNumbersById: const {'ep-bonus': 12.5},
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(malPatchedProgress, contains(12));
  });

  test('syncNow syncs MAL, Kitsu, and MangaUpdates alongside AniList and populates per-tracker reports', () async {
    var aniListFetched = 0;
    var malFetched = 0;
    var kitsuFetched = 0;
    var muFetched = 0;

    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
          jsonEncode({
            'data': {'Viewer': {'id': 1, 'name': 'AlUser', 'avatar': {'large': ''}}},
          }),
          200,
        );
      }
      aniListFetched++;
      return http.Response(
        jsonEncode({
          'data': {
            'MediaListCollection': {
              'lists': [
                {
                  'entries': [
                    {
                      'id': 10,
                      'status': 'CURRENT',
                      'progress': 5,
                      'progressVolumes': 0,
                      'score': 0,
                      'notes': '',
                      'updatedAt': 1700000000,
                      'media': {
                        'id': 101,
                        'chapters': 100,
                        'volumes': null,
                        'title': {
                          'romaji': 'AniList Title',
                          'english': 'AniList Title',
                          'native': '',
                          'userPreferred': 'AniList Title',
                        },
                        'synonyms': <String>[],
                        'coverImage': {'large': ''},
                      },
                    },
                  ],
                },
              ],
            },
          },
        }),
        200,
      );
    });

    final malMock = MockClient((req) async {
      if (req.url.path.endsWith('/oauth2/token')) {
        return http.Response(jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}), 200);
      }
      if (req.url.path.endsWith('/users/@me')) {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path.endsWith('/users/@me/mangalist')) {
        malFetched++;
        return http.Response(
          jsonEncode({
            'data': [
              {
                'node': {
                  'id': 202,
                  'title': 'MAL Manga',
                  'num_chapters': 50,
                  'main_picture': {'large': 'https://img/mal.jpg'},
                },
                'list_status': {
                  'status': 'reading',
                  'num_chapters_read': 15,
                  'score': 8,
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });

    final kitsuMock = MockClient((req) async {
      if (req.url.path == '/api/oauth/token') {
        return http.Response(jsonEncode({'access_token': 'k_tok', 'refresh_token': 'k_ref'}), 200);
      }
      if (req.url.path == '/api/edge/users') {
        return http.Response(jsonEncode({'data': [{'id': '3', 'attributes': {'name': 'KUser'}}]}), 200);
      }
      if (req.url.path == '/api/edge/library-entries' && req.method == 'GET') {
        kitsuFetched++;
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': '777',
                'type': 'libraryEntries',
                'attributes': {
                  'status': 'current',
                  'progress': 9,
                  'ratingTwenty': 18,
                },
                'relationships': {
                  'manga': {
                    'data': {'type': 'manga', 'id': '303'},
                  },
                },
              },
            ],
            'included': [
              {
                'id': '303',
                'type': 'manga',
                'attributes': {
                  'canonicalTitle': 'Kitsu Manga',
                  'chapterCount': 40,
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.startsWith('/api/edge/library-entries')) {
        return http.Response(jsonEncode({'data': {'id': '777'}}), 200);
      }
      return http.Response('{"data":[]}', 200);
    });

    final muMock = MockClient((req) async {
      if (req.url.path == '/v1/account/login') {
        return http.Response(jsonEncode({'context': {'session_token': 'mu_tok', 'uid': 4}}), 200);
      }
      if (req.url.path == '/v1/account/profile') {
        return http.Response(jsonEncode({'user_id': 4, 'username': 'MuUser'}), 200);
      }
      if (req.url.path == '/v1/lists/0/search') {
        muFetched++;
        return http.Response(
          jsonEncode({
            'total_hits': 1,
            'results': [
              {
                'record': {
                  'series': {'id': 404, 'title': 'MU Manga'},
                  'status': {'chapter': 20, 'volume': 2},
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.startsWith('/v1/lists/') && req.url.path.endsWith('/search')) {
        return http.Response(jsonEncode({'total_hits': 0, 'results': []}), 200);
      }
      if (req.url.path.startsWith('/v1/lists/series')) {
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    final catalog = CatalogProvider(chapterSources: [_StubSource()]);
    addTearDown(catalog.dispose);

    await bookmarks.toggleEntry(
      key: 'ext:mal-manga',
      sourceId: 'ext',
      sourceKey: 'mal-manga',
      title: 'MAL Manga',
      coverUrl: '',
    );

    final provider = TrackerProvider(
      uid: 'u',
      catalog: catalog,
      bookmarks: bookmarks,
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      kitsuApi: KitsuTrackerApiClient(client: kitsuMock),
      mangaUpdatesApi: MangaUpdatesTrackerApiClient(client: muMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(await provider.completeConnect('al_tok', isImplicitToken: true), isTrue);
    expect(await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'), isTrue);
    expect(await provider.connectKitsu(username: 'k', password: 'secret'), isTrue);
    expect(await provider.connectMangaUpdates(username: 'm', password: 'secret'), isTrue);

    // Wait for initial connect syncs to settle, then reset counters and bind MAL manga.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.mal,
      bookmarkKey: 'ext:mal-manga',
      target: const TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: 202,
        title: 'MAL Manga',
      ),
    );

    aniListFetched = 0;
    malFetched = 0;
    kitsuFetched = 0;
    muFetched = 0;

    // syncNow() must sync ALL 4 connected trackers!
    await provider.syncNow();

    expect(aniListFetched, 1);
    expect(malFetched, 1);
    expect(kitsuFetched, 1);
    expect(muFetched, 1);

    expect(provider.reportFor(TrackerServiceId.anilist)?.syncedCount, 1);
    expect(provider.reportFor(TrackerServiceId.mal)?.syncedCount, 1);
    expect(provider.reportFor(TrackerServiceId.kitsu)?.syncedCount, 1);
    expect(provider.reportFor(TrackerServiceId.mangaupdates)?.syncedCount, 1);

    // Account lastSyncAt is stamped for secondary trackers too.
    expect(provider.accountFor(TrackerServiceId.mal)?.lastSyncAt, isNotNull);
    expect(provider.accountFor(TrackerServiceId.kitsu)?.lastSyncAt, isNotNull);
    expect(provider.accountFor(TrackerServiceId.mangaupdates)?.lastSyncAt, isNotNull);

    // Remote MAL progress (ch 15) reconciled onto local bookmark.
    expect(
      provider.mappingForTracker('ext:mal-manga', TrackerServiceId.mal)?.progress,
      15,
    );

    // Profile display preference switches cleanly and falls back on disconnect.
    expect(provider.effectiveProfileTracker, TrackerServiceId.anilist);
    provider.setProfileDisplayTracker('mal');
    expect(provider.effectiveProfileTracker, TrackerServiceId.mal);
    provider.setProfileDisplayTracker('local');
    expect(provider.effectiveProfileTracker, isNull);
    provider.setProfileDisplayTracker('kitsu');
    expect(provider.effectiveProfileTracker, TrackerServiceId.kitsu);
    await provider.disconnectService(TrackerServiceId.kitsu);
    expect(provider.effectiveProfileTracker, TrackerServiceId.anilist);
  });

  test('syncLibraryToTracker bulk-links unlinked bookmarks via malId, remote match, and search', () async {
    final pushedMalIds = <int>[];
    final searchedQueries = <String>[];
    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 9, 'name': 'Lelean2004'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'node': {
                  'id': 333,
                  'title': 'Sousou no Frieren',
                  'alternative_titles': {
                    'en': 'Frieren: Beyond Journey\'s End',
                    'synonyms': ['Frieren'],
                  },
                },
                'list_status': {'status': 'reading', 'num_chapters_read': 5},
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/v2/manga') {
        final q = req.url.queryParameters['q'] ?? '';
        searchedQueries.add(q);
        if (q == 'Solo Leveling') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'node': {
                    'id': 121496,
                    'title': 'Ore dake Level Up na Ken',
                    'alternative_titles': {
                      'en': 'Solo Leveling',
                      'synonyms': [],
                    },
                    'media_type': 'manhwa',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        final segs = req.url.pathSegments;
        final id = int.tryParse(segs[segs.length - 2]) ?? 0;
        if (id > 0) pushedMalIds.add(id);
        return http.Response('{}', 200);
      }
      if (req.url.path.startsWith('/v2/manga/')) {
        return http.Response(jsonEncode({'id': 1, 'title': 'x'}), 200);
      }
      return http.Response('{}', 200);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);

    // 1) Direct malId fast path (0 searches)
    await bookmarks.toggleEntry(
      key: 'ext:berserk',
      sourceId: 'ext',
      sourceKey: 'berserk',
      title: 'Berserk',
      coverUrl: '',
      malId: 2,
    );
    // 2) Already on remote MAL list via alternative title (0 searches)
    await bookmarks.toggleEntry(
      key: 'ext:frieren',
      sourceId: 'ext',
      sourceKey: 'frieren',
      title: 'Frieren',
      coverUrl: '',
    );
    // 3) Edition-tagged title matched via search + alternative_titles
    await bookmarks.toggleEntry(
      key: 'ext:sl',
      sourceId: 'ext',
      sourceKey: 'sl',
      title: 'Solo Leveling (Official)',
      coverUrl: '',
    );

    final catalog = CatalogProvider(chapterSources: [_StubSource()]);
    addTearDown(catalog.dispose);
    final provider = TrackerProvider(
      uid: 'u',
      catalog: catalog,
      bookmarks: bookmarks,
      malApi: MalTrackerApiClient(client: malMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(provider.unlinkedLibraryCount(TrackerServiceId.mal), 3);

    final result = await provider.syncLibraryToTracker(TrackerServiceId.mal);
    expect(result.total, 3);
    expect(result.processed, 3);
    expect(result.linked, 3);
    expect(result.skipped, 0);
    expect(result.cancelled, isFalse);

    // Only Solo Leveling needed a search query (stripped of "(Official)")!
    expect(searchedQueries, ['Solo Leveling']);
    expect(pushedMalIds, containsAll([2, 333, 121496]));
    expect(provider.unlinkedLibraryCount(TrackerServiceId.mal), 0);
    expect(provider.mappedCountFor(TrackerServiceId.mal), 3);

    // Regression guard: MAL's SyncReport must never bleed into reportFor(anilist).
    expect(provider.reportFor(TrackerServiceId.mal)?.syncedCount, 1);
    expect(provider.reportFor(TrackerServiceId.anilist), isNull);
  });

  test('syncService refreshes changed username and avatar across AniList, MAL, Kitsu, and MangaUpdates',
      () async {
    var renamed = false;
    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
          jsonEncode({
            'data': {
              'Viewer': {
                'id': 1,
                'name': renamed ? 'AlNewName' : 'AlOldName',
                'avatar': {
                  'large': renamed
                      ? 'https://img.test/al_new.png'
                      : 'https://img.test/al_old.png',
                },
              },
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({'data': {'MediaListCollection': {'lists': []}}}),
        200,
      );
    });
    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(
          jsonEncode({
            'id': 2,
            'name': renamed ? 'MalNewName' : 'MalOldName',
            'picture': renamed
                ? 'https://img.test/mal_new.jpg'
                : 'https://img.test/mal_old.jpg',
          }),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      return http.Response('{}', 200);
    });
    final kitsuMock = MockClient((req) async {
      if (req.url.path == '/api/oauth/token') {
        return http.Response(
          jsonEncode({'access_token': 'k_tok', 'refresh_token': 'k_ref'}),
          200,
        );
      }
      if (req.url.path == '/api/edge/users') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': '3',
                'attributes': {
                  'name': renamed ? 'KitsuNewName' : 'KitsuOldName',
                  'avatar': {
                    'medium': renamed
                        ? 'https://img.test/kitsu_new.jpg'
                        : 'https://img.test/kitsu_old.jpg',
                  },
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/api/edge/library-entries') {
        return http.Response(jsonEncode({'data': [], 'included': []}), 200);
      }
      return http.Response('{}', 200);
    });
    final muMock = MockClient((req) async {
      if (req.url.path == '/v1/account/login') {
        return http.Response(
          jsonEncode({
            'context': {'session_token': 'mu_tok', 'uid': 4},
          }),
          200,
        );
      }
      if (req.url.path == '/v1/account/profile') {
        return http.Response(
          jsonEncode({
            'user_id': 4,
            'username': renamed ? 'MuNewName' : 'MuOldName',
            'avatar': {
              'url': renamed
                  ? 'https://img.test/mu_new.jpg'
                  : 'https://img.test/mu_old.jpg',
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'total_hits': 0, 'results': []}), 200);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    final catalog = CatalogProvider(chapterSources: [_StubSource()]);
    addTearDown(catalog.dispose);

    final provider = TrackerProvider(
      uid: 'u',
      catalog: catalog,
      bookmarks: bookmarks,
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      kitsuApi: KitsuTrackerApiClient(client: kitsuMock),
      mangaUpdatesApi: MangaUpdatesTrackerApiClient(client: muMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(await provider.completeConnect('al_tok', isImplicitToken: true), isTrue);
    expect(await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'), isTrue);
    expect(await provider.connectKitsu(username: 'k', password: 'secret'), isTrue);
    expect(await provider.connectMangaUpdates(username: 'm', password: 'secret'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(provider.accountFor(TrackerServiceId.anilist)?.username, 'AlOldName');
    expect(provider.accountFor(TrackerServiceId.mal)?.username, 'MalOldName');
    expect(provider.accountFor(TrackerServiceId.kitsu)?.username, 'KitsuOldName');
    expect(provider.accountFor(TrackerServiceId.mangaupdates)?.username, 'MuOldName');

    // User updates username & avatar on all 4 trackers, then taps Sync All.
    renamed = true;
    await provider.syncNow();

    expect(provider.accountFor(TrackerServiceId.anilist)?.username, 'AlNewName');
    expect(provider.accountFor(TrackerServiceId.anilist)?.avatarUrl, 'https://img.test/al_new.png');
    expect(provider.accountFor(TrackerServiceId.mal)?.username, 'MalNewName');
    expect(provider.accountFor(TrackerServiceId.mal)?.avatarUrl, 'https://img.test/mal_new.jpg');
    expect(provider.accountFor(TrackerServiceId.kitsu)?.username, 'KitsuNewName');
    expect(provider.accountFor(TrackerServiceId.kitsu)?.avatarUrl, 'https://img.test/kitsu_new.jpg');
    expect(provider.accountFor(TrackerServiceId.mangaupdates)?.username, 'MuNewName');
    expect(provider.accountFor(TrackerServiceId.mangaupdates)?.avatarUrl, 'https://img.test/mu_new.jpg');
  });

  test('syncLibraryToTracker resolves MAL id directly via AniList idMal batch cross-walk',
      () async {
    var malSearchCalls = 0;
    final pushedMalIds = <int>[];
    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Viewer')) {
        return http.Response(
          jsonEncode({
            'data': {'Viewer': {'id': 1, 'name': 'AlUser', 'avatar': {'large': ''}}},
          }),
          200,
        );
      }
      if (query.contains('MediaListCollection')) {
        return http.Response(
          jsonEncode({'data': {'MediaListCollection': {'lists': []}}}),
          200,
        );
      }
      if (query.contains('id_in')) {
        return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 119257,
                    'idMal': 132214,
                    'chapters': 220,
                    'title': {
                      'english': "Omniscient Reader's Viewpoint",
                      'romaji': 'Jeonjijeok Dokja Sijeom',
                      'userPreferred': 'Jeonjijeok Dokja Sijeom',
                    },
                    'coverImage': {'large': 'https://img.test/orv.jpg'},
                    'synonyms': ['ORV'],
                  },
                ],
              },
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': {}}), 200);
    });
    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path == '/v2/manga') {
        malSearchCalls++;
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        final segs = req.url.pathSegments;
        final id = int.tryParse(segs[segs.length - 2]) ?? 0;
        if (id > 0) pushedMalIds.add(id);
        return http.Response('{}', 200);
      }
      return http.Response('{}', 200);
    });

    final repo = _MemRepo();
    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    final catalog = CatalogProvider(chapterSources: [_StubSource()]);
    addTearDown(catalog.dispose);

    // Local title is completely abbreviated ("ORV Webtoon"), already linked to AniList 119257.
    await bookmarks.toggleEntry(
      key: 'ext:orv',
      sourceId: 'ext',
      sourceKey: 'orv',
      title: 'ORV Webtoon',
      coverUrl: '',
    );
    await repo.saveMapping(
      'u',
      const TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: 119257,
        bookmarkKey: 'ext:orv',
        sourceId: 'ext',
        sourceKey: 'orv',
        titleSnapshot: 'ORV Webtoon',
        coverUrl: '',
        statusRaw: 'CURRENT',
        progress: 120,
      ),
    );

    final provider = TrackerProvider(
      uid: 'u',
      catalog: catalog,
      bookmarks: bookmarks,
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(await provider.completeConnect('al_tok', isImplicitToken: true), isTrue);
    expect(await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final result = await provider.syncLibraryToTracker(TrackerServiceId.mal);
    expect(result.linked, 1);
    expect(malSearchCalls, 0);
    expect(pushedMalIds, [132214]);
    expect(
      provider.mappingForTracker('ext:orv', TrackerServiceId.mal)?.trackerMangaId,
      132214,
    );
  });

  test('searchTrackerManga(mal) bridges English query to Romaji MAL entry via AniList idMal', () async {
    final malRequests = <String>[];
    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Page')) {
        return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 140475,
                    'idMal': 144267,
                    'chapters': 140,
                    'format': 'MANGA',
                    'title': {
                      'english': 'The Fragrant Flower Blooms with Dignity',
                      'romaji': 'Kaoru Hana wa Rin to Saku',
                      'userPreferred': 'Kaoru Hana wa Rin to Saku',
                    },
                    'coverImage': {'large': 'https://img.test/kaoru.jpg'},
                    'synonyms': <String>[],
                  },
                ],
              },
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': {}}), 200);
    });

    final malMock = MockClient((req) async {
      malRequests.add('${req.method} ${req.url.path}?${req.url.query}');
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      // MAL API v2 misses the English title completely.
      if (req.url.path == '/v2/manga') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path == '/v2/manga/144267') {
        return http.Response(
          jsonEncode({
            'id': 144267,
            'title': 'Kaoru Hana wa Rin to Saku',
            'alternative_titles': {'en': '', 'ja': '薫る花は凛と咲く', 'synonyms': []},
            'main_picture': {'large': 'https://img.test/kaoru_mal.jpg'},
            'num_chapters': 140,
            'media_type': 'manga',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 200);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final provider = TrackerProvider(
      uid: 'u',
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final hits = await provider.searchTrackerManga(
      TrackerServiceId.mal,
      'The Fragrant Flower Blooms with Dignity',
    );
    expect(hits, isNotEmpty);
    expect(hits.first.remoteId, 144267);
    expect(hits.first.title, 'Kaoru Hana wa Rin to Saku');
    expect(hits.first.altTitles, contains('The Fragrant Flower Blooms with Dignity'));
    expect(malRequests.any((r) => r.contains('/v2/manga/144267')), isTrue);
  });

  test('searchTrackerManga(mal) falls back to Romaji MAL query when AniList has no idMal', () async {
    final searchedMalQueries = <String>[];
    final aniListMock = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Page')) {
        return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 99022,
                    'idMal': null,
                    'format': 'MANGA',
                    'title': {
                      'english': 'The Apothecary Diaries',
                      'romaji': 'Kusuriya no Hitorigoto',
                      'userPreferred': 'Kusuriya no Hitorigoto',
                    },
                    'coverImage': {'large': ''},
                    'synonyms': <String>[],
                  },
                ],
              },
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': {}}), 200);
    });

    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path == '/v2/manga') {
        final q = req.url.queryParameters['q'] ?? '';
        searchedMalQueries.add(q);
        if (q == 'Kusuriya no Hitorigoto') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'node': {
                    'id': 107562,
                    'title': 'Kusuriya no Hitorigoto',
                    'alternative_titles': {'en': '', 'synonyms': []},
                    'media_type': 'manga',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': []}), 200);
      }
      return http.Response('{}', 200);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final provider = TrackerProvider(
      uid: 'u',
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final hits = await provider.searchTrackerManga(
      TrackerServiceId.mal,
      'The Apothecary Diaries',
    );
    expect(searchedMalQueries, contains('Kusuriya no Hitorigoto'));
    expect(hits, hasLength(1));
    expect(hits.single.remoteId, 107562);
    expect(hits.single.title, 'Kusuriya no Hitorigoto');
  });

  test('searchTrackerManga(mal) falls back to Jikan v4 when MAL v2 and AniList both miss', () async {
    final aniListMock = MockClient((_) async =>
        http.Response(jsonEncode({'data': {'Page': {'media': []}}}), 200));
    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      return http.Response(jsonEncode({'data': []}), 200);
    });
    final jikanMock = MockClient((req) async {
      if (req.url.path == '/v4/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'mal_id': 155432,
                'type': 'Manga',
                'title': 'Kagurabachi',
                'title_english': 'Kagurabachi',
                'chapters': 60,
                'images': {
                  'webp': {'large_image_url': 'https://img.test/kb.webp'},
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': []}), 200);
    });

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    final provider = TrackerProvider(
      uid: 'u',
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      jikanApi: MalJikanClient(
        client: jikanMock,
        minInterval: Duration.zero,
      ),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
    );
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final hits = await provider.searchTrackerManga(
      TrackerServiceId.mal,
      'Kagurabachi',
    );
    expect(hits, hasLength(1));
    expect(hits.single.remoteId, 155432);
    expect(hits.single.coverUrl, 'https://img.test/kb.webp');
  });

  test('auto-track on save shows cached MAL/AniList mapping immediately and syncs remotely later', () async {
    final malPushCompleter = Completer<void>();
    var malPatchCalls = 0;
    var failMalPush = true;

    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path == '/v2/manga/144267/my_list_status' &&
          req.method == 'PATCH') {
        malPatchCalls++;
        if (failMalPush) {
          if (!malPushCompleter.isCompleted) malPushCompleter.complete();
          return http.Response('Service Unavailable', 503);
        }
        return http.Response('{}', 200);
      }
      return http.Response('{}', 200);
    });

    MangaMetadataService.instance.seedMetadata(
      const UnifiedMangaMetadata(
        id: 140475,
        malId: 144267,
        titleEnglish: 'The Fragrant Flower Blooms with Dignity',
        titleRomaji: 'Kaoru Hana wa Rin to Saku',
        titleUserPreferred: 'Kaoru Hana wa Rin to Saku',
        coverUrl: 'https://img.test/kaoru.jpg',
        totalChapters: 140,
      ),
    );
    addTearDown(MangaMetadataService.resetInstanceForTesting);

    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);
    final monitor = ConnectivityMonitor(
      streamOverride: connectivity.stream,
      checkOverride: () async => [ConnectivityResult.none],
    );

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    settings.autoTrackOnSave = true;
    settings.setAutoTrackTracker(TrackerServiceId.mal, true);

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    final repo = _MemRepo();
    final engine = SyncEngine(
      api: AniListApiClient(
        client: MockClient((_) async => http.Response('{}', 500)),
        minInterval: Duration.zero,
      ),
      repository: repo,
      tokens: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
      outboxDb: KomaDatabase.instance,
    );
    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      malApi: MalTrackerApiClient(client: malMock),
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
      engine: engine,
      connectivityMonitor: monitor,
    );
    provider.startListening();
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Save the comic with its English title while MAL remote push returns 503.
    await bookmarks.toggleEntry(
      key: 'ext:kaoru',
      sourceId: 'ext',
      sourceKey: 'kaoru',
      title: 'The Fragrant Flower Blooms with Dignity',
      coverUrl: '',
    );

    // SHOW NOW: local mapping must be present immediately without waiting for network!
    final immediate =
        provider.mappingForTracker('ext:kaoru', TrackerServiceId.mal);
    expect(immediate, isNotNull);
    expect(immediate!.trackerMangaId, 144267);

    // Wait for the failed initial push to hit outbox.
    await malPushCompleter.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(malPatchCalls, 1);
    expect(await engine.pendingExternalPushes(), isNotEmpty);

    // SYNC LATER: when back online, outbox drains and completes the MAL push!
    failMalPush = false;
    connectivity.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(malPatchCalls, 2);
    expect(await engine.pendingExternalPushes(), isEmpty);
  });

  test('auto-track on save shows optimistic pending state while uncached title resolves and retries when back online', () async {
    var offline = true;
    final malMock = MockClient((req) async {
      if (req.url.path == '/v1/oauth2/token') {
        return http.Response(
          jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
          200,
        );
      }
      if (req.url.path == '/v2/users/@me') {
        return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/users/@me/mangalist') {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (offline) {
        return http.Response('Offline', 503);
      }
      if (req.url.path == '/v2/manga') {
        final q = req.url.queryParameters['q'] ?? '';
        if (q == 'Kaoru Hana wa Rin to Saku') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'node': {
                    'id': 144267,
                    'title': 'Kaoru Hana wa Rin to Saku',
                    'alternative_titles': {'en': '', 'synonyms': []},
                    'media_type': 'manga',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/my_list_status') && req.method == 'PATCH') {
        return http.Response('{}', 200);
      }
      return http.Response('{}', 200);
    });

    final aniListMock = MockClient((req) async {
      if (offline) return http.Response('Offline', 503);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final query = body['query'] as String? ?? '';
      if (query.contains('Page')) {
        return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 140475,
                    'idMal': null,
                    'format': 'MANGA',
                    'title': {
                      'english': 'The Fragrant Flower Blooms with Dignity',
                      'romaji': 'Kaoru Hana wa Rin to Saku',
                      'userPreferred': 'Kaoru Hana wa Rin to Saku',
                    },
                    'coverImage': {'large': ''},
                    'synonyms': <String>[],
                  },
                ],
              },
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': {}}), 200);
    });

    final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivity.close);
    final monitor = ConnectivityMonitor(
      streamOverride: connectivity.stream,
      checkOverride: () async => [ConnectivityResult.none],
    );

    final tokenMap = <String, String>{};
    final settings = TrackerSettingsStore();
    await settings.load();
    settings.autoTrackOnSave = true;
    settings.setAutoTrackTracker(TrackerServiceId.mal, true);

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    final provider = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
      malApi: MalTrackerApiClient(client: malMock),
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      ),
      settings: settings,
      connectivityMonitor: monitor,
    );
    provider.startListening();
    addTearDown(provider.dispose);

    expect(
      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id'),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Save via BookmarkProvider.toggle(Manga) while offline.
    await bookmarks.toggle(
      const Manga(
        id: 0,
        title: 'The Fragrant Flower Blooms with Dignity',
        coverUrl: '',
      ),
    );
    final savedKey = Bookmark.keyFor(malId: 0);

    // Immediately visible in pendingAutoTrackServicesFor while offline/queued!
    expect(
      provider.pendingAutoTrackServicesFor(savedKey),
      contains(TrackerServiceId.mal),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(
      provider.isAutoTrackQueuedOffline(savedKey, TrackerServiceId.mal),
      isTrue,
    );
    expect(
      provider.pendingAutoTrackServicesFor(savedKey),
      contains(TrackerServiceId.mal),
    );

    // Come back online -> automatically bridges English->Romaji and links MAL!
    offline = false;
    connectivity.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(
      provider.mappingForTracker(savedKey, TrackerServiceId.mal)?.trackerMangaId,
      144267,
    );
    expect(provider.pendingAutoTrackServicesFor(savedKey), isEmpty);
  });
}
