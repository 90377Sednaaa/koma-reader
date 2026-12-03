import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/updates_store.dart';

class _FakeSource extends ChapterSource {
  _FakeSource(this.id);
  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => '$id:';

  int chaptersCallCount = 0;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCallCount++;
    return [
      Chapter(id: 'ch-1', number: 1, title: 'Ch. 1'),
      Chapter(id: 'ch-2', number: 2, title: 'Ch. 2'),
      Chapter(id: 'ch-3', number: 3, title: 'Ch. 3'),
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.trending,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage(entries: [], hasMore: false);
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

TitleUpdate _persistedUpdate({
  String key = 'wc:black-clover',
  String title = 'Black Clover',
  int newCount = 2,
  int latestIndex = 10,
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
    checkedAt: DateTime.now().subtract(const Duration(minutes: 5)),
  );
}

Bookmark _bookmark({
  String key = 'wc:black-clover',
  String title = 'Black Clover',
}) {
  return Bookmark(
    key: key,
    title: title,
    coverUrl: 'https://example.com/cover.jpg',
    sourceId: 'source_alpha',
    sourceKey: 'black-clover',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('loadPersisted immediately restores updates without network calls', () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    await store.save({'wc:black-clover': sample});

    final provider = UpdatesProvider(updatesStore: store);
    expect(provider.all, isEmpty);
    expect(provider.totalNew, 0);

    await provider.loadPersisted();

    expect(provider.all.length, 1);
    expect(provider.all.first.title, 'Black Clover');
    expect(provider.totalNew, 2);
  });

  test('refresh respects 15-minute cooldown unless force is true', () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    final recentCheck = DateTime.now().subtract(const Duration(minutes: 5));
    await store.save({'wc:black-clover': sample}, lastCheck: recentCheck);

    final fakeSource = _FakeSource('source_alpha');
    final provider = UpdatesProvider(updatesStore: store);
    await provider.loadPersisted();

    final bookmarks = [_bookmark()];

    // First call without force: within 5 minutes of recentCheck -> throttled
    await provider.refresh(bookmarks,
        sources: [fakeSource],
        cooldown: const Duration(minutes: 15),
        force: false);
    expect(fakeSource.chaptersCallCount, 0,
        reason: 'Should not query chapters when within cooldown');

    // Second call with force: true -> bypasses cooldown
    await provider.refresh(bookmarks,
        sources: [fakeSource],
        cooldown: const Duration(minutes: 15),
        force: true);
    expect(fakeSource.chaptersCallCount, 1,
        reason: 'Force refresh must query chapters');
  });

  test('markRead dismisses notification and updates persisted state', () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    await store.save({'wc:black-clover': sample});

    final provider = UpdatesProvider(updatesStore: store);
    await provider.loadPersisted();
    expect(provider.totalNew, 2);

    await provider.markRead(provider.all.first);
    expect(provider.totalNew, 0);
    expect(provider.all, isEmpty);

    // Another provider reading from the stores will see it as read
    final secondProvider = UpdatesProvider(updatesStore: store);
    await secondProvider.loadPersisted();
    expect(secondProvider.totalNew, 0);
    expect(secondProvider.all, isEmpty);
  });
}
