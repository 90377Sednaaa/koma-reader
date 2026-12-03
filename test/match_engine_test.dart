import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/tracker/anilist/anilist_models.dart';
import 'package:koma/tracker/matching/match_engine.dart';
import 'package:flutter_test/flutter_test.dart';

const _onePieceMedia = AniListMedia(
  id: 30013,
  totalChapters: null,
  totalVolumes: 106,
  titleRomaji: 'One Piece',
  titleEnglish: 'One Piece',
  titleNative: 'wanpisu',
  titleUserPreferred: 'One Piece',
  synonyms: ['OP'],
  coverUrl: '',
);

class _ScriptedSource extends ChapterSource {
  _ScriptedSource(this.id, this.results);

  @override
  final String id;
  final List<SourceEntry> results;
  int searches = 0;

  @override
  String get name => id;
  @override
  String get keyPrefix => id.substring(0, 2);
  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String query,
      {Map<String, dynamic> extraParams = const {}}) async {
    searches++;
    return results;
  }

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [];

  @override
  Future<List<String>> pages(Chapter chapter) async => [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

SourceEntry _entry(String sourceId, String key, String title,
        {Map<String, String> ids = const {}}) =>
    SourceEntry(
        sourceId: sourceId, key: key, title: title, coverUrl: '',
        externalIds: ids);

/// Returns scripted results per exact query so tests can reproduce search
/// engines that find nothing for full titles but hit on short queries.
class _QueryScriptedSource extends ChapterSource {
  _QueryScriptedSource(this.id, this.byQuery);

  @override
  final String id;
  final Map<String, List<SourceEntry>> byQuery;
  int searches = 0;
  final queries = <String>[];

  @override
  String get name => id;
  @override
  String get keyPrefix => id.substring(0, 2);
  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String query,
      {Map<String, dynamic> extraParams = const {}}) async {
    searches++;
    queries.add(query);
    return byQuery[query] ?? const [];
  }

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [];

  @override
  Future<List<String>> pages(Chapter chapter) async => [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  test('an id-link match beats everything on its own source', () async {
    final source = _ScriptedSource('source_beta', [
      _entry('source_beta', 'wrong', 'One Piece Fan Colored'),
      _entry('source_beta', 'right', 'One Piece (Official)',
          ids: {'al': '30013'}),
    ]);

    final match =
        await matchOnSource(media: _onePieceMedia, source: source);

    expect(match!.tier, MatchTier.idLink);
    expect(match.entry!.key, 'right');
  });

  test('normalized exact titles match across punctuation and case', () async {
    final source = _ScriptedSource('source_alpha',
        [_entry('source_alpha', 'wc1', 'ONE PIECE!')]);

    final match = await matchOnSource(media: _onePieceMedia, source: source);

    expect(match!.tier, MatchTier.exactTitle);
  });

  test('fuzzy matches clear suffix junk but require a clear winner', () async {
    final clean = _ScriptedSource('source_gamma',
        [_entry('source_gamma', 'mk1', 'One Piece - Official Manga')]);
    expect((await matchOnSource(media: _onePieceMedia, source: clean))!
        .tier, MatchTier.fuzzy);

    final ambiguous = _ScriptedSource('source_gamma', [
      _entry('source_gamma', 'mk-a', 'One Piece: Edition A'),
      _entry('source_gamma', 'mk-b', 'One Piece: Edition B'),
    ]);
    expect(await matchOnSource(media: _onePieceMedia, source: ambiguous),
        isNull);
  });

  test('unrelated catalogs yield null', () async {
    final source =
        _ScriptedSource('source_beta', [_entry('source_beta', 'x', 'Naruto')]);
    expect(await matchOnSource(media: _onePieceMedia, source: source), isNull);
  });

  test('bestImportCandidate prefers the preferred source, then tiers',
      () async {
    final wc = _ScriptedSource(
        'source_alpha', [_entry('source_alpha', 'w', 'ONE PIECE!')]);
    final mk = _ScriptedSource('source_gamma',
        [_entry('source_gamma', 'm', 'One Piece - Official Manga')]);

    final matches = await matchAcrossSources(
        media: _onePieceMedia, orderedSources: [wc, mk]);

    expect(bestImportCandidate(matches, 'source_alpha')!.key, 'w');
    // Preferred source absent from results -> strongest remaining tier.
    expect(bestImportCandidate(matches, 'source_beta')!.key, 'w');
    // A preferred-source hit at the fuzzy tier still wins on its own source.
    expect(bestImportCandidate(matches, 'source_gamma')!.key, 'm');
  });

  test('every requested source gets exactly one search call', () async {
    final a = _ScriptedSource('source_beta', [
      _entry('source_beta', 'x', 'Not Related At All'),
    ]);
    final b = _ScriptedSource('source_alpha', [
      _entry('source_alpha', 'y', 'Also Unrelated'),
    ]);
    await matchAcrossSources(
        media: _onePieceMedia, orderedSources: [a, b]);
    expect(a.searches, 1);
    expect(b.searches, 1);
  });

  group('short-query fallback', () {
    const kusunokiMedia = AniListMedia(
      id: 187064,
      totalChapters: null,
      totalVolumes: null,
      titleRomaji: 'Kusunoki-san wa Koukou Debut ni Shippai shita',
      titleEnglish: "Kusunoki's Flunking Her High School Glow-Up",
      titleNative: '\u6960\u306E\u6728\u3055\u3093\u306F\u9AD8\u6821\u30C7\u30D3\u30E5\u30FC\u306B\u5931\u6557\u3057\u305F',
      titleUserPreferred: "Kusunoki's Flunking Her High School Glow-Up",
      synonyms: [],
      coverUrl: '',
    );

    test('retries with the first token when the full title finds nothing',
        () async {
      // Live-verified SourceAlpha behavior: the full title (even folded to
      // an ASCII apostrophe) returns zero results while the bare first
      // token finds the series.
      final source = _QueryScriptedSource('source_alpha', {
        "Kusunoki's Flunking Her High School Glow-Up": const [],
        'Kusunoki': [
          _entry('source_alpha', 'wc-kusunoki',
              "Kusunoki's Flunking Her High School Glow-Up"),
        ],
      });

      final match = await matchOnSource(media: kusunokiMedia, source: source);

      expect(match!.tier, MatchTier.exactTitle);
      expect(match.entry!.key, 'wc-kusunoki');
      expect(source.searches, 2, reason: 'full query + one bounded retry');
      expect(source.queries.last, 'Kusunoki');
    });

    test('no retry when the full-title search already finds results',
        () async {
      final source = _QueryScriptedSource('source_alpha', {
        'One Piece': [_entry('source_alpha', 'wc1', 'ONE PIECE!')],
      });

      final match = await matchOnSource(media: _onePieceMedia, source: source);

      expect(match!.tier, MatchTier.exactTitle);
      expect(source.searches, 1);
    });

    test('a single-token title never triggers the fallback', () async {
      const narutoMedia = AniListMedia(
        id: 11,
        totalChapters: null,
        totalVolumes: null,
        titleRomaji: 'Naruto',
        titleEnglish: 'Naruto',
        titleNative: 'NARUTO',
        titleUserPreferred: 'Naruto',
        synonyms: [],
        coverUrl: '',
      );
      final source = _QueryScriptedSource('source_beta', const {
        'Naruto': [],
      });

      expect(await matchOnSource(media: narutoMedia, source: source), isNull);
      expect(source.searches, 1,
          reason: 'the retry would repeat the same query');
    });

    test('retries with the leading token dropped when a localized first word '
        'misses', () async {
      // Live example: AniList's Romaji "Deriheru ..." and SourceAlpha's
      // "Deliheal ..." share every token except the first. Both the full
      // query and the bare first token miss on SourceAlpha; the shortened
      // suffix finds the series, and the typo-tolerant score confirms it.
      const media = AniListMedia(
        id: 215076,
        totalChapters: null,
        totalVolumes: null,
        titleRomaji: 'Deriheru Yondara Moto Doukyuusei ga Kita',
        titleEnglish: '',
        titleNative: '',
        titleUserPreferred: 'Deriheru Yondara Moto Doukyuusei ga Kita',
        synonyms: ['Delivery Health I Called Was My Ex-Classmate'],
        coverUrl: '',
      );
      final source = _QueryScriptedSource('source_alpha', const {
        'Deriheru Yondara Moto Doukyuusei ga Kita': [],
        'Deriheru': [],
        'Yondara Moto Doukyuusei ga Kita': [
          SourceEntry(
            sourceId: 'source_alpha',
            key: 'wc-deliheal',
            title: 'Deliheal Yondara Moto Doukyuusei ga Kita',
            coverUrl: '',
          ),
        ],
      });

      final match = await matchOnSource(media: media, source: source);

      expect(match, isNotNull);
      expect(match!.entry!.key, 'wc-deliheal');
      expect(match.tier, MatchTier.fuzzy);
      expect(source.queries, contains('Yondara Moto Doukyuusei ga Kita'));
    });
  });

  test('SourceGamma fast-paths exact title match without fetching details()',
      () async {
    var detailCalls = 0;
    final source = _DetailsCountingMkSource(
      [_entry('source_gamma', 'one-piece.49', 'One Piece')],
      onDetails: () => detailCalls++,
    );

    final match = await matchOnSource(media: _onePieceMedia, source: source);

    expect(match!.tier, MatchTier.exactTitle);
    expect(detailCalls, 0,
        reason: 'exact display-title hit must not pay sequential details() calls');
  });

  test('cross-language fallback finds English title when Romaji returns unrelated hits, and strips edition tags', () async {
    const frieren = AniListMedia(
      id: 118586,
      totalChapters: null,
      totalVolumes: null,
      titleRomaji: 'Sousou no Frieren',
      titleEnglish: "Frieren: Beyond Journey's End",
      titleNative: '葬送のフリーレン',
      titleUserPreferred: 'Sousou no Frieren',
      synonyms: [],
      coverUrl: '',
    );
    final source = _QueryScriptedSource('sample_ext', {
      'Sousou no Frieren': [
        _entry('sample_ext', 'other', 'Unrelated Series'),
      ],
      "Frieren: Beyond Journey's End": [
        _entry('sample_ext', 'frieren-1', "Frieren: Beyond Journey's End (Official)"),
      ],
    });

    final match = await matchOnSource(media: frieren, source: source);
    expect(match, isNotNull);
    expect(match!.tier, MatchTier.exactTitle);
    expect(match.entry!.key, 'frieren-1');
  });
}

class _DetailsCountingMkSource extends _ScriptedSource {
  _DetailsCountingMkSource(List<SourceEntry> results, {required this.onDetails})
      : super('source_gamma', results);

  final void Function() onDetails;

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    onDetails();
    return entry;
  }
}
