import 'package:koma/tracker/matching/title_matcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeMangaTitle', () {
    test('collapses case, punctuation, articles, and ampersands', () {
      expect(
        normalizeMangaTitle('The Beginning After the End'),
        'beginning after the end',
      ); // leading article dropped
      expect(
        normalizeMangaTitle('Black Clover!'),
        'black clover',
      ); // punctuation -> space, trimmed
      expect(
        normalizeMangaTitle('DAN  DA   DAN'),
        normalizeMangaTitle('Dan Da Dan'),
      ); // whitespace runs collapse
      expect(normalizeMangaTitle('Kaiju No. 8'), 'kaiju no 8');
      expect(
        normalizeMangaTitle('Berserk of Gluttony & Ruin'),
        'berserk of gluttony and ruin',
      );
    });

    test('folds common accented letters to ASCII', () {
      expect(normalizeMangaTitle('\u00C9clair'), 'eclair');
      expect(normalizeMangaTitle('Pok\u00E9mon'), 'pokemon');
    });
  });

  group('foldTypographicPunctuation', () {
    test('maps curly quotes/dashes/nbsp to ASCII for search transmission',
        () {
      const curly =
          'Loved by the Protagonist-sama\u2019s Little Sister, but '
          'She\u2019s Definitely a Yandere \u2013 part 2\u2014final\u00A0now';
      expect(
        foldTypographicPunctuation(curly),
        "Loved by the Protagonist-sama's Little Sister, but She's "
            'Definitely a Yandere - part 2-final now',
      );
    });
  });

  group('shortSearchQuery', () {
    test('returns the first meaningful token of a possessive title', () {
      expect(
        shortSearchQuery('Kusunoki\u2019s Flunking Her High School Glow-Up'),
        'Kusunoki',
      );
    });

    test('skips a leading article and too-short tokens', () {
      expect(shortSearchQuery('The Beginning After the End'), 'Beginning');
      expect(shortSearchQuery('No Game No Life'), 'Game');
    });

    test('null when the title offers no usable token', () {
      expect(shortSearchQuery('Us'), isNull);
      expect(shortSearchQuery('   '), isNull);
      expect(shortSearchQuery('The An'), isNull);
    });
  });

  group('TitleCluster', () {
    // `late` (not `late final`): setUp re-assigns this before every test.
    late TitleCluster aniList;
    setUp(() {
      aniList = TitleCluster([
        'One Piece',
        '\u30EF\u30F3\u30D4\u30FC\u30B9',
        'Wan Pisu',
      ]);
    });

    test('exact match across alternative titles', () {
      expect(
        aniList.normalizedMatches(TitleCluster(['one piece'])),
        isTrue,
      );
      expect(
        aniList.normalizedMatches(TitleCluster(['One Piece!'])),
        isTrue,
      );
    });

    test('no match against unrelated titles', () {
      expect(
        aniList.normalizedMatches(TitleCluster(['Naruto'])),
        isFalse,
      );
    });

    test('fuzzy scores rank suffixed variants above unrelated titles', () {
      final base = TitleCluster(['One Piece']);
      final suffixed = TitleCluster(['One Piece - Official Manga']);
      final unrelated = TitleCluster(['Naruto']);
      // Suffix/prefix variants clear the engine's 0.65 fuzzy threshold.
      expect(base.fuzzyScoreAgainst(suffixed), greaterThan(0.65));
      expect(base.fuzzyScoreAgainst(unrelated), lessThan(0.25));
    });

    test('a single misspelled token still scores as a typo variant', () {
      // Live example: SourceAlpha lists this title as "Deliheal ..." while
      // AniList indexes the Romaji "Deriheru ...". Every other token is
      // identical, so the typo-tolerant score must clear the engine's strict
      // 0.9 auto-track threshold.
      final aniList = TitleCluster(['Deriheru Yondara Moto Doukyuusei ga Kita']);
      final sourceAlpha =
          TitleCluster(['Deliheal Yondara Moto Doukyuusei ga Kita']);
      expect(aniList.normalizedMatches(sourceAlpha), isFalse);
      expect(
        aniList.fuzzyScoreAgainst(sourceAlpha),
        greaterThanOrEqualTo(0.9),
      );
    });

    test('a genuinely different token stays below the auto-track threshold',
        () {
      // A different subtitle word must not be mistaken for a typo: the
      // changed token is too short to carry a recognizable spelling.
      final base = TitleCluster(['The Rising of the Shield Hero']);
      final spinOff = TitleCluster(['The Rising of the Shield Zero']);
      expect(base.fuzzyScoreAgainst(spinOff), lessThan(0.9));
    });

    test('matches romanization variants and stripped edition tags exactly', () {
      expect(
        TitleCluster(['Sousou no Frieren'])
            .normalizedMatches(TitleCluster(['Soso no Frieren'])),
        isTrue,
      );
      expect(
        TitleCluster(['Toukyou Revengers'])
            .normalizedMatches(TitleCluster(['Tokyo Revengers'])),
        isTrue,
      );
      expect(
        TitleCluster(['Solo Leveling (Full Color)'])
            .normalizedMatches(TitleCluster(['Solo Leveling'])),
        isTrue,
      );
    });

    test('scores non-sequel subtitle prefix high while blocking sequels', () {
      final pickFull = TitleCluster(['Pick Me Up: Infinite Gacha']);
      final pickShort = TitleCluster(['Pick Me Up']);
      expect(pickFull.fuzzyScoreAgainst(pickShort), greaterThanOrEqualTo(0.84));

      // Sequel/spinoff tails must never cross the 0.78+ bulk-link threshold.
      expect(
        TitleCluster(['Solo Leveling'])
            .fuzzyScoreAgainst(TitleCluster(['Solo Leveling: Ragnarok'])),
        lessThanOrEqualTo(0.70),
      );
      expect(
        TitleCluster(['Tokyo Ghoul'])
            .fuzzyScoreAgainst(TitleCluster(['Tokyo Ghoul:re'])),
        lessThanOrEqualTo(0.70),
      );
    });
  });

  group('shortenedSearchQueries', () {
    test('drops the leading token for a localized/misspelled first word', () {
      expect(
        shortenedSearchQueries(
            'Deliheal Yondara Moto Doukyuusei ga Kita'),
        contains('Yondara Moto Doukyuusei ga Kita'),
      );
    });

    test('never returns the original or a single-token remnant', () {
      expect(shortenedSearchQueries('One Piece'), isEmpty);
      expect(shortenedSearchQueries('Naruto'), isEmpty);
      expect(shortenedSearchQueries('The Beginning After the End'),
          isNot(contains('The Beginning After the End')));
    });
  });
}
