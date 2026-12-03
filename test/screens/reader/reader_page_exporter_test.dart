import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/reader_page_exporter.dart';

void main() {
  test('readerImageMimeFor detects png, webp, and defaults to jpeg', () {
    expect(readerImageMimeFor('https://cdn.test/1.png?token=abc'), 'image/png');
    expect(readerImageMimeFor('https://cdn.test/1.WEBP'), 'image/webp');
    expect(readerImageMimeFor('https://cdn.test/1.jpg'), 'image/jpeg');
    expect(readerImageMimeFor('https://cdn.test/1'), 'image/jpeg');
  });

  test('readerImageExtensionFor strips query and defaults to .jpg', () {
    expect(readerImageExtensionFor('https://cdn.test/p.webp?v=2'), '.webp');
    expect(readerImageExtensionFor('https://cdn.test/p.PNG'), '.png');
    expect(readerImageExtensionFor('https://cdn.test/noext'), '.jpg');
  });

  test('readerPageFileBase slugs titles and truncates long names', () {
    expect(readerPageFileBase('One Piece!', 0), 'koma-one-piece-p1');
    expect(readerPageFileBase('   ', 4), 'koma-page-p5');
    final longTitle = 'A' * 60;
    expect(readerPageFileBase(longTitle, 1), 'koma-${'a' * 40}-p2');
  });

  test('sniffedImageExtension identifies PNG, JPEG, WebP, and GIF magic bytes',
      () async {
    final dir = Directory.systemTemp.createTempSync('koma_exporter_test');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Future<String?> sniff(String name, List<int> bytes) async {
      final f = File('${dir.path}/$name')..writeAsBytesSync(bytes);
      return sniffedImageExtension(f);
    }

    expect(await sniff('a.file', [0x89, 0x50, 0x4E, 0x47, 0, 0]), '.png');
    expect(await sniff('b.file', [0xFF, 0xD8, 0xFF, 0xE0]), '.jpg');
    expect(
      await sniff('c.file', [
        0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
      ]),
      '.webp',
    );
    expect(await sniff('d.file', [0x47, 0x49, 0x46, 0x38, 0x39, 0x61]), '.gif');
    expect(await sniff('e.file', [1, 2, 3, 4]), isNull);
  });
}
