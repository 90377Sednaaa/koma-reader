import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/cover_hero.dart';

void main() {
  group('CoverHero', () {
    test('coverHeroTag generates scoped and fallback tags', () {
      final tagWithSection = coverHeroTag(
        sourceId: 'wc',
        key: 'manga-1',
        section: 'home-latest',
      );
      expect(tagWithSection, 'hero-cover-home-latest-wc:manga-1');

      final tagNoSection = coverHeroTag(
        sourceId: 'wc',
        key: 'manga-1',
      );
      expect(tagNoSection, 'hero-cover-wc:manga-1');

      final malFallback = coverHeroTag(
        sourceId: '',
        key: '',
        malId: 12345,
      );
      expect(malFallback, 'hero-cover-mal:12345');
    });

    testWidgets('renders child directly without wrapping in Hero widget', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CoverHero(
              tag: 'hero-cover-test',
              child: SizedBox(key: ValueKey('test_cover_child'), width: 100, height: 150),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('test_cover_child')), findsOneWidget);
      // Ensure Hero widget is NOT used to prevent animation flight lag
      expect(find.byType(Hero), findsNothing);
    });

    test('coverHeroTag generates deterministic scoped tags', () {
      expect(
        coverHeroTag(sourceId: 'source_beta', key: 'S1'),
        'hero-cover-source_beta:S1',
      );
      expect(
        coverHeroTag(sourceId: 'source_alpha', key: '01j4'),
        'hero-cover-source_alpha:01j4',
      );
      expect(
        coverHeroTag(sourceId: '', key: '', malId: 101),
        'hero-cover-mal:101',
      );
    });

    test('coverHeroTag with section prepends section to tag', () {
      expect(
        coverHeroTag(sourceId: 'source_beta', key: 'S1', section: 'home-latest'),
        'hero-cover-home-latest-source_beta:S1',
      );
      expect(
        coverHeroTag(sourceId: '', key: '', malId: 101, section: 'library'),
        'hero-cover-library-mal:101',
      );
    });

    testWidgets('passes through child unchanged when tag is empty',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CoverHero(
              tag: '',
              borderRadius: 12,
              child: SizedBox(width: 100, height: 150),
            ),
          ),
        ),
      );

      expect(find.byType(Hero), findsNothing);
      expect(find.byType(SizedBox), findsWidgets);
    });
  });
}
