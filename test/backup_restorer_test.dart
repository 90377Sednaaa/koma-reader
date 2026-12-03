// test/backup_restorer_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_restorer.dart';
import 'package:koma/services/backup/backup_sources.dart';

const _kExtNumericId = 123456789012345;
const _kExtSourceId = 'mihon_$_kExtNumericId';
const _kExt2NumericId = 987654321098765;
const _kExt2SourceId = 'mihon_$_kExt2NumericId';
final _kExtKey = '${keyPrefixForSource(_kExtSourceId)}/series/01JABC/one-piece';
const _kInstalledSources = {_kExtSourceId, _kExt2SourceId};

Bookmark _incoming() => Bookmark(
      key: _kExtKey,
      title: 'One Piece',
      coverUrl: 'https://covers.example/x',
      sourceId: _kExtSourceId,
      sourceKey: '/series/01JABC/one-piece',
      lastChapterId: '/chapters/01JC2',
      lastChapterLabel: 'Ch. 1112',
      lastChapterIndex: 0,
      page: 7,
      totalPages: 19,
      chapterCount: 1112,
      completedChapterIds: const ['/chapters/01JC1', '/chapters/01JC2'],
      status: 'reading',
      categories: const ['Reading'],
      updatedAt: DateTime.utc(2026, 10, 23, 12, 0),
    );

Bookmark _existingOlder() => Bookmark(
      key: _kExtKey,
      title: 'One Piece',
      sourceId: _kExtSourceId,
      sourceKey: '/series/01JABC/one-piece',
      lastChapterId: '/chapters/01JC1',
      lastChapterLabel: 'Ch. 1111',
      completedChapterIds: const ['/chapters/01JC1'],
      pinnedChapterId: '/chapters/01JC1',
      pinnedChapterIndex: 4,
      status: '',
      categories: const ['Favorites'],
      updatedAt: DateTime.utc(2025, 10, 20),
    );

MihonBackupManga _mihonManga({
  int source = _kExtNumericId,
  String url = '/series/01JABC/one-piece',
}) =>
    MihonBackupManga(
      source: source,
      url: url,
      title: 'One Piece',
      thumbnailUrl: 'https://covers.example/x',
      viewer: 2,
      chapters: [
        MihonBackupChapter(url: '/chapters/01JC0', name: 'Ch. 1110', read: true),
        MihonBackupChapter(url: '/chapters/01JC1', name: 'Ch. 1111', read: true),
      ],
      categories: const [0],
      historyUrl: '/chapters/01JC1',
      historyLastReadMs: 1763736000000,
    );

