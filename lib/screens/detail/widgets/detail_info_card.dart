part of '../detail_screen.dart';

/// Bibliographic facts: author, magazine, chapters, volumes - plus the
/// newest chapter date ("Updated at").
class _DetailRowData {
  const _DetailRowData({
    required this.icon,
    required this.label,
    required this.value,
    this.loadingValue = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool loadingValue;
  final VoidCallback? onTap;
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({
    required this.manga,
    required this.loading,
    this.chaptersLoading = false,
    this.updatedAt,
  });

  final Manga manga;
  final bool loading;

  /// True while the active source is still fetching chapters. Keeps the
  /// "Updated at" row pinned from Frame 0 with a shimmer skeleton on the date
  /// value instead of popping the whole row in later.
  final bool chaptersLoading;

  /// Newest chapter publish date on the active source. Null while the
  /// chapter list has not landed (or carries no dates) - hides once loading
  /// finishes if the source provides no chapter dates.
  final DateTime? updatedAt;

  void _onTapCreator(
    BuildContext context,
    List<String> people, {
    String sheetTitle = 'Search by Author',
  }) {
    final clean = people
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList();
    if (clean.isEmpty) return;

    unawaited(HapticFeedback.lightImpact());

    if (clean.length == 1) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SearchScreen(initialQuery: clean.first),
        ),
      );
      return;
    }

