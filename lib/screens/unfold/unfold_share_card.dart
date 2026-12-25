import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import '../../services/koma_image_caches.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:koma/screens/unfold/unfold_field.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';
import 'package:koma/screens/unfold/unfold_poster_spec.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Procedurally composed 9:16 editorial recap poster card backed by Koma's
/// static GLSL shader field, true 2:3 Tankobon covers, and sculpted Milestone
/// medallions.
class UnfoldShareCard extends StatelessWidget {
  static const Size canonicalCanvasSize = Size(360, 640);

  final KomaUnfoldData data;
  final UnfoldPalette palette;
  final GlobalKey? repaintKey;
  final int remixIndex;
  final UnfoldPosterSpec? spec;

  const UnfoldShareCard({
    super.key,
    required this.data,
    required this.palette,
    this.repaintKey,
    this.remixIndex = 0,
    this.spec,
  });

  @override
  Widget build(BuildContext context) {
    final UnfoldPosterSpec resolvedSpec = spec ??
        UnfoldPosterSpec.fromSeed(data.proceduralSeed, remixIndex: remixIndex);
    final UnfoldPalette activePalette =
        spec?.palette ?? (remixIndex == 0 ? palette : resolvedSpec.palette);

    Widget canvas = Container(
      width: canonicalCanvasSize.width,
      height: canonicalCanvasSize.height,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 0.8,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            UnfoldFieldBackground(
              paletteA: activePalette,
              paletteB: activePalette,
              styleA: resolvedSpec.backgroundStyle,
              styleB: resolvedSpec.backgroundStyle,
              fixedTime: 4.0,
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: _scrimFor(resolvedSpec.archetype),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: _buildArchetypeBody(resolvedSpec, activePalette),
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

  LinearGradient _scrimFor(UnfoldPosterArchetype archetype) {
    switch (archetype) {
      case UnfoldPosterArchetype.editionCover:
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x3D05070D),
            Color(0x0F05070D),
            Color(0x8A05070D),
            Color(0xF005070D),
          ],
          stops: <double>[0.0, 0.28, 0.58, 1.0],
        );
      case UnfoldPosterArchetype.showcaseFan:
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x2905070D),
            Color(0x1405070D),
            Color(0x9E05070D),
            Color(0xF005070D),
          ],
          stops: <double>[0.0, 0.32, 0.66, 1.0],
        );
      case UnfoldPosterArchetype.monolithTrophy:
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x2406080E),
            Color(0x4D06080E),
            Color(0xD606080E),
            Color(0xF206080E),
          ],
          stops: <double>[0.0, 0.36, 0.76, 1.0],
        );
    }
  }

  Widget _buildArchetypeBody(
    UnfoldPosterSpec spec,
    UnfoldPalette activePalette,
  ) {
    switch (spec.archetype) {
      case UnfoldPosterArchetype.editionCover:
        return _EditionCoverPoster(
          data: data,
          palette: activePalette,
        );
      case UnfoldPosterArchetype.showcaseFan:
        return _ShowcaseFanPoster(
          data: data,
          palette: activePalette,
        );
      case UnfoldPosterArchetype.monolithTrophy:
        return _MonolithTrophyPoster(
          data: data,
          palette: activePalette,
        );
    }
  }
}

