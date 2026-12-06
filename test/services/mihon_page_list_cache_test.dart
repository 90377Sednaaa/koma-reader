import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_page_list_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/memory_koma_database.dart';

class _ControlledKomaDatabase extends MemoryKomaDatabase {
  Completer<void>? readGate;
  Completer<void>? writeGate;
  int activeWrites = 0;
  int maxConcurrentWrites = 0;

  @override
  Future<String?> readString(
    String key, {
    SharedPreferences? legacyPrefs,
    String? legacyKey,
  }) async {
    final gate = readGate;
    if (gate != null) await gate.future;
    return super.readString(key, legacyPrefs: legacyPrefs, legacyKey: legacyKey);
  }

  @override
  Future<void> writeString(
    String key,
    String value, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    activeWrites++;
    if (activeWrites > maxConcurrentWrites) {
      maxConcurrentWrites = activeWrites;
    }
    try {
      final gate = writeGate;
      if (gate != null) await gate.future;
      await super.writeString(
        key,
        value,
        fallbackPrefs: fallbackPrefs,
        legacyKey: legacyKey,
      );
    } finally {
      activeWrites--;
    }
  }
}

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

    test('reading a chapter refreshes it against eviction', () async {
      final cache = buildCache(maxEntries: 2);
      await cache.load();

      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      await cache.write('src', '/ch-2', const ['https://cdn/2.jpg']);
      // Touch ch-1 via read so ch-2 becomes the oldest.
      expect(cache.read('src', '/ch-1'), const ['https://cdn/1.jpg']);

      await cache.write('src', '/ch-3', const ['https://cdn/3.jpg']);

      expect(cache.read('src', '/ch-1'), isNotNull);
      expect(cache.read('src', '/ch-2'), isNull, reason: 'evicted as LRU');
      expect(cache.read('src', '/ch-3'), isNotNull);
    });

    test('writing before load completes preserves disk entries and MRU order',
        () async {
      final controlledDb = _ControlledKomaDatabase();
      controlledDb.rows[MihonPageListCache.storageKey] = jsonEncode({
        'src:/disk-1': {
          't': now.millisecondsSinceEpoch,
          'u': ['https://cdn/d1.jpg'],
        },
        'src:/disk-2': {
          't': now.millisecondsSinceEpoch,
          'u': ['https://cdn/d2.jpg'],
        },
      });
      controlledDb.readGate = Completer<void>();

      final cache = MihonPageListCache(
        db: controlledDb,
        clock: () => now,
        maxEntries: 2,
      );

      final writeFuture =
          cache.write('src', '/fresh', const ['https://cdn/fresh.jpg']);

      // In-memory read hits immediately even before disk read resolves.
      expect(cache.read('src', '/fresh'), const ['https://cdn/fresh.jpg']);

      controlledDb.readGate!.complete();
      await writeFuture;

      // Disk-1 (oldest) is evicted; disk-2 and the newer in-memory entry stay.
      expect(cache.read('src', '/disk-1'), isNull);
      expect(cache.read('src', '/disk-2'), const ['https://cdn/d2.jpg']);
      expect(cache.read('src', '/fresh'), const ['https://cdn/fresh.jpg']);

      final reloaded = MihonPageListCache(
        db: controlledDb,
        clock: () => now,
        maxEntries: 2,
      );
      await reloaded.load();
      expect(reloaded.read('src', '/disk-2'), const ['https://cdn/d2.jpg']);
      expect(reloaded.read('src', '/fresh'), const ['https://cdn/fresh.jpg']);
    });

    test('expired entries are purged before evicting live entries', () async {
      final cache = buildCache(ttl: const Duration(hours: 1), maxEntries: 2);
      await cache.load();

      await cache.write('src', '/live', const ['https://cdn/live.jpg']);
      await cache.write('src', '/soon-stale', const ['https://cdn/s.jpg']);

      // Advance past soon-stale and live, then refresh /live so /soon-stale
      // sits at the MRU end while already expired.
      now = now.add(const Duration(minutes: 40));
      await cache.write('src', '/live', const ['https://cdn/live.jpg']);
      now = now.add(const Duration(minutes: 30));

      // /soon-stale is now 70m old (expired); /live is 30m old (valid).
      await cache.write('src', '/new', const ['https://cdn/new.jpg']);

      expect(cache.read('src', '/live'), const ['https://cdn/live.jpg']);
      expect(cache.read('src', '/new'), const ['https://cdn/new.jpg']);
      expect(cache.read('src', '/soon-stale'), isNull);
    });

    test('invalidate removes one chapter from memory and disk', () async {
      final cache = buildCache();
      await cache.load();
      await cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      await cache.write('src', '/ch-2', const ['https://cdn/2.jpg']);

      await cache.invalidate('src', '/ch-1');

      expect(cache.read('src', '/ch-1'), isNull);
      expect(cache.read('src', '/ch-2'), const ['https://cdn/2.jpg']);

      final second = buildCache();
      await second.load();
      expect(second.read('src', '/ch-1'), isNull);
      expect(second.read('src', '/ch-2'), const ['https://cdn/2.jpg']);
    });

    test('concurrent writes coalesce and clear does not lose to an in-flight persist',
        () async {
      final controlledDb = _ControlledKomaDatabase();
      final cache = MihonPageListCache(db: controlledDb, clock: () => now);
      await cache.load();

      controlledDb.writeGate = Completer<void>();
      final firstWrite =
          cache.write('src', '/ch-1', const ['https://cdn/1.jpg']);
      final secondWrite =
          cache.write('src', '/ch-2', const ['https://cdn/2.jpg']);

      controlledDb.writeGate!.complete();
      await Future.wait([firstWrite, secondWrite]);

      expect(controlledDb.maxConcurrentWrites, 1,
          reason: 'persists must serialize so older snapshots cannot overwrite newer ones');
      final reloaded = MihonPageListCache(db: controlledDb, clock: () => now);
      await reloaded.load();
      expect(reloaded.read('src', '/ch-1'), const ['https://cdn/1.jpg']);
      expect(reloaded.read('src', '/ch-2'), const ['https://cdn/2.jpg']);

      // Now race clear() against an in-flight persist.
      controlledDb.writeGate = Completer<void>();
      final thirdWrite =
          cache.write('src', '/ch-3', const ['https://cdn/3.jpg']);
      final clearFuture = cache.clear();
      controlledDb.writeGate!.complete();
      await Future.wait([thirdWrite, clearFuture]);

      expect(controlledDb.rows, isEmpty,
          reason: 'an in-flight persist must not resurrect entries after clear()');
    });
  });
}
