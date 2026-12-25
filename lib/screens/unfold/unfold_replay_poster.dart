import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import '../../services/koma_image_caches.dart';
import 'package:material_ui/material_ui.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/widgets/cover_image.dart';

/// Curated atmospheric mood themes for [UnfoldReplayPoster], selectable in
/// the Monthly Unfold share sheet.
class UnfoldReplayTheme {
  const UnfoldReplayTheme({
    required this.name,
    required this.primary,
    required this.secondary,
    required this.accent,
  });

  final String name;
  final Color primary;
  final Color secondary;
  final Color accent;
}

const List<UnfoldReplayTheme> kUnfoldReplayThemes = <UnfoldReplayTheme>[
  UnfoldReplayTheme(
    name: 'Amber Dusk',
    primary: Color(0xFFD97706),
    secondary: Color(0xFF9F1239),
    accent: Color(0xFFF59E0B),
  ),
  UnfoldReplayTheme(
    name: 'Electric Violet',
    primary: Color(0xFF7C4DFF),
    secondary: Color(0xFF312E81),
    accent: Color(0xFFA78BFA),
  ),
  UnfoldReplayTheme(
    name: 'Crimson Ink',
    primary: Color(0xFFE11D48),
    secondary: Color(0xFF701A75),
    accent: Color(0xFFFB7185),
  ),
  UnfoldReplayTheme(
    name: 'Emerald Mist',
    primary: Color(0xFF059669),
    secondary: Color(0xFF0F766E),
    accent: Color(0xFF34D399),
  ),
  UnfoldReplayTheme(
    name: 'Obsidian',
    primary: Color(0xFF475569),
    secondary: Color(0xFF1E293B),
    accent: Color(0xFF94A3B8),
  ),
];

/// Apple Music Replay–inspired 9:16 share poster for Monthly Unfold.
///
/// Uses pure local-coordinate gradients inside a [ClipRRect] with a
/// `foregroundDecoration` specular hairline so all four rounded corners
/// stay crisp and symmetrical both in sheet previews and 3x PNG exports.
class UnfoldReplayPoster extends StatelessWidget {
  static const Size canonicalCanvasSize = Size(360, 640);

  const UnfoldReplayPoster({
    super.key,
    required this.data,
    this.themeIndex = 0,
    this.repaintKey,
  });

  final KomaUnfoldData data;
  final int themeIndex;
  final GlobalKey? repaintKey;

