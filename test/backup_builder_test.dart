// test/backup_builder_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_restorer.dart';
import 'package:koma/services/backup/backup_sources.dart';

const _kExtNumericId = 123456789012345;
const _kExtSourceId = 'mihon_$_kExtNumericId';
final _kExtKey = '${keyPrefixForSource(_kExtSourceId)}/series/01JABC/one-piece';

Bookmark _extBookmark() => Bookmark(
      key: _kExtKey,
      title: 'One Piece!',
      coverUrl: 'https://covers.example/x',
      sourceId: _kExtSourceId,
      sourceKey: '/series/01JABC/one-piece',
      lastChapterId: '/chapters/01JC1',
      lastChapterLabel: 'Ch. 1111',
      page: 4,
      totalPages: 19,
      chapterCount: 1111,
      completedChapterIds: const ['/chapters/01JC1', '/chapters/01JC0'],
      status: 'reading',
      categories: const ['Reading'],
      updatedAt: DateTime.utc(2026, 10, 23, 12, 0),
    );

void main() {
  test('builder emits Mihon entries only for source-scoped bookmarks', () {
    final legacy = Bookmark(key: 'mal123', title: 'Legacy', malId: 123);
    final keyless = Bookmark(key: 'extX', title: 'NoKey', sourceId: _kExtSourceId, sourceKey: '');
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [_extBookmark(), legacy, keyless],
      local: const [],
      readerSeriesModes: {_kExtKey: 'vertical'},
      defaultReaderMode: 'ltr',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: {_kExtKey: 12},
      trackerMappings: [
        BackupTrackerMapping(bookmarkKey: _kExtKey, anilistMediaId: 30013),
      ],
      appVersion: 'koma',
    ));

    expect(backup.saved.length, 3);
    final mihon = toMihonBackup(backup);
    expect(mihon.manga.length, 1); // legacy + keyless ride the payload only
    final m = mihon.manga.single;
    expect(m.source, _kExtNumericId);
    expect(m.url, '/series/01JABC/one-piece');
    expect(m.title, 'One Piece!');
    expect(m.thumbnailUrl, 'https://covers.example/x');
    expect(m.viewer, 4);
    expect(m.categories, [0]);
    expect(mihon.categories, ['Reading']);
    expect(mihon.sources.single.sourceId, _kExtNumericId);
    expect(m.tracking.single.syncId, kAniListSyncId);
    expect(m.tracking.single.mediaId, 30013);
    // Completed chapters read=true; the whole list is emitted.
    final readFlags = {for (final c in m.chapters) c.url: c.read};
    expect(readFlags['/chapters/01JC1'], isTrue);
    expect(readFlags['/chapters/01JC0'], isTrue);
    // History points at the last-read chapter with its page on it.
    expect(m.historyUrl, '/chapters/01JC1');
    final historyChapter = m.chapters.firstWhere((c) => c.url == '/chapters/01JC1');
    expect(historyChapter.lastPageRead, 4);
    expect(historyChapter.name, 'Ch. 1111');
  });

  test('encoded file decodes back with the Koma payload intact', () {
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [_extBookmark()],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      appVersion: 'koma',
    ));
    final bytes = encodeBackupFile(backup);
    // gzip magic
    expect(bytes[0], 0x1f);
    expect(bytes[1], 0x8b);
    final decoded = decodeBackupBytes(bytes);
    expect(decoded.komaPayloadJson, isNotNull);
    final payload = komaPayloadFromJson(decoded.komaPayloadJson!);
    expect(payload.saved.single.key, _kExtKey);
    expect(payload.saved.single.status, 'reading');
    expect(payload.schemaVersion, kKomaBackupSchemaVersion);
  });

  test('multi-tracker mappings round-trip across Mihon sync IDs and Koma payload', () {
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [_extBookmark()],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: [
        BackupTrackerMapping(bookmarkKey: _kExtKey, tracker: 'anilist', remoteId: 30013),
        BackupTrackerMapping(bookmarkKey: _kExtKey, tracker: 'mal', remoteId: 13),
        BackupTrackerMapping(
          bookmarkKey: _kExtKey,
          tracker: 'kitsu',
          remoteId: 38,
          remoteEntryId: 'le_9',
        ),
        BackupTrackerMapping(
          bookmarkKey: _kExtKey,
          tracker: 'mangaupdates',
          remoteId: 319,
          remoteEntryId: 'exists',
        ),
      ],
      appVersion: 'koma',
    ));

    final mihon = toMihonBackup(backup);
    expect(
      mihon.manga.single.tracking.map((t) => (t.syncId, t.mediaId)),
      [
        (kAniListSyncId, 30013),
        (kMalSyncId, 13),
        (kKitsuSyncId, 38),
        (kMangaUpdatesSyncId, 319),
      ],
    );

    final decoded = decodeBackupBytes(encodeBackupFile(backup));
    final plan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(decoded.komaPayloadJson!),
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: const {_kExtSourceId},
    ));
    expect(plan.trackerMappings, hasLength(4));
    final byTracker = {for (final m in plan.trackerMappings) m.tracker: m};
    expect(byTracker['anilist']?.remoteId, 30013);
    expect(byTracker['mal']?.remoteId, 13);
    expect(byTracker['kitsu']?.remoteId, 38);
    expect(byTracker['kitsu']?.remoteEntryId, 'le_9');
    expect(byTracker['mangaupdates']?.remoteId, 319);
    expect(byTracker['mangaupdates']?.remoteEntryId, 'exists');
  });

  test('an override-less title exports viewer 0 and restores no override', () {
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [_extBookmark()],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: 'ltr',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      appVersion: 'koma',
    ));

    final decoded = decodeBackupBytes(encodeBackupFile(backup));
    expect(decoded.mihon.manga.single.viewer, 0,
        reason: '0 = unspecified, so Mihon keeps its own global default');

    final plan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(decoded.komaPayloadJson!),
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.readerSeriesModes, isEmpty,
        reason: 'a Koma-to-Koma restore must not fabricate an override');
  });

  test('extension memo survives the full tachibk round trip both ways', () {
    const memo = {
      '2499283573021220255:manga:/manga/x': '{"token":"abc"}',
      '2499283573021220255:chapter:/manga/x/ch-1': '{"prev":"img"}',
    };

    // Forward: seeded store content -> build -> encode -> decode -> plan.
    final backup = buildKomaBackup(BackupBuildInput(
      saved: const [],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      mihonMemo: memo,
      appVersion: 'koma',
    ));
    final decoded = decodeBackupBytes(encodeBackupFile(backup));
    final plan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(decoded.komaPayloadJson!),
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.mihonMemo, memo);

    // Backward: a payload WITHOUT mihonMemo (an older build's backup)
    // restores with an empty map - nothing fabricates memo state.
    final legacyBytes = encodeBackupFile(buildKomaBackup(BackupBuildInput(
      saved: const [],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      appVersion: 'koma',
    )));
    final legacyDecoded = decodeBackupBytes(legacyBytes);
    final legacyPlan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(legacyDecoded.komaPayloadJson!),
      mihon: legacyDecoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(legacyPlan.mihonMemo, isEmpty);
  });

  test('update strategy and modification time survive export -> restore', () {
    final bookmark = Bookmark(
      key: _kExtKey,
      title: 'One Piece!',
      sourceId: _kExtSourceId,
      sourceKey: '/series/01JABC/one-piece',
      updateStrategy: 1,
      updatedAt: DateTime.utc(2026, 10, 23, 12, 0),
    );
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [bookmark],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: 'ltr',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      appVersion: 'koma',
    ));

    final manga = toMihonBackup(backup).manga.single;
    expect(manga.updateStrategy, 1);
    expect(
      manga.lastModifiedMs,
      DateTime.utc(2026, 10, 23, 12, 0).millisecondsSinceEpoch,
    );

    // And back again, through the real encoder.
    final decoded = decodeBackupBytes(
      encodeBackupFile(backup),
    );
    final plan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(decoded.komaPayloadJson!),
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.savedWrites.single.updateStrategy, 1);
    expect(
      plan.savedWrites.single.updatedAt,
      DateTime.utc(2026, 10, 23, 12, 0),
    );
  });

  test('per-extension settings survive a real .tachibk round trip', () {
    final backup = buildKomaBackup(BackupBuildInput(
      saved: const [],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: 'ltr',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      sourcePreferences: const {
        _kExtSourceId: {
          'enable_flags': true,
          'page_limit': 25,
          'blocked_genres': ['horror'],
        },
      },
      appVersion: 'koma',
    ));

    final decoded = decodeBackupBytes(encodeBackupFile(backup));
    final plan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(decoded.komaPayloadJson!),
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));

    final prefs = plan.sourcePreferences[_kExtSourceId]!;
    expect(prefs['enable_flags'], isTrue);
    expect(prefs['page_limit'], 25);
    expect(prefs['blocked_genres'], ['horror']);
  });
}
