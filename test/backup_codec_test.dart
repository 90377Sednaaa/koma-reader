// test/backup_codec_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_model.dart';

/// Independent minimal protobuf writer used ONLY by tests so decode is
/// verified against bytes the production encoder never produced.
class TestWire {
  final BytesBuilder b = BytesBuilder();
  void varint(int v) {
    var x = v;
    while (x >= 0x80) {
      b.addByte((x & 0x7f) | 0x80);
      x >>= 7;
    }
    b.addByte(x);
  }

  void tag(int f, int wt) => varint((f << 3) | wt);
  void vi(int f, int v) {
    tag(f, 0);
    varint(v);
  }

  void str(int f, String s) {
    final e = utf8.encode(s);
    tag(f, 2);
    varint(e.length);
    b.add(e);
  }

  void sub(int f, List<int> inner) {
    tag(f, 2);
    varint(inner.length);
    b.add(inner);
  }

  List<int> take() => b.takeBytes();
}

void main() {
  test('decodes externally-written backup bytes', () {
    final chapter = TestWire()
      ..str(1, '/chapters/01JC1')
      ..str(2, 'Ch. 1111')
      ..vi(4, 1)
      ..vi(6, 4);
    final tracking = TestWire()
      ..vi(1, 2)
      ..vi(2, 42)
      ..str(5, 'One Piece')
      ..vi(100, 30013);
    // Packed repeated int64 for categories (field 17) - Mihon may pack.
    final packedCats = TestWire()
      ..varint(0)
      ..varint(1);
    final manga = TestWire()
      ..vi(1, 2131019126180322627)
      ..str(2, '/series/01JABC/one-piece')
      ..str(3, 'One Piece')
      ..str(9, 'https://source_alpha.com/covers/x')
      ..vi(14, 2)
      ..sub(16, chapter.take())
      ..sub(17, packedCats.take())
      ..sub(18, tracking.take())
      ..vi(100, 1);
    final history = TestWire()
      ..str(1, '/chapters/01JC1')
      ..vi(2, 1763736000000);
    final mangaFull = TestWire()
      ..b.add(manga.take())
      ..sub(104, history.take());
    final category = TestWire()
      ..str(1, 'Reading')
      ..vi(2, 0);
    final source = TestWire()
      ..str(1, 'Example Source')
      ..vi(2, 2131019126180322627);
    final wire = TestWire()
      ..sub(1, mangaFull.take())
      ..sub(2, category.take())
      ..sub(101, source.take())
      ..str(50, '{"schemaVersion":1}');

    final decoded = decodeBackupBytes(wire.take());

    expect(decoded.mihon.categories, ['Reading']);
    expect(decoded.mihon.sources.single.sourceId, 2131019126180322627);
    final m = decoded.mihon.manga.single;
    expect(m.source, 2131019126180322627);
    expect(m.url, '/series/01JABC/one-piece');
    expect(m.title, 'One Piece');
    expect(m.viewer, 2);
    expect(m.favorite, isTrue);
    expect(m.chapters.single.url, '/chapters/01JC1');
    expect(m.chapters.single.read, isTrue);
    expect(m.chapters.single.lastPageRead, 4);
    expect(m.categories, [0, 1]);
    expect(m.tracking.single.syncId, 2);
    expect(m.tracking.single.mediaId, 30013);
    expect(m.historyUrl, '/chapters/01JC1');
    expect(m.historyLastReadMs, 1763736000000);
    expect(decoded.komaPayloadJson, '{"schemaVersion":1}');
  });

  test('decode handles gzipped bytes and viewer_flags preference', () {
    final chapter = TestWire()
      ..str(1, 'uuid-1')
      ..str(2, 'Ch. 1')
      ..vi(4, 1);
    final manga = TestWire()
      ..vi(1, 2499283573021220255)
      ..str(2, '/manga/abc-def')
      ..str(3, 'MD Title')
      ..sub(16, chapter.take())
      ..vi(14, 1)
      ..vi(103, 4);
    final wire = TestWire()..sub(1, manga.take());
    final decoded = decodeBackupBytes(gzip.encode(wire.take()));
    expect(decoded.mihon.manga.single.viewer, 4);
  });

  test('encode round-trips through decode', () {
    final backup = MihonBackup(
      manga: [
        MihonBackupManga(
          source: 3170561626848540385,
          url: '/manga/boku-no-hero',
          title: 'Hero',
          thumbnailUrl: 'https://source_gamma.com/covers/x',
          dateAddedMs: 1700000000000,
          viewer: 4,
          chapters: [
            MihonBackupChapter(url: 'https://source_gamma.com/manga/boku/1', name: 'Ch. 1', read: true),
            MihonBackupChapter(url: 'https://source_gamma.com/manga/boku/2', name: 'Ch. 2', lastPageRead: 3, sourceOrder: 1),
          ],
          categories: const [0],
          tracking: const [],
          history: [
            MihonBackupHistory(url: 'https://source_gamma.com/manga/boku/2', lastReadMs: 1750000000000),
          ],
        ),
      ],
      categories: const ['Reading'],
      sources: [MihonBackupSource(sourceId: 3170561626848540385, name: 'SourceGamma')],
    );
    final plain = encodeMihonBackup(backup, komaPayloadJson: '{"schemaVersion":1}');
    final decoded = decodeBackupBytes(gzipBackup(plain));

    final m = decoded.mihon.manga.single;
    expect(m.url, '/manga/boku-no-hero');
    expect(m.chapters.length, 2);
    expect(m.chapters[0].read, isTrue);
    expect(m.chapters[1].lastPageRead, 3);
    expect(decoded.mihon.categories, ['Reading']);
    expect(decoded.komaPayloadJson, '{"schemaVersion":1}');
  });

  test('garbage input throws BackupFormatException', () {
    expect(() => decodeBackupBytes([1, 2, 3, 0xff]), throwsA(isA<BackupFormatException>()));
    expect(
      () => decodeBackupBytes(gzip.encode([9, 9, 9])),
      throwsA(isA<BackupFormatException>()),
    );
  });

  test('full chapter fields and repeated history round-trip', () {
    final backup = MihonBackup(
      manga: [
        MihonBackupManga(
          source: 12345,
          url: '/series/x',
          title: 'X',
          chapters: [
            MihonBackupChapter(
              url: '/ch/1',
              name: 'Ch. 1',
              read: true,
              lastPageRead: 17,
              sourceOrder: 0,
              scanlator: 'Group A',
              bookmark: true,
              dateFetchMs: 1700000000000,
              dateUploadMs: 1600000000000,
              // Fractional: Mihon encodes chapterNumber as a fixed32 float.
              chapterNumber: 10.5,
            ),
            MihonBackupChapter(url: '/ch/2', name: 'Ch. 2', sourceOrder: 1),
          ],
          history: [
            MihonBackupHistory(
              url: '/ch/1',
              lastReadMs: 1700000000000,
              readDurationMs: 90000,
            ),
            MihonBackupHistory(url: '/ch/2', lastReadMs: 1700000100000),
          ],
        ),
      ],
    );

    final decoded = decodeBackupBytes(
      encodeMihonBackup(backup, komaPayloadJson: '{}'),
    ).mihon;
    final manga = decoded.manga.single;

    final ch1 = manga.chapters.first;
    expect(ch1.url, '/ch/1');
    expect(ch1.scanlator, 'Group A');
    expect(ch1.bookmark, isTrue);
    expect(ch1.read, isTrue);
    expect(ch1.lastPageRead, 17);
    expect(ch1.dateFetchMs, 1700000000000);
    expect(ch1.dateUploadMs, 1600000000000);
    expect(ch1.chapterNumber, closeTo(10.5, 0.0001));

    // Absent fields decode to defaults rather than throwing.
    final ch2 = manga.chapters[1];
    expect(ch2.scanlator, '');
    expect(ch2.bookmark, isFalse);
    expect(ch2.chapterNumber, 0);

    // Field 104 is a LIST: the old codec kept only the last one.
    expect(manga.history, hasLength(2));
    expect(manga.history.first.url, '/ch/1');
    expect(manga.history.first.readDurationMs, 90000);
    expect(manga.history[1].url, '/ch/2');
    expect(manga.history[1].readDurationMs, 0);

    // Convenience getters pick the most recent row.
    expect(manga.historyUrl, '/ch/2');
    expect(manga.historyLastReadMs, 1700000100000);
  });

  test('update strategy and last-modified round-trip, defaults omitted', () {
    final backup = MihonBackup(
      manga: [
        MihonBackupManga(
          source: 1,
          url: '/a',
          title: 'A',
          updateStrategy: 1,
          lastModifiedMs: 1700000000123,
        ),
        // Both at their defaults: neither field is written, and both decode
        // back to the default rather than to garbage.
        MihonBackupManga(source: 1, url: '/b', title: 'B'),
      ],
    );

    final decoded =
        decodeBackupBytes(encodeMihonBackup(backup, komaPayloadJson: '{}'))
            .mihon;

    expect(decoded.manga[0].updateStrategy, 1);
    expect(decoded.manga[0].lastModifiedMs, 1700000000123);
    expect(decoded.manga[1].updateStrategy, 0);
    expect(decoded.manga[1].lastModifiedMs, 0);
  });

  test('BackupCategory order (field 2) sorts decoded categories', () {
    // Wire-encode two categories in reverse order: "Second" (order=1) then "First" (order=0).
    List<int> catMsg(String name, int order) {
      final nameBytes = utf8.encode(name);
      return [
        0x0a, nameBytes.length, ...nameBytes, // field 1: name
        0x10, order, // field 2: order
      ];
    }

    final c1 = catMsg('Second', 2);
    final c2 = catMsg('First', 0);
    final raw = <int>[
      0x12, c1.length, ...c1, // root field 2: BackupCategory
      0x12, c2.length, ...c2, // root field 2: BackupCategory
    ];
    final decoded = decodeBackupBytes(raw).mihon;
    expect(decoded.categories, ['First', 'Second']);
    expect(decoded.categoryByOrder[0], 'First');
    expect(decoded.categoryByOrder[2], 'Second');
  });

  test('BackupTracking falls back to legacy field 3 even when field 100 is 0',
      () {
    // BackupTracking: field 1 syncId=2 (AniList), field 3 mediaIdInt=42,
    // field 100 mediaId=0 (tag = 100<<3|0 = 800 = 0xa0 0x06).
    final track = <int>[0x08, 2, 0x18, 42, 0xa0, 0x06, 0];
    final urlBytes = utf8.encode('/series/legacy');
    final manga = <int>[
      0x08, 1, // field 1: source
      0x12, urlBytes.length, ...urlBytes, // field 2: url
      0x92, 0x01, track.length, ...track, // field 18: tracking (tag = 18<<3|2 = 146 = 0x92 0x01)
    ];
    final raw = <int>[0x0a, manga.length, ...manga]; // root field 1: manga
    final decoded = decodeBackupBytes(raw).mihon;
    expect(decoded.manga.single.tracking.single.syncId, 2);
    expect(decoded.manga.single.tracking.single.mediaId, 42);
  });

  group('source preferences tier', () {
    test('scalar and list values survive the payload round trip', () {
      final backup = KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: 'koma',
        createdAt: DateTime.utc(2026, 12, 4),
        sourcePreferences: const {
          'mihon_8123456': {
            'enable_flags': true,
            'page_limit': 25,
            'mirror': 'https://mirror.example',
            'blocked_genres': ['horror', 'gore'],
          },
        },
      );

      final decoded = komaPayloadFromJson(komaPayloadToJson(backup));
      final prefs = decoded.sourcePreferences['mihon_8123456']!;
      expect(prefs['enable_flags'], isTrue);
      expect(prefs['page_limit'], 25);
      expect(prefs['mirror'], 'https://mirror.example');
      expect(prefs['blocked_genres'], ['horror', 'gore']);
    });

    test('the key is absent when there is nothing to store', () {
      final backup = KomaBackup(
        schemaVersion: kKomaBackupSchemaVersion,
        appVersion: 'koma',
        createdAt: DateTime.utc(2026, 12, 4),
      );
      // Older builds must read an unchanged payload, so no empty key.
      expect(komaPayloadToJson(backup), isNot(contains('sourcePrefs')));
    });

    test('malformed entries are dropped instead of poisoning the store', () {
      final decoded = komaPayloadFromJson(jsonEncode({
        'schemaVersion': 1,
        'sourcePrefs': {
          'mihon_1': {
            'ok': true,
            'nulled': null,
            'nested': {'nope': 1},
            'list_with_garbage': [1, 'two', null, {'x': 1}],
            'empty_list': <Object>[],
          },
          'not_a_map': 'nope',
        },
      }));

      final prefs = decoded.sourcePreferences['mihon_1']!;
      expect(prefs['ok'], isTrue);
      expect(prefs.containsKey('nulled'), isFalse);
      expect(prefs.containsKey('nested'), isFalse);
      expect(prefs['list_with_garbage'], [1, 'two']);
      expect(prefs.containsKey('empty_list'), isFalse);
      expect(decoded.sourcePreferences.containsKey('not_a_map'), isFalse);
    });

    test('a multiselect reads its values, other types read value', () {
      expect(
        sourcePreferenceValue({
          'type': 'multiselect',
          'key': 'genres',
          'values': ['a', 'b'],
          'value': null,
        }),
        ['a', 'b'],
      );
      expect(
        sourcePreferenceValue({'type': 'switch', 'key': 'x', 'value': true}),
        isTrue,
      );
      expect(sourcePreferenceValue({'type': 'list', 'key': 'x'}), isNull);
    });
  });
}
