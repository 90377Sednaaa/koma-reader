import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/anilist/anilist_models.dart';
import 'package:koma/tracker/matching/import_runner.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
}

class _MemRepo implements TrackerRepository {
  final mappings = <String, TrackerMangaMapping>{};
  @override Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override Stream<TrackerAccount?> watchAccount(String uid, String trackerId) => const Stream.empty();
  @override Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override Future<void> deleteAccount(String uid, String trackerId) async {}
  @override Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) => const Stream.empty();
  @override Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async => mappings.values.toList();
  @override Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async => mappings[mapping.documentId] = mapping;
  @override Future<void> deleteMapping(String uid, String trackerId, int trackerMangaId) async => mappings.remove('anilist:$trackerMangaId');
}

class _CountingSource extends ChapterSource {
  _CountingSource(this.id, this.matchingTitles);
  @override final String id;
  final Set<String> matchingTitles;

  int activeQueries = 0;
  int maxObservedConcurrent = 0;

  @override String get name => id;
  @override String get keyPrefix => id.substring(0, 2);
  @override Map<String, String> get imageHeaders => const {};
  @override List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async {
    activeQueries++;
    if (activeQueries > maxObservedConcurrent) {
      maxObservedConcurrent = activeQueries;
    }
    // Small delay to simulate network latency and measure concurrency
    await Future<void>.delayed(const Duration(milliseconds: 25));
    activeQueries--;
    if (matchingTitles.contains(q.trim())) {
      return [SourceEntry(sourceId: id, key: 'k-${q.trim()}', title: q.trim(), coverUrl: '')];
    }
    return [];
  }

  @override Future<SourceFeedPage> discover({int page = 1, SourceFeed feed = SourceFeed.latest, Map<String, dynamic> extraParams = const {}}) async => const SourceFeedPage.empty();
  @override Future<List<Chapter>> chapters(SourceEntry e) async => const [];
  @override Future<List<String>> pages(Chapter c) async => const [];
  @override Future<SourceEntry> details(SourceEntry e) async => e;
}

AniListMediaListEntry makeMediaEntry(int id, String title) {
  return AniListMediaListEntry(
    id: id,
    statusRaw: 'CURRENT',
    progress: 1,
    progressVolumes: 0,
    score100: 80,
    notes: '',
    startedAt: null,
    completedAt: null,
    remoteUpdatedAt: DateTime(2026, 1, 1),
    media: AniListMedia(
      id: id,
      totalChapters: null,
      totalVolumes: null,
      titleRomaji: title,
      titleEnglish: title,
      titleNative: title,
      titleUserPreferred: title,
      synonyms: const [],
      coverUrl: '',
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemRepo repo;
  late BookmarkProvider bookmarks;
  late _CountingSource source;
  late CatalogProvider catalog;
  late TrackerProvider tracker;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    source = _CountingSource('source_alpha', {'Title 1', 'Title 2', 'Title 3', 'Title 4', 'Title 5'});
    catalog = CatalogProvider(chapterSources: [source]);
    tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      catalog: catalog,
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (_) async => 'tok',
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );
  });

  test('ImportRunner bounds concurrency to max 3 and imports matched titles', () async {
    final targets = List.generate(8, (i) => makeMediaEntry(100 + i, 'Title ${i + 1}'));

    final runner = ImportRunner(
      targets: targets,
      tracker: tracker,
      bookmarks: bookmarks,
      catalog: catalog,
      maxConcurrent: 3,
      politenessDelay: const Duration(milliseconds: 5),
    );

    final progressUpdates = <ImportProgress>[];
    final result = await runner.run(onProgress: progressUpdates.add);

    expect(source.maxObservedConcurrent <= 3, isTrue, reason: 'Concurrency must not exceed 3');
    // Titles 1..5 match, titles 6..8 do not match
    expect(result.imported.length, 5);
    expect(result.notFound.length, 3);
    expect(result.alreadyInLibrary.length, 0);

    // Verify progress was reported
    expect(progressUpdates.isNotEmpty, isTrue);
    expect(progressUpdates.last.isDone, isTrue);
    expect(progressUpdates.last.imported, 5);
    expect(progressUpdates.last.notFound, 3);
  });

  test('ImportRunner strictly deduplicates against existing library bookmarks and mappings', () async {
    // Stage an existing bookmark for Title 1
    await bookmarks.toggleEntry(
      key: 'wc:k-Title 1',
      sourceId: 'source_alpha',
      sourceKey: 'k-Title 1',
      title: 'Title 1',
      coverUrl: '',
    );

    // Stage an existing mapping for media 102 (Title 2)
    await tracker.restoreMappings([
      const TrackerMangaMapping(
        tracker: 'anilist',
        trackerMangaId: 102,
        bookmarkKey: 'wc:other',
        sourceId: 'source_alpha',
        sourceKey: 'other',
        titleSnapshot: 'Title 2',
        coverUrl: '',
        statusRaw: 'CURRENT',
        progress: 1,
        progressVolumes: 0,
        score100: 0,
        notes: '',
        startedAt: null,
        completedAt: null,
        remoteUpdatedAt: null,
        mediaChapters: null,
        lastPushedProgress: 1,
        lastSyncedAt: null,
        state: TrackerMappingState.ok,
      ),
    ]);

    final targets = [
      makeMediaEntry(101, 'Title 1'), // bookmark exists
      makeMediaEntry(102, 'Title 2'), // tracker mapping exists
      makeMediaEntry(103, 'Title 3'), // fresh import
    ];

    final runner = ImportRunner(
      targets: targets,
      tracker: tracker,
      bookmarks: bookmarks,
      catalog: catalog,
      maxConcurrent: 3,
      politenessDelay: Duration.zero,
    );

    final result = await runner.run();

    // Only Title 3 should be freshly imported; Titles 1 & 2 should be skipped as already in library
    expect(result.imported.length, 1);
    expect(result.imported.first.media.id, 103);
    expect(result.alreadyInLibrary.length, 2);
  });

  test('ImportRunner cancellation stops processing remaining items', () async {
    final targets = List.generate(10, (i) => makeMediaEntry(200 + i, 'Title ${i + 1}'));

    final runner = ImportRunner(
      targets: targets,
      tracker: tracker,
      bookmarks: bookmarks,
      catalog: catalog,
      maxConcurrent: 1,
      politenessDelay: const Duration(milliseconds: 20),
    );

    // Cancel after short delay
    Future.delayed(const Duration(milliseconds: 30), () => runner.cancel());

    final result = await runner.run();
    expect(result.isCancelled, isTrue);
    expect(result.checked < targets.length, isTrue);
  });
}
