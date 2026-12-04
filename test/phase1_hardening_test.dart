import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter_record.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_store.dart';
import 'package:koma/services/koma_database.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('UpdatesProvider skips ONLY_FETCH_ONCE (updateStrategy == 1) once chapters are known',
      () {
    final updates = UpdatesProvider();
    final fetchedOnce = Bookmark(
      key: 'm_1:done',
      title: 'One-Shot',
      sourceId: 'mihon_1',
      sourceKey: 'done',
      chapterCount: 5,
      updateStrategy: 1,
      updatedAt: DateTime.utc(2026, 12, 4),
    );
    final neverFetchedOnce = Bookmark(
      key: 'm_1:fresh',
      title: 'Fresh One-Shot',
      sourceId: 'mihon_1',
      sourceKey: 'fresh',
      chapterCount: 0,
      updateStrategy: 1,
      updatedAt: DateTime.utc(2026, 12, 4),
    );
    final alwaysUpdate = Bookmark(
      key: 'm_1:ongoing',
      title: 'Ongoing',
      sourceId: 'mihon_1',
      sourceKey: 'ongoing',
      chapterCount: 50,
      updateStrategy: 0,
      updatedAt: DateTime.utc(2026, 12, 4),
    );

    expect(updates.isEligibleForUpdate(fetchedOnce), isFalse);
    expect(updates.isEligibleForUpdate(neverFetchedOnce), isTrue);
    expect(updates.isEligibleForUpdate(alwaysUpdate), isTrue);
  });

  test('BookmarkProvider reads per-chapter progress and toggles chapter bookmarks',
      () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('koma_p1_ch_');
    final db = KomaDatabase(
      factory: databaseFactoryFfi,
      pathOverride: '${dir.path}/store.db',
    );
    addTearDown(() async {
      await (await db.open())?.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    final chapterStore = ChapterStore(database: db);
    await chapterStore.upsertAll([
      const ChapterRecord(
        bookmarkKey: 'm_1:series',
        chapterId: '/ch/2',
        name: 'Ch. 2',
        read: false,
        lastPageRead: 9,
        sourceOrder: 1,
      ),
    ]);

    final provider = BookmarkProvider(
      uid: 'local',
      store: BookmarkStore.inMemory(),
      chapters: chapterStore,
    );

    final records = await provider.chapterRecordsFor('m_1:series');
    expect(records['/ch/2']?.lastPageRead, 9);
    expect(records['/ch/2']?.bookmarked, isFalse);

    final toggledOn = await provider.toggleChapterBookmark('m_1:series', '/ch/2');
    expect(toggledOn, isTrue);
    final afterToggle = await provider.chapterRecordsFor('m_1:series');
    expect(afterToggle['/ch/2']?.bookmarked, isTrue);
  });
}
