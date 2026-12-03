import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Bookmark _row({
  String key = 'wc1',
  bool pinned = false,
  DateTime? updatedAt,
}) {
  return Bookmark(
    key: key,
    title: 'Series',
    coverUrl: 'https://example.test/c.jpg',
    sourceId: 'source_alpha',
    sourceKey: '1',
    lastChapterId: 'chapter-4',
    lastChapterLabel: 'Ch. 4',
    lastChapterIndex: 3,
    page: 2,
    totalPages: 20,
    completedChapterIds: const ['chapter-1', 'chapter-2'],
    pinnedChapterId: pinned ? 'chapter-4' : '',
    pinnedChapterIndex: pinned ? 3 : 0,
    updatedAt: updatedAt,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalProgressStore', () {
    test('upsert then get round-trips progress including pinned fields',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalProgressStore();
      await store.load();

      await store.upsert(_row(pinned: true));

      final got = store.get('wc1');
      expect(got, isNotNull);
      expect(got!.title, 'Series');
      expect(got.sourceId, 'source_alpha');
      expect(got.sourceKey, '1');
      expect(got.lastChapterId, 'chapter-4');
      expect(got.lastChapterLabel, 'Ch. 4');
      expect(got.lastChapterIndex, 3);
      expect(got.page, 2);
      expect(got.totalPages, 20);
      expect(got.completedChapterIds, ['chapter-1', 'chapter-2']);
      expect(got.pinnedChapterId, 'chapter-4');
      expect(got.pinnedChapterIndex, 3);
      expect(got.hasProgress, isTrue);
    });

    test('entries returns every stored row decoded', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalProgressStore();
      await store.load();
      await store.upsert(_row(key: 'wc1'));
      await store.upsert(_row(key: 'md9'));

      final keys = store.entries().map((b) => b.key).toList()..sort();
      expect(keys, ['md9', 'wc1']);
      expect(store.entries().length, 2);
    });

    test('remove drops the row from memory and disk', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalProgressStore();
      await store.load();
      await store.upsert(_row(key: 'wc1'));
      await store.upsert(_row(key: 'wc2'));

      await store.remove('wc1');

      expect(store.get('wc1'), isNull);
      expect(store.get('wc2'), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      final stored =
          jsonDecode(prefs.getString(LocalProgressStore.storageKey)!)
              as Map<String, dynamic>;
      expect(stored.keys, ['wc2']);
    });

    test('writes survive a fresh store instance over the same prefs',
        () async {
      SharedPreferences.setMockInitialValues({});
      final first = LocalProgressStore();
      await first.load();
      await first.upsert(_row(key: 'wc1', pinned: true));

      final raw = (await SharedPreferences.getInstance())
          .getString(LocalProgressStore.storageKey)!;
      expect(raw, contains('"pinnedChapterId":"chapter-4"'));

      final second = LocalProgressStore();
      await second.load();
      final got = second.get('wc1');
      expect(got, isNotNull);
      expect(got!.lastChapterId, 'chapter-4');
      expect(got.pinnedChapterId, 'chapter-4');
      expect(got.pinnedChapterIndex, 3);
    });

    test('legacy docs without pin fields decode with empty/0 defaults',
        () async {
      SharedPreferences.setMockInitialValues({
        LocalProgressStore.storageKey: jsonEncode({
          'wc1': {
            'title': 'Series',
            'sourceId': 'source_alpha',
            'sourceKey': '1',
            'lastChapterId': 'chapter-2',
            'page': 1,
            'totalPages': 8,
          },
        }),
      });
      final store = LocalProgressStore();
      await store.load();

      final got = store.get('wc1');
      expect(got, isNotNull);
      expect(got!.pinnedChapterId, '');
      expect(got.pinnedChapterIndex, 0);
      expect(got.hasProgress, isTrue);
    });

    test('a corrupt payload degrades to an empty tier instead of throwing',
        () async {
      SharedPreferences.setMockInitialValues({
        LocalProgressStore.storageKey: '{not json',
      });
      final store = LocalProgressStore();
      await store.load();

      expect(store.entries(), isEmpty);
      expect(store.get('wc1'), isNull);

      // The tier still works after recovering from corruption.
      await store.upsert(_row(key: 'wc1'));
      expect(store.get('wc1'), isNotNull);
    });

    test('get/upsert before an explicit load still sees persisted rows',
        () async {
      SharedPreferences.setMockInitialValues({
        LocalProgressStore.storageKey: jsonEncode({
          'wc1': {
            'title': 'Series',
            'sourceId': 'source_alpha',
            'sourceKey': '1',
            'lastChapterId': 'chapter-2',
            'page': 1,
            'totalPages': 8,
          },
        }),
      });
      final store = LocalProgressStore();

      // Stray early call must not wipe what is on disk.
      await store.upsert(_row(key: 'wc2'));
      expect(store.get('wc1'), isNotNull);
      expect(store.get('wc2')!.lastChapterId, 'chapter-4');
    });
  });
}
