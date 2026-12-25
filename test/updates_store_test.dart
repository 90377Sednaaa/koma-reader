import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/updates_store.dart';

TitleUpdate _sampleUpdate({
  String key = 'wc:black-clover',
  String title = 'Black Clover',
  int newCount = 3,
  int latestIndex = 370,
}) {
  return TitleUpdate(
    key: key,
    title: title,
    coverUrl: 'https://example.com/cover.jpg',
    malId: 0,
    sourceId: 'source_alpha',
    sourceKey: 'black-clover',
    newCount: newCount,
    started: true,
    latestLabel: 'Ch. $latestIndex',
    latestIndex: latestIndex,
    checkedAt: DateTime.utc(2026, 10, 18, 12, 0),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('load on empty preferences produces empty map', () async {
    final store = UpdatesStore();
    await store.load();
    expect(store.all, isEmpty);
    expect(store.lastCheck, isNull);
  });

  test('save and load round-trip persists TitleUpdate records', () async {
    final store = UpdatesStore();
    final update = _sampleUpdate();
    final now = DateTime.utc(2026, 10, 18, 12, 30);

    await store.save({'wc:black-clover': update}, lastCheck: now);

    final secondStore = UpdatesStore();
    await secondStore.load();

    expect(secondStore.all.length, 1);
    final restored = secondStore.all['wc:black-clover']!;
    expect(restored.key, 'wc:black-clover');
    expect(restored.title, 'Black Clover');
    expect(restored.newCount, 3);
    expect(restored.latestLabel, 'Ch. 370');
    expect(restored.latestIndex, 370);
    expect(restored.started, isTrue);
    expect(secondStore.lastCheck, now);
  });

  test('prune removes entries not in validKeys and persists', () async {
    final store = UpdatesStore();
    final update1 = _sampleUpdate(key: 'wc:bc', title: 'Black Clover');
    final update2 = _sampleUpdate(key: 'wc:mha', title: 'My Hero Academia');

    await store.save({
      'wc:bc': update1,
      'wc:mha': update2,
    });

    await store.prune({'wc:bc'});

    expect(store.all.containsKey('wc:bc'), isTrue);
    expect(store.all.containsKey('wc:mha'), isFalse);

    final reloaded = UpdatesStore();
    await reloaded.load();
    expect(reloaded.all.containsKey('wc:bc'), isTrue);
    expect(reloaded.all.containsKey('wc:mha'), isFalse);
  });

  test('remove deletes single entry and persists', () async {
    final store = UpdatesStore();
    final update = _sampleUpdate();
    await store.save({'wc:black-clover': update});

    await store.remove('wc:black-clover');
    expect(store.all, isEmpty);

    final reloaded = UpdatesStore();
    await reloaded.load();
    expect(reloaded.all, isEmpty);
  });

  test('save and load round-trip preserves per-chapter update entries', () async {
    final store = UpdatesStore();
    final detected = DateTime.utc(2026, 12, 24, 14, 0);
    final update = _sampleUpdate(newCount: 2, latestIndex: 11).copyWith(
      chapters: [
        ChapterUpdateEntry(
          chapterId: 'ch-12',
          label: 'Chapter 12: Finale',
          chapterNumber: 12,
          chapterIndex: 11,
          detectedAt: detected,
          scanlator: 'Official',
        ),
        ChapterUpdateEntry(
          chapterId: 'ch-11',
          label: 'Chapter 11',
          chapterNumber: 11,
          chapterIndex: 10,
          detectedAt: detected.subtract(const Duration(days: 1)),
        ),
      ],
    );

    await store.save({'wc:black-clover': update});

    final reloaded = UpdatesStore();
    await reloaded.load();
    final restored = reloaded.all['wc:black-clover']!;
    expect(restored.chapters, hasLength(2));
    expect(restored.chapters.first.chapterId, 'ch-12');
    expect(restored.chapters.first.label, 'Chapter 12: Finale');
    expect(restored.chapters.first.scanlator, 'Official');
    expect(restored.chapters.last.chapterId, 'ch-11');
  });
}
