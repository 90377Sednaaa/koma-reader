import 'package:material_ui/material_ui.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/tracker/tracker_token_store.dart';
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

/// In-memory TrackerRepository (copied verbatim from
/// test/sync_engine_push_test.dart).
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
    return [
      ...mappings.values.where((m) => m.tracker == trackerId),
    ];
  }

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;

  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

/// Stand-in catalog source so the detail screen has an ordered source list;
/// the entry-mode identity (source_beta/s1) maps to bookmark key `mdS1`.
class _FakeSource extends ChapterSource {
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
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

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
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

class _RecordingBookmarks extends BookmarkProvider {
  _RecordingBookmarks({required super.uid})
      : super(store: _FakeFirestore(), localProgress: LocalProgressStore());
  final setStatusCalls = <(String, String)>[];
  @override
  Future<void> setStatus({required String key, required String status}) {
    setStatusCalls.add((key, status));
    return super.setStatus(key: key, status: status);
  }
}

class _RecordingTracker extends TrackerProvider {
  _RecordingTracker({required super.uid, required super.bookmarks,
      required super.repository, required super.tokenStore});
  final pushes = <(String, TrackerStatus)>[];
  bool connected = true;
  @override
  bool get isConnected => connected;
  @override
  Future<void> pushStatusFor(
      {required String bookmarkKey, required TrackerStatus status}) async {
    pushes.add((bookmarkKey, status));
  }
}

TrackerTokenStore _tokensWith(Map<String, String> backing) =>
    TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async =>
          v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

void main() {
  late _MemRepo repo;
  late _RecordingBookmarks bookmarks;
  late _RecordingTracker tracker;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = _MemRepo();
    bookmarks = _RecordingBookmarks(uid: 'u');
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdS1', sourceId: 'source_beta', sourceKey: 'S1',
        title: 'One Piece', coverUrl: '');
  });

  Widget pump(WidgetTester tester, {SourceEntry? entry}) {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tracker = _RecordingTracker(uid: 'u', bookmarks: bookmarks,
        repository: repo, tokenStore: _tokensWith({}));
    // Hydrates mappings from [repo] via fetchMappings (resolves
    // immediately), so mappingFor('mdS1') sees the seeded mapping.
    tracker.startListening();
    final pending = entry ??
        const SourceEntry(
            sourceId: 'source_beta', key: 'S1', title: 'One Piece',
            coverUrl: '');
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [_FakeSource()])),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            // Push the real screen with entry-mode route args on first
            // frame, exactly as the library cards do.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                // Entry-mode route args, exactly as the library/source
                // grids push them (a bare SourceEntry, no wrapper map).
                settings: RouteSettings(arguments: pending),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );
  }

  /// Bounded frame flush instead of pumpAndSettle: the details card keeps
  /// looping loader animations alive while the (faked) chapter list
  /// resolves, which would spin pumpAndSettle forever.
  Future<void> settleFrames(WidgetTester tester) async {
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('status button opens the picker sheet with five options',
      (tester) async {
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    await tester.tap(find.byKey(const Key('status-button')));
    await settleFrames(tester);

    for (final label in ['Reading', 'Plan to Read', 'On Hold', 'Dropped',
        'Completed']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('picking a status saves locally and pushes when '
      'tracked+connected', (tester) async {
    // Mark the title tracked so the push path is live: the mapping is
    // hydrated into the provider through startListening()'s fetchMappings
    // pass over the shared in-memory repo.
    repo.mappings['anilist:30013'] = TrackerMangaMapping(tracker:
        'anilist', trackerMangaId: 30013, bookmarkKey: 'mdS1',
        sourceId: 'source_beta', sourceKey: 'S1', state:
        TrackerMappingState.ok);
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    expect(tracker.mappingFor('mdS1'), isNotNull,
        reason: 'mapping hydration should have completed');
    await tester.tap(find.byKey(const Key('status-button')));
    await settleFrames(tester);
    await tester.tap(find.text('Reading'));
    await settleFrames(tester);

    expect(bookmarks.setStatusCalls, contains(('mdS1', 'reading')));
    expect(tracker.pushes, contains(('mdS1', TrackerStatus.reading)));
    // The button now mirrors the chosen status.
    expect(find.text('Reading'), findsOneWidget);
  });

  testWidgets('clearing from the sheet resets the button label',
      (tester) async {
    await bookmarks.setStatus(key: 'mdS1', status: 'reading');
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);

    await tester.tap(find.byKey(const Key('status-button')));
    await settleFrames(tester);
    await tester.tap(find.text('Clear status'));
    await settleFrames(tester);

    expect(bookmarks.setStatusCalls.last, ('mdS1', ''));
    expect(find.text('Set status'), findsOneWidget);
  });

  testWidgets('status on an UNtracked title auto-tracks and still pushes',
      (tester) async {
    // The SourceBeta entry carries its AniList id, so the status mirror can
    // auto-map the title without a manual import first.
    final entry = const SourceEntry(
        sourceId: 'source_beta', key: 'S1', title: 'One Piece',
        coverUrl: '', externalIds: {'al': '30013'});
    await tester.pumpWidget(pump(tester, entry: entry));
    await settleFrames(tester);

    expect(tracker.mappingFor('mdS1'), isNull,
        reason: 'this title deliberately starts untracked');
    await tester.tap(find.byKey(const Key('status-button')));
    await settleFrames(tester);
    await tester.tap(find.text('Reading'));
    await settleFrames(tester);

    expect(bookmarks.setStatusCalls, contains(('mdS1', 'reading')));
    expect(tracker.pushes, contains(('mdS1', TrackerStatus.reading)),
        reason: 'the manual status must mirror to AniList anyway');
    expect(repo.mappings['anilist:30013']?.bookmarkKey, 'mdS1',
        reason: 'the untracked title should be auto-mapped');
    expect(find.text('Reading'), findsOneWidget);
  });

  testWidgets('status pill renders whichever local status is saved',
      (tester) async {
    // Local names are NOT AniList wire values; before the fix the pill
    // fed them through trackerStatusFor() and every one degraded to
    // 'Reading'.
    await bookmarks.setStatus(key: 'mdS1', status: 'onHold');
    await tester.pumpWidget(pump(tester));
    await settleFrames(tester);
    expect(find.text('On Hold'), findsOneWidget);
    expect(find.text('Reading'), findsNothing);

    await bookmarks.setStatus(key: 'mdS1', status: 'completed');
    await settleFrames(tester);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Reading'), findsNothing);
  });

  testWidgets('setting status on unbookmarked manga provides Add to Saved Library option and saves it', (tester) async {
    final entry = const SourceEntry(
      sourceId: 'source_beta',
      key: 'S2',
      title: 'Chainsaw Man',
      coverUrl: '',
    );
    await tester.pumpWidget(pump(tester, entry: entry));
    await settleFrames(tester);

    expect(bookmarks.isBookmarkedKey('mdS2'), isFalse);

    // Open status sheet
    await tester.tap(find.byKey(const Key('status-button')));
    await settleFrames(tester);

    // Verify Add to Saved Library is displayed in the sheet
    expect(find.text('Add to Saved Library'), findsOneWidget);

    // Select Reading
    await tester.tap(find.text('Reading'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settleFrames(tester);

    // Verify title is now saved in bookmarks
    expect(bookmarks.isBookmarkedKey('mdS2'), isTrue);
    expect(bookmarks.setStatusCalls, contains(('mdS2', 'reading')));
  });
}