/// Shared formatting, milestone selection, and minimal chrome primitives.
class _PosterKit {
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static String formatInt(int value) {
    final String s = value.toString();
    if (s.length <= 3) return s;
    final StringBuffer buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  static String formatHours(int estimatedMinutes) {
    final double hours = estimatedMinutes / 60.0;
    if (hours >= 100 || hours == hours.roundToDouble()) {
      return '${formatInt(hours.round())}h';
    }
    return '${hours.toStringAsFixed(1)}h';
  }

  static String formatStreak(int longestStreak) {
    if (longestStreak >= 365 && longestStreak % 365 == 0) {
      return '${longestStreak ~/ 365}y';
    }
    if (longestStreak >= 365) {
      return '${(longestStreak / 365.0).toStringAsFixed(1)}y';
    }
    return '${longestStreak}d';
  }

  static int seriesCountOf(KomaUnfoldData data) {
    if (data.uniqueSeriesRead > 0) return data.uniqueSeriesRead;
    if (data.top5.isNotEmpty) return data.top5.length;
    if (data.topTitle.title.isNotEmpty) return 1;
    return 0;
  }

  static String? topGenreOf(KomaUnfoldData data) {
    if (data.topGenres.isEmpty) return null;
    final String name = data.topGenres.first.name.trim();
    return name.isEmpty ? null : name;
  }

  static String? peakMonthShortOf(KomaUnfoldData data) {
    final String? raw = data.peakMonth?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.length <= 3 ? raw : raw.substring(0, 3);
  }

  /// Picks up to [maxCount] unlocked milestones, prioritizing the highest
  /// unlocked badge from each distinct [UnfoldMilestoneKind] so the trophy
  /// showcase spans chapters, time, series, and streak silhouettes.
  static List<UnfoldMilestone> topUnlockedMilestones(
    KomaUnfoldData data, {
    int maxCount = 4,
  }) {
    final List<UnfoldMilestone> unlocked =
        data.milestones.where((UnfoldMilestone m) => m.unlocked).toList();
    if (unlocked.isEmpty) return const <UnfoldMilestone>[];

    final Map<UnfoldMilestoneKind, UnfoldMilestone> bestByKind =
        <UnfoldMilestoneKind, UnfoldMilestone>{};
    for (final UnfoldMilestone m in unlocked) {
      final UnfoldMilestone? current = bestByKind[m.kind];
      if (current == null ||
          m.tier > current.tier ||
          (m.tier == current.tier && m.threshold > current.threshold)) {
        bestByKind[m.kind] = m;
      }
    }

    final List<UnfoldMilestone> picked = bestByKind.values.toList()
      ..sort((UnfoldMilestone a, UnfoldMilestone b) {
        final int tierCmp = b.tier.compareTo(a.tier);
        if (tierCmp != 0) return tierCmp;
        return a.kind.index.compareTo(b.kind.index);
      });

    if (picked.length >= maxCount) {
      return picked.take(maxCount).toList(growable: false);
    }

    final Set<UnfoldMilestone> seen = picked.toSet();
    final List<UnfoldMilestone> rest = unlocked
        .where((UnfoldMilestone m) => !seen.contains(m))
        .toList()
      ..sort((UnfoldMilestone a, UnfoldMilestone b) {
        final int tierCmp = b.tier.compareTo(a.tier);
        if (tierCmp != 0) return tierCmp;
        return b.threshold.compareTo(a.threshold);
      });

    picked.addAll(rest.take(maxCount - picked.length));
    return picked;
  }

  static Widget topBar(KomaUnfoldData data) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(
          'KOMA UNFOLD',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.92),
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.8,
          ),
        ),
        Text(
          data.period.shortTitle,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.74),
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            fontFeatures: tabular,
          ),
        ),
      ],
    );
  }

  static Widget coverImage(String url, {double iconSize = 24}) {
    if (url.isEmpty) {
      return _coverPlaceholder(iconSize: iconSize);
    }
    return CachedNetworkImage(
      imageUrl: url,
      cacheManager: KomaImageCaches.covers,
      memCacheWidth: 280,
      fit: BoxFit.cover,
      errorWidget: (BuildContext _, String _, Object? _) =>
          _coverPlaceholder(iconSize: iconSize),
    );
  }

  static Widget _coverPlaceholder({double iconSize = 24}) {
    return Container(
      color: const Color(0xFF141724),
      child: Center(
        child: Icon(
          Icons.menu_book_rounded,
          color: Colors.white30,
          size: iconSize,
        ),
      ),
    );
  }

  static Widget medalRow(
    List<UnfoldMilestone> milestones, {
    double size = 34,
    double spacing = 6,
  }) {
    if (milestones.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < milestones.length; i++) ...<Widget>[
          if (i > 0) SizedBox(width: spacing),
          UnfoldMilestoneDial(
            valueText: milestones[i].displayValue,
            accentColor: Color(milestones[i].accentHex),
            secondaryColor: Color(milestones[i].secondaryHex),
            kind: milestones[i].kind,
            tier: milestones[i].tier,
            size: size,
          ),
        ],
      ],
    );
  }

  static BoxDecoration obsidianSlab({
    required double borderRadius,
    int alpha = 0x9E,
  }) {
    return BoxDecoration(
      borderRadius: BorderRadius.circular(borderRadius),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          Color.fromARGB(alpha, 14, 17, 28),
          Color.fromARGB((alpha + 14).clamp(0, 255), 8, 10, 17),
        ],
      ),
    );
  }
}