void main() {
  test('Mihon-only file builds bookmarks and skips unknown sources', () {
    final plan = planRestore(RestoreInput(
      koma: null,
      mihon: MihonBackup(
        manga: [
          _mihonManga(),
          _mihonManga(source: 999, url: '/x'), // unknown source id
          MihonBackupManga(source: _kExt2NumericId, url: '/manga/abc', title: 'Ext2'),
        ],
        categories: const ['Reading'],
      ),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: _kInstalledSources,
    ));

    expect(plan.savedWrites.length, 2);
    final ext = plan.savedWrites.firstWhere((b) => b.key == _kExtKey);
    expect(ext.sourceId, _kExtSourceId);
    expect(ext.sourceKey, '/series/01JABC/one-piece');
    expect(ext.completedChapterIds,
        containsAll(const ['/chapters/01JC0', '/chapters/01JC1']));
    expect(ext.lastChapterId, '/chapters/01JC1');
    expect(ext.lastChapterLabel, 'Ch. 1111');
    expect(ext.chapterCount, 2);
    expect(ext.categories, ['Reading']);
    expect(plan.readerSeriesModes[_kExtKey], 'rtl'); // from viewer=2
    expect(plan.skippedCount, 1);
    expect(plan.skippedSample.single, contains('unsupported source'));
    expect(plan.wipeFirst, isFalse);
  });

  test('merge unions progress and keeps existing pins and statuses', () {
    final plan = planRestore(RestoreInput(
      koma: null,
      mihon: MihonBackup(manga: [_mihonManga()], categories: const ['Reading']),
      currentSaved: {_kExtKey: _existingOlder()},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: _kInstalledSources,
    ));

    expect(plan.mergedCount, 1);
    expect(plan.addedCount, 0);
    final merged = plan.savedWrites.single;
    expect(merged.completedChapterIds, containsAll(const ['/chapters/01JC1']));
    expect(merged.pinnedChapterId, '/chapters/01JC1'); // existing pin survives
    expect(merged.categories, containsAll(const ['Reading', 'Favorites']));
    // Incoming is newer -> its position wins.
    expect(merged.lastChapterId, '/chapters/01JC1');
    expect(merged.updatedAt, DateTime.fromMillisecondsSinceEpoch(1763736000000));
  });

  test('older incoming never regresses an existing newer position', () {
    final existing = _existingOlder().copyWith(
      lastChapterId: '/chapters/01JC9',
      lastChapterLabel: 'Ch. 1119',
      updatedAt: DateTime.utc(2026, 10, 25),
    );
    final plan = planRestore(RestoreInput(
      koma: null,
      mihon: MihonBackup(manga: [_mihonManga()]),
      currentSaved: {_kExtKey: existing},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: _kInstalledSources,
    ));
    final merged = plan.savedWrites.single;
    expect(merged.lastChapterId, '/chapters/01JC9');
    expect(merged.lastChapterLabel, 'Ch. 1119');
  });

  test('Koma payload full docs win over their Mihon view', () {
    final payload = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 10, 23),
      saved: [_incoming()],
      local: const [],
      readerSeriesModes: {_kExtKey: 'vertical'},
      defaultReaderMode: 'rtl',
      mangaPreferencesJson: '{"types":[],"genres":[]}',
      updateBaselines: {_kExtKey: 12},
      trackerMappings: [
        BackupTrackerMapping(bookmarkKey: _kExtKey, anilistMediaId: 30013),
      ],
    );
    final plan = planRestore(RestoreInput(
      koma: payload,
      mihon: MihonBackup(manga: [_mihonManga()]),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: _kInstalledSources,
    ));
    final ext = plan.savedWrites.single;
    // Payload doc details beat the Mihon-derived view.
    expect(ext.page, 7);
    expect(ext.totalPages, 19);
    expect(ext.chapterCount, 1112);
    expect(ext.status, 'reading');
    expect(plan.readerSeriesModes[_kExtKey], 'vertical'); // payload wins
    expect(plan.defaultReaderMode, 'rtl');
    expect(plan.updateBaselines, {_kExtKey: 12});
    expect(plan.trackerMappings.single.anilistMediaId, 30013);
    expect(plan.mangaPreferencesJson, '{"types":[],"genres":[]}');
  });

  test('legacy payload rows restore without Mihon entries', () {
    final payload = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 10, 23),
      saved: [Bookmark(key: 'mal123', title: 'Legacy', malId: 123)],
    );
    final plan = planRestore(RestoreInput(
      koma: payload,
      mihon: MihonBackup(manga: const []),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.savedWrites.single.key, 'mal123');
  });

  test('payload reader modes survive for legacy keys without Mihon entries', () {
    final payload = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 10, 23),
      saved: [Bookmark(key: 'mal123', title: 'Legacy', malId: 123)],
      readerSeriesModes: {'mal123': 'vertical'},
    );
    final plan = planRestore(RestoreInput(
      koma: payload,
      mihon: MihonBackup(manga: const []),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.savedWrites.single.key, 'mal123');
    expect(plan.readerSeriesModes['mal123'], 'vertical');
  });

  test('replace mode bypasses merge and requests a wipe', () {
    final plan = planRestore(RestoreInput(
      koma: null,
      mihon: MihonBackup(manga: [_mihonManga()]),
      currentSaved: {'other': Bookmark(key: 'other', title: 'Old')},
      currentLocal: {'loc': Bookmark(key: 'loc', title: 'Local')},
      currentMangaPrefsAreDefault: false,
      replace: true,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: _kInstalledSources,
    ));
    expect(plan.wipeFirst, isTrue);
    expect(plan.savedWrites.length, 1); // no merge with 'other'
    expect(plan.localWrites, isEmpty);
    // Prefs only apply on replace or when current are default.
    expect(plan.mangaPreferencesJson, isNull);
  });

  test('newer payload schema reports schemaSkipped', () {
    final payload = KomaBackup(
      schemaVersion: 99,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 10, 23),
      saved: [_incoming()],
    );
    final plan = planRestore(RestoreInput(
      koma: payload,
      mihon: MihonBackup(manga: [_mihonManga()]),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: _kInstalledSources,
    ));
    expect(plan.schemaSkipped, isTrue);
    // Mihon-visible data still restores.
    expect(plan.savedWrites.single.key, _kExtKey);
  });

  test('extension memo rides the plan; schemaSkipped contributes nothing', () {
    const memo = {
      '2499283573021220255:manga:/manga/x': '{"token":"abc"}',
      '2499283573021220255:chapter:/manga/x/ch-1': '{"prev":"img"}',
    };
    final payload = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 11, 7),
      mihonMemo: memo,
    );
    final plan = planRestore(RestoreInput(
      koma: payload,
      mihon: MihonBackup(manga: const []),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.mihonMemo, memo);

    // A payload the app cannot understand contributes NOTHING - memo
    // included - matching every other payload tier.
    final skipped = planRestore(RestoreInput(
      koma: KomaBackup(
        schemaVersion: 99,
        appVersion: 'koma',
        createdAt: DateTime.utc(2026, 11, 7),
        mihonMemo: memo,
      ),
      mihon: MihonBackup(manga: const []),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(skipped.schemaSkipped, isTrue);
    expect(skipped.mihonMemo, isEmpty);
  });

  test('mihon_* extension manga restores directly when installed and routes to unsupported when missing', () {
    const numericId = 123456789012345;
    const extId = 'mihon_$numericId';
    final mihonManga = MihonBackupManga(
      source: numericId,
      url: '/manga/berserk',
      title: 'Berserk',
      thumbnailUrl: 'https://img/berserk.jpg',
      chapters: [
        MihonBackupChapter(
          url: '/chapter/1',
          name: 'Ch. 1',
          read: true,
          lastPageRead: 12,
        ),
      ],
      historyUrl: '/chapter/1',
      historyLastReadMs: 1700000000000,
    );

    // Installed extension: restores directly with deterministic mihon key prefix.
    final installedPlan = planRestore(RestoreInput(
      koma: null,
      mihon: MihonBackup(manga: [mihonManga]),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: const {extId},
    ));
    expect(installedPlan.addedCount, 1);
    expect(installedPlan.unsupportedSourceManga, isEmpty);
    final restored = installedPlan.savedWrites.single;
    expect(restored.sourceId, extId);
    expect(restored.sourceKey, '/manga/berserk');
    expect(restored.key, '${keyPrefixForSource(extId)}/manga/berserk');
    expect(restored.completedChapterIds, ['/chapter/1']);
    expect(restored.page, 12);

    // Uninstalled extension: routes to unsupportedSourceManga.
    final missingPlan = planRestore(RestoreInput(
      koma: null,
      mihon: MihonBackup(manga: [mihonManga]),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: const {'local'},
    ));
    expect(missingPlan.addedCount, 0);
    expect(missingPlan.unsupportedSourceManga, hasLength(1));

    // Full .tachibk encode -> decode -> planRestore round-trip for a mihon_* bookmark.
    final exported = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 12, 2),
      saved: [restored],
    );
    final bytes = encodeBackupFile(exported);
    final decoded = decodeBackupBytes(bytes);
    expect(decoded.mihon.manga, hasLength(1));
    expect(decoded.mihon.manga.single.source, numericId);
    expect(decoded.mihon.manga.single.url, '/manga/berserk');
    final roundTripPlan = planRestore(RestoreInput(
      koma: null, // Simulate importing into a Mihon-only or fresh Koma install
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      installedSourceIds: const {extId},
    ));
    expect(roundTripPlan.savedWrites.single.key, restored.key);
    expect(roundTripPlan.savedWrites.single.sourceId, extId);
    expect(roundTripPlan.savedWrites.single.completedChapterIds, ['/chapter/1']);
  });
}
