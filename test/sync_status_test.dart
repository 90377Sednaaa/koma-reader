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

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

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
        return http.Response(
            File('test/fixtures/anilist/library.json').readAsStringSync(),
            200);
      });

  Bookmark bookmarkAt(String key, String label) => Bookmark(
        key: key,
        title: 'Tracked',
        sourceId: 'source_beta',
        sourceKey: 's1',
        lastChapterLabel: label,
        lastChapterIndex: 0,
      );

  TrackerMangaMapping seeded({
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

  test('pushStatus mutates status-only and books the mapping', () async {
    repo.mappings['anilist:30013'] = TrackerMangaMapping(
        tracker: 'anilist', trackerMangaId: 30013, bookmarkKey: 'mdS1',
        sourceId: 'source_beta', sourceKey: 's1', titleSnapshot: 'OP',
        statusRaw: 'PLANNING', state: TrackerMappingState.ok);
    final variables = <Map<String, dynamic>>[];
    final engine = await buildEngine(
      client: MockClient((r) async {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        variables.add(body['variables']);
        return http.Response(
            File('test/fixtures/anilist/save_entry.json')
                .readAsStringSync(), 200);
      }),
    );

    await engine.pushStatus(
      uid: 'u',
      mapping: repo.mappings['anilist:30013']!,
      status: TrackerStatus.reading,
    );

    expect(variables.single['status'], 'CURRENT');
    expect(variables.single.containsKey('progress'), isFalse);
    expect(repo.mappings['anilist:30013']!.statusRaw, 'CURRENT');
    expect(repo.mappings['anilist:30013']!.state, TrackerMappingState.ok);
  });

  test('pushStatus failure lands in mapping error state', () async {
    repo.mappings['anilist:30013'] = TrackerMangaMapping(
        tracker: 'anilist', trackerMangaId: 30013, bookmarkKey: 'mdS1',
        state: TrackerMappingState.ok);
    final engine = await buildEngine(
      client: MockClient((r) async => http.Response('boom', 500)),
    );

    await engine.pushStatus(
      uid: 'u',
      mapping: repo.mappings['anilist:30013']!,
      status: TrackerStatus.dropped,
    );

    expect(repo.mappings['anilist:30013']!.state,
        TrackerMappingState.error);
  });

  test('pull applies adopted status to the live bookmark when enabled',
      () async {
    // Fixture Berserk of Gluttony (98661) is REPEATING at progress 42.
    repo.mappings['anilist:98661'] =
        seeded(mediaId: 98661, bmKey: 'mdBerserk', progress: 42, pushed: 42);
    final applied = <(String, TrackerStatus)>[];
    final engine = await buildEngine(client: libraryMock());
    await engine.pullAndReconcile(
      uid: 'u',
      savedBookmarks: [bookmarkAt('mdBerserk', 'Ch. 42')],
      orderedSources: [source],
      applyPosition: (_) async {},
      applyStatus: (key, s) async => applied.add((key, s)),
      autoImportEntry: (_, _) async {},
    );
    expect(applied, contains(('mdBerserk', TrackerStatus.repeating)));
  });

  test('pull skips applyStatus when syncStatus is off', () async {
    settings.syncStatus = false;
    // same seed as above
    repo.mappings['anilist:98661'] =
        seeded(mediaId: 98661, bmKey: 'mdBerserk', progress: 42, pushed: 42);
    final applied = <(String, TrackerStatus)>[];
    final engine = await buildEngine(client: libraryMock());
    await engine.pullAndReconcile(
      uid: 'u', savedBookmarks: [bookmarkAt('mdBerserk', 'Ch. 42')],
      orderedSources: [source], applyPosition: (_) async {},
      applyStatus: (key, s) async => applied.add((key, s)),
      autoImportEntry: (_, _) async {},
    );
    expect(applied, isEmpty);
  });
}
