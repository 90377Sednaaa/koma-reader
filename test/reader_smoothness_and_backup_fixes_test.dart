import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_page_turn_feel.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/screens/reader/reader_prefetch_queue.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/backup/backup_codec.dart';
import 'package:koma/services/backup/backup_file_io.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _GapChaptersSource extends ChapterSource {
  @override
  String get id => 'gap_src';
  @override
  String get name => 'Gap Source';
  @override
  String get keyPrefix => 'gp';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1, title: 'Chapter 1'),
        Chapter(id: 'c4', number: 4, title: 'Chapter 4'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/${chapter.id}/p0.jpg',
        'https://example.com/${chapter.id}/p1.jpg',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Velocity-matched quintic simulation & chained swipes', () {
    test('velocity-matched quintic is strictly monotonic with zero overshoot and exact endpoints', () {
      for (final velocity in <double>[0, 500, 1500, 3500, 8000]) {
        final duration = FastPageScrollPhysics.computeSettleDurationSeconds(
          distancePixels: 300.0,
          viewportDimension: 400.0,
          velocity: velocity,
          feel: ReaderPageTurnFeel.snappy,
        );
        final sim = ViewPagerQuinticSimulation(
          start: 100.0,
          end: 400.0,
          durationSeconds: duration,
          initialVelocity: velocity,
        );
        expect(sim.x(0.0), closeTo(100.0, 1e-6));
        expect(sim.x(duration), closeTo(400.0, 1e-6));
        expect(sim.dx(duration), 0.0);
        expect(sim.isDone(duration), isTrue);

        var prev = sim.x(0.0);
        for (var i = 1; i <= 40; i++) {
          final t = duration * (i / 40.0);
          final pos = sim.x(t);
          expect(pos, greaterThanOrEqualTo(prev - 1e-6));
          expect(pos, lessThanOrEqualTo(400.0 + 1e-6));
          prev = pos;
        }
      }
      // At moderate-high velocity inside the monotonic envelope, release speed
      // matches the user's finger velocity 1:1.
      final matched = ViewPagerQuinticSimulation(
        start: 100.0,
        end: 400.0,
        durationSeconds: 0.30,
        initialVelocity: 3000.0,
      );
      expect(matched.dx(0.0), closeTo(3000.0, 1e-6));
    });

    test('single swipe consumes gesture velocity so BallisticScrollActivity._end does not double-swipe (9 -> 10, never 11)', () {
      var consumed = false;
      double? oneShotGestureVelocity() {
        if (consumed) return null;
        consumed = true;
        return 1600.0;
      }

      final physics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        feel: ReaderPageTurnFeel.snappy,
        dragStartPageProvider: () => 9,
        dragStartPixelsProvider: () => 3600.0,
        dragPointerTravelProvider: () => 70.0,
        dragGestureVelocityProvider: oneShotGestureVelocity,
      );

      // Step 1: initial flick release from page 9 (pixels = 9.15 * 400 = 3660)
      // with framework velocity >= 400 px/s.
      final launch = physics.createBallisticSimulation(
        FixedScrollMetrics(
          minScrollExtent: 0.0,
          maxScrollExtent: 6000.0,
          pixels: 3660.0,
          viewportDimension: 400.0,
          axisDirection: AxisDirection.right,
          devicePixelRatio: 3.0,
        ),
        1600.0,
      );
      expect(launch, isA<ViewPagerQuinticSimulation>());
      expect((launch! as ViewPagerQuinticSimulation).end, closeTo(4000.0, 1e-6));
      expect(consumed, isTrue,
          reason: 'One-shot gesture velocity must be consumed on launch even '
              'when framework velocity already exceeds 400 px/s');

      // Step 2: BallisticScrollActivity._end() ALWAYS calls goBallistic(0.0)
      // upon landing at page 10 (pixels = 4000.0) before ScrollEndNotification
      // clears drag state. Must return null and NEVER advance to page 11!
      final settleCheck = physics.createBallisticSimulation(
        FixedScrollMetrics(
          minScrollExtent: 0.0,
          maxScrollExtent: 6000.0,
          pixels: 4000.0,
          viewportDimension: 400.0,
          axisDirection: AxisDirection.right,
          devicePixelRatio: 3.0,
        ),
        0.0,
      );
      expect(settleCheck, isNull,
          reason: 'Landing on page 10 must settle cleanly, never double-swipe to page 11');
    });

    test('even a non-one-shot gesture velocity provider cannot double-swipe on BallisticScrollActivity._end', () {
      // Belt-and-suspenders check: even if a provider returned a stale speed on
      // the zero-velocity settle call after already landing on page 10 from 9,
      // FastPageScrollPhysics still refuses to advance to page 11.
      final physics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        feel: ReaderPageTurnFeel.snappy,
        dragStartPageProvider: () => 9,
        dragStartPixelsProvider: () => 3600.0,
        dragPointerTravelProvider: () => 70.0,
        dragGestureVelocityProvider: () => 1600.0,
      );
      final settleCheck = physics.createBallisticSimulation(
        FixedScrollMetrics(
          minScrollExtent: 0.0,
          maxScrollExtent: 6000.0,
          pixels: 4000.0,
          viewportDimension: 400.0,
          axisDirection: AxisDirection.right,
          devicePixelRatio: 3.0,
        ),
        0.0,
      );
      expect(settleCheck, isNull);
    });

    testWidgets('MangaPagedViewer single swipe with live gesture velocity advances strictly 1 page (9 -> 10, LTR & RTL)', (tester) async {
      MangaPagedViewer.debugAllowGestureVelocityInTests = true;
      addTearDown(() => MangaPagedViewer.debugAllowGestureVelocityInTests = false);

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final isRtl in <bool>[false, true]) {
        final controller = PageController(initialPage: 9, keepPage: false);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MangaPagedViewer(
                key: ValueKey('double_swipe_rtl_$isRtl'),
                itemCount: 15,
                pageController: controller,
                reverse: isRtl,
                scrollPhysics: const FastPageScrollPhysics(
                  parent: ClampingScrollPhysics(),
                  feel: ReaderPageTurnFeel.snappy,
                ),
                itemBuilder: (_, i) => ColoredBox(
                  color: Colors.black,
                  child: Center(child: Text('Page $i')),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(controller.page, closeTo(9.0, 0.01));

        // Simulate a realistic wall-clock swipe (> 6ms between pointer moves so
        // `_gesturePixelVelocity` computes a genuine high release speed).
        final dxStep = isRtl ? 45.0 : -45.0;
        final gesture = await tester.startGesture(const Offset(200, 400));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
        await gesture.moveBy(Offset(dxStep, 0));
        await tester.pump(const Duration(milliseconds: 12));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
        await gesture.moveBy(Offset(dxStep, 0));
        await tester.pump(const Duration(milliseconds: 12));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
        await gesture.moveBy(Offset(dxStep, 0));
        await tester.pump(const Duration(milliseconds: 12));
        await gesture.up();

        // Advance well past two full settle animations so any double-swipe
        // would have landed on page 11.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(
          controller.page,
          closeTo(10.0, 0.01),
          reason: 'Single swipe from page 9 (${isRtl ? "RTL" : "LTR"}) must land on page 10, never double-swipe to 11',
        );
      }
    });

    test('chained flick near settle tail advances to anchorPage + 1 instead of stalling', () {
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 1600.0,
        pixels: 780.0, // exactPage = 1.95 while settling onto anchorPage 2
        viewportDimension: 400.0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 3.0,
      );
      final physics = FastPageScrollPhysics(
        feel: ReaderPageTurnFeel.snappy,
        dragStartPageProvider: () => 2,
        dragPointerTravelProvider: () => 55.0,
      );
      final sim = physics.createBallisticSimulation(metrics, 1400.0)!
          as ViewPagerQuinticSimulation;
      expect(sim.end, closeTo(1200.0, 1e-6)); // page 3, not swallowed on page 2

      // Symmetric backward chained flick from page 2.05 (settling onto 2) -> page 1
      final backMetrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 1600.0,
        pixels: 820.0, // exactPage = 2.05
        viewportDimension: 400.0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 3.0,
      );
      final backSim = physics.createBallisticSimulation(backMetrics, -1400.0)!
          as ViewPagerQuinticSimulation;
      expect(backSim.end, closeTo(400.0, 1e-6)); // page 1
    });
  });

  group('Seamless paged rendering & pause-aware prefetching', () {
    testWidgets('MangaPagedViewer disables redundant per-page RepaintBoundaries and paintBackground=false skips ColoredBox', (tester) async {
      final pageCtrl = PageController();
      final canvasCtrl = MangaPageController();
      addTearDown(pageCtrl.dispose);
      addTearDown(canvasCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MangaPagedViewer(
              itemCount: 3,
              pageController: pageCtrl,
              itemBuilder: (_, i) => MangaPageCanvas(
                imageProvider: MemoryImage(kTransparentPixel),
                controller: canvasCtrl,
                paintBackground: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final pageView = tester.widget<PageView>(find.byType(PageView));
      final delegate =
          pageView.childrenDelegate as SliverChildBuilderDelegate;
      expect(delegate.addRepaintBoundaries, isFalse);
      expect(
        find.descendant(
          of: find.byType(PageView),
          matching: find.byType(RepaintBoundary),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(MangaPageCanvas),
          matching: find.byType(ColoredBox),
        ),
        findsNothing,
      );
    });

    test('ReaderPrefetchQueue pauses launching new decodes mid-swipe and drains on resume', () async {
      final started = <String>[];
      final queue = ReaderPrefetchQueue(
        loader: (url) async {
          started.add(url);
        },
        maxConcurrency: 2,
      );

      queue.setPaused(true);
      expect(queue.isPaused, isTrue);

      queue.schedule(
        anchorIndex: 0,
        requests: const [
          PrefetchRequest(pageIndex: 2, url: 'https://img/p2.jpg'),
          PrefetchRequest(pageIndex: 3, url: 'https://img/p3.jpg'),
        ],
      );
      await Future<void>.delayed(Duration.zero);
      expect(started, isEmpty);
      expect(queue.pendingCount, 2);

      queue.setPaused(false);
      await Future<void>.delayed(Duration.zero);
      expect(started, ['https://img/p2.jpg', 'https://img/p3.jpg']);
      queue.dispose();
    });
  });

  group('Edge slots: PREVIOUS tile shows missing chapter gap notice', () {
    testWidgets('rawIndex 0 prevInfo resolves first chapter index and displays missing chapters', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _NoopStore(),
        localProgress: LocalProgressStore(),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ],
          child: MaterialApp(
            home: ReaderScreen(
              entry: const SourceEntry(
                sourceId: 'gap_src',
                key: 'g1',
                title: 'Gap Title',
                coverUrl: '',
              ),
              source: _GapChaptersSource(),
              initialChapterIndex: 1, // Chapter 4 (Chapters 2 & 3 missing!)
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Swipe backward onto the PREVIOUS transition tile between Ch. 1 and Ch. 4.
      await tester.fling(
        find.byType(MangaPagedViewer),
        const Offset(300, 0),
        1800,
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('PREVIOUS'), findsOneWidget);
      expect(find.text('Missing 2 chapters'), findsOneWidget);
    });
  });

  group('BackupFileIO SAF virtual URI & directory picker handling', () {
    late List<int> validBackupBytes;

    setUp(() {
      validBackupBytes = gzipBackup(
        encodeMihonBackup(
          MihonBackup(),
          komaPayloadJson:
              '{"schemaVersion":1,"exportedAt":"2026-12-30T00:00:00Z","bookmarks":[]}',
        ),
      );
    });

    test('finalizeSavedUri accepts Android scheme-less SAF virtual paths without throwing', () async {
      final safUri = Uri.parse(
        '/document/primary:Download/koma-backup-20261230-0939.tachibk',
      );
      expect(BackupFileIO.isAndroidSafVirtualUri(safUri), isTrue);

      final result = await BackupFileIO.finalizeSavedUri(
        safUri,
        validBackupBytes,
        isAndroidOverride: true,
      );
      expect(result, safUri.toString());
    });

    test('finalizeSavedUri accepts content:// URIs and validates real file:// outputs', () async {
      final contentUri = Uri.parse(
        'content://com.android.externalstorage.documents/document/primary%3ADownload%2Fbackup.tachibk',
      );
      expect(
        await BackupFileIO.finalizeSavedUri(
          contentUri,
          validBackupBytes,
          isAndroidOverride: true,
        ),
        contentUri.toString(),
      );

      final tmpDir = await Directory.systemTemp.createTemp('koma_backup_io_');
      addTearDown(() => tmpDir.delete(recursive: true));

      final existingFile =
          File('${tmpDir.path}${Platform.pathSeparator}ok.tachibk')
            ..writeAsBytesSync(validBackupBytes);
      expect(
        await BackupFileIO.finalizeSavedUri(
          Uri.file(existingFile.path),
          validBackupBytes,
          isAndroidOverride: false,
        ),
        existingFile.path,
      );

      final missingFile =
          File('${tmpDir.path}${Platform.pathSeparator}missing.tachibk');
      await expectLater(
        BackupFileIO.finalizeSavedUri(
          Uri.file(missingFile.path),
          validBackupBytes,
          isAndroidOverride: false,
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('resolvePickedDirectoryUri returns directory paths and SAF tree URIs without reading them as files', () async {
      final tmpDir = await Directory.systemTemp.createTemp('koma_backup_dir_');
      addTearDown(() => tmpDir.delete(recursive: true));

      expect(
        BackupFileIO.resolvePickedDirectoryUri(Uri.file(tmpDir.path)),
        tmpDir.path,
      );
      final safTree = Uri.parse('/tree/primary:Download/KomaBackups');
      expect(
        BackupFileIO.resolvePickedDirectoryUri(safTree),
        safTree.toString(),
      );
      final contentTree = Uri.parse(
        'content://com.android.externalstorage.documents/tree/primary%3ABackups',
      );
      expect(
        BackupFileIO.resolvePickedDirectoryUri(contentTree),
        contentTree.toString(),
      );
    });
  });
}
