import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/koma_database.dart';

const _pages = [
  'https://img.example.com/a/p0.jpg',
  'https://img.example.com/a/p1.jpg',
  'https://img.example.com/a/p2.jpg',
];

class _FakeSource extends ChapterSource {
  int pagesCallCount = 0;
  List<String> urls = _pages;

  @override
  String get id => 'fakesource';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'fs';
  @override
  Map<String, String> get imageHeaders => const {'Referer': 'https://x.com/'};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async =>
      [for (var i = 1; i <= 2; i++) chapter('ch$i')];

  @override
  Future<List<String>> pages(Chapter chapter) async {
    pagesCallCount++;
    return urls;
  }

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

const _entry = SourceEntry(
    sourceId: 'fakesource', key: 'S1', title: 'Soloist', coverUrl: '');

/// A source whose first page is uploaded as two stacked chunks.
class _SplitPageSource extends _FakeSource {
  @override
  Future<List<List<String>>> pageImages(Chapter chapter) async => [
        [_pages[0], _pages[1]],
        [_pages[2]],
      ];
}

Chapter chapter(String id) =>
    Chapter(id: id, number: 1, title: 'Chapter $id');

void main() {
  late Directory root;
  late DownloadStore store;
  late _FakeSource source;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('dl_test');
    store = DownloadStore();
    await store.load();
    source = _FakeSource();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  /// A fetcher that records every (url) call and hands back 100 bytes.
  (DownloadService, List<String> Function()) makeService(
      {Future<Uint8List> Function(String url)? onFetch,
      List<Duration>? recordedDelays,
      DateTime Function()? now}) {
    final calls = <String>[];
    final service = DownloadService(
      store: store,
      root: root,
      sources: [source],
      fetcher: (url, headers) async {
        calls.add(url);
        if (onFetch != null) return onFetch(url);
        return Uint8List.fromList(List.filled(100, 7));
      },
      delay: (d) async => recordedDelays?.add(d),
      now: now,
    );
    return (service, () => calls);
  }

  test('happy path: pages fetched in order, recorded, files on disk',
      () async {
    final (service, calls) = makeService();
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.onIdle;

    expect(calls(), _pages);
    expect(source.pagesCallCount, 1);
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.downloaded);
    expect(store.isDownloaded('fsS1', 'ch1'), isTrue);
    expect(store.pagesFor('fsS1', 'ch1'), _pages);
    expect(store.bytesFor('fsS1'), 300);
    final file = File('${root.path}/fsS1/ch1/0.jpg');
    expect(await file.exists(), isTrue);
    expect(await file.length(), 100);
    service.dispose();
  });

  test('every chunk of a split page is downloaded and the groups recorded',
      () async {
    final split = _SplitPageSource();
    final calls = <String>[];
    final service = DownloadService(
      store: store,
      root: root,
      sources: [split],
      fetcher: (url, headers) async {
        calls.add(url);
        return Uint8List.fromList(List.filled(100, 7));
      },
      delay: (d) async {},
    );
    await service.enqueue('fsS1', split, _entry, [chapter('ch1')]);
    await service.onIdle;

    // Both chunks of the split page are on disk...
    expect(calls, _pages);
    expect(store.pagesFor('fsS1', 'ch1'), _pages);
    expect(await File('${root.path}/fsS1/ch1/1.jpg').exists(), isTrue);
    // ...and the reader learns that they are ONE page.
    expect(store.pageGroupsFor('fsS1', 'ch1'), [
      [_pages[0], _pages[1]],
      [_pages[2]],
    ]);
    service.dispose();
  });

  test('politeness: first request immediate, same-host repeats gapped',
      () async {
    final delays = <Duration>[];
    // Frozen clock: the gap is computed from wall-clock time, so on a loaded
    // machine enough time can elapse between pages that the gap is already
    // satisfied and the delay is skipped - which is exactly how this test used
    // to flake. Freezing time makes the elapsed part always zero.
    final frozen = DateTime.utc(2026, 1, 1);
    final (service, _) =
        makeService(recordedDelays: delays, now: () => frozen);
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.onIdle;

    // Page 1 runs immediately (no gap -> no delay call); repeats gapped.
    expect(delays, hasLength(2));
    for (final d in delays) {
      expect(d.inMilliseconds, inInclusiveRange(100, 500));
    }
    service.dispose();
  });

