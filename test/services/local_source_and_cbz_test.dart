import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:koma/services/cbz_packager.dart';
import 'package:koma/services/local_source.dart';

void main() {
  late Directory tempRoot;
  late Directory tempCache;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('koma_local_src_');
    tempCache = await Directory.systemTemp.createTemp('koma_local_cache_');
  });

  tearDown(() async {
    if (tempRoot.existsSync()) await tempRoot.delete(recursive: true);
    if (tempCache.existsSync()) await tempCache.delete(recursive: true);
  });

  test('CbzPackager builds ComicInfo.xml + .cbz and LocalSource reads both .cbz and folders',
      () async {
    final seriesDir = Directory(p.join(tempRoot.path, 'Berserk'))
      ..createSync(recursive: true);

    // Chapter 1: packaged as .cbz with ComicInfo.xml
    final rawDir = Directory(p.join(tempCache.path, 'raw_ch1'))
      ..createSync(recursive: true);
    final p1 = File(p.join(rawDir.path, '1.jpg'))..writeAsBytesSync([1, 2, 3]);
    final p2 = File(p.join(rawDir.path, '2.png'))..writeAsBytesSync([4, 5, 6]);
    final cbzOut = File(p.join(seriesDir.path, 'Chapter 1.cbz'));

    await CbzPackager.packageChapterAsCbz(
      pageFiles: [p1, p2],
      outputCbz: cbzOut,
      metadata: const ComicInfoMetadata(
        series: 'Berserk',
        title: 'The Black Swordsman',
        number: '1',
        writer: 'Kentaro Miura',
        genres: ['Action', 'Dark Fantasy'],
        pageCount: 2,
      ),
    );
    expect(cbzOut.existsSync(), isTrue);

    // Chapter 2: plain folder of images
    final ch2Dir = Directory(p.join(seriesDir.path, 'Chapter 2'))
      ..createSync(recursive: true);
    File(p.join(ch2Dir.path, '10.jpg')).writeAsBytesSync([7, 8]);
    File(p.join(ch2Dir.path, '2.jpg')).writeAsBytesSync([9, 10]);

    final source = LocalSource(rootDir: tempRoot, cacheDir: tempCache);

    // Discover & Search
    final feed = await source.discover();
    expect(feed.entries.length, 1);
    expect(feed.entries.first.title, 'Berserk');

    final hits = await source.search('bers');
    expect(hits.length, 1);
    expect(await source.search('naruto'), isEmpty);

    // Chapters in natural order
    final chapters = await source.chapters(feed.entries.first);
    expect(chapters.length, 2);
    expect(chapters[0].number, 1);
    expect(chapters[1].number, 2);

    // Pages from .cbz
    final cbzPages = await source.pages(chapters[0]);
    expect(cbzPages.length, 2);
    expect(cbzPages[0], endsWith('001.jpg'));
    expect(cbzPages[1], endsWith('002.png'));

    // Pages from folder in natural order (2.jpg before 10.jpg)
    final folderPages = await source.pages(chapters[1]);
    expect(folderPages.length, 2);
    expect(folderPages[0], endsWith('2.jpg'));
    expect(folderPages[1], endsWith('10.jpg'));
  });
}
