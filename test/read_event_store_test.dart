import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/screens/stats/stats_pipeline.dart';
import 'package:koma/services/read_event_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('records events and persists across instances', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadEventStore();
    await store.load();

    final t1 = DateTime(2026, 8, 31, 10);
    await store.record(t1, 'mdA', 'c1');
    await store.record(t1.add(const Duration(hours: 2)), 'mdB', 'c9');
    expect(store.entries, hasLength(2));

    final revived = ReadEventStore();
    await revived.load();
    expect(revived.entries.length, 2);
    expect(revived.entries.first.bookmarkKey, 'mdA');
    expect(revived.entries.first.chapterId, 'c1');
  });

  test('a chapter records once ever: later replays are dropped',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadEventStore();
    await store.load();

    await store.record(DateTime(2026, 8, 1), 'mdA', 'c1');
    // A later replay (different day, same title+chapter) must not
    // inflate stats.
    await store.record(DateTime(2026, 8, 15), 'mdA', 'c1');
    // The same chapter on ANOTHER title is a distinct event.
    await store.record(DateTime(2026, 8, 15), 'mdB', 'c1');
    expect(store.entries, hasLength(2));
  });

  test('prunes oldest entries beyond the cap on write', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadEventStore(cap: 3);
    await store.load();

    for (var i = 0; i < 5; i++) {
      await store.record(DateTime(2026, 8, 1 + i), 'md$i', 'c$i');
    }
    expect(store.entries, hasLength(3));
    // The newest three survived.
    expect(
      store.entries.map((e) => e.bookmarkKey).toList(),
      ['md2', 'md3', 'md4'],
    );
  });

  test('corrupt payload degrades to empty and stays writable', () async {
    SharedPreferences.setMockInitialValues({
      'reading_events': 'not-json',
    });
    final store = ReadEventStore();
    await store.load();
    expect(store.entries, isEmpty);

    await store.record(DateTime(2026, 8, 31), 'mdA', 'c1');
    expect(store.entries, hasLength(1));
  });

  test('entries with missing fields are dropped on load', () async {
    SharedPreferences.setMockInitialValues({
      'reading_events':
          '[{"ts":"2026-08-31T10:00:00","k":"mdA","c":"c1"},'
          '{"k":"mdB","c":"c2"}]',
    });
    final store = ReadEventStore();
    await store.load();
    expect(store.entries, hasLength(1));
    expect(store.entries.first.bookmarkKey, 'mdA');
  });

  test('record without explicit load keeps persisted entries', () async {
    SharedPreferences.setMockInitialValues({
      'reading_events': '[{"ts":"2026-08-01T10:00:00","k":"mdA","c":"c1"}]',
    });
    final store = ReadEventStore();
    // No load() first - the write must load, never wipe.
    await store.record(DateTime(2026, 8, 31), 'mdB', 'c5');

    final revived = ReadEventStore();
    await revived.load();
    expect(revived.entries, hasLength(2));
  });

  test('pipeline consumes store entries directly', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadEventStore();
    await store.load();
    await store.record(DateTime(2026, 8, 31), 'mdA', 'c1');

    final stats = buildReadingStats(
        saved: const [], local: const [], events: store.entries);
    expect(stats.chaptersRead, 0); // totals come from tiers, not events
    expect(stats.bestDayChapters, 1); // but time views count events
  });

  test('recordAll writes a whole history in one pass', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadEventStore();
    await store.load();

    await store.recordAll([
      ReadEventEntry(
          timestamp: DateTime.utc(2026, 10, 2), bookmarkKey: 'k1', chapterId: 'c2'),
      ReadEventEntry(
          timestamp: DateTime.utc(2026, 10, 1), bookmarkKey: 'k1', chapterId: 'c1'),
      // Duplicate within the batch: recorded once.
      ReadEventEntry(
          timestamp: DateTime.utc(2026, 10, 3), bookmarkKey: 'k1', chapterId: 'c1'),
    ]);

    // Sorted oldest first, deduped.
    expect(store.entries.map((e) => e.chapterId), ['c1', 'c2']);
    expect(store.entries.first.timestamp, DateTime.utc(2026, 10, 1));

    // And persisted once, so a fresh instance sees the same log.
    final reloaded = ReadEventStore();
    await reloaded.load();
    expect(reloaded.entries.map((e) => e.chapterId), ['c1', 'c2']);
  });

  test('recordAll is a no-op for an empty batch', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadEventStore();
    await store.load();
    await store.recordAll(const []);
    expect(store.entries, isEmpty);
  });
}
