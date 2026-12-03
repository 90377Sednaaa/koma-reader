import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _PageSource extends ChapterSource {
  @override
  String get id => 'source_beta';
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
        Chapter(id: 'c1', number: 1.0, title: 'Chapter 1'),
        Chapter(id: 'c2', number: 2.0, title: 'Chapter 2'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 1; i <= 8; i++) 'https://example.com/p$i.jpg',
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

Future<BookmarkProvider> _pumpReader(
  WidgetTester tester, {
  Map<String, Object> prefs = const {},
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  final bookmarks = BookmarkProvider(
    uid: 'u',
    store: _FakeFirestore(),
    localProgress: LocalProgressStore(),
  );
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks)
    ],
    child: MaterialApp(
      home: ReaderScreen(
        entry: const SourceEntry(
          sourceId: 'source_beta',
          key: 'title-1',
          title: 'Test Title',
          coverUrl: '',
        ),
        source: _PageSource(),
      ),
    ),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return bookmarks;
}

void main() {
  testWidgets('switching the reading mode keeps the current page',
      (tester) async {
    await _pumpReader(tester);

    // Move to page 3 so the switch has something to preserve.
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    state.debugJumpToPage(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('3/8'), findsOneWidget,
        reason: 'baseline: the reader is on page 3');

    // Switch to the vertical mode.
    await state.debugApplyMode(ReaderMode.vertical);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // And back to right-to-left.
    await state.debugApplyMode(ReaderMode.rtl);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('3/8'), findsOneWidget,
        reason: 'a mode switch must not send the reader back to the first page');
    // The page counter can lie after a rebuild (it only updates when the
    // pager REPORTS a change) - the pager's own position is the truth.
    expect(state.debugPagerPage, isNotNull);
    expect(state.debugPagerPage, closeTo(3, 0.01),
        reason: 'the pager must actually show page 3 after the switch');
  });

  testWidgets('switching the reading mode on the last page keeps the chapter',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Park on the LAST page of chapter 1 - the next-chapter trigger slot
    // sits right next to it.
    state.debugJumpToPage(7);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('8/8'), findsOneWidget);

    await state.debugApplyMode(ReaderMode.vertical);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await state.debugApplyMode(ReaderMode.rtl);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('8/8'), findsOneWidget,
        reason: 'a mode switch must not trigger the next-chapter slot');
    expect(find.text('1/8'), findsNothing,
        reason: 'the reader must not be thrown into the next chapter');
  });

  testWidgets('a double tap zooms the vertical strip', (tester) async {
    await _pumpReader(tester, prefs: {'reader_mode': 'vertical'});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.verticalZoom, 1.0);

    final center = tester.getCenter(find.byType(ListView));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));

    expect(state.verticalZoom, greaterThan(1.0),
        reason: 'a double tap must zoom the strip');
  });

  testWidgets('the paged pages have gestures enabled for native zoom and pan',
      (tester) async {
    await _pumpReader(tester);
    final views =
        tester.widgetList<MangaPageCanvas>(find.byType(MangaPageCanvas));
    expect(views, isNotEmpty);
    for (final view in views) {
      expect(view.disableGestures, isFalse,
          reason:
              'paged pages must have gestures enabled so pinch, pan, and double-tap zoom work natively');
    }
  });

  testWidgets('a double tap zooms the vertical strip where the reader tapped',
      (tester) async {
    await _pumpReader(tester, prefs: {'reader_mode': 'vertical'});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    double offset() {
      final scrollable =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
      return scrollable.position.pixels;
    }

    // Scroll down so the strip is not at the top, then double tap.
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final before = offset();
    expect(before, greaterThan(50), reason: 'baseline: the strip is scrolled');

    final center = tester.getCenter(find.byType(ListView));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.verticalZoom, greaterThan(1.0),
        reason: 'a double tap must zoom the strip');
    // The zoom is applied via 2D matrix transform and does not reset the
    // scroll position to 0 (top of strip).
    expect(offset(), greaterThan(50),
        reason: 'the strip must stay at its current scroll location');
    final transform = tester.widget<Transform>(find.ancestor(
      of: find.byType(ListView),
      matching: find.byType(Transform),
    ).first);
    expect(transform.transform.getMaxScaleOnAxis(), greaterThan(1.0),
        reason: 'transform matrix must scale the whole strip');
  });

  testWidgets(
      'a double tap toggles 2-step focal-point zoom in paged modes without flashing bars',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.isPageZoomed(0), isFalse);

    // Hide the opening overlay first so we can verify double-tap never flashes it back.
    final center = tester.getCenter(find.byType(MangaPagedViewer));
    await tester.tapAt(center);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.debugOverlayVisible, isFalse);

    // Double tap 1 at an off-center corner (180ms human spacing): 1x -> zoomed
    // with focal-point offset shifted toward the tapped corner, and bars stay hidden.
    final corner = center - const Offset(100, 150);
    await tester.tapAt(corner);
    await tester.pump(const Duration(milliseconds: 180));
    await tester.tapAt(corner);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(0), isTrue,
        reason: 'first double tap must zoom cleanly');
    expect(state.debugPagedScaleForPage(0), closeTo(2.0, 0.05));
    expect(state.debugPagedPositionForPage(0), isNot(Offset.zero),
        reason: 'off-center double tap must pan toward the tapped focal point');
    expect(state.debugOverlayVisible, isFalse,
        reason: 'double tap must never toggle/flash the top and bottom bars');

    // Double tap 2: zoomed -> 1x (smooth simultaneous interpolation, no snap-to-center)
    await tester.tapAt(corner);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(corner);
    await tester.pump(const Duration(milliseconds: 60));
    // Mid-animation: neither snapped to 1.0 nor jumped instantly to Offset.zero.
    expect(state.debugPagedScaleForPage(0), greaterThan(1.05));
    expect(state.debugPagedPositionForPage(0), isNot(Offset.zero));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(0), isFalse,
        reason: 'second double tap must reset back to initial fit scale');
    expect(state.debugPagedScaleForPage(0), closeTo(1.0, 0.01));
    expect(state.debugPagedPositionForPage(0), Offset.zero);
    expect(state.debugOverlayVisible, isFalse,
        reason: 'resetting zoom via double tap must never flash the bars');
  });

  testWidgets('a double tap zooms even when tap paging is enabled',
      (tester) async {
    await _pumpReader(tester, prefs: {'reader_tap_paging': true});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.isPageZoomed(0), isFalse);

    final center = tester.getCenter(find.byType(MangaPagedViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.isPageZoomed(0), isTrue,
        reason: 'tap paging must not prevent double tap zoom');
  });

  testWidgets('a zoomed strip owns the drag and glides after a one-finger pan',
      (tester) async {
    await _pumpReader(tester, prefs: {'reader_mode': 'vertical'});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    expect(tester.widget<ListView>(find.byType(ListView)).physics, isNull);

    final center = tester.getCenter(find.byType(ListView));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));

    expect(state.verticalZoom, greaterThan(1.0),
        reason: 'double tap must zoom the strip');
    // The raw Listener owns the pan while zoomed; letting the ListView
    // scroll as well moved the strip twice on one swipe.
    expect(tester.widget<ListView>(find.byType(ListView)).physics,
        isA<NeverScrollableScrollPhysics>());

    await tester.fling(find.byType(ListView), const Offset(-180, 0), 1400);
    await tester.pump();
    final atRelease = state.debugVerticalOffset.dx;
    await tester.pump(const Duration(milliseconds: 90));
    final afterGlide = state.debugVerticalOffset.dx;
    expect(afterGlide, lessThan(atRelease),
        reason: 'the zoomed strip must keep coasting after the finger lifts');
    // The pan can never leave the image edges.
    expect(afterGlide, greaterThanOrEqualTo(-400));

    // Zooming back out hands scrolling back to the list.
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<ListView>(find.byType(ListView)).physics, isNull);
  });

  testWidgets('a pinch zooms the whole strip, not one panel', (tester) async {
    await _pumpReader(tester, prefs: {'reader_mode': 'vertical'});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    final center = tester.getCenter(find.byType(ListView));
    final g1 = await tester.startGesture(center - const Offset(40, 0));
    final g2 = await tester.startGesture(center + const Offset(40, 0));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await g1.moveBy(const Offset(-10, 0));
      await g2.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 200));

    expect(state.verticalZoom, greaterThan(1.0),
        reason: 'a pinch must zoom the strip');
    // Every page tile is scaled, not just the one under the fingers.
    final scales = tester
        .widgetList<Transform>(find.byType(Transform))
        .map((t) => t.transform.getMaxScaleOnAxis())
        .where((s) => s > 1.0)
        .length;
    expect(scales, greaterThanOrEqualTo(1),
        reason: 'the strip is magnified as a whole');
  });

  testWidgets('custom double-tap zoom preference controls paged zoom factor',
      (tester) async {
    await _pumpReader(tester, prefs: {'reader_double_tap_zoom': 1.5});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    final center = tester.getCenter(find.byType(MangaPagedViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.isPageZoomed(0), isTrue);
    expect(state.debugPagedScaleForPage(0), closeTo(1.5, 0.05));
  });

  testWidgets('double tap works immediately after advancing to the next slide',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Advance directly to page 1 and immediately double-tap.
    state.debugJumpToPage(1);
    await tester.pump();
    expect(state.debugPageIndex, 1);

    final center = tester.getCenter(find.byType(MangaPagedViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.isPageZoomed(1), isTrue,
        reason: 'double tap on next slide must zoom without delay');
  });

  testWidgets('one-handed double-tap and drag continuously zooms paged view without flashing bars',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    final center = tester.getCenter(find.byType(MangaPagedViewer));

    // Hide opening chrome first so we prove drag-zoom never flashes bars back.
    await tester.tapAt(center);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.debugOverlayVisible, isFalse);

    // Tap 1 (quick tap)
    final tap1 = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 30));
    await tap1.up();
    await tester.pump(const Duration(milliseconds: 60));

    // Tap 2 held and dragged down -> continuous zoom in
    final tap2 = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 20));
    for (var i = 0; i < 10; i++) {
      await tap2.moveBy(const Offset(0, 16));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tap2.up();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.isPageZoomed(0), isTrue,
        reason: 'double-tap + vertical drag must zoom continuously');
    expect(state.debugPagedScaleForPage(0), greaterThan(1.4));
    expect(state.debugOverlayVisible, isFalse,
        reason: 'one-handed drag zoom must never flash the top/bottom bars');
  });

  testWidgets('dragging past the edge while zoomed turns to the next page (LTR)',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    final center = tester.getCenter(find.byType(MangaPagedViewer));

    // Double-tap near right edge so the page starts zoomed & pinned at the right edge.
    final rightSide = Offset(center.dx + 180, center.dy);
    await tester.tapAt(rightSide);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(rightSide);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(0), isTrue);
    expect(state.debugPageIndex, 0);

    // Pull left past the right edge -> turns to page 1.
    final drag = await tester.startGesture(center);
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(const Offset(-24, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.debugPageIndex, 1,
        reason: 'pulling past the right edge while zoomed must advance to next page');
  });

  testWidgets('dragging past the edge while zoomed turns to the next page (RTL)',
      (tester) async {
    await _pumpReader(tester, prefs: {'reader_mode': 'rtl'});
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    final center = tester.getCenter(find.byType(MangaPagedViewer));

    // Double-tap near left edge so the page starts zoomed & pinned at the left edge.
    final leftSide = Offset(center.dx - 180, center.dy);
    await tester.tapAt(leftSide);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(leftSide);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(0), isTrue);
    expect(state.debugPageIndex, 0);

    // Pull right past the left edge -> turns to page 1 in RTL.
    final drag = await tester.startGesture(center);
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(const Offset(24, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.debugPageIndex, 1,
        reason: 'pulling right past the left edge while zoomed must advance in RTL');
  });

  testWidgets(
      'returning to a previously zoomed page preserves its zoom within the ±3 page window',
      (tester) async {
    await _pumpReader(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    final center = tester.getCenter(find.byType(MangaPagedViewer));

    // Double-tap near right edge so page 0 starts zoomed & pinned at the right edge.
    final rightSide = Offset(center.dx + 180, center.dy);
    await tester.tapAt(rightSide);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(rightSide);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(0), isTrue);
    final zoomedScale = state.debugPagedScaleForPage(0);
    expect(zoomedScale, greaterThan(1.5));

    // Advance to page 1 without unzooming page 0.
    final dragNext = await tester.startGesture(center);
    for (var i = 0; i < 12; i++) {
      await dragNext.moveBy(const Offset(-24, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await dragNext.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.debugPageIndex, 1);

    // Swipe back to page 0 — page 0 must still be zoomed.
    final dragBack = await tester.startGesture(center);
    for (var i = 0; i < 12; i++) {
      await dragBack.moveBy(const Offset(24, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await dragBack.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.debugPageIndex, 0);
    expect(state.isPageZoomed(0), isTrue,
        reason: 'returning to a zoomed page must keep its zoom');
    expect(state.debugPagedScaleForPage(0), closeTo(zoomedScale, 0.05));
  });
}
