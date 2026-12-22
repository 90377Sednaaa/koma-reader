import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark_progress_event.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/sync/sync_engine.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SavedCall {
  const _SavedCall({
    required this.mediaId,
    this.progress,
    this.status,
    this.scoreRaw,
  });

  final int mediaId;
  final int? progress;
  final TrackerStatus? status;
  final int? scoreRaw;
}

class _FakeAniListApi extends AniListApiClient {
  _FakeAniListApi({this.offline = false});

  bool offline;
  final List<_SavedCall> saved = [];

  @override
  Future<void> saveEntry({
    required String accessToken,
    required int mediaId,
    int? progress,
    TrackerStatus? status,
    int? scoreRaw,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? isPrivate,
  }) async {
    if (offline) {
      throw const SocketException('offline');
    }
    saved.add(_SavedCall(
      mediaId: mediaId,
      progress: progress,
      status: status,
      scoreRaw: scoreRaw,
    ));
  }
}

TrackerMangaMapping _mapping({
  required String key,
  required int mediaId,
  int progress = 1,
}) =>
    TrackerMangaMapping(
      tracker: SyncEngine.trackerId,
      trackerMangaId: mediaId,
      bookmarkKey: key,
      sourceId: 'mihon_1',
      sourceKey: key,
      titleSnapshot: 'Title $mediaId',
      coverUrl: '',
      statusRaw: 'CURRENT',
      progress: progress,
      lastPushedProgress: progress,
      score100: 0,
      state: TrackerMappingState.ok,
      errorMessage: '',
    );

void main() {
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('offline progress, status, and score updates survive SyncEngine restart and flush in order',
      () async {
    final tmp = await Directory.systemTemp.createTemp('koma_sync_outbox_');
    addTearDown(() => tmp.delete(recursive: true));
    final dbPath = p.join(tmp.path, 'outbox.db');

    final db = KomaDatabase(factory: databaseFactoryFfi, pathOverride: dbPath);
    addTearDown(() => db.close());
    final repo = LocalTrackerRepository(db: db);
    final tokens = TrackerTokenStore(
      read: (_) async => 'token_123',
      write: (_, _) async {},
      delete: (_) async {},
    );
    final settings = TrackerSettingsStore();

    final mapA = _mapping(key: 'mihon_1:a', mediaId: 101, progress: 5);
    final mapB = _mapping(key: 'mihon_1:b', mediaId: 202, progress: 2);
    await repo.saveMapping('local', mapA);
    await repo.saveMapping('local', mapB);

    var clockMs = 1000;
    DateTime tick() => DateTime.fromMillisecondsSinceEpoch(clockMs += 1000);

    // 1. Go offline and make progress, status, and score updates.
    final offlineApi = _FakeAniListApi(offline: true);
    final engine1 = SyncEngine(
      api: offlineApi,
      repository: repo,
      tokens: tokens,
      settings: settings,
      outboxDb: db,
      now: tick,
      schedule: (_, _) {}, // simulate app killed before debounce fires
      sleep: (_) async {},
      maxAttemptsPerPush: 1,
    );

    await engine1.handleProgressEvent(
      'local',
      BookmarkProgressEvent(
        key: 'mihon_1:a',
        sourceId: 'mihon_1',
        sourceKey: 'a',
        chapterId: 'ch_12',
        chapterIndex: 11,
        chapterNumber: 12,
        chapterLabel: 'Ch. 12',
        at: DateTime.utc(2026, 2, 1),
      ),
    );
    await engine1.pushStatus(
      uid: 'local',
      mapping: mapA,
      status: TrackerStatus.completed,
    );
    await engine1.pushScore(
      uid: 'local',
      mapping: mapB,
      score100: 85,
    );

    expect(offlineApi.saved, isEmpty);
    expect(engine1.pendingOutboxCount, 2);
    engine1.dispose();

    // 2. Recreate SyncEngine (simulated app restart) while back online.
    final onlineApi = _FakeAniListApi(offline: false);
    final engine2 = SyncEngine(
      api: onlineApi,
      repository: repo,
      tokens: tokens,
      settings: settings,
      outboxDb: db,
      now: tick,
      sleep: (_) async {},
      maxAttemptsPerPush: 1,
    );
    addTearDown(engine2.dispose);

    await engine2.flushOutbox(uid: 'local');

    // Queued pushes flushed in FIFO order (mapA first, then mapB) and outbox emptied.
    expect(onlineApi.saved.length, 2);
    expect(onlineApi.saved[0].mediaId, 101);
    expect(onlineApi.saved[0].progress, 12);
    expect(onlineApi.saved[0].status, TrackerStatus.completed);

    expect(onlineApi.saved[1].mediaId, 202);
    expect(onlineApi.saved[1].scoreRaw, 85);
    expect(engine2.pendingOutboxCount, 0);

    // A second flush is a no-op.
    await engine2.flushOutbox(uid: 'local');
    expect(onlineApi.saved.length, 2);
  });

  test('TrackerProvider drains outbox automatically on reconnect and clears on disconnect',
      () async {
    final tmp = await Directory.systemTemp.createTemp('koma_sync_reconn_');
    addTearDown(() => tmp.delete(recursive: true));
    final dbPath = p.join(tmp.path, 'reconn.db');

    final db = KomaDatabase(factory: databaseFactoryFfi, pathOverride: dbPath);
    addTearDown(() => db.close());
    final repo = LocalTrackerRepository(db: db);
    final tokens = TrackerTokenStore(
      read: (_) async => 'token_abc',
      write: (_, _) async {},
      delete: (_) async {},
    );
    final settings = TrackerSettingsStore();
    await repo.saveAccount(
      'local',
      TrackerAccount(
        trackerId: SyncEngine.trackerId,
        trackerUserId: 1,
        username: 'reader',
        avatarUrl: '',
        connectionState: TrackerConnectionState.connected,
      ),
    );
    final map = _mapping(key: 'mihon_1:solo', mediaId: 303, progress: 1);
    await repo.saveMapping('local', map);

    final api = _FakeAniListApi(offline: true);
    final engine = SyncEngine(
      api: api,
      repository: repo,
      tokens: tokens,
      settings: settings,
      outboxDb: db,
      sleep: (_) async {},
      maxAttemptsPerPush: 1,
    );

    // Push while offline -> queued in outbox.
    await engine.pushScore(uid: 'local', mapping: map, score100: 90);
    expect(engine.pendingOutboxCount, 1);

    final connCtrl = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connCtrl.close);
    final monitor = ConnectivityMonitor(streamOverride: connCtrl.stream);
    addTearDown(monitor.dispose);

    final provider = TrackerProvider(
      uid: 'local',
      api: api,
      repository: repo,
      tokenStore: tokens,
      settings: settings,
      engine: engine,
      connectivityMonitor: monitor,
    );
    addTearDown(provider.dispose);

    provider.startListening();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Still offline -> emit none, then come back online with Wi-Fi.
    connCtrl.add([ConnectivityResult.none]);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    api.offline = false;
    connCtrl.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(api.saved.length, 1);
    expect(api.saved.single.mediaId, 303);
    expect(api.saved.single.scoreRaw, 90);
    expect(engine.pendingOutboxCount, 0);

    // Queue another offline push and verify disconnect clears the outbox.
    api.offline = true;
    await engine.pushStatus(
      uid: 'local',
      mapping: map,
      status: TrackerStatus.onHold,
    );
    expect(engine.pendingOutboxCount, 1);
    await provider.disconnect();
    expect(engine.pendingOutboxCount, 0);
  });
}
