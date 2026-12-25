import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/kitsu/kitsu_tracker_api.dart';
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
}
