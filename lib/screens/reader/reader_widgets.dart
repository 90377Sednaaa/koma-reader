part of 'reader_screen.dart';

/// Reports the rendered height of a vertical strip tile.
///
/// The vertical layout maps scroll offsets onto page indexes, so it needs
/// the REAL tile heights: a page is as tall as its image, and a fixed
/// estimate drifts away from the truth the further the reader scrolls -
/// which is what kept the end-of-strip trigger (and therefore the next
/// chapter) out of reach.
///
/// [CachedNetworkImage] swaps its 400px placeholder for the decoded image
/// inside its OWN subtree. That resize never rebuilds this widget, so a
/// post-frame-only measurement kept the placeholder height forever. Watching
/// layout-size notifications catches every change without forcing a rebuild.
@visibleForTesting
class ReaderVerticalTile extends StatefulWidget {
  const ReaderVerticalTile({
    super.key,
    required this.onHeight,
    required this.child,
  });

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<ReaderVerticalTile> createState() => _ReaderVerticalTileState();
}

class _ReaderVerticalTileState extends State<ReaderVerticalTile> {
  double _reported = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
  }

  @override
  void didUpdateWidget(covariant ReaderVerticalTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The reader clears its measured-heights list on a chapter boundary. A
    // recycled element would otherwise keep its cached _reported value and
    // never write the new chapter's heights back, so force a fresh report.
    _reported = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
  }

  void _report() {
    if (!mounted) return;
    final height = context.size?.height ?? 0;
    if (height <= 0 || height == _reported) return;
    _reported = height;
    widget.onHeight(height);
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        // This notification is dispatched DURING layout, so no rebuild may
        // be triggered here. Schedule only the measurement: writing the
        // height touches a plain list, never state.
        WidgetsBinding.instance.addPostFrameCallback((_) => _report());
        return true;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}

/// Registers a mounted vertical `ListView` item's [BuildContext] by its
/// `rawIndex` so the reader can inspect real laid-out viewport bounds instead
/// of guessing the active page from cumulative estimated heights.
class _VerticalSlotTracker extends StatefulWidget {
  const _VerticalSlotTracker({
    required this.rawIndex,
    required this.onMount,
    required this.onUnmount,
    required this.child,
  });

  final int rawIndex;
  final void Function(int rawIndex, BuildContext context) onMount;
  final void Function(int rawIndex, BuildContext context) onUnmount;
  final Widget child;

  @override
  State<_VerticalSlotTracker> createState() => _VerticalSlotTrackerState();
}

class _VerticalSlotTrackerState extends State<_VerticalSlotTracker> {
  @override
  void initState() {
    super.initState();
    widget.onMount(widget.rawIndex, context);
  }

  @override
  void didUpdateWidget(covariant _VerticalSlotTracker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawIndex != widget.rawIndex) {
      widget.onUnmount(oldWidget.rawIndex, context);
      widget.onMount(widget.rawIndex, context);
    }
  }

  @override
  void dispose() {
    widget.onUnmount(widget.rawIndex, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    super.key,
    this.icon,
    required this.onTap,
    this.child,
    this.semanticLabel,
  }) : assert(icon != null || child != null,
            'Provide either an icon or a custom child.');

  final IconData? icon;
  final VoidCallback onTap;
  final Widget? child;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Colors.white.withValues(alpha: 0.14),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: child ?? Icon(icon, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
    if (semanticLabel == null || semanticLabel!.isEmpty) return button;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Tooltip(
        message: semanticLabel!,
        child: button,
      ),
    );
  }
}

/// Slim, non-blocking feedback for an uncached chapter switch.
///
/// A full-screen loader would blank the page the reader is still looking at,
/// and a spinner drawn on the page being swiped into competes with the page
/// turn, so the feedback lives in a small floating pill instead. The pill is
/// wrapped in [IgnorePointer] by the caller: canvas taps must still reach the
/// reader's full-screen tap catcher.
class ReaderChapterLoadingBanner extends StatelessWidget {
  const ReaderChapterLoadingBanner({
    super.key,
    required this.chapterLabel,
    this.slow = false,
  });

