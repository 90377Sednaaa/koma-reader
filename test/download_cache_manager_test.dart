import 'dart:io';


import 'package:file/local.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';

/// Minimal fallback double: records cache-lookup calls and serves a
/// sentinel file for downloads. No real IO.
class _RecordingFallback implements BaseCacheManager {
  int cacheLookups = 0;
  int streamCalls = 0;
  final LocalFileSystem fs = LocalFileSystem();

  @override
  Future<FileInfo?> getFileFromCache(String key,
          {bool ignoreMemCache = false}) async {
    cacheLookups++;
    return null;
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    streamCalls++;
    return Stream.value(FileInfo(
      fs.file('sentinel-$streamCalls.bin'),
      FileSource.Online,
      DateTime.now(),
      url,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late Directory root;
  late DownloadStore store;
  late _RecordingFallback fallback;
  late DownloadAwareCacheManager manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('dl_cache_test');
    store = DownloadStore();
    await store.load();
    fallback = _RecordingFallback();
    manager = DownloadAwareCacheManager(
        store: store, root: root, fallback: fallback);
    await store.recordTitle('fsS1',
        sourceId: 'fakesource', title: 'Soloist', coverUrl: '');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> seedPage(String relPath, List<int> bytes) async {
    final f = File('${root.path}/$relPath');
    await f.create(recursive: true);
    await f.writeAsBytes(bytes);
  }

  test('registry-backed url serves the local file as a cache hit',
      () async {
    await store.recordChapter('fsS1', 'ch1',
        label: 'Ch. 1',
        number: 1,
        pages: ['https://img.example.com/p0.jpg'],
        bytes: 4);
    await seedPage('fsS1/ch1/0.jpg', [1, 2, 3, 4]);

    final info = await manager.getFileFromCache('https://img.example.com/p0.jpg');

    expect(info, isNotNull);
    expect(info!.source, FileSource.Cache);
    expect(await info.file.readAsBytes(), [1, 2, 3, 4]);
    expect(fallback.cacheLookups, 0);
  });

  test('unknown url delegates to the fallback manager', () async {
    final info =
        await manager.getFileFromCache('https://img.example.com/other.jpg');
    expect(info, isNull);
    expect(fallback.cacheLookups, 1);
  });

  test('getFileStream serves downloaded pages without the fallback',
      () async {
    await store.recordChapter('fsS1', 'ch1',
        label: 'Ch. 1',
        number: 1,
        pages: ['https://img.example.com/p0.jpg'],
        bytes: 2);
    await seedPage('fsS1/ch1/0.jpg', [9, 9]);

    final responses =
        await manager.getFileStream('https://img.example.com/p0.jpg').toList();

    expect(responses, hasLength(1));
    expect(responses.single, isA<FileInfo>());
    expect(await (responses.single as FileInfo).file.readAsBytes(), [9, 9]);
    expect(fallback.streamCalls, 0);
  });

  test('getFileStream falls through for non-downloaded urls', () async {
    final responses =
        await manager.getFileStream('https://img.example.com/live.jpg').toList();

    expect(responses, hasLength(1));
    expect((responses.single as FileInfo).source, FileSource.Online);
    expect(fallback.streamCalls, 1);
  });

  test('missing file on disk (sweep pending) falls through gracefully',
      () async {
    await store.recordChapter('fsS1', 'ch1',
        label: 'Ch. 1',
        number: 1,
        pages: ['https://img.example.com/p0.jpg'],
        bytes: 2);

    final responses =
        await manager.getFileStream('https://img.example.com/p0.jpg').toList();
    expect(fallback.streamCalls, 1);
    expect((responses.single as FileInfo).source, FileSource.Online);
  });

  test('getSingleFile returns the downloaded bytes', () async {
    await store.recordChapter('fsS1', 'ch1',
        label: 'Ch. 1',
        number: 1,
        pages: ['https://img.example.com/p0.jpg'],
        bytes: 2);
    await seedPage('fsS1/ch1/0.jpg', [5, 6]);

    final f =
        await manager.getSingleFile('https://img.example.com/p0.jpg');
    expect(await f.readAsBytes(), [5, 6]);
  });
}
