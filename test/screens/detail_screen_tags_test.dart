import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

class _FakeBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _NoopRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
          String uid, String trackerId) async =>
      const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async {}
}

class _StubWebViewController extends PlatformWebViewController {
  _StubWebViewController(super.params) : super.implementation();
}

class _StubWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
          PlatformWebViewControllerCreationParams params) =>
      _StubWebViewController(params);
}

class _OneChapterSource extends ChapterSource {
  @override
  String get id => 'src1';
  @override
  String get name => 'Source 1';
  @override
  String get keyPrefix => 's1';
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
          id: 'ch-1',
          title: 'Chapter 1: Dawn',
          number: 1,
          publishedAt: DateTime(2026, 1, 1),
        ),
      ];
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  testWidgets('Title details status row displays status and active source name without chapter count',
      (tester) async {
    const manga = Manga(
      id: 1,
      title: 'Solo Leveling',
      coverUrl: '',
      status: 'Ongoing',
      chapters: 200,
      volumes: 12,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: TitleBlockTestWidget(
            manga: manga,
            activeSourceName: 'MangaFire',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // Verify status and source name appear with bullet separator and white text
    final metaFinder = find.text('Ongoing  •  MangaFire  •  12 vol.');
    expect(metaFinder, findsOneWidget);
    expect(tester.widget<Text>(metaFinder).style?.color, Colors.white);
    // Verify comic title text is white for readability over cover backdrop
    final titleWidget = tester.widget<Text>(find.text('Solo Leveling'));
    expect(titleWidget.style?.color, Colors.white);
    // Verify number of chapters is NOT included in the status row
    expect(find.textContaining('200 ch.'), findsNothing);
  });

  testWidgets('TitleBlock uses dark high-contrast text under Light theme',
      (tester) async {
    const manga = Manga(
      id: 1,
      title: 'Solo Leveling',
      coverUrl: '',
      status: 'Ongoing',
      volumes: 12,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: TitleBlockTestWidget(
            manga: manga,
            activeSourceName: 'MangaFire',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final titleWidget = tester.widget<Text>(find.text('Solo Leveling'));
    expect(titleWidget.style?.color, AppTheme.lightPalette.textPrimary);
    expect(titleWidget.style?.color, isNot(Colors.white));

    final metaWidget = tester.widget<Text>(
      find.text('Ongoing  •  MangaFire  •  12 vol.'),
    );
    expect(metaWidget.style?.color, isNot(Colors.white));
    expect(
      metaWidget.style?.color,
      AppTheme.lightPalette.textPrimary.withValues(alpha: 0.78),
    );
  });

  testWidgets('OriginBadge renders not bold with unbolded bullet and neutral muted color',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: OriginBadgeTestWidget(
            label: 'Official',
            official: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final bullet = tester.widget<Text>(find.text('•'));
    expect(bullet.style?.fontWeight, FontWeight.w400);
    final text = tester.widget<Text>(find.text('Official'));
    expect(text.style?.fontWeight, FontWeight.w400);
    // Neutral muted text color (not bold, no accent/gradient)
    expect(text.style?.color, const Color(0xFF9AA0A6));
  });

  testWidgets('MangaDetailScreen Back clears chapter selection instead of popping',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    WebViewPlatform.instance = _StubWebViewPlatform();

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _NoopRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
    addTearDown(tracker.dispose);

    const entry = SourceEntry(
      sourceId: 'src1',
      key: 'key-1',
      title: 'PopScope Test',
      coverUrl: '',
    );
    final navKey = GlobalKey<NavigatorState>();

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [_OneChapterSource()]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          navigatorKey: navKey,
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(
                  PageRouteBuilder<void>(
                    pageBuilder: (_, _, _) => const MangaDetailScreen(),
                    settings: const RouteSettings(arguments: entry),
                    transitionDuration: Duration.zero,
                    reverseTransitionDuration: Duration.zero,
                  ),
                );
              });
              return const Scaffold(body: Text('Root'));
            },
          ),
        ),
      ),
    );

    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Long-press the chapter row to enter multi-selection mode.
    final chapterFinder = find.textContaining('Dawn');
    await tester.ensureVisible(chapterFinder);
    await tester.pump();
    expect(chapterFinder, findsOneWidget);
    await tester.longPress(chapterFinder);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const Key('selection_close_button')), findsOneWidget);

    // First Back clears selection and stays on MangaDetailScreen.
    // (Navigator.maybePop returns true whenever the route handles the pop
    // request, including when PopScope(canPop: false) intercepts it.)
    await navKey.currentState!.maybePop();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(MangaDetailScreen), findsOneWidget);
    expect(find.byKey(const Key('selection_close_button')), findsNothing);

    // Second Back pops back to Root.
    await navKey.currentState!.maybePop();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(MangaDetailScreen), findsNothing);
    expect(find.text('Root'), findsOneWidget);
  });
}