  test('enqueue is idempotent per chapter', () async {
    final (service, calls) = makeService();
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.onIdle;

    expect(calls().length, 3);
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  test('cancel while queued leaves nothing behind', () async {
    // Page fetch blocks until released so the first chapter stays active
    // and the second stays queued.
    final gate = Completer<void>();
    final (service, _) = makeService(
        onFetch: (url) async {
          if (url.endsWith('p0.jpg')) await gate.future;
          return Uint8List.fromList(List.filled(100, 7));
        },
    );
    await service.enqueue(
        'fsS1', source, _entry, [chapter('ch1'), chapter('ch2')]);
    // Let the loop pick up ch1.
    await Future<void>.delayed(Duration.zero);
    await service.cancel('fsS1', 'ch2');
    gate.complete();
    await service.onIdle;

    expect(service.statusFor('fsS1', 'ch2'), DownloadTaskStatus.none);
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  test('cancel while active discards partial files and lands on none',
      () async {
    final gate = Completer<void>();
    final (service, _) = makeService(
        onFetch: (url) async {
          if (url.endsWith('p2.jpg')) await gate.future;
          return Uint8List.fromList(List.filled(100, 7));
        },
    );
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    // Wait until the first two pages are written and the third hangs.
    while (service.progressFor('fsS1', 'ch1')?.done != 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // cancel() awaits the in-flight task, so the gate must release
    // without waiting on cancel first.
    final canceling = service.cancel('fsS1', 'ch1');
    gate.complete();
    await canceling;
    await service.onIdle;

    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.none);
    expect(store.isDownloaded('fsS1', 'ch1'), isFalse);
    expect(Directory('${root.path}/fsS1/ch1').existsSync(), isFalse);
    expect(store.titleOf('fsS1'), isNull); // empty title record cleaned
    service.dispose();
  });

  test('fetch failure cleans the chapter dir and lands on failed',
      () async {
    var shouldFail = true;
    final (service, _) = makeService(onFetch: (url) async {
      if (url.endsWith('p1.jpg') && shouldFail) {
        throw Exception('boom');
      }
      return Uint8List.fromList(List.filled(100, 7));
    });

    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.onIdle;
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.failed);
    expect(store.isDownloaded('fsS1', 'ch1'), isFalse);
    expect(Directory('${root.path}/fsS1/ch1').existsSync(), isFalse);

    // The fetcher now succeeds: a re-enqueue retries and completes.
    shouldFail = false;
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.onIdle;
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  test('deleteTitle while active cancels the task and clears the title',
      () async {
    final gate = Completer<void>();
    final (service, _) = makeService(
        onFetch: (url) async {
          if (url.endsWith('p0.jpg')) await gate.future;
          return Uint8List.fromList(List.filled(100, 7));
        },
    );
    await store.recordTitle('fsS1',
        sourceId: 'fakesource', title: 'Soloist', coverUrl: '');
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await Future<void>.delayed(Duration.zero);

    final deleting = service.deleteTitle('fsS1');
    gate.complete();
    await deleting;
    await service.onIdle;

    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.none);
    expect(store.titleOf('fsS1'), isNull);
    expect(Directory('${root.path}/fsS1').existsSync(), isFalse);
    service.dispose();
  });

  test('sweepOrphans deletes unreferenced files, keeps registered ones',
      () async {
    final (service, _) = makeService();
    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await service.onIdle;

    final stray =
        File('${root.path}/fsOld/ch99/0.jpg')..createSync(recursive: true);
    final staleIdx =
        File('${root.path}/fsS1/ch1/9.jpg')..createSync(recursive: true);

    await service.sweepOrphans();

    expect(stray.existsSync(), isFalse);
    expect(staleIdx.existsSync(), isFalse);
    expect(File('${root.path}/fsS1/ch1/0.jpg').existsSync(), isTrue);
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  test('pause() holds queue and resume() completes downloads', () async {
    final (service, calls) = makeService();
    service.pause();
    expect(service.isPaused, isTrue);

    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Because it's paused, no pages should have been fetched
    expect(calls(), isEmpty);
    expect(service.totalPendingCount, 1);
    expect(service.queueItems.length, 1);
    expect(service.queueItems.first.chapterId, 'ch1');

    // Resume downloading
    service.resume();
    expect(service.isPaused, isFalse);
    await service.onIdle;

    expect(calls(), _pages);
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  test('reorderQueue() changes chapter priority in queue', () async {
    final gate = Completer<void>();
    final (service, calls) = makeService(
      onFetch: (url) async {
        if (url == _pages.first) await gate.future;
        return Uint8List.fromList(List.filled(100, 7));
      },
    );

    // Enqueue 3 chapters: ch1 will start (and wait on gate), ch2 and ch3 will queue
    await service.enqueue(
        'fsS1', source, _entry, [chapter('ch1'), chapter('ch2'), chapter('ch3')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(service.currentItem?.chapterId, 'ch1');
    expect(service.queueItems.map((q) => q.chapterId).toList(), ['ch2', 'ch3']);

    // Reorder: move ch3 to top of queue (index 1 -> index 0)
    service.reorderQueue(1, 0);
    expect(service.queueItems.map((q) => q.chapterId).toList(), ['ch3', 'ch2']);

    // Let ch1 finish
    gate.complete();
    await service.onIdle;

    // Verify ch3 ran before ch2
    expect(service.statusFor('fsS1', 'ch3'), DownloadTaskStatus.downloaded);
    expect(service.statusFor('fsS1', 'ch2'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  test('clearQueue() cancels pending tasks and empties queue', () async {
    final gate = Completer<void>();
    final (service, _) = makeService(
      onFetch: (url) async {
        await gate.future;
        return Uint8List.fromList(List.filled(100, 7));
      },
    );

    await service.enqueue(
        'fsS1', source, _entry, [chapter('ch1'), chapter('ch2'), chapter('ch3')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(service.totalPendingCount, 3);
    final clearing = service.clearQueue();
    gate.complete();
    await clearing;
    await service.onIdle;

    expect(service.totalPendingCount, 0);
    expect(service.queueItems, isEmpty);
    expect(service.currentItem, isNull);
    service.dispose();
  });

  test('cancel() triggers CancelToken immediately and does not mark chapter failed',
      () async {
    final fetchStarted = Completer<void>();
    CancelToken? observedToken;
    final service = DownloadService(
      store: store,
      root: root,
      delay: (_) async {},
      cancellableFetcher: (url, headers, cancelToken) async {
        observedToken = cancelToken;
        if (!fetchStarted.isCompleted) fetchStarted.complete();
        await cancelToken.whenCancel;
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
        );
      },
    );

    await service.enqueue('fsS1', source, _entry, [chapter('ch1')]);
    await fetchStarted.future;
    expect(observedToken?.isCancelled, isFalse);

    await service.cancel('fsS1', 'ch1');
    await service.onIdle;

    expect(observedToken?.isCancelled, isTrue);
    expect(service.statusFor('fsS1', 'ch1'), DownloadTaskStatus.none);
    expect(store.isDownloaded('fsS1', 'ch1'), isFalse);
    expect(Directory('${root.path}/fsS1/ch1').existsSync(), isFalse);
    service.dispose();
  });

  test('sweepOrphans preserves _tmp dirs referenced in persisted queue',
      () async {
    await KomaDatabase.instance.writeString(
      DownloadService.persistedQueueKey,
      jsonEncode([
        {
          'key': 'fsS1',
          'chapter': {'id': 'chQueued', 'number': 1, 'title': 'Chapter 1'},
        },
      ]),
    );

    final queuedTmp =
        File('${root.path}/fsS1/chQueued_tmp/0.jpg')..createSync(recursive: true);
    final orphanTmp =
        File('${root.path}/fsS1/chOrphan_tmp/0.jpg')..createSync(recursive: true);

    final (service, _) = makeService();
    await service.sweepOrphans();

    expect(queuedTmp.existsSync(), isTrue);
    expect(orphanTmp.existsSync(), isFalse);
    service.dispose();
  });
}
