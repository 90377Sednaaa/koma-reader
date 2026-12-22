import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _FlakyOnlineSource extends ChapterSource {
  bool online = false;

  @override
  String get id => 'source_beta';
  @override
  String get name => 'SourceBeta';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    if (!online) throw Exception('Offline');
    return [
      Chapter(id: 'c1', number: 1, title: 'Chapter 1'),
      Chapter(id: 'c2', number: 2, title: 'Chapter 2'),
      Chapter(id: 'c3', number: 3, title: 'Chapter 3'),
    ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    if (!online) throw Exception('Offline');
    return ['https://example.com/${chapter.id}-p0.jpg'];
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

void main() {
  testWidgets(
      'ReaderScreen refreshes offline chapter list and remaps chapter index on reconnect',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('reader_reconnect_test');
    addTearDown(() {
      DownloadAwareCacheManager.instance = null;
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    final store = DownloadStore();
    await store.recordTitle(
      'mdS1',
      sourceId: 'source_beta',
      title: 'Soloist',
      coverUrl: '',
      sourceKey: 'S1',
    );
    // Only chapter 2 (c2) is downloaded.
    await store.recordChapter(
      'mdS1',
      'c2',
      label: 'Chapter 2',
      number: 2,
      pages: const ['https://example.com/c2-p0.jpg'],
      bytes: 128,
    );
    DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
      store: store,
      root: root,
    );

    final connectivityStream =
        StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectivityStream.close);
    final monitor = ConnectivityMonitor(streamOverride: connectivityStream.stream)
      ..start();
    addTearDown(monitor.dispose);

    final source = _FlakyOnlineSource()..online = false;
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    const entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'Soloist',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          Provider<ConnectivityMonitor>.value(value: monitor),
        ],
        child: MaterialApp(
          home: ReaderScreen(source: source, entry: entry),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Started offline: only c2 is in _chapters at index 0.
    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.debugChapterIndex, 0);

    // Device comes back online!
    source.online = true;
    connectivityStream.add(const [ConnectivityResult.wifi]);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Chapter list expanded to [c1, c2, c3] and c2 remapped cleanly from index 0 -> index 1.
    expect(state.debugChapterIndex, 1);
  });
}
