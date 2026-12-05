import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_page_list_cache.dart';

import '../helpers/memory_koma_database.dart';

void main() {
  late MemoryKomaDatabase db;
  late DateTime now;

  MihonPageListCache buildCache({Duration? ttl, int? maxEntries}) =>
      MihonPageListCache(
        db: db,
        clock: () => now,
        ttl: ttl ?? const Duration(hours: 12),
        maxEntries: maxEntries ?? 24,
      );

  setUp(() {
    db = MemoryKomaDatabase();
    now = DateTime.utc(2026, 12, 5, 12);
  });

  group('mihonPageListKey', () {
    test('strips the adapter prefix so Dart and native agree on identity', () {
      expect(
        mihonPageListKey('mihon_2499283573021220255', '/manga/x/ch-1'),
        '2499283573021220255:/manga/x/ch-1',
      );
      expect(
        mihonPageListKey('2499283573021220255', '/manga/x/ch-1'),
        '2499283573021220255:/manga/x/ch-1',
      );
    });
  });

  group('MihonPageListCache', () {
    test('a written page list is served on the next read', () async {
      final cache = buildCache();
      await cache.load();

      await cache.write('src', '/ch-1', const [
        'https://cdn/1.jpg',
        'https://cdn/2.jpg',
      ]);

      expect(cache.read('src', '/ch-1'), const [
        'https://cdn/1.jpg',
        'https://cdn/2.jpg',
      ]);
      expect(cache.read('src', '/ch-2'), isNull);
    });

    test('an entry older than the ttl reads as a miss', () async {
      final cache = buildCache(ttl: const Duration(hours: 12));
      await cache.load();
      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);

      now = now.add(const Duration(hours: 11, minutes: 59));
      expect(cache.read('src', '/ch-1'), isNotNull,
          reason: 'still inside the window');

      now = now.add(const Duration(minutes: 2));
      expect(cache.read('src', '/ch-1'), isNull,
          reason: 'ttl elapsed, so the next open must ask the extension');
    });

    test('the oldest chapter is evicted once maxEntries is exceeded', () async {
      final cache = buildCache(maxEntries: 2);
      await cache.load();

      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      await cache.write('src', '/ch-2', const ['https://cdn/2.jpg']);
      await cache.write('src', '/ch-3', const ['https://cdn/3.jpg']);

      expect(cache.read('src', '/ch-1'), isNull, reason: 'oldest evicted');
      expect(cache.read('src', '/ch-2'), isNotNull);
      expect(cache.read('src', '/ch-3'), isNotNull);
    });

    test('re-writing a chapter refreshes it against eviction', () async {
      final cache = buildCache(maxEntries: 2);
      await cache.load();

      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      await cache.write('src', '/ch-2', const ['https://cdn/2.jpg']);
      // ch-1 becomes the newest again.
      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      await cache.write('src', '/ch-3', const ['https://cdn/3.jpg']);

      expect(cache.read('src', '/ch-1'), isNotNull);
      expect(cache.read('src', '/ch-2'), isNull, reason: 'now the oldest');
    });

    test('an empty list is never cached', () async {
      final cache = buildCache();
      await cache.load();

      await cache.write('src', '/ch-1', const []);

      expect(cache.read('src', '/ch-1'), isNull,
          reason: 'a failed fetch must not stick for the whole ttl');
      expect(db.rows, isEmpty);
    });

    test('a second instance over the same database sees the entries', () async {
      final first = buildCache();
      await first.load();
      await first.write('src', '/ch-1', const ['https://cdn/1.jpg']);

      final second = buildCache();
      await second.load();

      expect(second.read('src', '/ch-1'), const ['https://cdn/1.jpg']);
    });

    test('a corrupt payload reads as empty instead of throwing', () async {
      db.rows[MihonPageListCache.storageKey] = 'not json at all';
      final cache = buildCache();

      await cache.load();

      expect(cache.read('src', '/ch-1'), isNull);
    });

    test('malformed rows are skipped, valid siblings survive', () async {
      db.rows[MihonPageListCache.storageKey] = jsonEncode({
        'src:/bad-timestamp': {'t': 'yesterday', 'u': ['https://cdn/x.jpg']},
        'src:/bad-urls': {'t': 1, 'u': 'not a list'},
        'src:/empty': {'t': 1, 'u': <String>[]},
        'src:/good': {
          't': now.millisecondsSinceEpoch,
          'u': ['https://cdn/1.jpg'],
        },
      });
      final cache = buildCache();

      await cache.load();

      expect(cache.read('src', '/bad-timestamp'), isNull);
      expect(cache.read('src', '/bad-urls'), isNull);
      expect(cache.read('src', '/empty'), isNull);
      expect(cache.read('src', '/good'), const ['https://cdn/1.jpg']);
    });

    test('clear drops memory and disk', () async {
      final cache = buildCache();
      await cache.load();
      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);

      await cache.clear();

      expect(cache.read('src', '/ch-1'), isNull);
      expect(db.rows, isEmpty);
    });

    test('reads never re-persist', () async {
      final cache = buildCache();
      await cache.load();
      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      final writesAfterStore = db.writes;

      cache.read('src', '/ch-1');
      cache.read('src', '/ch-1');
      cache.read('src', '/missing');

      expect(db.writes, writesAfterStore,
          reason: 'a cache hit must not cost a disk write');
    });
  });
}