/// Archetype 01: Edition Cover — luxury editorial masthead with giant ghosted
/// year numerals in the shader sky, physical #1 Tankobon + mini-volume stack,
/// frameless typographic stats, clean runner-up list, and baseline milestones.
class _EditionCoverPoster extends StatelessWidget {
  const _EditionCoverPoster({
    required this.data,
    required this.palette,
  });

  final KomaUnfoldData data;
  final UnfoldPalette palette;

  @override
  Widget build(BuildContext context) {
    final List<TopMangaEntry> runners = data.top5.length > 1
        ? data.top5.sublist(1, math.min(4, data.top5.length))
        : const <TopMangaEntry>[];
    final List<UnfoldMilestone> medals =
        _PosterKit.topUnlockedMilestones(data, maxCount: 3);
    final String? topGenre = _PosterKit.topGenreOf(data);
    final bool hasStreak = data.longestStreak > 0;
    final String thirdStatValue = hasStreak
        ? _PosterKit.formatStreak(data.longestStreak)
        : '${data.activeDays}';
    final String thirdStatLabel = hasStreak ? 'Streak' : 'Days';
    final String footerSub = topGenre != null
        ? '$topGenre · ${data.activeDays} days'
        : '${data.activeDays} active days';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        _PosterKit.topBar(data),

        // Hero Stage: ghosted year numeral behind physical 2:3 Tankobon cover
        SizedBox(
          height: 266,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned(
                top: -12,
                left: -8,
                right: -8,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${data.period.year}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.13),
                      fontSize: 124,
                      fontWeight: FontWeight.w800,
                      height: 0.88,
                      letterSpacing: -6.5,
                      fontFeatures: _PosterKit.tabular,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    UnfoldTankobonFrame(
                      width: 144,
                      height: 216,
                      borderRadius: 12,
                      borderColor: Colors.transparent,
                      borderWidth: 0,
                      child: _PosterKit.coverImage(
                        data.topTitle.coverUrl,
                        iconSize: 36,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (data.topTitle.title.isNotEmpty) ...<Widget>[
                              Text(
                                '#1',
                                style: TextStyle(
                                  color: palette.accent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                data.topTitle.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  height: 1.12,
                                  letterSpacing: -0.45,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${data.topTitle.chaptersRead} chapters',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.68),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: _PosterKit.tabular,
                                ),
                              ),
                            ],
                            if (runners.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 16),
                              Row(
                                children: <Widget>[
                                  for (int i = 0; i < runners.length; i++) ...<Widget>[
                                    if (i > 0) const SizedBox(width: 8),
                                    UnfoldTankobonFrame(
                                      width: 42,
                                      height: 63,
                                      borderRadius: 6,
                                      borderColor: Colors.transparent,
                                      borderWidth: 0,
                                      child: _PosterKit.coverImage(
                                        runners[i].coverUrl,
                                        iconSize: 16,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Frameless 3-column typographic stat ledger
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              flex: 14,
              child: _statColumn(
                value: _PosterKit.formatInt(data.totalChapters),
                label: 'Chapters',
                fontSize: 40,
                letterSpacing: -1.8,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 10,
              child: _statColumn(
                value: _PosterKit.formatHours(data.estimatedMinutes),
                label: 'Read',
                fontSize: 25,
                letterSpacing: -0.9,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              flex: 9,
              child: _statColumn(
                value: thirdStatValue,
                label: thirdStatLabel,
                fontSize: 25,
                letterSpacing: -0.9,
              ),
            ),
          ],
        ),

        // Clean borderless runner-up lines (2..4)
        if (runners.isNotEmpty)
          Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 0; i < runners.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    SizedBox(
                      width: 18,
                      child: Text(
                        '${i + 2}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.42),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          fontFeatures: _PosterKit.tabular,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        runners[i].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.92),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${runners[i].chaptersRead}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.52),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: _PosterKit.tabular,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),

        // Signature baseline: Persona + Sculpted Milestones
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    data.persona.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.25,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    footerSub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.54),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            if (medals.isNotEmpty) ...<Widget>[
              const SizedBox(width: 12),
              _PosterKit.medalRow(medals, size: 34, spacing: 6),
            ],
          ],
        ),
      ],
    );
  }

  Widget _statColumn({
    required String value,
    required String label,
    required double fontSize,
    required double letterSpacing,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              height: 0.9,
              letterSpacing: letterSpacing,
              fontFeatures: _PosterKit.tabular,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.56),
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Archetype 02: Showcase Fan — symmetrical museum centerpiece with true 2:3
/// fanned Tankobon covers floating over the static shader, centered monumental
/// stat, floating sculpted milestone medallions, and a quiet persona signature.
class _ShowcaseFanPoster extends StatelessWidget {
  const _ShowcaseFanPoster({
    required this.data,
    required this.palette,
  });

  final KomaUnfoldData data;
  final UnfoldPalette palette;

  @override
  Widget build(BuildContext context) {
    final TopMangaEntry? leftVol = data.top5.length > 1 ? data.top5[1] : null;
    final TopMangaEntry? rightVol = data.top5.length > 2 ? data.top5[2] : null;
    final List<UnfoldMilestone> medals =
        _PosterKit.topUnlockedMilestones(data, maxCount: 4);
    final String? topGenre = _PosterKit.topGenreOf(data);
    final int seriesCount = _PosterKit.seriesCountOf(data);
    final bool hasStreak = data.longestStreak > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        _PosterKit.topBar(data),

        // Centerpiece 3-volume fanned podium (exact 2:3 Tankobon proportions)
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              height: 214,
              width: double.infinity,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: <Widget>[
                  if (leftVol != null)
                    Transform.translate(
                      offset: const Offset(-82, 14),
                      child: Transform.rotate(
                        angle: -0.14,
                        child: Opacity(
                          opacity: 0.86,
                          child: UnfoldTankobonFrame(
                            width: 98,
                            height: 147,
                            borderRadius: 10,
                            borderColor: Colors.transparent,
                            borderWidth: 0,
                            child: _PosterKit.coverImage(
                              leftVol.coverUrl,
                              iconSize: 24,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (rightVol != null)
                    Transform.translate(
                      offset: const Offset(82, 14),
                      child: Transform.rotate(
                        angle: 0.14,
                        child: Opacity(
                          opacity: 0.86,
                          child: UnfoldTankobonFrame(
                            width: 98,
                            height: 147,
                            borderRadius: 10,
                            borderColor: Colors.transparent,
                            borderWidth: 0,
                            child: _PosterKit.coverImage(
                              rightVol.coverUrl,
                              iconSize: 24,
                            ),
                          ),
                        ),
                      ),
                    ),
                  UnfoldTankobonFrame(
                    width: 136,
                    height: 204,
                    borderRadius: 13,
                    borderColor: Colors.transparent,
                    borderWidth: 0,
                    child: _PosterKit.coverImage(
                      data.topTitle.coverUrl,
                      iconSize: 36,
                    ),
                  ),
                ],
              ),
            ),
            if (data.topTitle.title.isNotEmpty) ...<Widget>[
              const SizedBox(height: 16),
              Text(
                data.topTitle.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  letterSpacing: -0.45,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '#1 · ${data.topTitle.chaptersRead} chapters',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.62),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  fontFeatures: _PosterKit.tabular,
                ),
              ),
            ],
          ],
        ),

        // Centered Monumental Chapter Stat + Inline Quiet Metrics
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _PosterKit.formatInt(data.totalChapters),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 60,
                  fontWeight: FontWeight.w800,
                  height: 0.88,
                  letterSpacing: -3.0,
                  fontFeatures: _PosterKit.tabular,
                ),
              ),
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _inlineStat(
                    _PosterKit.formatHours(data.estimatedMinutes),
                    ' read',
                  ),
                  _dotSeparator(),
                  _inlineStat(
                    hasStreak
                        ? _PosterKit.formatStreak(data.longestStreak)
                        : '${data.activeDays}',
                    hasStreak ? ' streak' : ' days',
                  ),
                  _dotSeparator(),
                  _inlineStat('$seriesCount', ' series'),
                ],
              ),
            ),
          ],
        ),

        // Centered Floating Medallions + Quiet Persona Signature
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (medals.isNotEmpty) ...<Widget>[
              _PosterKit.medalRow(medals, size: 38, spacing: 10),
              const SizedBox(height: 14),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  child: Text(
                    data.persona.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.90),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.15,
                    ),
                  ),
                ),
                if (topGenre != null)
                  Text(
                    ' · $topGenre',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.50),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _inlineStat(String bold, String muted) {
    return Text.rich(
      TextSpan(
        children: <InlineSpan>[
          TextSpan(
            text: bold,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              fontFeatures: _PosterKit.tabular,
            ),
          ),
          TextSpan(
            text: muted,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.62),
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _dotSeparator() {
    return Container(
      width: 3,
      height: 3,
      margin: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.30),
      ),
    );
  }
}

