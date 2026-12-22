import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home/home_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/home_source_switcher_pill.dart';
import 'package:koma/widgets/koma_mark.dart';

class _EmptyBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}

  @override
  Future<void> deleteBookmark(String key) async {}
}

class _FailingSource extends ChapterSource {
  @override
  String get id => 'failing_source';

  @override
  String get name => 'Broken Source';

  @override
  String get keyPrefix => 'fs';

  @override
  String? get lastError => 'HTTP error 404';

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'HomeScreen shows only the Koma logo (no Koma text) and keeps the top bar on source errors',
      (tester) async {
    final catalog = CatalogProvider(chapterSources: [_FailingSource()]);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _EmptyBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    final updates = UpdatesProvider();
    addTearDown(() {
      catalog.dispose();
      bookmarks.dispose();
      updates.dispose();
    });

    await catalog.loadPrimarySource();
    await catalog.loadHome();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<UpdatesProvider>.value(value: updates),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(body: HomeScreen()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Error state is visible, and the top bar (logo, Feed/Discover, source switcher) stays mounted without the redundant search button.
    expect(find.text('Could not load the shelf'), findsOneWidget);
    expect(find.byType(KomaMark), findsOneWidget);
    expect(find.text('Koma'), findsNothing);
    expect(find.byType(HomeSourceSwitcherPill), findsOneWidget);
    expect(find.byKey(const ValueKey('home_mode_active_pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_quick_search_button')), findsNothing);
  });
}
