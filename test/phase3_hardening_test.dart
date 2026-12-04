import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/screens/reader/reader_border_crop.dart';
import 'package:koma/services/cbz_packager.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubDownloadSource extends ChapterSource {
  _StubDownloadSource({required this.id, required this.name});

  @override
  final String id;
  @override
  final String name;

  @override
  String get keyPrefix => id;
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://$id.example.com/${chapter.id}/0.jpg',
      ];

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async => const [];
}

void main() {
  group('CbzPackager streaming STORE mode', () {
    test('packages in STORE mode and round-trips ComicInfo.xml + pages byte-identically',
        () async {
      final tmp = await Directory.systemTemp.createTemp('koma_cbz_phase3_');
      addTearDown(() => tmp.delete(recursive: true));

      final page1Bytes = Uint8List.fromList(List.generate(512, (i) => i % 251));
      final page2Bytes =
          Uint8List.fromList(List.generate(768, (i) => (i * 7) % 256));
      final page1 = File('${tmp.path}/p1.jpg')..writeAsBytesSync(page1Bytes);
      final page2 = File('${tmp.path}/p2.png')..writeAsBytesSync(page2Bytes);

      final outCbz = File('${tmp.path}/out/ch1.cbz');
      await CbzPackager.packageChapterAsCbz(
        pageFiles: [page1, page2],
        outputCbz: outCbz,
        metadata: const ComicInfoMetadata(
          series: 'Koma Test',
          title: 'Chapter 1',
          number: '1',
          pageCount: 2,
        ),
      );

      expect(outCbz.existsSync(), isTrue);

      // Verify STORE compression (compression == CompressionType.none) and ComicInfo.xml.
      final input = InputFileStream(outCbz.path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        final xmlFile =
            archive.files.firstWhere((f) => f.name == 'ComicInfo.xml');
        expect(utf8.decode(xmlFile.content as List<int>),
            contains('<Series>Koma Test</Series>'));

        final imgEntries = archive.files
            .where((f) => f.isFile && CbzPackager.isImageFileName(f.name))
            .toList();
        expect(imgEntries.length, 2);
        for (final entry in imgEntries) {
          expect(entry.compression, CompressionType.none);
        }
      } finally {
        input.closeSync();
      }

      // Extract via streaming extractCbzPages and compare bytes.
      final extractDir = Directory('${tmp.path}/extracted');
      final extracted = await CbzPackager.extractCbzPages(
        cbzFile: outCbz,
        destinationDir: extractDir,
      );
      expect(extracted.length, 2);
      expect(File(extracted[0]).readAsBytesSync(), orderedEquals(page1Bytes));
      expect(File(extracted[1]).readAsBytesSync(), orderedEquals(page2Bytes));
    });
  });

  group('DownloadService per-source parallelism', () {
    test('runs 2 different sources concurrently while serializing 2 chapters on the same source',
        () async {
      SharedPreferences.setMockInitialValues({});
      final tmp = await Directory.systemTemp.createTemp('koma_dl_phase3_');
      addTearDown(() => tmp.delete(recursive: true));

      final sourceA = _StubDownloadSource(id: 'srcA', name: 'Source A');
      final sourceB = _StubDownloadSource(id: 'srcB', name: 'Source B');

      final gateA1 = Completer<Uint8List>();
      final gateB1 = Completer<Uint8List>();
      final a1Started = Completer<void>();
      final b1Started = Completer<void>();
      final started = <String>[];
      var activeOnA = 0;
      var peakOnA = 0;
      var activeTotal = 0;
      var peakTotal = 0;

      final service = DownloadService(
        store: DownloadStore(),
        root: tmp,
        sources: [sourceA, sourceB],
        delay: (_) async {},
        fetcher: (url, _) async {
          started.add(url);
          activeTotal++;
          if (activeTotal > peakTotal) peakTotal = activeTotal;
          final isA = url.contains('srcA.example.com');
          if (isA) {
            activeOnA++;
            if (activeOnA > peakOnA) peakOnA = activeOnA;
          }
          try {
            if (url.contains('ch_a1')) {
              if (!a1Started.isCompleted) a1Started.complete();
              return await gateA1.future;
            }
            if (url.contains('ch_b1')) {
              if (!b1Started.isCompleted) b1Started.complete();
              return await gateB1.future;
            }
            return Uint8List.fromList([1, 2, 3, 4]);
          } finally {
            if (isA) activeOnA--;
            activeTotal--;
          }
        },
      );
      addTearDown(() async {
        if (!gateA1.isCompleted) gateA1.complete(Uint8List.fromList([0]));
        if (!gateB1.isCompleted) gateB1.complete(Uint8List.fromList([0]));
        await service.clearQueue();
        service.dispose();
      });

      const entryA = SourceEntry(
        sourceId: 'srcA',
        key: 'manga_a',
        title: 'Manga A',
        coverUrl: '',
      );
      const entryB = SourceEntry(
        sourceId: 'srcB',
        key: 'manga_b',
        title: 'Manga B',
        coverUrl: '',
      );

      await service.enqueue('srcA:manga_a', sourceA, entryA, const [
        Chapter(id: 'ch_a1', title: 'Ch 1', number: 1),
        Chapter(id: 'ch_a2', title: 'Ch 2', number: 2),
      ]);
      await service.enqueue('srcB:manga_b', sourceB, entryB, const [
        Chapter(id: 'ch_b1', title: 'Ch 1', number: 1),
      ]);

      // Wait deterministically until both sources have entered fetcher.
      await Future.wait([a1Started.future, b1Started.future])
          .timeout(const Duration(seconds: 5));

      // Both srcA (ch_a1) and srcB (ch_b1) must be active simultaneously,
      // while ch_a2 remains queued because srcA is serialized.
      expect(service.activeTasks, containsAll(['ch_a1', 'ch_b1']));
      expect(service.activeTasks, isNot(contains('ch_a2')));
      expect(service.queue, ['ch_a2']);
      expect(peakTotal, 2);
      expect(peakOnA, 1);

      gateB1.complete(Uint8List.fromList([5, 6, 7]));
      gateA1.complete(Uint8List.fromList([8, 9, 10]));
      await service.onIdle;

      expect(peakOnA, 1);
      expect(service.store.isDownloaded('srcA:manga_a', 'ch_a1'), isTrue);
      expect(service.store.isDownloaded('srcA:manga_a', 'ch_a2'), isTrue);
      expect(service.store.isDownloaded('srcB:manga_b', 'ch_b1'), isTrue);
    });
  });

  group('analyzeRgbaBordersAsync', () {
    Uint8List makeBorderedRgba({
      required int width,
      required int height,
      required int borderPx,
      required int bgRgb,
      required int contentRgb,
    }) {
      final data = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        final inY = y >= borderPx && y < height - borderPx;
        for (var x = 0; x < width; x++) {
          final inX = x >= borderPx && x < width - borderPx;
          final c = (inX && inY) ? contentRgb : bgRgb;
          final i = (y * width + x) * 4;
          data[i] = c;
          data[i + 1] = c;
          data[i + 2] = c;
          data[i + 3] = 255;
        }
      }
      return data;
    }

    test('matches synchronous analyzeRgbaBorders on white and black bordered spreads',
        () async {
      final whiteRgba = makeBorderedRgba(
        width: 100,
        height: 100,
        borderPx: 10,
        bgRgb: 250,
        contentRgb: 40,
      );
      final syncWhite = analyzeRgbaBorders(whiteRgba, 100, 100);
      final asyncWhite = await analyzeRgbaBordersAsync(whiteRgba, 100, 100);
      expect(asyncWhite, syncWhite);
      expect(asyncWhite.left, closeTo(0.10, 0.01));
      expect(asyncWhite.top, closeTo(0.10, 0.01));

      // Wide spread (>1200px) exercises adaptive stride == 2.
      final blackWide = makeBorderedRgba(
        width: 1300,
        height: 100,
        borderPx: 10,
        bgRgb: 8,
        contentRgb: 200,
      );
      final syncBlack = analyzeRgbaBorders(blackWide, 1300, 100);
      final asyncBlack = await analyzeRgbaBordersAsync(blackWide, 1300, 100);
      expect(asyncBlack, syncBlack);
      expect(asyncBlack.top, closeTo(0.10, 0.01));
      expect(asyncBlack.bottom, closeTo(0.10, 0.01));
    });
  });
}
