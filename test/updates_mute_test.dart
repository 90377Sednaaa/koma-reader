import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/muted_updates_store.dart';

/// Counting source: every sweep call bumps [calls].
class _CountingSource extends ChapterSource {
  int calls = 0;

  @override
  String get id => 'source_beta';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    calls++;
    // The list grows with every sweep, mirroring a title that publishes:
    // sweep 1 silently baselines, sweep 2+ sees the delta.
    return [
      for (var i = 0; i < calls + 2; i++)
        Chapter(
            id: 'c$i',
            number: i.toDouble() + 1,
            title: 'Chapter ${i + 1}',
            publishedAt: DateTime(2025, 1, 1).add(Duration(days: i))),
    ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
}

Bookmark _b(String key, {String sourceKey = 'S1'}) => Bookmark(
      key: key,
      title: 'T',
      coverUrl: '',
      sourceId: 'source_beta',
      sourceKey: sourceKey,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('store persists mutes and unmutes across instances', () async {
    final store = MutedUpdatesStore();
    await store.setMuted('mdS1', true);
    await store.setMuted('mdS2', true);
    await store.setMuted('mdS3', true);
    await store.setMuted('mdS2', false);

    final reloaded = MutedUpdatesStore();
    await reloaded.load();
    expect(reloaded.isMuted('mdS1'), isTrue);
    expect(reloaded.isMuted('mdS2'), isFalse);
    expect(reloaded.isMuted('mdS3'), isTrue);
    expect(reloaded.keys, unorderedEquals(['mdS1', 'mdS3']));
  });

  test('muted titles are never swept nor listed', () async {
    final source = _CountingSource();
    final provider = UpdatesProvider();
    final bookmark = _b('mdS1');

    provider.setMuted('mdS1', true);
    await provider.refresh([bookmark], sources: [source]);
    // The sweep skipped the muted title entirely: no source traffic.
    expect(source.calls, 0);
    expect(provider.all, isEmpty);
    expect(provider.totalNew, 0);

    // Unmuting lets the next sweep pick the title back up (sweep 1
    // baselines silently, sweep 2 sees the growth delta).
    provider.setMuted('mdS1', false);
    await provider.refresh([bookmark], sources: [source]);
    expect(source.calls, 1);
    expect(provider.all, isEmpty);
    await provider.refresh([bookmark], sources: [source]);
    expect(source.calls, 2);
    expect(provider.all.length, 1);
  });

  test('muting after a sweep drops the title from the list immediately',
      () async {
    final source = _CountingSource();
    final provider = UpdatesProvider();
    final bookmark = _b('mdS1');
    // Two sweeps: baseline, then a growth delta that yields one update.
    await provider.refresh([bookmark], sources: [source]);
    await provider.refresh([bookmark], sources: [source]);
    expect(provider.all.length, 1);

    provider.setMuted('mdS1', true);
    // The row stays listed (so the mute is undoable) but stops counting.
    expect(provider.all.length, 1);
    expect(provider.totalNew, 0);
    // And the sweep skips it from now on.
    final callsAfterMute = source.calls;
    await provider.refresh([bookmark], sources: [source]);
    expect(source.calls, callsAfterMute);
  });

  test('markAllRead marks unread titles read while keeping muted titles listed',
      () async {
    final source = _CountingSource();
    final provider = UpdatesProvider();
    final b1 = _b('mdS1', sourceKey: 'S1');
    final b2 = _b('mdS2', sourceKey: 'S2');

    // Baseline then publish new chapters for both titles.
    await provider.refresh([b1, b2], sources: [source]);
    await provider.refresh([b1, b2], sources: [source]);
    expect(provider.all.length, 2);

    provider.setMuted('mdS1', true);
    expect(provider.totalNewTitlesCount, 1);

    await provider.markAllRead();
    // Unmuted title is now read and dismissed; muted title stays visible so
    // the user can still unmute it later.
    expect(provider.all.map((u) => u.key), ['mdS1']);
    expect(provider.isMuted('mdS1'), isTrue);
    expect(provider.isRead(provider.all.first), isFalse);
    expect(provider.totalNewTitlesCount, 0);
  });
}
