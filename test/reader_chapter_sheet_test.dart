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

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Three chapters of three pages each.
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
        for (var i = 1; i <= 3; i++)
          Chapter(
            id: 'c$i',
            number: i.toDouble(),
            title: 'Chapter $i',
            publishedAt: DateTime(2025, 2, 4 + i, 9, 30),
          ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      [for (var i = 0; i < 3; i++) 'https://example.com/p${chapter.id}-$i.jpg'];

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

/// `Bookmark.keyFor(prefix: 'md', key: 'S1')`.
const _key = 'mdS1';

void main() {
  testWidgets('chapter sheet marks finished chapters with a check',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'ltr'});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Chapter 1 is finished; the reader opens on chapter 2, so chapter 1 is
    // behind the reader and chapter 3 is still unread.
    final localStore = LocalProgressStore();
    await localStore.upsert(Bookmark(
      key: _key,
      title: 'Soloist',
      lastChapterId: 'c2',
      lastChapterIndex: 1,
      page: 0,
      totalPages: 3,
      completedChapterIds: ['c1'],
    ));

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: localStore,
    );
    addTearDown(bookmarks.dispose);

    await tester.pumpWidget(ChangeNotifierProvider<BookmarkProvider>.value(
      value: bookmarks,
      child: MaterialApp(
        home: ReaderScreen(
          source: _PageSource(),
          entry: _entry,
          initialChapterIndex: 1,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Chrome starts hidden on chapter open; tap center to reveal it first.
    await tester.tap(find.byKey(const ValueKey('reader_gesture_catcher')));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('reader_chapters_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Scope to the sheet's rows so chrome icons behind it cannot be counted.
    final leading = find.descendant(
      of: find.byType(ListTile),
      matching: find.byType(Icon),
    );
    final icons = tester.widgetList<Icon>(leading).toList();
    expect(icons.length, 3, reason: 'one leading icon per chapter row');

    // Row order follows the chapter list: finished, current, unread.
    expect(icons[0].icon, Icons.check_rounded);
    expect(icons[1].icon, Icons.play_arrow_rounded);
    expect(icons[2].icon, Icons.menu_book_rounded);
  });
}
