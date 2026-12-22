// test/screens/detail_missing_source_test.dart
//
// A restored title whose extension is not installed used to render a silently
// empty chapter card with an enabled Continue button. It must instead explain
// itself and offer the one action that helps.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/stub_source_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';

class _FakeStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
          String uid, String trackerId) async =>
      const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
      String uid, String trackerId, int trackerMangaId) async {}
}

const _sourceId = 'mihon_8123456';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _mount(WidgetTester tester) async {
  final catalog = CatalogProvider();
  final bookmarks = BookmarkProvider(uid: 'u', store: _FakeStore());
  final tracker = TrackerProvider(uid: 'u', bookmarks: bookmarks, repository: _MemRepo());
  addTearDown(bookmarks.dispose);
  addTearDown(tracker.dispose);

  const entry = SourceEntry(
    sourceId: _sourceId,
    key: '/series/lost',
    title: 'Lost Title',
    coverUrl: '',
  );

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: const RouteSettings(
                  arguments: DetailArgs(entry: entry),
                ),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a missing extension explains itself instead of showing no '
      'chapters', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _mount(tester);

    expect(find.text('Lost Title'), findsOneWidget);
    expect(
      find.text("This title's extension isn't installed"),
      findsOneWidget,
    );
    expect(
      find.textContaining('progress and bookmarks are intact'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('detail_open_extensions')), findsOneWidget);
    // Second way out: the extension may no longer exist in any repo, so
    // matching the title to a source the device can run is the only way back.
    expect(find.byKey(const ValueKey('detail_match_source')), findsOneWidget);
    // The old failure mode: a chapter card that claimed nothing carried the
    // title, with no explanation of why.
    expect(find.text('No source carries this title yet.'), findsNothing);
  });

  testWidgets('the state names the extension when the backup recorded it',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      StubSourceStore.storageKey: jsonEncode({
        _sourceId: {'name': 'Example Source', 'lang': 'en'},
      }),
    });
    await _mount(tester);

    expect(find.text("Example Source isn't installed"), findsOneWidget);
  });
}
