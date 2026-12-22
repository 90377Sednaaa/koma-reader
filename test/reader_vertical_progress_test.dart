// test/reader_vertical_progress_test.dart
//
// Vertical (webtoon) reading used to write `page: 0` on every progress save.
// The strip tracked the page correctly and could restore one, but the write
// clamped it, so a reader who left while scrolling a strip resumed at the top
// and the chapter list never grew a "Page N" chip.
import 'dart:async';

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

class _FakeStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Two chapters of three pages each.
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
        for (var i = 1; i <= 2; i++)
          Chapter(
              id: 'c$i',
              number: i.toDouble(),
              title: 'Chapter $i',
              publishedAt: DateTime(2025, 2, 4 + i, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      [for (var i = 0; i < 3; i++) 'https://example.com/p${chapter.id}-$i.jpg'];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async {
    return const [];
  }

  @override
  Future<SourceFeedPage> discover(
      {int page = 1,
      SourceFeed feed = SourceFeed.latest,
      Map<String, dynamic> extraParams = const {}}) async {
    return const SourceFeedPage.empty();
  }
}

const _entry = SourceEntry(
    sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

/// Mounts the reader. [vertical] seeds the persisted mode preference, which is
/// what the reader reads on open; [resumePage] deep-links a page.
Future<BookmarkProvider> _pump(
  WidgetTester tester, {
  bool vertical = false,
  int resumePage = 0,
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
        source: _PageSource(),
        entry: _entry,
        initialChapterIndex: 0,
        resumePage: resumePage,
      ),
    ),
  ));
  await _settle(tester);
  return bookmarks;
}

void main() {
  testWidgets('vertical mode persists the real page, not page 0',
      (tester) async {
    final bookmarks = await _pump(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    // Read to page 2 in the paged gallery, then flip to the strip. The mode
    // switch re-anchors, so the strip is also resting on page 2.
    state.debugJumpToPage(1);
    await _settle(tester);
    expect(state.debugPageIndex, 1);

    await state.debugApplyMode(ReaderMode.vertical);
    await _settle(tester);
    expect(state.debugPageIndex, 1,
        reason: 'the switch anchors on the page being read');

    // Any save made from here on runs through the vertical clamp.
    state.handlePopForTest();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(bookmarks.progressFor('mdS1')?.page, 1,
        reason: 'vertical used to clamp every write to page 0');
  });

  testWidgets('vertical mode resumes the saved page instead of the top',
      (tester) async {
    await _pump(tester, vertical: true, resumePage: 2);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    expect(state.debugPageIndex, 2,
        reason: 'the strip mounts on the resumed page, not page 1');
    // Page 3 of 3 is on screen, so the counter agrees with the position.
    expect(find.text('3/3'), findsOneWidget);
  });

  testWidgets('a strip that restores a page keeps its position across modes',
      (tester) async {
    await _pump(tester, vertical: true, resumePage: 2);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugPageIndex, 2);

    await state.debugApplyMode(ReaderMode.ltr);
    await _settle(tester);
    expect(state.debugPageIndex, 2,
        reason: 'vertical -> paged reads the real page off the strip');

    await state.debugApplyMode(ReaderMode.vertical);
    await _settle(tester);
    expect(state.debugPageIndex, 2, reason: 'and back again');
  });

  testWidgets('completion is unaffected by the page that gets written',
      (tester) async {
    // Landing on the last page still completes the chapter in vertical mode;
    // the clamp never touched the completion decision, only the stored page.
    final bookmarks = await _pump(tester, vertical: true, resumePage: 2);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));

    state.handlePopForTest();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    final progress = bookmarks.progressFor('mdS1');
    expect(progress?.page, 2);
    expect(progress?.isChapterCompleted('c1'), isTrue);
  });
}
