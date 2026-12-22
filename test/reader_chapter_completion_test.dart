import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Two chapters of three pages each - enough to reach the end of chapter
/// one and swipe onto the next-chapter trigger.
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

const _key = 'mdS1'; // Bookmark.keyFor(prefix: 'md', key: 'S1')

Future<BookmarkProvider> _pump(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
    value: bookmarks,
    child: MaterialApp(home: ReaderScreen(source: _PageSource(), entry: _entry)),
  ));
  await _settle(tester);
  return bookmarks;
}

/// Fixed pumps only: the reader keeps a looping placeholder animation
/// running while images load (blocked in tests), so pumpAndSettle would
/// never settle. Two 300ms pumps cover page-list futures and the page
/// settle animation.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

/// One forward page-turn in LTR mode.
Future<void> _flingForward(WidgetTester tester) async {
  await tester.fling(find.byKey(const ValueKey('reader_gesture_catcher')),
      const Offset(-600, 0), 500);
  await _settle(tester);
}

/// System back: the PopScope funnels it through [_handlePop], which flushes
/// progress before popping - independent of the auto-hiding chrome.
Future<void> _tapBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _settle(tester);
}

void main() {
  testWidgets('finishing a chapter marks it read even when the reader '
      'advances to the next chapter', (tester) async {
    final bookmarks = await _pump(tester);
    expect(find.text('1 / 3'), findsOneWidget);

    // Read chapter one to its last page. Real test time between flings is
    // milliseconds, so every unforced save after the first is throttled -
    // exactly like a reader swiping through the final pages quickly.
    await _flingForward(tester);
    expect(find.text('2 / 3'), findsOneWidget);
    await _flingForward(tester);
    expect(find.text('3 / 3'), findsOneWidget);

    // Keep swiping: past the last page onto the finished-info tile, then
    // the next-chapter trigger fires and chapter two opens.
    await _flingForward(tester);
    for (var i = 0; i < 3 && find.text('1 / 3').evaluate().isEmpty; i++) {
      await _flingForward(tester);
    }
    expect(find.text('1 / 3'), findsOneWidget,
        reason: 'the next chapter opened');
    expect(find.text('3 / 3'), findsNothing);

    // Back out to the details screen.
    await _tapBack(tester);

    final progress = bookmarks.progressFor(_key);
    expect(progress, isNotNull);
    expect(progress!.completedChapterIds, contains('c1'),
        reason: 'chapter one was read to its final page before the switch');
    expect(progress.lastChapterId, 'c2',
        reason: 'the position landed on the newly opened chapter');
  });

  testWidgets('finishing a chapter marks it read when stopping on the last '
      'page and backing out', (tester) async {
    final bookmarks = await _pump(tester);

    await _flingForward(tester);
    await _flingForward(tester);
    expect(find.text('3 / 3'), findsOneWidget);

    await _tapBack(tester);

    final progress = bookmarks.progressFor(_key);
    expect(progress, isNotNull);
    expect(progress!.completedChapterIds, contains('c1'));
  });
}
