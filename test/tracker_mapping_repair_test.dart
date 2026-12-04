// test/tracker_mapping_repair_test.dart
//
// A mapping saved by a pre-canonical-key restore points at a bookmark key the
// library no longer uses. The mapping carries its own source identity, so it
// repairs itself on load - no migration pass, no journal.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/backup/backup_sources.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';

const _extId = 'mihon_12345';
const _sourceKey = '/series/one-piece';

final _canonicalKey = Bookmark.keyFor(
  prefix: keyPrefixForSource(_extId),
  key: _sourceKey,
);
final _legacyKey = '${keyPrefixForSource(_extId)}$_sourceKey';

final _legacyMapping = TrackerMangaMapping(
  tracker: 'anilist',
  trackerMangaId: 30013,
  bookmarkKey: _legacyKey,
  sourceId: _extId,
  sourceKey: _sourceKey,
);

class _MappingRepo implements TrackerRepository {
  // Closed by every test through addTearDown; the lint cannot see that.
  // ignore: close_sinks
  final controller = StreamController<List<TrackerMangaMapping>>.broadcast();
  final saved = <TrackerMangaMapping>[];

  /// What `fetchMappings` (the hydrate pass) returns. Each test seeds this
  /// with the same list it pushes through [controller] so hydrate and the
  /// watch stream cannot race each other into a different final state.
  List<TrackerMangaMapping> initial = const [];

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      controller.stream;

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}

  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
          String uid, String trackerId) async =>
      initial;

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      saved.add(mapping);

  @override
  Future<void> deleteMapping(
      String uid, String trackerId, int trackerMangaId) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a mapping saved under a legacy key repairs itself on load', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MappingRepo();
    final provider = TrackerProvider(uid: 'u', repository: repo);
    addTearDown(provider.dispose);
    addTearDown(repo.controller.close);

    repo.initial = [_legacyMapping];
    provider.startListening();
    // Both hydrate() and the watch stream deliver the legacy mapping; the
    // repair has to be idempotent whichever lands first.
    repo.controller.add([_legacyMapping]);
    await pumpEventQueue();

    expect(provider.mappingFor(_canonicalKey), isNotNull);
    expect(provider.mappingFor(_canonicalKey)!.trackerMangaId, 30013);
    expect(provider.mappingFor(_legacyKey), isNull);
    // And it was written back, so the next launch starts clean.
    expect(repo.saved, isNotEmpty);
    expect(
      repo.saved.every((m) => m.bookmarkKey == _canonicalKey),
      isTrue,
      reason: 'every repair must persist the canonical key',
    );
  });

  test('an already-canonical mapping is never rewritten', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MappingRepo();
    final provider = TrackerProvider(uid: 'u', repository: repo);
    addTearDown(provider.dispose);
    addTearDown(repo.controller.close);

    final canonical = _legacyMapping.copyWith(bookmarkKey: _canonicalKey);
    repo.initial = [canonical];
    provider.startListening();
    repo.controller.add([canonical]);
    await pumpEventQueue();

    expect(provider.mappingFor(_canonicalKey), isNotNull);
    expect(repo.saved, isEmpty);
  });

  test('a mapping without source identity is left untouched', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MappingRepo();
    final provider = TrackerProvider(uid: 'u', repository: repo);
    addTearDown(provider.dispose);
    addTearDown(repo.controller.close);

    const sourceless = TrackerMangaMapping(
      tracker: 'anilist',
      trackerMangaId: 7,
      bookmarkKey: 'mal123',
    );
    repo.initial = const [sourceless];
    provider.startListening();
    repo.controller.add(const [sourceless]);
    await pumpEventQueue();

    expect(provider.mappingFor('mal123'), isNotNull);
    expect(repo.saved, isEmpty);
  });

  test('a key that is merely different is not treated as an artifact', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = _MappingRepo();
    final provider = TrackerProvider(uid: 'u', repository: repo);
    addTearDown(provider.dispose);
    addTearDown(repo.controller.close);

    // The title was moved to another source: the mapping's key is valid for
    // that source, but its stored source ids are stale. Repairing from them
    // would point a working link at a key that does not exist.
    const moved = TrackerMangaMapping(
      tracker: 'anilist',
      trackerMangaId: 42,
      bookmarkKey: 'local:Berserk',
      sourceId: _extId,
      sourceKey: _sourceKey,
    );
    repo.initial = const [moved];
    provider.startListening();
    repo.controller.add(const [moved]);
    await pumpEventQueue();

    expect(provider.mappingFor('local:Berserk'), isNotNull);
    expect(repo.saved, isEmpty);
  });
}
