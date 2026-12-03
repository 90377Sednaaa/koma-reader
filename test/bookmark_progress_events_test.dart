import 'dart:async';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/bookmark_progress_event.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Firestore-free stand-in: only the three bookmark members are exercised.
class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}

  @override
  Future<void> deleteBookmark(String key) async {}
}

Future<void> _drain() => Future<void>.delayed(Duration.zero);

void main() {
  late List<BookmarkProgressEvent> events;
  late StreamSubscription<BookmarkProgressEvent> sub;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    events = [];
  });

  tearDown(() async {
    await sub.cancel();
  });

  BookmarkProvider makeProvider() {
    final provider = BookmarkProvider(
      uid: 'user1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    sub = provider.progressEvents.listen(events.add);
    return provider;
  }

  const manga = Manga(id: 7, title: 'Tracked Series', coverUrl: '');

  test('reading a final page on an unsaved title emits one parsed event',
      () async {
    final bookmarks = makeProvider();

    await bookmarks.saveProgress(
      manga: manga,
      chapterId: 'ch-26',
      chapterLabel: 'Ch. 25',
      chapterIndex: 4,
      page: 0,
      totalPages: 18,
      sourceId: 'source_beta',
      sourceKey: 'series-1',
      chapterCompleted: true,
    );
    await _drain();

    expect(events, hasLength(1));
    expect(events.single.chapterNumber, 25.0);
    expect(events.single.sourceId, 'source_beta');
  });

  test('mid-chapter position saves emit nothing', () async {
    final bookmarks = makeProvider();
    await bookmarks.saveProgress(
      manga: manga,
      chapterId: 'ch-1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 3,
      totalPages: 20,
    );
    await _drain();
    expect(events, isEmpty);
  });

  test('marking chapters read emits once per newly-read id', () async {
    final bookmarks = makeProvider();
    await bookmarks.toggleEntry(
      key: 'wc42',
      sourceId: 'source_alpha',
      sourceKey: '42',
      title: 'Known Title',
      coverUrl: '',
    );

    await bookmarks.setChaptersRead(
      key: 'wc42',
      chapterIds: ['a', 'b'],
      read: true,
      chapterNumbersById: {'a': 11, 'b': 12},
    );
    await _drain();

    expect(events.map((e) => e.chapterNumber).toList(), [11.0, 12.0]);

    await bookmarks.setChaptersRead(
      key: 'wc42',
      chapterIds: ['b'], // already read -> no echo
      read: true,
      chapterNumbersById: {'b': 12},
    );
    await _drain();
    expect(events, hasLength(2));
  });
}
