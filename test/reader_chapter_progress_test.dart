// test/reader_chapter_progress_test.dart
//
// The reader's save path is `BookmarkProvider.saveProgress`. It must record
// the per-chapter position, not just the series-level one, and it must do so
// for a title that is not in the library yet.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/koma_database.dart';

const _manga = Manga(id: 42, title: 'Series', coverUrl: '');

KomaDatabase _freshDb() {
  final dir = Directory.systemTemp.createTempSync('koma_reader_');
  final db = KomaDatabase(
    factory: databaseFactoryFfi,
    pathOverride: '${dir.path}/koma.db',
  );
  addTearDown(() async {
    try {
      await (await db.open())?.close();
    } catch (_) {}
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return db;
}

BookmarkProvider _provider(ChapterStore chapters) {
  final provider = BookmarkProvider(
    uid: 'u1',
    store: BookmarkStore(inMemory: true),
    chapters: chapters,
  );
  addTearDown(provider.dispose);
  return provider;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  test('saveProgress writes the per-chapter page for a saved title', () async {
    SharedPreferences.setMockInitialValues({});
    final chapters = ChapterStore(database: _freshDb());
    final provider = _provider(chapters);
    provider.startListening();

    const key = 'mdseries';
    await provider.restoreBookmarks([
      Bookmark(
        key: key,
        title: 'Series',
        sourceId: 'source_alpha',
        sourceKey: '1',
        updatedAt: DateTime.utc(2026, 10, 1),
      ),
    ]);
    await pumpEventQueue();

    await provider.saveProgress(
      manga: _manga,
      chapterId: 'chapter-2',
      chapterLabel: 'Ch. 2',
      chapterIndex: 1,
      page: 7,
      totalPages: 18,
      keyOverride: key,
      chapterCompleted: true,
    );

    final row = (await chapters.forBookmark(key)).single;
    expect(row.chapterId, 'chapter-2');
    expect(row.lastPageRead, 7, reason: 'the chapter page, not the series one');
    expect(row.sourceOrder, 1);
    expect(row.name, 'Ch. 2');
    expect(row.read, isTrue, reason: 'chapterCompleted marks it read');
    expect(row.lastReadMs, greaterThan(0));

    // The series-level fields the UI already reads stay in sync.
    final bookmark = provider.forKey(key)!;
    expect(bookmark.lastChapterId, 'chapter-2');
    expect(bookmark.page, 7);
    expect(bookmark.isChapterCompleted('chapter-2'), isTrue);
  });

  test('progress on an unsaved title still lands in the chapter tier',
      () async {
    SharedPreferences.setMockInitialValues({});
    final chapters = ChapterStore(database: _freshDb());
    final provider = _provider(chapters);
    provider.startListening();

    await provider.saveProgress(
      manga: _manga,
      chapterId: 'chapter-1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 3,
      totalPages: 12,
      keyOverride: 'mdnever-saved',
    );

    final row = (await chapters.forBookmark('mdnever-saved')).single;
    expect(row.lastPageRead, 3);
    expect(row.read, isFalse);
    // It is NOT added to the library by reading it.
    expect(provider.forKey('mdnever-saved'), isNull);
  });

  test('a second chapter keeps its own page', () async {
    SharedPreferences.setMockInitialValues({});
    final chapters = ChapterStore(database: _freshDb());
    final provider = _provider(chapters);
    provider.startListening();

    const key = 'mdseries';
    await provider.restoreBookmarks([
      Bookmark(key: key, title: 'Series', updatedAt: DateTime.utc(2026, 10, 1)),
    ]);
    await pumpEventQueue();

    await provider.saveProgress(
      manga: _manga,
      chapterId: 'chapter-1',
      chapterLabel: 'Ch. 1',
      chapterIndex: 0,
      page: 16,
      totalPages: 18,
      keyOverride: key,
      chapterCompleted: true,
    );
    await provider.saveProgress(
      manga: _manga,
      chapterId: 'chapter-2',
      chapterLabel: 'Ch. 2',
      chapterIndex: 1,
      page: 2,
      totalPages: 20,
      keyOverride: key,
    );

    final progress = await chapters.pageProgress(key);
    expect(progress, {'chapter-1': 16, 'chapter-2': 2});
    expect(await chapters.readChapterIds(key), ['chapter-1']);
  });
}
