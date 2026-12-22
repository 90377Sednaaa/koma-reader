import 'dart:async';

import 'package:file/file.dart' as fs;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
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

class _TwoChapterSource extends ChapterSource {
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
        'https://example.com/${chapter.id}_p1.jpg',
        'https://example.com/${chapter.id}_p2.jpg',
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
  testWidgets('swiping forward on finishedInfo advances to next chapter (LTR)',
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
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));

    // Page 0 (raw index 1). Drag left to go to Page 1 (raw index 2).
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // On Page 1 (raw index 2). Drag left to go to finishedInfo (raw index 3).
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Verify finishedInfo is visible
    expect(find.text('FINISHED'), findsOneWidget);
    expect(state.debugChapterIndex, equals(0));

    // Now swipe forward on finishedInfo
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Check if chapter advanced to 1 (Chapter 2)
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // Swiping forward immediately advances to Page 1 of Chapter 2 (next panel) with zero freeze
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(1));
  });

  testWidgets('swiping forward on finishedInfo advances to next chapter (RTL)',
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
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));

    // In RTL, dragging right advances to next page
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('FINISHED'), findsOneWidget);
    expect(state.debugChapterIndex, equals(0));

    // Now swipe forward on finishedInfo (in RTL, swipe right)
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugChapterIndex, equals(1));
  });

  testWidgets(
      'Finished tile stays swipeable after edge-panning off a ZOOMED last page',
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
            key: 'title-zoom-end',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    final center = tester.getCenter(find.byType(ReaderScreen));

    // Page 0 -> Page 1 (the chapter's last page).
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugPageIndex, 1);

    // Double-tap near the right edge: zoomed and pinned at the right edge.
    final rightSide = Offset(center.dx + 180, center.dy);
    await tester.tapAt(rightSide);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(rightSide);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(1), isTrue);

    // Pull past the right edge -> lands on the Finished tile.
    final drag = await tester.startGesture(center);
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(const Offset(-24, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('FINISHED'), findsOneWidget);
    expect(state.debugChapterIndex, 0);

    // Swipe forward on the Finished tile: must reach Chapter 2.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1),
        reason: 'the zoom of the page behind the Finished tile must not lock '
            'the pager on a tile that has nothing to zoom');
  });

  testWidgets(
      'double-tapping on finishedInfo does not zoom hidden page or lock pager',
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
            key: 'title-dtap-end',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Advance onto finishedInfo.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('FINISHED'), findsOneWidget);

    // Double-tap on the Finished tile: must not zoom the hidden last page.
    final center = tester.getCenter(find.byType(ReaderScreen));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.isPageZoomed(1), isFalse);

    // Swiping forward must still reach Chapter 2.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
  });

  testWidgets(
      'tap paging on finishedInfo advances to next chapter even when next '
      'chapter is not preloaded yet', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'reader_mode': 'ltr',
      'reader_tap_paging': true,
    });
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
            key: 'title-tap-end',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _FlakyOnceSource(),
          pageCacheManager: _HangingCacheManager(),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Tap right edge twice: Page 0 -> Page 1 -> finishedInfo.
    await tester.tapAt(const Offset(360, 400));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.debugPageIndex, equals(1));
    await tester.tapAt(const Offset(360, 400));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('FINISHED'), findsOneWidget);
    expect(state.debugChapterIndex, equals(0));

    // Tap right edge on finishedInfo -> triggers switch to Chapter 2.
    await tester.tapAt(const Offset(360, 400));
    await tester.pump(const Duration(milliseconds: 350));
    for (var i = 0; i < 35; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));
  });

  testWidgets(
      'volume-down on finishedInfo advances to next chapter when unchained',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'reader_mode': 'ltr',
      'reader_volume_paging': true,
    });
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
            key: 'title-vol-end',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _FlakyOnceSource(),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Page 0 -> Page 1 -> finishedInfo.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('FINISHED'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.audioVolumeDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.audioVolumeDown);
    for (var i = 0; i < 35; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));
  });

  testWidgets(
      'swiping forward on finishedInfo advances when next chapter was '
      'buffered by _prebufferEntireNextChapter without a rebuild',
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
    final source = _FlakyThenPrebufferSource();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-prebuffer-drift',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: source,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Dismiss overlay so its 3s timer never triggers an unrelated rebuild.
    await tester.tapAt(tester.getCenter(find.byType(ReaderScreen)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));

    // Walk across the 7 pages of Ch 1; page 0..1 are before the 80% / tail-5
    // threshold, and _preloadNeighbors failed once at startup. On page 2
    // (7 - 5 = 2), _prebufferEntireNextChapter runs and populates _neighborUrls[1]
    // WITHOUT calling setState().
    for (var p = 0; p < 7; p++) {
      await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    expect(find.text('FINISHED'), findsOneWidget);
    expect(state.debugChapterIndex, equals(0));

    // Swipe forward on Finished: must advance to Chapter 2!
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));
  });

  testWidgets(
      'swiping forward on finishedInfo still advances when the next chapter '
      'was cached without a rebuild (slow image warm-up)', (tester) async {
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
            key: 'title-hang',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
          pageCacheManager: _HangingCacheManager(),
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));

    // Page 0 -> Page 1 -> finishedInfo.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('FINISHED'), findsOneWidget);
    expect(state.debugChapterIndex, equals(0));

    // Swipe forward on the Finished tile: it must reach Chapter 2.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));
  });

  testWidgets('swiping backward on prevInfo advances to previous chapter (LTR)',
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
          initialChapterIndex: 1, // Start on Chapter 2
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));

    // Page 0 is raw index 1. Drag right to land on prevInfo (raw index 0).
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('PREVIOUS'), findsOneWidget);

    // Swipe backward on prevInfo (drag right in LTR)
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugChapterIndex, equals(0));
  });

  testWidgets('swiping backward on prevInfo advances to previous chapter (RTL)',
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
          initialChapterIndex: 1, // Start on Chapter 2
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));

    // In RTL, page 0 is raw index 1. Drag left to land on prevInfo (raw index 0).
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('PREVIOUS'), findsOneWidget);

    // Swipe backward on prevInfo (drag left in RTL)
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugChapterIndex, equals(0));
  });

  testWidgets('pulling up on finishedInfo advances to next chapter (Vertical)',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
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
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));

    // Scroll down to the bottom
    for (var i = 0; i < 5; i++) {
      await tester.drag(find.byType(ReaderScreen), const Offset(0, -600));
      for (var j = 0; j < 5; j++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // Now pull up past the bottom
    await tester.drag(find.byType(ReaderScreen), const Offset(0, -300));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugChapterIndex, equals(1));
  });

  testWidgets('pulling down on prevInfo switches to previous chapter (Vertical)',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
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
          initialChapterIndex: 1, // Start on Chapter 2
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));

    // Scroll up onto prevInfo (offset 800 -> ~200) without overscrolling yet.
    await tester.drag(find.byType(ReaderScreen), const Offset(0, 600));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('PREVIOUS'), findsOneWidget);
    expect(state.debugChapterIndex, equals(1));

    // Now scroll past the 800px PREVIOUS tile into Chapter 1
    await tester.drag(find.byType(ReaderScreen), const Offset(0, 500));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.drag(find.byType(ReaderScreen), const Offset(0, 500));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugChapterIndex, equals(0));
  });

  testWidgets(
      'transition tile shows Next with title forward, and flips to PREVIOUS / Current when swiping back from next chapter',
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
            key: 'title-titled',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TitledTwoChapterSource(),
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));

    // Page 0 -> Page 1 -> finishedInfo tile
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('FINISHED'), findsOneWidget);
    expect(find.text('Ch. 113'), findsOneWidget);
    expect(find.text('Next: Ch. 114 - The Arrival'), findsOneWidget);
    expect(find.text('Swipe to read next chapter'), findsNothing);

    // Swipe forward into Ch. 114 Page 1, then Page 2.
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugPageIndex, equals(1));

    // Swipe back to Page 1 of Ch. 114, then back onto the inter-chapter tile.
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugPageIndex, equals(0));

    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('PREVIOUS'), findsOneWidget);
    expect(find.text('Ch. 113'), findsOneWidget);
    expect(find.text('Current: Ch. 114 - The Arrival'), findsOneWidget);
    expect(find.text('FINISHED'), findsNothing);
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));
  });

  testWidgets(
      'swiping backward on prevInfo switches immediately even while next-chapter image warm-up hangs',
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
            key: 'title-prev-hang',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _ThreeChapterSource(),
          initialChapterIndex: 1, // Middle chapter so both next & prev exist
          pageCacheManager: _HangingCacheManager(),
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));

    // Swipe right onto prevInfo (raw index 0).
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('PREVIOUS'), findsOneWidget);

    // Swipe right again on prevInfo -> switches straight to Chapter 1.
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugChapterIndex, equals(0));
  });

  testWidgets(
      'previous chapter page list is requested at open even while the '
      'next-chapter page list hangs',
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
    final source = _HangingNextPageListSource();
    addTearDown(source.releaseNext);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-prev-at-open',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: source,
          initialChapterIndex: 1,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));
    expect(source.pageCalls, containsAll(<String>['c3', 'c1']),
        reason: 'both neighbour page lists must start at open so a fast '
            'swipe in either direction right after opening is already warm');
  });

  testWidgets(
      'fast back-and-forth across PREVIOUS/FINISHED crosses chapters by '
      'paging without remounting the pager (LTR)',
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
            key: 'title-back-forth',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _ThreeChapterSource(),
          initialChapterIndex: 1,
        ),
      ),
    ));

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> swipe(Offset delta) async {
      await tester.drag(find.byType(ReaderScreen), delta);
      await settle();
    }

    await settle();
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));
    final mountGenAtOpen = state.debugChapterMountGen;

    // Back onto PREVIOUS, then back again into Chapter 1's last page.
    await swipe(const Offset(300, 0));
    expect(find.text('PREVIOUS'), findsOneWidget);
    await swipe(const Offset(300, 0));
    expect(state.debugChapterIndex, equals(0));
    expect(state.debugPageIndex, equals(1),
        reason: 'stepping back lands on the previous chapter last page');

    // Immediate forward bounce from Chapter 1's last page keeps PREVIOUS
    // (2-page hysteresis), then crosses back into Chapter 2 page 0.
    await swipe(const Offset(-300, 0));
    expect(find.text('PREVIOUS'), findsOneWidget);
    await swipe(const Offset(-300, 0));
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // And back once more, fast.
    await swipe(const Offset(300, 0));
    await swipe(const Offset(300, 0));
    expect(state.debugChapterIndex, equals(0));

    expect(state.debugChapterMountGen, equals(mountGenAtOpen),
        reason: 'crossing between already-loaded chapters must page '
            'through the chain (Mihon-style), not remount the pager via '
            'the edge-trigger chapter switch');
  });

  testWidgets(
      'initial chapter open never flashes START OF BOOK or PREVIOUS on Frame 1',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final (mode, chapterIdx, forbidden) in const [
      ('ltr', 0, 'START OF BOOK'),
      ('ltr', 1, 'PREVIOUS'),
      ('vertical', 1, 'PREVIOUS'),
    ]) {
      SharedPreferences.setMockInitialValues({'reader_mode': mode});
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
            key: ValueKey('open_${mode}_$chapterIdx'),
            entry: const SourceEntry(
              sourceId: 'source_beta',
              key: 'title-no-flash',
              title: 'Test Title',
              coverUrl: '',
            ),
            source: _TwoChapterSource(),
            initialChapterIndex: chapterIdx,
          ),
        ),
      ));

      // Pump one frame at a time and assert the backward transition tile is
      // never visible on ANY frame (including the very first frame the pager
      // or vertical list mounts).
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.text(forbidden, skipOffstage: true),
          findsNothing,
          reason: '$mode ch $chapterIdx flashed $forbidden on frame $i',
        );
      }
      final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
      expect(state.debugChapterIndex, equals(chapterIdx));
      expect(state.debugPageIndex, equals(0));
    }
  });

  testWidgets(
      'landing on PREVIOUS requests previous chapter pages even while the '
      'next-chapter page list hangs (fast swipe right after open)',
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
    final source = _HangingNextPageListSource();
    addTearDown(source.releaseNext);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-prev-kick',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: source,
          initialChapterIndex: 1,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));
    expect(source.pageCalls, contains('c3'),
        reason: 'next chapter preload started at open');

    // One fast swipe back lands on PREVIOUS...
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('PREVIOUS'), findsOneWidget);

    // ...and the destination page list must already be in flight: Mihon
    // requests it from `onTransitionSelected`, so the confirming swipe does
    // not start the fetch cold and the reader never feels locked on the
    // panel while an unrelated next-chapter fetch hangs.
    expect(source.pageCalls, contains('c1'),
        reason: 'PREVIOUS landing must request the previous chapter pages '
            'immediately, without waiting for the next-chapter fetch');
  });

  // Pumps frame-by-frame until the pager is mounted on the opened chapter,
  // then returns WITHOUT extra settle pumps -- the fast first swipe a
  // reader makes right after opening/landing.
  Future<ReaderScreenState> openImmediate(
    WidgetTester tester, {
    required String mode,
    required int chapter,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': mode});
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
          key: ValueKey('open-immediate-$mode-$chapter'),
          entry: const SourceEntry(
            sourceId: 'source_beta',
            key: 'title-immediate',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterSource(),
          initialChapterIndex: chapter,
        ),
      ),
    ));
    ReaderScreenState? state;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(MangaPagedViewer).evaluate().isNotEmpty) {
        state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
        if (state.debugPagerPage != null) break;
      }
    }
    return state!;
  }

  Future<void> frames(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('immediate back-swipe after open lands on PREVIOUS (LTR+RTL)',
      (tester) async {
    for (final mode in ['ltr', 'rtl']) {
      final back = Offset(mode == 'rtl' ? -300 : 300, 0);
      final state = await openImmediate(tester, mode: mode, chapter: 1);
      expect(state.debugChapterIndex, equals(1));
      expect(state.debugPageIndex, equals(0));

      // No settle pumps since the chapter applied: the very first swipe
      // back must already page to the PREVIOUS tile.
      await tester.drag(find.byType(ReaderScreen), back);
      await frames(tester, 40);
      expect(find.text('PREVIOUS'), findsOneWidget,
          reason: '$mode: first swipe back after open must reach PREVIOUS');
      expect(state.debugPageIndex, equals(0));
    }
  });

  testWidgets(
      'immediate next-swipe after crossing to next chapter page 1 '
      'reaches page 2', (tester) async {
    final state = await openImmediate(tester, mode: 'ltr', chapter: 0);
    await frames(tester, 40);

    // Last page of Ch1, FINISHED, then Ch2 page 1 (settled crossings).
    await tester.fling(
        find.byType(ReaderScreen), const Offset(-300, 0), 1200);
    await frames(tester, 40);
    expect(state.debugPageIndex, equals(1));
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    await frames(tester, 40);
    expect(find.text('FINISHED'), findsOneWidget);
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    await frames(tester, 40);
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // The reported failure: the first swipe toward page 2 right after
    // landing on page 1 must move (no swallowed first swipe).
    await tester.drag(find.byType(ReaderScreen), const Offset(-300, 0));
    await frames(tester, 40);
    expect(state.debugPageIndex, equals(1),
        reason: 'first swipe after landing on next chapter page 1 must '
            'reach page 2');
  });

  testWidgets(
      'transition panel uses 2-page hysteresis (FINISHED stays until Ch 2 page 2; PREVIOUS stays until Ch 1 second-to-last page)',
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
            key: 'title-hysteresis',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _MultiPageTwoChapterSource(),
        ),
      ),
    ));

    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> swipe(Offset delta) async {
      await tester.drag(find.byType(ReaderScreen), delta);
      await settle();
    }

    await settle();
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(0));
    expect(state.debugPageIndex, equals(0));

    // Ch 1 (1/3 -> 2/3 -> 3/3 -> [FINISHED])
    await swipe(const Offset(-300, 0));
    await swipe(const Offset(-300, 0));
    expect(state.debugPageIndex, equals(2));
    await swipe(const Offset(-300, 0));
    expect(find.text('FINISHED'), findsOneWidget);

    // [FINISHED] -> Ch 2 (1/3)
    await swipe(const Offset(-300, 0));
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // Swiping back from Ch 2 (1/3) still shows FINISHED (not PREVIOUS yet)
    await swipe(const Offset(300, 0));
    expect(find.text('FINISHED'), findsOneWidget);
    expect(find.text('PREVIOUS'), findsNothing);

    // Back to Ch 1 (3/3), forward to transition -> still FINISHED -> Ch 2 (1/3)
    await swipe(const Offset(300, 0));
    expect(state.debugChapterIndex, equals(0));
    expect(state.debugPageIndex, equals(2));
    await swipe(const Offset(-300, 0));
    expect(find.text('FINISHED'), findsOneWidget);
    await swipe(const Offset(-300, 0));
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // Advance to Ch 2 (2/3) -> commits forward, flipping transition to PREVIOUS
    await swipe(const Offset(-300, 0));
    expect(state.debugPageIndex, equals(1));

    // 2 swipes back: Ch 2 (2/3) -> Ch 2 (1/3) -> [PREVIOUS]
    await swipe(const Offset(300, 0));
    expect(state.debugPageIndex, equals(0));
    await swipe(const Offset(300, 0));
    expect(find.text('PREVIOUS'), findsOneWidget);
    expect(find.text('FINISHED'), findsNothing);

    // Back into Ch 1 (3/3): immediate swipe next still shows PREVIOUS
    await swipe(const Offset(300, 0));
    expect(state.debugChapterIndex, equals(0));
    expect(state.debugPageIndex, equals(2));
    await swipe(const Offset(-300, 0));
    expect(find.text('PREVIOUS'), findsOneWidget);

    // Back to Ch 1 (3/3) -> Ch 1 (2/3) commits backward -> flips back to FINISHED
    await swipe(const Offset(300, 0));
    await swipe(const Offset(300, 0));
    expect(state.debugChapterIndex, equals(0));
    expect(state.debugPageIndex, equals(1));

    // 2 swipes next: Ch 1 (2/3) -> Ch 1 (3/3) -> [FINISHED]
    await swipe(const Offset(-300, 0));
    await swipe(const Offset(-300, 0));
    expect(find.text('FINISHED'), findsOneWidget);
    expect(find.text('PREVIOUS'), findsNothing);
  });

  testWidgets(
      'previous chapter finishing while resting on PREVIOUS remaps onto Ch 1/Ch 2 transition instead of START OF BOOK',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
    final source = _DelayedPrevChapterSource();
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
            key: 'title-delayed-prev',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: source,
          initialChapterIndex: 1,
        ),
      ),
    ));

    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // Swipe back to PREVIOUS (raw 0) BEFORE Ch 1's page list finishes loading.
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    await settle();
    expect(find.text('PREVIOUS'), findsOneWidget);

    // Now Ch 1 finishes loading and joins the front of the chain.
    source.releasePrev();
    await settle();

    // Must still be on PREVIOUS (NOT trapped on START OF BOOK at raw 0!).
    expect(find.text('PREVIOUS'), findsOneWidget);
    expect(find.text('START OF BOOK'), findsNothing);

    // One swipe back now lands on Chapter 1's last page without blocking.
    await tester.drag(find.byType(ReaderScreen), const Offset(300, 0));
    await settle();
    expect(state.debugChapterIndex, equals(0));
    expect(state.debugPageIndex, equals(1));
  });
}

