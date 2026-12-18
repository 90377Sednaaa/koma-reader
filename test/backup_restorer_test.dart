// test/backup_restorer_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter_record.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_restorer.dart';
import 'package:koma/services/backup/backup_sources.dart';
import 'package:koma/services/read_event_store.dart';

const _kExtNumericId = 123456789012345;
const _kExtSourceId = 'mihon_$_kExtNumericId';
const _kExt2NumericId = 987654321098765;
const _kExt2SourceId = 'mihon_$_kExt2NumericId';
/// Canonical form - exactly what the app stores for this title. The old tests
/// asserted the raw `'$prefix$sourceKey'` string, which is the bug itself.
final _kExtKey = Bookmark.keyFor(
  prefix: keyPrefixForSource(_kExtSourceId),
  key: '/series/01JABC/one-piece',
);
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
      history: [
        MihonBackupHistory(url: '/chapters/01JC1', lastReadMs: 1763736000000),
      ],
    );

void main() {
  test('Mihon-only file keeps titles from uninstalled sources as stubs', () {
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

    // The uninstalled-source title is KEPT, not dropped.
    expect(plan.savedWrites.length, 3);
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
    expect(plan.skippedCount, 0);
    expect(plan.unsupportedSourceManga, isEmpty);
    expect(plan.stubSources, hasLength(1));
    expect(plan.stubSources.single.sourceId, 999);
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
      history: [
        MihonBackupHistory(url: '/chapter/1', lastReadMs: 1700000000000),
      ],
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
    expect(
      restored.key,
      Bookmark.keyFor(
        prefix: keyPrefixForSource(extId),
        key: '/manga/berserk',
      ),
    );
    expect(restored.completedChapterIds, ['/chapter/1']);
    expect(restored.page, 12);

    // Uninstalled extension: the title is kept and the source is recorded
    // as a stub, so the library can explain what to install.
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
    expect(missingPlan.addedCount, 1);
    expect(missingPlan.unsupportedSourceManga, isEmpty);
    expect(missingPlan.stubSources.single.sourceId, numericId);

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

  group('canonical keys', () {
    // The exact shape that broke: an extension URL with slashes and a percent.
    const slashUrl = 'https://site.example/manga/one-piece?v=1%2F2';

    Bookmark canonicalRow() => Bookmark(
          key: Bookmark.keyFor(
            prefix: keyPrefixForSource(_kExtSourceId),
            key: slashUrl,
          ),
          title: 'One Piece',
          sourceId: _kExtSourceId,
          sourceKey: slashUrl,
          lastChapterId: 'https://site.example/ch/1',
          lastChapterLabel: 'Ch. 1',
          completedChapterIds: const ['https://site.example/ch/1'],
          updatedAt: DateTime.utc(2026, 10, 23),
        );

    test('a Koma round-trip over slash/percent urls restores zero duplicates',
        () {
      final row = canonicalRow();
      final bytes = encodeBackupFile(KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: 'koma',
        createdAt: DateTime.utc(2026, 12, 4),
        saved: [row],
      ));
      final decoded = decodeBackupBytes(bytes);
      final payload = komaPayloadFromJson(decoded.komaPayloadJson!);

      // Restore into a library that already holds this exact title.
      final plan = planRestore(RestoreInput(
        koma: payload,
        mihon: decoded.mihon,
        currentSaved: {row.key: row},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      expect(plan.savedWrites, hasLength(1));
      expect(plan.addedCount, 0);
      expect(plan.mergedCount, 1);
      expect(plan.addedCount + plan.mergedCount, plan.savedWrites.length);
      expect(plan.savedWrites.single.key, row.key);
      // A canonical key never carries a raw path separator.
      expect(plan.savedWrites.single.key.contains('/'), isFalse);
    });

    test('the same Mihon file restored twice stays at one row per title', () {
      final mihon = MihonBackup(
        manga: [_mihonManga()],
        categories: const ['Reading'],
      );
      RestorePlan restore(Map<String, Bookmark> current) => planRestore(
            RestoreInput(
              koma: null,
              mihon: mihon,
              currentSaved: current,
              currentLocal: const {},
              currentMangaPrefsAreDefault: true,
              replace: false,
              appSupportsSchemaVersion: kKomaBackupSchemaVersion,
              installedSourceIds: _kInstalledSources,
            ),
          );

      final first = restore(const {});
      expect(first.addedCount, 1);
      expect(first.savedWrites.single.key, _kExtKey);

      final second = restore({for (final b in first.savedWrites) b.key: b});
      expect(second.savedWrites, hasLength(1));
      expect(second.addedCount, 0);
      expect(second.mergedCount, 1);
      expect(second.savedWrites.single.key, _kExtKey);
    });

    test('a pre-fix unsanitized row folds into its canonical row', () {
      // Exactly what an earlier Koma left on disk: raw prefix + raw url.
      final legacy = Bookmark(
        key: '${keyPrefixForSource(_kExtSourceId)}/series/01JABC/one-piece',
        title: 'One Piece',
        sourceId: _kExtSourceId,
        sourceKey: '/series/01JABC/one-piece',
        completedChapterIds: const ['/chapters/01JC0'],
        updatedAt: DateTime.utc(2026, 10, 20),
      );
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [_mihonManga()]),
        currentSaved: {legacy.key: legacy},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      expect(plan.savedWrites, hasLength(1));
      expect(plan.addedCount, 0);
      expect(plan.mergedCount, 1);
      expect(plan.savedWrites.single.key, _kExtKey);
      // The merge kept the legacy row's progress instead of dropping it.
      expect(
        plan.savedWrites.single.completedChapterIds,
        contains('/chapters/01JC0'),
      );
    });

    test('per-key tiers follow a legacy key onto its canonical row', () {
      final legacyKey =
          '${keyPrefixForSource(_kExtSourceId)}/series/01JABC/one-piece';
      final legacy = Bookmark(
        key: legacyKey,
        title: 'One Piece',
        sourceId: _kExtSourceId,
        sourceKey: '/series/01JABC/one-piece',
        updatedAt: DateTime.utc(2026, 10, 20),
      );
      final plan = planRestore(RestoreInput(
        koma: KomaBackup(
          schemaVersion: kKomaBackupSchemaVersion,
          appVersion: 'koma',
          createdAt: DateTime.utc(2026, 12, 4),
          saved: [legacy],
          readerSeriesModes: {legacyKey: 'vertical'},
          updateBaselines: {legacyKey: 12},
          trackerMappings: [
            BackupTrackerMapping(bookmarkKey: legacyKey, anilistMediaId: 30013),
          ],
        ),
        mihon: MihonBackup(manga: [_mihonManga()]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      expect(plan.savedWrites.single.key, _kExtKey);
      expect(plan.readerSeriesModes[_kExtKey], 'vertical');
      expect(plan.updateBaselines[_kExtKey], 12);
      expect(plan.trackerMappings.single.bookmarkKey, _kExtKey);
      expect(plan.readerSeriesModes.containsKey(legacyKey), isFalse);
    });

    test('lastChapterIndex is the resume POSITION, not the read count', () {
      final manga = MihonBackupManga(
        source: _kExtNumericId,
        url: '/series/sparse',
        title: 'Sparse',
        chapters: [
          MihonBackupChapter(url: '/ch/1', name: 'Ch. 1', read: true),
          MihonBackupChapter(url: '/ch/2', name: 'Ch. 2', read: true),
          MihonBackupChapter(url: '/ch/3', name: 'Ch. 3'),
          MihonBackupChapter(url: '/ch/4', name: 'Ch. 4'),
          MihonBackupChapter(url: '/ch/5', name: 'Ch. 5', read: true),
        ],
        history: [
          MihonBackupHistory(url: '/ch/5', lastReadMs: 1763736000000),
        ],
      );
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [manga]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));
      // Three chapters are read, but the resume point sits at position 4.
      expect(plan.savedWrites.single.completedChapterIds, hasLength(3));
      expect(plan.savedWrites.single.lastChapterIndex, 4);
    });

    test('local titles match the row already on disk', () {
      const localKey = 'local:Berserk';
      final localRow = Bookmark(
        key: localKey,
        title: 'Berserk',
        sourceId: 'local',
        sourceKey: 'Berserk',
        updatedAt: DateTime.utc(2026, 10, 20),
      );
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [
          MihonBackupManga(
            source: kLocalMihonSourceId,
            url: 'Berserk',
            title: 'Berserk',
          ),
        ]),
        currentSaved: {localKey: localRow},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      ));
      expect(plan.savedWrites.single.key, localKey);
      expect(plan.addedCount, 0);
      expect(plan.mergedCount, 1);
    });

    test('duplicate entries in one backup keep added + merged == savedWrites.length',
        () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [
          MihonBackupManga(
            source: _kExtNumericId,
            url: '/series/dup',
            title: 'Dup A',
            chapters: [
              MihonBackupChapter(
                  url: '/ch/1', name: 'Ch. 1', read: true, sourceOrder: 0),
            ],
          ),
          MihonBackupManga(
            source: _kExtNumericId,
            url: '/series/dup',
            title: 'Dup B',
            chapters: [
              MihonBackupChapter(
                  url: '/ch/2', name: 'Ch. 2', read: true, sourceOrder: 1),
            ],
          ),
        ]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));
      expect(plan.savedWrites, hasLength(1));
      expect(plan.addedCount, 1);
      expect(plan.mergedCount, 0);
      expect(plan.addedCount + plan.mergedCount, plan.savedWrites.length);
      expect(
        plan.savedWrites.single.completedChapterIds,
        containsAll(['/ch/1', '/ch/2']),
      );
    });

    test('Mihon favorite == false lands in localWrites instead of savedWrites',
        () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [
          MihonBackupManga(
            source: _kExtNumericId,
            url: '/series/unsaved',
            title: 'Unsaved History',
            favorite: false,
            chapters: [
              MihonBackupChapter(
                url: '/ch/1',
                name: 'Ch. 1',
                read: false,
                lastPageRead: 5,
                sourceOrder: 0,
              ),
            ],
          ),
        ]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));
      expect(plan.savedWrites, isEmpty);
      expect(plan.localWrites, hasLength(1));
      expect(plan.localWrites.single.title, 'Unsaved History');
    });

    test('Mihon BackupTracking (AniList) imports into plan.trackerMappings',
        () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [
          MihonBackupManga(
            source: _kExtNumericId,
            url: '/series/tracked',
            title: 'Tracked Title',
            tracking: [
              MihonBackupTracking(
                syncId: kAniListSyncId,
                libraryId: 99,
                mediaId: 30002,
                title: 'Tracked Title',
              ),
            ],
          ),
        ]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));
      expect(plan.trackerMappings, hasLength(1));
      expect(plan.trackerMappings.single.anilistMediaId, 30002);
      expect(
        plan.trackerMappings.single.bookmarkKey,
        plan.savedWrites.single.key,
      );
    });

    test('groupedMissingSources aggregates one row per missing extension', () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(
          manga: [
            MihonBackupManga(source: 1001, url: '/a', title: 'A'),
            MihonBackupManga(source: 1001, url: '/b', title: 'B'),
            MihonBackupManga(source: 2002, url: '/c', title: 'C'),
          ],
          sources: [
            MihonBackupSource(sourceId: 1001, name: 'MangaDex'),
            MihonBackupSource(sourceId: 2002, name: 'Asura'),
          ],
        ),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: const {},
      ));
      final groups = groupedMissingSources(plan);
      expect(groups, hasLength(2));
      expect(groups[0].name, 'MangaDex');
      expect(groups[0].titleCount, 2);
      expect(groups[1].name, 'Asura');
      expect(groups[1].titleCount, 1);
    });
  });

  test('per-extension settings ride the plan', () {
    final plan = planRestore(RestoreInput(
      koma: KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: 'koma',
        createdAt: DateTime.utc(2026, 12, 4),
        sourcePreferences: const {
          'mihon_8123456': {'mirror': 'https://mirror.example', 'nsfw': false},
        },
      ),
      mihon: MihonBackup(),
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));

    expect(plan.sourcePreferences['mihon_8123456'], {
      'mirror': 'https://mirror.example',
      'nsfw': false,
    });
  });

  group('per-chapter tier', () {
    MihonBackupManga detailed() => MihonBackupManga(
          source: _kExtNumericId,
          url: '/series/detailed',
          title: 'Detailed',
          chapters: [
            MihonBackupChapter(
              url: '/ch/1',
              name: 'Ch. 1',
              read: true,
              lastPageRead: 12,
              sourceOrder: 0,
              scanlator: 'Group A',
              chapterNumber: 1,
            ),
            MihonBackupChapter(
              url: '/ch/2',
              name: 'Ch. 2',
              bookmark: true,
              lastPageRead: 5,
              sourceOrder: 1,
              chapterNumber: 2.5,
            ),
          ],
          history: [
            MihonBackupHistory(
              url: '/ch/1',
              lastReadMs: 1700000000000,
              readDurationMs: 90000,
            ),
            MihonBackupHistory(url: '/ch/2', lastReadMs: 1700000100000),
          ],
        );

    test('the plan carries one row per chapter with its own page', () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [detailed()]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      final owner = plan.savedWrites.single.key;
      expect(plan.chapters, hasLength(2));

      final ch1 = plan.chapters.firstWhere((c) => c.chapterId == '/ch/1');
      expect(ch1.bookmarkKey, owner);
      expect(ch1.read, isTrue);
      expect(ch1.lastPageRead, 12);
      expect(ch1.scanlator, 'Group A');
      expect(ch1.lastReadMs, 1700000000000);
      expect(ch1.readDurationMs, 90000);

      final ch2 = plan.chapters.firstWhere((c) => c.chapterId == '/ch/2');
      expect(ch2.bookmarked, isTrue);
      expect(ch2.number, closeTo(2.5, 0.0001));
      expect(ch2.read, isFalse);
      // Its own page, not the series-level resume page.
      expect(ch2.lastPageRead, 5);
      expect(ch2.lastReadMs, 1700000100000);
    });

    test('history becomes reading-log events', () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [detailed()]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      // Regression: the log used to read only the Koma payload, so a Mihon
      // restore left Reading Stats and Unfold empty.
      expect(plan.readingEvents, hasLength(2));
      expect(
        plan.readingEvents.map((e) => e.chapterId),
        containsAll(['/ch/1', '/ch/2']),
      );
      final owner = plan.savedWrites.single.key;
      expect(plan.readingEvents.every((e) => e.bookmarkKey == owner), isTrue);
    });

    test('a title whose source is missing still keeps its chapters', () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [detailed()]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: const {'local'},
      ));
      // Kept, with chapter rows and reading history intact: a missing
      // extension must not cost the user their data.
      expect(plan.savedWrites, hasLength(1));
      expect(plan.chapters, hasLength(2));
      expect(plan.readingEvents, hasLength(2));
      expect(plan.stubSources.single.sourceId, _kExtNumericId);
    });

    test('a restored title keeps its update strategy and modification time',
        () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(manga: [
          MihonBackupManga(
            source: _kExtNumericId,
            url: '/series/strategy',
            title: 'Strategy',
            updateStrategy: 1,
            lastModifiedMs: 1700000000123,
            history: [
              // A reading timestamp that is OLDER than 106: 106 must win,
              // because it is the row's own modification time.
              MihonBackupHistory(url: '/ch/1', lastReadMs: 1600000000000),
            ],
          ),
        ]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      final row = plan.savedWrites.single;
      expect(row.updateStrategy, 1);
      expect(row.updatedAt.millisecondsSinceEpoch, 1700000000123);
    });

    test('a stub carries the extension name the backup recorded', () {
      final plan = planRestore(RestoreInput(
        koma: null,
        mihon: MihonBackup(
          manga: [
            MihonBackupManga(source: 777, url: '/series/lost', title: 'Lost'),
          ],
          sources: [MihonBackupSource(sourceId: 777, name: 'Example Source')],
        ),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: const {},
      ));
      expect(plan.savedWrites.single.title, 'Lost');
      expect(plan.stubSources.single.sourceId, 777);
      expect(plan.stubSources.single.name, 'Example Source');
    });

    test('per-chapter progress round-trips through a .tachibk', () {
      final bookmark = Bookmark(
        key: Bookmark.keyFor(
          prefix: keyPrefixForSource(_kExtSourceId),
          key: '/series/round',
        ),
        title: 'Round Trip',
        sourceId: _kExtSourceId,
        sourceKey: '/series/round',
        updatedAt: DateTime.utc(2026, 10, 23),
      );
      final rows = [
        ChapterRecord(
          bookmarkKey: bookmark.key,
          chapterId: '/ch/1',
          name: 'Ch. 1',
          number: 1,
          read: true,
          lastPageRead: 17,
          sourceOrder: 0,
          lastReadMs: 1700000000000,
        ),
        ChapterRecord(
          bookmarkKey: bookmark.key,
          chapterId: '/ch/2',
          name: 'Ch. 2',
          number: 2,
          lastPageRead: 4,
          sourceOrder: 1,
          lastReadMs: 1700000100000,
        ),
      ];

      final bytes = encodeBackupFile(
        KomaBackup(
          schemaVersion: kKomaBackupSchemaVersion,
          appVersion: 'koma',
          createdAt: DateTime.utc(2026, 12, 4),
          saved: [bookmark],
        ),
        chaptersByKey: {bookmark.key: rows},
      );
      final decoded = decodeBackupBytes(bytes);
      final plan = planRestore(RestoreInput(
        koma: komaPayloadFromJson(decoded.komaPayloadJson!),
        mihon: decoded.mihon,
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        installedSourceIds: _kInstalledSources,
      ));

      expect(plan.savedWrites.single.key, bookmark.key);
      expect(plan.chapters, hasLength(2));
      final ch1 = plan.chapters.firstWhere((c) => c.chapterId == '/ch/1');
      expect(ch1.lastPageRead, 17, reason: 'page 17 of chapter 1 survives');
      expect(ch1.read, isTrue);
      expect(ch1.name, 'Ch. 1');
      final ch2 = plan.chapters.firstWhere((c) => c.chapterId == '/ch/2');
      expect(ch2.lastPageRead, 4, reason: 'a different page for a different '
          'chapter - the whole point of the per-chapter tier');
      expect(ch2.read, isFalse);
    });
  });

  // ---------------------------------------------------------------------
  // Migration from a Koma build that keyed titles to a source this build no
  // longer runs. That build exports each title twice: once on the Mihon side
  // under the extension id, once in the Koma payload under its own legacy key
  // prefix. Restoring both halves used to duplicate every title (one stub
  // extension row + one unopenable row).
  // ---------------------------------------------------------------------
  group('legacy pre-extension source migration', () {
    const wcNumericId = 2131019126180322627;
    const wcSourceId = 'mihon_2131019126180322627';
    const wcLegacyKey = 'wc01JABC';
    const wcSeriesKey = '/series/01JABC/one-piece';
    final wcKey = Bookmark.keyFor(
      prefix: keyPrefixForSource(wcSourceId),
      key: wcSeriesKey,
    );

    Bookmark legacyWcRow() => Bookmark(
          key: wcLegacyKey,
          title: 'One Piece',
          coverUrl: 'https://covers.example/op',
          sourceId: 'archived',
          sourceKey: '01JABC',
          lastChapterId: '/chapters/01JC2',
          lastChapterLabel: 'Ch. 1112',
          page: 7,
          totalPages: 18,
          chapterCount: 1112,
          completedChapterIds: const ['/chapters/01JC1', '/chapters/01JC2'],
          status: 'reading',
          categories: const ['Favorites'],
          updatedAt: DateTime.utc(2026, 11, 1),
        );

    MihonBackupManga wcMihonManga() => MihonBackupManga(
          source: wcNumericId,
          url: wcSeriesKey,
          title: 'One Piece',
          thumbnailUrl: 'https://covers.example/op',
          chapters: [
            MihonBackupChapter(url: '/chapters/01JC1', name: 'Ch. 1111', read: true),
            MihonBackupChapter(url: '/chapters/01JC2', name: 'Ch. 1112', read: true),
          ],
          history: [
            MihonBackupHistory(url: '/chapters/01JC2', lastReadMs: 1763736000000),
          ],
        );

    test('payload row folds into the extension row - one write, no duplicate',
        () {
      // A library that already went through the old broken restore also has
      // the canonical `mhn…` payload row; all three halves must collapse.
      final canonical = legacyWcRow()
          .withKey(wcKey)
          .copyWith(
            sourceId: wcSourceId,
            sourceKey: wcSeriesKey,
            score100: 85,
            updatedAt: DateTime.utc(2026, 10, 1),
          );
      final payload = KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: '2.15.2',
        createdAt: DateTime.utc(2026, 11, 2),
        saved: [legacyWcRow(), canonical],
        readerSeriesModes: {wcLegacyKey: 'vertical'},
        updateBaselines: {wcLegacyKey: 7},
        trackerMappings: [
          BackupTrackerMapping(bookmarkKey: wcLegacyKey, anilistMediaId: 13),
        ],
        readingEvents: [
          ReadEventEntry(
            timestamp: DateTime.utc(2026, 10, 30),
            bookmarkKey: wcLegacyKey,
            chapterId: '/chapters/01JC1',
          ),
        ],
      );

      final plan = planRestore(RestoreInput(
        koma: payload,
        mihon: MihonBackup(manga: [wcMihonManga()]),
        currentSaved: const {},
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
        // The extension that opens this title is installed here.
        installedSourceIds: const {wcSourceId},
      ));

      expect(plan.savedWrites, hasLength(1), reason: 'no duplicate library row');
      final row = plan.savedWrites.single;
      expect(row.key, wcKey);
      expect(row.sourceId, wcSourceId);
      expect(row.sourceKey, wcSeriesKey);
      // Payload-only data survived the identity move.
      expect(row.page, 7);
      expect(row.status, 'reading');
      expect(row.score100, 85);
      expect(row.categories, contains('Favorites'));
      expect(row.lastChapterLabel, 'Ch. 1112');
      // Read state from both halves is unioned.
      expect(
        row.completedChapterIds,
        containsAll(const ['/chapters/01JC1', '/chapters/01JC2']),
      );
      // Every keyed tier follows the row.
      expect(plan.readerSeriesModes[wcKey], 'vertical');
      expect(plan.updateBaselines, {wcKey: 7});
      expect(plan.trackerMappings.single.bookmarkKey, wcKey);
      expect(plan.readingEvents.first.bookmarkKey, wcKey);
      expect(plan.stubSources, isEmpty);
      expect(plan.skippedCount, 0);
    });

    test('payload-only legacy row is re-homed and remembers its extension',
        () {
      // A Koma `.json` export has no Mihon side at all.
      final payload = KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: '2.15.2',
        createdAt: DateTime.utc(2026, 11, 2),
        saved: [legacyWcRow()],
        local: [
          Bookmark(
            key: 'mkberserk',
            title: 'Berserk',
            sourceId: 'archived',
            sourceKey: 'berserk',
            lastChapterId: 'https://legacy.example/manga/berserk/c1',
            updatedAt: DateTime.utc(2026, 11, 1),
          ),
        ],
        readerSeriesModes: {wcLegacyKey: 'vertical'},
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

      final row = plan.savedWrites.single;
      expect(row.sourceId, wcSourceId);
      expect(row.sourceKey, wcSeriesKey);
      expect(row.key, wcKey);
      expect(plan.readerSeriesModes[wcKey], 'vertical');
      // The library can name the extension the title now needs - here only by
      // its id, because a payload-only backup never recorded a display name.
      expect(plan.stubSources, hasLength(1));
      expect(plan.stubSources.single.sourceId, wcNumericId);
      expect(plan.stubSources.single.name, isEmpty);

      // Unsaved progress follows the same route.
      const mkNumericId = 3170561626848540385;
      const mkSourceId = 'mihon_3170561626848540385';
      final local = plan.localWrites.single;
      expect(local.sourceId, mkSourceId);
      expect(local.sourceKey, '/manga/berserk');
      // Unsaved chapter ids follow the row, or the reader cannot resolve them.
      expect(local.lastChapterId, '/manga/berserk/c1');
      expect(
        local.key,
        Bookmark.keyFor(
          prefix: keyPrefixForSource(mkSourceId),
          key: '/manga/berserk',
        ),
      );
      expect(legacyIdentityForMihonId(mkNumericId)?.keyPrefix, 'mk');
    });

    test(
        'merge restore keeps unmentioned legacy-keyed titles and only drops obsolete keys that are rewritten',
        () {
      const sourceId = 'mihon_12345';
      final legacyA = Bookmark(
        key: '${keyPrefixForSource(sourceId)}/manga/alpha',
        title: 'Alpha',
        sourceId: sourceId,
        sourceKey: '/manga/alpha',
        updatedAt: DateTime.utc(2026, 11, 1),
      );
      final legacyB = Bookmark(
        key: '${keyPrefixForSource(sourceId)}/manga/beta',
        title: 'Beta',
        sourceId: sourceId,
        sourceKey: '/manga/beta',
        updatedAt: DateTime.utc(2026, 11, 1),
      );
      final canonicalB = Bookmark(
        key: canonicalBookmarkKey(legacyB),
        title: 'Beta Updated',
        sourceId: sourceId,
        sourceKey: '/manga/beta',
        updatedAt: DateTime.utc(2026, 11, 2),
      );

      final plan = planRestore(RestoreInput(
        koma: KomaBackup(
          schemaVersion: kKomaBackupSchemaVersion,
          appVersion: '1.0.13',
          createdAt: DateTime.utc(2026, 11, 2),
          saved: [canonicalB],
          local: const [],
        ),
        mihon: MihonBackup(manga: const []),
        currentSaved: {
          legacyA.key: legacyA,
          legacyB.key: legacyB,
        },
        currentLocal: const {},
        currentMangaPrefsAreDefault: true,
        replace: false,
        appSupportsSchemaVersion: kKomaBackupSchemaVersion,
      ));

      expect(plan.savedWrites.map((b) => b.key), [canonicalB.key]);
      expect(plan.obsoleteKeys, [legacyB.key]);
      expect(plan.obsoleteKeys, isNot(contains(legacyA.key)));
    });
  });
}
