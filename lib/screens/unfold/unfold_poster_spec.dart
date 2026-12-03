import 'package:flutter/foundation.dart';

import 'unfold_m3_shapes.dart';
import 'unfold_visuals.dart';

/// Three distinct art-directed editorial poster compositions for the Finale card.
enum UnfoldPosterArchetype {
  editionCover,
  showcaseFan,
  monolithTrophy,
}

/// Deterministic recipe driving layout, Material 3 shapes, backdrop motifs,
/// shader style, and Replay palette for an [UnfoldShareCard].
@immutable
class UnfoldPosterSpec {
  const UnfoldPosterSpec({
    required this.archetype,
    required this.heroShape,
    required this.thumbShapes,
    required this.motifs,
    required this.backgroundStyle,
    required this.palette,
  });

  final UnfoldPosterArchetype archetype;
  final UnfoldM3Shape heroShape;
  final List<UnfoldM3Shape> thumbShapes;
  final List<UnfoldM3BackdropMotifSpec> motifs;
  final UnfoldBackgroundStyle backgroundStyle;
  final UnfoldPalette palette;

  String get archetypeLabel {
    switch (archetype) {
      case UnfoldPosterArchetype.editionCover:
        return 'Edition Cover';
      case UnfoldPosterArchetype.showcaseFan:
        return 'Showcase Fan';
      case UnfoldPosterArchetype.monolithTrophy:
        return 'Monolith Trophy';
    }
  }

  static const List<UnfoldM3Shape> _heroPool = <UnfoldM3Shape>[
    UnfoldM3Shape.cookie9Sided,
    UnfoldM3Shape.flower,
    UnfoldM3Shape.softBurst,
    UnfoldM3Shape.arch,
    UnfoldM3Shape.clover4Leaf,
    UnfoldM3Shape.gem,
    UnfoldM3Shape.sunny,
    UnfoldM3Shape.puffyDiamond,
  ];

  static int _mixHash(int seed, int remixIndex) {
    int h = (seed.abs() ^ (remixIndex * 0x9E3779B9)) & 0x7FFFFFFF;
    h = ((h ^ (h >> 15)) * 0x85EBCA6B) & 0x7FFFFFFF;
    h = ((h ^ (h >> 13)) * 0xC2B2AE35) & 0x7FFFFFFF;
    return (h ^ (h >> 16)) & 0x7FFFFFFF;
  }

  static UnfoldPosterSpec fromSeed(int seed, {int remixIndex = 0}) {
    final int safeRemix = remixIndex < 0 ? 0 : remixIndex;
    final int h0 = _mixHash(seed, safeRemix);
    final int h1 = _mixHash(h0, safeRemix + 1);
    final int h2 = _mixHash(h1, safeRemix + 2);

    const archetypes = UnfoldPosterArchetype.values;
    final int startIdx = seed.abs() % archetypes.length;
    final UnfoldPosterArchetype archetype =
        archetypes[(startIdx + safeRemix) % archetypes.length];

    final UnfoldM3Shape heroShape = _heroPool[h0 % _heroPool.length];

    const allShapes = UnfoldM3Shape.values;
    final int thumbBase = h1 % allShapes.length;
    final List<UnfoldM3Shape> thumbShapes = List<UnfoldM3Shape>.generate(
      5,
      (int i) => allShapes[(thumbBase + i * 3) % allShapes.length],
      growable: false,
    );

    final int motifCount = 2 + (h2 % 2); // 2 or 3
    final List<UnfoldM3BackdropMotifSpec> motifs =
        List<UnfoldM3BackdropMotifSpec>.generate(motifCount, (int i) {
      final int mh = _mixHash(h2, i + 7);
      final double x = i == 0
          ? 0.14 + (mh % 20) * 0.01
          : (i == 1 ? 0.84 - (mh % 18) * 0.01 : 0.45 + (mh % 18) * 0.01);
      final double y = i == 0
          ? 0.16 + (mh % 18) * 0.01
          : (i == 1 ? 0.68 + (mh % 18) * 0.01 : 0.40 + (mh % 16) * 0.01);
      return UnfoldM3BackdropMotifSpec(
        shape: allShapes[(mh + i * 5) % allShapes.length],
        x: x.clamp(0.08, 0.92),
        y: y.clamp(0.08, 0.92),
        sizeFraction: 0.28 + (mh % 24) * 0.01,
        rotationDegrees: ((mh % 70) - 35).toDouble(),
        filled: i.isEven,
        alpha: i.isEven ? 0.12 : 0.19,
      );
    }, growable: false);

    const styles = UnfoldBackgroundStyle.values;
    final UnfoldBackgroundStyle backgroundStyle =
        styles[(h1 + safeRemix) % styles.length];

    final UnfoldPalette palette = generateUnfoldPalette(seed + safeRemix * 3);

    return UnfoldPosterSpec(
      archetype: archetype,
      heroShape: heroShape,
      thumbShapes: thumbShapes,
      motifs: motifs,
      backgroundStyle: backgroundStyle,
      palette: palette,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnfoldPosterSpec &&
          other.archetype == archetype &&
          other.heroShape == heroShape &&
          listEquals(other.thumbShapes, thumbShapes) &&
          listEquals(other.motifs, motifs) &&
          other.backgroundStyle == backgroundStyle &&
          other.palette.primary == palette.primary &&
          other.palette.secondary == palette.secondary &&
          other.palette.accent == palette.accent &&
          other.palette.background == palette.background;

  @override
  int get hashCode => Object.hash(
        archetype,
        heroShape,
        Object.hashAll(thumbShapes),
        Object.hashAll(motifs),
        backgroundStyle,
        palette.primary,
        palette.secondary,
        palette.accent,
        palette.background,
      );
}
