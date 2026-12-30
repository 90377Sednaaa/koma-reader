import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_background_color.dart';
import 'package:koma/models/reader_color_filter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/models/reader_page_turn_feel.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/edge_slots.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_image_decode.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/screens/reader/reader_settings_sheet.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_native_image_provider.dart';
import 'package:koma/services/reader_prefs_store.dart';

class _NoopBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _TwoChapterSource extends ChapterSource {
  @override
  String get id => 'test_src';
  @override
  String get name => 'Test';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
          id: 'c1',
          number: 1.0,
          title: 'Chapter 1',
          publishedAt: DateTime(2025, 1, 1),
        ),
        Chapter(
          id: 'c2',
          number: 2.0,
          title: 'Chapter 2',
          publishedAt: DateTime(2025, 1, 2),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/${chapter.id}/p1.jpg',
        'https://example.com/${chapter.id}/p2.jpg',
        'https://example.com/${chapter.id}/p3.jpg',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ReaderPageAspectRatioCache.clearForTesting();
  });

  group('Phase 1: Exact Mihon ViewPager snap physics', () {
    test('settle duration scales smoothly in snappy mode without zero-vel cliff or 1-frame teleport', () {
      // Full-page zero-velocity settle stays crisp at 150ms
      expect(
        FastPageScrollPhysics.computeSettleDurationSeconds(
          distancePixels: 400.0,
          viewportDimension: 400.0,
          velocity: 0.0,
          feel: ReaderPageTurnFeel.snappy,
        ),
        closeTo(0.150, 1e-6),
      );
      // 40% drag zero-velocity settle scales smoothly without a cliff
      final zero40 = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 160.0,
        viewportDimension: 400.0,
        velocity: 0.0,
        feel: ReaderPageTurnFeel.snappy,
      );
      expect(zero40, closeTo(0.105, 1e-3));
      // Moderate flick stays snappy instead of stalling at 600ms
      final moderateDuration = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 280.0,
        viewportDimension: 400.0,
        velocity: 1800.0,
        feel: ReaderPageTurnFeel.snappy,
      );
      expect(moderateDuration, lessThanOrEqualTo(0.210));
      expect(moderateDuration, greaterThanOrEqualTo(0.075));
      // Fast flick floors at 75ms instead of a 1-frame teleport
      final fastDuration = FastPageScrollPhysics.computeSettleDurationSeconds(
        distancePixels: 300.0,
        viewportDimension: 400.0,
        velocity: 8000.0,
        feel: ReaderPageTurnFeel.snappy,
      );
      expect(fastDuration, closeTo(0.075, 1e-6));
    });

    test('asymmetric 60% snap threshold uses drag-start page in both directions', () {
      FixedScrollMetrics metricsAt(double pixels) => FixedScrollMetrics(
            minScrollExtent: 0.0,
            maxScrollExtent: 1200.0,
            pixels: pixels,
            viewportDimension: 400.0,
            axisDirection: AxisDirection.right,
            devicePixelRatio: 3.0,
          );

      // Started on page 1 (400px), dragged forward 55% (620px) -> snaps BACK to page 1
      final forwardPhysics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 1,
        dragStartPixelsProvider: () => 400.0,
      );
      final snapBack55 = forwardPhysics.createBallisticSimulation(
        metricsAt(620.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(snapBack55.end, closeTo(400.0, 1e-6));

      // Dragged forward 62% (648px) -> commits to page 2 (800px)
      final commit62 = forwardPhysics.createBallisticSimulation(
        metricsAt(648.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(commit62.end, closeTo(800.0, 1e-6));

      // Started on page 2 (800px), dragged backward 55% (580px, page 1.45) -> snaps BACK to page 2
      final backwardPhysics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 2,
        dragStartPixelsProvider: () => 800.0,
      );
      final backSnap55 = backwardPhysics.createBallisticSimulation(
        metricsAt(580.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(backSnap55.end, closeTo(800.0, 1e-6));

      // Dragged backward 62% (552px, page 1.38) -> commits to page 1 (400px)
      final backCommit62 = backwardPhysics.createBallisticSimulation(
        metricsAt(552.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(backCommit62.end, closeTo(400.0, 1e-6));
    });

    test('fling commit requires > 400 logical px/s AND > 25dp total travel (7dp past touch slop)', () {
      FixedScrollMetrics metricsAt(double pixels) => FixedScrollMetrics(
            minScrollExtent: 0.0,
            maxScrollExtent: 1200.0,
            pixels: pixels,
            viewportDimension: 400.0,
            axisDirection: AxisDirection.right,
            devicePixelRatio: 3.0,
          );

      final physics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 1,
        dragStartPixelsProvider: () => 400.0,
      );

      // 350 dp/s is below Mihon's 400 dp/s threshold -> snaps back
      final lazyFlick = physics.createBallisticSimulation(
        metricsAt(440.0),
        350.0,
      )! as ViewPagerQuinticSimulation;
      expect(lazyFlick.end, closeTo(400.0, 1e-6));

      // 500 dp/s with only 4dp scroll delta (< 7dp past slop) -> snaps back
      final microNudge = physics.createBallisticSimulation(
        metricsAt(404.0),
        500.0,
      )! as ViewPagerQuinticSimulation;
      expect(microNudge.end, closeTo(400.0, 1e-6));

      // 500 dp/s (logical!) with 20dp scroll delta (> 7dp) -> commits forward even on 3x DPR
      final genuineFlick = physics.createBallisticSimulation(
        metricsAt(420.0),
        500.0,
      )! as ViewPagerQuinticSimulation;
      expect(genuineFlick.end, closeTo(800.0, 1e-6));

      // Fast 1-2 frame flick: finger moved 60dp from PointerDown (> 25dp),
      // even though post-touch-slop scroll pixels only moved 3dp -> MUST commit!
      final fastFlickPhysics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 1,
        dragStartPixelsProvider: () => 400.0,
        dragPointerTravelProvider: () => 60.0,
      );
      final fastForward = fastFlickPhysics.createBallisticSimulation(
        metricsAt(403.0),
        1200.0,
      )! as ViewPagerQuinticSimulation;
      expect(fastForward.end, closeTo(800.0, 1e-6));

      final fastBackward = fastFlickPhysics.createBallisticSimulation(
        metricsAt(397.0),
        -1200.0,
      )! as ViewPagerQuinticSimulation;
      expect(fastBackward.end, closeTo(0.0, 1e-6));

      // True micro-nudge (12dp total pointer travel < 25dp) still snaps back.
      final tinyNudgePhysics = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 1,
        dragStartPixelsProvider: () => 400.0,
        dragPointerTravelProvider: () => 12.0,
      );
      final tinyNudge = tinyNudgePhysics.createBallisticSimulation(
        metricsAt(403.0),
        500.0,
      )! as ViewPagerQuinticSimulation;
      expect(tinyNudge.end, closeTo(400.0, 1e-6));
    });

    test('lost release velocity falls back to the gesture wall-clock speed', () {
      FixedScrollMetrics metricsAt(double pixels) => FixedScrollMetrics(
            minScrollExtent: 0.0,
            maxScrollExtent: 1200.0,
            pixels: pixels,
            viewportDimension: 400.0,
            axisDirection: AxisDirection.right,
            devicePixelRatio: 3.0,
          );

      FastPageScrollPhysics physicsWith(double gestureVelocity) =>
          FastPageScrollPhysics(
            parent: const ClampingScrollPhysics(),
            dragStartPageProvider: () => 1,
            dragStartPixelsProvider: () => 400.0,
            dragPointerTravelProvider: () => 60.0,
            dragGestureVelocityProvider: () => gestureVelocity,
          );

      // Resampling left the framework velocity at 0, but the finger really did
      // travel 60dp at 1500dp/s -> must commit forward instead of gliding back.
      final rescued = physicsWith(1500.0).createBallisticSimulation(
        metricsAt(403.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(rescued.end, closeTo(800.0, 1e-6));

      final rescuedBackward = physicsWith(-1500.0).createBallisticSimulation(
        metricsAt(397.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(rescuedBackward.end, closeTo(0.0, 1e-6));

      // A slow drag is not rescued: 250dp/s stays under the commit threshold.
      final slowDrag = physicsWith(250.0).createBallisticSimulation(
        metricsAt(403.0),
        0.0,
      )! as ViewPagerQuinticSimulation;
      expect(slowDrag.end, closeTo(400.0, 1e-6));

      // The 25dp distance gate still applies to the fallback.
      final shortTwitch = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 1,
        dragStartPixelsProvider: () => 400.0,
        dragPointerTravelProvider: () => 12.0,
        dragGestureVelocityProvider: () => 1500.0,
      ).createBallisticSimulation(metricsAt(403.0), 0.0)!
          as ViewPagerQuinticSimulation;
      expect(shortTwitch.end, closeTo(400.0, 1e-6));

      // A trustworthy framework velocity always wins over the fallback.
      final frameworkWins = FastPageScrollPhysics(
        parent: const ClampingScrollPhysics(),
        dragStartPageProvider: () => 1,
        dragStartPixelsProvider: () => 400.0,
        dragPointerTravelProvider: () => 60.0,
        dragGestureVelocityProvider: () => -1500.0,
      ).createBallisticSimulation(metricsAt(403.0), 1200.0)!
          as ViewPagerQuinticSimulation;
      expect(frameworkWins.end, closeTo(800.0, 1e-6));
    });
  });

  group('Phase 2: Chapter transition toggle, preview decode & aspect ratios', () {
    test('ChapterChainLayout omits interstitial between loaded consecutive chapters when toggle is off', () {
      const chapters = [
        ChainChapter(chapterIndex: 0, pageCount: 3),
        ChainChapter(chapterIndex: 1, pageCount: 2),
      ];

      const withTransition = ChapterChainLayout(
        chapters: chapters,
        hasPrev: false,
        prevLabel: null,
        hasNext: true,
        nextLabel: 'Ch. 3',
        alwaysShowChapterTransition: true,
      );
      // 1 backward + (3 + 1) + (2 + 1) = 8
      expect(withTransition.itemCount, 8);
      expect(withTransition.resolve(4).slotKind, EdgeSlotKind.finishedInfo);
      expect(withTransition.startRawIndexForChapter(1), 5);

      const seamless = ChapterChainLayout(
        chapters: chapters,
        hasPrev: false,
        prevLabel: null,
        hasNext: true,
        nextLabel: 'Ch. 3',
        alwaysShowChapterTransition: false,
      );
      // 1 backward + 3 + 2 + 1 trailing = 7 (interstitial between ch0 and ch1 omitted)
      expect(seamless.itemCount, 7);
      expect(seamless.resolve(3).chapterIndex, 0);
      expect(seamless.resolve(3).pageIndex, 2);
      expect(seamless.resolve(4).isPage, isTrue);
      expect(seamless.resolve(4).chapterIndex, 1);
      expect(seamless.resolve(4).pageIndex, 0);
      expect(seamless.startRawIndexForChapter(1), 4);
      expect(seamless.resolve(6).slotKind, EdgeSlotKind.finishedInfo);

      // VerticalListLayout stays consistent when interstitial is omitted
      final vertical = VerticalListLayout(
        chainLayout: seamless,
        pageExtent: 500,
        slotExtent: 800,
      );
      // raw 0: slot (800), raw 1..3: ch0 pages (3*500=1500), raw 4: ch1 p0 starts at 2300
      expect(vertical.itemTop(4), 2300.0);
      expect(vertical.itemAt(2350.0), 4);

      // Gap between chapters preserves transition page even when toggle is off
      const withGap = ChapterChainLayout(
        chapters: chapters,
        hasPrev: false,
        prevLabel: null,
        hasNext: true,
        nextLabel: 'Ch. 3',
        alwaysShowChapterTransition: false,
        chapterGapAfterIndices: {0},
      );
      expect(withGap.itemCount, 8);
      expect(withGap.resolve(4).slotKind, EdgeSlotKind.finishedInfo);
    });

    test(
        'ChapterChainLayout with previous chapter loaded resolves prev pages '
        'before the current chapter and finds slots by kind+chapter', () {
      // Mihon viewerItems order: [prev pages][prev transition][curr pages]
      // with Koma's single leading slot (for the chapter before prev) in
      // front: raw0 prevInfo -> prev p0,p1 -> finishedInfo(prev) -> curr...
      const layout = ChapterChainLayout(
        chapters: [
          ChainChapter(chapterIndex: 1, pageCount: 2),
          ChainChapter(chapterIndex: 2, pageCount: 3),
        ],
        hasPrev: true,
        prevLabel: 'Ch. 1',
        hasNext: false,
        nextLabel: null,
        alwaysShowChapterTransition: true,
      );

      expect(layout.itemCount, 1 + (2 + 1) + (3 + 1));
      expect(layout.resolve(0).slotKind, EdgeSlotKind.prevInfo);
      expect(layout.resolve(0).neighborLabel, 'Ch. 1');
      expect(layout.resolve(1).isPage, isTrue);
      expect(layout.resolve(1).chapterIndex, 1);
      expect(layout.resolve(1).pageIndex, 0);
      expect(layout.resolve(2).pageIndex, 1);
      expect(layout.resolve(3).slotKind, EdgeSlotKind.finishedInfo);
      expect(layout.resolve(3).chapterIndex, 1);
      expect(layout.startRawIndexForChapter(2), 4);
      expect(layout.resolve(4).chapterIndex, 2);
      expect(layout.resolve(4).pageIndex, 0);

      expect(layout.rawIndexForSlotKind(EdgeSlotKind.prevInfo, -1), 0);
      expect(layout.rawIndexForSlotKind(EdgeSlotKind.finishedInfo, 1), 3);
      // No next chapter: the current chapter's trailing slot is the
      // dead-end, not a finishedInfo.
      expect(layout.rawIndexForSlotKind(EdgeSlotKind.finishedInfo, 2), isNull);
      expect(layout.rawIndexForSlotKind(EdgeSlotKind.deadEnd, 2), 7);
    });

    test('ReaderPrefsStore defaults and persists pageTransitions and alwaysShowChapterTransition', () async {
      final store = ReaderPrefsStore();
      await store.load();
      expect(store.pageTransitions, isTrue);
      expect(store.alwaysShowChapterTransition, isTrue);

      await store.setPageTransitions(false);
      await store.setAlwaysShowChapterTransition(false);

      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.pageTransitions, isFalse);
      expect(reloaded.alwaysShowChapterTransition, isFalse);
    });

    test('buildReaderPreviewImageProvider derives 200px preview and skips retries & memory images', () {
      final nativeFull = const MihonNativeImageProvider(
        sourceId: '1',
        url: 'https://example.com/1.jpg',
        maxWidth: 1620,
      );
      final nativePreview = buildReaderPreviewImageProvider(nativeFull);
      expect(nativePreview, isA<MihonNativeImageProvider>());
      expect(
        (nativePreview! as MihonNativeImageProvider).maxWidth,
        kReaderPreviewDecodeWidth,
      );

      final nativeRetry = const MihonNativeImageProvider(
        sourceId: '1',
        url: 'https://example.com/1.jpg',
        generation: 1,
        maxWidth: 1620,
      );
      expect(buildReaderPreviewImageProvider(nativeRetry), isNull);

      final resizedNet = ResizeImage.resizeIfNeeded(
        1620,
        null,
        const CachedNetworkImageProvider('https://example.com/2.jpg'),
      );
      final netPreview = buildReaderPreviewImageProvider(resizedNet);
      expect(netPreview, isA<ResizeImage>());
      expect((netPreview! as ResizeImage).width, kReaderPreviewDecodeWidth);

      final mem = MemoryImage(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
          'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );
      expect(buildReaderPreviewImageProvider(mem), isNull);
    });

    test('ReaderPageAspectRatioCache records and retrieves ratios per URL', () {
      expect(ReaderPageAspectRatioCache.peek('https://example.com/p.jpg'), isNull);
      ReaderPageAspectRatioCache.record(
        'https://example.com/p.jpg',
        width: 400,
        height: 1200,
      );
      expect(
        ReaderPageAspectRatioCache.peek('https://example.com/p.jpg'),
        closeTo(3.0, 0.001),
      );
    });

    testWidgets('MangaPageCanvas applies per-page ColorFiltered only when colorFilter is active', (tester) async {
      final pixel = MemoryImage(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
          'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );
      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MangaPageCanvas(
            imageProvider: pixel,
            controller: ctrl,
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const ValueKey('reader_color_filter_layer')), findsNothing);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MangaPageCanvas(
            imageProvider: pixel,
            controller: ctrl,
            colorFilter: ReaderColorFilter.grayscale.colorFilter,
          ),
        ),
      ));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('reader_color_filter_layer')),
        findsOneWidget,
      );
    });

    testWidgets('ReaderSettingsSheet exposes page & chapter transition toggles', (tester) async {
      bool? pageTransitionsOut;
      bool? chapterTransitionOut;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ReaderSettingsSheet(
            currentMode: ReaderMode.ltr,
            hasModeOverride: false,
            currentScaleType: ReaderScaleType.fitScreen,
            currentBackgroundColor: ReaderBackgroundColor.black,
            dim: 0,
            warmth: 0,
            showPageNumber: true,
            showBattery: false,
            showClock: false,
            tapPaging: false,
            invertTaps: false,
            volumePaging: false,
            invertVolume: false,
            pageTransitions: true,
            alwaysShowChapterTransition: true,
            onModeChanged: (_) {},
            onResetMode: () {},
            onScaleTypeChanged: (_) {},
            onBackgroundColorChanged: (_) {},
            onDimChanged: (_) {},
            onWarmthChanged: (_) {},
            onShowPageNumberChanged: (_) {},
            onShowBatteryChanged: (_) {},
            onShowClockChanged: (_) {},
            onTapPagingChanged: (_) {},
            onInvertTapsChanged: (_) {},
            onVolumePagingChanged: (_) {},
            onInvertVolumeChanged: (_) {},
            onPageTransitionsChanged: (v) => pageTransitionsOut = v,
            onAlwaysShowChapterTransitionChanged: (v) =>
                chapterTransitionOut = v,
          ),
        ),
      ));

      await tester.tap(find.text('Navigation'));
      await tester.pumpAndSettle();

      final pageSwitch =
          find.byKey(const ValueKey('reader_page_transitions_switch'));
      final chapterSwitch =
          find.byKey(const ValueKey('reader_chapter_transition_switch'));

      await tester.ensureVisible(pageSwitch);
      await tester.pumpAndSettle();
      await tester.tap(pageSwitch);
      await tester.pump();
      expect(pageTransitionsOut, isFalse);

      await tester.ensureVisible(chapterSwitch);
      await tester.pumpAndSettle();
      await tester.tap(chapterSwitch);
      await tester.pump();
      expect(chapterTransitionOut, isFalse);
    });

    testWidgets('ReaderScreen skips wall-clock touch resampling and detects test vs production binding', (tester) async {
      final before = GestureBinding.instance.resamplingEnabled;
      expect(
        ReaderScreenState.shouldEnableTouchResampling(WidgetsBinding.instance),
        isFalse,
      );
      expect(
        ReaderScreenState.isProductionBinding(WidgetsBinding.instance),
        isFalse,
      );
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _NoopBookmarkStore(),
        localProgress: LocalProgressStore(),
      );

      await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarks,
        child: MaterialApp(
          home: ReaderScreen(
            entry: const SourceEntry(
              sourceId: 'test_src',
              key: 't1',
              title: 'Test',
              coverUrl: 'https://example.com/c.jpg',
            ),
            source: _TwoChapterSource(),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 50));
      expect(GestureBinding.instance.resamplingEnabled, before);

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      expect(GestureBinding.instance.resamplingEnabled, before);
    });
  });
}
