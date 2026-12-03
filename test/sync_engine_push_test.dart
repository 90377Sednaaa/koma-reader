import 'dart:convert';
import 'dart:io';

import 'package:koma/models/bookmark_progress_event.dart';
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

class _CountingSource extends ChapterSource {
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
  Future<List<Chapter>> chapters(SourceEntry entry) async =>
      [for (final n in numbers) Chapter(id: 'c$n', number: n)];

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

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

const _fixtureSave = 'test/fixtures/anilist/save_entry.json';

void main() {
  late _MemRepo repo;
  late _CountingSource source;
  late List<Duration> sleeps;
  late List<Map<String, dynamic>> mutations;
  late int requests;
  late void Function() fireDebounce;
  late _Clock clock;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    source = _CountingSource();
    sleeps = [];
    mutations = [];
    requests = 0;
    clock = _Clock();
  });

  Future<SyncEngine> buildEngine({
    required http.Client client,
    Map<String, String> tokens = const {'tracker_token_anilist': 't'},
  }) async {
    final settings = TrackerSettingsStore();
    await settings.load();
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
      schedule: (delay, callback) => fireDebounce = callback,
      sleep: (d) async {
        sleeps.add(d);
        clock.now = clock.now.add(d);
      },
    );
  }

  BookmarkProgressEvent ev(String key, double n) => BookmarkProgressEvent(
        key: key,
        sourceId: 'source_beta',
        sourceKey: 's1',
        chapterId: 'c$n',
        chapterLabel: 'Ch. ${n.truncate()}',
        chapterIndex: 0,
        chapterNumber: n,
        at: clock.now,
      );

  TrackerMangaMapping seeded({
    String status = 'CURRENT',
    int pushed = 0,
    int progress = 0,
    int? mediaChapters,
  }) =>
      TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: 30013,
        bookmarkKey: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 's1',
        titleSnapshot: 'One Piece',
        statusRaw: status,
        progress: progress,
        lastPushedProgress: pushed,
        mediaChapters: mediaChapters,
        state: TrackerMappingState.ok,
      );

  http.Response okSave() => http.Response(File(_fixtureSave).readAsStringSync(), 200);

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  test('coalesces a burst into one mutation carrying the highest chapter',
      () async {
    repo.mappings[seeded().documentId] = seeded(pushed: 9);
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        mutations.add(jsonDecode(r.body)['variables']);
        return okSave();
      }),
    );

    await engine.handleProgressEvent('u', ev('mdS1', 11));
    await engine.handleProgressEvent('u', ev('mdS1', 12));

    fireDebounce();
    await settle();

    expect(requests, 1);
    expect(mutations.single['progress'], 12);
  });

  test('drops echoes below known progress without any request', () async {
    repo.mappings[seeded().documentId] = seeded(pushed: 20, progress: 22);
    final engine = await buildEngine(
      client: MockClient((r) async {
        fail('no request expected');
      }),
    );

    await engine.handleProgressEvent('u', ev('mdS1', 5));

    // Guard rejects before any scheduling or network activity.
    expect(requests, 0);
  });

  test('PLANNING auto-bumps to CURRENT on first progress', () async {
    repo.mappings[seeded().documentId] = seeded(status: 'PLANNING');
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        mutations.add(jsonDecode(r.body)['variables']);
        return okSave();
      }),
    );

    await engine.handleProgressEvent('u', ev('mdS1', 3));
    fireDebounce();
    await settle();

    expect(mutations.single['status'], 'CURRENT');
    expect(repo.mappings['anilist:30013']!.statusRaw, 'CURRENT');
  });

  test('invalid token flips the account to reconnectNeeded, no retries',
      () async {
    repo.mappings[seeded().documentId] = seeded(pushed: 1);
    repo.accounts['u/anilist'] = const TrackerAccount(
        trackerId: 'anilist', username: 'u', trackerUserId: 1, avatarUrl: '');
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        return http.Response(
            '{"errors":[{"message":"Invalid token","status":400}]}', 400);
      }),
      tokens: const {'tracker_token_anilist': 'expired'},
    );

    await engine.handleProgressEvent('u', ev('mdS1', 4));
    fireDebounce();
    await settle();

    expect(requests, 1);
    expect(repo.accounts['u/anilist']!.connectionState,
        TrackerConnectionState.reconnectNeeded);
  });

  test('rate limit honors Retry-After then succeeds on retry', () async {
    repo.mappings[seeded().documentId] = seeded(pushed: 1);
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        if (requests == 1) {
          return http.Response('{"errors":[]}', 429,
              headers: {'retry-after': '7'});
        }
        return okSave();
      }),
    );

    await engine.handleProgressEvent('u', ev('mdS1', 6));
    fireDebounce();
    await settle();

    expect(sleeps.any((d) => d == const Duration(seconds: 7)), isTrue);
    expect(repo.mappings['anilist:30013']!.lastPushedProgress, 6);
  });

  test('reaching total chapters completes via verified source list',
      () async {
    repo.mappings[seeded().documentId] =
        seeded(pushed: 11, mediaChapters: 12);
    source.numbers = [10, 11, 12];
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        mutations.add(jsonDecode(r.body)['variables']);
        return okSave();
      }),
    );

    await engine.handleProgressEvent('u', ev('mdS1', 12));
    fireDebounce();
    await settle();

    expect(mutations.single['status'], 'COMPLETED');
  });

  test('unparsable numbers flag the mapping without network', () async {
    repo.mappings[seeded().documentId] = seeded();
    final engine = await buildEngine(
      client: MockClient((r) async {
        fail('no network expected');
      }),
    );

    await engine.handleProgressEvent(
      'u',
      BookmarkProgressEvent(
        key: 'mdS1',
        sourceId: 'source_beta',
        sourceKey: 's1',
        chapterId: 'x',
        chapterLabel: 'Extras',
        chapterIndex: 0,
        chapterNumber: null,
        at: clock.now,
      ),
    );
    await settle();

    expect(repo.mappings['anilist:30013']!.state, TrackerMappingState.error);
  });

  test('pushStatus retries on HTTP 429 honoring Retry-After', () async {
    final mapping = seeded(status: 'CURRENT');
    repo.mappings[mapping.documentId] = mapping;
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        if (requests == 1) {
          return http.Response('{"errors":[]}', 429,
              headers: const {'retry-after': '5'});
        }
        mutations.add(jsonDecode(r.body)['variables']);
        return okSave();
      }),
    );

    await engine.pushStatus(
      uid: 'u',
      mapping: mapping,
      status: TrackerStatus.onHold,
    );

    expect(requests, 2);
    expect(sleeps, contains(const Duration(seconds: 5)));
    expect(mutations.single['status'], 'PAUSED');
    expect(repo.mappings['anilist:30013']!.statusRaw, 'PAUSED');
  });

  test('pushScore sends scoreRaw and persists updated mapping score100',
      () async {
    final mapping = seeded(status: 'CURRENT');
    repo.mappings[mapping.documentId] = mapping;
    final engine = await buildEngine(
      client: MockClient((r) async {
        requests++;
        mutations.add(jsonDecode(r.body)['variables']);
        return okSave();
      }),
    );

    await engine.pushScore(uid: 'u', mapping: mapping, score100: 85);

    expect(requests, 1);
    expect(mutations.single['scoreRaw'], 85);
    expect(repo.mappings['anilist:30013']!.score100, 85.0);
  });
}
