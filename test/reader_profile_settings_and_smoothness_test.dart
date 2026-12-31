import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_double_tap_zoom_speed.dart';
import 'package:koma/models/reader_page_turn_feel.dart';
import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/models/reader_tap_zone_layout.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/profile/reader_settings_screen.dart';
import 'package:koma/screens/reader/edge_slots.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/screens/reader/tall_strip_splitter.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/reader_prefs_store.dart';

class _FakeBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}

  @override
  Future<void> deleteBookmark(String key) async {}
}

class _TestChapterSource extends ChapterSource {
  @override
  String get id => 'source_test';

  @override
  String get name => id;

  @override
  String get keyPrefix => 'md';

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1, title: 'Chapter 1'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 0; i < 6; i++) 'https://example.com/p$i.jpg',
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

const _testEntry = SourceEntry(
  sourceId: 'source_test',
  key: 'S1',
  title: 'Test Manga',
  coverUrl: '',
);

Future<void> _pumpReader(
  WidgetTester tester,
  Map<String, Object> prefs,
) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);

  final bookmarks = BookmarkProvider(
    uid: 'u',
    store: _FakeBookmarkStore(),
    localProgress: LocalProgressStore(),
  );
  addTearDown(bookmarks.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<BookmarkProvider>.value(
      value: bookmarks,
      child: MaterialApp(
        home: ReaderScreen(source: _TestChapterSource(), entry: _testEntry),
      ),
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('Controls tap sensitivity & double-tap zoom speed models/prefs', () {
    test('isWithinControlsTapZone respects sensitivity bounds', () {
      expect(
        isWithinControlsTapZone(
          normalized: const Offset(0.05, 0.05),
          sensitivity: 1.0,
        ),
        isTrue,
      );
      expect(
        isWithinControlsTapZone(
          normalized: const Offset(0.1, 0.5),
          sensitivity: 0.4,
        ),
        isFalse,
      );
      expect(
        isWithinControlsTapZone(
          normalized: const Offset(0.5, 0.5),
          sensitivity: 0.2,
        ),
        isTrue,
      );
    });

    test('resolveTapZoneAction shrinks menu band as sensitivity lowers', () {
      // At default sensitivity (1.0), x = 0.38 is inside the center menu band.
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.rightAndLeft,
          normalized: const Offset(0.38, 0.5),
          isRtl: false,
          invertTaps: false,
          controlsTapSensitivity: 1.0,
        ),
        TapZoneAction.menu,
      );
      // At low sensitivity (0.2), menu band is [0.466, 0.534], so x = 0.38 is prev.
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.rightAndLeft,
          normalized: const Offset(0.38, 0.5),
          isRtl: false,
          invertTaps: false,
          controlsTapSensitivity: 0.2,
        ),
        TapZoneAction.prev,
      );
      // Dead center stays menu even at lowest sensitivity.
      expect(
        resolveTapZoneAction(
          layout: ReaderTapZoneLayout.rightAndLeft,
          normalized: const Offset(0.5, 0.5),
          isRtl: false,
          invertTaps: false,
          controlsTapSensitivity: 0.2,
        ),
        TapZoneAction.menu,
      );
    });

    test('ReaderDoubleTapZoomSpeed durations and name parsing', () {
      expect(ReaderDoubleTapZoomSpeed.none.duration, Duration.zero);
      expect(
        ReaderDoubleTapZoomSpeed.normal.duration,
        const Duration(milliseconds: 380),
      );
      expect(
        ReaderDoubleTapZoomSpeed.fast.duration,
        const Duration(milliseconds: 240),
      );
      expect(
        readerDoubleTapZoomSpeedFromName('none'),
        ReaderDoubleTapZoomSpeed.none,
      );
      expect(
        readerDoubleTapZoomSpeedFromName('normal'),
        ReaderDoubleTapZoomSpeed.normal,
      );
      expect(
        readerDoubleTapZoomSpeedFromName('unknown'),
        ReaderDoubleTapZoomSpeed.fast,
      );
    });

    test('ReaderPrefsStore persists sensitivity and double-tap zoom speed',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = ReaderPrefsStore();
      await store.load();
      expect(store.controlsTapSensitivity, kDefaultControlsTapSensitivity);
      expect(store.doubleTapZoomSpeed, ReaderDoubleTapZoomSpeed.fast);

      await store.setControlsTapSensitivity(0.4);
      await store.setDoubleTapZoomSpeed(ReaderDoubleTapZoomSpeed.normal);

      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.controlsTapSensitivity, closeTo(0.4, 0.001));
      expect(reloaded.doubleTapZoomSpeed, ReaderDoubleTapZoomSpeed.normal);
    });
  });

  group('Performance & geometry spec fixes', () {
    test('TallStripCache distinguishes negative cache from removed entries', () {
      TallStripCache.clear();
      TallStripCache.putFiles('https://example.com/normal.jpg', null);
      expect(
        TallStripCache.containsFiles('https://example.com/normal.jpg'),
        isTrue,
      );
      expect(
        TallStripCache.peekFiles('https://example.com/normal.jpg'),
        isNull,
      );
      TallStripCache.removeFiles('https://example.com/normal.jpg');
      expect(
        TallStripCache.containsFiles('https://example.com/normal.jpg'),
        isFalse,
      );
    });

    test('MangaPageController originalSize uses 1:1 physical pixels, dynamic minZoom, and overflow pan',
        () {
      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);

      // 1200x1800 image on 400x800 dp screen at dpr=2.0 -> 600x900 dp logical.
      const viewport = Size(400, 800);
      ctrl.setImageGeometry(
        const Size(1200, 1800),
        ReaderScaleType.originalSize,
        devicePixelRatio: 2.0,
        viewportSize: viewport,
      );

      final fitted = MangaPageController.fittedContentSize(
        imageSize: const Size(1200, 1800),
        viewportSize: viewport,
        scaleType: ReaderScaleType.originalSize,
        devicePixelRatio: 2.0,
      );
      expect(fitted, const Size(600, 900));
      expect(ctrl.canPan(viewport), isTrue);
      expect(ctrl.isInteractionLocked, isTrue);
      // Fit-screen width is 400 / 600 = 0.6667 -> allows pinching out to 0.6667.
      expect(ctrl.minZoomFor(viewport), closeTo(400 / 600, 0.001));

      // Panning at 1.0x clamps to [-100..100] x [-50..50] instead of resetting to zero.
      ctrl.setTransform(
        zoom: 1.0,
        offset: const Offset(250, -250),
        viewportSize: viewport,
      );
      expect(ctrl.offset.dx, closeTo(100, 0.01));
      expect(ctrl.offset.dy, closeTo(-50, 0.01));
    });

    test('ChapterChainLayout allocates two adjacent slots for split spreads',
        () {
      const layout = ChapterChainLayout(
        chapters: [
          ChainChapter(chapterIndex: 0, pageCount: 3, splitPages: {1}),
        ],
        hasPrev: false,
        prevLabel: null,
        hasNext: false,
        nextLabel: null,
      );
      // 1 backward + 4 page slots (p0, p1h0, p1h1, p2) + 1 forward = 6
      expect(layout.itemCount, 6);
      expect(layout.resolve(1).pageIndex, 0);
      expect(layout.resolve(1).spreadHalf, isNull);
      expect(layout.resolve(2).pageIndex, 1);
      expect(layout.resolve(2).spreadHalf, 0);
      expect(layout.resolve(3).pageIndex, 1);
      expect(layout.resolve(3).spreadHalf, 1);
      expect(layout.resolve(4).pageIndex, 2);
      expect(layout.resolve(4).spreadHalf, isNull);

      expect(layout.rawIndexForPage(0, 0), 1);
      expect(layout.rawIndexForPage(0, 1, spreadHalf: 0), 2);
      expect(layout.rawIndexForPage(0, 1, spreadHalf: 1), 3);
      expect(layout.rawIndexForPage(0, 2), 4);
    });

    test('FastPageScrollPhysics uses Mihon ViewPager quintic ease-out with zero overshoot',
        () {
      const curve = MihonViewPagerCurve();
      // Exact AndroidX ViewPager quintic: f(0.5) = 1 - 0.5^5 = 0.96875
      expect(curve.transform(0.0), closeTo(0.0, 1e-6));
      expect(curve.transform(0.5), closeTo(0.96875, 1e-6));
      expect(curve.transform(1.0), closeTo(1.0, 1e-6));

      const physics = FastPageScrollPhysics(
        parent: ClampingScrollPhysics(),
        feel: ReaderPageTurnFeel.smooth,
      );
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 1200.0,
        pixels: 460.0, // page 1.15 (dragged 60px forward on 400px viewport)
        viewportDimension: 400.0,
        axisDirection: AxisDirection.right,
        devicePixelRatio: 2.0,
      );

      // Slow release (< 180 dp/s) before halfway snaps smoothly back to page 1 (400px).
      final snapBack = physics.createBallisticSimulation(metrics, 80.0);
      expect(snapBack, isA<PageSnapSpringSimulation>());
      final backSim = snapBack! as PageSnapSpringSimulation;
      expect(backSim.end, closeTo(400.0, 1e-6));
      expect(backSim.dx(0.0), closeTo(80.0, 1e-3));
      expect(backSim.isDone(0.8), isTrue);
      expect(backSim.x(0.8), closeTo(400.0, 1e-6));

      // Brisk flick (> 180 dp/s) commits forward to page 2 (800px) with zero overshoot.
      final flickForward = physics.createBallisticSimulation(metrics, 2600.0);
      expect(flickForward, isA<PageSnapSpringSimulation>());
      final fwdSim = flickForward! as PageSnapSpringSimulation;
      expect(fwdSim.end, closeTo(800.0, 1e-6));
      expect(fwdSim.dx(0.0), closeTo(2600.0, 1e-3));
      for (var i = 0; i <= 20; i++) {
        final t = 0.03 * i;
        final pos = fwdSim.x(t);
        expect(pos, greaterThanOrEqualTo(460.0));
        expect(pos, lessThanOrEqualTo(800.0));
      }
      // Faster flick progresses further at the same elapsed time.
      final fasterFlick = physics.createBallisticSimulation(metrics, 4500.0)!
          as PageSnapSpringSimulation;
      expect(fasterFlick.x(0.08), greaterThan(fwdSim.x(0.08)));
    });
  });

  group('Reader widget behavior for new settings and fixes', () {
    testWidgets('low controls tap sensitivity ignores edge taps when bars are hidden',
        (tester) async {
      await _pumpReader(tester, {
        'reader_mode': 'ltr',
        'reader_tap_paging': false,
        'reader_controls_tap_sensitivity': 0.2,
      });
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

      // Wait for initial overlay to auto-hide.
      await tester.pump(const Duration(seconds: 4));
      expect(state.debugOverlayVisible, isFalse);

      // Edge tap outside the center 20% box must NOT show the bars.
      await tester.tapAt(const Offset(30, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(state.debugOverlayVisible, isFalse);

      // Center tap inside the 20% box DOES show the bars.
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(state.debugOverlayVisible, isTrue);
    });

    testWidgets(
        'short aborted horizontal swipe (< 18dp touch slop) does NOT reveal top and bottom bars',
        (tester) async {
      await _pumpReader(tester, {
        'reader_mode': 'ltr',
        'reader_tap_paging': false,
        'reader_controls_tap_sensitivity': 1.0,
      });
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      await tester.pump(const Duration(seconds: 4));
      expect(state.debugOverlayVisible, isFalse);

      // Simulate a 14dp horizontal swipe (under Flutter's 18dp touch slop so
      // TapGestureRecognizer wins the arena) — drift guard must suppress bars.
      final gesture = await tester.startGesture(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(-14, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 350));
      expect(state.debugOverlayVisible, isFalse);

      // A genuine stationary center tap still reveals the bars.
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(state.debugOverlayVisible, isTrue);
    });

    testWidgets('double-tap zoom with No animation snaps immediately',
        (tester) async {
      await _pumpReader(tester, {
        'reader_mode': 'ltr',
        'reader_double_tap_zoom_speed': 'none',
      });
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      await tester.pump(const Duration(seconds: 4));

      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(); // single frame — no 240ms animation needed!

      expect(state.debugPagedScaleForPage(0), closeTo(2.0, 0.01));
      // Drain Flutter's internal 40ms double-tap recognizer countdown timer.
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('reader chrome uses solid dark surfaces with zero BackdropFilter passes',
        (tester) async {
      await _pumpReader(tester, {'reader_mode': 'ltr'});
      // Chrome starts hidden on chapter open: zero BackdropFilters mounted.
      expect(find.byType(BackdropFilter), findsNothing);

      // Tap center to reveal chrome -> still zero BackdropFilter GPU blur passes.
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(BackdropFilter), findsNothing);

      // Let 3s auto-hide timer + fade-out animation complete.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('vertical mode prefetch window on page 0 includes current + 1',
        (tester) async {
      await _pumpReader(tester, {'reader_mode': 'vertical'});
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(
        state.prefetchedImageUrls,
        contains('https://example.com/p1.jpg'),
      );
    });

    testWidgets('Profile ReaderSettingsScreen exposes sensitivity and double-tap speed controls',
        (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final store = ReaderPrefsStore();

      await tester.pumpWidget(
        MaterialApp(
          home: ReaderSettingsScreen(readerPrefsStore: store),
        ),
      );
      await tester.pumpAndSettle();

      // Double-tap animation speed pills exist and persist selection.
      final listScrollable = find.byType(Scrollable).first;
      final normalPill = find.byKey(
        const ValueKey('reader_double_tap_speed_normal'),
      );
      await tester.scrollUntilVisible(
        normalPill,
        200,
        scrollable: listScrollable,
      );
      await tester.ensureVisible(normalPill);
      await tester.pumpAndSettle();
      expect(normalPill, findsOneWidget);
      await tester.tap(normalPill);
      await tester.pumpAndSettle();
      expect(store.doubleTapZoomSpeed, ReaderDoubleTapZoomSpeed.normal);

      // Controls tap sensitivity slider exists under Navigation & Controls.
      final slider = find.byKey(
        const ValueKey('reader_controls_tap_sensitivity_slider'),
      );
      await tester.scrollUntilVisible(
        slider,
        200,
        scrollable: listScrollable,
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      expect(slider, findsOneWidget);
    });
  });
}