  final String chapterLabel;
  final bool slow;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('reader_chapter_loading_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KomaCircularProgressIndicator(
            size: 18,
            strokeWidth: 2.2,
            color: context.komaColors.primary,
            wavy: false,
          ),
          const SizedBox(width: 10),
          Text(
            slow
                ? 'Still loading $chapterLabel…'
                : 'Loading $chapterLabel…',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReaderError extends StatelessWidget {
  // Non-const on purpose: the initializer defaults a fresh GlobalKey.
  // ignore: prefer_const_constructors_in_immutables
  _ReaderError({
    this.title,
    required this.message,
    this.onOpenSeriesPage,
    this.onBack,
    GlobalKey? seriesLinkKey,
    GlobalKey? backButtonKey,
  })  : seriesLinkKey = seriesLinkKey ?? GlobalKey(),
        backButtonKey = backButtonKey ?? GlobalKey();

  final String? title;
  final String message;

  /// Non-null when the active source can build a series page - the error
  /// screen then offers the WebView escape hatch under the retry button.
  final VoidCallback? onOpenSeriesPage;
  final VoidCallback? onBack;
  final GlobalKey seriesLinkKey;
  final GlobalKey backButtonKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final lowerMessage = message.toLowerCase();
    final isCloudflare = message.contains('403') ||
        lowerMessage.contains('cloudflare') ||
        lowerMessage.contains('turnstile') ||
        lowerMessage.contains('challenge');

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (KomaExpressions.enabled(context)) ...[
              Image.asset(
                'assets/stickers/disconnected.webp',
                width: 124,
                height: 124,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 16),
            ],
            if (title != null && title!.isNotEmpty) ...[
              Text(
                title!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 6),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _readerMuted,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(height: 22),
            // Tap handling lives in the reader's tap catcher (a body-level
            // button can never win the gesture arena under it) - all three
            // action buttons share one consistent geometry, width, and height.
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ReaderErrorButton(
                    key: const ValueKey('reader_error_retry_button'),
                    icon: Icons.refresh_rounded,
                    label: 'Retry',
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                  ),
                  if (onBack != null) ...[
                    const SizedBox(height: 10),
                    KeyedSubtree(
                      key: backButtonKey,
                      child: _ReaderErrorButton(
                        key: const ValueKey('reader_error_back_button'),
                        icon: Icons.arrow_back_rounded,
                        label: 'Back to Details',
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        foregroundColor: Colors.white,
                        borderColor: Colors.white12,
                      ),
                    ),
                  ],
                  if (onOpenSeriesPage != null) ...[
                    const SizedBox(height: 10),
                    // Catcher-routed like the other buttons; the key exposes its bounds.
                    KeyedSubtree(
                      key: seriesLinkKey,
                      child: isCloudflare
                          ? _ReaderErrorButton(
                              key: const ValueKey('reader_error_series_button'),
                              icon: Icons.shield_outlined,
                              label: 'Cloudflare Challenge — Solve in WebView',
                              backgroundColor:
                                  const Color(0xFFF38020).withValues(alpha: 0.14),
                              foregroundColor: const Color(0xFFF38020),
                              borderColor:
                                  const Color(0xFFF38020).withValues(alpha: 0.45),
                            )
                          : _ReaderErrorButton(
                              key: const ValueKey('reader_error_series_button'),
                              icon: Icons.open_in_browser_rounded,
                              label: 'Open series page',
                              backgroundColor:
                                  Colors.white.withValues(alpha: 0.08),
                              foregroundColor: Colors.white,
                              borderColor: Colors.white12,
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReaderErrorButton extends StatelessWidget {
  const _ReaderErrorButton({
    super.key,
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.borderColor,
  });

  final IconData icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
        border: borderColor != null ? Border.all(color: borderColor!) : null,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: foregroundColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: foregroundColor,
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _ChapterSheetList extends StatefulWidget {
  const _ChapterSheetList({
    required this.chapters,
    required this.currentIndex,
    required this.onSelect,
    this.completedChapterIds = const <String>{},
  });

  final List<Chapter> chapters;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  /// Ids the reader has already finished, from the bookmark row that backs
  /// this session. A chapter in here renders a check instead of the unread
  /// book glyph.
  final Set<String> completedChapterIds;

  @override
  State<_ChapterSheetList> createState() => _ChapterSheetListState();
}

class _ChapterSheetListState extends State<_ChapterSheetList> {
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    final safeIndex = widget.currentIndex.clamp(
      0,
      widget.chapters.isNotEmpty ? widget.chapters.length - 1 : 0,
    );
    // Dense ListTile in Container with vertical margin: 3 is ~54px tall.
    // Offset by safeIndex * 54.0 - 100.0 to place the active chapter comfortably into view.
    final offset = (safeIndex * 54.0 - 100.0).clamp(0.0, double.infinity);
    _scrollController = ScrollController(initialScrollOffset: offset);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const rowExtent = 54.0;
        final cap = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 420.0;
        final height = math.min(
          widget.chapters.length * rowExtent + 16.0,
          cap,
        );
        return SizedBox(
          height: height,
          child: ListView.builder(
            controller: _scrollController,
            itemExtent: rowExtent,
            padding: const EdgeInsets.only(bottom: 12),
            itemCount: widget.chapters.length,
            itemBuilder: (context, i) {
              final chapter = widget.chapters[i];
              final current = i == widget.currentIndex;
              // "Read" means finished, not started: the position row already
              // shows where the reader is, so the check answers the other
              // question - which chapters are behind them. The current
              // chapter keeps the play arrow even when completed, because
              // "you are here" outranks "you have been here".
              final read =
                  !current && widget.completedChapterIds.contains(chapter.id);
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                decoration: current
                    ? BoxDecoration(
                        color: context.komaColors.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: context.komaColors.primary.withValues(alpha: 0.35),
                        ),
                      )
                    : null,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  child: ListTile(
                    dense: true,
                    leading: Icon(
                      current
                          ? Icons.play_arrow_rounded
                          : read
                              ? Icons.check_rounded
                              : Icons.menu_book_rounded,
                      size: 19,
                      color: current
                          ? context.komaColors.primary
                          : context.komaColors.textMuted,
                    ),
                    title: Text(
                      chapter.label +
                          (chapter.title?.trim().isNotEmpty == true
                              ? ' - ${chapter.title}'
                              : ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.bodySmallStrong.copyWith(
                        fontWeight: current ? FontWeight.w800 : FontWeight.w500,
                        color: current
                            ? context.komaColors.primary
                            : read
                                ? context.komaColors.textMuted
                                : context.komaColors.textPrimary,
                      ),
                    ),
                    onTap: () => widget.onSelect(i),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Thirds of the screen for the opt-in tap-edge page turning.
