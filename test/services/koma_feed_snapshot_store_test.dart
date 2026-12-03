import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/koma_feed_snapshot_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('round-trips per-source rails and caps each rail at 20 entries',
      () async {
    final store = KomaFeedSnapshotStore();
    final entries = [
      for (var i = 0; i < 25; i++)
        SourceEntry(
          sourceId: 'source_alpha',
          key: 'k-$i',
          title: 'Manga $i',
          coverUrl: 'https://example.com/$i.jpg',
          genres: const ['Action'],
          format: 'manga',
        ),
    ];

    await store.saveSource(
      'source_alpha',
      KomaSourceSnapshot(
        trending: entries,
        newReleases: entries.take(3).toList(),
        recommended: entries.take(2).toList(),
        recentlyAdded: entries.take(4).toList(),
      ),
    );

    final loaded = await KomaFeedSnapshotStore().load();
    final wc = loaded['source_alpha']!;
    expect(wc.trending, hasLength(20));
    expect(wc.trending.first.key, 'k-0');
    expect(wc.trending.first.genres, ['Action']);
    expect(wc.trending.first.format, 'manga');
    expect(wc.newReleases, hasLength(3));
    expect(wc.recommended, hasLength(2));
    expect(wc.recentlyAdded, hasLength(4));
  });

  test('concurrent saves for different sources both survive', () async {
    final store = KomaFeedSnapshotStore();
    SourceEntry entry(String source, String key) => SourceEntry(
          sourceId: source,
          key: key,
          title: key,
          coverUrl: '',
        );

    await Future.wait([
      store.saveSource(
        'source_alpha',
        KomaSourceSnapshot(trending: [entry('source_alpha', 'wc-1')]),
      ),
      store.saveSource(
        'source_gamma',
        KomaSourceSnapshot(trending: [entry('source_gamma', 'mk-1')]),
      ),
    ]);

    final loaded = await KomaFeedSnapshotStore().load();
    expect(loaded.keys, containsAll(['source_alpha', 'source_gamma']));
  });

  test('corrupted JSON returns an empty map without throwing', () async {
    SharedPreferences.setMockInitialValues({
      KomaFeedSnapshotStore.prefsKey: '{corrupted-json',
    });
    final store = KomaFeedSnapshotStore();
    expect(await store.load(), isEmpty);
  });

  test('a malformed rail is skipped without losing the rest', () async {
    SharedPreferences.setMockInitialValues({
      KomaFeedSnapshotStore.prefsKey:
          '{"source_alpha":{"trending":[{"sourceId":42}],'
              '"newReleases":[{"sourceId":"source_alpha","key":"n-1",'
              '"title":"New","coverUrl":""}]}}',
    });
    final snapshot =
        (await KomaFeedSnapshotStore().load())['source_alpha']!;
    expect(snapshot.trending, isEmpty);
    expect(snapshot.newReleases.single.key, 'n-1');
  });
}
