import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/migration/migration_sheet.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/migration_service.dart';
import 'package:koma/tracker/matching/match_engine.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeExtensionService extends MihonExtensionService {
  final Map<String, dynamic> searchResult;

  _FakeExtensionService({
    this.searchResult = const {'entries': [], 'hasMore': false},
  });

  @override
  Future<Map<String, dynamic>> search(
    String sourceId,
    String query, {
    int page = 1,
    List<Map<String, dynamic>> filters = const [],
  }) async =>
      searchResult;

  @override
  Future<List<Map<String, dynamic>>> getChapters(
    String sourceId,
    String url, {
    String? title,
    String? memo,
  }) async =>
      const [];
}

class _ErrorThrowingSourceAdapter extends MihonSourceAdapter {
  _ErrorThrowingSourceAdapter()
      : super(
          sourceId: '12345',
          sourceName: 'Asura Scans',
          baseUrl: 'https://asuracomic.net',
          service: MihonExtensionService(),
        );

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    throw Exception('HTTP 403 Cloudflare challenge detected');
  }

  @override
  String? seriesUrl(SourceEntry entry) => 'https://asuracomic.net/series/test';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Mihon Extension Source Migration & Progress Remapping', () {
    test('findCandidates matches manga against MihonSourceAdapter target', () async {
      final fakeService = _FakeExtensionService(
        searchResult: {
          'entries': [
            {
              'url': '/series/solo-leveling',
              'title': 'Solo Leveling',
              'thumbnail_url': 'https://example.com/cover.jpg',
            },
            {
              'url': '/series/omniscient-reader',
              'title': 'Omniscient Reader',
              'thumbnail_url': 'https://example.com/orv.jpg',
            },
          ],
          'hasMore': false,
        },
      );

      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
        service: fakeService,
      );

      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: 'wc_solo',
        title: 'Solo Leveling',
        coverUrl: 'https://example.com/wc_cover.jpg',
      );

      final candidates = await findCandidates(
        origin: origin,
        targetSource: adapter,
      );

      expect(candidates.isNotEmpty, isTrue);
      expect(candidates.first.entry.title, equals('Solo Leveling'));
      expect(candidates.first.tier, equals(MatchTier.exactTitle));
    });

    test('remapProgress aligns chapter progress across extension chapters', () {
      const sourceChapters = [
        Chapter(id: 'c1', number: 1.0, title: 'Chapter 1'),
        Chapter(id: 'c2', number: 2.0, title: 'Chapter 2'),
        Chapter(id: 'c3', number: 3.0, title: 'Chapter 3'),
      ];

      const targetChapters = [
        Chapter(id: 'ext_1', number: 1.0, title: 'Ch. 1 - Awakening'),
        Chapter(id: 'ext_2', number: 2.0, title: 'Ch. 2 - The Dungeon'),
        Chapter(id: 'ext_3', number: 3.0, title: 'Ch. 3 - Quest'),
      ];

      final originBookmark = Bookmark(
        key: 'wc_solo',
        title: 'Solo Leveling',
        sourceId: 'source_alpha',
        sourceKey: 'solo',
        lastChapterId: 'c2',
        completedChapterIds: ['c1', 'c2'],
        page: 15,
        totalPages: 20,
      );

      final result = remapProgress(
        sourceChapters: sourceChapters,
        targetChapters: targetChapters,
        originBookmark: originBookmark,
      );

      expect(result.newLastChapter?.id, equals('ext_2'));
      expect(result.newLastIndex, equals(1));
      expect(result.completedChapterIds, containsAll(['ext_1', 'ext_2']));
      expect(result.matchedCompletedCount, equals(2));
      expect(result.page, equals(15));
      expect(result.totalPages, equals(20));
    });
  });

  group('Cloudflare Challenge Detection in Reader', () {
    testWidgets('Reader displays 1-tap Cloudflare Solve banner on HTTP 403 / challenge error', (tester) async {
      SharedPreferences.setMockInitialValues({});

      final errorSource = _ErrorThrowingSourceAdapter();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: ReaderScreen(
              entry: const SourceEntry(
                sourceId: 'mihon_12345',
                key: '/series/test',
                title: 'Test Webtoon',
                coverUrl: '',
              ),
              source: errorSource,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Cloudflare Challenge — Solve in WebView'), findsOneWidget);
      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
    });
  });

  group('MigrationSheet with Extension Sources', () {
    testWidgets('renders COMMUNITY EXTENSIONS section when extensions exist', (tester) async {
      SharedPreferences.setMockInitialValues({});

      final catalog = CatalogProvider();
      final adapter = MihonSourceAdapter(
        sourceId: '999',
        sourceName: 'Flame Comics',
        baseUrl: 'https://flamecomics.xyz',
        service: _FakeExtensionService(),
      );
      await catalog.registerExtensionSources([adapter]);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: catalog),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: MigrationSheet(
                originEntry: const SourceEntry(
                  sourceId: 'source_alpha',
                  key: 'orig_key',
                  title: 'Tower of God',
                  coverUrl: '',
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Select destination source'), findsOneWidget);
      expect(find.text('COMMUNITY EXTENSIONS'), findsOneWidget);
      expect(find.text('Flame Comics'), findsOneWidget);
    });
  });
}
