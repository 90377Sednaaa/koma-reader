import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/kitsu/kitsu_tracker_api.dart';
import 'package:koma/tracker/mal/mal_tracker_api.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/manga_tracking_sheet.dart';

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
    String uid,
    String trackerId,
  ) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
    String uid,
    String trackerId,
  ) async =>
      [...mappings.values.where((m) => m.tracker == trackerId)];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;
  @override
  Future<void> deleteMapping(
    String uid,
    String trackerId,
    int trackerMangaId,
  ) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('MangaTrackingSheet searches & links a second tracker, steps chapter, and unlinks one cleanly', (tester) async {
    final tokenMap = <String, String>{};
    final tokens = TrackerTokenStore(
      read: (k) async => tokenMap[k],
      write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
      delete: (k) async => tokenMap.remove(k),
    );
    final malMock = MockClient((req) async {
      if (req.url.path.endsWith('/oauth2/token')) {
        return http.Response(jsonEncode({'access_token': 'mal_tok'}), 200);
      }
      if (req.url.path.endsWith('/users/@me')) {
        return http.Response(jsonEncode({'id': 1, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'node': {
                  'id': 121496,
                  'title': 'Solo Leveling',
                  'media_type': 'manhwa',
                  'num_chapters': 200,
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/my_list_status')) {
        return http.Response('{}', 200);
      }
      return http.Response('', 404);
    });
    final kitsuMock = MockClient((req) async {
      if (req.url.path == '/api/oauth/token') {
        return http.Response(jsonEncode({'access_token': 'k_tok'}), 200);
      }
      if (req.url.path == '/api/edge/users') {
        return http.Response(
          jsonEncode({'data': [{'id': '2', 'attributes': {'name': 'KUser'}}]}),
          200,
        );
      }
      if (req.url.path == '/api/edge/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': '40870',
                'attributes': {
                  'canonicalTitle': 'Solo Leveling',
                  'subtype': 'manhwa',
                  'chapterCount': 200,
                },
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path.startsWith('/api/edge/library-entries')) {
        return http.Response(jsonEncode({'data': {'id': 'le_1'}}), 200);
      }
      return http.Response('{"data":[]}', 200);
    });

    final settings = TrackerSettingsStore();
    await settings.load();
    final provider = TrackerProvider(
      uid: 'u',
      malApi: MalTrackerApiClient(client: malMock),
      kitsuApi: KitsuTrackerApiClient(client: kitsuMock),
      repository: _MemRepo(),
      tokenStore: tokens,
      settings: settings,
    );
    addTearDown(provider.dispose);

    await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id');
    await provider.connectKitsu(username: 'u', password: 'p');
    await provider.bindTrackerToBookmark(
      service: TrackerServiceId.mal,
      bookmarkKey: 'ext:solo',
      target: const TrackerSearchResult(
        service: TrackerServiceId.mal,
        remoteId: 121496,
        title: 'Solo Leveling',
        totalChapters: 200,
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showMangaTrackingSheet(
                  ctx,
                  bookmarkKey: 'ext:solo',
                  title: 'Solo Leveling',
                ),
                child: const Text('Open tracking'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open tracking'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tracking_linked_mal')), findsOneWidget);
    expect(find.byKey(const Key('tracking_add_kitsu')), findsOneWidget);

    // Search and bind Kitsu alongside MAL! Use bounded pumps because empty
    // CoverImage URLs render a repeating shimmer placeholder.
    await tester.tap(find.byKey(const Key('tracking_add_kitsu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('tracking_result_kitsu_40870')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('tracking_linked_mal')), findsOneWidget);
    expect(find.byKey(const Key('tracking_linked_kitsu')), findsOneWidget);

    // Increment MAL chapter progress from 0 to 1.
    await tester.tap(find.byKey(const Key('tracking_inc_mal')));
    await tester.pumpAndSettle();
    expect(
      provider.mappingForTracker('ext:solo', TrackerServiceId.mal)?.progress,
      1,
    );

    // Unlink MAL while Kitsu remains linked.
    await tester.tap(find.byKey(const Key('tracking_unlink_mal')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unlink'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tracking_linked_mal')), findsNothing);
    expect(find.byKey(const Key('tracking_linked_kitsu')), findsOneWidget);
  });

  testWidgets('MangaTrackingSheet shows English alt subtitle under Romaji MAL search hits', (tester) async {
    final tokenMap = <String, String>{};
    final tokens = TrackerTokenStore(
      read: (k) async => tokenMap[k],
      write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
      delete: (k) async => tokenMap.remove(k),
    );
    final malMock = MockClient((req) async {
      if (req.url.path.endsWith('/oauth2/token')) {
        return http.Response(jsonEncode({'access_token': 'mal_tok'}), 200);
      }
      if (req.url.path.endsWith('/users/@me')) {
        return http.Response(jsonEncode({'id': 1, 'name': 'MalUser'}), 200);
      }
      if (req.url.path == '/v2/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'node': {
                  'id': 144267,
                  'title': 'Kaoru Hana wa Rin to Saku',
                  'alternative_titles': {
                    'en': 'The Fragrant Flower Blooms with Dignity',
                    'ja': '薫る花は凛と咲く',
                  },
                  'media_type': 'manga',
                  'num_chapters': 140,
                },
              },
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 200);
    });

    final settings = TrackerSettingsStore();
    await settings.load();
    final provider = TrackerProvider(
      uid: 'u',
      malApi: MalTrackerApiClient(client: malMock),
      repository: _MemRepo(),
      tokenStore: tokens,
      settings: settings,
    );
    addTearDown(provider.dispose);
    await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id');

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showMangaTrackingSheet(
                  ctx,
                  bookmarkKey: 'ext:kaoru',
                  title: 'The Fragrant Flower Blooms with Dignity',
                ),
                child: const Text('Open tracking'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open tracking'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tracking_add_mal')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Kaoru Hana wa Rin to Saku'), findsOneWidget);
    expect(find.text('The Fragrant Flower Blooms with Dignity'), findsWidgets);
  });
}