class _ThreeChapterSource extends _TwoChapterSource {
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1.0, title: 'Chapter 1'),
        Chapter(id: 'c2', number: 2.0, title: 'Chapter 2'),
        Chapter(id: 'c3', number: 3.0, title: 'Chapter 3'),
      ];
}

/// The NEXT chapter's page list never resolves until [releaseNext]; records
/// every `pages()` call so tests can assert which fetches have started.
class _HangingNextPageListSource extends _ThreeChapterSource {
  final List<String> pageCalls = [];
  final Completer<void> _release = Completer<void>();

  void releaseNext() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    pageCalls.add(chapter.id);
    if (chapter.id == 'c3') await _release.future;
    return super.pages(chapter);
  }
}

/// Never finishes a download: page images stay loading forever, so the
/// reader's next-chapter warm-up (which awaits image precaching before it
/// rebuilds) never completes - while the next chapter's page LIST is
/// already cached.
class _HangingCacheManager implements BaseCacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    await Completer<void>().future;
  }

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async =>
      null;

  @override
  Future<FileInfo?> getFileFromMemory(String key) async => null;

  @override
  Stream<FileInfo> getFile(String url,
          {String? key, Map<String, String>? headers}) =>
      const Stream<FileInfo>.empty();

  @override
  Future<fs.File> getSingleFile(String url,
          {String? key, Map<String, String>? headers}) =>
      Future<fs.File>.error(StateError('not reached'));

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) =>
      Future<FileInfo>.error(StateError('not reached'));

  @override
  Future<fs.File> putFile(
    String url,
    Uint8List fileBytes, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) =>
      Future<fs.File>.error(StateError('not reached'));

  @override
  Future<fs.File> putFileStream(
    String url,
    Stream<List<int>> source, {
    String? key,
    String? eTag,
    Duration maxAge = const Duration(days: 30),
    String fileExtension = 'file',
  }) =>
      Future<fs.File>.error(StateError('not reached'));

  @override
  Future<void> removeFile(String key) async {}
  @override
  Future<void> emptyCache() async {}
  @override
  Future<void> dispose() async {}
}

