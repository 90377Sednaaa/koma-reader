import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_memo_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MihonMemoStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('key format matches the native host: sourceId:kind:url', () {
      expect(
        mihonMemoKey('2499283573021220255', 'manga', '/manga/x'),
        '2499283573021220255:manga:/manga/x',
      );
      // The prefixed adapter id normalizes to the same key the native
      // `getSourceId` would build.
      expect(
        mihonMemoKey('mihon_2499283573021220255', 'chapter', '/manga/x/ch-1'),
        '2499283573021220255:chapter:/manga/x/ch-1',
      );
    });

    test('records and reads back; a cold instance on the same prefs sees it',
        () async {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"a":1}');
      expect(
        store.memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
        '{"a":1}',
      );
      expect(store.memoFor(sourceId: '123', kind: 'manga', url: '/manga/y'),
          isNull);

      // Let the best-effort flush land, then read it back through a fresh
      // store over the same backing prefs (the process-restart path).
      await Future<void>.delayed(Duration.zero);
      final cold = MihonMemoStore();
      await cold.load();
      expect(
        cold.memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
        '{"a":1}',
      );
    });

    test('chapter and manga kinds are separate namespaces', () {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"m":1}');
      store.recordMemo(
          sourceId: '123', kind: 'chapter', url: '/manga/x', memo: '{"c":1}');
      expect(store.memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
          '{"m":1}');
      expect(store.memoFor(sourceId: '123', kind: 'chapter', url: '/manga/x'),
          '{"c":1}');
    });

    test('an empty memo is never recorded', () {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '');
      expect(store.exportAll(), isEmpty);
    });

    test('an absent prefs key reads as empty', () async {
      final store = MihonMemoStore();
      await store.load();
      expect(store.exportAll(), isEmpty);
    });

    test('corrupt JSON reads as empty and the store keeps working', () async {
      SharedPreferences.setMockInitialValues({'mihon_memo': 'not json'});
      final store = MihonMemoStore();
      await store.load();
      expect(store.exportAll(), isEmpty);

      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"a":1}');
      expect(
        store.memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
        '{"a":1}',
      );
    });

    test('non-String values inside the map are skipped', () async {
      SharedPreferences.setMockInitialValues({
        'mihon_memo':
            jsonEncode({'123:manga:/good': '{"ok":1}', '123:manga:/bad': 42}),
      });
      final store = MihonMemoStore();
      await store.load();
      expect(store.memoFor(sourceId: '123', kind: 'manga', url: '/good'),
          '{"ok":1}');
      expect(store.memoFor(sourceId: '123', kind: 'manga', url: '/bad'), isNull);
    });

    test('exportAll returns a defensive copy', () {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"a":1}');
      store.exportAll().clear();
      expect(store.exportAll(), isNotEmpty);
    });

    test('evicts the oldest-inserted entry beyond the cap', () {
      final store = MihonMemoStore();
      for (var i = 0; i <= kMihonMemoMaxEntries; i++) {
        store.recordMemo(
            sourceId: 's', kind: 'chapter', url: '/ch/$i', memo: '"$i"');
      }
      expect(store.exportAll().length, kMihonMemoMaxEntries);
      expect(
        store.memoFor(sourceId: 's', kind: 'chapter', url: '/ch/0'),
        isNull,
        reason: 'the first-inserted entry is the one evicted',
      );
      expect(
        store.memoFor(
            sourceId: 's', kind: 'chapter', url: '/ch/$kMihonMemoMaxEntries'),
        '"$kMihonMemoMaxEntries"',
      );
    });

    test('re-recording a key refreshes it against eviction', () {
      final store = MihonMemoStore();
      for (var i = 0; i < kMihonMemoMaxEntries; i++) {
        store.recordMemo(
            sourceId: 's', kind: 'chapter', url: '/ch/$i', memo: '"$i"');
      }
      // Refresh the oldest key, then insert one more: the second-oldest
      // entry is evicted instead of the refreshed one.
      store.recordMemo(
          sourceId: 's', kind: 'chapter', url: '/ch/0', memo: '"refreshed"');
      store.recordMemo(
          sourceId: 's', kind: 'chapter', url: '/ch/new', memo: '"n"');

      expect(store.memoFor(sourceId: 's', kind: 'chapter', url: '/ch/0'),
          '"refreshed"');
      expect(store.memoFor(sourceId: 's', kind: 'chapter', url: '/ch/1'), isNull);
      expect(store.memoFor(sourceId: 's', kind: 'chapter', url: '/ch/new'),
          '"n"');
    });

    test('seedAll overwrites same keys, keeps others, and persists', () async {
      final store = MihonMemoStore();
      store.recordMemo(
          sourceId: '123', kind: 'manga', url: '/manga/x', memo: '{"old":1}');

      store.seedAll({
        '123:manga:/manga/x': '{"new":1}',
        '123:manga:/manga/y': '{"other":1}',
      });
      expect(store.memoFor(sourceId: '123', kind: 'manga', url: '/manga/x'),
          '{"new":1}');
      expect(store.memoFor(sourceId: '123', kind: 'manga', url: '/manga/y'),
          '{"other":1}');

      await Future<void>.delayed(Duration.zero);
      final cold = MihonMemoStore();
      await cold.load();
      expect(cold.exportAll(), store.exportAll());
    });

    test('seedAll skips empty values and an empty seed is a no-op', () async {
      final store = MihonMemoStore();
      store.seedAll({'123:manga:/manga/x': ''});
      store.seedAll(const {});
      expect(store.exportAll(), isEmpty);
    });
  });
}
