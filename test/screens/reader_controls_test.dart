import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/reader_mode.dart';
import 'package:koma/providers/bookmark_provider.dart';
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

class _TwoChapterSource extends ChapterSource {
  final int chapterCount;
  _TwoChapterSource({this.chapterCount = 3});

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
  Future<List<Chapter>> chapters(SourceEntry entry) async => List.generate(
        chapterCount,
        (i) => Chapter(
          id: 'c${i + 1}',
          number: (i + 1).toDouble(),
          title: 'Chapter ${i + 1}',
        ),
      );

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/p1.jpg',
        'https://example.com/p2.jpg',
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
  testWidgets('RTL mode inverts next and previous chapter skip buttons in bottom bar',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'rtl'});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-1',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
          initialChapterIndex: 1, // Chapter 2 (has prev and next)
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));

    await state.debugApplyMode(ReaderMode.rtl);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Wait for initial overlay to auto-hide
    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse);

    // Tap canvas to reveal overlay
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.debugOverlayVisible, isTrue);

    // In RTL, the LEFT skip button should be NEXT chapter (skip_previous_rounded)
    // and tapping it should advance to chapterIndex 2!
    final nextBtn = find.byKey(const ValueKey('reader_next_chapter_btn'));
    final prevBtn = find.byKey(const ValueKey('reader_prev_chapter_btn'));
    expect(nextBtn, findsOneWidget);
    expect(prevBtn, findsOneWidget);

    final nextPos = tester.getTopLeft(nextBtn);
    final prevPos = tester.getTopLeft(prevBtn);

    // Verify NEXT button is to the LEFT of PREV button in RTL
    expect(nextPos.dx, lessThan(prevPos.dx));

    // Tapping nextBtn should advance chapter to 2
    await tester.tap(nextBtn);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(2));
  });

  testWidgets('LTR mode keeps prev on left and next on right in bottom bar',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-1',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
          initialChapterIndex: 1, // Chapter 2
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));

    // Wait for initial overlay to auto-hide
    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse);

    // Tap canvas to reveal overlay
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.debugOverlayVisible, isTrue);

    final nextBtn = find.byKey(const ValueKey('reader_next_chapter_btn'));
    final prevBtn = find.byKey(const ValueKey('reader_prev_chapter_btn'));
    expect(nextBtn, findsOneWidget);
    expect(prevBtn, findsOneWidget);

    final nextPos = tester.getTopLeft(nextBtn);
    final prevPos = tester.getTopLeft(prevBtn);

    // In LTR, PREV button is to the LEFT of NEXT button
    expect(prevPos.dx, lessThan(nextPos.dx));

    // Tapping nextBtn advances chapter to 2
    await tester.tap(nextBtn);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(2));
  });

  testWidgets('Chapter drawer automatically scrolls to active chapter',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-1',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(chapterCount: 30),
          initialChapterIndex: 15, // Chapter 16
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(15));

    // Tap canvas to ensure overlay is visible
    if (!state.debugOverlayVisible) {
      await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
      await tester.pump(const Duration(milliseconds: 300));
    }

    // Find and tap chapters list button
    final chaptersBtn = find.byKey(const ValueKey('reader_chapters_btn'));
    expect(chaptersBtn, findsOneWidget);
    await tester.tap(chaptersBtn);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Verify the chapter sheet opened and the ScrollController is scrolled
    final scrollable = find.byType(Scrollable).last;
    final scrollPosition = tester.state<ScrollableState>(scrollable).position;
    expect(scrollPosition.pixels, greaterThan(200.0));
  });

  testWidgets('Reader slider prevents controls auto-hide while scrubbing',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-1',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
          initialChapterIndex: 0,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugOverlayVisible, isTrue);

    // Wait for initial overlay to auto-hide
    await tester.pump(const Duration(seconds: 4));
    expect(state.debugOverlayVisible, isFalse);

    // Tap canvas to reveal overlay
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.debugOverlayVisible, isTrue);

    // Find the slider
    final sliderFinder = find.byType(Slider);
    expect(sliderFinder, findsOneWidget);

    // Start a gesture on the slider
    final gesture = await tester.startGesture(tester.getCenter(sliderFinder));
    await tester.pump(const Duration(milliseconds: 100));

    // Pump for 4 seconds while holding the slider
    await tester.pump(const Duration(seconds: 4));
    // Overlay must STILL be visible!
    expect(state.debugOverlayVisible, isTrue);

    // Release slider
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));

    // Pump for 4 seconds after release
    await tester.pump(const Duration(seconds: 4));
    // Now it should auto-hide!
    expect(state.debugOverlayVisible, isFalse);
  });
}
