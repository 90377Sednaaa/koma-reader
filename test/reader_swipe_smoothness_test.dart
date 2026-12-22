import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/widgets/app_loader.dart';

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
        Chapter(
          id: 'c1',
          number: 1.0,
          title: 'Chapter 1',
          publishedAt: DateTime(2025, 2, 5, 9, 30),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/p1.jpg',
        'https://example.com/p2.jpg',
        'https://example.com/p3.jpg',
        'https://example.com/p4.jpg',
        'https://example.com/p5.jpg',
        'https://example.com/p6.jpg',
        'https://example.com/p7.jpg',
        'https://example.com/p8.jpg',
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

Widget _harness({required BookmarkProvider bookmarks}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
    ],
    child: MaterialApp(
      home: ReaderScreen(
        entry: const SourceEntry(
          sourceId: 'source_beta',
          key: 'title-1',
          title: 'Test Title',
          coverUrl: 'https://example.com/cover.jpg',
        ),
        source: _PageSource(),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'reader_mode_title-1': ReaderMode.ltr.name,
    });
  });

  /// A saved position on page index 5 of chapter 'c1' - the reader must
  /// resume there and warm the pages AROUND that landing spot.
  void seedProgressAtPage5() {
    SharedPreferences.setMockInitialValues({
      'reader_mode_title-1': ReaderMode.ltr.name,
      LocalProgressStore.storageKey: jsonEncode({
        'mdtitle-1': {
          'title': 'Test Title',
          'coverUrl': 'https://example.com/cover.jpg',
          'sourceId': 'source_beta',
          'sourceKey': 'title-1',
          'lastChapterId': 'c1',
          'lastChapterLabel': 'Chapter 1',
          'lastChapterIndex': 0,
          'page': 5,
          'totalPages': 8,
          'completedChapterIds': <String>[],
          'pinnedChapterId': '',
          'pinnedChapterIndex': 0,
          'status': '',
          'categories': <String>[],
          'updatedAt': DateTime(2026, 1, 1).toIso8601String(),
        },
      }),
    });
  }

  testWidgets(
      'MangaPagedViewer uses native PageScrollPhysics snapping without bouncing physics',
      (tester) async {
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    // Let chapter list + first page batch land
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    final galleryFinder = find.byType(MangaPagedViewer);
    expect(galleryFinder, findsOneWidget);

    final gallery = tester.widget<MangaPagedViewer>(galleryFinder);
    expect(gallery.scrollPhysics, isA<PageScrollPhysics>(),
        reason: 'MangaPagedViewer explicitly specifies PageScrollPhysics for crisp panel snapping');
  });

  testWidgets(
      'the next page is built before the reader swipes (Mihon offscreenPageLimit=1)',
      (tester) async {
    // Mihon's paged reader keeps the adjacent page alive
    // (ViewPager.offscreenPageLimit = 1), so the incoming page is already
    // built - and its image already requested - before the finger moves.
    // Flutter's equivalent is allowImplicitScrolling: true, which gives the
    // internal PageView a scrollCacheExtent of one viewport.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<List<int>> swipeAndReport({required bool allowImplicitScrolling}) async {
      final built = <int>[];
      final controllers = <int, MangaPageController>{};
      final pixel = MemoryImage(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
          'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MangaPagedViewer(
            itemCount: 10,
            allowImplicitScrolling: allowImplicitScrolling,
            itemBuilder: (context, index) {
              built.add(index);
              final ctrl =
                  controllers.putIfAbsent(index, MangaPageController.new);
              return MangaPageCanvas(
                imageProvider: pixel,
                controller: ctrl,
              );
            },
          ),
        ),
      ));
      await tester.pump();
      final before = built.length;

      await tester.drag(find.byType(MangaPagedViewer), const Offset(-300, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Bounded pumps, never pumpAndSettle: the reader's loaders loop
      // forever and would never settle.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      for (final c in controllers.values) {
        c.dispose();
      }
      return built.skip(before).toList();
    }

    // Without the flag the page being swiped to is built mid-swipe.
    final withoutFlag = await swipeAndReport(allowImplicitScrolling: false);
    expect(withoutFlag, contains(1),
        reason: 'baseline: the incoming page is built during the swipe');

    // With it, the incoming page is already there before the finger moves.
    final withFlag = await swipeAndReport(allowImplicitScrolling: true);
    expect(withFlag, isNot(contains(1)),
        reason: 'with Mihon\'s pattern the incoming page must already be built '
            'before the swipe starts');
  });

  testWidgets(
      'the reader gallery keeps the adjacent page alive',
      (tester) async {
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    final gallery = tester.widget<MangaPagedViewer>(
      find.byType(MangaPagedViewer),
    );
    expect(
      gallery.allowImplicitScrolling,
      isTrue,
      reason: 'the reader must keep the adjacent page alive, like Mihon\'s '
          'offscreenPageLimit = 1',
    );
  });

  testWidgets(
      'the image pipeline waits for the pager to settle',
      (tester) async {
    // Mihon does its preloading when the pager is IDLE. Starting the image
    // pipeline in the middle of the snap is what makes the page turn
    // stutter - and it stutters only when the images are not already
    // cached, which is the "sometimes smooth, sometimes lag" feel.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // The pager holds the adjacent page and requests it itself - the
    // prefetch must not download the same url a second time.
    expect(
      state.prefetchedImageUrls,
      isNot(contains('https://example.com/p2.jpg')),
      reason: 'the page the pager already holds must not be fetched twice',
    );
    expect(
      state.prefetchedImageUrls,
      contains('https://example.com/p3.jpg'),
      reason: 'the window starts beyond the page the pager holds',
    );

    await tester.drag(find.byType(MangaPagedViewer), const Offset(-300, 0));
    await tester.pump();
    // Mid-settle: the pipeline must not have started yet.
    expect(
      state.prefetchedImageUrls,
      isNot(contains('https://example.com/p8.jpg')),
      reason: 'the prefetch must not run while the page is still snapping '
          'into place',
    );
    // Let the pager come to rest.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      state.prefetchedImageUrls,
      contains('https://example.com/p8.jpg'),
      reason: 'the prefetch runs once the pager has settled',
    );
  });

  testWidgets(
      'the gallery page placeholder is static so a page turn never competes with a spinner',
      (tester) async {
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    final galleryFinder = find.byType(MangaPagedViewer);
    expect(galleryFinder, findsOneWidget);

    final gallery = tester.widget<MangaPagedViewer>(galleryFinder);
    expect(gallery.loadingBuilder, isNotNull);

    // The placeholder is the page the reader swipes INTO - a looping
    // animation there competes with the page-turn animation for raster
    // time, which is exactly what makes a turn feel heavy.
    final placeholder =
        gallery.loadingBuilder!(tester.element(galleryFinder), null);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: placeholder,
      ),
    );
    expect(find.byType(DotsLoader), findsNothing);
    expect(find.byType(ReaderPageLoading), findsOneWidget);
  });

  testWidgets(
      'resuming mid-chapter warms the pages AFTER the resume point',
      (tester) async {
    // The reader resumes on page 5 (index 5). The window that was warmed
    // while the live index still pointed at page 0 is the wrong one, so the
    // very first swipe of the session would land on an undecoded image.
    seedProgressAtPage5();
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(
      state.prefetchedImageUrls,
      containsAll(<String>[
        'https://example.com/p5.jpg',
        'https://example.com/p8.jpg',
      ]),
      reason: 'the window around the resume point (p5 behind, p8 beyond the '
          'pager-held adjacent p7) must be warm before the first swipe',
    );
    expect(
      state.prefetchedImageUrls,
      isNot(contains('https://example.com/p7.jpg')),
      reason: 'the adjacent page held by the pager must not be fetched twice',
    );
    expect(
      state.prefetchedImageUrls,
      isNot(contains('https://example.com/p3.jpg')),
      reason: 'opening directly at the resume point must not warm page 0',
    );
  });

  testWidgets(
      'Page swipe does not trigger selectionClick haptic feedback',
      (tester) async {
    final hapticCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall methodCall) async {
        if (methodCall.method == 'HapticFeedback.vibrate') {
          hapticCalls.add(methodCall.arguments as String? ?? '');
        }
        return null;
      },
    );

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    hapticCalls.clear();

    // Swipe from page 1 to page 2 (LTR drag left)
    await tester.drag(find.byType(MangaPagedViewer), const Offset(-300, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(hapticCalls.contains('HapticFeedbackType.selectionClick'), isFalse,
        reason: 'Regular page turns must never trigger haptic vibration delay');
  });

  testWidgets(
      'rapid consecutive swipes advance pages without dropping gestures',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugPagerPage, closeTo(1.0, 0.05),
        reason: 'initial page is 1 (shifted index 0 with 1 backward slot)');

    // Fast swipe 1: 1 -> 2
    await tester.fling(find.byType(MangaPagedViewer), const Offset(-300, 0), 2000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Fast swipe 2 immediately: 2 -> 3
    await tester.fling(find.byType(MangaPagedViewer), const Offset(-300, 0), 2000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.debugPagerPage, closeTo(3.0, 0.05),
        reason: 'rapid consecutive swipes must advance without dropping gestures');
  });

  testWidgets(
      'interrupting a settle with a fast reverse swipe returns to the '
      'previous page (mid-chapter, no zoom)',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugPageIndex, equals(0));

    // Fling forward, then interrupt the ballistic settle after 100ms with
    // a fast reverse flick: the new drag must take over from the fractional
    // position (anchor re-captured on drag start) and land back on page 0,
    // not snap forward to the interrupted settle target.
    await tester.fling(
        find.byType(MangaPagedViewer), const Offset(-300, 0), 1200);
    await tester.pump(const Duration(milliseconds: 100));
    // 200px of reverse travel from the fractional settle position lands
    // back in logical page 0's slot (a 300px flick would overshoot into
    // the backward transition slot, which is also correct paging).
    await tester.fling(find.byType(MangaPagedViewer), const Offset(200, 0), 1200);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugPageIndex, equals(0),
        reason: 'interrupting a settle with a reverse fling must turn back');
    expect(state.debugPagerPage, closeTo(1.0, 0.05));
  });

  testWidgets('rapid tap paging advances mid-chapter without dropping taps',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'reader_mode_title-1': ReaderMode.ltr.name,
      'reader_tap_paging': true,
    });
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(_harness(bookmarks: bookmarks));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugPageIndex, equals(0));

    for (var i = 0; i < 4; i++) {
      await tester.tapAt(const Offset(350, 400));
      await tester.pump(const Duration(milliseconds: 60));
    }
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugPageIndex, equals(4),
        reason: 'every rapid tap must advance one page (step retargeting)');
  });
}
