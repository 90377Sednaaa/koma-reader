import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/screens/reader/edge_slots.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/source_matcher.dart';

class _DelayedFakeSource extends ChapterSource {
  _DelayedFakeSource({
    required this.id,
    required this.hits,
    this.delay = Duration.zero,
    this.onStart,
  });

  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => id;
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  final List<SourceEntry> hits;
  final Duration delay;
  final void Function()? onStart;

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    onStart?.call();
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return hits;
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

void main() {
  group('P0.2 VerticalListLayout.itemAt with split spreads', () {
    test('matches itemTop across every slot in single and multi-chapter chains', () {
      final chain = ChapterChainLayout(
        chapters: const [
          ChainChapter(chapterIndex: 0, pageCount: 3, splitPages: {1}),
          ChainChapter(chapterIndex: 1, pageCount: 3, splitPages: {0, 2}),
        ],
        hasPrev: false,
        prevLabel: null,
        hasNext: false,
        nextLabel: null,
      );
      final layout = VerticalListLayout(
        chainLayout: chain,
        pageCount: 6,
        backwardSlots: 1,
        forwardSlots: 1,
        slotExtent: 800,
        pageExtent: 500,
        chainPageExtent: (ch, p) => p == 1 ? 600 : 450,
      );

      for (var raw = 0; raw < layout.itemCount; raw++) {
        final top = layout.itemTop(raw);
        expect(
          layout.itemAt(top + 1),
          raw,
          reason: 'raw $raw (top=$top) must round-trip cleanly through itemAt()',
        );
      }
    });
  });

  group('P0.5 SourceMatcher Unicode normalization and concurrency', () {
    test('preserves CJK, Hangul, Cyrillic and matches Latin without punctuation', () {
      expect(SourceMatcher.normalize('One Piece!'), 'onepiece');
      expect(SourceMatcher.normalize('葬送のフリーレン'), '葬送のフリーレン');
      expect(SourceMatcher.normalize('전지적 독자 시점!'), '전지적독자시점');
      expect(SourceMatcher.normalize('Берсерк: Золотой век'), 'берсеркзолотойвек');
    });

    test('matches non-Latin titles and queries sources concurrently', () async {
      final startedOrder = <String>[];
      final s1 = _DelayedFakeSource(
        id: 's1',
        delay: const Duration(milliseconds: 80),
        onStart: () => startedOrder.add('s1'),
        hits: const [
          SourceEntry(sourceId: 's1', key: 'k1', title: '葬送のフリーレン', coverUrl: ''),
        ],
      );
      final s2 = _DelayedFakeSource(
        id: 's2',
        delay: const Duration(milliseconds: 10),
        onStart: () => startedOrder.add('s2'),
        hits: const [
          SourceEntry(sourceId: 's2', key: 'k2', title: '葬送のフリーレン Extra', coverUrl: ''),
        ],
      );
      final s3 = _DelayedFakeSource(
        id: 's3',
        delay: const Duration(milliseconds: 10),
        onStart: () => startedOrder.add('s3'),
        hits: const [
          SourceEntry(sourceId: 's3', key: 'k3', title: '葬送のフリーレン', coverUrl: ''),
        ],
      );

      final sw = Stopwatch()..start();
      final matches = await SourceMatcher(sources: [s1, s2, s3]).searchAll('葬送のフリーレン');
      sw.stop();

      expect(startedOrder, containsAll(['s1', 's2', 's3']));
      // Exact matches ranked before partial, preserving source order.
      expect(matches.map((m) => m.entry.key).toList(), ['k1', 'k3', 'k2']);
      expect(sw.elapsedMilliseconds, lessThan(200));
    });
  });
}
