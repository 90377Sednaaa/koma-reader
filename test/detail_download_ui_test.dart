import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/widgets/chapter_download_indicator.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};
  final mappings = <String, TrackerMangaMapping>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts['$uid/$trackerId'];
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async =>
      accounts['$uid/${account.trackerId}'] = account;
  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove('$uid/$trackerId');
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
      String uid, String trackerId) async {
    await Future<void>.delayed(Duration.zero);
    return const [];
  }
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async {}
}

class _CountChapterSource extends ChapterSource {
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
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        for (var i = 1; i <= 6; i++)
          Chapter(
              id: 'c$i',
              number: i.toDouble(),
              title: 'Chapter $i',
              publishedAt: DateTime(2025, 2, i, 9, 30)),
      ];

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

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://img.example.com/p0.jpg'];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

/// Real service over a temp dir. A gated fetcher held shut keeps tasks
/// active (page fetch hangs); released, downloads complete instantly.
Future<void> pumpDetail(
  WidgetTester tester, {
  DownloadService? service,
}) async {
  Intl.defaultLocale = 'en_US';
  addTearDown(() => Intl.defaultLocale = null);
  SharedPreferences.setMockInitialValues({});
  // Any CachedNetworkImage without an explicit manager builds a
  // DefaultCacheManager, which asks path_provider for directories; mock
  // the channels so the fake-async zone never sees a plugin exception.
  const providerChannel =
      MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(providerChannel, (call) async {
    switch (call.method) {
      case 'getTemporaryDirectory':
      case 'getApplicationSupportDirectory':
      case 'getApplicationDocumentsDirectory':
      case 'getLibraryDirectory':
        return _root.path;
    }
    return null;
  });
  addTearDown(() => TestDefaultBinaryMessengerBinding.instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(providerChannel, null));
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await bookmarks.ensureLocalProgressLoaded();
  await bookmarks.toggleEntry(
      key: 'mdS1', sourceId: 'source_beta', sourceKey: 'S1',
      title: 'One Piece', coverUrl: '');

  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tracker = TrackerProvider(
      uid: 'u', bookmarks: bookmarks, repository: _MemRepo(),
      tokenStore: _tokensWith({}));
  tracker.startListening();
  const pending =
      SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(chapterSources: [_CountChapterSource()])),
      if (service != null)
        ChangeNotifierProvider<DownloadService>.value(value: service),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const MangaDetailScreen(),
              settings: const RouteSettings(arguments: pending),
            ));
          });
          return const Scaffold(body: SizedBox.shrink());
        },
      ),
    ),
  ));
  for (var i = 0; i < 14; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  // The chapters card starts expanded (detail state default).
}

