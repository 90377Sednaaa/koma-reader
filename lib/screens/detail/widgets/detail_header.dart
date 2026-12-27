part of '../detail_screen.dart';

/// Cover, headline, score and genre chips.
///
/// Automatically switches to a full-width 16:9 panorama banner when the cover
/// image has a landscape aspect ratio (`w/h > 1.15`).
class _TitleBlock extends StatefulWidget {
  const _TitleBlock({
    required this.manga,
    this.heroTag,
    this.activeSourceName = '',
    this.nativeSourceId,
  });

  final Manga manga;
  final String? heroTag;
  final String activeSourceName;
  final String? nativeSourceId;

  @override
  State<_TitleBlock> createState() => _TitleBlockState();
}

class _TitleBlockState extends State<_TitleBlock> {
  bool _isPanorama = false;
  ImageStream? _imageStream;
  ImageStreamListener? _imageListener;
  String? _probedUrl;

  Manga get manga => widget.manga;
  String? get heroTag => widget.heroTag;
  String get activeSourceName => widget.activeSourceName;

  @override
  void initState() {
    super.initState();
    _probeCoverAspect();
  }

  @override
  void didUpdateWidget(_TitleBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.manga.coverUrl != widget.manga.coverUrl) {
      _probeCoverAspect();
    }
  }

  @override
  void dispose() {
    _detachImageListener();
    super.dispose();
  }

  void _detachImageListener() {
    if (_imageStream != null && _imageListener != null) {
      _imageStream!.removeListener(_imageListener!);
    }
    _imageStream = null;
    _imageListener = null;
  }

  void _probeCoverAspect() {
    final url = manga.coverUrl.trim();
    if (url.isEmpty || url == _probedUrl) return;
    _detachImageListener();
    _probedUrl = url;
    _isPanorama = false;
    try {
      final stream = NetworkImage(url).resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener(
        (info, _) {
          final wide = isPanoramaAspectRatio(
            info.image.width.toDouble(),
            info.image.height.toDouble(),
          );
          if (mounted && wide != _isPanorama) {
            setState(() => _isPanorama = wide);
          }
          _detachImageListener();
        },
        onError: (_, _) => _detachImageListener(),
      );
      _imageStream = stream;
      _imageListener = listener;
      stream.addListener(listener);
    } catch (_) {
      // Ignore in headless tests without image codecs/network.
    }
  }

  Widget _buildTitleMeta(BuildContext context) {
    final colors = context.komaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final title = manga.displayTitle;
            double fontSize = 23;
            if (title.length > 70) {
              fontSize = 16;
            } else if (title.length > 50) {
              fontSize = 18;
            } else if (title.length > 35) {
              fontSize = 20;
            } else if (title.length > 25) {
              fontSize = 21;
            }
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: title));
                unawaited(HapticFeedback.mediumImpact());
                showKomaToast(
                  context,
                  message: 'Copied "$title" to clipboard',
                  icon: Icons.copy_rounded,
                );
              },
              child: Text(
                title,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  letterSpacing: -0.4,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white
                      : colors.textPrimary,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        if (manga.score > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.star_rounded,
                  size: 14,
                  color: Color(0xFFFFC94D),
                ),
                const SizedBox(width: 4),
                Text(
                  manga.score.toStringAsFixed(2),
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(
          [
            if (manga.status != null && manga.status!.trim().isNotEmpty)
              manga.status!.trim(),
            if (activeSourceName.isNotEmpty) activeSourceName,
            if (manga.volumes != null && manga.volumes! > 0)
              '${manga.volumes} vol.',
          ].join('  •  '),
          style: context.komaText.meta.copyWith(
            color: Theme.of(context).brightness == Brightness.dark
                ? Colors.white
                : colors.textPrimary.withValues(alpha: 0.78),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final coverTap = manga.coverUrl.trim().isEmpty
        ? null
        : () => showCoverViewer(
              context,
              coverUrl: manga.coverUrl,
              title: manga.displayTitle,
            );
    if (_isPanorama) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: coverTap != null,
              label: coverTap != null ? 'View cover image' : null,
              child: GestureDetector(
                key: const ValueKey('detail_cover_tap'),
                onTap: coverTap,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: CoverHero(
                    tag: heroTag ?? '',
                    borderRadius: 18,
                    child: CoverImage(
                      url: manga.coverUrl,
                      nativeSourceId: widget.nativeSourceId,
                      width: double.infinity,
                      height: double.infinity,
                      borderRadius: 18,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _buildTitleMeta(context),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: coverTap != null,
            label: coverTap != null ? 'View cover image' : null,
            child: GestureDetector(
              key: const ValueKey('detail_cover_tap'),
              onTap: coverTap,
              child: CoverHero(
                tag: heroTag ?? '',
                borderRadius: 18,
                child: CoverImage(
                  url: manga.coverUrl,
                  nativeSourceId: widget.nativeSourceId,
                  width: 128,
                  height: 186,
                  borderRadius: 18,
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(child: _buildTitleMeta(context)),
        ],
      ),
    );
  }
}

class _MetaChips extends StatefulWidget {
  const _MetaChips({required this.manga});

  final Manga manga;

  @override
  State<_MetaChips> createState() => _MetaChipsState();
}

class _MetaChipsState extends State<_MetaChips>
    with SingleTickerProviderStateMixin {
  static const double _spacing = 6;
  static const double _runSpacing = 6;
  static const double _chipHorizontalPadding = 20; // 10 left + 10 right
  static const double _chipVerticalPadding = 10; // 5 top + 5 bottom
  static const double _chipBorderWidth = 2; // 1 left + 1 right / 1 top + 1 bottom
  static const int _maxCollapsedRows = 2;
  static const double _pi = 3.1415926535897932;

  bool _expanded = false;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    reverseDuration: const Duration(milliseconds: 220),
    value: 0.0,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: KomaEasing.emphasizedDecelerate,
    // CurvedAnimation evaluates reverseCurve on the descending 1 -> 0 value,
    // so easeInCubic starts promptly and decelerates softly back to 2 rows.
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_handleStatus);
  }

  void _handleStatus(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed ||
        status == AnimationStatus.completed) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  static bool _sameGenres(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant _MetaChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameGenres(oldWidget.manga.genres, widget.manga.genres)) {
      _expanded = false;
      _controller.value = 0.0;
    }
  }

  void _toggleExpanded() {
    final next = !_expanded;
    setState(() => _expanded = next);
    if (KomaMotion.reducedOf(context)) {
      _controller.value = next ? 1.0 : 0.0;
      return;
    }
    if (next) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  ({double width, double height}) _measureChip(
    String text,
    TextStyle style,
    TextDirection direction,
    TextScaler scaler, {
    double extraWidth = 0,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    return (
      width: tp.width + _chipHorizontalPadding + _chipBorderWidth + extraWidth,
      height: tp.height + _chipVerticalPadding + _chipBorderWidth,
    );
  }

  static int _countRows(List<double> widths, double maxWidth) {
    if (widths.isEmpty || maxWidth <= 0) return 1;
    var rows = 1;
    var rowWidth = 0.0;
    for (final w in widths) {
      final needed = rowWidth == 0 ? w : _spacing + w;
      if (rowWidth > 0 && rowWidth + needed > maxWidth) {
        rows++;
        rowWidth = w;
      } else {
        rowWidth += needed;
      }
    }
    return rows;
  }

  /// Computes how many genre chips fit cleanly within [_maxCollapsedRows] rows
  /// while leaving room on row 2 for the `[More]` chip whenever any genres
  /// would spill onto row 3+, along with exact collapsed/expanded heights for
  /// continuous clipping during transitions.
  ({int visibleCount, double collapsedHeight, double expandedHeight})
      _layoutMetrics({
    required List<String> genres,
    required double maxWidth,
    required TextStyle labelStyle,
    required TextDirection direction,
    required TextScaler scaler,
  }) {
    if (genres.isEmpty || maxWidth <= 0) {
      return (visibleCount: genres.length, collapsedHeight: 0, expandedHeight: 0);
    }
    final measured = [
      for (final g in genres) _measureChip(g, labelStyle, direction, scaler),
    ];
    final widths = [for (final m in measured) m.width];
    final rowHeight = measured.first.height;

    final naturalRows = _countRows(widths, maxWidth);
    if (naturalRows <= _maxCollapsedRows) {
      final h = naturalRows * rowHeight + (naturalRows - 1) * _runSpacing;
      return (visibleCount: genres.length, collapsedHeight: h, expandedHeight: h);
    }

    // Reserve space for the "More" / "Less" chip (label + small chevron) at
    // the end of row 2 so the collapsed wrap never exceeds 2 rows.
    final moreWidth = _measureChip(
      'More',
      labelStyle.copyWith(fontWeight: FontWeight.w600),
      direction,
      scaler,
      extraWidth: 20,
    ).width;
    final lessWidth = _measureChip(
      'Less',
      labelStyle.copyWith(fontWeight: FontWeight.w600),
      direction,
      scaler,
      extraWidth: 20,
    ).width;

    var row = 1;
    var rowWidth = 0.0;
    var visible = 0;
    for (var i = 0; i < widths.length; i++) {
      final w = widths[i];
      if (row == 1) {
        final needed = rowWidth == 0 ? w : _spacing + w;
        if (rowWidth > 0 && rowWidth + needed > maxWidth) {
          row = 2;
          rowWidth = 0.0;
        } else {
          rowWidth += needed;
          visible++;
          continue;
        }
      }
      // On row 2: this chip can stay only if the "More" chip still fits beside it.
      final neededWithMore = rowWidth == 0
          ? w + _spacing + moreWidth
          : _spacing + w + _spacing + moreWidth;
      if (rowWidth + neededWithMore <= maxWidth) {
        rowWidth += (rowWidth == 0 ? w : _spacing + w);
        visible++;
      } else {
        break;
      }
    }
    final clampedVisible = visible.clamp(1, genres.length - 1);
    final collapsedRows = _countRows(
      [...widths.take(clampedVisible), moreWidth],
      maxWidth,
    );
    final expandedRows = _countRows([...widths, lessWidth], maxWidth);
    return (
      visibleCount: clampedVisible,
      collapsedHeight:
          collapsedRows * rowHeight + (collapsedRows - 1) * _runSpacing,
      expandedHeight:
          expandedRows * rowHeight + (expandedRows - 1) * _runSpacing,
    );
  }

  Widget _buildGenreChip(BuildContext context, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: context.komaColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: context.komaHairline(
            Colors.white.withValues(alpha: 0.06),
          ),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: context.komaText.label.copyWith(
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildAnimatedExtraChip(
    BuildContext context, {
    required String label,
    required int extraIndex,
    required int extraCount,
  }) {
    final chip = _buildGenreChip(context, label);
    if (_controller.isCompleted) return chip;

    // Tight capped stagger (<= 30% of the 300ms window = 90ms) so newly
    // revealed chips cascade smoothly without feeling sluggish.
    final maxStart = extraCount <= 1 ? 0.0 : 0.30;
    final start = extraCount <= 1
        ? 0.0
        : (extraIndex / (extraCount - 1)) * maxStart;
    final end = (start + 0.65).clamp(start + 0.2, 1.0);

    return AnimatedBuilder(
      animation: _controller,
      child: chip,
      builder: (context, child) {
        final raw = ((_controller.value - start) / (end - start)).clamp(0.0, 1.0);
        final eased = _expanded
            ? KomaEasing.emphasizedDecelerate.transform(raw)
            : Curves.easeInCubic.transform(raw);
        final scale = ui.lerpDouble(0.92, 1.0, eased)!;
        final dy = ui.lerpDouble(4.0, 0.0, eased)!;
        return Opacity(
          opacity: eased,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
    );
  }

  Widget _buildToggleChip(BuildContext context) {
    final colors = context.komaColors;
    final reduced = KomaMotion.reducedOf(context);
    final labelText = _expanded ? 'Less' : 'More';
    return Semantics(
      button: true,
      expanded: _expanded,
      label: _expanded ? 'Show fewer genres' : 'Show more genres',
      child: PressableScale(
        pressedScale: 0.94,
        onTap: _toggleExpanded,
        child: Material(
          key: Key(
            _expanded ? 'detail_genre_less_chip' : 'detail_genre_more_chip',
          ),
          color: colors.primary.withValues(alpha: 0.14),
          shape: StadiumBorder(
            side: BorderSide(
              color: colors.primary.withValues(alpha: 0.32),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSize(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: KomaEasing.standard,
                  alignment: Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    switchInCurve: KomaEasing.emphasizedDecelerate,
                    switchOutCurve: KomaEasing.emphasizedAccelerate,
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        ...previousChildren,
                        ?currentChild,
                      ],
                    ),
                    transitionBuilder: (child, animation) {
                      final isIncoming =
                          child.key == ValueKey<bool>(_expanded);
                      final beginY = _expanded
                          ? (isIncoming ? 0.25 : -0.25)
                          : (isIncoming ? -0.25 : 0.25);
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
                      labelText,
                      key: ValueKey<bool>(_expanded),
                      maxLines: 1,
                      softWrap: false,
                      style: context.komaText.label.copyWith(
                        color: colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                AnimatedBuilder(
                  animation: _progress,
                  builder: (context, child) => Transform.rotate(
                    angle: _pi * _progress.value,
                    alignment: Alignment.center,
                    child: child,
                  ),
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 14,
                    color: colors.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final genres = widget.manga.genres;
    if (genres.isEmpty) return const SizedBox.shrink();
    final labelStyle = context.komaText.label.copyWith(
      fontWeight: FontWeight.w500,
    );
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final metrics = _layoutMetrics(
            genres: genres,
            maxWidth: constraints.maxWidth,
            labelStyle: labelStyle,
            direction: direction,
            scaler: scaler,
          );
          final collapsedCount = metrics.visibleCount;
          final hasOverflow = collapsedCount < genres.length;
          // Keep extra chips mounted during the collapse animation so they
          // fade & tuck smoothly while the container height glides down to
          // 2 rows instead of snapping out into empty space.
          final showExtras =
              hasOverflow && (_expanded || !_controller.isDismissed);
          final extraCount = genres.length - collapsedCount;
          final collapsedFactor = (metrics.expandedHeight > 0)
              ? (metrics.collapsedHeight / metrics.expandedHeight)
                  .clamp(0.0, 1.0)
              : 1.0;

          final wrap = Wrap(
            key: const ValueKey('detail_genre_chips'),
            spacing: _spacing,
            runSpacing: _runSpacing,
            children: [
              for (var i = 0; i < (hasOverflow ? collapsedCount : genres.length); i++)
                _buildGenreChip(context, genres[i]),
              if (showExtras)
                for (var i = 0; i < extraCount; i++)
                  _buildAnimatedExtraChip(
                    context,
                    label: genres[collapsedCount + i],
                    extraIndex: i,
                    extraCount: extraCount,
                  ),
              if (hasOverflow) _buildToggleChip(context),
            ],
          );

          if (!hasOverflow || !showExtras || _controller.isCompleted) {
            return wrap;
          }

          return AnimatedBuilder(
            animation: _progress,
            child: wrap,
            builder: (context, child) {
              final t = _progress.value;
              final factor = ui
                  .lerpDouble(collapsedFactor, 1.0, t)!
                  .clamp(0.0, 1.0);
              final clipped = ClipRect(
                clipBehavior: Clip.hardEdge,
                child: Align(
                  alignment: Alignment.topLeft,
                  heightFactor: factor,
                  child: child,
                ),
              );
              if (t >= 0.999) return clipped;
              final fadeAlpha = Curves.easeOut.transform(t);
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) {
                  const fade = 18.0;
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
                child: clipped,
              );
            },
          );
        },
      ),
    );
  }
}

class _BookmarkButton extends StatelessWidget {
  /// Legacy Manga-mode identity (Jikan record or Saved fallback).
  const _BookmarkButton.mangaMode({required this.manga})
      : bookmarkKey = null,
        sourceId = null,
        sourceKey = null,
        entryTitle = null,
        entryCoverUrl = null,
        malId = null;

  /// Source-entry identity: toggles under the active source's scoped key.
  const _BookmarkButton.entryMode({
    required this.bookmarkKey,
    required this.sourceId,
    required this.sourceKey,
    required this.entryTitle,
    required this.entryCoverUrl,
    required this.malId,
  })  : manga = null;

  final Manga? manga;
  final String? bookmarkKey;
  final String? sourceId;
  final String? sourceKey;
  final String? entryTitle;
  final String? entryCoverUrl;
  final int? malId;

  @override
  Widget build(BuildContext context) {
    final saved = context.select<BookmarkProvider, bool>(
      (b) => manga != null
          ? b.isBookmarked(malId: manga!.id)
          : b.isBookmarkedKey(bookmarkKey!),
    );

    return PressableScale(
      onTap: () async {
        unawaited(HapticFeedback.mediumImpact());
        final bookmarks = context.read<BookmarkProvider>();
        if (!saved) {
          final currentKey = bookmarkKey ?? 'mal${manga!.id}';
          final currentTitle = entryTitle ?? manga!.title;
          final duplicates = findDuplicateLibraryTitles(
            bookmarks.all,
            title: currentTitle,
            excludeKey: currentKey,
          );
          if (duplicates.isNotEmpty) {
            final existing = duplicates.first;
            final action = await showKomaGlassDialog<String>(
              context: context,
              title: 'Already in your library?',
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '"${existing.title}" is already saved from ${existing.sourceId.isEmpty ? 'another source' : existing.sourceId}.',
                    style: context.komaText.body,
                  ),
                  if (existing.completedChapterIds.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${existing.completedChapterIds.length} chapters read',
                      style: context.komaText.bodySmall,
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, 'open'),
                  child: const Text('Open existing'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, 'migrate'),
                  child: const Text('Migrate'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, 'add'),
                  child: const Text('Add anyway'),
                ),
              ],
            );
            if (!context.mounted || action == null) return;
            if (action == 'open') {
              await Navigator.of(context).pushNamed(
                '/detail',
                arguments: DetailArgs(
                  entry: SourceEntry(
                    sourceId: existing.sourceId,
                    key: existing.sourceKey,
                    title: existing.title,
                    coverUrl: existing.coverUrl,
                  ),
                ),
              );
              return;
            }
            if (action == 'migrate') {
              await showMigrationSheet(
                context: context,
                items: [
                  MigrationTargetItem(
                    originEntry: SourceEntry(
                      sourceId: existing.sourceId,
                      key: existing.sourceKey,
                      title: existing.title,
                      coverUrl: existing.coverUrl,
                    ),
                    originBookmark: existing,
                  ),
                ],
              );
              return;
            }
          }
        }
        try {
          if (manga != null) {
            await bookmarks.toggle(manga!);
          } else {
            // Awaited so a fast second tap lands after the optimistic flip
            // instead of racing the same stale snapshot.
            await bookmarks.toggleEntry(
              key: bookmarkKey!,
              sourceId: sourceId!,
              sourceKey: sourceKey!,
              title: entryTitle!,
              coverUrl: entryCoverUrl!,
              malId: malId ?? 0,
            );
          }
          if (!context.mounted) return;
          showKomaToast(
            context,
            message: saved ? 'Removed from your library' : 'Saved to your library',
            icon: saved ? Icons.bookmark_remove_rounded : Icons.bookmark_added_rounded,
          );
        } catch (_) {
          if (!context.mounted) return;
          // Surface sync failures instead of failing silently (e.g. rules
          // not deployed yet).
          showKomaToast(
            context,
            message: 'Could not update saved titles - check your connection',
            icon: Icons.error_outline_rounded,
            isError: true,
          );
        }
      },
      child: Tooltip(
        message: saved ? 'Remove from library' : 'Save to library',
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.85, end: 1),
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutBack,
              builder: (_, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: Icon(
                saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                size: 22,
                color: Theme.of(context).brightness == Brightness.dark
                    ? Colors.white
                    : context.komaColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hardware-accelerated frosted glass backdrop rendering the manga cover
/// blurred behind the header area, smoothly dissolving into the page background.
class _GlassCoverBackdrop extends StatelessWidget {
  const _GlassCoverBackdrop({
    required this.coverUrl,
    required this.height,
    this.nativeSourceId,
  });

  final String coverUrl;
  final double height;
  final String? nativeSourceId;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    if (coverUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return RepaintBoundary(
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Scaled and blurred cover image decoded small so the GPU blur
            // pass stays cheap on every MangaDetailScreen open.
            ClipRect(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Transform.scale(
                  scale: 1.15,
                  child: CoverImage(
                    url: coverUrl,
                    nativeSourceId: nativeSourceId,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: height,
                    memCacheWidth: 48,
                    borderRadius: 0,
                  ),
                ),
              ),
            ),
            // Frosted tint scrim with smooth bottom dissolve; stronger wash in
            // Light mode so dark cover art stays legible behind dark ink.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: Theme.of(context).brightness == Brightness.light
                      ? [
                          colors.background.withValues(alpha: 0.58),
                          colors.background.withValues(alpha: 0.86),
                          colors.background,
                        ]
                      : [
                          colors.background.withValues(alpha: 0.32),
                          colors.background.withValues(alpha: 0.74),
                          colors.background,
                        ],
                  stops: const [0.0, 0.65, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