/// Archetype 03: Monolith Trophy — breathing shader hero stat above a
/// borderless frosted obsidian bento and dedicated sculpted Milestone dock.
class _MonolithTrophyPoster extends StatelessWidget {
  const _MonolithTrophyPoster({
    required this.data,
    required this.palette,
  });

  final KomaUnfoldData data;
  final UnfoldPalette palette;

  @override
  Widget build(BuildContext context) {
    final List<TopMangaEntry> nextTwo = data.top5.length > 1
        ? data.top5.sublist(1, math.min(3, data.top5.length))
        : const <TopMangaEntry>[];
    final List<UnfoldMilestone> medals =
        _PosterKit.topUnlockedMilestones(data, maxCount: 4);
    final int unlockedCount =
        data.milestones.where((UnfoldMilestone m) => m.unlocked).length;
    final String? peakShort = _PosterKit.peakMonthShortOf(data);
    final String? topGenre = _PosterKit.topGenreOf(data);
    final bool hasStreak = data.longestStreak > 0;
    final int seriesCount = _PosterKit.seriesCountOf(data);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        _PosterKit.topBar(data),

        // Giant hero stat breathing directly on the static shader sky
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                _PosterKit.formatInt(data.totalChapters),
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 70,
                  fontWeight: FontWeight.w800,
                  height: 0.88,
                  letterSpacing: -3.6,
                  fontFeatures: _PosterKit.tabular,
                  shadows: <Shadow>[
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.28),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Text(
                  'Chapters read',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    data.persona.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: palette.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),

        // Borderless Asymmetric Obsidian Bento (fixed height = zero dead space)
        SizedBox(
          height: 292,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                flex: 122,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.42),
                              blurRadius: 26,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              UnfoldTankobonFrame(
                                width: 170,
                                height: 220,
                                borderRadius: 18,
                                borderColor: Colors.transparent,
                                borderWidth: 0,
                                child: _PosterKit.coverImage(
                                  data.topTitle.coverUrl,
                                  iconSize: 36,
                                ),
                              ),
                              const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: <Color>[
                                      Colors.transparent,
                                      Color(0xF007080D),
                                    ],
                                    stops: <double>[0.44, 1.0],
                                  ),
                                ),
                              ),
                              if (data.topTitle.title.isNotEmpty)
                                Positioned(
                                  left: 14,
                                  right: 14,
                                  bottom: 13,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        data.topTitle.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          height: 1.15,
                                          letterSpacing: -0.25,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${data.topTitle.chaptersRead} chapters',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.66),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w500,
                                          fontFeatures: _PosterKit.tabular,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (nextTwo.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: _PosterKit.obsidianSlab(borderRadius: 15),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (int i = 0; i < nextTwo.length; i++) ...<Widget>[
                              if (i > 0) const SizedBox(height: 8),
                              Row(
                                children: <Widget>[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: SizedBox(
                                      width: 18,
                                      height: 27,
                                      child: _PosterKit.coverImage(
                                        nextTwo[i].coverUrl,
                                        iconSize: 11,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      nextTwo[i].title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white
                                            .withValues(alpha: 0.90),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 100,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(15),
                        decoration: _PosterKit.obsidianSlab(borderRadius: 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _PosterKit.formatHours(
                                      data.estimatedMinutes,
                                    ),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 34,
                                      fontWeight: FontWeight.w800,
                                      height: 0.94,
                                      letterSpacing: -1.4,
                                      fontFeatures: _PosterKit.tabular,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Time read',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.60),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            peakShort != null
                                ? Text.rich(
                                    TextSpan(
                                      children: <InlineSpan>[
                                        TextSpan(
                                          text: 'Peak ',
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.48),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        TextSpan(
                                          text: peakShort,
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.88),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : Text(
                                    '${data.activeDays} days',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.84),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: _PosterKit.tabular,
                                    ),
                                  ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(15),
                        decoration: _PosterKit.obsidianSlab(borderRadius: 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    hasStreak
                                        ? _PosterKit.formatStreak(
                                            data.longestStreak,
                                          )
                                        : '${data.activeDays}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 34,
                                      fontWeight: FontWeight.w800,
                                      height: 0.94,
                                      letterSpacing: -1.4,
                                      fontFeatures: _PosterKit.tabular,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  hasStreak ? 'Best streak' : 'Active days',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.60),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              topGenre ?? '$seriesCount series',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.86),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Borderless Frosted Trophy Dock
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: _PosterKit.obsidianSlab(borderRadius: 20, alpha: 0xAA),
          child: medals.isNotEmpty
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Text(
                            'Milestones',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '$unlockedCount unlocked',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.54),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              fontFeatures: _PosterKit.tabular,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    _PosterKit.medalRow(medals, size: 34, spacing: 6),
                  ],
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${data.activeDays} active days',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            fontFeatures: _PosterKit.tabular,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '$seriesCount series read',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.56),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w500,
                            fontFeatures: _PosterKit.tabular,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      data.period.shortTitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: _PosterKit.tabular,
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Captures the RepaintBoundary to PNG and saves it into the device's 'Koma' gallery album.
Future<void> exportUnfoldToGallery(
  BuildContext context,
  GlobalKey repaintKey, {
  required String label,
}) async {
  try {
    final boundary =
        repaintKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not prepare recap poster.')),
      );
      return;
    }

    final image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (!context.mounted) return;
    if (byteData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not render image.')),
      );
      return;
    }

    final bytes = byteData.buffer.asUint8List();
    final dir = await getTemporaryDirectory();
    final slug = label.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toLowerCase();
    final tmp = File('${dir.path}/koma_unfold_$slug.png');
    await tmp.writeAsBytes(bytes);

    try {
      final granted = await Gal.requestPermission(toAlbum: true);
      if (!context.mounted) return;
      if (!granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Gallery access is off - allow it in Settings.')),
        );
        return;
      }

      await Gal.putImage(tmp.path, album: 'Koma');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Poster saved to Koma gallery album!')),
      );
    } on GalException catch (e) {
      if (!context.mounted) return;
      final msg = switch (e.type) {
        GalExceptionType.permissionDenied =>
          'Gallery access is off - allow it in Settings.',
        GalExceptionType.notEnoughSpace =>
          'Storage is full - could not save the poster.',
        GalExceptionType.notSupportedFormat =>
          'This image format cannot be saved.',
        GalExceptionType.unexpected => 'Could not save poster to gallery.',
      };
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  } catch (err) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Export failed: $err')),
    );
  }
}

/// Captures the RepaintBoundary to PNG and opens the system share sheet.
Future<void> shareUnfoldCard(
  BuildContext context,
  GlobalKey repaintKey, {
  required String label,
}) async {
  try {
    final boundary =
        repaintKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not prepare recap poster.')),
      );
      return;
    }

    final image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (!context.mounted) return;
    if (byteData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not render image.')),
      );
      return;
    }

    final bytes = byteData.buffer.asUint8List();
    final dir = await getTemporaryDirectory();
    final slug = label.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toLowerCase();
    final tmp = File('${dir.path}/koma_unfold_$slug.png');
    await tmp.writeAsBytes(bytes);

    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(tmp.path)],
          text: 'Check out my $label Koma Unfold recap!',
        ),
      );
    } finally {
      Future.delayed(const Duration(seconds: 30), () async {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      });
    }
  } catch (err) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Share failed: $err')),
    );
  }
}
