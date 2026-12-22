import 'dart:io';
import 'dart:typed_data';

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
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/reader_prefs_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _TwoChapterSource extends ChapterSource {
  @override
  String get id => 'stub';
  @override
  String get name => 'Stub';
  @override
  String get keyPrefix => 'st';
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'ch1', number: 1, title: 'Ch 1'),
        Chapter(id: 'ch2', number: 2, title: 'Ch 2'),
      ];
  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://example.com/${chapter.id}_1.jpg'];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
}

void main() {
  late Directory root;
  late DownloadStore store;
  late DownloadService downloads;
  late BookmarkProvider bookmarks;
  late _TwoChapterSource source;

  setUp(() {
    root = Directory.systemTemp.createTempSync('koma_auto_dl_');
    source = _TwoChapterSource();
    unmeteredNetworkCheckOverride = () async => true;
  });

  tearDown(() async {
    unmeteredNetworkCheckOverride = null;
    await MihonExtensionService.instance.setGlobalIncognito(false);
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Future<void> pumpReader(
    WidgetTester tester, {
    required Map<String, Object> prefs,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    store = DownloadStore();
    await tester.runAsync(() async => store.load());
    downloads = DownloadService(
      store: store,
      root: root,
      sources: [source],
      fetcher: (_, _) async => Uint8List.fromList([1, 2, 3, 4]),
      delay: (_) async {},
    );
    addTearDown(downloads.dispose);
    downloads.pause(); // Keep queued items inspectable without disk race.
    bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ],
        child: MaterialApp(
          home: ReaderScreen(
            entry: const SourceEntry(
              sourceId: 'stub',
              key: 'S1',
              title: 'Auto DL Manga',
              coverUrl: '',
            ),
            source: source,
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('enqueues next chapter when enabled on Wi-Fi', (tester) async {
    await pumpReader(tester, prefs: {
      ReaderPrefsStore.keyAutoDownloadNext: true,
      ReaderPrefsStore.keyAutoDownloadWifiOnly: true,
    });
    expect(downloads.statusFor('stS1', 'ch2'), DownloadTaskStatus.queued);
  });

  testWidgets('skips auto-download on mobile data when Wi-Fi only is on',
      (tester) async {
    unmeteredNetworkCheckOverride = () async => false;
    await pumpReader(tester, prefs: {
      ReaderPrefsStore.keyAutoDownloadNext: true,
      ReaderPrefsStore.keyAutoDownloadWifiOnly: true,
    });
    expect(downloads.statusFor('stS1', 'ch2'), DownloadTaskStatus.none);
  });

  testWidgets('allows auto-download on mobile data when Wi-Fi only is off',
      (tester) async {
    unmeteredNetworkCheckOverride = () async => false;
    await pumpReader(tester, prefs: {
      ReaderPrefsStore.keyAutoDownloadNext: true,
      ReaderPrefsStore.keyAutoDownloadWifiOnly: false,
    });
    expect(downloads.statusFor('stS1', 'ch2'), DownloadTaskStatus.queued);
  });

  testWidgets('skips auto-download when disabled or in Incognito',
      (tester) async {
    await pumpReader(tester, prefs: {
      ReaderPrefsStore.keyAutoDownloadNext: false,
    });
    expect(downloads.statusFor('stS1', 'ch2'), DownloadTaskStatus.none);

    await tester.runAsync(
      () => MihonExtensionService.instance.setGlobalIncognito(true),
    );
    await pumpReader(tester, prefs: {
      ReaderPrefsStore.keyAutoDownloadNext: true,
      ReaderPrefsStore.keyAutoDownloadWifiOnly: false,
    });
    expect(downloads.statusFor('stS1', 'ch2'), DownloadTaskStatus.none);
  });
}
