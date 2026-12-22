import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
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

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<BookmarkProvider> _pumpVertical(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
    value: bookmarks,
    child: MaterialApp(home: ReaderScreen(source: _PageSource(), entry: _entry)),
  ));
  await _settle(tester);
  return bookmarks;
}

void main() {
  testWidgets('vertical mode advances to the next chapter at the end of the '
      'strip', (tester) async {
    final bookmarks = await _pumpVertical(tester);

    // Chapter one is open (its first page is under the viewport centre).
    expect(find.text('1/3'), findsOneWidget);

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, 0);

    // Scroll to the very bottom of the strip: the last tiles are the
    // finished-info tile and the next-chapter trigger.
    final list = find.byType(ListView);
    expect(list, findsOneWidget);
    await tester.fling(list, const Offset(0, -100000), 8000);
    await _settle(tester);
    await tester.fling(list, const Offset(0, -100000), 8000);
    await _settle(tester);

    // Chapter two opened.
    expect(state.debugChapterIndex, 1);

    final progress = bookmarks.progressFor('mdS1');
    expect(progress?.completedChapterIds, contains('c1'),
        reason: 'chapter one was completed before advancing to chapter two');
  });

  testWidgets('vertical mode measures the real page tile heights',
      (tester) async {
    await _pumpVertical(tester);

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    // The tiles report their rendered height, so the scroll-to-index
    // mapping follows the real geometry instead of a fixed estimate.
    expect(state.debugVerticalPageHeights, isNotEmpty);
    expect(state.debugVerticalPageHeights.every((h) => h > 0), isTrue);
  });

  testWidgets('vertical mode offers the page slider', (tester) async {
    await _pumpVertical(tester);

    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets('a chapter switch re-measures the new strip', (tester) async {
    await _pumpVertical(tester);
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugVerticalPageHeights, isNotEmpty);

    unawaited(state.debugOpenChapter(1));
    await _settle(tester);
    await tester.pump(const Duration(milliseconds: 900));

    expect(state.debugChapterIndex, 1);
    // Heights are dropped on the chapter boundary and reported again from
    // the new tiles instead of being carried over from chapter one.
    expect(state.debugVerticalPageHeights, isNotEmpty);
    expect(state.debugVerticalPageHeights.every((h) => h > 0), isTrue);
  });
}
