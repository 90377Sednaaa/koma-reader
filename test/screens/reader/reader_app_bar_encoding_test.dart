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
import 'package:koma/theme/app_theme.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _TestChapterSource extends ChapterSource {
  @override
  String get id => 'source_alpha';
  @override
  String get name => 'SourceAlpha';
  @override
  String get keyPrefix => 'wc';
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
          publishedAt: DateTime(2025, 1, 1),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://example.com/p1.jpg', 'https://example.com/p2.jpg'];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
}

void main() {
  testWidgets('ReaderScreen app bar subtitle contains unicode bullet and no mojibake',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'horizontal'});
    final bookmarkProvider = BookmarkProvider(
      uid: 'test_uid',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    final entry = const SourceEntry(
      sourceId: 'source_alpha',
      key: 'test-manga',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<BookmarkProvider>.value(
        value: bookmarkProvider,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: ReaderScreen(
            source: _TestChapterSource(),
            entry: entry,
            initialChapterIndex: 0,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // Verify mojibake sequence â€¢ is NEVER present in any text widget
    expect(find.textContaining('â€¢'), findsNothing);

    // Verify proper unicode bullet • is rendered in the app bar subtitle
    expect(find.textContaining('•'), findsWidgets);
  });
}
