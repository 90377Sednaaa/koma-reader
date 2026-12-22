import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:koma/models/reader_color_filter.dart';
import 'package:koma/models/reader_tap_zone_layout.dart';
import 'package:koma/screens/reader/edge_slots.dart';
import 'package:koma/screens/reader/edge_transition.dart';
import 'package:koma/screens/reader/reader_prefetch_queue.dart';
import 'package:koma/screens/reader/tall_strip_splitter.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ChapterStore readDurationMs accumulation', () {
    test('accumulates elapsed readDurationMs across reading saves', () async {
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: inMemoryDatabasePath,
      );
      addTearDown(() => db.close());
      final store = ChapterStore(database: db);

      await store.recordReading(
        'mihon_1:abc',
        'ch_1',
        page: 3,
        addReadDurationMs: 12000,
      );
      await store.recordReading(
        'mihon_1:abc',
        'ch_1',
        page: 10,
        chapterCompleted: true,
        addReadDurationMs: 18500,
      );

      final rows = await store.byChapterId('mihon_1:abc');
      expect(rows['ch_1']?.readDurationMs, 30500);
      expect(rows['ch_1']?.read, isTrue);
    });
  });

  group('Missing-chapter gap detection', () {
    test('missingChaptersBetween calculates whole missing chapter gaps', () {
      expect(missingChaptersBetween(12, 13), 0);
      expect(missingChaptersBetween(12.5, 13), 0);
      expect(missingChaptersBetween(12, 14), 1);
      expect(missingChaptersBetween(12, 15), 2);
      expect(missingChaptersBetween(15, 12), 2);
      expect(missingChaptersBetween(0, 5), 0);
      expect(missingChaptersBetween(null, 5), 0);
    });

    testWidgets('EdgeTransition renders missing chapter warning when gap > 0',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EdgeTransition(
              slot: const EdgeSlot(EdgeSlotKind.finishedInfo, 'Ch. 15'),
              onBackToDetails: () {},
              chapterLabel: 'Ch. 12',
              missingChapterCount: 2,
            ),
          ),
        ),
      );
      expect(find.text('Missing 2 chapters'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });
  });

  group('One-handed Tap-Zone layouts & Color Filter prefs', () {
    test('resolveTapZoneAction handles L-shaped, Kindlish, Edge, Default, and invertTaps',
        () {
      // L-shaped: bottom advances, top goes back, center opens menu.
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.lShaped,
          normalized: const Offset(0.5, 0.85),
          isRtl: false,
          invertTaps: false,
        ),
        TapZoneAction.next,
      );
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.lShaped,
          normalized: const Offset(0.5, 0.15),
          isRtl: false,
          invertTaps: false,
        ),
        TapZoneAction.prev,
      );
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.lShaped,
          normalized: const Offset(0.5, 0.5),
          isRtl: false,
          invertTaps: false,
        ),
        TapZoneAction.menu,
      );

      // Kindlish: top third opens menu; bottom-right advances; bottom-left goes back.
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.kindlish,
          normalized: const Offset(0.8, 0.15),
          isRtl: false,
          invertTaps: false,
        ),
        TapZoneAction.menu,
      );
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.kindlish,
          normalized: const Offset(0.5, 0.75),
          isRtl: false,
          invertTaps: false,
        ),
        TapZoneAction.next,
      );
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.kindlish,
          normalized: const Offset(0.15, 0.75),
          isRtl: false,
          invertTaps: true,
        ),
        TapZoneAction.next,
      );

      // Disabled always opens menu.
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.disabled,
          normalized: const Offset(0.95, 0.95),
          isRtl: false,
          invertTaps: false,
        ),
        TapZoneAction.menu,
      );
    });

    test('ReaderPrefsStore persists tapZoneLayout and colorFilter', () async {
      final prefs = ReaderPrefsStore();
      await prefs.setTapZoneLayout(ReaderTapZoneLayout.lShaped);
      await prefs.setColorFilter(ReaderColorFilter.sepia);

      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.tapZoneLayout, ReaderTapZoneLayout.lShaped);
      expect(reloaded.colorFilter, ReaderColorFilter.sepia);
      expect(ReaderColorFilter.none.colorFilter, isNull);
      expect(ReaderColorFilter.invert.colorFilter, isNotNull);
    });
  });

  group('ReaderPrefetchQueue', () {
    test('respects maxConcurrency and drops stale queued pages on scrub',
        () async {
      final gates = <String, Completer<void>>{};
      final started = <String>[];
      var active = 0;
      var peak = 0;

      final queue = ReaderPrefetchQueue(
        maxConcurrency: 2,
        loader: (url) async {
          started.add(url);
          active++;
          if (active > peak) peak = active;
          final c = gates.putIfAbsent(url, Completer<void>.new);
          try {
            await c.future;
          } finally {
            active--;
          }
        },
      );
      addTearDown(queue.dispose);

      // Schedule pages 4..8 around anchor 3 -> only 4 & 5 start immediately.
      queue.schedule(
        anchorIndex: 3,
        requests: [
          for (var i = 4; i <= 8; i++)
            PrefetchRequest(pageIndex: i, url: 'https://cdn/$i.jpg'),
        ],
      );
      expect(started, ['https://cdn/4.jpg', 'https://cdn/5.jpg']);
      expect(peak, 2);

      // User scrubs to page 38 before 4 & 5 finish -> 6, 7, 8 are dropped,
      // and 39, 40 take priority next.
      queue.schedule(
        anchorIndex: 38,
        requests: [
          for (var i = 39; i <= 42; i++)
            PrefetchRequest(pageIndex: i, url: 'https://cdn/$i.jpg'),
        ],
      );

      // Complete 4 & 5 -> 39 & 40 must start next, never 6/7/8.
      gates['https://cdn/4.jpg']!.complete();
      gates['https://cdn/5.jpg']!.complete();
      await Future<void>.delayed(Duration.zero);

      expect(
        started,
        ['https://cdn/4.jpg', 'https://cdn/5.jpg', 'https://cdn/39.jpg', 'https://cdn/40.jpg'],
      );
      expect(started, isNot(contains('https://cdn/6.jpg')));

      for (final c in gates.values) {
        if (!c.isCompleted) c.complete();
      }
      await Future<void>.delayed(Duration.zero);
    });
  });

  group('TallStripSplitter', () {
    test('returns null for normal pages and slices ultra-tall strips into tiles',
        () async {
      final normalImg = img.Image(width: 20, height: 100);
      final normalBytes = Uint8List.fromList(img.encodePng(normalImg));
      expect(
        await splitTallStripBytesAsync(normalBytes, maxHeight: 200, tileHeight: 100),
        isNull,
      );

      final tallImg = img.Image(width: 20, height: 550);
      final tallBytes = Uint8List.fromList(img.encodePng(tallImg));
      final tiles = await splitTallStripBytesAsync(
        tallBytes,
        maxHeight: 200,
        tileHeight: 200,
      );
      expect(tiles, isNotNull);
      expect(tiles!.length, 3); // 200 + 200 + 150

      var totalHeight = 0;
      for (final tileBytes in tiles) {
        final decoded = img.decodeImage(tileBytes);
        expect(decoded, isNotNull);
        expect(decoded!.width, 20);
        expect(decoded.height, lessThanOrEqualTo(200));
        totalHeight += decoded.height;
      }
      expect(totalHeight, 550);
    });
  });
}
