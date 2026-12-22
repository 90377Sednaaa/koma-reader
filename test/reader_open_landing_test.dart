// test/reader_open_landing_test.dart
//
// Opening a chapter must land on its FIRST page.
//
// Two failures used to make every open look finished:
//  * the vertical strip was mounted on a fresh ScrollController whose
//    `initialScrollOffset` was consumed before the sliver had an extent, so
//    the jump was clamped away and the strip rested on an edge tile - the
//    backward "START OF BOOK" slot, or the trailing FINISHED tile once the
//    extent estimate overshot;
//  * `_onVerticalScroll` read that transient geometry as `atEnd`, dispatched
//    the chain's last tile (the FINISHED panel) and stored its last page as
//    the reading position - which then made the NEXT open resume there.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Three chapters of [pageCount] pages each.
class _PageSource extends ChapterSource {
  _PageSource({this.pageCount = 3});

  final int pageCount;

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
        for (var i = 1; i <= 3; i++)
          Chapter(
              id: 'c$i',
              number: i.toDouble(),
              title: 'Chapter $i',
              publishedAt: DateTime(2025, 2, 4 + i, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => [
        for (var i = 0; i < pageCount; i++)
          'https://example.com/p${chapter.id}-$i.jpg'
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
}

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<(ReaderScreenState, BookmarkProvider)> _pump(
  WidgetTester tester, {
  bool vertical = true,
  int initialChapterIndex = 0,
  int resumePage = 0,
  int pageCount = 3,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(
      vertical ? {'reader_mode': 'vertical'} : {});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeStore(), localProgress: LocalProgressStore());
  addTearDown(bookmarks.dispose);
  await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
    value: bookmarks,
    child: MaterialApp(
      home: ReaderScreen(
        source: _PageSource(pageCount: pageCount),
        entry: _entry,
        // Detail always hands over its cached list, so the reader opens the
        // chapter immediately - before the saved reading mode has been
        // resolved. That ordering is what used to lose the vertical landing.
        initialChapters: [
          for (var i = 1; i <= 3; i++)
            Chapter(
                id: 'c$i',
                number: i.toDouble(),
                title: 'Chapter $i',
                publishedAt: DateTime(2025, 2, 4 + i, 9, 30)),
        ],
        initialChapterIndex: initialChapterIndex,
        resumePage: resumePage,
      ),
    ),
  ));
  await _settle(tester);
  return (tester.state<ReaderScreenState>(find.byType(ReaderScreen)), bookmarks);
}

/// No transition tile may be on screen right after an open: neither the
/// backward "START OF BOOK" slot nor the trailing "FINISHED" panel.
void _expectOnARealPage() {
  expect(find.text('FINISHED'), findsNothing,
      reason: 'the trailing transition tile must not be the landing spot');
  expect(find.text('START OF BOOK'), findsNothing,
      reason: 'the backward slot must not be the landing spot');
}

void main() {
  group('vertical open', () {
    testWidgets('the first chapter lands on page 1', (tester) async {
      final (state, _) = await _pump(tester);
      expect(state.debugChapterIndex, 0);
      expect(state.debugPageIndex, 0);
      _expectOnARealPage();
      expect(find.text('1/3'), findsOneWidget);
    });

    testWidgets('a later chapter lands on its page 1', (tester) async {
      final (state, _) = await _pump(tester, initialChapterIndex: 1);
      expect(state.debugChapterIndex, 1);
      expect(state.debugPageIndex, 0);
      _expectOnARealPage();
      expect(find.text('1/3'), findsOneWidget);
    });

    testWidgets('the last chapter lands on its page 1', (tester) async {
      final (state, _) = await _pump(tester, initialChapterIndex: 2);
      expect(state.debugChapterIndex, 2);
      expect(state.debugPageIndex, 0);
      _expectOnARealPage();
    });

    testWidgets('a long chapter lands on page 1 too', (tester) async {
      final (state, _) = await _pump(tester, pageCount: 40);
      expect(state.debugPageIndex, 0);
      _expectOnARealPage();
    });

    testWidgets('opening does not mark the chapter completed', (tester) async {
      final (state, bookmarks) = await _pump(tester);
      state.handlePopForTest();
      await _settle(tester);
      final progress = bookmarks.progressFor('mdS1');
      expect(progress?.isChapterCompleted('c1') ?? false, isFalse,
          reason: 'page 1 of 3 is not the end of the chapter');
      expect(progress?.page, 0);
    });
  });

  group('paged open', () {
    testWidgets('lands on page 1 and not on a transition tile', (tester) async {
      final (state, _) = await _pump(tester, vertical: false);
      expect(state.debugPageIndex, 0);
      _expectOnARealPage();
      expect(find.text('1/3'), findsOneWidget);
    });
  });

  group('next chapter', () {
    testWidgets(
        'opening the next chapter from the FINISHED panel starts at its page 1',
        (tester) async {
      final (state, _) = await _pump(tester);
      // Rest on the trailing transition tile of chapter 1.
      state.debugJumpToPage(2);
      await _settle(tester);
      await state.debugOpenChapter(1);
      await _settle(tester);

      expect(state.debugChapterIndex, 1);
      expect(state.debugPageIndex, 0,
          reason: 'the next chapter starts at its first page');
      _expectOnARealPage();
    });

    testWidgets(
        'jumping forward from mid-chapter does not mark the chapter being '
        'left as read', (tester) async {
      final (state, bookmarks) = await _pump(tester);
      expect(state.debugPageIndex, 0);

      // Page 1 of 3 -> pick chapter 2 from the chapter sheet.
      await state.debugOpenChapter(1);
      await _settle(tester);

      expect(state.debugChapterIndex, 1);
      expect(state.debugPageIndex, 0);
      state.handlePopForTest();
      await _settle(tester);

      final progress = bookmarks.progressFor('mdS1');
      expect(progress?.isChapterCompleted('c1') ?? false, isFalse,
          reason: 'only page 1 of chapter 1 was read');
    });
  });
}
