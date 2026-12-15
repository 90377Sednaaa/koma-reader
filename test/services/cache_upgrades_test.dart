import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/screens/reader/reader_prefetch_queue.dart';
import 'package:koma/services/chapter_prewarm_service.dart';
import 'package:koma/services/chapter_source.dart';

class _FlakyPageSource extends ChapterSource {
  bool shouldThrow = false;
  Completer<List<List<String>>>? gate;
  int calls = 0;

  @override
  String get id => 'prewarm_test_src';
  @override
  String get name => 'PrewarmTest';
  @override
  String get keyPrefix => 'pt';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<List<List<String>>> pageImages(Chapter chapter) async {
    calls++;
    if (shouldThrow) throw Exception('Cloudflare 403');
    if (gate != null) return gate!.future;
    return [
      ['https://cdn.example.com/${chapter.id}/0.jpg'],
    ];
  }
}

void main() {
  tearDown(() {
    ChapterPrewarmService.instance.clear();
  });

  group('ChapterPrewarmService', () {
    test('exposes in-flight future and suppresses speculative errors', () async {
      final source = _FlakyPageSource();
      const ch1 = Chapter(id: 'ch1', number: 1, title: 'Ch 1');
      final gate = Completer<List<List<String>>>();
      source.gate = gate;

      final f1 = ChapterPrewarmService.instance.prewarmChapterPages(source, ch1);
      final inFlight =
          ChapterPrewarmService.instance.getInFlight(source.id, ch1.id);
      expect(inFlight, isNotNull);

      gate.complete([
        ['https://cdn.example.com/ch1/0.jpg'],
      ]);
      expect(await f1, [
        ['https://cdn.example.com/ch1/0.jpg'],
      ]);
      expect(
        ChapterPrewarmService.instance.getInFlight(source.id, ch1.id),
        isNull,
      );
      expect(
        ChapterPrewarmService.instance.getCachedPages(source.id, ch1.id),
        isNotNull,
      );

      // Invalidate evicts single chapter.
      ChapterPrewarmService.instance.invalidate(source.id, ch1.id);
      expect(
        ChapterPrewarmService.instance.getCachedPages(source.id, ch1.id),
        isNull,
      );

      // Speculative failure returns empty list instead of throwing unhandled.
      source.gate = null;
      source.shouldThrow = true;
      final failed =
          await ChapterPrewarmService.instance.prewarmChapterPages(source, ch1);
      expect(failed, isEmpty);
      expect(
        ChapterPrewarmService.instance.getCachedPages(source.id, ch1.id),
        isNull,
      );
    });
  });

  group('ReaderPrefetchQueue', () {
    test('failed prefetch does not permanently blacklist URL', () async {
      var attempts = 0;
      final queue = ReaderPrefetchQueue(
        loader: (url) async {
          attempts++;
          if (attempts == 1) throw Exception('transient socket error');
        },
      );

      queue.schedule(
        anchorIndex: 0,
        requests: const [PrefetchRequest(pageIndex: 1, url: 'https://img/1.jpg')],
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(attempts, 1);

      // Re-scheduling the same URL succeeds instead of being blacklisted.
      queue.schedule(
        anchorIndex: 0,
        requests: const [PrefetchRequest(pageIndex: 1, url: 'https://img/1.jpg')],
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(attempts, 2);
      queue.dispose();
    });

    test('caps total concurrent in-flight loads across rapid generation jumps',
        () async {
      var currentInFlight = 0;
      var peakInFlight = 0;
      final completers = <Completer<void>>[];
      final queue = ReaderPrefetchQueue(
        maxConcurrency: 2,
        loader: (url) {
          currentInFlight++;
          if (currentInFlight > peakInFlight) peakInFlight = currentInFlight;
          final c = Completer<void>();
          completers.add(c);
          return c.future.whenComplete(() => currentInFlight--);
        },
      );

      // Simulate 5 rapid >2-page slider scrub jumps.
      for (var jump = 0; jump < 5; jump++) {
        final anchor = jump * 10;
        queue.schedule(
          anchorIndex: anchor,
          requests: [
            PrefetchRequest(pageIndex: anchor + 1, url: 'https://img/$anchor-a.jpg'),
            PrefetchRequest(pageIndex: anchor + 2, url: 'https://img/$anchor-b.jpg'),
          ],
        );
      }

      // Global cap is maxConcurrency * 2 = 4 (not 10).
      expect(peakInFlight, lessThanOrEqualTo(4));
      for (final c in completers) {
        if (!c.isCompleted) c.complete();
      }
      queue.dispose();
    });
  });
}