class _FlakyOnceSource extends _TwoChapterSource {
  int _c2Calls = 0;

  @override
  Future<List<String>> pages(Chapter chapter) async {
    if (chapter.id == 'c2') {
      _c2Calls++;
      if (_c2Calls == 1) {
        // Fails the initial single-flight preload so Ch 2 stays unchained
        // until the user manually triggers the switch.
        throw Exception('transient preload error');
      }
    }
    return super.pages(chapter);
  }
}

class _FlakyThenPrebufferSource extends _TwoChapterSource {
  int _c2Calls = 0;

  @override
  Future<List<String>> pages(Chapter chapter) async {
    if (chapter.id == 'c1') {
      return [
        for (var i = 1; i <= 7; i++) 'https://example.com/c1_p$i.jpg',
      ];
    }
    _c2Calls++;
    if (_c2Calls == 1) {
      throw Exception('transient preload error');
    }
    return super.pages(chapter);
  }
}

class _TitledTwoChapterSource extends _TwoChapterSource {
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c113', number: 113.0, title: 'Chapter 113'),
        Chapter(id: 'c114', number: 114.0, title: 'The Arrival'),
      ];
}

class _MultiPageTwoChapterSource extends _TwoChapterSource {
  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/${chapter.id}_p1.jpg',
        'https://example.com/${chapter.id}_p2.jpg',
        'https://example.com/${chapter.id}_p3.jpg',
      ];
}

class _DelayedPrevChapterSource extends _TwoChapterSource {
  final Completer<void> _releasePrev = Completer<void>();

  void releasePrev() {
    if (!_releasePrev.isCompleted) _releasePrev.complete();
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    if (chapter.id == 'c1') await _releasePrev.future;
    return super.pages(chapter);
  }
}
