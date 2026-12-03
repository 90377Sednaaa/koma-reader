import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/library/library_pipeline.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/muted_updates_store.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/services/update_sweep_cursor.dart';
import 'package:koma/services/updates_store.dart';

class _CountingSource extends ChapterSource {
  _CountingSource(this.chapterCounts);

  final Map<String, int> chapterCounts;
  final List<String> checkedKeys = [];

  @override
  String get id => 'stub';
  @override
  String get name => 'Stub';
  @override
  String get keyPrefix => 'st';

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    checkedKeys.add(entry.key);
    final n = chapterCounts[entry.key] ?? 0;
    return [
      for (var i = 1; i <= n; i++)
        Chapter(id: '${entry.key}_c$i', number: i.toDouble(), title: 'Ch $i'),
    ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
}

Bookmark _makeBookmark(String key, String title, List<String> categories,
    {DateTime? updatedAt}) {
  return Bookmark(
    key: 'st$key',
    malId: 0,
    title: title,
    coverUrl: '',
    sourceId: 'stub',
    sourceKey: key,
    chapterCount: 5,
    categories: categories,
    updatedAt: updatedAt ?? DateTime(2026, 1, 1),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('refreshCategory checks only that category and preserves other categories updates',
      () async {
    final source = _CountingSource({'A': 6, 'B': 6});
    final known = UpdateKnownStore();
    await known.load();
    await known.putAll({'stA': 4, 'stB': 4});

    final cursor = UpdateSweepCursor();
    await cursor.load();
    await cursor.put(3);

    final updates = UpdatesProvider(
      knownStore: known,
      updatesStore: UpdatesStore(),
      sweepCursor: cursor,
      mutedStore: MutedUpdatesStore(),
      readStore: NotificationReadStore(),
    );

    final bA = _makeBookmark('A', 'Action Manga', ['Action']);
    final bB = _makeBookmark('B', 'Romance Manga', ['Romance']);

    // Initial full check populates both A (+1) and B (+1).
    await updates.refresh([bA, bB], sources: [source], force: true);
    expect(updates.newCountFor('stA'), 1);
    expect(updates.newCountFor('stB'), 1);

    // Now B gets another chapter, and we refresh ONLY Action.
    source.checkedKeys.clear();
    source.chapterCounts['A'] = 8; // +3 over baseline 4 -> latest index 7
    source.chapterCounts['B'] = 10;

    await updates.refreshCategory('Action', [bA, bB], sources: [source]);

    expect(source.checkedKeys, ['A'],
        reason: 'only Action titles must be queried');
    expect(updates.newCountFor('stA'), 3);
    expect(updates.newCountFor('stB'), 1,
        reason: 'Romance updates must NOT be pruned by an Action category refresh');
    expect(cursor.offset, 3,
        reason: 'per-category refresh must not disturb the global sweep cursor');
    expect(updates.totalNewTitlesCount, 2);
  });

  test('applyLibraryPipeline supports newChaptersOnly filter and latestChapterUpdate sort',
      () {
    final oldB = _makeBookmark('A', 'Alpha', ['Action'],
        updatedAt: DateTime(2026, 1, 1));
    final newB = _makeBookmark('B', 'Beta', ['Action'],
        updatedAt: DateTime(2026, 1, 2));

    final newCounts = {'stA': 2, 'stB': 0};
    final checkedAts = {
      'stA': DateTime(2026, 5, 10),
      'stB': DateTime(2026, 2, 1),
    };

    final filtered = applyLibraryPipeline(
      [oldB, newB],
      const LibraryQuery(newChaptersOnly: true),
      newChaptersCount: (b) => newCounts[b.key] ?? 0,
    );
    expect(filtered.map((b) => b.key), ['stA']);

    final sorted = applyLibraryPipeline(
      [oldB, newB],
      const LibraryQuery(sort: LibrarySort.latestChapterUpdate),
      lastChapterUpdateAt: (b) => checkedAts[b.key],
    );
    expect(sorted.map((b) => b.key), ['stA', 'stB']);
  });

  test('LibraryDisplayPrefs round-trips showNewChaptersBadge via toMap/fromMap',
      () {
    const prefs = LibraryDisplayPrefs(
      displayMode: LibraryDisplayMode.list,
      itemsPerRow: 3,
      showNewChaptersBadge: false,
    );
    final decoded = LibraryDisplayPrefs.fromMap(prefs.toMap());
    expect(decoded.displayMode, LibraryDisplayMode.list);
    expect(decoded.itemsPerRow, 3);
    expect(decoded.showNewChaptersBadge, isFalse);
  });

  test('markReadByKey and markAllRead clear newCountFor and totalNewTitlesCount',
      () async {
    final source = _CountingSource({'A': 6, 'B': 6});
    final known = UpdateKnownStore();
    await known.load();
    await known.putAll({'stA': 4, 'stB': 4});

    final updates = UpdatesProvider(
      knownStore: known,
      updatesStore: UpdatesStore(),
      sweepCursor: UpdateSweepCursor(),
      mutedStore: MutedUpdatesStore(),
      readStore: NotificationReadStore(),
    );

    final bA = _makeBookmark('A', 'Action Manga', ['Action']);
    final bB = _makeBookmark('B', 'Romance Manga', ['Romance']);

    await updates.refresh([bA, bB], sources: [source], force: true);
    expect(updates.newCountFor('stA'), 1);
    expect(updates.newCountFor('stB'), 1);
    expect(updates.totalNewTitlesCount, 2);

    // Opening title A clears its new-chapter badge and decrements total count.
    await updates.markReadByKey('stA');
    expect(updates.newCountFor('stA'), 0);
    expect(updates.newCountFor('stB'), 1);
    expect(updates.totalNewTitlesCount, 1);

    // Clearing all notifications clears remaining counts so the pill hides.
    await updates.markAllRead();
    expect(updates.newCountFor('stB'), 0);
    expect(updates.totalNewTitlesCount, 0);
  });

  test('manual refresh (force: true) bypasses release cadence while automatic sweep respects it',
      () async {
    final source = _CountingSource({'A': 6});
    final known = UpdateKnownStore();
    await known.load();
    await known.putAll({'stA': 4});

    final settings = UpdateSettingsStore(
      skipNotStarted: false,
      skipWithUnread: false,
      useReleaseCadence: true,
    );
    await settings.load();
    await settings.setSkipNotStarted(false);
    await settings.setSkipWithUnread(false);
    await settings.setUseReleaseCadence(true);
    // Lock stA out for 5 days via predicted release cadence.
    await settings.recordNextDueBatch({
      'stA': DateTime.now().add(const Duration(days: 5)),
    });

    final updates = UpdatesProvider(
      knownStore: known,
      updatesStore: UpdatesStore(),
      sweepCursor: UpdateSweepCursor(),
      mutedStore: MutedUpdatesStore(),
      readStore: NotificationReadStore(),
      settingsStore: settings,
    );

    final bA = _makeBookmark('A', 'Weekly Manga', ['Action']);

    // Automatic sweep (force: false) skips stA because nextDueAt is 5 days away.
    await updates.refresh([bA], sources: [source], force: false);
    expect(source.checkedKeys, isEmpty);
    expect(updates.lastSkippedCount, 1);

    // Manual pull-to-refresh (force: true) MUST bypass release cadence and check stA.
    await updates.refresh([bA], sources: [source], force: true);
    expect(source.checkedKeys, ['A']);
    expect(updates.newCountFor('stA'), 1);
  });
}