  @override
  Widget build(BuildContext context) {
    final theme =
        kUnfoldReplayThemes[themeIndex.abs() % kUnfoldReplayThemes.length];
    final topList =
        (data.topSeries.isNotEmpty ? data.topSeries : data.top5).take(3).toList();
    final newlyStarted = data.newlyStarted.take(3).toList();
    final fallbackExtra = (data.topSeries.isNotEmpty ? data.topSeries : data.top5)
        .skip(3)
        .take(3)
        .toList();

    final covers = topList.take(3).toList();
    final chaptersUnit = data.totalChapters == 1 ? 'chapter' : 'chapters';

    Widget canvas = Container(
      width: canonicalCanvasSize.width,
      height: canonicalCanvasSize.height,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 1.2,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // Deep obsidian base
            const ColoredBox(color: Color(0xFF07080C)),

            // Soft top-center/right ambient glow (local coordinates -> symmetric corners)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.32, -0.88),
                  radius: 1.05,
                  colors: <Color>[
                    theme.accent.withValues(alpha: 0.56),
                    theme.primary.withValues(alpha: 0.34),
                    theme.secondary.withValues(alpha: 0.16),
                    Colors.transparent,
                  ],
                  stops: const <double>[0.0, 0.34, 0.65, 1.0],
                ),
              ),
            ),

            // Subtle lower-right edge warmth
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.95, 0.90),
                  radius: 0.85,
                  colors: <Color>[
                    theme.primary.withValues(alpha: 0.22),
                    Colors.transparent,
                  ],
                ),
              ),
            ),

            // Gentle top/bottom vignette for sharp typography
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Color(0x30000000),
                    Color(0x0A000000),
                    Color(0x52000000),
                  ],
                  stops: <double>[0.0, 0.45, 1.0],
                ),
              ),
            ),

            // Content layout matching Apple Music Replay poster proportions
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 0, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Top bar: "Unfold" left, Koma logo + "KOMA" right
                  Padding(
                    padding: const EdgeInsets.only(right: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        const Text(
                          'Unfold',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: Image.asset(
                                'assets/logo/Koma.png',
                                width: 18,
                                height: 18,
                                fit: BoxFit.contain,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              'KOMA',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Centered period & chapter count
                  Padding(
                    padding: const EdgeInsets.only(right: 20),
                    child: Column(
                      children: <Widget>[
                        Text(
                          data.period.label,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white,
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${data.totalChapters} $chaptersUnit',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  // Split body: Left typographic stats | Right stacked cover column
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // Left editorial lists
                        Expanded(
                          flex: 56,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: <Widget>[
                                _ReplayPosterSection(
                                  heading: 'Top Manga',
                                  rows: <({String title, String? sub})>[
                                    for (final entry in topList)
                                      (
                                        title: entry.title,
                                        sub: '${entry.chaptersRead} ch',
                                      ),
                                  ],
                                ),
                                _ReplayPosterSection(
                                  heading: 'Highlights',
                                  rows: <({String title, String? sub})>[
                                    (
                                      title: data.persona.title,
                                      sub: null,
                                    ),
                                    (
                                      title:
                                          '${data.longestStreak}d streak · ${data.activeDays} active days',
                                      sub: null,
                                    ),
                                    if (data.peakReadingWindow != null)
                                      (
                                        title: data.peakReadingWindow!,
                                        sub: data.favoriteWeekday != null
                                            ? 'Peak on ${data.favoriteWeekday}'
                                            : null,
                                      ),
                                  ],
                                ),
                                if (newlyStarted.isNotEmpty)
                                  _ReplayPosterSection(
                                    heading: 'Newly Started',
                                    rows: <({String title, String? sub})>[
                                      for (final n in newlyStarted)
                                        (title: n.title, sub: null),
                                    ],
                                  )
                                else if (fallbackExtra.isNotEmpty)
                                  _ReplayPosterSection(
                                    heading: 'More Read',
                                    rows: <({String title, String? sub})>[
                                      for (final e in fallbackExtra)
                                        (
                                          title: e.title,
                                          sub: '${e.chaptersRead} ch',
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),

                        // Right stacked manga covers anchored cleanly to right edge
                        SizedBox(
                          width: 144,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              for (int i = 0; i < math.min(covers.length, 3); i++) ...[
                                if (i > 0) const SizedBox(height: 8),
                                _PosterCoverTile(
                                  coverUrl: covers[i].coverUrl,
                                  isFirst: i == 0,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (repaintKey != null) {
      canvas = RepaintBoundary(key: repaintKey, child: canvas);
    }

    return AspectRatio(
      aspectRatio: 9 / 16,
      child: FittedBox(
        fit: BoxFit.contain,
        child: canvas,
      ),
    );
  }
}

class _ReplayPosterSection extends StatelessWidget {
  const _ReplayPosterSection({
    required this.heading,
    required this.rows,
  });

  final String heading;
  final List<({String title, String? sub})> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          heading,
          style: const TextStyle(
            fontFamily: 'Poppins',
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 6),
        for (int i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 14,
                child: Text(
                  '${i + 1}',
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white.withValues(alpha: 0.45),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      rows[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Poppins',
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    if (rows[i].sub != null)
                      Text(
                        rows[i].sub!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.white.withValues(alpha: 0.58),
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          height: 1.2,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _PosterCoverTile extends StatelessWidget {
  const _PosterCoverTile({
    required this.coverUrl,
    required this.isFirst,
  });

  final String coverUrl;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final radius = isFirst ? 20.0 : 14.0;
    return Expanded(
      child: Align(
        alignment: Alignment.centerRight,
        child: AspectRatio(
          aspectRatio: 0.92,
          child: Container(
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              color: const Color(0xFF161820),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Colors.white.withValues(alpha: isFirst ? 0.28 : 0.16),
                width: 1.0,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: coverUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: coverUrl,
                      cacheManager: KomaImageCaches.covers,
                      memCacheWidth: 320,
                      httpHeaders: headersForCoverUrl(coverUrl),
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const Center(
                        child: Icon(
                          Icons.menu_book_rounded,
                          color: Colors.white30,
                          size: 28,
                        ),
                      ),
                    )
                  : const Center(
                      child: Icon(
                        Icons.menu_book_rounded,
                        color: Colors.white30,
                        size: 28,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
