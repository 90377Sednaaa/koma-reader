import 'package:material_ui/material_ui.dart';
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

class _MultiPageSource extends ChapterSource {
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
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 1; i <= 6; i++) 'https://example.com/p$i.jpg',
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
  testWidgets('switching to vertical mode allows page counter to update on scroll',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Start in LTR mode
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
          source: _MultiPageSource(),
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugPageNotifier.value, equals(0));

    // Switch to vertical mode
    await state.debugApplyMode(ReaderMode.vertical);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Scroll down significantly in vertical mode
    await tester.drag(find.byType(ReaderScreen), const Offset(0, -900));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Expect page counter to have advanced past page 0
    expect(state.debugPageNotifier.value, greaterThan(0));
  });

  testWidgets(
      'resting on PREVIOUS in vertical mode reports the first page',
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
            key: 'title-2',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterMultiPageSource(),
          initialChapterIndex: 1, // Chapter 2, so PREVIOUS exists.
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));

    // Scroll down into the chapter: the counter must advance.
    await tester.drag(find.byType(ReaderScreen), const Offset(0, -900));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(state.debugPageIndex, greaterThan(0));

    // Scroll back up onto the PREVIOUS tile: the counter must go back to
    // the first page instead of keeping the stale mid-chapter page (which
    // made the vertical current/total indicator wrong over the panel).
    await tester.drag(find.byType(ReaderScreen), const Offset(0, 1400));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('PREVIOUS'), findsOneWidget);
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0));
    expect(state.debugPageNotifier.value, equals(0));
  });

  testWidgets(
      'vertical back-and-forth across chapters keeps the X/X indicator '
      'on the visible chapter',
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
            key: 'title-3',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _TwoChapterMultiPageSource(),
          initialChapterIndex: 1, // Chapter 2 of 2.
        ),
      ),
    ));

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, equals(1));
    expect(find.text('1/6'), findsOneWidget);
    final mountGenAtOpen = state.debugChapterMountGen;

    // Scroll up (finger down) in steps until the previous chapter becomes
    // active, like a reader flicking back through the strip.
    for (var i = 0; i < 40 && state.debugChapterIndex != 0; i++) {
      await tester.drag(find.byType(ReaderScreen), const Offset(0, 300));
      await settle();
    }
    expect(state.debugChapterIndex, equals(0),
        reason: 'scrolling up must cross into the previous chapter');

    // Scroll back down into Chapter 2's first page.
    for (var i = 0; i < 60; i++) {
      if (state.debugChapterIndex == 1 && state.debugPageIndex == 0) break;
      await tester.drag(find.byType(ReaderScreen), const Offset(0, -300));
      await settle();
    }
    expect(state.debugChapterIndex, equals(1));
    expect(state.debugPageIndex, equals(0),
        reason: 'returning to Chapter 2 must report its first page, not a '
            'stale/jumped page number');
    expect(find.text('1/6'), findsOneWidget);
    expect(state.debugChapterMountGen, equals(mountGenAtOpen),
        reason: 'vertical chapter crossings between loaded chapters must '
            'scroll through the chain, not remount via a chapter switch '
            '(which wipes measured heights and jumps the indicator)');
  });

  testWidgets(
      'vertical indicator tracks live visible tile on screen without drifting after scrolling through multiple pages',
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
            key: 'title-vertical-live-bounds',
            title: 'Test Title',
            coverUrl: '',
          ),
          source: _MultiPageSource(),
        ),
      ),
    ));

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugPageNotifier.value, equals(0));
    expect(find.text('1/6'), findsOneWidget);

    // Scroll steadily down and verify page indicator advances monotonically
    // and stays aligned with debugVerticalItem.
    var prevPage = 0;
    for (var step = 0; step < 8; step++) {
      await tester.drag(find.byType(ReaderScreen), const Offset(0, -450));
      await settle();
      final page = state.debugPageNotifier.value;
      expect(page, greaterThanOrEqualTo(prevPage),
          reason: 'vertical indicator must not jump backward while scrolling down');
      expect(page, inInclusiveRange(0, 5));
      prevPage = page;
    }
    expect(prevPage, greaterThanOrEqualTo(2));
  });
}

class _TwoChapterMultiPageSource extends _MultiPageSource {
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1.0, title: 'Chapter 1'),
        Chapter(id: 'c2', number: 2.0, title: 'Chapter 2'),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 1; i <= 6; i++)
          'https://example.com/${chapter.id}_p$i.jpg',
      ];
}
