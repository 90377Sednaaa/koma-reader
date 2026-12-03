import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_prewarm_service.dart';
import 'package:koma/services/chapter_source.dart';

class _CountingSource extends ChapterSource {
  int pageCalls = 0;

  @override
  String get id => 'source_alpha';
  @override
  String get name => 'SourceAlpha';
  @override
  String get keyPrefix => 'wc';

  @override
  Future<List<SourceEntry>> search(String query,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async {
    pageCalls++;
    return ['https://example.com/${chapter.id}/1.jpg'];
  }
}

void main() {
  setUp(() {
    ChapterPrewarmService.instance.clear();
  });

  test('prewarmChapterPages caches non-empty page groups and shares in-flight',
      () async {
    final source = _CountingSource();
    final chapter = Chapter(id: 'ch-1', number: 1, title: 'Ch 1');

    final results = await Future.wait([
      ChapterPrewarmService.instance.prewarmChapterPages(source, chapter),
      ChapterPrewarmService.instance.prewarmChapterPages(source, chapter),
    ]);

    expect(source.pageCalls, 1);
    expect(results.first, [
      ['https://example.com/ch-1/1.jpg']
    ]);
    expect(
      ChapterPrewarmService.instance.getCachedPages('source_alpha', 'ch-1'),
      [
        ['https://example.com/ch-1/1.jpg']
      ],
    );
  });

  test('a warm chapter never hits the source again', () async {
    final source = _CountingSource();
    final chapter = Chapter(id: 'ch-2', number: 2, title: 'Ch 2');
    ChapterPrewarmService.instance.putCachedPages(
      'source_alpha',
      'ch-2',
      [
        ['https://example.com/warm.jpg']
      ],
    );

    final pages =
        await ChapterPrewarmService.instance.prewarmChapterPages(source, chapter);
    expect(source.pageCalls, 0);
    expect(pages.single.single, 'https://example.com/warm.jpg');
  });

  test('an empty page list is not cached', () async {
    final source = _EmptySource();
    await ChapterPrewarmService.instance.prewarmChapterPages(
      source,
      Chapter(id: 'empty', number: 1),
    );
    expect(
      ChapterPrewarmService.instance.getCachedPages('source_alpha', 'empty'),
      isNull,
    );
  });

  test('the cache keeps at most maxEntries chapters, evicting the oldest',
      () async {
    for (var i = 0; i < ChapterPrewarmService.maxEntries + 1; i++) {
      ChapterPrewarmService.instance.putCachedPages(
        'source_alpha',
        'c-$i',
        [
          ['https://example.com/$i.jpg']
        ],
      );
    }
    expect(
      ChapterPrewarmService.instance.getCachedPages('source_alpha', 'c-0'),
      isNull,
    );
    expect(
      ChapterPrewarmService.instance
          .getCachedPages('source_alpha', 'c-${ChapterPrewarmService.maxEntries}'),
      isNotNull,
    );
  });
}

class _EmptySource extends _CountingSource {
  @override
  Future<List<String>> pages(Chapter chapter) async {
    pageCalls++;
    return const [];
  }
}