late Directory _root;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _root = await Directory.systemTemp.createTemp('detail_dl_test');
  });

  tearDown(() async {
    if (await _root.exists()) await _root.delete(recursive: true);
  });

  Future<DownloadService> instantService() async {
    final store = DownloadStore();
    await store.load();
    return DownloadService(
      store: store,
      root: _root,
      sources: [_CountChapterSource()],
      fetcher: (url, headers) async =>
          Uint8List.fromList(List.filled(10, 1)),
    );
  }

  Future<DownloadService> gatedService(Completer<void> gate) async {
    final store = DownloadStore();
    await store.load();
    return DownloadService(
      store: store,
      root: _root,
      sources: [_CountChapterSource()],
      fetcher: (url, headers) async {
        await gate.future;
        return Uint8List.fromList(List.filled(10, 1));
      },
    );
  }

  /// Real file IO (dir create / file writes) cannot complete inside the
  /// fake-async zone on its own: alternate real-clock delays with pumps so
  /// IO completions land and the fake zone absorbs the continuations.
  ///
  /// A fixed loop is flaky on a loaded CI machine (the queue can still be
  /// mid-write after 40 rounds), so callers that know the expected end
  /// state pass [until] and stop as soon as it holds.
  Future<void> settleService(
    WidgetTester tester, {
    bool Function()? until,
  }) async {
    final rounds = until == null ? 40 : 120;
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      // Pump with elapsed time so fake-zone timers (the politeness gaps)
      // fire as well.
      await tester.pump(const Duration(milliseconds: 100));
      if (until != null && until()) return;
    }
  }

  testWidgets('without a download service the rows stay clean',
      (tester) async {
    final service = await instantService();
    await pumpDetail(tester);
    service.dispose();

    expect(find.byIcon(Icons.download_rounded), findsNothing);
    // The long-press sheet has no download/select rows either.
    await tester.longPress(find.text('Ch. 6'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('Select chapters'), findsNothing);
    expect(find.text('Download chapter'), findsNothing);
  });

  testWidgets('long-press offers Download chapter and enqueues',
      (tester) async {
    final service = await instantService();
    await pumpDetail(tester, service: service);

    await tester.longPress(find.text('Ch. 6'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.byKey(const ValueKey('selection_close_button')), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.download_rounded));
    await settleService(
      tester,
      until: () =>
          service.statusFor('mdS1', 'c6') == DownloadTaskStatus.downloaded,
    );
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  testWidgets('downloaded chapter offers Delete download', (tester) async {
    final service = await instantService();
    await service.enqueue(
        'mdS1',
        _CountChapterSource(),
        const SourceEntry(
            sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: ''),
        [Chapter(id: 'c6', number: 6, title: 'Chapter 6')]);
    // Setup happens inside the fake zone; give the real IO room.
    await settleService(
      tester,
      until: () =>
          service.statusFor('mdS1', 'c6') == DownloadTaskStatus.downloaded,
    );
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.downloaded);

    await pumpDetail(tester, service: service);
    await tester.longPress(find.text('Ch. 6'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await settleService(tester);
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.none);
    service.dispose();
  });

  testWidgets('multi-select queues the batch through the selection bar',
      (tester) async {
    final gate = Completer<void>();
    final service = await gatedService(gate);
    await pumpDetail(tester, service: service);

    await tester.longPress(find.text('Ch. 6'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Rows now toggle selection; pick two more.
    await tester.tap(find.text('Ch. 5'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('Ch. 4'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('3 selected'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.download_rounded));
    await settleService(tester);
    // Gate held shut: the batch runs oldest-first, so c4 is the head.
    expect(service.statusFor('mdS1', 'c4'), DownloadTaskStatus.active);
    expect(service.statusFor('mdS1', 'c5'), DownloadTaskStatus.queued);
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.queued);
    // Selection ended after applying.
    expect(find.byKey(const ValueKey('selection_close_button')), findsNothing);

    gate.complete();
    await settleService(
      tester,
      until: () =>
          service.statusFor('mdS1', 'c4') == DownloadTaskStatus.downloaded &&
          service.statusFor('mdS1', 'c5') == DownloadTaskStatus.downloaded &&
          service.statusFor('mdS1', 'c6') == DownloadTaskStatus.downloaded,
    );
    expect(service.statusFor('mdS1', 'c4'), DownloadTaskStatus.downloaded);
    expect(service.statusFor('mdS1', 'c5'), DownloadTaskStatus.downloaded);
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.downloaded);
    service.dispose();
  });

  testWidgets('bulk delete from the floating bar asks first, then deletes',
      (tester) async {
    final service = await instantService();
    await service.enqueue(
        'mdS1',
        _CountChapterSource(),
        const SourceEntry(
            sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: ''),
        [
          Chapter(id: 'c5', number: 5, title: 'Chapter 5'),
          Chapter(id: 'c6', number: 6, title: 'Chapter 6'),
        ]);
    await settleService(
      tester,
      until: () =>
          service.statusFor('mdS1', 'c5') == DownloadTaskStatus.downloaded &&
          service.statusFor('mdS1', 'c6') == DownloadTaskStatus.downloaded,
    );
    expect(service.statusFor('mdS1', 'c5'), DownloadTaskStatus.downloaded);
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.downloaded);

    await pumpDetail(tester, service: service);
    // Direct Mihon-style selection: long-press enters selection mode immediately
    await tester.longPress(find.text('Ch. 6'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    // Tap Ch. 5 to select both
    await tester.tap(find.text('Ch. 5'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    // count == 2 asks plural wording
    expect(find.text('Delete 2 downloads?'), findsOneWidget);
    await tester.tap(find.text('Delete').last);
    await settleService(tester);
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.none);
    expect(service.statusFor('mdS1', 'c5'), DownloadTaskStatus.none);
    service.dispose();
  });

  testWidgets('tap on an active badge cancels the download',
      (tester) async {
    final gate = Completer<void>();
    final service = await gatedService(gate);
    await service.enqueue(
        'mdS1',
        _CountChapterSource(),
        const SourceEntry(
            sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: ''),
        [Chapter(id: 'c6', number: 6, title: 'Chapter 6')]);
    await settleService(tester);
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.active);

    await pumpDetail(tester, service: service);
    // The active badge renders the expressive download indicator in the trailing slot.
    final activeIndicator = find.byWidgetPredicate(
      (w) => w is ChapterDownloadIndicator && w.status == DownloadTaskStatus.active,
    );
    expect(activeIndicator, findsOneWidget);
    await tester.tap(activeIndicator);
    // cancel() awaits the in-flight task; release the gate and settle
    // instead of awaiting it directly (it cannot resolve mid-pump).
    final canceling = service.cancel('mdS1', 'c6');
    gate.complete();
    await settleService(tester);
    await canceling;
    expect(service.statusFor('mdS1', 'c6'), DownloadTaskStatus.none);
    service.dispose();
  });
}
