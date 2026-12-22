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
  });
}