    showKomaGlassSheet<void>(
      context: context,
      title: sheetTitle,
      builder: (sheetContext) {
        final colors = sheetContext.komaColors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final author in clean) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.person_rounded,
                      size: 20,
                      color: colors.textPrimary,
                    ),
                  ),
                  title: Text(
                    author,
                    style: context.komaText.bodyStrong,
                  ),
                  trailing: Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: colors.textMuted,
                  ),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SearchScreen(initialQuery: author),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static bool _samePeople(List<String> a, List<String> b) {
    final normA = a.map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toSet();
    final normB = b.map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toSet();
    return normA.isNotEmpty && normA.length == normB.length && normA.containsAll(normB);
  }

  @override
  Widget build(BuildContext context) {
    final sameStoryAndArt =
        manga.authors.isNotEmpty && _samePeople(manga.authors, manga.artists);
    final hasAnyCreator = manga.authors.isNotEmpty || manga.artists.isNotEmpty;
    final rows = <_DetailRowData>[
      if (sameStoryAndArt)
        _DetailRowData(
          icon: Icons.person_outline_rounded,
          label: 'Story & Art',
          value: manga.authors.join(', '),
          onTap: () => _onTapCreator(
            context,
            manga.authors,
            sheetTitle: 'Search by Creator',
          ),
        )
      else if (hasAnyCreator) ...[
        if (manga.authors.isNotEmpty)
          _DetailRowData(
            icon: Icons.person_outline_rounded,
            label: 'Story',
            value: manga.authors.join(', '),
            onTap: () => _onTapCreator(
              context,
              manga.authors,
              sheetTitle: 'Search by Story',
            ),
          ),
        if (manga.artists.isNotEmpty)
          _DetailRowData(
            icon: Icons.brush_outlined,
            label: 'Art',
            value: manga.artists.join(', '),
            onTap: () => _onTapCreator(
              context,
              manga.artists,
              sheetTitle: 'Search by Art',
            ),
          ),
      ] else if (!loading)
        const _DetailRowData(
          icon: Icons.person_outline_rounded,
          label: 'Author',
          value: 'Unknown',
        ),
      _DetailRowData(
        icon: Icons.book_rounded,
        label: 'Volumes',
        value: manga.volumes != null && manga.volumes! > 0 ? '${manga.volumes}' : '',
      ),
      _DetailRowData(
        icon: Icons.feed_rounded,
        label: 'Magazine',
        value: manga.serializations.isEmpty ? '' : manga.serializations.first,
      ),
      if (updatedAt != null)
        _DetailRowData(
          icon: Icons.update_rounded,
          label: 'Updated at',
          value: formatUpdatedAt(updatedAt!),
        )
      else if (chaptersLoading)
        const _DetailRowData(
          icon: Icons.update_rounded,
          label: 'Updated at',
          value: '',
          loadingValue: true,
        ),
    ].where((r) => r.value.isNotEmpty || r.loadingValue).toList();

    final bool showSkeleton = loading;

    if (rows.isEmpty && !showSkeleton) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          decoration: BoxDecoration(
            color: context.komaColors.surface.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: context.komaHairline(
                Colors.white.withValues(alpha: 0.05),
              ),
            ),
          ),
          child: showSkeleton
              ? const _DetailsCardSkeleton()
              : _SmoothContentReveal(
                  child: Column(
                    children: [
                      for (final row in rows)
                        _DetailRow(
                          icon: row.icon,
                          label: row.label,
                          value: row.value,
                          loadingValue: row.loadingValue,
                          // The date keeps the card's font size: the compact
                          // format fits, and the fitted box is only a last
                          // resort on very narrow screens.
                          scaleToFit: row.label == 'Updated at',
                          onTapValue: row.onTap,
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

}

/// Compact year-qualified date ("Aug 27, 2026"), omitting publication time.
String formatUpdatedAt(DateTime d) => DateFormat('MMM d, yyyy').format(d);

/// One details row: icon + label pinned to the left edge, the value pushed
/// to the right edge (space-between). Long values (multi-author lists)
/// wrap; [scaleToFit] values shrink instead of wrapping so a date never
/// breaks across lines.
class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.loadingValue = false,
    this.scaleToFit = false,
    this.onTapValue,
  });

  final IconData icon;
  final String label;
  final String value;

  /// When true renders a shimmer placeholder in the value slot while the
  /// chapter list is still loading.
  final bool loadingValue;

  /// When true the value never wraps - it shrinks to fit instead. Used by
  /// the timestamp row, where a wrapped "date / time" pair reads broken.
  final bool scaleToFit;

  /// Optional tap handler for interactive values (e.g. author search).
  final VoidCallback? onTapValue;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isClickable = onTapValue != null;
    final isUnknown = !isClickable && value == 'Unknown';
    final valueStyle = KomaText.label.copyWith(
      fontWeight: isClickable ? FontWeight.w600 : FontWeight.w500,
      height: 1.25,
      color: isClickable
          ? colors.primary
          : (isUnknown ? colors.textMuted : colors.textPrimary),
      decoration: isClickable ? TextDecoration.underline : null,
      decorationColor: isClickable
          ? colors.primary.withValues(alpha: 0.4)
          : null,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        // Top-align so wrapped values (authors, artists, magazines) stay lined
        // up with their labels.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon,
              size: 16,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            // Explicit height: without it the label inherits the theme's
            // taller body line-height and every row turns airy.
            style: TextStyle(
              color: context.komaColors.textMuted,
              fontSize: KomaText.sizeLabel,
              fontWeight: FontWeight.w500,
              height: 1.25,
            ),
          ),
          const SizedBox(width: 16),
          // The value owns ALL remaining width and right-aligns inside
          // it, so short values hug the right edge. (A Spacer + Flexible
          // pair would split the free space 50/50 and strand short names
          // with blank space on their right.)
          Expanded(
            child: loadingValue
                ? const Align(
                    alignment: Alignment.centerRight,
                    child: ShimmerBox(
                      key: ValueKey('detail_updated_at_skeleton'),
                      width: 96,
                      height: 14,
                      borderRadius: 6,
                    ),
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTapValue,
                    child: scaleToFit
                        ? FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              value,
                              softWrap: false,
                              style: valueStyle,
                            ),
                          )
                        : Text(
                            value,
                            textAlign: TextAlign.right,
                            // Author lists with 2+ names (or long single names) wrap
                            // instead of truncating; Row is crossAxisAlignment.start
                            // so the wrapped lines stay top-aligned with the label.
                            softWrap: true,
                            overflow: TextOverflow.visible,
                            style: valueStyle,
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}
/// Animated save/bookmark toggle shown in the title bar.

/// Synopsis that grows/shrinks smoothly between collapsed and expanded.
///
/// The height constraint itself is animated rather than swapped. The old
/// implementation replaced `BoxConstraints()` with `maxHeight: 84` on the
/// first frame of a collapse, so the extra lines disappeared instantly and
/// only the empty space below them animated - "Show less" looked like a
/// snap. Keeping the text at its full layout and animating the clip reveals
/// the lines progressively in both directions.
class _Synopsis extends StatefulWidget {
  const _Synopsis({
    required this.synopsis,
    required this.expanded,
    required this.onToggle,
  });

  final String synopsis;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  State<_Synopsis> createState() => _SynopsisState();
}

class _SynopsisState extends State<_Synopsis>
    with SingleTickerProviderStateMixin {
  /// Height the collapsed synopsis is clipped to.
  static const double _collapsedHeight = 84;
  static const Duration _expandDuration = Duration(milliseconds: 340);
  static const Duration _collapseDuration = Duration(milliseconds: 240);
  static const double _pi = 3.1415926535897932;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _expandDuration,
    reverseDuration: _collapseDuration,
    value: widget.expanded ? 1.0 : 0.0,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: KomaEasing.emphasizedDecelerate,
    // During reverse CurvedAnimation applies this curve to the descending
    // controller value directly, so easeInCubic (the flipped ease-out) is
    // what makes the collapse start promptly and decelerate into 84px.
    reverseCurve: Curves.easeInCubic,
  );

  late List<SynopsisSegment> _segments =
      parseSynopsisMarkdown(widget.synopsis);
  final Map<int, TapGestureRecognizer> _linkRecognizers = {};
  bool _overflows = false;

  void _disposeRecognizers() {
    for (final r in _linkRecognizers.values) {
      r.dispose();
    }
    _linkRecognizers.clear();
  }

  Future<void> _openLink(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    unawaited(HapticFeedback.lightImpact());
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Ignore launch failures on platforms without a browser handler.
    }
  }

  TapGestureRecognizer _recognizerFor(int index, String url) {
    return _linkRecognizers.putIfAbsent(
      index,
      () => TapGestureRecognizer()
        ..onTap = () {
          if (!widget.expanded && _overflows) {
            widget.onToggle();
            return;
          }
          unawaited(_openLink(url));
        },
    );
  }

  @override
  void didUpdateWidget(covariant _Synopsis oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.synopsis != oldWidget.synopsis) {
      _disposeRecognizers();
      _segments = parseSynopsisMarkdown(widget.synopsis);
    }
    if (widget.expanded == oldWidget.expanded) return;
    if (KomaMotion.reducedOf(context)) {
      _controller.value = widget.expanded ? 1.0 : 0.0;
      return;
    }
    if (widget.expanded) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    _controller.dispose();
    super.dispose();
  }

  /// Full laid-out height of [span] at [maxWidth]. Also decides whether the
  /// "Read more" affordance is needed at all - without this measurement it
  /// showed up on one-line synopses that need no expanding.
  static double _measure(
    TextSpan span,
    double maxWidth,
    TextDirection direction,
    TextScaler textScaler,
  ) {
    if (maxWidth <= 0) return 0;
    return (TextPainter(
      text: span,
      textDirection: direction,
      textScaler: textScaler,
      maxLines: null,
    )..layout(maxWidth: maxWidth))
        .height;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final style = context.komaText.body.copyWith(color: colors.textMuted);
    final direction = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final measureSpan = buildSynopsisTextSpan(
      segments: _segments,
      baseStyle: style,
      boldColor: colors.textPrimary,
      linkColor: colors.primary,
    );
    final richSpan = buildSynopsisTextSpan(
      segments: _segments,
      baseStyle: style,
      boldColor: colors.textPrimary,
      linkColor: colors.primary,
      recognizerForIndex: _recognizerFor,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Synopsis',
            style: KomaText.subtitle,
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final fullHeight = _measure(
                measureSpan,
                constraints.maxWidth,
                direction,
                textScaler,
              );
              final overflows = fullHeight > _collapsedHeight;
              _overflows = overflows;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The body expands on a tap too - not only the
                  // "Read more" link below it.
                  Semantics(
                    button: overflows,
                    expanded: overflows ? widget.expanded : null,
                    label: overflows
                        ? (widget.expanded ? 'Collapse synopsis' : 'Expand synopsis')
                        : null,
                    child: GestureDetector(
                      onTap: overflows ? widget.onToggle : null,
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedBuilder(
                        animation: _progress,
                      builder: (context, _) {
                        final t = _progress.value;
                        final height = overflows
                            ? _collapsedHeight +
                                (fullHeight - _collapsedHeight) * t
                            : fullHeight;
                        final body = ClipRect(
                          clipBehavior: Clip.hardEdge,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: height),
                            child: Text.rich(richSpan),
                          ),
                        );
                        if (!overflows || t >= 0.999) return body;
                        final fadeAlpha = Curves.easeOut.transform(t);
                        // Fade the cut edge so the clip never ends on a
                        // sliced glyph while collapsed/animating.
                        return ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (bounds) {
                            const fade = 26.0;
                            final stop = bounds.height <= fade
                                ? 0.0
                                : (bounds.height - fade) / bounds.height;
                            return LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0.0, stop.clamp(0.0, 0.999), 1.0],
                              colors: [
                                Colors.white,
                                Colors.white,
                                Colors.white.withValues(alpha: fadeAlpha),
                              ],
                            ).createShader(bounds);
                          },
                          child: body,
                        );
                      },
                    ),
                  ),
                  ),
                  if (overflows)
                    Builder(
                      builder: (context) {
                        final reduced = KomaMotion.reducedOf(context);
                        return Semantics(
                          button: true,
                          expanded: widget.expanded,
                          label: widget.expanded
                              ? 'Collapse synopsis'
                              : 'Expand synopsis',
                          child: PressableScale(
                            key: const Key('detail_synopsis_toggle'),
                            pressedScale: 0.96,
                            haptics: false,
                            onTap: widget.onToggle,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(0, 8, 12, 4),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedSize(
                                    duration: reduced
                                        ? Duration.zero
                                        : const Duration(milliseconds: 200),
                                    curve: KomaEasing.standard,
                                    alignment: Alignment.centerLeft,
                                    child: AnimatedSwitcher(
                                      duration: reduced
                                          ? Duration.zero
                                          : const Duration(milliseconds: 200),
                                      switchInCurve:
                                          KomaEasing.emphasizedDecelerate,
                                      switchOutCurve:
                                          KomaEasing.emphasizedAccelerate,
                                      layoutBuilder:
                                          (currentChild, previousChildren) =>
                                              Stack(
                                        alignment: Alignment.centerLeft,
                                        children: [
                                          ...previousChildren,
                                          ?currentChild,
                                        ],
                                      ),
                                      transitionBuilder: (child, animation) {
                                        final isIncoming = child.key ==
                                            ValueKey<bool>(widget.expanded);
                                        final beginY = widget.expanded
                                            ? (isIncoming ? 0.22 : -0.22)
                                            : (isIncoming ? -0.22 : 0.22);
                                        return FadeTransition(
                                          opacity: animation,
                                          child: SlideTransition(
                                            position: Tween<Offset>(
                                              begin: Offset(0, beginY),
                                              end: Offset.zero,
                                            ).animate(animation),
                                            child: child,
                                          ),
                                        );
                                      },
                                      child: Text(
                                        widget.expanded
                                            ? 'Show less'
                                            : 'Read more',
                                        key: ValueKey<bool>(widget.expanded),
                                        style: context.komaText.label.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: colors.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  AnimatedBuilder(
                                    animation: _progress,
                                    builder: (context, child) =>
                                        Transform.rotate(
                                      angle: _pi * _progress.value,
                                      alignment: Alignment.center,
                                      child: child,
                                    ),
                                    child: Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: 18,
                                      color: colors.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Scroll-aware floating Continue button: sits bottom-right, collapses to
/// icon-only while the detail scroll is moving and re-expands to icon+label
/// when it settles. A single pill MORPHS between the two states: the width
/// animates while the icon stays put and the label is revealed with a
/// clip + slide + fade. Unlike the old AnimatedSwitcher crossfade (two
/// different FABs blinking through each other, heights jumping 56 -> 48),
/// the surface never goes translucent and never shifts vertically. [enter]
/// is the screen's entrance controller; the FAB rides its tail with a
/// scale+fade so it lands with the content instead of popping in.
/// Floating action button on Title Details, delegating to [KomaExtendedFab].
class _DetailContinueFab extends StatelessWidget {
  const _DetailContinueFab({
    super.key,
    required this.expanded,
    required this.enabled,
    required this.enter,
    this.resumeLabel,
    this.onPressed,
  });

  final bool expanded;
  final bool enabled;
  final String? resumeLabel;
  final VoidCallback? onPressed;

  /// Screen entrance controller (runs 0 -> 1 as the page fades in).
  final Animation<double> enter;

  @override
  Widget build(BuildContext context) {
    final label = resumeLabel != null
        ? 'Continue - $resumeLabel'
        : enabled
            ? 'Start'
            : 'No source';
    return KomaExtendedFab(
      icon: Icons.play_arrow_rounded,
      label: label,
      tooltip: label,
      expanded: expanded,
      enabled: enabled,
      enter: enter,
      onPressed: onPressed,
    );
  }
}

