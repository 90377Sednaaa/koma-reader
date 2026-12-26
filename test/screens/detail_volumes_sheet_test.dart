import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/chapter_view_options.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_number.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/chapter_ordering.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _VolumeSource extends ChapterSource {
  _VolumeSource(this._chapters);

  final List<Chapter> _chapters;

  @override
  String get id => 'vol_test';

  @override
  String get name => 'VolumeTestSource';

  @override
  String get keyPrefix => 'vt';

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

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
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => _chapters;

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('volume label and row formatting strip redundant Volume Chapter 0 noise',
      () {
    const vol3 = Chapter(
      id: 'v3',
      number: 0,
      title: 'Vol. 3 Chapter 0: Volume 3',
    );
    expect(vol3.volumeNumber, 3.0);
    expect(vol3.isVolumeRelease, isTrue);
    expect(vol3.label, 'Vol. 3');
    expect(chapterRowLabel(vol3, ChapterDisplayMode.sourceTitle), 'Vol. 3');
    expect(
      chapterRowLabel(vol3, ChapterDisplayMode.chapterNumber),
      'Volume 3',
    );

    const volWithSub = Chapter(
      id: 'v4',
      number: 0,
      title: 'Vol. 4: The Golden Age',
    );
    expect(
      chapterRowLabel(volWithSub, ChapterDisplayMode.sourceTitle),
      'Vol. 4 - The Golden Age',
    );

    expect(
      formatCompactChapterLabel(
        number: 0,
        title: 'Vol. 3 Chapter 0: Volume 3',
      ),
      'Vol. 3',
    );
  });

  testWidgets(
    'DetailScreen shows Vol. chip beside Unread, opens Volumes sheet in order, filters by volume, and renders Continue - Vol. 3',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final ordered = orderMihonChapters(const [
        MihonChapterRow(
          url: '/v4',
          name: 'Vol. 4 Chapter 0: Volume 4',
          nativeNumber: 0.0,
          dateUpload: 1700000000000,
        ),
        MihonChapterRow(
          url: '/v1',
          name: 'Vol. 1 Chapter 0: Volume 1',
          nativeNumber: 0.0,
          dateUpload: 1700000000000,
        ),
        MihonChapterRow(
          url: '/v3',
          name: 'Vol. 3 Chapter 0: Volume 3',
          nativeNumber: 0.0,
          dateUpload: 1700000000000,
        ),
        MihonChapterRow(
          url: '/v2',
          name: 'Vol. 2 Chapter 0: Volume 2',
          nativeNumber: 0.0,
          dateUpload: 1700000000000,
        ),
      ]);

      final source = _VolumeSource(ordered);
      final catalog = CatalogProvider(chapterSources: [source]);
      addTearDown(catalog.dispose);

      final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);
      await bookmarks.ensureLocalProgressLoaded();

      final backingTokens = <String, String>{};
      final tracker = TrackerProvider(
        uid: 'local',
        bookmarks: bookmarks,
        repository: LocalTrackerRepository(),
        tokenStore: TrackerTokenStore(
          read: (k) async => backingTokens[k],
          write: (k, v) async =>
              v == null ? backingTokens.remove(k) : backingTokens[k] = v,
          delete: (k) async => backingTokens.remove(k),
        ),
      );
      addTearDown(tracker.dispose);

      const entry = SourceEntry(
        sourceId: 'vol_test',
        key: 'series_1',
        title: 'Volume Manga',
        coverUrl: '',
      );

      // Seed reading progress on Vol. 3 with a legacy raw label to verify FAB formatting.
      await bookmarks.saveProgress(
        manga: const Manga(id: 0, title: 'Volume Manga', coverUrl: ''),
        keyOverride: 'vtseries_1',
        sourceId: source.id,
        sourceKey: entry.key,
        chapterId: '/v3',
        chapterLabel: 'Vol. 3 Chapter 0: Volume 3',
        chapterIndex: 2,
        page: 8,
        totalPages: 180,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: tracker),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(arguments: entry),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // FAB shows clean "Continue - Vol. 3" instead of "Continue - Vol. 3 Chapter 0: Volu..."
      expect(find.text('Continue - Vol. 3'), findsOneWidget);

      // Vol. chip sits right beside Unread.
      final volChip = find.byKey(const ValueKey('chapters_volume_chip'));
      expect(volChip, findsOneWidget);
      expect(find.text('Unread'), findsOneWidget);

      // Open the dedicated Volumes sheet.
      await tester.ensureVisible(volChip);
      await tester.tap(volChip);
      await tester.pumpAndSettle();

      expect(find.text('Volumes'), findsOneWidget);
      final vol1Y =
          tester.getTopLeft(find.byKey(const ValueKey('volume_sheet_item_1'))).dy;
      final vol2Y =
          tester.getTopLeft(find.byKey(const ValueKey('volume_sheet_item_2'))).dy;
      final vol3Y =
          tester.getTopLeft(find.byKey(const ValueKey('volume_sheet_item_3'))).dy;
      final vol4Y =
          tester.getTopLeft(find.byKey(const ValueKey('volume_sheet_item_4'))).dy;
      expect(vol1Y, lessThan(vol2Y));
      expect(vol2Y, lessThan(vol3Y));
      expect(vol3Y, lessThan(vol4Y));

      // Filter to Volume 3.
      await tester.tap(find.byKey(const ValueKey('volume_sheet_item_3')));
      await tester.pumpAndSettle();

      expect(find.text('1 of 4'), findsOneWidget);
      expect(
        find.descendant(of: volChip, matching: find.text('Vol. 3')),
        findsOneWidget,
      );

      // Reset clears volume filter.
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsOneWidget);
    },
  );
}
