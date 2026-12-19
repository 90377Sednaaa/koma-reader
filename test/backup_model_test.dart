// test/backup_model_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/backup/backup_model.dart';

void main() {
  test('payload JSON round-trips every tier losslessly', () {
    final saved = Bookmark(
      key: 'wc01JABC',
      title: 'One Piece',
      coverUrl: 'https://source_alpha.com/covers/x',
      sourceId: 'source_alpha',
      sourceKey: '01JABC',
      lastChapterId: '/chapters/01JC1',
      lastChapterLabel: 'Ch. 1111',
      lastChapterIndex: 5,
      page: 4,
      totalPages: 19,
      chapterCount: 1111,
      completedChapterIds: const ['/chapters/01JC1', '/chapters/01JC0'],
      pinnedChapterId: '/chapters/01JC1',
      pinnedChapterIndex: 5,
      status: 'reading',
      categories: const ['Reading'],
      updatedAt: DateTime.utc(2026, 10, 23, 12, 0),
    );
    final local = Bookmark(
      key: 'mdabc-def',
      title: 'Local Only',
      sourceId: 'source_beta',
      sourceKey: 'abc-def',
      lastChapterId: 'chap-uuid-1',
      updatedAt: DateTime.utc(2026, 10, 22),
    );
    final legacy = Bookmark(key: 'mal123', title: 'Legacy', malId: 123);
    final backup = KomaBackup(
      schemaVersion: 1,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 10, 23, 13, 0),
      saved: [saved, legacy],
      local: [local],
      readerSeriesModes: {'wc01JABC': 'vertical'},
      defaultReaderMode: 'ltr',
      readingEvents: const [],
      mangaPreferencesJson: '{"types":["webtoon"],"genres":[]}',
      updateBaselines: {'wc01JABC': 12},
      trackerMappings: [
        BackupTrackerMapping(bookmarkKey: 'wc01JABC', anilistMediaId: 30013),
      ],
    );

    final json = komaPayloadToJson(backup);
    final back = komaPayloadFromJson(json);

    expect(back.schemaVersion, 1);
    expect(back.appVersion, 'koma');
    expect(back.saved.length, 2);
    final savedBack = back.saved.firstWhere((b) => b.key == 'wc01JABC');
    expect(savedBack.completedChapterIds, saved.completedChapterIds);
    expect(savedBack.pinnedChapterId, '/chapters/01JC1');
    expect(savedBack.status, 'reading');
    expect(savedBack.categories, ['Reading']);
    expect(savedBack.updatedAt, saved.updatedAt);
    expect(back.saved.any((b) => b.key == 'mal123'), isTrue);
    expect(back.local.single.key, 'mdabc-def');
    expect(back.readerSeriesModes, {'wc01JABC': 'vertical'});
    expect(back.defaultReaderMode, 'ltr');
    expect(back.mangaPreferencesJson, '{"types":["webtoon"],"genres":[]}');
    expect(back.updateBaselines, {'wc01JABC': 12});
    expect(back.trackerMappings.single.anilistMediaId, 30013);
  });

  test('payload JSON tolerates missing keys and corrupt rows', () {
    const json =
        '{"schemaVersion":1,"appVersion":"koma","createdAtMs":1,"saved":[{"key":"k1","title":"ok"}],"local":[42,{}]}';
    final back = komaPayloadFromJson(json);
    expect(back.saved.single.title, 'ok');
    expect(back.local, isEmpty);
    expect(back.readerSeriesModes, isEmpty);
    expect(back.mangaPreferencesJson, '');
    expect(back.mihonMemo, isEmpty);
  });

  test('mihonMemo round-trips through the payload', () {
    const memo = {
      '2499283573021220255:manga:/manga/x': '{"token":"abc"}',
      '2499283573021220255:chapter:/manga/x/ch-1': '{"prev":"img"}',
    };
    final backup = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 11, 7),
      mihonMemo: memo,
    );

    final json = komaPayloadToJson(backup);
    final back = komaPayloadFromJson(json);

    expect(back.mihonMemo, memo);
  });

  test('an empty mihonMemo leaves the payload key absent entirely', () {
    final json = komaPayloadToJson(KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 11, 7),
    ));
    expect(json.contains('mihonMemo'), isFalse,
        reason: 'older readers must see an unchanged payload shape');
    expect(komaPayloadFromJson(json).mihonMemo, isEmpty);
  });

  test('a payload without mihonMemo parses to an empty map (older backups)',
      () {
    const json =
        '{"schemaVersion":1,"appVersion":"koma","createdAtMs":1,"baselines":{"k":3}}';
    final back = komaPayloadFromJson(json);
    expect(back.updateBaselines, {'k': 3});
    expect(back.mihonMemo, isEmpty);
  });

  test('mihonMemo rows with non-String values are skipped, never fatal', () {
    const json =
        '{"schemaVersion":1,"createdAtMs":1,'
        '"mihonMemo":{"good:manga:/a":"{\\"v\\":1}","bad:manga:/b":42}}';
    final back = komaPayloadFromJson(json);
    expect(back.mihonMemo, {'good:manga:/a': '{"v":1}'});
  });

  test('payload JSON skips non-String keys and coerces stringified scalars', () {
    // A row whose key is not a String is skipped, never fatal.
    const corruptLocal =
        '{"schemaVersion":1,"appVersion":"koma","createdAtMs":1,'
        '"local":[{"key":42},{"key":"ok1","title":"kept"}]}';
    final localBack = komaPayloadFromJson(corruptLocal);
    expect(localBack.local.single.key, 'ok1');
    expect(localBack.local.single.title, 'kept');

    // A stringified tracker mediaId coerces to its int value.
    const stringifiedTracker =
        '{"schemaVersion":1,"createdAtMs":1,"tracker":[{"key":"k","mediaId":"30013"}]}';
    expect(komaPayloadFromJson(stringifiedTracker).trackerMappings.single.anilistMediaId,
        30013);

    // Stringified top-level scalars neither throw nor abort the decode.
    const stringScalars =
        '{"schemaVersion":"1","appVersion":"koma","createdAtMs":"1700000000000",'
        '"saved":[{"key":"k1","title":"ok"}],"mangaPrefs":"{}"}';
    final scalarBack = komaPayloadFromJson(stringScalars);
    expect(scalarBack.schemaVersion, 1);
    expect(scalarBack.createdAt, DateTime.fromMillisecondsSinceEpoch(1700000000000));
    expect(scalarBack.saved.single.title, 'ok');
    expect(scalarBack.mangaPreferencesJson, '{}');
  });

  test('multi-tracker BackupTrackerMapping keeps AniList shape and preserves other trackers', () {
    const al = BackupTrackerMapping(bookmarkKey: 'k1', anilistMediaId: 105398);
    expect(al.toMap(), {'key': 'k1', 'mediaId': 105398});

    final backup = KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: 'koma',
      createdAt: DateTime.utc(2026, 12, 19),
      trackerMappings: const [
        al,
        BackupTrackerMapping(bookmarkKey: 'k1', tracker: 'mal', remoteId: 121496),
        BackupTrackerMapping(
          bookmarkKey: 'k1',
          tracker: 'kitsu',
          remoteId: 40870,
          remoteEntryId: 'le_42',
        ),
        BackupTrackerMapping(
          bookmarkKey: 'k1',
          tracker: 'mangaupdates',
          remoteId: 50741911589,
          remoteEntryId: 'exists',
        ),
      ],
    );

    final back = komaPayloadFromJson(komaPayloadToJson(backup));
    expect(back.trackerMappings, hasLength(4));
    expect(back.trackerMappings[0].tracker, 'anilist');
    expect(back.trackerMappings[0].remoteId, 105398);
    expect(back.trackerMappings[1].tracker, 'mal');
    expect(back.trackerMappings[1].remoteId, 121496);
    expect(back.trackerMappings[2].tracker, 'kitsu');
    expect(back.trackerMappings[2].remoteId, 40870);
    expect(back.trackerMappings[2].remoteEntryId, 'le_42');
    expect(back.trackerMappings[3].tracker, 'mangaupdates');
    expect(back.trackerMappings[3].remoteId, 50741911589);
    expect(back.trackerMappings[3].remoteEntryId, 'exists');
  });
}
