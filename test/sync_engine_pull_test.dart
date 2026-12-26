import 'dart:convert';
import 'dart:io';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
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

class _CountingSource extends ChapterSource {
  List<double> numbers = [];
  int chapterFetches = 0;

  // Ids mirror app labels: integral numbers render without a ".0" tail.
  static String _cid(double n) =>
      n == n.truncateToDouble() ? 'c${n.truncate()}' : 'c$n';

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
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chapterFetches++;
    return [for (final n in numbers) Chapter(id: _cid(n), number: n)];
  }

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
  Future<List<String>> pages(Chapter chapter) async => [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

class _MatchableSource extends ChapterSource {
  _MatchableSource(this.id, this.results);

  @override
  final String id;
  final List<SourceEntry> results;

  @override
  String get name => id;
  @override
  String get keyPrefix => id.substring(0, 2);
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
  Future<List<Chapter>> chapters(SourceEntry entry) async => [];

  @override
  Future<List<String>> pages(Chapter chapter) async => [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

const libraryFixturePath = 'test/fixtures/anilist/library.json';

void main() {
  late _MemRepo repo;
  late _CountingSource source;
  late TrackerSettingsStore settings;
  late List<Duration> sleeps;
  late _Clock clock;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    source = _CountingSource();
    settings = TrackerSettingsStore();
    await settings.load();
    sleeps = [];
    clock = _Clock();
  });

  Future<SyncEngine> buildEngine({
    required http.Client client,
    Map<String, String> tokens = const {'tracker_token_anilist': 't'},
  }) async {
    return SyncEngine(
      api: AniListApiClient(
        client: client,
        now: () => clock.now,
        sleep: (d) async {
          sleeps.add(d);
          clock.now = clock.now.add(d);
        },
      ),
      repository: repo,
      tokens: _tokensWith(tokens),
      settings: settings,
      sourceResolver: (_) => source,
      now: () => clock.now,
    );
  }

  MockClient libraryMock() => MockClient((r) async {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        if ((body['query'] as String).contains('Viewer')) {
          return http.Response(
              File('test/fixtures/anilist/viewer.json').readAsStringSync(),
              200);
        }
        return http.Response(File(libraryFixturePath).readAsStringSync(), 200);
      });

  Bookmark bookmarkAt(String key, String label) => Bookmark(
        key: key,
        title: 'Tracked',
        sourceId: 'source_beta',
        sourceKey: 's1',
        lastChapterLabel: label,
        lastChapterIndex: 0,
      );

  TrackerMangaMapping mappingFor({
    required int mediaId,
    required String bmKey,
    int progress = 0,
    int pushed = 0,
    String status = 'CURRENT',
  }) =>
      TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: mediaId,
        bookmarkKey: bmKey,
        sourceId: 'source_beta',
        sourceKey: 's1',
        titleSnapshot: 'T$mediaId',
        progress: progress,
        lastPushedProgress: pushed,
        statusRaw: status,
        state: TrackerMappingState.ok,
      );

  test('adopts a remote advance and applies the resolved position', () async {
    // Fixture: One Piece (30013) is CURRENT at progress 1155.
    repo.mappings['anilist:30013'] =
        mappingFor(mediaId: 30013, bmKey: 'mdS1', progress: 1150, pushed: 1150);
    source.numbers = [1149, 1150, 1155];
    final updates = <TrackerPositionUpdate>[];
    final engine = await buildEngine(client: libraryMock());

    final report = await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdS1', 'Ch. 1150')],
      orderedSources: [source],
      applyPosition: (u) async => updates.add(u),
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    expect(report.updatedCount, greaterThanOrEqualTo(1));
    expect(report.syncedTitles, unorderedEquals(const [
      'One Piece',
      'Berserk of Gluttony',
      'Hikikomari Kyoukai no Mononoke-hime',
    ]));
    expect(report.updatedTitles, ['One Piece']);
    expect(repo.mappings['anilist:30013']!.progress, 1155);
    expect(updates, hasLength(1));
    expect(updates.single.chapterId, 'c1155');
    expect(updates.single.chapterIndex, 2); // exact-number hit
    expect(updates.single.bookmarkKey, 'mdS1');
    expect(repo.accounts['u/anilist'], isNotNull);
    expect(repo.accounts['u/anilist']!.lastSyncSummary!.syncedCount, 3);
  });

  test('dormant mappings refresh cache without touching positions', () async {
    repo.mappings['anilist:98661'] =
        mappingFor(mediaId: 98661, bmKey: 'mdGoneRow', pushed: 42);
    final engine = await buildEngine(client: libraryMock());

    final updates = <TrackerPositionUpdate>[];
    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: const [], // bookmark was unsaved -> dormant
      orderedSources: [source],
      applyPosition: (u) async => updates.add(u),
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    expect(updates, isEmpty);
    expect(source.chapterFetches, 0);
    final refreshed = repo.mappings['anilist:98661']!;
    expect(refreshed.progress, 42); // fixture value carried into cache
    expect(refreshed.state, TrackerMappingState.ok);
  });

  test('mappings whose AniList entry vanished become orphaned', () async {
    repo.mappings['anilist:999999'] =
        mappingFor(mediaId: 999999, bmKey: 'mdVanished');
    final engine = await buildEngine(client: libraryMock());

    final report = await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: const [],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    expect(report.orphanedCount, 1);
    expect(report.orphanedTitles, ['T999999']);
    expect(
        repo.mappings['anilist:999999']!.state, TrackerMappingState.orphaned);
  });

  test('unmatched entries surface; auto-import honors the toggle', () async {
    final wc = _MatchableSource('source_alpha', [
      SourceEntry(
          sourceId: 'source_alpha',
          key: 'wc-one-piece',
          title: 'ONE PIECE!',
          coverUrl: ''),
    ]);
    var imports = 0;

    final engineOff = await buildEngine(client: libraryMock());
    final reportOff = await engineOff.pullAndReconcile(
      uid: 'u',
      savedBookmarks: const [],
      orderedSources: [wc],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async => imports++,
    );
    expect(reportOff.unmatchedCount, 3);
    expect(reportOff.unmatched.first.media.titleUserPreferred, 'One Piece');
    expect(imports, 0);

    settings.autoImportNew = true;
    final engineOn = await buildEngine(client: libraryMock());
    final reportOn = await engineOn.pullAndReconcile(
      uid: 'u',
      savedBookmarks: const [],
      orderedSources: [wc],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async => imports++,
    );
    expect(imports, 1); // only One Piece matches the scripted catalog
    expect(reportOn.unmatchedCount, 3);
  });

  test('syncStatus=false keeps the cached status; true adopts remote',
      () async {
    // Fixture Berserk of Gluttony (98661) is REPEATING.
    repo.mappings['anilist:98661'] =
        mappingFor(mediaId: 98661, bmKey: 'mdBerserk', status: 'PAUSED');

    settings.syncStatus = false;
    await (await buildEngine(client: libraryMock())).pullAndReconcile(
        uid: 'u',
        savedBookmarks: const [],
        orderedSources: [source],
        applyPosition: (_) async {},
        applyStatus: (_, _) async {},
        autoImportEntry: (_, _) async {});
    expect(repo.mappings['anilist:98661']!.statusRaw, 'PAUSED');

    settings.syncStatus = true;
    await (await buildEngine(client: libraryMock())).pullAndReconcile(
        uid: 'u',
        savedBookmarks: const [],
        orderedSources: [source],
        applyPosition: (_) async {},
        applyStatus: (_, _) async {},
        autoImportEntry: (_, _) async {});
    expect(trackerStatusFor(repo.mappings['anilist:98661']!.statusRaw),
        TrackerStatus.repeating); // REPEATING maps to repeating
  });

  test('syncRatings=false keeps the cached score; true adopts remote',
      () async {
    // Fixture One Piece (30013) carries remote score 95.
    repo.mappings['anilist:30013'] =
        mappingFor(mediaId: 30013, bmKey: 'mdOP').copyWith(score100: 80);

    settings.syncRatings = false;
    await (await buildEngine(client: libraryMock())).pullAndReconcile(
        uid: 'u',
        savedBookmarks: const [],
        orderedSources: [source],
        applyPosition: (_) async {},
        applyStatus: (_, _) async {},
        autoImportEntry: (_, _) async {});
    expect(repo.mappings['anilist:30013']!.score100, 80);

    settings.syncRatings = true;
    await (await buildEngine(client: libraryMock())).pullAndReconcile(
        uid: 'u',
        savedBookmarks: const [],
        orderedSources: [source],
        applyPosition: (_) async {},
        applyStatus: (_, _) async {},
        autoImportEntry: (_, _) async {});
    expect(repo.mappings['anilist:30013']!.score100, 95);
  });

  test('invalid token flips reconnectNeeded and rethrows', () async {
    repo.accounts['u/anilist'] = const TrackerAccount(
        trackerId: 'anilist', username: 'u', trackerUserId: 845211,
        avatarUrl: '');
    final engine = await buildEngine(
      client: MockClient((r) async {
        return http.Response(
            '{"errors":[{"message":"Invalid token","status":400}]}', 400);
      }),
      tokens: const {'tracker_token_anilist': 'expired'},
    );

    await expectLater(
      engine.pullAndReconcile(
        uid: 'u',
        savedBookmarks: const [],
        orderedSources: [source],
        applyPosition: (_) async {},
        applyStatus: (_, _) async {},
        autoImportEntry: (_, _) async {},
      ),
      throwsA(isA<AniListAuthException>()),
    );
    expect(repo.accounts['u/anilist']!.connectionState,
        TrackerConnectionState.reconnectNeeded);
  });

  // ------------------------------------------------------------------
  // divergence push-back: local advances AniList never received
  // ------------------------------------------------------------------

  /// Records SaveMediaListEntry variables so tests can assert what the
  /// pull pushed back; every other query follows the library fixture.
  MockClient recordingClient(List<Map<String, dynamic>> saves) =>
      MockClient((r) async {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('Viewer')) {
          return http.Response(
              File('test/fixtures/anilist/viewer.json').readAsStringSync(),
              200);
        }
        if (query.contains('SaveMediaListEntry')) {
          saves.add((body['variables'] as Map<String, dynamic>?) ?? const {});
          return http.Response(
              jsonEncode({
                'data': {
                  'SaveMediaListEntry': {
                    'id': 1,
                    'mediaId': body['variables']?['mediaId'],
                    'status': 'CURRENT',
                    'progress': 0,
                  }
                }
              }),
              200);
        }
        return http.Response(File(libraryFixturePath).readAsStringSync(), 200);
      });

  test('pull pushes back local progress AniList never received', () async {
    // Local read to Ch. 50 while remote+cache+lastPushed all say 42 - a
    // debounced push was lost. The pull must SEND progress 50, not just
    // adopt it into the cache (the monotonic guard would then swallow it
    // forever).
    repo.mappings['anilist:98661'] =
        mappingFor(mediaId: 98661, bmKey: 'mdLocal', progress: 42, pushed: 42);
    final saves = <Map<String, dynamic>>[];
    final engine = await buildEngine(client: recordingClient(saves));

    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdLocal', 'Ch. 50')],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    expect(saves, hasLength(1));
    expect(saves.single['mediaId'], 98661);
    expect(saves.single['progress'], 50);
    expect(repo.mappings['anilist:98661']!.lastPushedProgress, 50);
  });

  test('pull pushes back a local-only status change', () async {
    // User picked On Hold locally while AniList+cache both stayed CURRENT
    // (the status push failed). The pull must send PAUSED and keep the
    // local bookmark's status instead of re-adopting CURRENT onto it.
    repo.mappings['anilist:30013'] = mappingFor(
        mediaId: 30013, bmKey: 'mdS1', progress: 1155, pushed: 1155);
    final saves = <Map<String, dynamic>>[];
    final applied = <(String, TrackerStatus)>[];
    final engine = await buildEngine(client: recordingClient(saves));

    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdS1', 'Ch. 1150').copyWith(status: 'onHold')],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (key, s) async => applied.add((key, s)),
      autoImportEntry: (_, _) async {},
    );

    expect(saves, hasLength(1));
    expect(saves.single['mediaId'], 30013);
    expect(saves.single['status'], 'PAUSED');
    expect(saves.single.containsKey('progress'), isFalse);
    expect(repo.mappings['anilist:30013']!.statusRaw, 'PAUSED');
    expect(applied, isEmpty,
        reason: 'the local choice is authoritative; nothing to re-adopt');
  });

  test('pull never overrides a NEWER remote progress with local', () async {
    // Remote 1155 vs local 50: the remote is ahead, so no push-back fires -
    // the existing adoption path alone handles this mapping.
    repo.mappings['anilist:30013'] = mappingFor(
        mediaId: 30013, bmKey: 'mdS1', progress: 1155, pushed: 1155);
    final saves = <Map<String, dynamic>>[];
    final engine = await buildEngine(client: recordingClient(saves));

    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdS1', 'Ch. 50')],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    expect(saves, isEmpty);
    expect(repo.mappings['anilist:30013']!.progress, 1155);
  });

  test('pull skips redundant Viewer query when account already knows userId',
      () async {
    repo.accounts['u/anilist'] = const TrackerAccount(
      trackerId: 'anilist',
      username: 'KomaReader',
      trackerUserId: 845211,
      avatarUrl: '',
    );
    var viewerCalls = 0;
    var libraryCalls = 0;
    final engine = await buildEngine(
      client: MockClient((r) async {
        final query = (jsonDecode(r.body) as Map<String, dynamic>)['query']
            as String;
        if (query.contains('Viewer')) {
          viewerCalls++;
          return http.Response(
              File('test/fixtures/anilist/viewer.json').readAsStringSync(),
              200);
        }
        libraryCalls++;
        return http.Response(File(libraryFixturePath).readAsStringSync(), 200);
      }),
    );

    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: const [],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    expect(viewerCalls, 0);
    expect(libraryCalls, 1);
  });

  test('pull adopts remote score via applyScore and pushes back local rating changes when syncRatings is ON',
      () async {
    // Seed mapping matching AniList's 95/100 on One Piece (id 30013) and
    // another mapping where bookmark is still 0 (should pull remote 95).
    settings.syncRatings = true;
    repo.mappings['anilist:30013'] = mappingFor(
      mediaId: 30013,
      bmKey: 'mdOP',
      progress: 1155,
      pushed: 1155,
    ).copyWith(score100: 95);

    // Case 1: Local bookmark changed score to 85 (differs from cached 95 & remote 95) -> push back 85!
    final saves = <Map<String, dynamic>>[];
    final appliedScores = <(String, int)>[];
    final engine = await buildEngine(client: recordingClient(saves));

    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdOP', 'Ch. 1155').copyWith(score100: 85)],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      applyScore: (key, s) async => appliedScores.add((key, s)),
      autoImportEntry: (_, _) async {},
    );

    expect(saves, hasLength(1));
    expect(saves.single['mediaId'], 30013);
    expect(saves.single['scoreRaw'], 85);
    expect(repo.mappings['anilist:30013']!.score100, 85.0);
    expect(appliedScores, isEmpty);

    // Case 2: Local bookmark is unrated (0) -> pulls remote 95 via applyScore!
    repo.mappings['anilist:30013'] = mappingFor(
      mediaId: 30013,
      bmKey: 'mdOP',
      progress: 1155,
      pushed: 1155,
    ).copyWith(score100: 0);
    saves.clear();

    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdOP', 'Ch. 1155').copyWith(score100: 0)],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      applyScore: (key, s) async => appliedScores.add((key, s)),
      autoImportEntry: (_, _) async {},
    );

    expect(saves, isEmpty);
    expect(appliedScores, contains(('mdOP', 95)));
    expect(repo.mappings['anilist:30013']!.remoteEntryId, isNotEmpty);
  });

  test('pull fails fast on 429 during divergence pushes without sleeping Retry-After',
      () async {
    repo.mappings['anilist:30013'] = mappingFor(
      mediaId: 30013,
      bmKey: 'mdOP',
      progress: 1155,
      pushed: 1155,
    );
    repo.mappings['anilist:98661'] = mappingFor(
      mediaId: 98661,
      bmKey: 'mdBerserk',
      progress: 10,
      pushed: 10,
    );

    var saveAttempts = 0;
    final client = MockClient((r) async {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      if (query.contains('SaveMediaListEntry')) {
        saveAttempts++;
        return http.Response(
          '{"errors":[]}',
          429,
          headers: const {'retry-after': '60'},
        );
      }
      return http.Response(
        File('test/fixtures/anilist/library.json').readAsStringSync(),
        200,
      );
    });

    final engine = await buildEngine(client: client);

    final report = await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [
        bookmarkAt('mdOP', 'Ch. 1160'),
        bookmarkAt('mdBerserk', 'Ch. 99'),
      ],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (_, _) async {},
      autoImportEntry: (_, _) async {},
    );

    // Must stop pushing after the first 429 and never sleep 60s inside Sync Now.
    expect(saveAttempts, 1);
    expect(sleeps.where((d) => d >= const Duration(seconds: 30)), isEmpty);
    expect(report.syncedCount, 3);
  });
}
