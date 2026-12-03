import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_poster_spec.dart';

void main() {
  group('UnfoldPosterSpec', () {
    test('is deterministic for equal seed and remixIndex', () {
      final a = UnfoldPosterSpec.fromSeed(4242, remixIndex: 2);
      final b = UnfoldPosterSpec.fromSeed(4242, remixIndex: 2);

      expect(a, equals(b));
      expect(a.archetype, equals(b.archetype));
      expect(a.heroShape, equals(b.heroShape));
      expect(a.thumbShapes, equals(b.thumbShapes));
      expect(a.motifs, equals(b.motifs));
      expect(a.backgroundStyle, equals(b.backgroundStyle));
      expect(a.palette.primary, equals(b.palette.primary));
    });

    test('cycling remixIndex 0..2 covers all 3 procedural archetypes', () {
      final seen = <UnfoldPosterArchetype>{
        for (int remix = 0; remix < 3; remix++)
          UnfoldPosterSpec.fromSeed(1024, remixIndex: remix).archetype,
      };
      expect(seen, hasLength(3));
      expect(seen, containsAll(UnfoldPosterArchetype.values));
    });

    test('always supplies 5 thumb shapes and 2-3 bounded backdrop motifs', () {
      for (int seed = 0; seed < 24; seed++) {
        final spec = UnfoldPosterSpec.fromSeed(seed * 97 + 13, remixIndex: seed % 5);
        expect(spec.thumbShapes, hasLength(5));
        expect(spec.motifs.length, inInclusiveRange(2, 3));
        for (final m in spec.motifs) {
          expect(m.x, inInclusiveRange(0.0, 1.0));
          expect(m.y, inInclusiveRange(0.0, 1.0));
          expect(m.sizeFraction, greaterThan(0.0));
          expect(m.alpha, inInclusiveRange(0.01, 1.0));
        }
      }
    });
  });
}
