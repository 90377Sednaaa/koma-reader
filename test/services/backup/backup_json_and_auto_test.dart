import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter_record.dart';
import 'package:koma/services/backup/auto_backup_service.dart';
import 'package:koma/services/backup/backup_builder.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_restorer.dart';

Bookmark _bookmark(String key, String title) => Bookmark(
      key: key,
      malId: 0,
      title: title,
      coverUrl: '',
      sourceId: 'source_alpha',
      sourceKey: key,
      chapterCount: 12,
      categories: const ['Action'],
      updatedAt: DateTime(2026, 6, 1),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('KomaBackup JSON round-trips extensionRepos, mutedUpdates, and libraryDisplayPrefs',
      () {
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [_bookmark('wc1', 'Frieren')],
      local: const [],
      readerSeriesModes: const {'wc1': 'rtl'},
      defaultReaderMode: 'rtl',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {'wc1': 11},
      trackerMappings: const [],
      extensionRepos: const ['https://example.com/repo/index.min.json'],
      mutedUpdates: const ['wc1'],
      libraryDisplayPrefs: const {'displayMode': 'list', 'itemsPerRow': 3},
      appVersion: 'koma',
    ));

    final jsonBytes = encodeJsonBackupBytes(backup);
    final decoded = decodeBackupBytes(jsonBytes);
    expect(decoded.komaPayloadJson, isNotNull);

    final restored = komaPayloadFromJson(decoded.komaPayloadJson!);
    expect(restored.saved, hasLength(1));
    expect(restored.extensionRepos, ['https://example.com/repo/index.min.json']);
    expect(restored.mutedUpdates, ['wc1']);
    expect(restored.libraryDisplayPrefs['displayMode'], 'list');
    expect(restored.libraryDisplayPrefs['itemsPerRow'], 3);

    final plan = planRestore(RestoreInput(
      koma: restored,
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.savedWrites, hasLength(1));
    expect(plan.extensionRepos, ['https://example.com/repo/index.min.json']);
    expect(plan.mutedUpdates, [plan.savedWrites.single.key]);
    expect(plan.libraryDisplayPrefs['displayMode'], 'list');
  });

  test('decodeBackupBytes rejects non-Koma JSON objects with BackupFormatException',
      () {
    final bogus = utf8.encode('{"hello": "world"}');
    expect(() => decodeBackupBytes(bogus), throwsA(isA<BackupFormatException>()));
  });

  test('AutoBackupService enforces schedule interval and rotates snapshots beyond maxCopies',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('koma_auto_bk_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final service = AutoBackupService(directoryResolver: () async => tempDir);
    await service.setMaxCopies(2);
    await service.setIntervalHours(24);

    BackupBuildInput makeInput() => BackupBuildInput(
          saved: [_bookmark('wc1', 'Berserk')],
          local: const [],
          readerSeriesModes: const {},
          defaultReaderMode: '',
          readingEvents: const [],
          mangaPreferencesJson: '',
          updateBaselines: const {},
          trackerMappings: const [],
          appVersion: 'koma',
        );

    final t0 = DateTime(2026, 11, 1, 10, 0, 0);
    final first = await service.runIfDue(buildInput: () async => makeInput(), now: t0);
    expect(first, isNotNull);

    // 2 hours later -> not due yet.
    final skipped = await service.runIfDue(
      buildInput: () async => makeInput(),
      now: t0.add(const Duration(hours: 2)),
    );
    expect(skipped, isNull);

    // 25 hours later -> due.
    final second = await service.runIfDue(
      buildInput: () async => makeInput(),
      now: t0.add(const Duration(hours: 25)),
    );
    expect(second, isNotNull);

    // 50 hours later -> due and rotates oldest out so maxCopies == 2 holds.
    final third = await service.runIfDue(
      buildInput: () async => makeInput(),
      now: t0.add(const Duration(hours: 50)),
    );
    expect(third, isNotNull);

    final listed = await service.listBackups();
    expect(listed, hasLength(2));
    expect(listed.first.fileName, third!.fileName);
  });

  test('AutoBackupService supports .tachibk (default) and .json formats plus custom folder',
      () async {
    final customDir = await Directory.systemTemp.createTemp('koma_custom_bk_');
    addTearDown(() {
      if (customDir.existsSync()) customDir.deleteSync(recursive: true);
    });

    final service = AutoBackupService();
    expect(await service.format(), AutoBackupFormat.tachibk);
    await service.setCustomDirectory(customDir.path);
    expect(await service.customDirectory(), customDir.path);

    BackupBuildInput makeInput() => BackupBuildInput(
          saved: [_bookmark('wc1', 'Vagabond')],
          local: const [],
          readerSeriesModes: const {},
          defaultReaderMode: '',
          readingEvents: const [],
          mangaPreferencesJson: '',
          updateBaselines: const {},
          trackerMappings: const [],
          extensionRepos: const ['https://example.com/sample_repo/index.min.json'],
          appVersion: 'koma',
        );

    final tachibkSnap = await service.runIfDue(
      buildInput: () async => makeInput(),
      force: true,
      now: DateTime(2026, 12, 2, 12, 0, 0),
    );
    expect(tachibkSnap, isNotNull);
    expect(tachibkSnap!.fileName.endsWith('.tachibk'), isTrue);
    expect(File(tachibkSnap.path).parent.path, customDir.path);

    // Verify Mihon protobuf field 106 carries extensionRepos even without Koma payload.
    final decoded = decodeBackupBytes(await File(tachibkSnap.path).readAsBytes());
    expect(decoded.mihon.extensionRepos,
        ['https://example.com/sample_repo/index.min.json']);
    final mihonOnlyPlan = planRestore(RestoreInput(
      koma: null,
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(mihonOnlyPlan.extensionRepos,
        ['https://example.com/sample_repo/index.min.json']);

    // Switching to JSON writes a .json snapshot in the same custom folder.
    await service.setFormat(AutoBackupFormat.json);
    final jsonSnap = await service.runIfDue(
      buildInput: () async => makeInput(),
      force: true,
      now: DateTime(2026, 12, 2, 12, 0, 5),
    );
    expect(jsonSnap, isNotNull);
    expect(jsonSnap!.fileName.endsWith('.json'), isTrue);
    expect(await service.listBackups(), hasLength(2));

    await service.setCustomDirectory(null);
    expect(await service.customDirectory(), isNull);
  });

  test('AutoBackupService preserves per-chapter ChapterStore rows in .tachibk',
      () async {
    final dir = await Directory.systemTemp.createTemp('koma_auto_ch_');
    addTearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });
    final service = AutoBackupService(directoryResolver: () async => dir);
    await service.setFormat(AutoBackupFormat.tachibk);

    final bookmark = Bookmark(
      key: 'm_12345:%2Fseries%2Fvagabond',
      title: 'Vagabond',
      sourceId: 'mihon_12345',
      sourceKey: '/series/vagabond',
      updatedAt: DateTime.utc(2026, 12, 2),
    );
    final snap = await service.runIfDue(
      force: true,
      now: DateTime(2026, 12, 2, 12, 0, 0),
      buildInput: () async => BackupBuildInput(
        saved: [bookmark],
        local: const [],
        readerSeriesModes: const {},
        defaultReaderMode: '',
        readingEvents: const [],
        mangaPreferencesJson: '',
        updateBaselines: const {},
        trackerMappings: const [],
        chaptersByKey: {
          bookmark.key: [
            ChapterRecord(
              bookmarkKey: bookmark.key,
              chapterId: '/ch/4',
              name: 'Ch. 4',
              scanlator: 'ScanTeam',
              read: false,
              bookmarked: true,
              lastPageRead: 14,
              sourceOrder: 3,
              number: 4,
              lastReadMs: 1700000000000,
              readDurationMs: 45000,
            ),
          ],
        },
        appVersion: 'koma',
      ),
    );
    expect(snap, isNotNull);
    final decoded = decodeBackupBytes(await File(snap!.path).readAsBytes());
    expect(decoded.mihon.manga, hasLength(1));
    final ch = decoded.mihon.manga.single.chapters.single;
    expect(ch.url, '/ch/4');
    expect(ch.scanlator, 'ScanTeam');
    expect(ch.bookmark, isTrue);
    expect(ch.lastPageRead, 14);
  });

  test('standalone .json backup round-trips ChapterStore rows', () {
    final bookmark = Bookmark(
      key: 'm_12345:%2Fseries%2Fvagabond',
      title: 'Vagabond',
      sourceId: 'mihon_12345',
      sourceKey: '/series/vagabond',
      updatedAt: DateTime.utc(2026, 12, 2),
    );
    final backup = buildKomaBackup(BackupBuildInput(
      saved: [bookmark],
      local: const [],
      readerSeriesModes: const {},
      defaultReaderMode: '',
      readingEvents: const [],
      mangaPreferencesJson: '',
      updateBaselines: const {},
      trackerMappings: const [],
      chaptersByKey: {
        bookmark.key: [
          ChapterRecord(
            bookmarkKey: bookmark.key,
            chapterId: '/ch/9',
            name: 'Ch. 9',
            read: false,
            bookmarked: true,
            lastPageRead: 11,
            sourceOrder: 8,
            readDurationMs: 60000,
          ),
        ],
      },
      appVersion: 'koma',
    ));
    final decoded = decodeBackupBytes(encodeJsonBackupBytes(backup));
    final plan = planRestore(RestoreInput(
      koma: komaPayloadFromJson(decoded.komaPayloadJson!),
      mihon: decoded.mihon,
      currentSaved: const {},
      currentLocal: const {},
      currentMangaPrefsAreDefault: true,
      replace: false,
      appSupportsSchemaVersion: kKomaBackupSchemaVersion,
    ));
    expect(plan.chapters, hasLength(1));
    expect(plan.chapters.single.chapterId, '/ch/9');
    expect(plan.chapters.single.bookmarked, isTrue);
    expect(plan.chapters.single.lastPageRead, 11);
    expect(plan.chapters.single.readDurationMs, 60000);
  });
}
