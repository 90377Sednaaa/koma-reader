import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/unfold/unfold_archive_screen.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_pipeline.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/read_event_store.dart';
import 'package:koma/theme/app_theme.dart';

class _FakeFirestore extends BookmarkStore {
  _FakeFirestore(this.seeded);
  final List<Bookmark> seeded;

  @override
  Stream<List<Bookmark>> streamBookmarks() => Stream.value(seeded);
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MangaMetadataService.resetInstanceForTesting();
  });

  tearDown(() {
    MangaMetadataService.resetInstanceForTesting();
  });

  test(
    'buildKomaUnfold tallies top genres by chapters read and distinct series within target period',
    () {
      final period = UnfoldPeriod.monthly(year: 2026, month: 11);
      final bookmarks = <String, Bookmark>{
        'b1': Bookmark(key: 'b1', title: 'Action Hero'),
        'b2': Bookmark(key: 'b2', title: 'Sweet Romance'),
        'b3': Bookmark(key: 'b3', title: 'Old Read'),
      };
      final events = [
        // 3 chapters of b1 in Nov 2026
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 2, 10),
          bookmarkKey: 'b1',
          chapterId: 'c1',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 3, 10),
          bookmarkKey: 'b1',
          chapterId: 'c2',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 4, 10),
          bookmarkKey: 'b1',
          chapterId: 'c3',
        ),
        // 2 chapters of b2 in Nov 2026
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 5, 10),
          bookmarkKey: 'b2',
          chapterId: 'c1',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 6, 10),
          bookmarkKey: 'b2',
          chapterId: 'c2',
        ),
        // Out-of-period event (Oct 2026) -> must be excluded
        ReadEventEntry(
          timestamp: DateTime(2026, 10, 15, 10),
          bookmarkKey: 'b3',
          chapterId: 'c1',
        ),
      ];

      final data = buildKomaUnfold(
        period: period,
        events: events,
        bookmarks: bookmarks,
        genresByBookmarkKey: const {
          'b1': ['Action', 'action', 'Fantasy'],
          'b2': ['Romance', 'Action'],
          'b3': ['Horror'],
        },
      );

      expect(data.topGenres, hasLength(3));
      expect(data.topGenres[0].name, 'Action');
      expect(data.topGenres[0].chaptersRead, 5);
      expect(data.topGenres[0].seriesCount, 2);
      expect(data.topGenres[1].name, 'Fantasy');
      expect(data.topGenres[1].chaptersRead, 3);
      expect(data.topGenres[1].seriesCount, 1);
      expect(data.topGenres[2].name, 'Romance');
      expect(data.topGenres[2].chaptersRead, 2);
      expect(data.topGenres[2].seriesCount, 1);
    },
  );

  test(
    'resolveGenresForBookmarks reads cached AniList genres by key and normalized title',
    () {
      final metadata = MangaMetadataService();
      metadata.seedMetadata(
        const UnifiedMangaMetadata(
          id: 101,
          titleEnglish: 'Chainsaw Man',
          titleRomaji: 'Chainsaw Man',
          titleUserPreferred: 'Chainsaw Man',
          coverUrl: '',
          genres: ['Action', 'Supernatural'],
        ),
      );

      final bookmarks = <String, Bookmark>{
        'mhn1': Bookmark(
          key: 'mhn1',
          title: 'Chainsaw Man',
          sourceId: 'mihon_999',
          sourceKey: '/chainsaw-man',
        ),
        'unknown': Bookmark(
          key: 'unknown',
          title: 'Unindexed Indie Comic',
          sourceId: 'mihon_999',
          sourceKey: '/indie',
        ),
      };

      final resolved = resolveGenresForBookmarks(bookmarks, metadata);
      expect(resolved['mhn1'], ['Action', 'Supernatural']);
      expect(resolved.containsKey('unknown'), isFalse);
    },
  );

  testWidgets(
    'UnfoldArchiveScreen Reading Highlights displays Top genre row when genres are cached',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final metadata = MangaMetadataService();
      metadata.seedMetadata(
        const UnifiedMangaMetadata(
          id: 500,
          titleEnglish: 'Solo Leveling',
          titleRomaji: 'Solo Leveling',
          titleUserPreferred: 'Solo Leveling',
          coverUrl: '',
          genres: ['Action', 'Fantasy', 'Adventure'],
        ),
      );
      MangaMetadataService.instanceForTesting = metadata;

      final store = ReadEventStore();
      await store.record(DateTime(2026, 11, 2, 21), 'b1', 'c1');
      await store.record(DateTime(2026, 11, 3, 21), 'b1', 'c2');
      await store.record(DateTime(2026, 11, 4, 21), 'b1', 'c3');

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore([
          Bookmark(
            key: 'b1',
            title: 'Solo Leveling',
            sourceId: 'mihon_1',
            sourceKey: '/solo-leveling',
          ),
        ]),
        localProgress: LocalProgressStore(),
        readEvents: store,
      );
      bookmarks.startListening();
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: bookmarks,
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const KomaUnfoldArchiveScreen(
              initialYear: 2026,
              initialMonth: 11,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Reading Highlights'), findsOneWidget);
      expect(find.text('Top genre · Action'), findsOneWidget);
      expect(find.text('3 ch · Also Adventure, Fantasy'), findsOneWidget);
    },
  );
}
