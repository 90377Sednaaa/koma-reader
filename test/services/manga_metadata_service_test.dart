import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/anilist/anilist_queries.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('MangaMetadataService falls back to SourceEntry when AniList is unreachable', () async {
    final service = MangaMetadataService(
      resolveRemote: (query) async => [],
      resolveRemoteById: (id) async => null,
    );

    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'test-1',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
      description: 'Shadow monarch',
    );

    final result = await service.resolveMetadata(entry);
    expect(result.displayTitle(), 'Solo Leveling');
    expect(result.coverUrl, 'https://example.com/cover.jpg');
    expect(result.description, 'Shadow monarch');
  });

  test('MangaMetadataService caches resolved metadata in memory and disk', () async {
    int remoteCallCount = 0;
    const remoteMeta = UnifiedMangaMetadata(
      id: 12345,
      titleEnglish: 'Solo Leveling',
      titleRomaji: 'Na Honjaman Rebeleop',
      titleNative: '나 혼자만 레벨업',
      titleUserPreferred: 'Solo Leveling',
      coverUrl: 'https://s4.anilist.co/solo.jpg',
      description: 'Official synopsis',
      genres: ['Action', 'Fantasy'],
      authors: ['Chugong'],
      status: 'Completed',
      format: 'Manhwa',
    );

    final service = MangaMetadataService(
      resolveRemote: (query) async {
        remoteCallCount++;
        return [remoteMeta];
      },
      resolveRemoteById: (id) async => remoteMeta,
    );

    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'test-1',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    final first = await service.resolveMetadata(entry);
    expect(first.coverUrl, 'https://s4.anilist.co/solo.jpg');
    expect(remoteCallCount, 1);

    // Second call should come from cache immediately
    final second = await service.resolveMetadata(entry);
    expect(second.coverUrl, 'https://s4.anilist.co/solo.jpg');
    expect(remoteCallCount, 1);
  });

  test('MangaMetadataService resolves directly by AniList ID if present in externalIds', () async {
    int idLookupCount = 0;
    const remoteMeta = UnifiedMangaMetadata(
      id: 108635,
      titleEnglish: 'Frieren: Beyond Journey\'s End',
      titleRomaji: 'Sousou no Frieren',
      coverUrl: 'https://s4.anilist.co/frieren.jpg',
      description: 'Elf journey',
    );

    final service = MangaMetadataService(
      resolveRemote: (query) async => [],
      resolveRemoteById: (id) async {
        idLookupCount++;
        return id == 108635 ? remoteMeta : null;
      },
    );

    const entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'md-frieren',
      title: 'Frieren: Beyond Journey\'s End',
      coverUrl: 'https://example.com/source_beta.jpg',
      externalIds: {'al': '108635'},
    );

    final result = await service.resolveMetadata(entry);
    expect(idLookupCount, 1);
    expect(result.id, 108635);
    expect(result.coverUrl, 'https://s4.anilist.co/frieren.jpg');
  });

  test('MangaMetadataService.preload populates memory cache from disk synchronously accessible via getCached', () async {
    final prefs = await SharedPreferences.getInstance();
    const meta = UnifiedMangaMetadata(
      id: 999,
      titleEnglish: 'Preloaded Manga',
      coverUrl: 'https://example.com/preloaded.jpg',
    );
    await prefs.setString(
      'unified_manga_metadata_cache_v1',
      jsonEncode({'source_alpha:stale': meta.toJson()}),
    );
    await prefs.setString(
      'unified_manga_metadata_cache_v2',
      jsonEncode({'source_alpha:wc-999': meta.toJson()}),
    );

    final service = MangaMetadataService(prefs: prefs);
    expect(service.getCached('source_alpha', 'wc-999'), isNull);

    await service.preload();

    expect(prefs.containsKey('unified_manga_metadata_cache_v1'), isFalse);
    final cached = service.getCached('source_alpha', 'wc-999');
    expect(cached, isNotNull);
    expect(cached!.displayTitle(), 'Preloaded Manga');
    expect(cached.coverUrl, 'https://example.com/preloaded.jpg');
  });

  test('MangaMetadataService.prefetch resolves uncached items up to limit with politeness delay', () async {
    int lookupCount = 0;
    final service = MangaMetadataService(
      resolveRemote: (q) async {
        lookupCount++;
        return [
          UnifiedMangaMetadata(
            id: lookupCount,
            titleEnglish: q,
            coverUrl: 'https://s4.anilist.co/$q.jpg',
          )
        ];
      },
      resolveRemoteById: (id) async => null,
    );

    final entries = [
      const SourceEntry(sourceId: 'wc', key: '1', title: 'Manga One', coverUrl: ''),
      const SourceEntry(sourceId: 'wc', key: '2', title: 'Manga Two', coverUrl: ''),
    ];

    await service.prefetch(entries, limit: 1);

    expect(lookupCount, 1);
    expect(service.getCached('wc', '1'), isNotNull);
    expect(service.getCached('wc', '2'), isNull);
  });

  test('MangaMetadataService does not cache empty fallback and updateCached saves enriched metadata', () async {
    final service = MangaMetadataService(
      resolveRemote: (q) async => [],
      resolveRemoteById: (id) async => null,
    );

    const rawBrowseEntry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'raw-1',
      title: 'Raw Title',
      coverUrl: 'https://example.com/raw.jpg',
      genres: ['Action'],
    );

    // Resolving raw browse entry without AniList match returns fallback
    final fallback = await service.resolveMetadata(rawBrowseEntry);
    expect(fallback.authors, isEmpty);
    expect(fallback.description, isEmpty);

    // Empty fallback must NOT be cached in memory (getCached returns null so subsequent lookups are not blocked)
    expect(service.getCached('source_alpha', 'raw-1'), isNull);

    // Scraper provides enriched metadata with authors, synopsis, status
    final enriched = rawBrowseEntry.copyWith(
      authors: ['Famous Author'],
      description: 'Exciting story synopsis.',
      status: 'Ongoing',
    );

    await service.updateCached(enriched);

    // getCached now returns the enriched metadata
    final cached = service.getCached('source_alpha', 'raw-1');
    expect(cached, isNotNull);
    expect(cached!.authors, ['Famous Author']);
    expect(cached.description, 'Exciting story synopsis.');
    expect(cached.status, 'Ongoing');
  });

  test('MangaMetadataService shares cached AniList metadata across different sources by normalized title and notifies listeners', () async {
    const remoteMeta = UnifiedMangaMetadata(
      id: 12345,
      titleEnglish: 'Solo Leveling',
      titleRomaji: 'Na Honjaman Rebeleop',
      titleNative: '나 혼자만 레벨업',
      titleUserPreferred: 'Solo Leveling',
      coverUrl: 'https://s4.anilist.co/solo.jpg',
      genres: ['Action', 'Fantasy'],
      authors: ['Chugong'],
      status: 'Completed',
      format: 'Manhwa',
      synonyms: ['Only I Level Up'],
    );

    var notifications = 0;
    final service = MangaMetadataService(
      resolveRemote: (query) async => [remoteMeta],
      resolveRemoteById: (id) async => remoteMeta,
    );
    service.addListener(() => notifications++);

    const wcEntry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'wc-solo',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    await service.resolveMetadata(wcEntry);
    expect(notifications, greaterThanOrEqualTo(1));

    // A community extension entry with a completely different sourceId and key
    // must hit the cross-source title cache synchronously on Frame 0!
    const mihonEntry = SourceEntry(
      sourceId: 'mihon_99999',
      key: '/manga/solo-leveling-123',
      title: 'Solo Leveling!',
      coverUrl: '',
    );
    final crossCached = service.getCachedForEntry(mihonEntry);
    expect(crossCached, isNotNull);
    expect(crossCached!.format, 'Manhwa');

    // Synonym match also resolves synchronously via getCachedForEntry
    const synonymEntry = SourceEntry(
      sourceId: 'mihon_88888',
      key: '/manga/only-i-level-up',
      title: 'Only I Level Up',
      coverUrl: '',
    );
    expect(service.getCachedForEntry(synonymEntry)?.format, 'Manhwa');
  });

  test('MangaMetadataService.prefetch batches uncached entries via AniListApiClient and suppresses repeat misses', () async {
    var batchCalls = 0;
    final api = AniListApiClient(
      minInterval: Duration.zero,
      client: MockClient((request) async {
        batchCalls++;
        return http.Response(
          jsonEncode({
            'data': {
              'q0': {
                'media': [
                  {
                    'id': 11,
                    'countryOfOrigin': 'KR',
                    'format': 'MANGA',
                    'title': {'english': 'Solo Leveling'},
                    'genres': ['Action'],
                    'coverImage': {'large': 'https://s4.anilist.co/11.jpg'},
                  }
                ],
              },
              'q1': {'media': []},
            }
          }),
          200,
        );
      }),
    );

    var notifications = 0;
    final service = MangaMetadataService(apiClient: api);
    service.addListener(() => notifications++);

    const entries = [
      SourceEntry(sourceId: 'mihon_1', key: 'a', title: 'Solo Leveling', coverUrl: ''),
      SourceEntry(sourceId: 'mihon_1', key: 'b', title: 'Unknown Indie', coverUrl: ''),
    ];

    await service.prefetch(entries);
    expect(batchCalls, 1);
    expect(notifications, 1);
    expect(service.getCachedForEntry(entries[0])?.format, 'Manhwa');
    expect(service.getCachedForEntry(entries[1]), isNull);

    // Second prefetch must skip both the cached hit and the negative-cached miss.
    await service.prefetch(entries);
    expect(batchCalls, 1);
  });

  test('synthetic id <= 0 fallback does not shadow or overwrite verified AniList title cache', () async {
    const anilistMeta = UnifiedMangaMetadata(
      id: 9901,
      titleEnglish: 'Nano Machine',
      coverUrl: 'https://s4.anilist.co/nano.jpg',
      format: 'Manhwa',
      genres: ['Action', 'Martial Arts'],
    );
    final service = MangaMetadataService(
      resolveRemote: (_) async => [anilistMeta],
      resolveRemoteById: (_) async => null,
    );

    // 1. Source A resolves verified AniList metadata.
    await service.resolveMetadata(
      const SourceEntry(sourceId: 'wc', key: 'nano', title: 'Nano Machine', coverUrl: ''),
    );

    // 2. Source B calls updateCached with a scraped fallback that lacks genres
    //    or has an empty format (id <= 0).
    await service.updateCached(
      const SourceEntry(
        sourceId: 'mihon_1',
        key: '/nano',
        title: 'Nano Machine',
        coverUrl: '',
        description: 'Scraped description',
      ),
    );

    // getCachedForEntry on Source B must still prefer the verified id > 0 record!
    final resolved = service.getCachedForEntry(
      const SourceEntry(sourceId: 'mihon_1', key: '/nano', title: 'Nano Machine', coverUrl: ''),
    );
    expect(resolved, isNotNull);
    expect(resolved!.id, 9901);
    expect(resolved.format, 'Manhwa');
    expect(resolved.genres, ['Action', 'Martial Arts']);

    // Even if updateCached stores a fallback with a format (no genres), it must not
    // overwrite the verified entry in _titleCache for a third source C.
    await service.updateCached(
      const SourceEntry(
        sourceId: 'mihon_2',
        key: '/nano2',
        title: 'Nano Machine',
        coverUrl: '',
        format: 'manhwa',
        description: 'Only description',
      ),
    );
    final fromThird = service.getCachedForEntry(
      const SourceEntry(sourceId: 'mihon_3', key: '/nano3', title: 'Nano Machine', coverUrl: ''),
    );
    expect(fromThird?.id, 9901);
    expect(fromThird?.genres, ['Action', 'Martial Arts']);
  });

  test('resolveMetadata deduplicates concurrent requests for the same entry',
      () async {
    var remoteCalls = 0;
    final gate = Completer<void>();
    const remoteMeta = UnifiedMangaMetadata(
      id: 777,
      titleEnglish: 'Vagabond',
      coverUrl: 'https://s4.anilist.co/vagabond.jpg',
    );
    final service = MangaMetadataService(
      resolveRemote: (query) async {
        remoteCalls++;
        await gate.future;
        return [remoteMeta];
      },
      resolveRemoteById: (_) async => null,
    );

    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'vagabond',
      title: 'Vagabond',
      coverUrl: '',
    );

    final f1 = service.resolveMetadata(entry);
    final f2 = service.resolveMetadata(entry);
    gate.complete();
    final results = await Future.wait([f1, f2]);

    expect(remoteCalls, 1);
    expect(results[0].id, 777);
    expect(results[1].id, 777);
  });

  test('prefetch resolves entries with externalIds["al"] via batched id_in query',
      () async {
    final queries = <String>[];
    final api = AniListApiClient(
      minInterval: Duration.zero,
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        queries.add(body['query'] as String);
        return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 108635,
                    'countryOfOrigin': 'JP',
                    'format': 'MANGA',
                    'title': {'english': 'Frieren'},
                    'genres': ['Adventure'],
                    'coverImage': {'large': 'https://s4.anilist.co/f.jpg'},
                  },
                ],
              },
            },
          }),
          200,
        );
      }),
    );

    final service = MangaMetadataService(apiClient: api);
    const entries = [
      SourceEntry(
        sourceId: 'source_beta',
        key: 'md-frieren',
        title: 'Some Localized Title',
        coverUrl: '',
        externalIds: {'al': '108635'},
      ),
    ];

    await service.prefetch(entries);

    expect(queries, hasLength(1));
    expect(queries.single, contains('id_in'));
    expect(service.getCached('source_beta', 'md-frieren')?.id, 108635);
  });

  test('prefetch stops early when AniList returns HTTP 429', () async {
    var calls = 0;
    final api = AniListApiClient(
      minInterval: Duration.zero,
      client: MockClient((request) async {
        calls++;
        return http.Response(
          '{"errors":[{"message":"Too Many Requests"}]}',
          429,
          headers: const {'retry-after': '30'},
        );
      }),
    );

    final service = MangaMetadataService(apiClient: api);
    final entries = [
      for (var i = 0; i < 16; i++)
        SourceEntry(
          sourceId: 'wc',
          key: 'k-$i',
          title: 'Series $i',
          coverUrl: '',
        ),
    ];

    await service.prefetch(entries);
    expect(calls, 1,
        reason: 'a 429 on chunk 1 must abort the rest of the prefetch sweep');
  });

  test('AniList metadata search queries exclude NOVEL format', () {
    expect(anilistMediaSearchRichQuery, contains('format_not: NOVEL'));
    expect(buildAniListBatchSearchRichQuery(2), contains('format_not: NOVEL'));
  });

  test('resolveMetadata excludes Novel candidates and picks the manga adaptation',
      () async {
    const novel = UnifiedMangaMetadata(
      id: 1001,
      titleEnglish: 'Solo Leveling',
      coverUrl: 'https://s4.anilist.co/novel.jpg',
      format: 'Novel',
    );
    const manhwa = UnifiedMangaMetadata(
      id: 1002,
      titleEnglish: 'Solo Leveling',
      coverUrl: 'https://s4.anilist.co/manhwa.jpg',
      format: 'Manhwa',
    );
    final service = MangaMetadataService(
      resolveRemote: (_) async => [novel, manhwa],
      resolveRemoteById: (_) async => null,
    );

    final resolved = await service.resolveMetadata(
      const SourceEntry(
        sourceId: 'source_alpha',
        key: 'solo',
        title: 'Solo Leveling',
        coverUrl: '',
      ),
    );
    expect(resolved.id, 1002);
    expect(resolved.format, 'Manhwa');
  });

  test('resolveMetadata breaks exact-title ties using author and format hints',
      () async {
    const oneshot = UnifiedMangaMetadata(
      id: 2001,
      titleEnglish: 'Kagurabachi',
      coverUrl: 'https://s4.anilist.co/os.jpg',
      authors: ['Other Creator'],
      format: 'One_shot',
    );
    const manga = UnifiedMangaMetadata(
      id: 2002,
      titleEnglish: 'Kagurabachi',
      coverUrl: 'https://s4.anilist.co/manga.jpg',
      authors: ['Takeru Hokazono'],
      format: 'Manga',
    );
    final service = MangaMetadataService(
      resolveRemote: (_) async => [oneshot, manga],
      resolveRemoteById: (_) async => null,
    );

    final resolved = await service.resolveMetadata(
      const SourceEntry(
        sourceId: 'source_alpha',
        key: 'kb',
        title: 'Kagurabachi',
        coverUrl: '',
        authors: ['HOKAZONO Takeru'],
        format: 'manga',
      ),
    );
    expect(resolved.id, 2002);
  });

  test('resolveMetadata rejects ambiguous fuzzy near-ties instead of guessing',
      () async {
    const editionA = UnifiedMangaMetadata(
      id: 3001,
      titleEnglish: 'One Piece: Edition A',
      coverUrl: 'https://s4.anilist.co/a.jpg',
      format: 'Manga',
    );
    const editionB = UnifiedMangaMetadata(
      id: 3002,
      titleEnglish: 'One Piece: Edition B',
      coverUrl: 'https://s4.anilist.co/b.jpg',
      format: 'Manga',
    );
    final service = MangaMetadataService(
      resolveRemote: (_) async => [editionA, editionB],
      resolveRemoteById: (_) async => null,
    );

    final resolved = await service.resolveMetadata(
      const SourceEntry(
        sourceId: 'source_alpha',
        key: 'op',
        title: 'One Piece',
        coverUrl: 'https://src.example/op.jpg',
      ),
    );
    // Must fall back to SourceEntry (id <= 0) instead of picking randomly.
    expect(resolved.id, lessThanOrEqualTo(0));
    expect(resolved.coverUrl, 'https://src.example/op.jpg');
  });

  test('getCached self-heals stale Novel entries persisted in disk cache',
      () async {
    final prefs = await SharedPreferences.getInstance();
    const staleNovel = UnifiedMangaMetadata(
      id: 5001,
      titleEnglish: 'Mushoku Tensei',
      coverUrl: 'https://s4.anilist.co/ln.jpg',
      format: 'Novel',
    );
    await prefs.setString(
      'unified_manga_metadata_cache_v2',
      jsonEncode({'source_alpha:mt': staleNovel.toJson()}),
    );

    final service = MangaMetadataService(prefs: prefs);
    await service.preload();

    expect(service.getCached('source_alpha', 'mt'), isNull);
    expect(
      service.getCachedForEntry(
        const SourceEntry(
          sourceId: 'source_alpha',
          key: 'mt',
          title: 'Mushoku Tensei',
          coverUrl: '',
        ),
      ),
      isNull,
    );
  });

  test('useAniListMetadata toggle skips remote lookups and persists across preload',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var remoteCalls = 0;
    const remoteMeta = UnifiedMangaMetadata(
      id: 4242,
      titleEnglish: 'Chainsaw Man',
      coverUrl: 'https://s4.anilist.co/csm.jpg',
    );
    final service = MangaMetadataService(
      prefs: prefs,
      resolveRemote: (_) async {
        remoteCalls++;
        return [remoteMeta];
      },
      resolveRemoteById: (_) async => null,
    );

    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'csm',
      title: 'Chainsaw Man',
      coverUrl: 'https://source.example/csm.jpg',
    );

    // Enabled by default: resolves from AniList.
    final enabledResult = await service.resolveMetadata(entry);
    expect(enabledResult.id, 4242);
    expect(remoteCalls, 1);
    expect(service.getCached('source_alpha', 'csm')?.id, 4242);

    // Turning OFF hides AniList cache and skips remote lookups.
    await service.setUseAniListMetadata(false);
    expect(service.useAniListMetadata, isFalse);
    expect(service.getCached('source_alpha', 'csm'), isNull);
    expect(service.getCachedForEntry(entry), isNull);

    final disabledResult = await service.resolveMetadata(entry);
    expect(disabledResult.id, lessThanOrEqualTo(0));
    expect(disabledResult.coverUrl, 'https://source.example/csm.jpg');
    expect(remoteCalls, 1);

    // Persists across a fresh service instance preload.
    final reloaded = MangaMetadataService(prefs: prefs);
    await reloaded.preload();
    expect(reloaded.useAniListMetadata, isFalse);
  });
}
