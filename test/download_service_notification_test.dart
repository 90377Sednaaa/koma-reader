import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_notification_manager.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';

class _FakeSource extends ChapterSource {
  @override
  String get id => 'fakesource';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'fs';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [];
  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://img.example.com/p0.jpg',
        'https://img.example.com/p1.jpg',
      ];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async => const [];
  @override
  Future<SourceFeedPage> discover({int page = 1, SourceFeed feed = SourceFeed.latest, Map<String, dynamic> extraParams = const {}}) async => const SourceFeedPage.empty();
}

void main() {
  late Directory root;
  late DownloadStore store;
  late _FakeSource source;
  late NoOpDownloadNotificationManager notificationManager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('koma_download_notif_test_');
    store = DownloadStore();
    await store.load();
    source = _FakeSource();
    notificationManager = NoOpDownloadNotificationManager();
  });

  tearDown(() async {
    try {
      if (root.existsSync()) await root.delete(recursive: true);
    } catch (_) {}
  });

  test('DownloadService updates notification with batch progress and completes', () async {
    final service = DownloadService(
      store: store,
      root: root,
      sources: [source],
      notificationManager: notificationManager,
      fetcher: (url, headers) async => Uint8List.fromList([1, 2, 3]),
      delay: (d) async {},
    );

    const entry = SourceEntry(sourceId: 'fakesource', key: 'm1', title: 'Solo Hero', coverUrl: '');
    final ch1 = Chapter(id: 'c1', number: 1, title: 'Chapter 1');
    final ch2 = Chapter(id: 'c2', number: 2, title: 'Chapter 2');

    await service.enqueue('m1', source, entry, [ch1, ch2]);
    await service.onIdle;

    expect(notificationManager.startOngoingCalls, greaterThanOrEqualTo(1));
    expect(notificationManager.updateProgressCalls, greaterThanOrEqualTo(2));
    expect(notificationManager.stopOngoingCalls, greaterThanOrEqualTo(1));
    expect(notificationManager.showCompleteCalls, 1);
    expect(notificationManager.lastCompletedCount, 2);
    expect(notificationManager.lastFailedCount, 0);

    service.dispose();
  });

  test('DownloadService pause and resume updates notification state', () async {
    final service = DownloadService(
      store: store,
      root: root,
      sources: [source],
      notificationManager: notificationManager,
      fetcher: (url, headers) async => Uint8List.fromList([1, 2, 3]),
      delay: (d) async {},
    );

    const entry = SourceEntry(sourceId: 'fakesource', key: 'm1', title: 'Solo Hero', coverUrl: '');
    final ch1 = Chapter(id: 'c1', number: 1, title: 'Chapter 1');

    await service.enqueue('m1', source, entry, [ch1]);
    service.pause();
    expect(notificationManager.lastIsPaused, isTrue);

    service.resume();
    expect(notificationManager.lastIsPaused, isFalse);

    await service.onIdle;
    service.dispose();
  });
}
