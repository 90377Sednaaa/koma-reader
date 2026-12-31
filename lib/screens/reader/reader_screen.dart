import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../models/bookmark.dart';
import '../../models/chapter.dart';
import '../../models/chapter_view_options.dart';
import '../../models/manga.dart';
import '../../models/reader_mode.dart';
import '../../models/reader_page_turn_feel.dart';
import '../../models/reader_color_filter.dart';
import '../../models/reader_double_tap_zoom_speed.dart';
import '../../models/reader_scale_type.dart';
import '../../models/reader_spread_mode.dart';
import '../../models/reader_background_color.dart';
import '../../models/reader_tap_zone_layout.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/theme_provider.dart';
import '../../services/chapter_prewarm_service.dart';
import '../../services/chapter_source.dart';
import '../../services/chapter_store.dart';
import '../../services/chapter_view_preferences.dart';
import '../../services/connectivity_monitor.dart';
import '../../services/download_cache_manager.dart';
import '../../services/download_cleanup_prefs.dart';
import '../../services/download_service.dart';
import '../../services/download_store.dart';
import '../../services/koma_expressions.dart';
import '../../services/koma_image_caches.dart';
import '../../services/local_source.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/reader_prefetch.dart';
import '../../services/reader_prefs_store.dart';
import '../../services/reading_history_store.dart';
import '../../services/volume_key_channel.dart';
import '../../theme/app_theme.dart';
import '../../theme/cover_theme_service.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/marquee_text.dart';
import '../../widgets/reader_mode_icon.dart';
import '../../services/mihon/cloudflare_clearance.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_native_image_provider.dart';
import '../../services/mihon/mihon_page_list_cache.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../detail/series_webview_screen.dart';
import 'edge_slots.dart';
import 'edge_transition.dart';
import 'manga_page_canvas.dart';
import 'manga_page_controller.dart';
import 'manga_paged_viewer.dart';
import 'mihon_slider.dart';
import 'reader_hud_pill.dart';
import 'reader_image_decode.dart';
import 'reader_page_image.dart';
import 'reader_prefetch_queue.dart';
import 'reader_settings_sheet.dart';
import 'reader_tap_zone_overlay.dart';
import 'stacked_page_provider.dart';
import 'tall_strip_splitter.dart';
import '../../widgets/glass/glass.dart';
import 'reader_page_exporter.dart';

part 'reader_sheets.dart';
part 'reader_widgets.dart';

/// Fixed on-canvas tone for the reader chrome (top bar, counter, error
/// tiles) - the reader stays a pinned-dark environment in every theme.
const Color _readerMuted = readerMuted;

/// Fullscreen page reader backed by any [ChapterSource].
///
/// Supports LTR / RTL / vertical-scroll modes, preloads neighbouring
/// chapters so transitions never stall, and persists reading position
/// through [BookmarkProvider] for every title.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    this.manga,
    this.source,
    this.entry,
    this.initialChapters,
    this.allChapters,
    this.initialChapterIndex,
    this.initialChapterId,
    this.resumePage = 0,
    this.hiddenOrigins,
    this.downloadedOnly,
    this.pageCacheManager,
    this.chapterStore,
  }) : assert(
          (manga != null) || (source != null && entry != null),
          'Provide either a manga or an explicit source + entry.',
        );

  /// Pre-resolved chapters list (e.g. from Title Details).
  final List<Chapter>? initialChapters;

  /// Full unfiltered chapter list from the source, when [initialChapters] was
  /// pre-filtered. Used so saved progress keeps the canonical source index.
  final List<Chapter>? allChapters;

  /// Optional title metadata when opened from a legacy manga reference.
  final Manga? manga;

  /// Explicit source to read from (unified-search results).
  final ChapterSource? source;

  /// The series within [source] to read.
  final SourceEntry? entry;

  /// Open directly at a specific chapter (chapters list / continue-reading).
  /// Null means "no explicit chapter" - resolve from the saved bookmark;
  /// any non-null value (including 0) is an explicit deep link that always
  /// wins over resume resolution.
  final int? initialChapterIndex;

  /// Optional explicit chapter ID to open directly (e.g. from the per-chapter
  /// Updates feed) even when the full chapter list has not been fetched yet.
  final String? initialChapterId;

  /// Logical page inside that chapter to land on.
  final int resumePage;

  /// Active release-origin exclusions from Chapter View. When null, the reader
  /// adopts the title's saved default from [ChapterViewPreferencesStore].
  final Set<String>? hiddenOrigins;

  /// Whether reading should restrict navigation to downloaded chapters only.
  /// When null, adopts the title's saved default from [ChapterViewPreferencesStore].
  final bool? downloadedOnly;

  /// Download manager for chapter page images (retry + eviction ride the
  /// same manager). Null uses the package default; tests inject a stub.
  final BaseCacheManager? pageCacheManager;

  /// Optional per-chapter SQLite store used for instant cold opens before the
  /// background chapter-list refresh finishes. Defaults to [ChapterStore].
  final ChapterStore? chapterStore;

  @override
  State<ReaderScreen> createState() => ReaderScreenState();
}

class ReaderScreenState extends State<ReaderScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const _modePrefKey = 'reader_mode';

  late final ChapterSource _source = widget.source ?? LocalSource();
  late final ChapterStore _chapterStore = widget.chapterStore ?? ChapterStore();

  /// keepPage:false - a stale restored position must never win over our
  /// explicit chapter-start jumps.
  PageController _pageController =
      PageController(initialPage: 1, keepPage: false);
  ScrollController _verticalController = ScrollController();
  int _chapterMountGen = 0;
  bool _dependenciesReady = false;
  int? _pendingVerticalInitialRaw;

  /// Raw chain index the current chapter mount is landing the strip on.
  ///
  /// A mount builds a brand-new [ScrollController] whose `initialScrollOffset`
  /// is applied before the sliver has any content dimensions, so Flutter
  /// clamps it to `[0, 0]` and the strip came to rest on the backward slot
  /// ("START OF BOOK") - or, once the estimate overshot, at the very bottom,
  /// on the trailing FINISHED tile. The jump is therefore re-applied over the
  /// next few frames until it sticks (see [_anchorVerticalLanding]).
  int? _verticalLandingRaw;

  /// Raw chain index the current chapter mount opened on, kept until the user
  /// actually scrolls/moves the strip ([_verticalUserScrolledSinceMount]).
  ///
  /// Disk-decoded images and post-transition immersive-mode viewport resizes
  /// can shift layout extents AFTER Frame 1's initial landing already cleared
  /// [_verticalLandingRaw]. Keeping the mount anchor lets [_onVerticalScroll]
  /// re-anchor cleanly instead of leaving the user on START OF BOOK, FINISHED,
  /// or NO MORE CHAPTERS.
  int? _verticalMountAnchorRaw;

  /// Resolves once local reading mode + display preferences have loaded from
  /// SharedPreferences so [_loadChapters] never mounts Frame 1 synchronously
  /// inside `initState()` before the saved reading mode is known.
  late final Future<void> _initialPrefsFuture;

  /// True while a chapter mount is still anchoring the strip. Tile dispatch is
  /// suppressed until the jump lands: the transient geometry of a half-laid-out
  /// list reads as `atEnd`, and that used to be recorded as "the reader
  /// finished this chapter".
  bool _verticalLandingPending = false;
  int _verticalLandingAttempts = 0;

  /// True once the reader has scrolled the vertical strip by hand since the
  /// current chapter was mounted.
  ///
  /// Reaching `maxScrollExtent` means two very different things: the reader
  /// pulled the strip to its end, or a mount jump was clamped there because
  /// the geometry was still estimated. Only the first may be dispatched as
  /// the trailing FINISHED tile - a clamp is not a reading position, and
  /// recording it marks the chapter read and parks the strip on the panel.
  bool _verticalUserScrolledSinceMount = false;

  void _replacePageController(int initialPage) {
    final old = _pageController;
    _pageController = PageController(
      initialPage: initialPage,
      keepPage: false,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _replaceVerticalController(double initialScrollOffset) {
    final old = _verticalController;
    _verticalController = ScrollController(
      initialScrollOffset: initialScrollOffset,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  List<Chapter>? _chapters;
  List<Chapter>? _allChapters;
  Set<String> _hiddenOrigins = const <String>{};
  bool _downloadedOnly = false;
  String? _initialTargetChapterId;
  String? _error;
  String? _errorTitle;
  bool _errorIsOffline = false;

  int _chapterIndex = 0;
  int _baseChapterIndex = 0;

  /// Head image url of every logical page, in reading order.
  ///
  /// A page is normally one image, but some sources upload a page as
  /// several stacked chunks. [_pageChunks] holds the full chunk list of every page; this
  /// list holds its first (head) chunk, so the page count, the page counter
  /// and the progress all speak in LOGICAL pages.
  List<String> _pages = const [];

  /// The image chunks of every logical page, stacked top to bottom.
  List<List<String>> _pageChunks = const [];

  /// Rendered height of every vertical page tile, indexed by page. Zero
  /// means "not measured yet" - the layout falls back to the chapter's
  /// typical page height until the tile has been laid out.
  final List<double> _verticalPageHeights = [];

  /// Measured heights keyed by `(chapterIndex, pageIndex)` so multi-chapter
  /// vertical chains keep accurate geometry across chapter boundaries.
  final Map<(int, int), double> _verticalChainHeights = {};

  bool _loadingPages = false;
  String? _pageError;
  String? _pageErrorTitle;
  bool _pageErrorIsOffline = false;

  /// Non-null while an uncached chapter's page list is in flight. The chapter
  /// being left stays on screen (Mihon keeps position stable) and a slim
  /// banner names the chapter being opened, so a slow source never reads as
  /// a frozen reader.
  String? _loadingChapterLabel;
  bool _chapterLoadSlow = false;
  Timer? _chapterLoadSlowTimer;

  /// Bumped on every [_openChapter] so a late response from a superseded
  /// chapter can never replace the one the reader moved on to.
  int _openGeneration = 0;

  /// Reader-level bound on a page-list request. Sources have their own
  /// transport timeouts (20s HTTP / 15s native), but a stalled channel would
  /// otherwise leave the loading banner up forever with no retry affordance.
  static const Duration _pageListTimeout = Duration(seconds: 25);

  /// Logical page within [_pages] (independent of display order).
  int _pageIndex = 0;
  late final ValueNotifier<int> _pageNotifier = ValueNotifier<int>(_pageIndex);
  bool _resumeAttempted = false;

  /// The chapter whose pages are still on screen while a chapter open is in
  /// flight.
  ///
  /// [_openChapter] moves [_chapterIndex] to the destination before the page
  /// list arrives, but [_pages] (and [_pageIndex]) still describe the chapter
  /// being left. Any progress write that lands in that window - the idle
  /// flush, a lifecycle pause - would store the outgoing page against the
  /// incoming chapter and, if that page happened to be the last one, mark a
  /// chapter nobody read as finished. Writes fall back to this snapshot until
  /// [_applyPages] installs the new pages.
  ({int chapterIndex, int pageIndex, int totalPages})? _onScreenSnapshot;

  /// True while a swipe-driven chapter transition is in flight.
  bool _switchingChapter = false;

  /// True while the reading mode is being switched. A rebuilt pager reports
  /// a transient display index, and the slots must stay passive until the
  /// switch has landed - otherwise a trigger slot would fire a chapter
  /// switch out of nowhere.
  bool _switchingMode = false;

  /// Whole-strip zoom for the vertical reader.
  ///
  /// Mihon's webtoon mode zooms the STRIP, not a single panel: the whole
  /// column of pages scales together. Zooming one tile at a time (the old
  /// per-tile InteractiveViewer) magnified a single panel and left the rest
  /// of the strip at 1x - which is why the pinch felt broken.
  double _verticalZoom = 1.0;
  Offset _verticalOffset = Offset.zero;
  Offset _pinchStartOffset = Offset.zero;
  Offset? _lastPanPos;
  final ValueNotifier<Matrix4> _verticalMatrixNotifier =
      ValueNotifier<Matrix4>(Matrix4.identity());
  AnimationController? _verticalZoomAnim;

  /// While the strip is zoomed the underlying ListView must stop scrolling:
  /// the raw Listener does not join the gesture arena, so without this the
  /// list AND the zoom matrix both moved on the same drag (double motion).
  final ValueNotifier<bool> _verticalZoomActive =
      ValueNotifier<bool>(false);

  /// Smoothed one-finger pan velocity, used to glide the zoomed strip after
  /// the finger lifts. Without it a zoomed swipe stopped dead like the
  /// paged reader used to.
  Offset _verticalPanVelocity = Offset.zero;
  Duration? _verticalPanStamp;
  AnimationController? _verticalFlingAnim;

  /// The fingers of a pinch, in viewport coordinates.
  final Map<int, Offset> _pinchPointers = {};
  double _pinchStartDistance = 0;
  double _pinchStartZoom = 1;

  /// Position captured on `onDoubleTapDown` so `onDoubleTap` zooms into the
  /// exact spot the user tapped.
  Offset? _pendingDoubleTapPosition;

  /// Suppresses a stale Tap #1 `onTapUp` emitted by Flutter's gesture arena
  /// when a user transitions Tap #2 into a one-handed double-tap-and-drag zoom.
  DateTime? _suppressCanvasTapUntil;

  /// Raw pointer tracking over the reader canvas so aborted swipes, diagonal
  /// micro-drags, pinch-zooms, and active scrolls never slip past Flutter's
  /// 18dp touch slop and accidentally reveal the top/bottom bars.
  final Set<int> _canvasActivePointers = {};
  int? _canvasPrimaryPointer;
  Offset? _canvasPointerDownPos;
  double _canvasPointerMaxDrift = 0.0;
  bool _canvasPointerMultiTouch = false;
  bool _canvasPointerHadScroll = false;

  final Map<(int, int, int), MangaPageController> _pagedControllers = {};
  final ValueNotifier<bool> _pagedZoomActive = ValueNotifier<bool>(false);
  AnimationController? _pagedZoomAnim;
  Drag? _zoomedEdgeDrag;

  /// Pages detected as double-page spreads when [ReaderSpreadMode.splitHalves]
  /// is active in paged modes; each entry gets two adjacent slots (`0`, `1`)
  /// in [_chainLayout] so swiping, tapping, and volume keys all step cleanly
  /// from Half 0 -> Half 1 -> Next Page.
  final Set<(int, int)> _splitSpreadPages = {};

  int get _activeSpreadHalf {
    final raw = _displayedRawIndex;
    if (raw == null) return -1;
    final item = _chainLayout.resolve(raw);
    if (!item.isPage ||
        item.chapterIndex != _chapterIndex ||
        item.pageIndex != _pageIndex) {
      return -1;
    }
    return item.spreadHalf ?? -1;
  }

  MangaPageController _pagedControllerFor(
    int chapterIndex,
    int pageIndex, {
    int? spreadHalf,
  }) {
    final key = (chapterIndex, pageIndex, spreadHalf ?? -1);
    return _pagedControllers.putIfAbsent(key, () {
      final ctrl = MangaPageController();
      ctrl.isZoomedNotifier.addListener(_syncPagedZoomLock);
      return ctrl;
    });
  }

  /// Disposes paged controllers outside the active chapter or further than
  /// 3 pages from [_pageIndex] so long reading sessions never grow memory
  /// unboundedly.
  void _evictDistantPagedControllers() {
    final toRemove = <(int, int, int)>[];
    for (final key in _pagedControllers.keys) {
      if (key.$1 != _chapterIndex || (key.$2 - _pageIndex).abs() > 3) {
        toRemove.add(key);
      }
    }
    for (final key in toRemove) {
      final ctrl = _pagedControllers.remove(key);
      if (ctrl != null) {
        ctrl.isZoomedNotifier.removeListener(_syncPagedZoomLock);
        ctrl.dispose();
      }
    }
  }

  /// Whether the pager is currently resting on a real manga page (rather than
  /// a transition slot like `finishedInfo`, `prevInfo`, or `deadEnd`).
  bool get _isDisplayedSlotPage {
    final raw = _displayedRawIndex;
    if (raw == null) return _pages.isNotEmpty;
    return _chainLayout.resolve(raw).isPage;
  }

  void _syncPagedZoomLock({bool allowLockWhileScrolling = false}) {
    final half = _activeSpreadHalf;
    final locked = _isDisplayedSlotPage
        ? (_pagedControllers[(_chapterIndex, _pageIndex, half)]
                ?.isInteractionLocked ??
            false)
        : false;
    // Never flip `_pagedZoomActive` from false -> true mid-swipe (when
    // `onPageChanged` fires at the 50% midpoint of a drag/ballistic back onto
    // a previously zoomed page): defer locking until the pager settles on the
    // target page so the in-flight snap completes cleanly without skipping it.
    if (locked && !_pagerIdle && !allowLockWhileScrolling) {
      _whenPagerIdle(
        () {
          if (mounted) _syncPagedZoomLock(allowLockWhileScrolling: true);
        },
        coalesce: false,
      );
      return;
    }
    if (_pagedZoomActive.value != locked) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncPagedZoomLock(allowLockWhileScrolling: allowLockWhileScrolling);
        });
        return;
      }
      _pagedZoomActive.value = locked;
    }
  }

  MangaPageController? _lookupPagedControllerForTest(int page) =>
      _pagedControllers[(_chapterIndex, page, -1)] ??
      _pagedControllers[(_chapterIndex, page, 0)] ??
      _pagedControllers[(_chapterIndex, page, 1)];

  /// Snaps away any tiny residual PageView settle tail (< 18% of a page)
  /// inside `_togglePagedZoom` so double-tapping during a settle aligns the
  /// page cleanly before zooming in instead of zooming off-center.
  void _snapPagerIfSettling() {
    if (_mode == ReaderMode.vertical || !_pageController.hasClients) return;
    final page = _pageController.page;
    if (page == null) return;
    final nearest = page.round();
    final diff = (page - nearest).abs();
    if (diff > 0.0001 && diff < 0.18) {
      _pageController.jumpToPage(nearest);
    }
  }

  @visibleForTesting
  bool isPageZoomed(int page) =>
      _lookupPagedControllerForTest(page)?.isZoomed ?? false;

  @visibleForTesting
  double debugPagedScaleForPage(int page) =>
      _lookupPagedControllerForTest(page)?.zoom ?? 1.0;

  @visibleForTesting
  Offset debugPagedPositionForPage(int page) =>
      _lookupPagedControllerForTest(page)?.offset ?? Offset.zero;

  static const double _maxVerticalZoom = 3.0;
  static const double _minDoubleTapZoom = 1.25;
  static const double _maxDoubleTapZoom = 3.0;
  static const double _defaultDoubleTapZoom = 2.0;

  /// Customizable double-tap zoom level (1.25x..3.0x), shared across paged
  /// and vertical modes and persisted globally in SharedPreferences.
  double _doubleTapZoomFactor = _defaultDoubleTapZoom;

  /// Customizable gap (0..32px) between vertical scroll pages.
  double _verticalPageGap = 0.0;

  /// Live pan offset of the zoomed strip (test hook for glide behaviour).
  @visibleForTesting
  Offset get debugVerticalOffset => _verticalOffset;

  /// Set when a trigger tile already fired [_switchChapter] so resting
  /// on the outer slot cannot fire twice; re-armed when a switch starts.
  bool _edgeFired = false;
  double _edgeOverscroll = 0.0;

  /// True when the active drag began while already at the forward or backward
  /// chain boundary so a firm swipe arriving onto `FINISHED` / `PREVIOUS`
  /// cannot accidentally overscroll past it into the next chapter on the same
  /// gesture.
  bool _dragStartedAtEdge = false;

  /// True while the pager is at rest (not dragging, not settling).
  ///
  /// Mihon's paged reader refuses to swap the pager's contents while it is
  /// settling or dragging: "otherwise, if the viewer was settling or
  /// dragging, there'd be a noticeable and annoying jump". The chapter
  /// switch waits for this flag before it replaces the page list.
  bool _pagerIdle = true;
  bool _userDragging = false;

  /// Resolver for whoever is waiting for the pager to come to rest.
  Completer<void>? _pagerIdleWaiter;

  /// Work waiting for the pager to come to rest.
  ///
  /// Mihon does its heavy work - preloading images, writing progress -
  /// when the pager is IDLE. Doing it while a page is still settling is
  /// what makes the snap stutter: the image pipeline (or a Firestore write)
  /// then competes with the page-turn animation for the frame.
  final List<VoidCallback> _idleWork = [];
  final List<VoidCallback> _criticalIdleWork = [];
  Timer? _idleDebounceTimer;
  Timer? _idleFallbackTimer;

  /// Enter the newly opened chapter at its LAST page (used when stepping
  /// back from chapter N to N-1, matching manga conventions).

  /// Warm cache of page-image lists fetched ahead of time. One entry per
  /// logical page, holding that page's image chunks.
  final Map<int, List<List<String>>> _neighborUrls = {};

  /// Deferred lazy Mihon page references keyed by chapter index when
  /// `getPages(lazy: true)` returned pages whose `imageUrl` must be resolved
  /// on demand via `resolvePageUrl`.
  final Map<int, List<MihonPageRef>> _deferredPageRefs = {};
  final Set<(int, int)> _resolvingDeferredPages = {};
  final Set<(int, int)> _deferredPageErrors = {};
  final Set<(int, int)> _settledPages = {};
  Timer? _activePageGateTimer;
  Completer<void>? _activePageSettledWaiter;
  String? _activeFetchTag;

  /// In-flight page-list requests keyed by chapter index - joins duplicate
  /// calls instead of re-hitting a (possibly throttled) source.
  final Map<int, Future<List<List<String>>>> _chapterPageLoads = {};

  /// Reload generations per logical page. A retry tap bumps the entry,
  /// which changes the page image's cache identity and forces a fresh
  /// download of just that page; cleared whenever a chapter's url list
  /// lands (see [_applyPages]).
  final Map<int, int> _pageRetryGen = {};

  /// Logical pages currently showing the failed-image affordance. The
  /// image error callbacks (errorBuilder / errorWidget) record here during
  /// build - a plain, un-notified set is enough because only tap-time code
  /// reads it (see [_onCanvasTapUp]). [_retryPage] removes the entry so a
  /// recovered page stops claiming taps; a still-failing reload re-adds it.
  final Set<int> _pageErrors = {};

  /// GlobalKeys assigned to failed page retry view containers so taps on
  /// them can be detected via hit-testing in [_onCanvasTapUp].
  final Map<int, GlobalKey> _pageRetryContainerKeys = {};
  GlobalKey _retryContainerKeyFor(int page) =>
      _pageRetryContainerKeys.putIfAbsent(page, GlobalKey.new);

  /// Where the error screen's 'Open series page' link rendered, so the tap
  /// catcher can route taps on it (body widgets never win the arena).
  final GlobalKey _seriesLinkKey = GlobalKey();
  final GlobalKey _errorBackKey = GlobalKey();

  /// Where the dead-end tiles' 'Back to details' pills rendered, so the
  /// catcher can route their taps too (body buttons never win the arena).
  final GlobalKey _backwardDeadEndKey = GlobalKey();
  final GlobalKey _forwardDeadEndKey = GlobalKey();

  /// Raw display index currently displayed in the continuous chapter chain.
  int? _displayedRawIndex;

  /// Raw slot a tap/volume page turn is currently animating toward.
  ///
  /// [PageView.onPageChanged] fires for each page the animation sweeps past,
  /// and [_handleDisplayIndex] writes that intermediate index back into
  /// [_displayedRawIndex]. Without this field a second tap arriving mid-flight
  /// would read the intermediate index and step to the page it is already
  /// heading for - a silently dropped tap. Chained turns read this instead,
  /// and it clears once the pager actually settles on it.
  int? _pagedStepTarget;

  /// Generation counter for animated page turns, so a retargeted turn cannot
  /// have its predecessor clear [_pagedStepTarget] out from under it.
  int _pageTurnToken = 0;

  /// Clears any in-flight tap/volume page-turn target so manual swipes,
  /// slider jumps, mode changes, or chapter switches cannot inherit a stale
  /// animation destination.
  void _clearPagedStepTarget() {
    _pagedStepTarget = null;
    _pageTurnToken++;
  }

  /// Cached scroll physics per [ReaderPageTurnFeel] so `MangaPagedViewer` keeps
  /// stable physics object identity across rebuilds.
  static const FastPageScrollPhysics _smoothPagedPhysics =
      FastPageScrollPhysics(
    parent: ClampingScrollPhysics(),
    feel: ReaderPageTurnFeel.smooth,
  );
  static const FastPageScrollPhysics _balancedPagedPhysics =
      FastPageScrollPhysics(
    parent: ClampingScrollPhysics(),
    feel: ReaderPageTurnFeel.balanced,
  );
  static const FastPageScrollPhysics _snappyPagedPhysics =
      FastPageScrollPhysics(
    parent: ClampingScrollPhysics(),
    feel: ReaderPageTurnFeel.snappy,
  );

  /// Every image url already handed to [precacheImage] - the set-guard that
  /// keeps repeated scroll notifications from starting duplicate work.
  final Set<String> _prefetchedImageUrls = {};
  final Set<String> _diskOnlyPrefetchedUrls = {};
  late final ReaderPrefetchQueue _prefetchQueue = ReaderPrefetchQueue(
    loader: _precacheSingleUrl,
    maxConcurrency: 2,
    onWindowJump: _onPrefetchWindowJump,
  );
  Future<void> _bgDecodeTail = Future<void>.value();
  bool _nextChapterPrefetched = false;
  bool _prevChapterPrefetched = false;
  DateTime? _lastContinuousPrefetchAt;
  Size _cachedViewportSize = Size.zero;

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    // Flutter's ImageCache was trimmed under OS memory pressure; clear our
    // prefetch tracking and tall-strip tile cache so memory is released and
    // evicted pages can be re-prefetched on demand.
    _prefetchedImageUrls.clear();
    _diskOnlyPrefetchedUrls.clear();
    _prefetchQueue.resetAll();
    TallStripCache.clear();
  }

  @visibleForTesting
  bool get nextChapterPrefetched => _nextChapterPrefetched;

  @visibleForTesting
  bool get prevChapterPrefetched => _prevChapterPrefetched;

  @visibleForTesting
  Set<String> get prefetchedImageUrls => Set.unmodifiable(
      {..._prefetchedImageUrls, ..._prefetchQueue.queuedAndStartedUrls});

  /// Applies a reading mode without going through the settings sheet.
  @visibleForTesting
  Future<void> debugApplyMode(ReaderMode mode) => _applyMode(mode);

  /// The vertical strip's zoom factor.
  @visibleForTesting
  double get verticalZoom => _verticalZoom;

  /// Jumps to a logical page (test hook).
  @visibleForTesting
  void debugJumpToPage(int logical) {
    if (_pageController.hasClients) {
      final start = _chainLayout.startRawIndexForChapter(_chapterIndex) ?? 1;
      _pageController.jumpToPage(start + logical);
    }
  }

  /// The pager's RAW position (slot-shifted), or null when it is not
  /// attached. The page counter can lag behind this after a rebuild, so
  /// this is the only honest answer to "which page is on screen".
  @visibleForTesting
  double? get debugPagerPage =>
      _pageController.hasClients ? _pageController.page : null;

  /// The chapter currently open (test hook).
  @visibleForTesting
  int get debugChapterIndex => _chapterIndex;

  /// Active filtered chapters currently navigable in the reader (test hook).
  @visibleForTesting
  List<Chapter>? get debugChapters => _chapters;

  @visibleForTesting
  int get debugPageIndex => _pageIndex;

  @visibleForTesting
  ValueNotifier<int> get debugPageNotifier => _pageNotifier;

  /// How many times [_applyPages] has remounted the pager/list (test hook:
  /// chain crossings between already-loaded chapters must NOT remount).
  @visibleForTesting
  int get debugChapterMountGen => _chapterMountGen;

  /// Label of the chapter whose page list is currently being fetched, or
  /// null when no chapter load is in flight.
  @visibleForTesting
  String? get debugLoadingChapterLabel => _loadingChapterLabel;

  @visibleForTesting
  bool get debugChapterLoadSlow => _chapterLoadSlow;

  /// Opens a chapter directly (test hook for chapter-switch timing).
  @visibleForTesting
  Future<void> debugOpenChapter(int index) => _openChapter(index);

  /// The vertical strip's currently visible raw item (test hook).
  @visibleForTesting
  int get debugVerticalItem {
    if (!_verticalController.hasClients) return -1;
    return _visibleVerticalRawIndex() ??
        _verticalLayout.itemAt(_verticalController.offset);
  }

  /// The measured height of every vertical page tile (test hook).
  @visibleForTesting
  List<double> get debugVerticalPageHeights =>
      List.unmodifiable(_verticalPageHeights);

  @visibleForTesting
  bool get debugOverlayVisible => _overlayVisibleNotifier.value;

  final ValueNotifier<bool> _overlayVisibleNotifier = ValueNotifier<bool>(false);
  bool get _overlayVisible => _overlayVisibleNotifier.value;
  final ValueNotifier<int?> _scrubPreviewPage = ValueNotifier<int?>(null);
  Timer? _overlayTimer;
  Timer? _progressSaveTimer;
  DateTime _lastSave = DateTime.now();

  /// True when [_chapters] came from the offline [DownloadStore] fallback
  /// rather than a live online fetch. Used on reconnect to refresh the full
  /// chapter list and preload newly reachable neighbors.
  bool _loadedOffline = false;
  bool _pendingOnlineRecovery = false;
  Timer? _onlineSettleRetryTimer;
  bool _didOnlineSettleRetry = false;
  StreamSubscription<bool>? _connectivitySub;
  bool _connectivityBound = false;

  /// Guards the exit path so a double back gesture cannot run exit side
  /// effects or pop twice.
  bool _leaving = false;
  Animation<double>? _immersiveRouteAnim;
  AnimationStatusListener? _immersiveRouteListener;

  /// Active foreground reading stopwatch for the currently displayed chapter.
  /// Pauses automatically when the app backgrounds and flushes into
  /// `ChapterStore.readDurationMs` on progress saves and exit.
  final Stopwatch _readStopwatch = Stopwatch();

  int _consumeReadDurationMs() {
    final elapsed = _readStopwatch.elapsedMilliseconds;
    if (elapsed <= 0) return 0;
    final wasRunning = _readStopwatch.isRunning;
    _readStopwatch.reset();
    if (wasRunning && !_leaving) {
      _readStopwatch.start();
    }
    return elapsed;
  }

  ReaderMode _mode = ReaderMode.ltr;

  /// Device-local per-series mode overrides (this series' pick wins over
  /// the global default). Drives the sheet's reset row.
  final ReaderPrefsStore _readerPrefs = ReaderPrefsStore();
  bool _hasModeOverride = false;

  // ------------------------------------------------------------- display
  // Ambient-light comfort prefs: global (like the theme), not per-series.

  /// Translucent black overlay strength over the pages (0..1).
  double _dim = 0;

  /// Warm night-filter strength over the pages (0..1, scaled down to a
  /// subtle tint at paint time).
  double _warmth = 0;

  /// Volume-key paging: OFF by default (music-volume surprise factor);
  /// opt-in from the reader's Display tab.
  bool _volumePaging = false;

  /// Tap-edge page turning: OFF by default; opt-in from the Display tab.
  /// Paged modes only - the center third still toggles the chrome.
  bool _tapPaging = false;

  ReaderScaleType _scaleType = ReaderScaleType.fitScreen;
  ReaderBackgroundColor _backgroundColor =
      ReaderPrefsStore.lastKnownBackgroundColor ?? ReaderBackgroundColor.black;
  bool _showPageNumber = true;
  bool _showBattery = false;
  bool _showClock = false;
  bool _invertTaps = false;
  bool _invertVolume = false;
  bool _cropBorders = false;
  ReaderSpreadMode _spreadMode = ReaderSpreadMode.smartPan;
  bool _autoDownloadNext = false;
  int _prefetchAhead = ReaderPrefsStore.defaultPrefetchAhead;
  bool _autoDownloadWifiOnly = true;
  bool _preloadNextWifiOnly = false;
  ReaderTapZoneLayout _tapZoneLayout = ReaderTapZoneLayout.rightAndLeft;
  ReaderColorFilter _colorFilter = ReaderColorFilter.none;
  double _controlsTapSensitivity = kDefaultControlsTapSensitivity;
  ReaderDoubleTapZoomSpeed _doubleTapZoomSpeed = ReaderDoubleTapZoomSpeed.fast;
  bool _pageTransitions = true;
  ReaderPageTurnFeel _pageTurnFeel = ReaderPageTurnFeel.smooth;
  bool _alwaysShowChapterTransition = true;
  ReaderOrientationLock _orientationLock = ReaderOrientationLock.free;
  bool _keepScreenOn = true;
  bool _displayCutout = true;
  double _autoScrollSpeed = ReaderPrefsStore.defaultAutoScrollSpeed;
  bool _autoScrollEnabled = false;
  Timer? _autoScrollTimer;
  int _pagedAutoScrollTicks = 0;
  bool _previousResamplingEnabled = false;
  bool _resamplingManaged = false;

  /// True when running under the real production [WidgetsFlutterBinding]
  /// (as opposed to a headless test binding with a synthetic clock).
  static bool isProductionBinding(WidgetsBinding binding) =>
      binding is WidgetsFlutterBinding;

  /// Always `false`: Android's native `InputEventReceiver` already resamples
  /// touch input to display VSync before delivering events to Flutter. Enabling
  /// Flutter's software `PointerEventResampler` on top double-resamples input,
  /// adds ~11 ms of artificial drag lag behind the thumb, and rewrites
  /// `PointerEvent.timeStamp` onto vsync ticks (distorting `VelocityTracker`).
  static bool shouldEnableTouchResampling(WidgetsBinding binding) => false;

  @override
  void initState() {
    super.initState();
    // Stop any speculative Home/Detail AniList metadata prefetches so online
    // chapter startup gets uncontested CPU, network, and image-cache priority.
    MangaMetadataService.instance.cancelPrefetch();
    _hiddenOrigins = widget.hiddenOrigins ?? const <String>{};
    _downloadedOnly = widget.downloadedOnly ?? false;
    if (widget.initialChapterId != null && widget.initialChapterId!.isNotEmpty) {
      _initialTargetChapterId = widget.initialChapterId;
    }
    if (widget.allChapters != null && widget.allChapters!.isNotEmpty) {
      _allChapters = widget.allChapters;
    }
    if (widget.initialChapters != null && widget.initialChapters!.isNotEmpty) {
      _allChapters ??= widget.initialChapters;
      final explicit = widget.initialChapterIndex;
      if (explicit != null &&
          explicit >= 0 &&
          explicit < widget.initialChapters!.length) {
        _initialTargetChapterId = widget.initialChapters![explicit].id;
      }
      final filtered = _filterReadingChapters(widget.initialChapters!);
      if (filtered.isNotEmpty) {
        _chapters = filtered;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _leaving) return;
      final anim = ModalRoute.of(context)?.animation;
      if (anim == null || anim.isCompleted) {
        unawaited(
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
        );
        return;
      }
      void listener(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          anim.removeStatusListener(listener);
          _immersiveRouteAnim = null;
          _immersiveRouteListener = null;
          if (mounted && !_leaving) {
            unawaited(
              SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
            );
          }
        } else if (status == AnimationStatus.dismissed) {
          anim.removeStatusListener(listener);
          _immersiveRouteAnim = null;
          _immersiveRouteListener = null;
        }
      }
      _immersiveRouteAnim = anim;
      _immersiveRouteListener = listener;
      anim.addStatusListener(listener);
    });
    // Align high-frequency touch digitizer samples (120–240Hz) to the display
    // VSync (especially impactful on 60Hz panels), matching native Android
    // InputEventReceiver resampling for judder-free drags and clean fling
    // release velocity into the quintic snap.
    if (shouldEnableTouchResampling(WidgetsBinding.instance)) {
      _previousResamplingEnabled = GestureBinding.instance.resamplingEnabled;
      GestureBinding.instance.resamplingEnabled = true;
      _resamplingManaged = true;
    }
    unawaited(ReaderPageAspectRatioCache.ensureLoaded());
    if (widget.entry?.format == 'manhwa') {
      _mode = ReaderMode.vertical;
    }
    // Keep the screen awake while reading - no setting, this is what
    // every reader does. Plugin calls are async-failure-proofed so
    // widget tests (no platform channels) never see an uncaught error.
    _setWakelock(true);
    _volumeKeySub =
        VolumeKeyChannel.instance.events.listen(_handleVolumeDirection);
    _initialPrefsFuture = Future.wait<void>([
      _loadSavedMode(),
      _loadDisplayPrefs(),
    ]);
    _loadChapters();
    WidgetsBinding.instance.addObserver(this);
    _readStopwatch.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_leaving) _readStopwatch.start();
      if (_autoScrollEnabled && !_overlayVisibleNotifier.value) {
        _startAutoScrollTimer();
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _readStopwatch.stop();
      _stopAutoScrollTimer();
      if (!_leaving) {
        unawaited(_saveProgress(force: true));
      }
    }
  }

  StreamSubscription<VolumeKeyDirection>? _volumeKeySub;
  bool _mascotsPrecached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dependenciesReady = true;
    final pendingVerticalRaw = _pendingVerticalInitialRaw;
    if (pendingVerticalRaw != null) {
      _pendingVerticalInitialRaw = null;
      if (_mode == ReaderMode.vertical) {
        _replaceVerticalController(_verticalLayout.itemTop(pendingVerticalRaw));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _anchorVerticalLanding();
        });
      }
    }
    if (!_mascotsPrecached) {
      _mascotsPrecached = true;
      if (KomaExpressions.enabledRead(context)) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final cachePx = (160 * dpr).round().clamp(160, 640);
        // Defer transition-mascot decodes until after the opening page settles
        // so Frame 1 and initial online page loads never contend with end-of-
        // chapter illustrations.
        unawaited(() async {
          await _waitForActivePageSettled();
          if (!mounted) return;
          if (isProductionBinding(WidgetsBinding.instance)) {
            await Future<void>.delayed(const Duration(milliseconds: 600));
            if (!mounted) return;
          }
          if (_mode != ReaderMode.vertical) {
            await _waitForPagerIdle();
            if (!mounted) return;
          }
          for (final asset in KomaExpressions.transitionAssets) {
            if (!mounted) return;
            unawaited(
              precacheImage(
                ResizeImage(AssetImage(asset), width: cachePx, height: cachePx),
                context,
              ).catchError((_) {}),
            );
          }
        }());
      }
    }
    if (!_connectivityBound) {
      _connectivityBound = true;
      try {
        final monitor = context.read<ConnectivityMonitor?>();
        _connectivitySub = monitor?.onOnline.listen((_) {
          if (!mounted) return;
          _onlineSettleRetryTimer?.cancel();
          _didOnlineSettleRetry = false;
          unawaited(_onConnectivityRestored());
        });
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    if (_immersiveRouteAnim != null && _immersiveRouteListener != null) {
      _immersiveRouteAnim!.removeStatusListener(_immersiveRouteListener!);
      _immersiveRouteAnim = null;
      _immersiveRouteListener = null;
    }
    DownloadCleanupPrefs.instance.clearActiveChapter(owner: this);
    WidgetsBinding.instance.removeObserver(this);
    _readStopwatch.stop();
    _prefetchQueue.dispose();
    _activePageGateTimer?.cancel();
    _completeActivePageSettledWaiter();
    _progressSaveTimer?.cancel();
    _progressSaveTimer = null;
    if (_pagerIdleWaiter != null && !_pagerIdleWaiter!.isCompleted) {
      _pagerIdleWaiter!.complete();
    }
    _pagerIdleWaiter = null;
    if (_nativeMihonSourceId != null && _activeFetchTag != null) {
      unawaited(MihonExtensionService.instance
          .cancelImageFetches(tag: _activeFetchTag));
    }
    _overlayVisibleNotifier.dispose();
    _scrubPreviewPage.dispose();
    unawaited(_volumeKeySub?.cancel());
    unawaited(VolumeKeyChannel.instance.setInterceptEnabled(false));
    unawaited(_connectivitySub?.cancel());
    _onlineSettleRetryTimer?.cancel();
    _overlayTimer?.cancel();
    _tapZoneFadeTimer?.cancel();
    _tapZoneRemoveTimer?.cancel();
    _chapterLoadSlowTimer?.cancel();
    _idleDebounceTimer?.cancel();
    _idleFallbackTimer?.cancel();
    _pageController.dispose();
    _verticalController.dispose();
    _verticalZoomAnim?.dispose();
    _verticalFlingAnim?.dispose();
    _pagedZoomAnim?.dispose();
    _zoomedEdgeDrag?.cancel();
    _zoomedEdgeDrag = null;
    _verticalZoomActive.dispose();
    _verticalMatrixNotifier.dispose();
    _pagedZoomActive.dispose();
    _pageNotifier.dispose();
    for (final c in _pagedControllers.values) {
      c.isZoomedNotifier.removeListener(_syncPagedZoomLock);
      c.dispose();
    }
    _pagedControllers.clear();
    _stopAutoScrollTimer();
    _setWakelock(false);
    ReaderPageAspectRatioCache.flushPendingPersist();
    if (_resamplingManaged) {
      GestureBinding.instance.resamplingEnabled = _previousResamplingEnabled;
      _resamplingManaged = false;
    }
    unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  void _applyOrientationLock(ReaderOrientationLock lock) {
    final orientations = switch (lock) {
      ReaderOrientationLock.free => DeviceOrientation.values,
      ReaderOrientationLock.portrait => const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
      ReaderOrientationLock.landscape => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
    };
    unawaited(SystemChrome.setPreferredOrientations(orientations));
  }

  // ignore: unused_element
  void _toggleAutoScroll() {
    setState(() {
      _autoScrollEnabled = !_autoScrollEnabled;
    });
    if (_autoScrollEnabled) {
      _startAutoScrollTimer();
    } else {
      _stopAutoScrollTimer();
    }
  }

  void _stopAutoScrollTimer() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }

  void _startAutoScrollTimer() {
    _stopAutoScrollTimer();
    if (!_autoScrollEnabled || !mounted || _leaving) return;
    _pagedAutoScrollTicks = 0;
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || _leaving || !_autoScrollEnabled) {
        _stopAutoScrollTimer();
        return;
      }
      if (_overlayVisibleNotifier.value) return;
      if (_mode == ReaderMode.vertical) {
        if (!_verticalController.hasClients) return;
        final maxExtent = _verticalController.position.maxScrollExtent;
        final next = _verticalController.offset + (_autoScrollSpeed * 1.4);
        _verticalUserScrolledSinceMount = true;
        _verticalMountAnchorRaw = null;
        if (next >= maxExtent) {
          _verticalController.jumpTo(maxExtent);
          return;
        }
        _verticalController.jumpTo(next);
      } else {
        _pagedAutoScrollTicks++;
        final ticksPerPage = (180 / _autoScrollSpeed).round().clamp(45, 360);
        if (_pagedAutoScrollTicks >= ticksPerPage) {
          _pagedAutoScrollTicks = 0;
          _stepPagedSlot(1);
        }
      }
    });
  }

  void _setWakelock(bool on) {
    () async {
      try {
        if (on) {
          await WakelockPlus.enable();
        } else {
          await WakelockPlus.disable();
        }
      } catch (_) {
        // Best-effort: a failing wakelock must never break the reader.
      }
    }();
  }

  // ------------------------------------------------------------------- modes

  ReaderMode _globalDefaultMode = ReaderMode.ltr;
  bool _isSettingsSheetOpen = false;
  bool _tapZoneOverlayMounted = false;
  bool _tapZoneOverlayVisible = false;
  Timer? _tapZoneFadeTimer;
  Timer? _tapZoneRemoveTimer;

  void _showTapZoneOverlay() {
    _tapZoneFadeTimer?.cancel();
    _tapZoneFadeTimer = null;
    _tapZoneRemoveTimer?.cancel();
    _tapZoneRemoveTimer = null;
    setState(() {
      _tapZoneOverlayMounted = true;
      _tapZoneOverlayVisible = true;
    });
    // If triggered while the settings sheet is closed, start fade-out right away;
    // while the sheet is open, keep the overlay steady until the sheet closes.
    if (!_isSettingsSheetOpen) {
      _scheduleTapZoneOverlayFade();
    }
  }

  void _scheduleTapZoneOverlayFade() {
    if (!_tapZoneOverlayMounted) return;
    _tapZoneFadeTimer?.cancel();
    _tapZoneRemoveTimer?.cancel();
    _tapZoneFadeTimer = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      setState(() => _tapZoneOverlayVisible = false);
      _tapZoneRemoveTimer = Timer(const Duration(milliseconds: 340), () {
        if (!mounted) return;
        setState(() => _tapZoneOverlayMounted = false);
      });
    });
  }

  Future<void> _loadSavedMode() async {
    try {
      await _readerPrefs.load();
      ReaderMode? resolved = _readerPrefs.modeFor(_bookmarkKey);
      _hasModeOverride = resolved != null;
      final globalDefault = await _loadGlobalDefaultMode();
      _globalDefaultMode = globalDefault ??
          (widget.entry?.format == 'manhwa'
              ? ReaderMode.vertical
              : ReaderMode.ltr);
      resolved ??= globalDefault;
      if (resolved == null && widget.entry?.format == 'manhwa') {
        resolved = ReaderMode.vertical;
      }
      if (!mounted || resolved == null) return;
      if (resolved == _mode) return;
      // Applying through [_applyMode] rather than a bare setState matters when
      // the page list already landed in the previous mode: the vertical strip
      // would otherwise mount on a fresh controller at raw 0 and rest on the
      // backward slot instead of the page being read.
      await _applyMode(resolved);
    } catch (_) {}
  }

  /// The stored global default (Profile > Default reading mode), or null
  /// when unset - the reader then keeps its [ReaderMode.ltr] fallback.
  Future<ReaderMode?> _loadGlobalDefaultMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_modePrefKey);
      if (stored == null) return null;
      for (final mode in ReaderMode.values) {
        if (mode.name == stored) return mode;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _setMode(ReaderMode mode) async {
    if (mode == _mode) return;
    await _applyMode(mode);
    // Remember for THIS series only - the global default is never touched
    // from the reader (Profile owns it).
    try {
      await _readerPrefs.setMode(_bookmarkKey, mode);
      if (mounted) _hasModeOverride = true;
    } catch (_) {}
  }

  /// Clears this series' override; the reader falls back to the global
  /// default (or LTR when none is stored).
  Future<void> _resetModeToDefault() async {
    try {
      await _readerPrefs.clear(_bookmarkKey);
      if (mounted) _hasModeOverride = false;
    } catch (_) {}
    final fallback = await _loadGlobalDefaultMode() ?? ReaderMode.ltr;
    if (fallback != _mode) {
      await _applyMode(fallback);
    }
  }

  /// Applies [mode] to the live reader, anchoring on the current page so
  /// a mode switch never loses the position.
  Future<void> _applyMode(ReaderMode mode) async {
    final logicalBefore =
        _mode == ReaderMode.vertical ? _estimateVerticalPage() : _pageIndex;
    // A mode switch rebuilds the pager, and a rebuilt pager reports a
    // transient display index. If that index happens to be a chapter
    // TRIGGER slot, the reader would switch chapters out from under the
    // reader. The guard keeps the slots passive until the switch lands.
    _switchingMode = true;
    _edgeFired = false;
    // The throttle watermark belongs to the list being left. Carrying it into
    // the new list could suppress the first mapping if the two happen to sit
    // within one step of each other.
    _lastVerticalScrollEvalOffset = null;
    _prefetchQueue.setPaused(false);
    // The strip zoom belongs to the vertical reader; the paged modes have
    // their own (PhotoView's) zoom.
    if (mode != ReaderMode.vertical) {
      _verticalFlingAnim?.stop();
      _verticalZoomAnim?.stop();
      _verticalZoom = 1.0;
      _verticalOffset = Offset.zero;
      _verticalZoomActive.value = false;
      _verticalMatrixNotifier.value = Matrix4.identity();
    }
    // The chain geometry depends on the mode: split double-page spreads only
    // exist in the paged modes. Resolving the target raw BEFORE applying the
    // mode measured it on the outgoing chain (with split slots) while the
    // incoming list is built from the new one (without them), which is how a
    // mode switch could land on the trailing FINISHED tile.
    setState(() {
      _mode = mode;
      if (mode == ReaderMode.vertical) {
        _verticalLandingPending = true;
        _verticalLandingAttempts = 0;
        _verticalUserScrolledSinceMount = false;
      } else {
        _verticalLandingPending = false;
        _verticalLandingRaw = null;
        _verticalMountAnchorRaw = null;
      }
      if (_pages.isNotEmpty) {
        final targetRaw =
            _chainLayout.rawIndexForPage(_chapterIndex, logicalBefore) ??
                ((_chainLayout.startRawIndexForChapter(_chapterIndex) ?? 1) +
                    logicalBefore);
        _chapterMountGen++;
        _verticalViewportKey = GlobalKey();
        if (mode == ReaderMode.vertical) {
          _verticalLandingRaw = targetRaw;
          _verticalMountAnchorRaw = targetRaw;
          _replaceVerticalController(_verticalLayout.itemTop(targetRaw));
        } else {
          _replacePageController(targetRaw);
        }
        _displayedRawIndex = targetRaw;
      }
    });

    if (_pages.isEmpty) {
      _switchingMode = false;
      _verticalLandingPending = false;
      _verticalLandingRaw = null;
      _verticalMountAnchorRaw = null;
      return;
    }
    if (mode == ReaderMode.vertical) {
      // Landing in the list must rest on the current page's slot: raw
      // offset 0 sits inside the prevTrigger band whenever a previous
      // chapter exists, so an unanchored entry would fire a backward
      // switch on the very first scroll.
      _jumpVerticalTo(logicalBefore);
    } else {
      // The paged gallery may not be mounted yet (it was not the mode we
      // came from), so the anchor jump has to retry until the pager has
      // clients - otherwise the new pager rests on page one.
      _jumpPagedTo(logicalBefore);
    }
  }

  /// Jumps the paged gallery to logical page [target] once it is mounted.
  void _jumpPagedTo(int target, {int attempt = 0}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageController.hasClients) {
        final targetRaw =
            _chainLayout.rawIndexForPage(_chapterIndex, target) ??
                ((_chainLayout.startRawIndexForChapter(_chapterIndex) ?? 1) +
                    target);
        _pageController.jumpToPage(targetRaw);
        _displayedRawIndex = targetRaw;
        _clearPagedStepTarget();
        // The slots are passive again once the switch has landed.
        _switchingMode = false;
        _syncPagedZoomLock();
      } else if (attempt < 5) {
        _jumpPagedTo(target, attempt: attempt + 1);
      } else {
        _switchingMode = false;
      }
    });
  }

  // -------------------------------------------------------------- display

  Future<void> _loadDisplayPrefs() async {
    try {
      await _readerPrefs.load();
      final scaleType = _readerPrefs.scaleType;
      final backgroundColor = _readerPrefs.backgroundColor;
      final showPageNumber = _readerPrefs.showPageNumber;
      final showBattery = _readerPrefs.showBattery;
      final showClock = _readerPrefs.showClock;
      final invertTaps = _readerPrefs.invertTaps;
      final invertVolume = _readerPrefs.invertVolume;
      final cropBorders = _readerPrefs.cropBorders;
      final spreadMode = _readerPrefs.spreadMode;
      final autoDownloadNext = _readerPrefs.autoDownloadNext;
      final prefetchAhead = _readerPrefs.prefetchAhead;
      final autoDownloadWifiOnly = _readerPrefs.autoDownloadWifiOnly;
      final preloadNextWifiOnly = _readerPrefs.preloadNextWifiOnly;
      final tapZoneLayout = _readerPrefs.tapZoneLayout;
      final colorFilter = _readerPrefs.colorFilter;
      final controlsTapSensitivity = _readerPrefs.controlsTapSensitivity;
      final doubleTapZoomSpeed = _readerPrefs.doubleTapZoomSpeed;
      final pageTransitions = _readerPrefs.pageTransitions;
      final pageTurnFeel = _readerPrefs.pageTurnFeel;
      final alwaysShowChapterTransition =
          _readerPrefs.alwaysShowChapterTransition;
      final orientationLock = _readerPrefs.orientationLock;
      final keepScreenOn = _readerPrefs.keepScreenOn;
      final displayCutout = _readerPrefs.displayCutout;
      final autoScrollSpeed = _readerPrefs.autoScrollSpeed;
      if (!mounted) return;
      setState(() {
        _dim = _readerPrefs.dim;
        _warmth = _readerPrefs.warmth;
        _volumePaging = _readerPrefs.volumePaging;
        _tapPaging = _readerPrefs.tapPaging;
        _doubleTapZoomFactor = _readerPrefs.doubleTapZoom
            .clamp(_minDoubleTapZoom, _maxDoubleTapZoom);
        _verticalPageGap = _readerPrefs.verticalPageGap;
        _scaleType = scaleType;
        _backgroundColor = backgroundColor;
        _showPageNumber = showPageNumber;
        _showBattery = showBattery;
        _showClock = showClock;
        _invertTaps = invertTaps;
        _invertVolume = invertVolume;
        _cropBorders = cropBorders;
        _spreadMode = spreadMode;
        _autoDownloadNext = autoDownloadNext;
        _prefetchAhead = prefetchAhead;
        _autoDownloadWifiOnly = autoDownloadWifiOnly;
        _preloadNextWifiOnly = preloadNextWifiOnly;
        _tapZoneLayout = tapZoneLayout;
        _colorFilter = colorFilter;
        _controlsTapSensitivity = controlsTapSensitivity;
        _doubleTapZoomSpeed = doubleTapZoomSpeed;
        _pageTransitions = pageTransitions;
        _pageTurnFeel = pageTurnFeel;
        _alwaysShowChapterTransition = alwaysShowChapterTransition;
        _orientationLock = orientationLock;
        _keepScreenOn = keepScreenOn;
        _displayCutout = displayCutout;
        _autoScrollSpeed = autoScrollSpeed;
      });
      _setWakelock(_keepScreenOn);
      _applyOrientationLock(_orientationLock);
      unawaited(VolumeKeyChannel.instance.setInterceptEnabled(_volumePaging));
      if (_autoDownloadNext && _chapters != null) {
        unawaited(_maybeAutoDownloadNextChapter(_chapterIndex));
      }
    } catch (_) {}
  }

  Future<void> _persistDisplayPrefs() async {
    try {
      await Future.wait([
        _readerPrefs.setDim(_dim),
        _readerPrefs.setWarmth(_warmth),
        _readerPrefs.setVolumePaging(_volumePaging),
        _readerPrefs.setTapPaging(_tapPaging),
        _readerPrefs.setDoubleTapZoom(_doubleTapZoomFactor),
        _readerPrefs.setVerticalPageGap(_verticalPageGap),
      ]);
    } catch (_) {}
  }

  /// Steps one slot forward (`+1`) or backward (`-1`) in paged modes, crossing
  /// from `finishedInfo`/`prevInfo` into the adjacent chapter when at the chain
  /// boundary.
  ///
  /// Animated when [_pageTransitions] is enabled: Mihon drives tap and volume
  /// turns through `pager.setCurrentItem(pos, usePageTransitions)` using
  /// [_pageTurnFeel.tapTurnDuration] and [_pageTurnFeel.tapTurnCurve].
  /// When disabled, cuts immediately via `jumpToPage`.
  void _stepPagedSlot(int delta) {
    if (!_pageController.hasClients) return;
    final currentRaw = _pagedStepTarget ??
        _displayedRawIndex ??
        _pageController.page?.round() ??
        ((_chainLayout.startRawIndexForChapter(_chapterIndex) ?? 1) +
            _pageIndex);
    final nextRaw = currentRaw + delta;
    if (nextRaw >= 0 && nextRaw < _chainLayout.itemCount) {
      final token = ++_pageTurnToken;
      _pagedStepTarget = nextRaw;
      _displayedRawIndex = nextRaw;
      if (_pageTransitions && _pageController.position.hasContentDimensions) {
        unawaited(
          _pageController
              .animateToPage(
                nextRaw,
                duration: _pageTurnFeel.tapTurnDuration,
                curve: _pageTurnFeel.tapTurnCurve,
              )
              .catchError((Object _) {})
              .whenComplete(() {
            // Only the turn that is still the newest may clear the target:
            // retargeting disposes the previous activity (and completes its
            // future) while the new one is still running.
            if (mounted && token == _pageTurnToken) {
              _pagedStepTarget = null;
            }
          }),
        );
      } else {
        _pageController.jumpToPage(nextRaw);
        _pagedStepTarget = null;
      }
      _syncPagedZoomLock();
      return;
    }
    if (delta > 0 && _hasNextChapter) {
      unawaited(_switchChapter(1));
    } else if (delta < 0 && _hasPrevChapter) {
      unawaited(_switchChapter(-1));
    }
  }

  void _handleVolumeDirection(VolumeKeyDirection dir) {
    if (!mounted || !_volumePaging || _pages.isEmpty) return;
    final isNext =
        _invertVolume ? dir == VolumeKeyDirection.up : dir == VolumeKeyDirection.down;
    if (_mode == ReaderMode.vertical) {
      if (!_verticalController.hasClients) return;
      _verticalUserScrolledSinceMount = true;
      _verticalMountAnchorRaw = null;
      _verticalLandingPending = false;
      _verticalLandingRaw = null;
      final viewport = MediaQuery.sizeOf(context).height;
      final step = (viewport * 0.75).clamp(240.0, 1400.0);
      final pos = _verticalController.position;
      final target = (pos.pixels + (isNext ? step : -step))
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if (_pageTransitions) {
        final distance = (target - pos.pixels).abs();
        final durationMs =
            ((distance / viewport + 1.0) * 300.0).round().clamp(300, 2000);
        unawaited(_verticalController.animateTo(
          target,
          duration: Duration(milliseconds: durationMs),
          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        ));
      } else {
        _verticalController.jumpTo(target);
      }
      return;
    }
    if (!_pageController.hasClients) return;
    if (_isDisplayedSlotPage &&
        (_pagedControllers[(_chapterIndex, _pageIndex, _activeSpreadHalf)]
                ?.stepSpreadHalf(isNext ? 1 : -1) ??
            false)) {
      return;
    }
    _stepPagedSlot(isNext ? 1 : -1);
  }

  /// Hardware volume keys turn pages in paged and vertical modes when opted in.
  /// Native Android interception (`MainActivity.dispatchKeyEvent`) delivers
  /// events through [VolumeKeyChannel] without changing system volume; this
  /// Flutter [Focus.onKeyEvent] handler remains as a fallback for desktop/tests.
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!_volumePaging || _pages.isEmpty) return KeyEventResult.ignored;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final isDown = event.logicalKey == LogicalKeyboardKey.audioVolumeDown;
      final isUp = event.logicalKey == LogicalKeyboardKey.audioVolumeUp;
      if (isDown || isUp) {
        _handleVolumeDirection(
          isUp ? VolumeKeyDirection.up : VolumeKeyDirection.down,
        );
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// The single reader settings sheet: Mode, Display, and Navigation tabs.
  /// Opened from the bottom dock's settings button; picks apply live
  /// and the sheet stays open.
  Future<void> _showReaderSheet() async {
    _isSettingsSheetOpen = true;
    _overlayTimer?.cancel();
    try {
      await showReaderSettingsSheet(
        context: context,
        currentMode: _mode,
        defaultMode: _globalDefaultMode,
        scaleType: _scaleType,
        hasModeOverride: _hasModeOverride,
        onModeSelected: (mode) => _setMode(mode),
        onResetMode: () => _resetModeToDefault(),
        onScaleSelected: (scale) async {
          _pagedZoomAnim?.stop();
          for (final ctrl in _pagedControllers.values) {
            ctrl.reset();
          }
          _syncPagedZoomLock();
          _prefetchedImageUrls.clear();
          _diskOnlyPrefetchedUrls.clear();
          _prefetchQueue.resetAll();
          setState(() => _scaleType = scale);
          await _readerPrefs.setScaleType(scale);
        },
        backgroundColor: _backgroundColor,
        onBackgroundColorChanged: (bg) async {
          setState(() => _backgroundColor = bg);
          await _readerPrefs.setBackgroundColor(bg);
        },
        dim: _dim,
        onDimChanged: (v) {
          setState(() => _dim = v.clamp(0.0, 0.75));
          _persistDisplayPrefs();
        },
        warmth: _warmth,
        onWarmthChanged: (v) {
          setState(() => _warmth = v);
          _persistDisplayPrefs();
        },
        showPageNumber: _showPageNumber,
        onShowPageNumberChanged: (v) async {
          setState(() => _showPageNumber = v);
          await _readerPrefs.setShowPageNumber(v);
        },
        showBattery: _showBattery,
        onShowBatteryChanged: (v) async {
          setState(() => _showBattery = v);
          await _readerPrefs.setShowBattery(v);
        },
        showClock: _showClock,
        onShowClockChanged: (v) async {
          setState(() => _showClock = v);
          await _readerPrefs.setShowClock(v);
        },
        tapPaging: _tapPaging,
        onTapPagingChanged: (v) {
          setState(() => _tapPaging = v);
          _persistDisplayPrefs();
        },
        tapZoneLayout: _tapZoneLayout,
        onTapZoneLayoutChanged: (v) async {
          setState(() => _tapZoneLayout = v);
          await _readerPrefs.setTapZoneLayout(v);
        },
        onPreviewTapZones: _showTapZoneOverlay,
        colorFilter: _colorFilter,
        onColorFilterChanged: (v) async {
          setState(() => _colorFilter = v);
          await _readerPrefs.setColorFilter(v);
        },
        invertTaps: _invertTaps,
        onInvertTapsChanged: (v) async {
          setState(() => _invertTaps = v);
          await _readerPrefs.setInvertTaps(v);
        },
        volumePaging: _volumePaging,
        onVolumePagingChanged: (v) {
          setState(() => _volumePaging = v);
          _persistDisplayPrefs();
          unawaited(VolumeKeyChannel.instance.setInterceptEnabled(v));
        },
        invertVolume: _invertVolume,
        onInvertVolumeChanged: (v) async {
          setState(() => _invertVolume = v);
          await _readerPrefs.setInvertVolume(v);
        },
        doubleTapZoom: _doubleTapZoomFactor,
        onDoubleTapZoomChanged: (v) {
          setState(() => _doubleTapZoomFactor =
              v.clamp(_minDoubleTapZoom, _maxDoubleTapZoom));
          _persistDisplayPrefs();
        },
        verticalPageGap: _verticalPageGap,
        onVerticalPageGapChanged: (v) {
          setState(() {
            _verticalPageGap = v.clamp(0.0, 32.0);
            _verticalPageHeights.clear();
            _invalidateVerticalExtent();
          });
          _persistDisplayPrefs();
        },
        cropBorders: _cropBorders,
        onCropBordersChanged: (v) async {
          setState(() => _cropBorders = v);
          await _readerPrefs.setCropBorders(v);
        },
        spreadMode: _spreadMode,
        onSpreadModeChanged: (v) async {
          setState(() {
            _spreadMode = v;
            if (v != ReaderSpreadMode.splitHalves) {
              _splitSpreadPages.clear();
            }
          });
          await _readerPrefs.setSpreadMode(v);
        },
        autoDownloadNext: _autoDownloadNext,
        autoDownloadWifiOnly: _autoDownloadWifiOnly,
        onAutoDownloadNextChanged: (v) async {
          setState(() => _autoDownloadNext = v);
          await _readerPrefs.setAutoDownloadNext(v);
          if (v) unawaited(_maybeAutoDownloadNextChapter(_chapterIndex));
        },
        onAutoDownloadWifiOnlyChanged: (v) async {
          setState(() => _autoDownloadWifiOnly = v);
          await _readerPrefs.setAutoDownloadWifiOnly(v);
        },
        pageTransitions: _pageTransitions,
        onPageTransitionsChanged: (v) async {
          setState(() => _pageTransitions = v);
          await _readerPrefs.setPageTransitions(v);
        },
        alwaysShowChapterTransition: _alwaysShowChapterTransition,
        onAlwaysShowChapterTransitionChanged: (v) async {
          final anchorChapter = _chapterIndex;
          final anchorPage = _pageIndex;
          setState(() => _alwaysShowChapterTransition = v);
          await _readerPrefs.setAlwaysShowChapterTransition(v);
          if (!mounted) return;
          if (_mode == ReaderMode.vertical) {
            _jumpVerticalTo(anchorPage);
          } else {
            final nextRaw = _chainLayout.rawIndexForPage(
              anchorChapter,
              anchorPage,
              spreadHalf: _activeSpreadHalf,
            );
            if (nextRaw != null && _pageController.hasClients) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_pageController.hasClients) return;
                _pageController.jumpToPage(nextRaw);
                _displayedRawIndex = nextRaw;
                _clearPagedStepTarget();
                _syncPagedZoomLock();
              });
            }
          }
        },
        controlsTapSensitivity: _controlsTapSensitivity,
        doubleTapZoomSpeed: _doubleTapZoomSpeed,
        pageTurnFeel: _pageTurnFeel,
        onControlsTapSensitivityChanged: (v) async {
          setState(() => _controlsTapSensitivity = v);
          await _readerPrefs.setControlsTapSensitivity(v);
        },
        onDoubleTapZoomSpeedChanged: (v) async {
          setState(() => _doubleTapZoomSpeed = v);
          await _readerPrefs.setDoubleTapZoomSpeed(v);
        },
        onPageTurnFeelChanged: (v) async {
          setState(() => _pageTurnFeel = v);
          await _readerPrefs.setPageTurnFeel(v);
        },
      );
    } finally {
      _isSettingsSheetOpen = false;
      if (mounted) {
        if (_tapZoneOverlayVisible) {
          _scheduleTapZoneOverlayFade();
        }
        if (_overlayVisible) {
          _showOverlay();
        }
      }
    }
  }

  /// Lands the vertical list on logical page [logical]'s real-page slot,
  /// retrying briefly while the list attaches. Anchoring inside the first
  /// page band is what keeps cold starts and mode switches away from the
  /// raw band-0 transition tiles.
  ///
  /// The jump is delegated to [_anchorVerticalLanding] because a freshly
  /// built list publishes no extent on its first layout: a single post-frame
  /// jump gets clamped away and the strip stays where the clamp left it.
  void _jumpVerticalTo(int logical) {
    final int target = logical.clamp(0, _currentPageCount - 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_mode != ReaderMode.vertical) {
        _switchingMode = false;
        return;
      }
      final start = _chainLayout.startRawIndexForChapter(_chapterIndex) ??
          _verticalLayout.backwardSlots;
      _verticalLandingRaw = start + target;
      _verticalMountAnchorRaw = start + target;
      _verticalLandingPending = true;
      _verticalLandingAttempts = 0;
      _verticalUserScrolledSinceMount = false;
      _lastVerticalScrollEvalOffset = null;
      _anchorVerticalLanding();
    });
  }

  /// Real scroll offset of raw tile [raw]'s top edge, when that tile is
  /// currently mounted.
  ///
  /// Tile heights are only estimates until a tile has been laid out: a
  /// downloaded chapter whose images are decoded from disk has no measured
  /// height and no persisted aspect ratio yet, so [VerticalListLayout.itemTop]
  /// can be off by hundreds of pixels per page. Reading the laid-out
  /// `RenderBox` back gives the exact offset instead of the estimate.
  double? _measuredVerticalTileOffset(int raw) {
    final ctx = _verticalTileContexts[raw];
    if (ctx == null || !ctx.mounted) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    final viewportBox =
        _verticalViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null ||
        !viewportBox.attached ||
        !viewportBox.hasSize) {
      return null;
    }
    if (!_verticalController.hasClients) return null;
    final top = box.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
    return _verticalController.offset + top;
  }

  /// Re-applies the chapter mount's landing offset until the strip really
  /// rests there.
  ///
  /// `ScrollController.initialScrollOffset` is consumed while the freshly
  /// keyed list still reports a zero extent, so the requested offset is
  /// clamped away on the first layout and never restored. The estimate can
  /// also simply be wrong: unmeasured pages fall back to a placeholder or a
  /// cached aspect ratio, and when the real pages turn out shorter the
  /// computed offset lands past the end of the content. Both cases used to
  /// leave the strip pinned to the bottom - on the trailing FINISHED tile.
  ///
  /// The landing therefore only completes once the target tile's own laid-out
  /// position agrees with the scroll offset; until then the mount stays
  /// "pending" and no tile is dispatched as the reader's position.
  void _anchorVerticalLanding() {
    final target = _verticalLandingRaw;
    if (target == null) return;
    if (_userDragging) {
      _verticalLandingRaw = null;
      _verticalLandingPending = false;
      _verticalLandingAttempts = 0;
      _switchingMode = false;
      return;
    }
    if (_mode != ReaderMode.vertical) {
      _verticalLandingRaw = null;
      _verticalLandingPending = false;
      _switchingMode = false;
      return;
    }
    final controller = _verticalController;
    if (!controller.hasClients || !controller.position.hasContentDimensions) {
      _retryVerticalLanding();
      return;
    }
    final position = controller.position;
    final measured = _measuredVerticalTileOffset(target);
    double desired;
    if (measured != null) {
      desired = measured;
    } else if (target == 1 && _backwardSlotCount == 1) {
      desired = _verticalSlotExtent;
    } else {
      int? minMounted;
      int? maxMounted;
      double totalMountedHeight = 0;
      int mountedCount = 0;
      for (final entry in _verticalTileContexts.entries) {
        final ctx = entry.value;
        if (!ctx.mounted) continue;
        final box = ctx.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) continue;
        final raw = entry.key;
        if (minMounted == null || raw < minMounted) minMounted = raw;
        if (maxMounted == null || raw > maxMounted) maxMounted = raw;
        totalMountedHeight += box.size.height;
        mountedCount++;
      }
      final avgMountedHeight = mountedCount > 0
          ? (totalMountedHeight / mountedCount)
          : _verticalSlotExtent;
      final stepBase = avgMountedHeight > 1.0
          ? avgMountedHeight
          : _verticalSlotExtent;
      final viewport = position.viewportDimension > 0
          ? position.viewportDimension
          : _verticalSlotExtent;
      final baseStep = viewport * 0.85;
      final minStep = baseStep * 0.5;
      if (minMounted != null && minMounted > target) {
        final distance = (minMounted - target).clamp(1, 20);
        final maxStep = distance > 3 ? viewport * 2.5 : baseStep;
        final step = (stepBase * distance).clamp(minStep, maxStep);
        desired = position.pixels - step;
      } else if (maxMounted != null && maxMounted < target) {
        final distance = (target - maxMounted).clamp(1, 20);
        final maxStep = distance > 3 ? viewport * 2.5 : baseStep;
        final step = (stepBase * distance).clamp(minStep, maxStep);
        desired = position.pixels + step;
      } else {
        desired = _verticalLayout.itemTop(target);
      }
    }
    final clamped =
        desired.clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((position.pixels - clamped).abs() > 1.0) {
      controller.jumpTo(clamped);
    }
    // Only a measured tile proves the landing: an accepted estimate just
    // means the offset was in range, not that the right page is on screen.
    final landed = measured != null &&
        (position.pixels - measured).abs() <= 1.0;
    if (!landed) {
      _retryVerticalLanding();
      return;
    }
    _displayedRawIndex = target;
    _verticalLandingRaw = null;
    if (!_verticalUserScrolledSinceMount) {
      _verticalMountAnchorRaw = target;
    }
    _verticalLandingPending = false;
    _verticalLandingAttempts = 0;
    _switchingMode = false;
    _lastVerticalScrollEvalOffset = null;
    // Map the tile that is now really on screen, once, with settled geometry.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onVerticalScroll(force: true);
    });
  }

  void _retryVerticalLanding() {
    // Generous budget: the first frames only carry the placeholder geometry,
    // and a downloaded chapter's images decode from disk asynchronously, so
    // the tile that proves the landing can take well over a dozen frames to
    // appear. Retrying is cheap (one jump) and stops as soon as it is exact.
    if (_verticalLandingAttempts++ >= 60) {
      _verticalLandingPending = false;
      _verticalLandingAttempts = 0;
      // Keep [_verticalLandingRaw]: the strip is still supposed to be on that
      // tile, and the scroll handler uses it to re-arm once the tiles that
      // were measured in the meantime make the landing reachable.
      _switchingMode = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _anchorVerticalLanding();
    });
  }

  /// Re-keys the per-index chapter caches onto a new chapter list.
  ///
  /// The chain - and therefore the vertical strip's geometry - is built from
  /// [_neighborUrls]. Dropping that cache shrinks the chain under the reader:
  /// a preloaded previous chapter disappears from the FRONT while the scroll
  /// offset still counts its pages, the list clamps to its new end, and the
  /// reader is parked on the trailing FINISHED tile. That is exactly what the
  /// offline remap (full catalog -> downloaded subset) used to do on every
  /// open, which is why the panel only appeared offline.
  ///
  /// Re-keying by chapter id keeps the same pages attached to the same
  /// chapters, so the chain does not change shape at all.
  void _rekeyChapterCaches(
    List<Chapter>? oldChapters,
    List<Chapter> newChapters,
  ) {
    int? remap(int? oldIndex) {
      if (oldChapters == null ||
          oldIndex == null ||
          oldIndex < 0 ||
          oldIndex >= oldChapters.length) {
        return null;
      }
      final id = oldChapters[oldIndex].id;
      final next = newChapters.indexWhere((c) => c.id == id);
      return next >= 0 ? next : null;
    }

    final urls = Map<int, List<List<String>>>.of(_neighborUrls);
    final loads = Map<int, Future<List<List<String>>>>.of(_chapterPageLoads);
    final deferred = Map<int, List<MihonPageRef>>.of(_deferredPageRefs);
    final resolving = Set<(int, int)>.of(_resolvingDeferredPages);
    final deferredErrors = Set<(int, int)>.of(_deferredPageErrors);
    final settled = Set<(int, int)>.of(_settledPages);
    final chainHeights = Map<(int, int), double>.of(_verticalChainHeights);
    final prevOriented = Set<int>.of(_prevOrientedTransitions);
    final splitSpreads = Set<(int, int)>.of(_splitSpreadPages);
    final controllers = Map<(int, int, int), MangaPageController>.of(
      _pagedControllers,
    );

    _neighborUrls.clear();
    _chapterPageLoads.clear();
    _deferredPageRefs.clear();
    _resolvingDeferredPages.clear();
    _deferredPageErrors.clear();
    _settledPages.clear();
    _verticalChainHeights.clear();
    _prevOrientedTransitions.clear();
    _splitSpreadPages.clear();
    _pagedControllers.clear();

    for (final entry in urls.entries) {
      final next = remap(entry.key);
      if (next != null) _neighborUrls[next] = entry.value;
    }
    for (final entry in loads.entries) {
      final next = remap(entry.key);
      if (next != null) _chapterPageLoads[next] = entry.value;
    }
    for (final entry in deferred.entries) {
      final next = remap(entry.key);
      if (next != null) _deferredPageRefs[next] = entry.value;
    }
    for (final pair in resolving) {
      final next = remap(pair.$1);
      if (next != null) _resolvingDeferredPages.add((next, pair.$2));
    }
    for (final pair in deferredErrors) {
      final next = remap(pair.$1);
      if (next != null) _deferredPageErrors.add((next, pair.$2));
    }
    for (final pair in settled) {
      final next = remap(pair.$1);
      if (next != null) _settledPages.add((next, pair.$2));
    }
    for (final entry in chainHeights.entries) {
      final next = remap(entry.key.$1);
      if (next != null) {
        _verticalChainHeights[(next, entry.key.$2)] = entry.value;
      }
    }
    for (final ch in prevOriented) {
      final next = remap(ch);
      if (next != null) _prevOrientedTransitions.add(next);
    }
    for (final pair in splitSpreads) {
      final next = remap(pair.$1);
      if (next != null) {
        _splitSpreadPages.add((next, pair.$2));
      }
    }
    for (final entry in controllers.entries) {
      final next = remap(entry.key.$1);
      if (next != null) {
        _pagedControllers[(next, entry.key.$2, entry.key.$3)] = entry.value;
      } else {
        entry.value.dispose();
      }
    }
    _committedPrevChapterIndex = remap(_committedPrevChapterIndex);
    if (_pageChunks.isNotEmpty &&
        _chapterIndex >= 0 &&
        _chapterIndex < newChapters.length) {
      _neighborUrls[_chapterIndex] = _pageChunks;
    }
  }

  /// Puts the strip back on the page it is already showing after the chapter
  /// list changed shape under it.
  ///
  /// [_rekeyChapterCaches] keeps the chain identical in the common case, but a
  /// chapter missing from the new list can still shift the geometry. Without
  /// this the strip keeps an offset that no longer addresses the current page,
  /// and Flutter clamps it to the end of the (now shorter) content.
  void _reanchorAfterChainChange() {
    if (_pages.isEmpty || _loadingPages) return;
    final raw = _chainLayout.rawIndexForPage(_chapterIndex, _pageIndex);
    if (raw == null) return;
    _displayedRawIndex = raw;
    if (_mode == ReaderMode.vertical) {
      _verticalLandingRaw = raw;
      if (!_verticalUserScrolledSinceMount) {
        _verticalMountAnchorRaw = raw;
      }
      _verticalLandingPending = true;
      _verticalLandingAttempts = 0;
      _lastVerticalScrollEvalOffset = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _anchorVerticalLanding();
      });
    } else if (_pageController.hasClients) {
      // Do not replace an attached PageController on an unchanged Key: Flutter
      // reuses the existing PagePosition and ignores the new `initialPage`,
      // leaving a shrunk chain clamped onto the trailing end screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _mode == ReaderMode.vertical) return;
        final settledRaw =
            _chainLayout.rawIndexForPage(_chapterIndex, _pageIndex) ?? raw;
        if (_pageController.hasClients) {
          _pageController.jumpToPage(settledRaw);
          _displayedRawIndex = settledRaw;
          _clearPagedStepTarget();
          _syncPagedZoomLock();
        }
      });
    } else {
      setState(() {
        _chapterMountGen++;
        _replacePageController(raw);
      });
    }
  }

  // ------------------------------------------------------------ index mapping

  /// Vertical-list tile extents: real pages keep the height of their
  /// image, transition slots fill the viewport so one can rest on a
  /// slot exactly like resting on a paged-mode slot page.
  ///
  /// The page height is only known once the tile is laid out, so the
  /// measured heights are collected in [_verticalPageHeights] and fed to
  /// the layout. Without them the scroll-to-index mapping drifts away
  /// from the real geometry and the end-of-strip trigger falls out of
  /// reach.
  ///
  /// Strip zoom is applied via a 2D matrix transformation viewport on the
  /// entire list, preserving smooth scrolling and continuous page alignment.
  /// Cached median page height, invalidated by [_verticalExtentRevision].
  ///
  /// The median is read far more often than it changes: `itemTop` asks for it
  /// once per page it walks past, and `_verticalLayout.chainPageExtent` asks
  /// again for every page without a measured height. Recomputing it meant
  /// copying and sorting the whole height list dozens of times per scroll
  /// frame - O(pages^2 log pages) on a multi-chapter chain. The revision is
  /// bumped by every writer of [_verticalPageHeights] and
  /// [_verticalChainHeights], so the cached value can never outlive its input.
  int _verticalExtentRevision = 0;
  int _cachedVerticalExtentRevision = -1;
  double _cachedVerticalExtentWidth = -1;
  double _cachedVerticalExtent = 0;

  double get _verticalPageExtent {
    final size = MediaQuery.sizeOf(context);
    final width = size.width;
    if (_cachedVerticalExtentRevision == _verticalExtentRevision &&
        _cachedVerticalExtentWidth == width) {
      return _cachedVerticalExtent;
    }
    final measured = <double>[
      for (final height in _verticalPageHeights)
        if (height > 0) height,
    ];
    if (measured.isEmpty) {
      _cachedVerticalExtent = defaultVerticalPagePlaceholderHeight(size);
    } else {
      measured.sort();
      _cachedVerticalExtent = measured[measured.length ~/ 2];
    }
    _cachedVerticalExtentRevision = _verticalExtentRevision;
    _cachedVerticalExtentWidth = width;
    return _cachedVerticalExtent;
  }

  /// Marks the cached median stale. Cheap enough to call from layout
  /// callbacks: it only bumps an int.
  void _invalidateVerticalExtent() {
    _verticalExtentRevision++;
  }

  double get _verticalSlotExtent => MediaQuery.sizeOf(context).height;

  /// Slot/page layout of the current chapter in vertical mode.
  ///
  /// The layout object itself is cheap to build (field assignment only); the
  /// cost this avoids is resolving [extent] once per layout instead of once
  /// per unknown page inside [VerticalListLayout.chainPageExtent].
  VerticalListLayout get _verticalLayout {
    final extent = _verticalPageExtent;
    return VerticalListLayout(
      chainLayout: _chainLayout,
      backwardSlots: _backwardSlotCount,
      pageCount: _currentPageCount,
      forwardSlots: _forwardSlotCount,
      pageExtent: extent,
      slotExtent: _verticalSlotExtent,
      pageExtents: _verticalPageHeights,
      chainPageExtent: (chIndex, pIndex) {
        final measured = _verticalChainHeights[(chIndex, pIndex)];
        if (measured != null && measured > 0) return measured;
        // Unmeasured pages (never laid out in this session -- e.g. the
        // pages above a resume point, or an entire previous chapter that
        // just joined the front of the chain) fall back to the persisted
        // per-URL aspect ratio, the same estimate the tile placeholder
        // itself uses, instead of the median page height. Median estimates
        // drift badly on tall strips and made the vertical indicator jump
        // chapters/pages after back-and-forth crossings.
        final chunks = _chunksFor(chIndex, pIndex);
        if (chunks.isNotEmpty && chunks.first.isNotEmpty) {
          final ratio = ReaderPageAspectRatioCache.peek(chunks.first);
          final width = MediaQuery.maybeSizeOf(context)?.width ?? 0;
          if (ratio != null && ratio.isFinite && ratio > 0 && width > 0) {
            return width * ratio + _verticalPageGap;
          }
        }
        return extent;
      },
    );
  }

  /// Records the rendered height of a vertical page tile.
  ///
  /// The value only feeds the scroll geometry, so it is stored without a
  /// rebuild: the cached median is invalidated and the layout recomputed on
  /// the next access.
  void _onVerticalTileHeight(int chapterIndex, int pageIndex, double height) {
    if (height <= 0 || pageIndex < 0) return;
    final isFailedPage =
        chapterIndex == _chapterIndex && _pageErrors.contains(pageIndex);
    if (!isFailedPage && _settledPages.contains((chapterIndex, pageIndex))) {
      final chunks = _chunksFor(chapterIndex, pageIndex);
      if (chunks.isNotEmpty && chunks.first.isNotEmpty) {
        final width = MediaQuery.maybeSizeOf(context)?.width ?? 0.0;
        final contentHeight = height - _verticalPageGap;
        if (width > 0 && contentHeight > 0) {
          ReaderPageAspectRatioCache.record(
            chunks.first,
            width: width,
            height: contentHeight,
          );
        }
      }
    }
    var changed = false;
    if (_verticalChainHeights[(chapterIndex, pageIndex)] != height) {
      _verticalChainHeights[(chapterIndex, pageIndex)] = height;
      _invalidateVerticalExtent();
      changed = true;
    }
    if (chapterIndex != _chapterIndex) {
      if (changed) _scheduleVerticalIndicatorReeval();
      return;
    }
    while (_verticalPageHeights.length <= pageIndex) {
      _verticalPageHeights.add(0);
    }
    if (_verticalPageHeights[pageIndex] == height) {
      if (changed) _scheduleVerticalIndicatorReeval();
      return;
    }
    _verticalPageHeights[pageIndex] = height;
    _invalidateVerticalExtent();
    _scheduleVerticalIndicatorReeval();
  }

  bool _verticalReevalScheduled = false;

  /// Key on the vertical `ListView` (inside the pinch-zoom `Transform`) so
  /// mounted tiles can be measured in untransformed viewport coordinates.
  /// Recreated on every chapter remount (`_applyPages`) so Flutter never
  /// reparents a stale `ListView` subtree across `_chapterMountGen` changes.
  GlobalKey _verticalViewportKey = GlobalKey();

  /// Currently mounted vertical `ListView` items keyed by raw chain index.
  /// `ListView.builder` only mounts tiles inside the viewport + cache extent
  /// (~4-10 items), so scanning this map is O(visible tiles).
  final Map<int, BuildContext> _verticalTileContexts = <int, BuildContext>{};

  void _registerVerticalTile(int rawIndex, BuildContext tileContext) {
    _verticalTileContexts[rawIndex] = tileContext;
  }

  void _unregisterVerticalTile(int rawIndex, BuildContext tileContext) {
    if (identical(_verticalTileContexts[rawIndex], tileContext)) {
      _verticalTileContexts.remove(rawIndex);
    }
  }

  /// Resolves the raw chain index currently on screen by inspecting the real
  /// laid-out `RenderBox` bounds of mounted vertical tiles relative to the
  /// `ListView` viewport (Mihon `LinearLayoutManager` equivalent).
  ///
  /// Eliminates cumulative height-sum drift from unmeasured pages above a
  /// resume point, prepended previous chapters, or async image decode resizes.
  int? _visibleVerticalRawIndex() {
    if (_verticalTileContexts.isEmpty) return null;
    final viewportBox =
        _verticalViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.hasSize) return null;
    final viewportHeight = viewportBox.size.height;
    if (viewportHeight <= 0) return null;

    // Match Mihon WebtoonViewer's `findFirstVisibleItemPosition()`: the first
    // tile intersecting the top edge of the viewport (1px inside to avoid
    // boundary ties) is the active item. Uses real RenderBox bounds rather
    // than cumulative height sums, so unmeasured pages above a resume point or
    // prepended chapter can never drift the indicator.
    const anchorY = 1.0;

    int? anchorHit;
    int? bestOverlapRaw;
    double bestOverlap = -1.0;

    for (final entry in _verticalTileContexts.entries) {
      final ctx = entry.value;
      if (!ctx.mounted) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final topLeft = box.localToGlobal(Offset.zero, ancestor: viewportBox);
      final top = topLeft.dy;
      final bottom = top + box.size.height;
      if (bottom <= 0 || top >= viewportHeight) continue;

      if (top <= anchorY && bottom > anchorY) {
        anchorHit = entry.key;
        break;
      }
      final overlap = math.min(bottom, viewportHeight) - math.max(top, 0.0);
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        bestOverlapRaw = entry.key;
      }
    }
    return anchorHit ?? bestOverlapRaw;
  }

  /// Re-maps the current scroll offset once tile heights change. Images
  /// decode asynchronously, so a tile can resize (placeholder -> real
  /// aspect height) while the reader is stationary: without this the
  /// X/X indicator kept reporting the page mapped from the OLD geometry
  /// until the next scroll. Coalesced to one evaluation per frame.
  void _scheduleVerticalIndicatorReeval() {
    if (_mode != ReaderMode.vertical || _verticalReevalScheduled) return;
    _verticalReevalScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _verticalReevalScheduled = false;
      if (mounted) _onVerticalScroll(force: true);
    });
  }

  /// Approximate logical page for scroll mode: whatever tile is visibly
  /// active in the viewport, mapped out of slot coordinates and clamped onto
  /// the real pages (used when leaving vertical mode so the paged gallery
  /// can re-land on the same spot).
  int _estimateVerticalPage() {
    if (!_verticalController.hasClients || _pages.isEmpty) return 0;
    final raw = _visibleVerticalRawIndex() ??
        _verticalLayout.itemAt(_verticalController.offset);
    final item = _chainLayout.resolve(raw);
    return item.isPage ? item.pageIndex : 0;
  }

  bool _isChapterDownloaded(Chapter chapter) {
    final store = _resolveDownloadStore();
    if (store == null) return false;
    return store.isDownloaded(_bookmarkKey, chapter.id);
  }

  DownloadStore? _resolveDownloadStore() {
    if (mounted) {
      try {
        final service = context.read<DownloadService?>();
        if (service != null) return service.store;
      } catch (_) {}
    }
    return DownloadAwareCacheManager.instance?.store;
  }

  List<Chapter> _filterReadingChapters(List<Chapter> raw) {
    return filterChaptersForReading(
      raw,
      hiddenOrigins: _hiddenOrigins,
      downloadedOnly: _downloadedOnly,
      isDownloaded: _isChapterDownloaded,
    );
  }

  String _emptyFilterMessage() {
    if (_downloadedOnly && _hiddenOrigins.isNotEmpty) {
      return 'No downloaded chapters match your active Chapter view filters.';
    }
    if (_downloadedOnly) {
      return 'No downloaded chapters match your Chapter view filter.';
    }
    return 'No chapters match your active Chapter view filters.';
  }

  // ---------------------------------------------------------------- loading

  Future<void> _loadChapters() async {
    if (widget.hiddenOrigins == null || widget.downloadedOnly == null) {
      final prefs = ChapterViewPreferencesStore();
      await prefs.load();
      if (!mounted) return;
      final saved = prefs.get(_bookmarkKey);
      _hiddenOrigins = widget.hiddenOrigins ?? saved.hiddenOrigins;
      _downloadedOnly = widget.downloadedOnly ?? saved.downloadedOnly;
      if (_chapters != null && _chapters!.isNotEmpty) {
        final refiltered = _filterReadingChapters(_chapters!);
        _chapters = refiltered.isNotEmpty ? refiltered : null;
      }
    }

    // Mihon-style cold open: when the caller did not hand us a pre-resolved
    // chapter list (Library, Continue Reading, notifications, deep links),
    // seed from SQLite (`ChapterStore`) first so page 1 can start fetching
    // immediately while the source chapter list refreshes in the background.
    var openedFromChapterStore = false;
    if (_chapters == null && _bookmarkKey.isNotEmpty) {
      try {
        final cachedRaw = await _chapterStore.cachedChaptersFor(_bookmarkKey);
        if (!mounted) return;
        if (cachedRaw.isNotEmpty) {
          final filteredCached = _filterReadingChapters(cachedRaw);
          if (filteredCached.isNotEmpty &&
              _canEarlyOpenFromCachedChapters(filteredCached)) {
            _allChapters = cachedRaw;
            _chapters = filteredCached;
            openedFromChapterStore = true;
          }
        }
      } catch (_) {
        // Best-effort SQLite read; fall through to the live source fetch.
      }
    }

    if (_chapters == null) {
      setState(() {
        _error = null;
        _errorTitle = null;
        _errorIsOffline = false;
        _pages = const [];
        _pageError = null;
        _pageErrorTitle = null;
        _pageErrorIsOffline = false;
        _resumeAttempted = false;
      });
    }

    // Wait for local mode & display prefs (fast local SharedPreferences reads,
    // zero network) before mounting the initial chapter so `_openChapter` /
    // `_applyPages` never run synchronously inside `initState()` or race with
    // an immediate `LTR -> Vertical` / `displayCutout` switch on Frame 1.
    await _initialPrefsFuture.catchError((Object _) {});
    if (!mounted) return;

    // Detail or ChapterStore already holds this title's chapter list, so open
    // the resume chapter before the list round-trip. Wait for the opening page
    // to settle before refreshing the chapter list in the background so Page 1
    // never competes with a redundant HTML scrape or rate-limit slot.
    Future<void>? earlyOpen;
    if (_chapters != null && _chapters!.isNotEmpty) {
      earlyOpen = _openChapter(_resolveStartIndex(_chapters!));
      await earlyOpen.catchError((Object _) {});
      if (!mounted) return;
      await _waitForActivePageSettled();
      if (!mounted) return;
      // When DetailScreen already passed fresh chapters (or ChapterStore
      // opened the chapter cleanly), let the initial reading window finish
      // loading before issuing a background chapter-list scrape. Skip the
      // stagger if the early open errored so stale-memo recovery stays instant.
      if (isProductionBinding(WidgetsBinding.instance) && _pageError == null) {
        final hasFreshInitialChapters =
            widget.initialChapters != null && widget.initialChapters!.isNotEmpty;
        await Future<void>.delayed(
          Duration(milliseconds: hasFreshInitialChapters ? 1200 : 500),
        );
        if (!mounted) return;
        if (_mode != ReaderMode.vertical) {
          await _waitForPagerIdle();
          if (!mounted) return;
        }
      }
    }

    var sourceReturnedChapters = false;
    try {
      final List<Chapter> chapters;
      if (widget.entry != null) {
        chapters = await _source.chapters(widget.entry!);
      } else {
        throw Exception('No readable source entry provided for this title.');
      }
      if (!mounted) return;
      if (chapters.isNotEmpty) {
        sourceReturnedChapters = true;
        _allChapters = chapters;
        unawaited(_waitForPagerIdle().then((_) {
          if (mounted) {
            unawaited(_chapterStore.syncSourceChapters(_bookmarkKey, chapters));
          }
        }));
        final filtered = _filterReadingChapters(chapters);
        if (filtered.isEmpty) {
          setState(() {
            _chapters = const [];
            _loadedOffline = false;
            _error = _emptyFilterMessage();
          });
          return;
        }
        final openId = _chapters != null && _chapterIndex < _chapters!.length
            ? _chapters![_chapterIndex].id
            : null;
        final previousIndex = _chapterIndex;
        final listChanged = _chapters == null ||
            _chapters!.length != filtered.length ||
            (openId != null &&
                filtered.indexWhere((c) => c.id == openId) != previousIndex);
        if (earlyOpen != null && !listChanged && !_loadedOffline && _error == null) {
          // Identical chapter list while already online: refresh metadata
          // silently without triggering a full ReaderScreen rebuild mid-read.
          _chapters = filtered;
        } else {
          if (earlyOpen != null && _mode != ReaderMode.vertical && !_pagerIdle) {
            await _waitForPagerIdle();
            if (!mounted) return;
          }
          var appliedListChanged = false;
          setState(() {
            final liveOpenId =
                _chapters != null && _chapterIndex < _chapters!.length
                    ? _chapters![_chapterIndex].id
                    : openId;
            final livePrevIndex = _chapterIndex;
            final liveOldChapters = _chapters;
            final remapped = liveOpenId != null
                ? filtered.indexWhere((c) => c.id == liveOpenId)
                : -1;
            appliedListChanged = liveOldChapters == null ||
                liveOldChapters.length != filtered.length ||
                (liveOpenId != null && remapped != livePrevIndex);
            _chapters = filtered;
            _loadedOffline = false;
            _error = null;
            _errorTitle = null;
            _errorIsOffline = false;
            if (remapped >= 0) {
              _chapterIndex = remapped;
              if (_baseChapterIndex == livePrevIndex) {
                _baseChapterIndex = remapped;
              }
            }
            // Chapter indices shift when the offline-only list expands to the
            // full online one, so the index-keyed caches have to move with it -
            // but re-keyed, not dropped: dropping them removes preloaded
            // chapters from the chain and clamps the strip to its end.
            if (appliedListChanged) {
              _rekeyChapterCaches(liveOldChapters, filtered);
            }
          });
          if (appliedListChanged) _reanchorAfterChainChange();
        }
      } else if (_source.id != 'local' && _knownOfflineSync() == true) {
        // Some extensions return an empty list instead of throwing when
        // offline; fall through to the offline DownloadStore collapse path.
        throw const SocketException('Offline');
      }
    } catch (e) {
      // Offline fallback: when online source fails or throws, check if
      // chapters are downloaded in DownloadStore.
      final downloadStore = _resolveDownloadStore();
      final offlineRaw =
          downloadStore?.chaptersFor(_bookmarkKey) ?? const <Chapter>[];
      final offlineChapters = _filterReadingChapters(offlineRaw);
      if (offlineChapters.isNotEmpty) {
        if (!mounted) return;
        // When opened offline with a full-catalog `initialChapterIndex` and no
        // `initialChapters`, resolve the target chapter ID from the cached
        // full catalog first so `_resolveStartIndex` maps to the exact
        // downloaded chapter instead of clamping into the smaller subset.
        if (_initialTargetChapterId == null &&
            widget.initialChapterIndex != null) {
          final catalog = downloadStore?.catalogChaptersFor(_bookmarkKey) ??
              const <Chapter>[];
          final idx = widget.initialChapterIndex!;
          if (idx >= 0 && idx < catalog.length) {
            _initialTargetChapterId = catalog[idx].id;
          }
        }
        var reopenOfflineChapter = false;
        var listChanged = false;
        setState(() {
          final openId = (_pages.isNotEmpty || _loadingPages) &&
                  _chapters != null &&
                  _chapterIndex >= 0 &&
                  _chapterIndex < _chapters!.length
              ? _chapters![_chapterIndex].id
              : _initialTargetChapterId;
          final previousIndex = _chapterIndex;
          final oldChapters = _chapters;
          final remapped = openId != null
              ? offlineChapters.indexWhere((c) => c.id == openId)
              : -1;
          listChanged = _chapters == null ||
              _chapters!.length != offlineChapters.length ||
              (remapped >= 0 && remapped != previousIndex);
          _allChapters ??= offlineRaw;
          _chapters = offlineChapters;
          _loadedOffline = true;
          _error = null;
          _errorTitle = null;
          _errorIsOffline = false;
          if (remapped >= 0) {
            _chapterIndex = remapped;
            if (_baseChapterIndex == previousIndex ||
                _baseChapterIndex >= offlineChapters.length) {
              _baseChapterIndex = remapped;
            }
          } else if (_chapterIndex >= offlineChapters.length) {
            // Never clamp onto the LAST downloaded chapter: that relabels the
            // reader with a chapter whose pages are not the ones on screen, so
            // the header, the page counter and every later progress write all
            // describe the wrong chapter - and the position ends up parked at
            // the end of the list, on the FINISHED tile.
            _chapterIndex = 0;
            _baseChapterIndex = 0;
            reopenOfflineChapter = true;
          }
          // Chapter indices shift when the full catalog collapses onto the
          // downloaded-only subset. The caches must move with them - but
          // re-keyed, not dropped: clearing them removes the preloaded
          // previous chapter from the FRONT of the chain while the scroll
          // offset still counts its pages, so the list clamps to its new end
          // and the reader lands on the trailing FINISHED tile.
          if (listChanged) {
            _rekeyChapterCaches(oldChapters, offlineChapters);
          }
        });
        if (listChanged) _reanchorAfterChainChange();
        if (reopenOfflineChapter) {
          // The pages on screen belong to a chapter that is not downloaded, so
          // the reader has to actually load the one it now claims to show.
          unawaited(_openChapter(0));
        }
      } else if (offlineRaw.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _chapters = const [];
          _loadedOffline = true;
          _error = _emptyFilterMessage();
          _errorTitle = null;
          _errorIsOffline = false;
        });
        return;
      } else if (_chapters == null || _chapters!.isEmpty) {
        final knownOffline =
            _source.id == 'local' ? false : _knownOfflineSync();
        final offline = knownOffline == true;
        final rawMessage = e.toString().replaceFirst('Exception: ', '');
        if (!mounted) return;
        setState(() {
          _errorIsOffline = offline;
          _errorTitle = offline ? 'No chapter downloaded' : null;
          _error = offline
              ? "You're offline. Download chapters to read this title offline."
              : rawMessage;
        });
        final looksLikeHttpResponse = rawMessage.contains('403') ||
            rawMessage.toLowerCase().contains('cloudflare');
        if (knownOffline == null &&
            _source.id != 'local' &&
            !looksLikeHttpResponse) {
          unawaited(_refineChaptersOfflineErrorIfNeeded());
        }
        if (_pendingOnlineRecovery) {
          _pendingOnlineRecovery = false;
          unawaited(_onConnectivityRestored());
        }
        return;
      }
    }

    if (!mounted) return;
    if (_chapters == null || _chapters!.isEmpty) {
      if (sourceReturnedChapters) {
        setState(() {
          _error = _emptyFilterMessage();
          _errorTitle = null;
          _errorIsOffline = false;
        });
        return;
      }
      final downloadStore = _resolveDownloadStore();
      final offlineRaw =
          downloadStore?.chaptersFor(_bookmarkKey) ?? const <Chapter>[];
      final offlineChapters = _filterReadingChapters(offlineRaw);
      if (offlineChapters.isNotEmpty) {
        // When opened with a full-catalog `initialChapterIndex` and no
        // `initialChapters`, resolve the target chapter ID from the cached
        // full catalog first so `_resolveStartIndex` maps to the exact
        // downloaded chapter instead of indexing a catalog offset into the
        // smaller downloaded-only list.
        if (_initialTargetChapterId == null &&
            widget.initialChapterIndex != null) {
          final catalog = downloadStore?.catalogChaptersFor(_bookmarkKey) ??
              const <Chapter>[];
          final idx = widget.initialChapterIndex!;
          if (idx >= 0 && idx < catalog.length) {
            _initialTargetChapterId = catalog[idx].id;
          }
        }
        setState(() {
          _allChapters ??= offlineRaw;
          _chapters = offlineChapters;
          _loadedOffline = true;
        });
      } else if (offlineRaw.isNotEmpty) {
        setState(() {
          _error = _emptyFilterMessage();
          _errorTitle = null;
          _errorIsOffline = false;
        });
        return;
      } else {
        final knownOffline =
            _source.id == 'local' ? false : _knownOfflineSync();
        final offline = knownOffline == true;
        if (!mounted) return;
        setState(() {
          _errorIsOffline = offline;
          _errorTitle = offline ? 'No chapter downloaded' : null;
          _error = offline
              ? "You're offline. Download chapters to read this title offline."
              : 'No English chapters available for this title.';
        });
        if (knownOffline == null && _source.id != 'local') {
          unawaited(_refineChaptersOfflineErrorIfNeeded());
        }
        if (_pendingOnlineRecovery) {
          _pendingOnlineRecovery = false;
          unawaited(_onConnectivityRestored());
        }
        return;
      }
    }

    // The early open already painted the chapter (or is still fetching it).
    if (earlyOpen != null) {
      if (_pages.isEmpty && _pageError == null) await earlyOpen;
      if (!mounted) return;
      if (_pages.isNotEmpty) return;
      // If a cached chapter from ChapterStore failed (e.g. a legacy pre-v5 row
      // lacking `memo`) and the background refresh returned fresh chapters,
      // retry once with the fresh chapter metadata before surfacing an error.
      if (openedFromChapterStore &&
          sourceReturnedChapters &&
          _pageError != null &&
          _chapterIndex >= 0 &&
          _chapterIndex < _chapters!.length) {
        await _openChapter(_chapterIndex);
        return;
      }
      if (_pageError != null) return;
    }

    final start = _resolveStartIndex(_chapters!);
    await _openChapter(start);
  }

  /// Ensures a cold open from SQLite only starts early when the cached rows
  /// actually contain the requested or resumed chapter (so a sparse 1-row
  /// table cannot briefly open the wrong chapter before the network list lands).
  bool _canEarlyOpenFromCachedChapters(List<Chapter> cached) {
    if (cached.isEmpty) return false;
    final explicitId = widget.initialChapterId;
    if (explicitId != null && explicitId.isNotEmpty) {
      return cached.any((c) => c.id == explicitId);
    }
    final explicit = widget.initialChapterIndex;
    if (explicit != null) {
      return explicit >= 0 && explicit < cached.length;
    }
    final bookmark =
        context.read<BookmarkProvider>().progressFor(_bookmarkKey);
    if (bookmark == null) return true;
    final targetId = bookmark.pinnedChapterId.isNotEmpty
        ? bookmark.pinnedChapterId
        : bookmark.lastChapterId;
    if (targetId.isEmpty) return true;
    return cached.any((c) => c.id == targetId);
  }

  /// Automatically recovers when the device transitions from offline -> online
  /// while the reader is open: refreshes an offline-only chapter list without
  /// disrupting the active page, clears stale index-keyed caches, preloads
  /// newly reachable neighbors, and retries any failed chapter or page loads.
  Future<void> _onConnectivityRestored() async {
    if (!mounted) return;
    final chaptersStillLoading = _chapters == null && _error == null;
    if (chaptersStillLoading || _loadingPages) {
      _pendingOnlineRecovery = true;
      return;
    }
    _pendingOnlineRecovery = false;
    var chapterRefreshFailed = false;
    if ((_loadedOffline || _error != null) && widget.entry != null) {
      try {
        final fresh = await _source.chapters(widget.entry!);
        if (!mounted || fresh.isEmpty) return;
        _onlineSettleRetryTimer?.cancel();
        _didOnlineSettleRetry = false;
        _allChapters = fresh;
        unawaited(_chapterStore.syncSourceChapters(_bookmarkKey, fresh));
        final filtered = _filterReadingChapters(fresh);
        if (filtered.isEmpty) {
          setState(() {
            _chapters = const [];
            _loadedOffline = false;
            _error = _emptyFilterMessage();
          });
          return;
        }
        final oldChapters = _chapters;
        setState(() {
          final openId = oldChapters != null &&
                  _chapterIndex >= 0 &&
                  _chapterIndex < oldChapters.length
              ? oldChapters[_chapterIndex].id
              : null;
          final previousIndex = _chapterIndex;
          _chapters = filtered;
          _loadedOffline = false;
          _error = null;
          _errorTitle = null;
          _errorIsOffline = false;
          if (openId != null) {
            final remapped = filtered.indexWhere((c) => c.id == openId);
            if (remapped >= 0) {
              _chapterIndex = remapped;
              if (_baseChapterIndex == previousIndex) {
                _baseChapterIndex = remapped;
              }
            }
          }
          _rekeyChapterCaches(oldChapters, filtered);
        });
        _reanchorAfterChainChange();
        if (_pages.isEmpty) {
          await _openChapter(_chapterIndex);
        } else {
          unawaited(_preloadNeighbors(_chapterIndex));
        }
      } catch (_) {
        // Android can emit onConnectivityChanged milliseconds before DNS and
        // routing settle; schedule one bounded retry while still online.
        chapterRefreshFailed = true;
      }
    }
    if (!mounted) return;
    if (_pageError != null) {
      await _openChapter(_chapterIndex);
    } else if (_pageErrors.isNotEmpty) {
      for (final p in _pageErrors.toList()) {
        unawaited(_retryPage(p));
      }
    }
    if (mounted &&
        (chapterRefreshFailed || _pageError != null) &&
        !_didOnlineSettleRetry &&
        _knownOfflineSync() == false) {
      _didOnlineSettleRetry = true;
      _onlineSettleRetryTimer?.cancel();
      _onlineSettleRetryTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) unawaited(_onConnectivityRestored());
      });
    }
  }

  /// Stable bookmark identity for this reading session.
  String get _bookmarkKey {
    final entry = widget.entry;
    if (entry != null) {
      return Bookmark.keyFor(prefix: _source.keyPrefix, key: entry.key);
    }
    return Bookmark.keyFor(malId: widget.manga!.id);
  }

  String get _title =>
      widget.entry?.title ?? widget.manga?.displayTitle ?? '';

  /// Where to start reading: an explicit deep link wins (including index 0,
  /// e.g. tapping the newest chapter), otherwise resume from the saved
  /// bookmark so reopening a title lands on the latest read. A pinned
  /// chapter outranks the last-read one (see [resolveResumeIndex]).
  int _resolveStartIndex(List<Chapter> chapters) {
    final targetId = _initialTargetChapterId;
    if (targetId != null) {
      final matched = chapters.indexWhere((c) => c.id == targetId);
      if (matched >= 0) return matched;
    }
    final explicit = widget.initialChapterIndex;
    if (explicit != null) {
      return explicit.clamp(0, chapters.length - 1);
    }
    final bookmark =
        context.read<BookmarkProvider>().progressFor(_bookmarkKey);
    if (bookmark == null) return 0;
    return resolveFilteredResumeIndex(
      filteredChapters: chapters,
      allChapters: _allChapters ?? chapters,
      pinnedChapterId: bookmark.pinnedChapterId,
      pinnedChapterIndex: bookmark.pinnedChapterIndex,
      lastChapterId: bookmark.lastChapterId,
      lastChapterIndex: bookmark.lastChapterIndex,
    );
  }

  bool _chainShiftPending = false;
  bool _suppressVerticalEvalAfterChainJump = false;

  /// Previous-chapter index currently committed to the front of [_chainLayout].
  ///
  /// Kept separate from [_neighborUrls] so finishing a background previous-
  /// chapter fetch never mutates [_chainLayout] mid-swipe; the front shift is
  /// committed only once the pager is idle and no finger drag is active.
  int? _committedPrevChapterIndex;

  /// Chapter indices `c` whose trailing inter-chapter transition (`c -> c+1`)
  /// is currently oriented as **PREVIOUS** (`Previous: Ch c / Current: Ch c+1`)
  /// instead of **FINISHED** (`Finished Ch c / Next: Ch c+1`).
  ///
  /// Uses Mihon-style 2-page hysteresis so crossing a chapter boundary does
  /// not immediately flip-flop the adjacent transition tile on Page 1:
  /// - Moving forward into `c+1`: flips `c` to PREVIOUS once the reader lands
  ///   on page 2 (`pageIndex >= 1`), or immediately for a 1-page chapter.
  /// - Moving backward into `c`: flips `c` back to FINISHED once the reader
  ///   lands 2 pages back (`pageIndex <= totalPages - 2`), or immediately for
  ///   a 1-page chapter.
  final Set<int> _prevOrientedTransitions = <int>{};

  bool _updateTransitionOrientation(
    int chapterIndex,
    int pageIndex,
    int totalPages,
  ) {
    var changed = false;
    if (chapterIndex > 0 && (pageIndex >= 1 || totalPages <= 1)) {
      if (_prevOrientedTransitions.add(chapterIndex - 1)) {
        changed = true;
      }
    }
    if (totalPages <= 1 || pageIndex <= totalPages - 2) {
      if (_prevOrientedTransitions.remove(chapterIndex)) {
        changed = true;
      }
    }
    return changed;
  }

  /// Triggers a lightweight rebuild when a neighbouring chapter is added to
  /// [_neighborUrls] so `PageView` / `ListView` `itemCount` never lags behind
  /// [_chainLayout].
  ///
  /// When the PREVIOUS chapter joins the front of the chain, every following
  /// raw index shifts by its page count (+ transition). Rebuilding naively
  /// would leave the pager/list at the same pixels showing a different item
  /// (the visible jump Mihon avoids by holding chapter updates until idle
  /// and remapping to the same item, `PagerItems.setChapters`). Because
  /// [_committedPrevChapterIndex] gates front insertion, [_chainLayout] stays
  /// 100% in sync with the live pager during drags and only shifts once idle.
  void _notifyChapterChainUpdated() {
    if (!mounted) return;
    final chapters = _chapters;
    final totalChapters = chapters?.length ?? 0;
    final base = totalChapters > 0
        ? _baseChapterIndex.clamp(0, totalChapters - 1)
        : 0;
    final prevIndex = base - 1;
    final needsFrontInsert = totalChapters > 0 &&
        prevIndex >= 0 &&
        _committedPrevChapterIndex != prevIndex &&
        (_neighborUrls[prevIndex]?.isNotEmpty ?? false);
    if (!needsFrontInsert) {
      void rebuildChain() {
        if (!mounted) return;
        if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
          });
        } else {
          setState(() {});
        }
      }
      final raw = _displayedRawIndex;
      final atFinishedSlot =
          raw != null && _chainLayout.resolve(raw).isFinishedInfo;
      if (_mode != ReaderMode.vertical &&
          !atFinishedSlot &&
          (!_pagerIdle || _userDragging)) {
        _whenPagerIdle(rebuildChain, coalesce: false);
      } else {
        rebuildChain();
      }
      return;
    }
    if (_chainShiftPending) return;
    _chainShiftPending = true;

    void applyShift() {
      if (!mounted) {
        _chainShiftPending = false;
        return;
      }
      if (_switchingChapter ||
          _switchingMode ||
          _verticalLandingPending ||
          _userDragging ||
          !_pagerIdle) {
        _whenPagerIdle(applyShift, coalesce: false);
        return;
      }
      _chainShiftPending = false;
      final activeChapters = _chapters;
      if (activeChapters == null || activeChapters.isEmpty) return;
      final currentBase =
          _baseChapterIndex.clamp(0, activeChapters.length - 1);
      final targetPrev = currentBase - 1;
      if (targetPrev < 0 ||
          _committedPrevChapterIndex == targetPrev ||
          !(_neighborUrls[targetPrev]?.isNotEmpty ?? false)) {
        return;
      }
      final oldLayout = _chainLayout;
      final displayedRaw = _displayedRawIndex ??
          oldLayout.rawIndexForPage(_chapterIndex, _pageIndex) ??
          0;
      final item = oldLayout.resolve(displayedRaw);
      if (_mode == ReaderMode.vertical) {
        _suppressVerticalEvalAfterChainJump = true;
        _verticalLandingPending = true;
        _verticalLandingAttempts = 0;
      }
      int? resolvedNewRaw;
      setState(() {
        _committedPrevChapterIndex = targetPrev;
        final nextLayout = _chainLayout;
        if (item.isPage) {
          resolvedNewRaw = nextLayout.rawIndexForPage(
            item.chapterIndex,
            item.pageIndex,
            spreadHalf: item.spreadHalf ?? 0,
          );
        } else if (item.isPrevInfo) {
          // The old raw-0 PREVIOUS slot sat directly before [currentBase].
          // After prepending [targetPrev], that same boundary is [targetPrev]'s
          // trailing finishedInfo slot (rendered as PREVIOUS via
          // _prevOrientedTransitions). When `alwaysShowChapterTransition` is
          // false and there is no gap, fall back to the boundary page instead
          // of raw 0 (which now points BEFORE [targetPrev] or to START OF BOOK).
          final prevPages = _neighborUrls[targetPrev];
          resolvedNewRaw = nextLayout.rawIndexForSlotKind(
                EdgeSlotKind.finishedInfo,
                targetPrev,
              ) ??
              (prevPages != null && prevPages.isNotEmpty
                  ? nextLayout.rawIndexForPage(targetPrev, prevPages.length - 1)
                  : null) ??
              nextLayout.rawIndexForPage(currentBase, 0);
        } else {
          resolvedNewRaw = nextLayout.rawIndexForSlotKind(
            item.slotKind,
            item.chapterIndex,
          );
        }
        // In paged mode, shift PagePosition's scroll offset silently BEFORE
        // the rebuilt PageView paints so Frame T lands straight on `newRaw`
        // without a 1-frame flash of [targetPrev] page 0 or wasted decodes.
        if (_mode != ReaderMode.vertical &&
            resolvedNewRaw != null &&
            _pageController.hasClients &&
            _pageController.position.hasViewportDimension) {
          final width = _pageController.position.viewportDimension;
          if (width > 0) {
            _pageController.position.correctPixels(resolvedNewRaw! * width);
            _clearPagedStepTarget();
            _displayedRawIndex = resolvedNewRaw;
          }
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final layout = _chainLayout;
        final int? newRaw;
        if (item.isPage) {
          newRaw = layout.rawIndexForPage(
            item.chapterIndex,
            item.pageIndex,
            spreadHalf: item.spreadHalf ?? 0,
          );
        } else if (item.isPrevInfo) {
          final prevPages = _neighborUrls[targetPrev];
          newRaw = layout.rawIndexForSlotKind(
                EdgeSlotKind.finishedInfo,
                targetPrev,
              ) ??
              (prevPages != null && prevPages.isNotEmpty
                  ? layout.rawIndexForPage(targetPrev, prevPages.length - 1)
                  : null) ??
              layout.rawIndexForPage(currentBase, 0);
        } else {
          newRaw = layout.rawIndexForSlotKind(item.slotKind, item.chapterIndex);
        }
        if (newRaw == null) {
          if (_mode == ReaderMode.vertical) {
            _suppressVerticalEvalAfterChainJump = false;
            _verticalLandingPending = false;
          }
          return;
        }
        if (_mode == ReaderMode.vertical) {
          if (_verticalController.hasClients) {
            final pos = _verticalController.position;
            _suppressVerticalEvalAfterChainJump = true;
            _verticalLandingRaw = newRaw;
            if (!_verticalUserScrolledSinceMount) {
              _verticalMountAnchorRaw = newRaw;
            }
            _verticalLandingPending = true;
            _verticalLandingAttempts = 0;
            final targetOffset = _verticalLayout.itemTop(newRaw).clamp(
                  pos.minScrollExtent,
                  pos.maxScrollExtent,
                );
            _verticalController.jumpTo(targetOffset);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _suppressVerticalEvalAfterChainJump = false;
              if (mounted) _anchorVerticalLanding();
            });
          } else {
            _suppressVerticalEvalAfterChainJump = false;
            _verticalLandingPending = false;
          }
        } else if (_pageController.hasClients) {
          final livePage = _pageController.page;
          if (livePage == null || (livePage - newRaw).abs() > 0.01) {
            _pageController.jumpToPage(newRaw);
          }
          _clearPagedStepTarget();
        }
        _displayedRawIndex = newRaw;
        _syncPagedZoomLock();
      });
    }

    if (_pagerIdle &&
        !_userDragging &&
        !_switchingChapter &&
        !_switchingMode &&
        !_verticalLandingPending) {
      applyShift();
    } else {
      _whenPagerIdle(applyShift, coalesce: false);
    }
  }

  /// Single-flight page-list loader keyed by chapter index.
  ///
  /// Returns a cached page list, joins an already-running request, or
  /// starts exactly one [ChapterSource.pageImages] call per chapter. Failed
  /// requests and empty results drop their future entry so a later Retry
  /// can start fresh -- HTML sources return '' on network failure, which
  /// parses to [] and would otherwise memoize forever; successful non-empty
  /// results land in [_neighborUrls] as warm cache.
  ///
  /// The result is one entry per LOGICAL page, each holding the image
  /// chunks that make it up.
  Future<List<List<String>>> _chapterPageList(int index) {
    final cached = _neighborUrls[index];
    if (cached != null) {
      return Future<List<List<String>>>.value(cached);
    }
    // Downloaded chapters resolve entirely on-device: the registry stores
    // the download-time page list, so opening them works with no network.
    final downloadStore = DownloadAwareCacheManager.instance?.store;
    if (downloadStore != null && _chapters != null) {
      final stored = downloadStore.pageGroupsFor(
          _bookmarkKey, _chapters![index].id);
      if (stored != null) {
        _neighborUrls[index] = stored;
        if (index != _chapterIndex) {
          _notifyChapterChainUpdated();
        }
        return Future<List<List<String>>>.value(stored);
      }
    }
    // Detail warms the chapter the Continue button points at. Using that here
    // is what lets page 1 paint without a host round trip.
    if (_chapters != null) {
      final warmed = ChapterPrewarmService.instance
          .getCachedPages(_source.id, _chapters![index].id);
      if (warmed != null && warmed.isNotEmpty) {
        _neighborUrls[index] = warmed;
        if (index != _chapterIndex) {
          _notifyChapterChainUpdated();
        }
        return Future<List<List<String>>>.value(warmed);
      }
    }
    return _chapterPageLoads.putIfAbsent(index, () async {
      final chapter = _chapters![index];
      final chapterId = chapter.id;
      try {
        // Join an active Detail prewarm if one is already in flight instead of
        // spawning a duplicate native getPages IPC.
        final inFlightPrewarm = ChapterPrewarmService.instance
            .getInFlight(_source.id, chapterId);
        List<List<String>>? prewarmed;
        if (inFlightPrewarm != null) {
          prewarmed = await inFlightPrewarm;
        }
        final List<List<String>> pages;
        if (prewarmed != null && prewarmed.isNotEmpty) {
          pages = prewarmed;
        } else if (_source is MihonSourceAdapter) {
          final refs = await _source.pagesLazy(chapter);
          final liveIndex = _indexOfChapterId(chapterId, index);
          if (refs.any((r) => !r.isResolved)) {
            _deferredPageRefs[liveIndex] = List<MihonPageRef>.of(refs);
            pages = [
              for (final r in refs)
                r.isResolved ? <String>[r.imageUrl!] : <String>[],
            ];
          } else {
            _deferredPageRefs.remove(liveIndex);
            pages = [
              for (final r in refs)
                if (r.isResolved) <String>[r.imageUrl!],
            ];
          }
        } else {
          pages = await _source.pageImages(chapter);
        }
        final liveIndex = _indexOfChapterId(chapterId, index);
        if (pages.isNotEmpty) {
          _neighborUrls[liveIndex] = pages;
          if (liveIndex != _chapterIndex) {
            _notifyChapterChainUpdated();
          }
        }
        if (pages.isEmpty) unawaited(_chapterPageLoads.remove(liveIndex));
        return pages;
      } catch (e) {
        final liveIndex = _indexOfChapterId(chapterId, index);
        unawaited(_chapterPageLoads.remove(liveIndex));
        rethrow;
      }
    });
  }

  /// Mihon source id eligible for the native Android OkHttp disk-file image
  /// proxy. Suppressed when a test injects an explicit [widget.pageCacheManager].
  String? get _nativeMihonSourceId {
    if (widget.pageCacheManager != null) return null;
    final source = _source;
    return source is MihonSourceAdapter ? source.sourceId : null;
  }

  String? _fetchTagForChapter(int chapterIndex) {
    final chapters = _chapters;
    if (chapters == null ||
        chapterIndex < 0 ||
        chapterIndex >= chapters.length) {
      return null;
    }
    return '${_source.id}:${chapters[chapterIndex].id}';
  }

  void _updateActiveFetchTag(int chapterIndex) {
    final nextTag = _fetchTagForChapter(chapterIndex);
    final prevTag = _activeFetchTag;
    _activeFetchTag = nextTag;
    if (_nativeMihonSourceId != null && prevTag != null && prevTag != nextTag) {
      unawaited(MihonExtensionService.instance.cancelImageFetches(tag: prevTag));
    }
  }

  void _onPrefetchWindowJump(int anchorIndex, Set<String> windowUrls) {
    final tag = _activeFetchTag;
    if (_nativeMihonSourceId == null || tag == null) return;
    final protectedUrls = <String>{
      ...windowUrls,
      ..._chunksOf(anchorIndex),
      if (anchorIndex + 1 < _pages.length) ..._chunksOf(anchorIndex + 1),
    };
    unawaited(
      MihonExtensionService.instance.cancelImageFetches(
        tag: tag,
        keepUrls: protectedUrls,
      ),
    );
  }

  void _completeActivePageSettledWaiter() {
    final waiter = _activePageSettledWaiter;
    _activePageSettledWaiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete();
    }
  }

  /// Waits for the visible anchor page to finish decoding (or a bounded
  /// safety timeout) so background neighbor-chapter scrapes/decodes never
  /// compete with the page the user is actively waiting on (Mihon
  /// `ReaderViewModel.preloadNextChapterAfter` / `HttpPageLoader` priority).
  Future<void> _waitForActivePageSettled() {
    if (!_prefetchQueue.isActivePageLoading) return Future<void>.value();
    final waiter = _activePageSettledWaiter ??= Completer<void>();
    final timeout = isProductionBinding(WidgetsBinding.instance)
        ? const Duration(milliseconds: 1200)
        : const Duration(milliseconds: 80);
    return waiter.future.timeout(timeout, onTimeout: () {});
  }

  /// Arms Chunk-1 prefetch priority for `(chapterIndex, pageIndex)` so
  /// background prefetch slots yield until the visible anchor page finishes
  /// decoding or fails (with a 4s safety valve against stalled streams).
  void _armActivePageGate(int chapterIndex, int pageIndex) {
    _activePageGateTimer?.cancel();
    if (_pages.isEmpty || _settledPages.contains((chapterIndex, pageIndex))) {
      _prefetchQueue.setActivePageLoading(false);
      _completeActivePageSettledWaiter();
      return;
    }
    _prefetchQueue.setActivePageLoading(true, pageIndex: pageIndex);
    _activePageGateTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      _prefetchQueue.setActivePageLoading(false, pageIndex: pageIndex);
      _completeActivePageSettledWaiter();
    });
  }

  void _onPageImageSettled(int chapterIndex, int pageIndex) {
    _settledPages.add((chapterIndex, pageIndex));
    if (chapterIndex == _chapterIndex && pageIndex == _pageIndex) {
      _activePageGateTimer?.cancel();
      _prefetchQueue.setActivePageLoading(false, pageIndex: pageIndex);
      _completeActivePageSettledWaiter();
    }
    // The retried page reached a frame (or failed again): the placeholder can
    // give way to whatever the image actually is now. Settling is reported
    // from inside image builders, so the rebuild is deferred.
    if (chapterIndex == _chapterIndex && _retryingPages.remove(pageIndex)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// Resolves a lazily-deferred Mihon page URL on demand and updates chapter
  /// state + [MihonPageListCache] once every page in the chapter resolves.
  Future<void> _ensurePageResolved(int chapterIndex, int pageIndex) async {
    final source = _source;
    if (source is! MihonSourceAdapter) return;
    final refs = _deferredPageRefs[chapterIndex];
    if (refs == null || pageIndex < 0 || pageIndex >= refs.length) return;
    final currentRef = refs[pageIndex];
    if (currentRef.isResolved) return;
    final key = (chapterIndex, pageIndex);
    if (!_resolvingDeferredPages.add(key)) return;
    _deferredPageErrors.remove(key);

    try {
      final resolved = await source.resolvePageUrl(currentRef);
      if (!mounted) return;
      if (resolved == null || resolved.isEmpty) {
        _deferredPageErrors.add(key);
        if (chapterIndex == _chapterIndex) {
          _recordPageError(pageIndex);
          _onPageImageSettled(chapterIndex, pageIndex);
          setState(() {});
        }
        return;
      }

      final liveRefs = _deferredPageRefs[chapterIndex];
      if (liveRefs != null && pageIndex < liveRefs.length) {
        liveRefs[pageIndex] = liveRefs[pageIndex].copyWith(imageUrl: resolved);
      }

      final neighbor = _neighborUrls[chapterIndex];
      if (neighbor != null && pageIndex < neighbor.length) {
        final updatedNeighbor = List<List<String>>.from(neighbor);
        updatedNeighbor[pageIndex] = <String>[resolved];
        _neighborUrls[chapterIndex] = updatedNeighbor;
      }

      if (chapterIndex == _chapterIndex &&
          pageIndex < _pages.length &&
          pageIndex < _pageChunks.length) {
        void applySingleResolved() {
          if (!mounted ||
              _chapterIndex != chapterIndex ||
              pageIndex >= _pages.length ||
              pageIndex >= _pageChunks.length) {
            return;
          }
          setState(() {
            final updatedPages = List<String>.from(_pages);
            updatedPages[pageIndex] = resolved;
            _pages = updatedPages;
            final updatedChunks = List<List<String>>.from(_pageChunks);
            updatedChunks[pageIndex] = <String>[resolved];
            _pageChunks = updatedChunks;
            _pageErrors.remove(pageIndex);
          });
        }
        if (_mode != ReaderMode.vertical &&
            pageIndex != _pageIndex &&
            (!_pagerIdle || _userDragging)) {
          _whenPagerIdle(applySingleResolved, coalesce: false);
        } else {
          applySingleResolved();
        }
        if (pageIndex != _pageIndex) {
          _prefetchQueue.schedule(
            anchorIndex: _pageIndex,
            requests: [PrefetchRequest(pageIndex: pageIndex, url: resolved)],
          );
        }
      }

      if (liveRefs != null &&
          liveRefs.every((r) => r.isResolved) &&
          _chapters != null &&
          chapterIndex >= 0 &&
          chapterIndex < _chapters!.length) {
        _deferredPageRefs.remove(chapterIndex);
        unawaited(source.cacheResolvedPagesIfComplete(
          _chapters![chapterIndex],
          liveRefs,
        ));
      }
    } catch (_) {
      if (!mounted) return;
      _deferredPageErrors.add(key);
      if (chapterIndex == _chapterIndex) {
        _recordPageError(pageIndex);
        _onPageImageSettled(chapterIndex, pageIndex);
        setState(() {});
      }
    } finally {
      _resolvingDeferredPages.remove(key);
    }
  }

  /// Resolves multiple deferred page URLs in a single native IPC call,
  /// applying all resolved URLs in one `setState` instead of one per page.
  Future<void> _ensurePagesResolvedBatch(
    int chapterIndex,
    List<int> pageIndices,
  ) async {
    final source = _source;
    if (source is! MihonSourceAdapter) return;
    final refs = _deferredPageRefs[chapterIndex];
    if (refs == null || pageIndices.isEmpty) return;

    final targets = <int>[];
    final seen = <int>{};
    for (final pageIndex in pageIndices) {
      if (pageIndex < 0 || pageIndex >= refs.length) continue;
      if (!seen.add(pageIndex)) continue;
      if (refs[pageIndex].isResolved) continue;
      final key = (chapterIndex, pageIndex);
      if (_resolvingDeferredPages.contains(key)) continue;
      targets.add(pageIndex);
    }
    if (targets.isEmpty) return;
    if (targets.length == 1) {
      await _ensurePageResolved(chapterIndex, targets.single);
      return;
    }

    final batchRefs = <MihonPageRef>[];
    final indexByRefIndex = <int, int>{};
    for (final pageIndex in targets) {
      final key = (chapterIndex, pageIndex);
      _resolvingDeferredPages.add(key);
      _deferredPageErrors.remove(key);
      final ref = refs[pageIndex];
      batchRefs.add(ref);
      indexByRefIndex[ref.index] = pageIndex;
    }

    try {
      final resolvedMap = await source.resolvePageUrls(batchRefs);
      if (!mounted) return;

      final liveRefs = _deferredPageRefs[chapterIndex];
      final neighbor = _neighborUrls[chapterIndex];
      List<List<String>>? updatedNeighbor;
      final resolvedByIndex = <int, String>{};
      final prefetchRequests = <PrefetchRequest>[];
      var currentChapterChanged = false;
      var affectsActivePage = false;

      for (final pageIndex in targets) {
        final refIndex = batchRefs
            .firstWhere((r) => indexByRefIndex[r.index] == pageIndex)
            .index;
        final resolved = resolvedMap[refIndex];
        final key = (chapterIndex, pageIndex);
        if (resolved == null || resolved.isEmpty) {
          _deferredPageErrors.add(key);
          if (chapterIndex == _chapterIndex) {
            _recordPageError(pageIndex);
            _onPageImageSettled(chapterIndex, pageIndex);
            currentChapterChanged = true;
            if (pageIndex == _pageIndex) affectsActivePage = true;
          }
          continue;
        }
        if (liveRefs != null && pageIndex < liveRefs.length) {
          liveRefs[pageIndex] =
              liveRefs[pageIndex].copyWith(imageUrl: resolved);
        }
        if (neighbor != null && pageIndex < neighbor.length) {
          updatedNeighbor ??= List<List<String>>.from(neighbor);
          updatedNeighbor[pageIndex] = <String>[resolved];
        }
        if (chapterIndex == _chapterIndex &&
            pageIndex < _pages.length &&
            pageIndex < _pageChunks.length) {
          resolvedByIndex[pageIndex] = resolved;
          _pageErrors.remove(pageIndex);
          currentChapterChanged = true;
          if (pageIndex == _pageIndex) {
            affectsActivePage = true;
          } else {
            prefetchRequests.add(
              PrefetchRequest(pageIndex: pageIndex, url: resolved),
            );
          }
        }
      }

      if (updatedNeighbor != null) {
        _neighborUrls[chapterIndex] = updatedNeighbor;
      }
      if (currentChapterChanged) {
        void applyBatchResolved() {
          if (!mounted || _chapterIndex != chapterIndex) return;
          setState(() {
            if (resolvedByIndex.isNotEmpty) {
              final updatedPages = List<String>.from(_pages);
              final updatedChunks = List<List<String>>.from(_pageChunks);
              resolvedByIndex.forEach((pageIndex, resolved) {
                if (pageIndex < updatedPages.length &&
                    pageIndex < updatedChunks.length) {
                  updatedPages[pageIndex] = resolved;
                  updatedChunks[pageIndex] = <String>[resolved];
                  _pageErrors.remove(pageIndex);
                }
              });
              _pages = updatedPages;
              _pageChunks = updatedChunks;
            }
          });
        }
        if (_mode != ReaderMode.vertical &&
            !affectsActivePage &&
            (!_pagerIdle || _userDragging)) {
          _whenPagerIdle(applyBatchResolved, coalesce: false);
        } else {
          applyBatchResolved();
        }
      }
      if (prefetchRequests.isNotEmpty) {
        _prefetchQueue.schedule(
          anchorIndex: _pageIndex,
          requests: prefetchRequests,
        );
      }
      if (liveRefs != null &&
          liveRefs.every((r) => r.isResolved) &&
          _chapters != null &&
          chapterIndex >= 0 &&
          chapterIndex < _chapters!.length) {
        _deferredPageRefs.remove(chapterIndex);
        unawaited(source.cacheResolvedPagesIfComplete(
          _chapters![chapterIndex],
          liveRefs,
        ));
      }
    } catch (_) {
      if (!mounted) return;
      var changed = false;
      for (final pageIndex in targets) {
        _deferredPageErrors.add((chapterIndex, pageIndex));
        if (chapterIndex == _chapterIndex) {
          _recordPageError(pageIndex);
          _onPageImageSettled(chapterIndex, pageIndex);
          changed = true;
        }
      }
      if (changed) setState(() {});
    } finally {
      for (final pageIndex in targets) {
        _resolvingDeferredPages.remove((chapterIndex, pageIndex));
      }
    }
  }

  /// Resolves the anchor page first (Chunk 1), then resolves all deferred URLs
  /// in the nearby reading window via a single batched IPC call.
  void _resolveDeferredWindow({
    required int chapterIndex,
    required int anchor,
    required List<int> windowIndices,
  }) {
    final refs = _deferredPageRefs[chapterIndex];
    if (refs == null) return;
    if (anchor >= 0 && anchor < refs.length && !refs[anchor].isResolved) {
      unawaited(_ensurePageResolved(chapterIndex, anchor).whenComplete(() {
        if (!mounted) return;
        unawaited(_ensurePagesResolvedBatch(chapterIndex, windowIndices));
      }));
      return;
    }
    unawaited(_ensurePagesResolvedBatch(chapterIndex, windowIndices));
  }

  /// The manager every page image request goes through: an explicitly
  /// injected one wins (tests), otherwise the app-wide download-aware
  /// manager serves downloaded chapters offline.
  BaseCacheManager? get _pageManager =>
      widget.pageCacheManager ?? DownloadAwareCacheManager.instance;

  /// File-cache identity of page [page]'s image: the plain url until it
  /// has been retried, then a generation-suffixed key. cached_network_image
  /// compares providers by `cacheKey ?? url`, so the suffix is what makes
  /// photo_view / OctoImage re-resolve the image after a retry.
  String? _pageCacheKey(int page) {
    final gen = _pageRetryGen[page] ?? 0;
    return gen == 0 ? null : '${_pages[page]}#retry$gen';
  }

  /// The image chunks of logical page [page], top to bottom.
  List<String> _chunksOf(int page) {
    if (page < 0 || page >= _pageChunks.length) return const [];
    return _pageChunks[page];
  }

  /// Reloads ONE page: bump the page's reload generation so its image
  /// re-resolves (and rotate CDN mirrors via [_source.fallbackPageUrl] if
  /// supported), then drop the failed cached copy in the background.
  /// Position, zoom and the other pages are untouched.
  ///
  /// The generation bump is published FIRST, before anything is awaited: it
  /// is what swaps the failed tile for the loading placeholder, so the tap
  /// has to paint a spinner on that same frame. Eviction is housekeeping for
  /// later plain reads - the fresh `#retry$gen` cache key never reads the old
  /// disk entry, so a corrupt cached file cannot serve the reloaded page
  /// either way. Awaiting it first left a dead window where Retry looked
  /// like a no-op even though the reload was already running.
  Future<void> _retryPage(int page) async {
    if (page < 0 || page >= _pages.length) return;
    final currentUrl = _pages[page];
    if (currentUrl.isEmpty) {
      _deferredPageErrors.remove((_chapterIndex, page));
      _pageErrors.remove(page);
      setState(() {});
      await _ensurePageResolved(_chapterIndex, page);
      return;
    }
    final nextGen = (_pageRetryGen[page] ?? 0) + 1;
    final nextUrl = _source.fallbackPageUrl(currentUrl, nextGen);
    // Every chunk of the page has to go: a stacked page is only whole when
    // all of its chunks are.
    final staleChunks = _chunksOf(page);
    // A rotated mirror is a DIFFERENT url, so its stale copy has to leave the
    // cache before the reload starts or the retry would serve the old
    // failure. The plain (non-rotating) case has nothing to wait for.
    if (nextUrl != currentUrl) {
      try {
        await CachedNetworkImage.evictFromCache(nextUrl,
            cacheManager: _pageManager);
      } catch (_) {}
      if (!mounted) return;
    }
    setState(() {
      _pageErrors.remove(page);
      _retryingPages.add(page);
      _pageRetryGen[page] = nextGen;
      if (nextUrl != currentUrl) {
        final updatedPages = List<String>.from(_pages);
        updatedPages[page] = nextUrl;
        _pages = updatedPages;
        // The mirror rotation replaces the page's HEAD chunk; the rest of
        // the page (its stacked chunks) stays as it was.
        final updatedChunks = List<List<String>>.from(_pageChunks);
        if (page < updatedChunks.length && updatedChunks[page].isNotEmpty) {
          updatedChunks[page] = [nextUrl, ...updatedChunks[page].skip(1)];
        }
        _pageChunks = updatedChunks;
        _neighborUrls[_chapterIndex] = updatedChunks;
      }
    });
    unawaited(_evictFailedPageCopies(staleChunks));
  }

  /// Drops the failed copies of [chunks] so a later plain read cannot serve
  /// them again. Best-effort and deliberately not awaited: the retried page
  /// already loads under a fresh `#retry$gen` cache key.
  Future<void> _evictFailedPageCopies(List<String> chunks) async {
    for (final chunk in chunks) {
      try {
        await CachedNetworkImage.evictFromCache(chunk,
            cacheManager: _pageManager);
      } catch (_) {}
    }
  }

  /// Pages whose Retry tap is in flight.
  ///
  /// `Image` keeps its `_lastException` (and therefore its error widget) until
  /// a new frame actually decodes, so bumping the generation alone left the
  /// failed panel on screen for the whole reload. The reader reads this set to
  /// paint the loading placeholder instead - the tap has to look like it did
  /// something, because it did.
  final Set<int> _retryingPages = {};

  /// Retry for the full-screen page-list error ("This chapter is taking too
  /// long to load. Tap to retry.").
  ///
  /// The error panel has to give way to the loading canvas on the same frame
  /// as the tap. [_openChapter] only publishes `_loadingPages` after its
  /// pre-flight work, so without this the reader sat on a dead panel that
  /// looked like it ignored the tap while the page list was already being
  /// fetched again.
  void _retryChapterPages() {
    final chapters = _chapters;
    if (chapters == null || chapters.isEmpty) {
      _retryChapters();
      return;
    }
    setState(() {
      _pageError = null;
      _pageErrorTitle = null;
      _pageErrorIsOffline = false;
      // `_pageError` only ever exists with an empty page list, so this is the
      // full-screen loading canvas rather than a blanked page.
      if (_pages.isEmpty) _loadingPages = true;
    });
    unawaited(_openChapter(_chapterIndex));
  }

  /// Retry for the full-screen chapter-list error.
  ///
  /// Clears the error up front so the loading canvas appears immediately;
  /// [_loadChapters] runs from scratch and republishes either the list or a
  /// fresh error when it settles.
  void _retryChapters() {
    if (mounted) {
      setState(() {
        _error = null;
        _errorTitle = null;
        _errorIsOffline = false;
        if (_pages.isEmpty) _loadingPages = true;
      });
    }
    unawaited(_loadChapters());
  }

  /// Index of [id] in the CURRENT chapter list, or [fallback] when it is gone.
  ///
  /// Used where an `await` separates "which chapter did I open" from "which
  /// index does the list put it at".
  int _indexOfChapterId(String id, int fallback) {
    final chapters = _chapters;
    if (chapters == null) return fallback;
    final index = chapters.indexWhere((chapter) => chapter.id == id);
    return index >= 0 ? index : fallback;
  }

  /// Starts the slim "Loading Chapter N" feedback. A slow source switches
  /// the copy to "Still loading…" after three seconds so the reader can tell
  /// a genuinely stuck request from a briefly slow one.
  void _beginChapterLoad(String label) {
    _chapterLoadSlowTimer?.cancel();
    _chapterLoadSlow = false;
    _loadingChapterLabel = label;
    _chapterLoadSlowTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _loadingChapterLabel == null) return;
      setState(() => _chapterLoadSlow = true);
    });
  }

  void _endChapterLoad() {
    _chapterLoadSlowTimer?.cancel();
    _chapterLoadSlowTimer = null;
    _chapterLoadSlow = false;
    _loadingChapterLabel = null;
  }

  Future<void> _openChapter(int index, {bool enterAtEnd = false}) async {
    final chapters = _chapters;
    if (chapters == null || chapters.isEmpty) return;
    final safeIndex = index.clamp(0, chapters.length - 1);
    // The chapter list can be replaced while the page list is in flight (the
    // reader refreshes it after opening from Detail's cached list). Resolve
    // by id before applying, or a chapter published in the meantime shifts
    // the reader onto a different chapter than the pages it fetched.
    final openedId = chapters[safeIndex].id;
    final generation = ++_openGeneration;
    final isChapterSwitch = _pages.isNotEmpty && safeIndex != _chapterIndex;

    // Flush the chapter we are leaving. This is started -- not awaited --
    // before the page-list request: Firestore (and its 1.5s bound) used to
    // sit IN FRONT of the fetch, so a chapter switch spent up to 1.5s doing
    // nothing on screen. _saveProgress reads its chapter/page state
    // synchronously before its first await, so it still captures the chapter
    // we are leaving even though _chapterIndex changes below.
    Future<void>? exitSave;
    if (isChapterSwitch) {
      final movingForward = safeIndex > _chapterIndex;
      // Leaving a chapter FORWARD only means it was read when the reader was
      // actually on its last page (the edge-swipe path parks the page index
      // there before switching). Picking a later chapter from the chapter
      // sheet from page 3 of 20 must not mark chapter 1 as finished - a
      // wrongly completed chapter is what makes the next open resume on its
      // last page, i.e. on the FINISHED tile.
      final leavingAtEnd = _pages.isNotEmpty && _pageIndex >= _pages.length - 1;
      exitSave = _saveProgress(
        force: true,
        markCompleted: movingForward && leavingAtEnd ? true : null,
        notify: false,
      ).timeout(const Duration(milliseconds: 1500)).catchError((Object _) {});
    }

    final cached = _neighborUrls[safeIndex];
    List<List<String>>? immediatePages =
        (cached != null && cached.isNotEmpty) ? cached : null;
    immediatePages ??=
        _resolveDownloadStore()?.pageGroupsFor(_bookmarkKey, openedId);
    if (immediatePages == null || immediatePages.isEmpty) {
      immediatePages = ChapterPrewarmService.instance
          .getCachedPages(_source.id, openedId);
    }
    if ((immediatePages == null || immediatePages.isEmpty) &&
        _source is MihonSourceAdapter) {
      final cachedUrls =
          MihonPageListCache.instance.read(_source.sourceId, openedId);
      if (cachedUrls != null && cachedUrls.isNotEmpty) {
        immediatePages = [for (final u in cachedUrls) <String>[u]];
      }
    }

    if (isChapterSwitch) {
      // The outgoing pages stay on screen until [_applyPages] runs; keep
      // progress writes pointed at them (see [_onScreenSnapshot]).
      _onScreenSnapshot = (
        chapterIndex: _chapterIndex,
        pageIndex: _pageIndex,
        totalPages: _pages.length,
      );
    }
    _baseChapterIndex = safeIndex;
    _chapterIndex = safeIndex;

    if (immediatePages != null && immediatePages.isNotEmpty) {
      _neighborUrls[safeIndex] = immediatePages;
      _chapterIndex = _indexOfChapterId(openedId, safeIndex);
      _applyPages(
        immediatePages,
        enterAtEnd: enterAtEnd,
        afterSave: isChapterSwitch ? exitSave : null,
      );
      return;
    }

    if (!isChapterSwitch) {
      setState(() {
        _chapterIndex = safeIndex;
        _pages = const [];
        _pageChunks = const [];
        _verticalPageHeights.clear();
        _invalidateVerticalExtent();
        _pageError = null;
        _pageErrorTitle = null;
        _pageErrorIsOffline = false;
        _loadingPages = true;
        _pageIndex = 0;
        _pageNotifier.value = 0;
        _endChapterLoad();
      });
    } else {
      // A chapter switch keeps the current page on screen. It must NOT blank
      // it with a full-screen loader, but it must say that something is
      // happening -- otherwise a cold chapter looks like a frozen reader.
      setState(() {
        _pageError = null;
        _pageErrorTitle = null;
        _pageErrorIsOffline = false;
        _beginChapterLoad(chapters[safeIndex].label);
      });
    }

    // Short-circuit immediately when known offline and the target chapter is
    // not downloaded, avoiding doomed network calls or stale remote URLs.
    final preCheckStore = _resolveDownloadStore();
    final preCheckDownloaded =
        preCheckStore?.isDownloaded(_bookmarkKey, openedId) ?? false;
    if (_source.id != 'local' &&
        !preCheckDownloaded &&
        _knownOfflineSync() == true) {
      final copy = _offlineChapterCopy(chapters[safeIndex]);
      setState(() {
        _loadingPages = false;
        _endChapterLoad();
        _pageErrorIsOffline = true;
        _pageErrorTitle = copy.title;
        _pageError = copy.message;
        // The open failed, so the outgoing pages are no longer "in flight";
        // a frozen snapshot would pin every later write to the old chapter.
        _onScreenSnapshot = null;
      });
      return;
    }

    // Warm data beats the network and duplicate taps share one request:
    // everything funnels through the in-flight map. Applying never waits
    // for the pager to settle: [_applyPages] mounts a fresh pager/list on
    // the target page.
    try {
      final Future<List<List<String>>> pending = _chapterPageList(safeIndex);
      final pages = await pending.timeout(
        _pageListTimeout,
        onTimeout: () => throw TimeoutException('page list timed out'),
      );
      if (!mounted || generation != _openGeneration) return;
      if (pages.isEmpty) {
        final downloadStore = _resolveDownloadStore();
        final isDownloaded =
            downloadStore?.isDownloaded(_bookmarkKey, openedId) ?? false;
        final knownOffline = isDownloaded ? false : _knownOfflineSync();
        final offline = knownOffline == true;
        final copy = offline ? _offlineChapterCopy(chapters[safeIndex]) : null;
        setState(() {
          _loadingPages = false;
          _endChapterLoad();
          _pageErrorIsOffline = offline;
          _pageErrorTitle = copy?.title ?? 'Chapter unavailable';
          _pageError =
              copy?.message ?? 'No pages are available for this chapter yet.';
          _onScreenSnapshot = null;
        });
        if (!isDownloaded && knownOffline == null) {
          unawaited(_refineOfflineErrorIfNeeded(generation, chapters[safeIndex]));
        }
        return;
      }
      if (!mounted || generation != _openGeneration) return;
      _chapterIndex = _indexOfChapterId(openedId, safeIndex);
      // Apply immediately, exactly like the warm path above: the leaving
      // chapter's write is serialized AFTER the visual switch via
      // [afterSave], so a slow save (bounded at 1.5s) or a still-settling
      // pager (bounded at 800ms) can no longer freeze the reader on the
      // transition panel while swipes are swallowed by [_switchingChapter].
      // [_applyPages] remounts the pager/list directly on the target page,
      // so swapping contents mid-settle no longer jumps.
      _applyPages(pages, enterAtEnd: enterAtEnd, afterSave: exitSave);
    } catch (e) {
      if (!mounted || generation != _openGeneration) return;
      if (e is TimeoutException) unawaited(_chapterPageLoads.remove(safeIndex));
      final downloadStore = _resolveDownloadStore();
      final isDownloaded =
          downloadStore?.isDownloaded(_bookmarkKey, openedId) ?? false;
      final knownOffline = isDownloaded ? false : _knownOfflineSync();
      final offline = knownOffline == true;
      final copy = offline ? _offlineChapterCopy(chapters[safeIndex]) : null;
      setState(() {
        _loadingPages = false;
        _endChapterLoad();
        _pageErrorIsOffline = offline;
        _pageErrorTitle = copy?.title;
        _pageError = copy?.message ??
            (e is TimeoutException
                ? 'This chapter is taking too long to load. Tap to retry.'
                : e.toString().replaceFirst('Exception: ', ''));
        _onScreenSnapshot = null;
      });
      if (!isDownloaded && knownOffline == null && e is! TimeoutException) {
        unawaited(_refineOfflineErrorIfNeeded(generation, chapters[safeIndex]));
      }
      if (_pendingOnlineRecovery) {
        _pendingOnlineRecovery = false;
        unawaited(_onConnectivityRestored());
      }
    }
  }

  bool? _knownOfflineSync() {
    try {
      final monitor = context.read<ConnectivityMonitor?>();
      if (monitor?.isOnline == false) return true;
      if (monitor?.isOnline == true) return false;
    } catch (_) {}
    if (_loadedOffline) return true;
    return null;
  }

  Future<void> _refineChaptersOfflineErrorIfNeeded() async {
    final online = await isOnlineNow();
    if (online || !mounted || _error == null) return;
    setState(() {
      _errorIsOffline = true;
      _errorTitle = 'No chapter downloaded';
      _error = "You're offline. Download chapters to read this title offline.";
    });
  }

  Future<void> _refineOfflineErrorIfNeeded(
    int generation,
    Chapter chapter,
  ) async {
    final online = await isOnlineNow();
    if (online || !mounted || generation != _openGeneration) return;
    final copy = _offlineChapterCopy(chapter);
    setState(() {
      _pageErrorIsOffline = true;
      _pageErrorTitle = copy.title;
      _pageError = copy.message;
    });
  }

  ({String title, String message}) _offlineChapterCopy(Chapter chapter) {
    final downloadStore = _resolveDownloadStore();
    final hasOtherDownloads =
        (downloadStore?.chapterCount(_bookmarkKey) ?? 0) > 0;
    if (hasOtherDownloads) {
      return (
        title: 'Chapter not downloaded',
        message:
            "${chapter.label} isn't downloaded yet. Go back online to keep reading or download more chapters.",
      );
    }
    return (
      title: 'Chapter not downloaded',
      message:
          "You're offline. Reconnect to the internet or download ${chapter.label} to read offline.",
    );
  }

  int _resolveInitialPageForApply(
    int pageCount, {
    required bool enterAtEnd,
  }) {
    if (pageCount <= 0) return 0;
    if (!_resumeAttempted) {
      _resumeAttempted = true;
      var target = 0;
      final chapters = _chapters ?? const <Chapter>[];
      final currentId =
          chapters.isNotEmpty &&
                  _chapterIndex >= 0 &&
                  _chapterIndex < chapters.length
              ? chapters[_chapterIndex].id
              : '';
      // `widget.initialChapterIndex` indexes the list Detail handed over, and
      // after an offline remap `_chapterIndex` indexes a DIFFERENT list (the
      // downloaded subset, which is ordered and sized differently). Comparing
      // the two indexes therefore compared two index spaces and silently threw
      // the saved page away. Compare chapter IDs instead, and only fall back to
      // the raw index when no list was handed over.
      final initial = widget.initialChapters;
      final initialIndex = widget.initialChapterIndex;
      final resumeChapterId = initial != null &&
              initialIndex != null &&
              initialIndex >= 0 &&
              initialIndex < initial.length
          ? initial[initialIndex].id
          : null;
      final opensTheResumeChapter = resumeChapterId != null
          ? resumeChapterId == currentId
          : widget.initialChapterIndex == _chapterIndex;
      if (opensTheResumeChapter && widget.resumePage > 0) {
        target = widget.resumePage;
      } else {
        final bookmark =
            context.read<BookmarkProvider>().progressFor(_bookmarkKey);
        if (bookmark != null &&
            bookmark.lastChapterId.isNotEmpty &&
            bookmark.lastChapterId == currentId) {
          final isCompleted = bookmark.isChapterCompleted(currentId);
          final ignoreCompletedPage =
              bookmark.page >= pageCount - 1 ||
              (opensTheResumeChapter &&
                  widget.initialChapterIndex != null &&
                  isCompleted);
          if (!ignoreCompletedPage) {
            target = bookmark.page;
          }
        }
      }
      if (target > 0 && target < pageCount) {
        return target;
      }
    }
    return enterAtEnd ? pageCount - 1 : 0;
  }

  void _applyPages(
    List<List<String>> pages, {
    bool enterAtEnd = false,
    Future<void>? afterSave,
  }) {
    final targetPage = _resolveInitialPageForApply(
      pages.length,
      enterAtEnd: enterAtEnd,
    );
    setState(() {
      _baseChapterIndex = _chapterIndex;
      final prevIdx = _baseChapterIndex - 1;
      _committedPrevChapterIndex = prevIdx >= 0 &&
              (_neighborUrls[prevIdx]?.isNotEmpty ?? false)
          ? prevIdx
          : null;
      _chainShiftPending = false;
      _userDragging = false;
      // A new chapter is a new strip: the reader has not scrolled it yet, so a
      // clamp at `maxScrollExtent` must not read as "reached the end".
      _verticalUserScrolledSinceMount = false;
      _prevOrientedTransitions.clear();
      if (_chapterIndex > 0) {
        _prevOrientedTransitions.add(_chapterIndex - 1);
      }
      if (enterAtEnd) {
        _prevOrientedTransitions.add(_chapterIndex);
      }
      _pageChunks = pages;
      _pages = [for (final page in pages) page.isEmpty ? '' : page.first];
      _loadingPages = false;
      _pageError = null;
      _pageErrorTitle = null;
      _pageErrorIsOffline = false;
      _pageIndex = targetPage;
      _pageNotifier.value = _pageIndex;
      // The new pages are installed; writes describe them from here on.
      _onScreenSnapshot = null;
      _pageRetryGen.clear();
      _pageErrors.clear();
      _retryingPages.clear();
      _splitSpreadPages.clear();
      _clearPagedStepTarget();
      _prefetchQueue.clearPending();
      _prefetchQueue.setPaused(false);
      _pagerIdle = true;
      // A new chapter is a new strip: per-chapter heights belong to the chapter
      // being left, while [_verticalChainHeights] stays keyed by
      // (chapterIndex, pageIndex) so a previously measured previous chapter at
      // the front of the chain keeps its exact geometry for initialScrollOffset.
      _verticalPageHeights.clear();
      _verticalTileContexts.clear();
      _invalidateVerticalExtent();
      _nextChapterPrefetched = false;
      _prevChapterPrefetched = false;
      _edgeFired = false;
      _endChapterLoad();
      // A new chapter is a new strip - the zoom does not carry over.
      _pagedZoomAnim?.stop();
      _pagedZoomActive.value = false;
      _verticalFlingAnim?.stop();
      _verticalZoomAnim?.stop();
      _verticalZoom = 1.0;
      _verticalOffset = Offset.zero;
      _verticalZoomActive.value = false;
      _verticalMatrixNotifier.value = Matrix4.identity();

      // Mount the pager / vertical list directly on the target page's raw slot
      // so Frame 1 never flashes rawIndex 0 (PREVIOUS or START OF BOOK) while
      // waiting for a post-frame jump.
      final targetRaw = _chainLayout.rawIndexForPage(
            _chapterIndex,
            targetPage,
          ) ??
          ((_chainLayout.startRawIndexForChapter(_chapterIndex) ?? 1) +
              targetPage);
      _displayedRawIndex = targetRaw;
      _chapterMountGen++;
      _verticalViewportKey = GlobalKey();
      _replacePageController(targetRaw);
      if (_mode == ReaderMode.vertical) {
        // The mount has to be anchored on [targetRaw] and stay silent until it
        // is: a half-laid-out list reports `atEnd` and would dispatch the
        // trailing FINISHED tile as the reader's position.
        _verticalLandingRaw = targetRaw;
        _verticalMountAnchorRaw = targetRaw;
        _verticalLandingPending = true;
        _verticalLandingAttempts = 0;
        _lastVerticalScrollEvalOffset = null;
        if (_dependenciesReady) {
          _replaceVerticalController(_verticalLayout.itemTop(targetRaw));
        } else {
          _pendingVerticalInitialRaw = targetRaw;
        }
      } else {
        _pendingVerticalInitialRaw = null;
        _verticalLandingRaw = null;
        _verticalMountAnchorRaw = null;
        _verticalLandingPending = false;
        _verticalLandingAttempts = 0;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _evictDistantPagedControllers();
        _syncPagedZoomLock();
        if (_mode == ReaderMode.vertical) _anchorVerticalLanding();
      }
    });

    // Record the active chapter BEFORE saving progress so auto-delete after
    // reading defers unlinking files while this chapter is still on screen
    // (even for 1-page chapters that complete immediately on open).
    final activeChapters = _chapters;
    if (activeChapters != null &&
        _chapterIndex >= 0 &&
        _chapterIndex < activeChapters.length) {
      DownloadCleanupPrefs.instance.setActiveChapter(
        owner: this,
        key: _bookmarkKey,
        chapterId: activeChapters[_chapterIndex].id,
      );
    }
    // Record the new chapter position immediately, serialized after any
    // in-flight outgoing-chapter save so local progress writes stay ordered
    // without blocking the visual chapter transition.
    _updateActiveFetchTag(_chapterIndex);
    _armActivePageGate(_chapterIndex, _pageIndex);
    if (afterSave != null) {
      unawaited(afterSave.whenComplete(() {
        if (mounted) unawaited(_saveProgress(force: true, notify: false));
      }));
    } else {
      unawaited(_saveProgress(force: true, notify: false));
    }
    if (enterAtEnd) {
      _prefetchBehindImages(anchor: _currentPageCount - 1);
    } else {
      _prefetchAheadImages(anchor: targetPage);
    }
    _checkSmartNextChapterBuffering();
    _checkPrevChapterBuffering();
    unawaited(_preloadNeighbors(_chapterIndex));
  }

  ImageProvider _singleUrlImageProvider(
    String url, {
    required int? decodeWidth,
    String? cacheKey,
    int generation = 0,
    int? chapterIndex,
  }) {
    if (generation == 0) {
      if (url.startsWith('file://')) {
        try {
          return wrapReaderImageProvider(
            FileImage(File.fromUri(Uri.parse(url))),
            maxWidth: decodeWidth,
          );
        } catch (_) {}
      }
      final manager = _pageManager;
      if (manager is DownloadAwareCacheManager) {
        final localFile = manager.localFileForUrl(url);
        if (localFile != null) {
          return wrapReaderImageProvider(
            FileImage(localFile),
            maxWidth: decodeWidth,
          );
        }
      }
    }
    final nativeId = _nativeMihonSourceId;
    if (canUseNativeMihonImageFetch(nativeId, url)) {
      return MihonNativeImageProvider(
        sourceId: nativeId!,
        url: url,
        pool: 'reader',
        generation: generation,
        maxWidth: decodeWidth,
        fetchTag: _fetchTagForChapter(chapterIndex ?? _chapterIndex),
        cacheManager: _pageManager,
      );
    }
    return wrapReaderImageProvider(
      CachedNetworkImageProvider(
        url,
        headers: _source.imageHeaders,
        cacheKey: cacheKey,
        cacheManager: _pageManager,
      ),
      maxWidth: decodeWidth,
    );
  }

  /// Serializes all background CPU decodes and GPU texture uploads strictly
  /// 1-at-a-time (Mihon `WebGpuViewer` single decode thread + `ImageDecoder`
  /// `Semaphore(1)`), yielding during active paged swipes and pacing back-to-
  /// back disk-cache hits by one frame on real devices so multiple 15.5MB RGBA
  /// textures never upload in the same vsync.
  Future<void> _runSerializedBackgroundDecode(
    Future<void> Function() task, {
    required bool yieldToActivePage,
  }) {
    final prev = _bgDecodeTail;
    final completer = Completer<void>();
    _bgDecodeTail = completer.future;
    unawaited(() async {
      try {
        await prev;
        if (!mounted) return;
        if (_mode != ReaderMode.vertical && !_pagerIdle) {
          await _waitForPagerIdle();
          if (!mounted) return;
        }
        if (yieldToActivePage && _prefetchQueue.isActivePageLoading) {
          await _waitForActivePageSettled();
          if (!mounted) return;
          if (_mode != ReaderMode.vertical && !_pagerIdle) {
            await _waitForPagerIdle();
            if (!mounted) return;
          }
        }
        await task();
        if (mounted && isProductionBinding(WidgetsBinding.instance)) {
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
      } finally {
        if (!completer.isCompleted) completer.complete();
      }
    }());
    return completer.future;
  }

  /// Returns true when [url] belongs to the immediate paged decode window
  /// (`_pageIndex - 1 .. _pageIndex + 2`). Distant lookahead pages (`+3..+N`)
  /// warm the disk cache only so opening a chapter or flipping rapidly never
  /// floods Flutter's shared `ImageCache` with 10+ concurrent GPU uploads.
  bool _isImmediatePagedDecodeUrl(String url) {
    if (_mode == ReaderMode.vertical) return true;
    final len = _pages.length;
    if (len == 0) return false;
    final start = (_pageIndex - 1).clamp(0, len - 1);
    final end = (_pageIndex + 2).clamp(0, len - 1);
    for (var i = start; i <= end; i++) {
      if (_chunksOf(i).contains(url)) return true;
    }
    return false;
  }

  /// Downloads [url] into the native or disk cache without decoding an RGBA
  /// bitmap into Flutter's shared `ImageCache`.
  Future<bool> _warmUrlToDiskOnly(
    String url, {
    required int targetChapter,
  }) async {
    if (!mounted || url.isEmpty) return false;
    if (url.startsWith('file://')) return true;
    final manager = _pageManager;
    if (manager is DownloadAwareCacheManager &&
        manager.localFileForUrl(url) != null) {
      return true;
    }
    final nativeId = _nativeMihonSourceId;
    if (canUseNativeMihonImageFetch(nativeId, url)) {
      if (MihonNativeImageProvider.resolvedFilePathForUrl(
            nativeId!,
            url,
            pool: 'reader',
          ) !=
          null) {
        return true;
      }
      try {
        final path = await MihonExtensionService.instance.fetchImageToFile(
          sourceId: nativeId,
          url: url,
          pool: 'reader',
          tag: _fetchTagForChapter(targetChapter),
        );
        if (path != null && path.isNotEmpty) {
          MihonNativeImageProvider.rememberResolvedPathForUrl(
            nativeId,
            url,
            path,
            pool: 'reader',
          );
          return true;
        }
        return false;
      } catch (_) {
        return false;
      }
    }
    if (manager != null) {
      try {
        await manager.downloadFile(url, authHeaders: _source.imageHeaders);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  Future<void> _precacheSingleUrl(String url) async {
    if (!mounted || url.isEmpty) return;
    _prefetchedImageUrls.add(url);
    final decodeWidth = readerDecodeWidth(context, scaleType: _scaleType);
    final targetChapter = _chapterIndex;
    final eagerDecode = _isImmediatePagedDecodeUrl(url);
    if (!eagerDecode) {
      final warmed = await _warmUrlToDiskOnly(
        url,
        targetChapter: targetChapter,
      );
      if (warmed) {
        _diskOnlyPrefetchedUrls.add(url);
      } else {
        _prefetchedImageUrls.remove(url);
        _diskOnlyPrefetchedUrls.remove(url);
        _prefetchQueue.unmarkStarted(url);
      }
      return;
    }
    // Allow 2 OkHttp HTTP/2 downloads to warm NativeImageCache concurrently
    // (Mihon `HttpPageLoader`), then serialize CPU decode + GPU texture upload
    // 1-at-a-time through `_runSerializedBackgroundDecode`.
    final nativeId = _nativeMihonSourceId;
    if (canUseNativeMihonImageFetch(nativeId, url)) {
      final manager = _pageManager;
      final hasLocal = (manager is DownloadAwareCacheManager &&
              manager.localFileForUrl(url) != null) ||
          MihonNativeImageProvider.resolvedFilePathForUrl(
                nativeId!,
                url,
                pool: 'reader',
              ) !=
              null;
      if (!hasLocal) {
        try {
          final path = await MihonExtensionService.instance.fetchImageToFile(
            sourceId: nativeId,
            url: url,
            pool: 'reader',
            tag: _fetchTagForChapter(targetChapter),
          );
          if (path != null && path.isNotEmpty) {
            MihonNativeImageProvider.rememberResolvedPathForUrl(
              nativeId,
              url,
              path,
              pool: 'reader',
            );
          }
        } catch (_) {
          _prefetchedImageUrls.remove(url);
          _diskOnlyPrefetchedUrls.remove(url);
          _prefetchQueue.unmarkStarted(url);
          return;
        }
        if (!mounted) return;
      }
    }
    // If the user already flipped past this page or switched chapters while it
    // was downloading, keep the warmed disk file marked for future RAM
    // promotion and skip the wasted RGBA texture upload.
    if (_chapterIndex != targetChapter || !_isImmediatePagedDecodeUrl(url)) {
      _diskOnlyPrefetchedUrls.add(url);
      return;
    }
    var failed = false;
    var skippedDecode = false;
    await _runSerializedBackgroundDecode(
      () async {
        if (!mounted ||
            _chapterIndex != targetChapter ||
            !_isImmediatePagedDecodeUrl(url)) {
          skippedDecode = true;
          return;
        }
        try {
          await precacheImage(
            _singleUrlImageProvider(
              url,
              decodeWidth: decodeWidth,
              chapterIndex: targetChapter,
            ),
            context,
            onError: (_, _) {
              failed = true;
            },
          );
        } catch (_) {
          failed = true;
        }
      },
      yieldToActivePage: true,
    );
    if (skippedDecode) {
      _diskOnlyPrefetchedUrls.add(url);
    } else if (failed) {
      _prefetchedImageUrls.remove(url);
      _diskOnlyPrefetchedUrls.remove(url);
      _prefetchQueue.unmarkStarted(url);
    } else {
      _diskOnlyPrefetchedUrls.remove(url);
    }
  }

  /// Precaches [urls] through one shared provider shape so visible images,
  /// prefetches and neighbour warm-ups all send identical CDN headers.
  ///
  /// The set-guard runs BEFORE any await so repeated notifications cannot
  /// start duplicate work. In paged mode, only the immediate landing page
  /// (`toWarm.first`) is eagerly decoded into `ImageCache`; remaining neighbor
  /// pages warm disk cache only so opening a chapter never triggers a multi-
  /// page GPU texture-upload burst.
  Future<void> _precacheWithHeaders(
    List<String> urls, {
    int? chapterIndex,
    bool diskOnly = false,
  }) async {
    if (!mounted || urls.isEmpty) return;
    final decodeWidth = readerDecodeWidth(context, scaleType: _scaleType);
    final toWarm = <String>[];
    for (final url in urls) {
      if (url.isEmpty) continue;
      final newlyAdded = _prefetchedImageUrls.add(url);
      if (!newlyAdded) {
        // When a boundary prebuffer requests full RAM decoding (`diskOnly == false`),
        // allow the lead page previously warmed to disk only to promote into
        // ImageCache without re-downloading.
        if (!diskOnly &&
            toWarm.isEmpty &&
            _diskOnlyPrefetchedUrls.remove(url)) {
          toWarm.add(url);
        }
        continue;
      }
      _prefetchQueue.markStarted(url);
      toWarm.add(url);
    }
    if (toWarm.isEmpty) return;
    final targetChapter = chapterIndex ?? _chapterIndex;
    for (var i = 0; i < toWarm.length; i++) {
      final url = toWarm[i];
      if (!mounted) return;
      if (diskOnly || (_mode != ReaderMode.vertical && i > 0)) {
        final hasDiskTarget = canUseNativeMihonImageFetch(
              _nativeMihonSourceId,
              url,
            ) ||
            _pageManager != null;
        final warmed = hasDiskTarget
            ? await _warmUrlToDiskOnly(
                url,
                targetChapter: targetChapter,
              )
            : true;
        if (warmed) {
          _diskOnlyPrefetchedUrls.add(url);
        } else {
          _prefetchedImageUrls.remove(url);
          _diskOnlyPrefetchedUrls.remove(url);
          _prefetchQueue.unmarkStarted(url);
        }
        continue;
      }
      var failed = false;
      await _runSerializedBackgroundDecode(
        () async {
          if (!mounted) return;
          try {
            await precacheImage(
              _singleUrlImageProvider(
                url,
                decodeWidth: decodeWidth,
                chapterIndex: targetChapter,
              ),
              context,
              onError: (_, _) {
                failed = true;
              },
            );
          } catch (_) {
            failed = true;
          }
        },
        yieldToActivePage: true,
      );
      if (failed) {
        _prefetchedImageUrls.remove(url);
        _diskOnlyPrefetchedUrls.remove(url);
        _prefetchQueue.unmarkStarted(url);
      } else {
        _diskOnlyPrefetchedUrls.remove(url);
      }
    }
  }

  /// Warms the pages beyond what the viewer already mounts, using
  /// [_prefetchQueue] so slider scrubs immediately drop stale queued pages
  /// and prioritize pages nearest the active reading position.
  ///
  /// In paged modes, `MangaPagedViewer(allowImplicitScrolling: true)` already
  /// mounts and fetches `current + 1` directly, so the prefetch window starts
  /// after it to avoid double-fetching. In vertical mode, tall webtoon strips
  /// can push `current + 1` outside `ListView`'s cache extent, so the window
  /// starts at `current + 1`.
  /// Promotes previously disk-warmed lookahead pages (`+3..+N`) back into the
  /// prefetch queue once the reader moves within the immediate paged decode
  /// window (`_pageIndex - 1 .. _pageIndex + 2`), so they decode from local
  /// disk into `ImageCache` with zero network/IPC before `PageView` mounts them.
  void _promoteDiskOnlyWindowUrls(Iterable<int> indices) {
    if (_mode == ReaderMode.vertical || _diskOnlyPrefetchedUrls.isEmpty) return;
    for (final i in indices) {
      for (final url in _chunksOf(i)) {
        if (url.isEmpty || !_isImmediatePagedDecodeUrl(url)) continue;
        if (_diskOnlyPrefetchedUrls.remove(url)) {
          _prefetchedImageUrls.remove(url);
          _prefetchQueue.unmarkStarted(url);
        }
      }
    }
  }

  void _prefetchAheadImages({int? anchor}) {
    if (!mounted || _pages.isEmpty || _isScrubbingSlider) return;
    final current = anchor ?? _pageIndex;
    final targets = forwardPrefetchIndices(
      currentIndex: _mode == ReaderMode.vertical ? current : current + 1,
      length: _pages.length,
      count: _prefetchAhead,
    );
    final window = <int>[
      ...targets,
      if (current - 1 >= 0) current - 1,
    ];
    _resolveDeferredWindow(
      chapterIndex: _chapterIndex,
      anchor: current,
      windowIndices: window,
    );
    _promoteDiskOnlyWindowUrls(window);
    _prefetchQueue.schedule(
      anchorIndex: current,
      requests: [
        for (final i in window)
          for (final url in _chunksOf(i))
            if (url.isNotEmpty) PrefetchRequest(pageIndex: i, url: url),
      ],
    );
  }

  /// Warms the pages BEHIND [anchor] - the window a reader swipes into when
  /// they step back to the previous chapter and land on its last page.
  void _prefetchBehindImages({int? anchor}) {
    if (!mounted || _pages.isEmpty) return;
    final current = anchor ?? _pageIndex;
    final targets = backwardPrefetchIndices(
      currentIndex: _mode == ReaderMode.vertical ? current : current - 1,
      length: _pages.length,
    );
    _resolveDeferredWindow(
      chapterIndex: _chapterIndex,
      anchor: current,
      windowIndices: targets,
    );
    _promoteDiskOnlyWindowUrls(targets);
    _prefetchQueue.schedule(
      anchorIndex: current,
      requests: [
        for (final i in targets)
          for (final url in _chunksOf(i))
            if (url.isNotEmpty) PrefetchRequest(pageIndex: i, url: url),
      ],
    );
  }

  /// Pre-buffers the complete next chapter into image cache when reading
  /// reaches the final pages or passes 80% depth of the active chapter.
  void _checkSmartNextChapterBuffering() {
    if (_nextChapterPrefetched || !mounted || _pages.isEmpty) return;
    final chapters = _chapters;
    if (chapters == null || _chapterIndex + 1 >= chapters.length) return;

    if (shouldPrebufferNextChapter(
      pageIndex: _pageIndex,
      totalPages: _pages.length,
    )) {
      _nextChapterPrefetched = true;
      unawaited(_prebufferEntireNextChapter(_chapterIndex + 1));
    }
  }

  Future<void> _prebufferEntireNextChapter(int nextIndex) async {
    try {
      await _waitForActivePageSettled();
      if (!mounted || _chapterIndex != nextIndex - 1) return;
      if (_preloadNextWifiOnly) {
        final unmetered = await isOnUnmeteredNetworkNow();
        if (!unmetered || !mounted || _chapterIndex != nextIndex - 1) return;
      }
      final pages = await _chapterPageList(nextIndex);
      if (!mounted || pages.isEmpty || _chapterIndex != nextIndex - 1) return;
      // Only the head of the next chapter is DECODED into the image cache.
      // The url list itself is already warm (that is what makes the switch
      // instant); decoding a whole chapter of full-resolution pages would
      // overrun the image cache and evict the pages being read right now.
      await _precacheWithHeaders(
        prebufferImageHead(
          [
            for (final page in pages) ...page,
          ],
          maxImages: recommendedPrebufferMaxImages(
            PaintingBinding.instance.imageCache.maximumSizeBytes,
          ),
        ),
        chapterIndex: nextIndex,
      );
    } catch (_) {
      // Best-effort pre-buffering.
    }
  }

  /// Mirror of [_checkSmartNextChapterBuffering] for the BACKWARD
  /// direction: near the start of a chapter, decode the previous
  /// chapter's last pages (the backward landing window) so crossing back
  /// and immediately swiping further back never waits on cold decodes.
  /// Mihon gets this breathing room by preloading the previous chapter
  /// ahead of the boundary; without it the first swipe after a backward
  /// landing competes with the decode burst and can snap back.
  void _checkPrevChapterBuffering() {
    if (_prevChapterPrefetched || !mounted || _pages.isEmpty) return;
    if (_chapterIndex <= 0) return;
    final chapters = _chapters;
    if (chapters == null) return;

    if (shouldPrebufferPrevChapter(
      pageIndex: _pageIndex,
      totalPages: _pages.length,
    )) {
      _prevChapterPrefetched = true;
      unawaited(_prebufferPrevChapterTail(_chapterIndex - 1));
    }
  }

  bool _isRestingOnPrevTransition() {
    final raw = _displayedRawIndex;
    if (raw == null) return false;
    final slot = _chainLayout.resolve(raw);
    return slot.isPrevInfo ||
        (slot.isFinishedInfo && slot.chapterIndex < _chapterIndex);
  }

  void _promotePrevChapterTailToRam(int prevIndex) {
    if (_mode == ReaderMode.vertical || prevIndex < 0) return;
    final pages = _neighborUrls[prevIndex];
    if (pages == null || pages.isEmpty) return;
    final tailUrls = prebufferPrevTail(
      [
        for (final page in pages) ...page,
      ],
      maxImages: recommendedPrebufferMaxImages(
        PaintingBinding.instance.imageCache.maximumSizeBytes,
      ),
    );
    if (tailUrls.isEmpty) return;
    unawaited(_precacheWithHeaders(
      tailUrls,
      chapterIndex: prevIndex,
      diskOnly: false,
    ));
  }

  Future<void> _prebufferPrevChapterTail(int prevIndex) async {
    try {
      await _waitForActivePageSettled();
      if (!mounted || _chapterIndex != prevIndex + 1) return;
      if (isProductionBinding(WidgetsBinding.instance)) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted || _chapterIndex != prevIndex + 1) return;
      }
      if (_mode != ReaderMode.vertical) {
        await _waitForPagerIdle();
        if (!mounted || _chapterIndex != prevIndex + 1) return;
      }
      if (_preloadNextWifiOnly) {
        final unmetered = await isOnUnmeteredNetworkNow();
        if (!unmetered || !mounted || _chapterIndex != prevIndex + 1) return;
      }
      final pages = await _chapterPageList(prevIndex);
      if (!mounted || pages.isEmpty || _chapterIndex != prevIndex + 1) return;
      final tailUrls = prebufferPrevTail(
        [
          for (final page in pages) ...page,
        ],
        maxImages: recommendedPrebufferMaxImages(
          PaintingBinding.instance.imageCache.maximumSizeBytes,
        ),
      );
      await _precacheWithHeaders(
        tailUrls,
        chapterIndex: prevIndex,
        // Keep previous-chapter tail on disk only during normal forward reading
        // on Page 0; promote the landing page into GPU RAM only once the reader
        // actually swipes backward onto the PREVIOUS transition tile.
        diskOnly: _mode != ReaderMode.vertical && !_isRestingOnPrevTransition(),
      );
    } catch (_) {
      // Best-effort pre-buffering.
    }
  }

  /// Starts warming one chapter's page list in the background (deduped
  /// through [_chapterPageList]). Mihon requests the destination chapter
  /// the moment its transition becomes active (`onTransitionSelected`) --
  /// [_handleDisplayIndex] does the same for PREVIOUS/FINISHED, so the
  /// confirming swipe never starts the fetch cold.
  void _preloadChapterPages(int index) {
    final chapters = _chapters;
    if (chapters == null || index < 0 || index >= chapters.length) return;
    if (_neighborUrls[index] != null) return;
    unawaited(() async {
      try {
        await _chapterPageList(index);
      } catch (_) {
        // Preloading is best-effort.
      }
    }());
  }

  /// Fetch the next chapter's url list early and decode its first couple
  /// of images so flipping ahead is instant.
  ///
  /// Mihon-chain notes: the NEXT chapter preloads in the background once the
  /// current one is open, and the previous chapter's page list is requested
  /// the moment PREVIOUS becomes active (`onTransitionSelected`; here
  /// [_handleDisplayIndex] seeing `prevInfo`). The previous list is ALSO
  /// kicked off here at open (fire-and-forget, deduped -- never queued
  /// behind the next fetch): Koma's backward crossing needs the list to
  /// join the chain, and readers routinely swipe back immediately after
  /// opening. The old code fetched next-then-previous *sequentially* at
  /// open, so that backward swipe queued behind the unrelated
  /// next-chapter fetch and the panel felt locked for as long as it took.
  Future<void> _preloadNeighbors(int index) async {
    await _waitForActivePageSettled();
    if (!mounted || _chapterIndex != index) return;
    // Give the opening chapter's immediate reading window (+1/+2) a brief
    // uncontested head start on real devices so online chapter startup matches
    // offline smoothness instead of competing with neighbor-chapter scrapes
    // and auto-downloads during the first page turns.
    if (isProductionBinding(WidgetsBinding.instance)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted || _chapterIndex != index) return;
    }
    if (_mode != ReaderMode.vertical) {
      await _waitForPagerIdle();
      if (!mounted || _chapterIndex != index) return;
    }
    final chapters = _chapters;
    if (chapters == null) return;
    _preloadChapterPages(index - 1);
    final nextIndex = index + 1;
    if (nextIndex < chapters.length) {
      final isNextDownloaded = _resolveDownloadStore()
              ?.isDownloaded(_bookmarkKey, chapters[nextIndex].id) ??
          false;
      final allowNetworkPreload = isNextDownloaded ||
          !_preloadNextWifiOnly ||
          await isOnUnmeteredNetworkNow();
      if (!mounted || _chapterIndex != index) return;
      if (allowNetworkPreload) {
        List<List<String>>? nextPages = _neighborUrls[nextIndex];
        if (nextPages == null) {
          try {
            nextPages = await _chapterPageList(nextIndex);
          } catch (_) {
            // Preloading is best-effort.
            nextPages = null;
          }
        }
        if (mounted &&
            _chapterIndex == index &&
            nextPages != null &&
            nextPages.isNotEmpty &&
            _deferredPageRefs.containsKey(nextIndex)) {
          await _ensurePagesResolvedBatch(nextIndex, const [0, 1]);
          nextPages = _neighborUrls[nextIndex] ?? nextPages;
        }
        if (mounted &&
            _chapterIndex == index &&
            nextPages != null &&
            nextPages.isNotEmpty) {
          final nextHeadUrls = <String>[
            for (final page in nextPages.take(2)) ...page,
          ];
          // Early in a multi-page paged chapter, warm next-chapter head pages
          // to disk only so GPU ImageCache & decode threads stay dedicated to
          // the active chapter. Near the end of the chapter,
          // `_checkSmartNextChapterBuffering` promotes the head into RAM.
          final nearNextBoundary = shouldPrebufferNextChapter(
            pageIndex: _pageIndex,
            totalPages: _pages.length,
          );
          try {
            await _precacheWithHeaders(
              nextHeadUrls,
              chapterIndex: nextIndex,
              diskOnly: _mode != ReaderMode.vertical && !nearNextBoundary,
            );
          } catch (_) {
            // Preloading is best-effort.
          }
        }
      }
    }
    if (!mounted || _chapterIndex != index) return;
    await _maybeAutoDownloadNextChapter(index);
  }

  /// Automatically enqueues the next chapter into [DownloadService] when the
  /// user opted into "Auto-download next chapter", respecting Incognito,
  /// offline mode, and the optional Wi-Fi-only policy.
  Future<void> _maybeAutoDownloadNextChapter(int currentIndex) async {
    if (!mounted || !_autoDownloadNext || _loadedOffline) return;
    if (MihonExtensionService.instance.isIncognitoActive(sourceId: _source.id)) {
      return;
    }
    final chapters = _chapters;
    if (chapters == null || currentIndex + 1 >= chapters.length) return;

    DownloadService? downloads;
    try {
      downloads = Provider.of<DownloadService?>(context, listen: false);
    } catch (_) {
      return;
    }
    if (downloads == null) return;

    if (_autoDownloadWifiOnly) {
      final unmetered = await isOnUnmeteredNetworkNow();
      if (!unmetered || !mounted) return;
    }

    final aheadCount = DownloadCleanupPrefs.instance.autoDownloadAheadCount;
    final chaptersToQueue = <Chapter>[];
    for (var i = currentIndex + 1;
        i < chapters.length && chaptersToQueue.length < aheadCount;
        i++) {
      final candidate = chapters[i];
      if (downloads.statusFor(_bookmarkKey, candidate.id) ==
          DownloadTaskStatus.none) {
        chaptersToQueue.add(candidate);
      }
    }
    if (chaptersToQueue.isEmpty) return;
    final entry = widget.entry ??
        SourceEntry(
          sourceId: _source.id,
          key: _bookmarkKey,
          title: _title,
          coverUrl: widget.manga?.coverUrl ?? '',
        );
    await downloads.enqueue(_bookmarkKey, _source, entry, chaptersToQueue);
  }

  // ------------------------------------------------------------- interactions

  int get _currentPageCount => _pages.isNotEmpty
      ? _pages.length
      : (_neighborUrls[_chapterIndex]?.length ?? 0);

  List<ChainChapter> get _chainChapters {
    final list = <ChainChapter>[];
    if (_chapters == null || _chapters!.isEmpty) {
      if (_pages.isNotEmpty) {
        list.add(ChainChapter(chapterIndex: 0, pageCount: _pages.length));
      }
      return list;
    }
    final totalChapters = _chapters!.length;
    final base = _baseChapterIndex.clamp(0, totalChapters - 1);

    final useSplitSlots =
        _mode != ReaderMode.vertical &&
        _spreadMode == ReaderSpreadMode.splitHalves &&
        _splitSpreadPages.isNotEmpty;
    Set<int> splitsFor(int chapterIdx) {
      if (!useSplitSlots) return const <int>{};
      return {
        for (final pair in _splitSpreadPages)
          if (pair.$1 == chapterIdx) pair.$2,
      };
    }

    // Mihon parity: when the previous chapter's page list is already
    // committed to the front of the chain, its pages join BEFORE the opened
    // chapter (with the usual transition slot between them), so swiping
    // back-and-forth across chapters pages through one continuous list instead
    // of remounting the pager through the edge-trigger chapter switch.
    final prevIndex = base - 1;
    if (prevIndex >= 0 && _committedPrevChapterIndex == prevIndex) {
      final prevPages = _neighborUrls[prevIndex];
      if (prevPages != null && prevPages.isNotEmpty) {
        list.add(ChainChapter(
          chapterIndex: prevIndex,
          pageCount: prevPages.length,
          splitPages: splitsFor(prevIndex),
        ));
      }
    }

    final baseCount = base == _chapterIndex && _pages.isNotEmpty
        ? _pages.length
        : (_neighborUrls[base]?.length ?? (_pages.isNotEmpty ? _pages.length : 0));
    list.add(ChainChapter(
      chapterIndex: base,
      pageCount: baseCount,
      splitPages: splitsFor(base),
    ));

    for (var i = base + 1; i < totalChapters; i++) {
      if (i == _chapterIndex && _pages.isNotEmpty) {
        list.add(ChainChapter(
          chapterIndex: i,
          pageCount: _pages.length,
          splitPages: splitsFor(i),
        ));
      } else if (_neighborUrls.containsKey(i) && _neighborUrls[i]!.isNotEmpty) {
        list.add(ChainChapter(
          chapterIndex: i,
          pageCount: _neighborUrls[i]!.length,
          splitPages: splitsFor(i),
        ));
      } else {
        break;
      }
    }
    return list;
  }

  /// Registers ([chapterIndex], [pageIndex]) as a split double-page spread so
  /// [_chainLayout] inserts an adjacent pager slot for Half 1 once the pager
  /// comes to rest (Mihon `InsertPage` pattern).
  void _onSpreadDetected(int chapterIndex, int pageIndex) {
    if (_mode == ReaderMode.vertical ||
        _spreadMode != ReaderSpreadMode.splitHalves) {
      return;
    }
    final key = (chapterIndex, pageIndex);
    if (_splitSpreadPages.contains(key)) return;
    unawaited(_waitForPagerIdle().then((_) {
      if (!mounted ||
          _mode == ReaderMode.vertical ||
          _spreadMode != ReaderSpreadMode.splitHalves ||
          _splitSpreadPages.contains(key)) {
        return;
      }
      final prevRaw = _displayedRawIndex ?? _pageController.page?.round();
      final prevItem = prevRaw != null ? _chainLayout.resolve(prevRaw) : null;
      final insertedRaw = _chainLayout.rawIndexForPage(chapterIndex, pageIndex);
      setState(() {
        _splitSpreadPages.add(key);
      });
      // If the split slot was inserted strictly BEFORE the active slot, shift
      // the PageController by +1 so the user stays on the exact same view.
      if (prevRaw != null &&
          insertedRaw != null &&
          insertedRaw < prevRaw &&
          _pageController.hasClients) {
        final nextRaw = prevItem != null && prevItem.isPage
            ? (_chainLayout.rawIndexForPage(
                  prevItem.chapterIndex,
                  prevItem.pageIndex,
                  spreadHalf: prevItem.spreadHalf ?? 0,
                ) ??
                prevRaw + 1)
            : prevRaw + 1;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_pageController.hasClients) return;
          _pageController.jumpToPage(nextRaw);
          _displayedRawIndex = nextRaw;
          _clearPagedStepTarget();
          _syncPagedZoomLock();
        });
      }
    }));
  }

  ChapterChainLayout? _cachedChainLayout;
  int? _cachedChainSignature;

  int _computeChainSignature() {
    final chapters = _chapters;
    final totalChapters = chapters?.length ?? 0;
    final base = totalChapters > 0
        ? _baseChapterIndex.clamp(0, totalChapters - 1)
        : 0;
    var sig = Object.hash(
      identityHashCode(chapters),
      totalChapters,
      base,
      _chapterIndex,
      _pages.length,
      _mode,
      _spreadMode,
      _splitSpreadPages.isEmpty
          ? 0
          : Object.hashAllUnordered(_splitSpreadPages),
      _alwaysShowChapterTransition,
      _committedPrevChapterIndex,
    );
    if (totalChapters > 0) {
      // The previous chapter joins the front of the chain once committed
      // (mirrors [_chainChapters]); its presence/count must turn over or
      // the cached layout would keep the old forward-only shape.
      final prevIndex = base - 1;
      final firstIncluded = prevIndex >= 0 &&
              _committedPrevChapterIndex == prevIndex &&
              (_neighborUrls[prevIndex]?.isNotEmpty ?? false)
          ? prevIndex
          : base;
      for (var i = firstIncluded; i < totalChapters; i++) {
        final int count;
        if (i == _chapterIndex && _pages.isNotEmpty) {
          count = _pages.length;
        } else {
          final neighbor = _neighborUrls[i];
          if (neighbor == null || neighbor.isEmpty) {
            if (i == base) {
              count = _pages.length;
            } else {
              break;
            }
          } else {
            count = neighbor.length;
          }
        }
        sig = Object.hash(sig, i, count);
      }
    }
    return sig;
  }

  ChapterChainLayout get _chainLayout {
    final sig = _computeChainSignature();
    final cached = _cachedChainLayout;
    if (cached != null && _cachedChainSignature == sig) {
      return cached;
    }
    final chapters = _chainChapters;
    final base = chapters.isNotEmpty ? chapters.first.chapterIndex : _chapterIndex;
    final lastIndex = chapters.isNotEmpty ? chapters.last.chapterIndex : _chapterIndex;
    final hasPrev = _chapters != null && base > 0;
    final prevLabel = hasPrev && _chapters != null && base - 1 >= 0 && base - 1 < _chapters!.length
        ? _chapters![base - 1].label
        : null;
    final hasNext = _chapters != null && lastIndex < _chapters!.length - 1;
    final nextLabel = hasNext && _chapters != null && lastIndex + 1 < _chapters!.length
        ? _chapters![lastIndex + 1].label
        : null;

    Set<int> gapAfterIndices = const <int>{};
    if (!_alwaysShowChapterTransition &&
        _chapters != null &&
        chapters.length > 1) {
      final gaps = <int>{};
      final allChapters = _chapters!;
      for (var i = 0; i < chapters.length - 1; i++) {
        final currIdx = chapters[i].chapterIndex;
        final nextIdx = chapters[i + 1].chapterIndex;
        if (currIdx >= 0 &&
            currIdx < allChapters.length &&
            nextIdx >= 0 &&
            nextIdx < allChapters.length) {
          final missing = missingChaptersBetween(
            allChapters[currIdx].number,
            allChapters[nextIdx].number,
          );
          if (missing > 0) {
            gaps.add(currIdx);
          }
        }
      }
      if (gaps.isNotEmpty) gapAfterIndices = gaps;
    }

    final layout = ChapterChainLayout(
      chapters: chapters,
      hasPrev: hasPrev,
      prevLabel: prevLabel,
      hasNext: hasNext,
      nextLabel: nextLabel,
      alwaysShowChapterTransition: _alwaysShowChapterTransition,
      chapterGapAfterIndices: gapAfterIndices,
    );
    _cachedChainLayout = layout;
    _cachedChainSignature = sig;
    return layout;
  }

  List<String> _chunksFor(int chapterIndex, int pageIndex) {
    if (pageIndex < 0) return const [];
    if (chapterIndex == _chapterIndex && pageIndex < _pageChunks.length) {
      return _pageChunks[pageIndex];
    }
    final neighbor = _neighborUrls[chapterIndex];
    if (neighbor != null && pageIndex < neighbor.length) {
      return neighbor[pageIndex];
    }
    return const [];
  }

  ImageProvider _chainImageProvider(ChainItem item) {
    final chunks = _chunksFor(item.chapterIndex, item.pageIndex);
    if (chunks.isEmpty) {
      // A page whose URLs have not arrived yet. Never hand photo_view an
      // empty-URL provider: it fails instantly and its ImageWrapper can
      // rebuild with a null image size.
      return MemoryImage(kTransparentPixel);
    }
    final isCurrent = item.chapterIndex == _chapterIndex;
    final gen = isCurrent ? (_pageRetryGen[item.pageIndex] ?? 0) : 0;
    final decodeWidth = readerDecodeWidth(context, scaleType: _scaleType);
    if (chunks.length > 1) {
      return StackedPageImageProvider(
        urls: chunks,
        headers: _source.imageHeaders,
        cacheManager: _pageManager,
        generation: gen,
        maxWidth: decodeWidth,
      );
    }
    final cacheKey = isCurrent ? _pageCacheKey(item.pageIndex) : null;
    return _singleUrlImageProvider(
      chunks.first,
      decodeWidth: decodeWidth,
      cacheKey: cacheKey,
      generation: gen,
      chapterIndex: item.chapterIndex,
    );
  }

  bool get _hasPrevChapter =>
      _chapters != null && _chapterIndex > 0;
  bool get _hasNextChapter =>
      _chapters != null && _chapterIndex < _chapters!.length - 1;

  /// Transition slots PRECEDING the real pages in the paged list.
  int get _backwardSlotCount => _backwardSlotsList.length;

  /// Transition slots AFTER the last real page.
  int get _forwardSlotCount => _forwardSlotsList.length;

  /// Prebuilt backward slots, carrying the neighbor label for rendering.
  List<EdgeSlot> get _backwardSlotsList =>
      backwardSlots(hasPrev: _hasPrevChapter, prevLabel: _neighborLabel(-1));

  /// Prebuilt forward slots, carrying the neighbor label for rendering.
  List<EdgeSlot> get _forwardSlotsList =>
      forwardSlots(hasNext: _hasNextChapter, nextLabel: _neighborLabel(1));

  /// Display label of the neighbouring chapter ([direction] -1/+1), null
  /// at either end of the book.
  String? _neighborLabel(int direction) {
    final chapters = _chapters;
    if (chapters == null || chapters.isEmpty) return null;
    final i = _chapterIndex + direction;
    if (i < 0 || i >= chapters.length) return null;
    return chapters[i].label;
  }

  Future<void> _switchChapter(int direction) async {
    if (_switchingChapter || _chapters == null) return;
    final target = _chapterIndex + direction;
    if (target < 0 || target >= _chapters!.length) return;
    if (direction > 0 && _pages.isNotEmpty) {
      _pageIndex = _pages.length - 1;
      _pageNotifier.value = _pageIndex;
    }
    _switchingChapter = true;
    // Re-arm the trigger guard for the chapter being opened.
    _edgeFired = false;
    unawaited(HapticFeedback.mediumImpact());
    try {
      await _openChapter(target, enterAtEnd: direction < 0);
    } finally {
      _switchingChapter = false;
    }
  }

  /// Single slot-position dispatch for BOTH reading modes: the paged
  /// gallery hands over raw swipe indexes from [PhotoViewGallery.onPageChanged]
  /// and the vertical list feeds in whichever tile sits under the viewport
  /// centre (see [_onVerticalScroll]). Mihon-style two-phase rules. Info
  /// and dead-end tiles are passive - they never touch [_pageIndex] or
  /// progress; triggers switch once per chapter. Callers report RAW
  /// indexes; shift into slot coordinates first.
  void _handleDisplayIndex(int displayIndex) {
    // Ignore edge events while a chapter transition is already in flight -
    // the list/gallery is being rebuilt and indices are transient.
    if (_switchingChapter) return;
    // Same for a mode switch: the pager is being rebuilt and its transient
    // index must not be read as a chapter trigger.
    if (_switchingMode) return;
    // A chapter opened from the chapter list keeps the OUTGOING page on screen
    // while its page list is in flight (only edge swipes set
    // [_switchingChapter]). Its indices are just as transient, and letting one
    // land on a trigger slot would start a second [_openChapter] that bumps
    // [_openGeneration] and discards the chapter the reader just picked. The
    // loading label is the one signal both entry paths share, and every
    // [_openChapter] exit clears it.
    if (_loadingChapterLabel != null) return;

    _displayedRawIndex = displayIndex;
    final item = _chainLayout.resolve(displayIndex);

    switch (item.slotKind) {
      case EdgeSlotKind.page:
        final newChapter = item.chapterIndex;
        final newPage = item.pageIndex;
        if (newChapter != _chapterIndex) {
          _pagedZoomAnim?.stop();
          final previousChapterIndex = _chapterIndex;
          final previousPageIndex = _pageIndex;
          final previousTotalPages = _pages.length;
          final crossedForward = newChapter > previousChapterIndex;
          _chapterIndex = newChapter;
          final buffered = _neighborUrls[newChapter];
          if (buffered != null && buffered.isNotEmpty) {
            _pageChunks = buffered;
            _pages = [for (final p in buffered) p.isEmpty ? '' : p.first];
          }
          _pageRetryGen.clear();
          _pageErrors.clear();
          _retryingPages.clear();
          _prefetchQueue.clearPending();
          // Chain navigation crosses into another chapter's strip, so the
          // measured tile heights belong to the chapter being left.
          _verticalPageHeights.clear();
          _invalidateVerticalExtent();
          for (var p = 0; p < _pages.length; p++) {
            final measured = _verticalChainHeights[(newChapter, p)];
            _verticalPageHeights.add(measured ?? 0);
          }
          _nextChapterPrefetched = false;
          _prevChapterPrefetched = false;
          _pageIndex = newPage;
          _pageNotifier.value = newPage;
          _updateTransitionOrientation(_chapterIndex, _pageIndex, _pages.length);
          _updateActiveFetchTag(_chapterIndex);
          _armActivePageGate(_chapterIndex, _pageIndex);
          _syncPagedZoomLock();
          // Defer heavy rebuilds, neighbor preloading, image prefetching, and
          // progress persistence until the PageView settle animation finishes
          // so crossing out of the Finished screen stays at 60/120 FPS.
          _whenPagerIdle(
            () {
              if (!mounted) return;
              _evictDistantPagedControllers();
              setState(() {});
              _prefetchAheadImages();
              _checkSmartNextChapterBuffering();
              _checkPrevChapterBuffering();
              unawaited(_preloadNeighbors(_chapterIndex));
              final activeChapters = _chapters;
              if (activeChapters != null &&
                  _chapterIndex >= 0 &&
                  _chapterIndex < activeChapters.length) {
                DownloadCleanupPrefs.instance.setActiveChapter(
                  owner: this,
                  key: _bookmarkKey,
                  chapterId: activeChapters[_chapterIndex].id,
                );
              }
              unawaited(() async {
                if (crossedForward) {
                  await _saveProgress(
                    force: true,
                    markCompleted: true,
                    chapterIndexOverride: previousChapterIndex,
                    pageIndexOverride: previousPageIndex,
                    totalPagesOverride: previousTotalPages,
                    notify: false,
                  );
                }
                if (mounted) {
                  await _saveProgress(force: true, notify: false);
                }
              }());
            },
            coalesce: false,
          );
          return;
        }

        if (newPage == _pageIndex) {
          _pagedZoomAnim?.stop();
          _syncPagedZoomLock();
          return;
        }
        _pagedZoomAnim?.stop();
        _pageIndex = newPage;
        _pageNotifier.value = newPage;
        final transitionFlipped = _updateTransitionOrientation(
          _chapterIndex,
          _pageIndex,
          _pages.length,
        );
        _armActivePageGate(_chapterIndex, _pageIndex);
        _syncPagedZoomLock();
        // Keep the outgoing page's zoom matrix intact within the ±3 page window
        // so returning to a zoomed page preserves the user's zoom.
        // In vertical webtoon mode, continuous scrolling can keep resetting
        // `_whenPagerIdle`'s 600ms timer, so trigger a throttled prefetch right
        // away. In paged mode, preserve Mihon's settle-first rule so prefetch
        // never competes with the snap animation.
        if (_mode == ReaderMode.vertical) {
          final now = DateTime.now();
          if (_lastContinuousPrefetchAt == null ||
              now.difference(_lastContinuousPrefetchAt!) >=
                  const Duration(milliseconds: 250)) {
            _lastContinuousPrefetchAt = now;
            _prefetchAheadImages();
            _checkSmartNextChapterBuffering();
            _checkPrevChapterBuffering();
          }
        }
        if (transitionFlipped) {
          _whenPagerIdle(
            () {
              if (mounted) setState(() {});
            },
            coalesce: false,
          );
        }
        _whenPagerIdle(() {
          if (!mounted) return;
          _evictDistantPagedControllers();
          _prefetchAheadImages();
          _checkSmartNextChapterBuffering();
          _checkPrevChapterBuffering();
          // Trailing 2s debounce (Mihon ReaderViewModel.PROGRESS_SAVE_DELAY)
          // so rapid page turns never contend on SQLite while still
          // guaranteeing the final settled page persists (and completing the
          // last page flushes immediately).
          _scheduleProgressSave();
        });
        break;

      case EdgeSlotKind.finishedInfo:
        if (item.chapterIndex == _chapterIndex) {
          if (_pages.isNotEmpty) {
            _pageIndex = _currentPageCount - 1;
            _pageNotifier.value = _pageIndex;
          }
          _checkSmartNextChapterBuffering();
          // Mihon `onTransitionSelected`: becoming active on the transition
          // requests the destination chapter right away, so the confirming
          // swipe that follows does not start the page-list fetch cold.
          _preloadChapterPages(item.chapterIndex + 1);
        } else if (item.chapterIndex >= 0 &&
            item.chapterIndex < _chapterIndex &&
            _pages.isNotEmpty) {
          // The flipped PREVIOUS tile of an earlier chapter (it sits right
          // before the current chapter's first page): resting on it means
          // the reader is at the current chapter's start, not on whichever
          // page they scrolled up from.
          _pageIndex = 0;
          _pageNotifier.value = 0;
          _checkPrevChapterBuffering();
          _promotePrevChapterTailToRam(_chapterIndex - 1);
        }
        _syncPagedZoomLock();
        break;

      case EdgeSlotKind.prevInfo:
        // Resting on PREVIOUS means the reader is back at the first page of
        // the current chapter: report page 0 instead of whichever page the
        // reader scrolled up from (vertical mode made this visible as a
        // stale mid-chapter counter over the PREVIOUS panel).
        if (_pages.isNotEmpty) {
          _pageIndex = 0;
          _pageNotifier.value = 0;
        }
        _preloadChapterPages(_chapterIndex - 1);
        _promotePrevChapterTailToRam(_chapterIndex - 1);
        _checkPrevChapterBuffering();
        _syncPagedZoomLock();
        break;

      case EdgeSlotKind.deadEnd:
        if (_pages.isNotEmpty) {
          final target =
              displayIndex <= 0 ? 0 : _currentPageCount - 1;
          _pageIndex = target;
          _pageNotifier.value = target;
        }
        _syncPagedZoomLock();
        break;

      case EdgeSlotKind.nextChapterPreview:
      case EdgeSlotKind.prevChapterPreview:
        _syncPagedZoomLock();
        break;
    }
  }

  /// Tracks whether the pager is at rest, and releases whoever waits for it.
  ///
  /// The pager reports `idle` once the drag AND the ballistic snap animation
  /// are over - that is the only safe moment to run heavy prefetching or
  /// replace the pager's item list (Mihon's rule: doing it mid-settle causes
  /// stutter and visible jumps).
  void _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      _pagerIdle = false;
      if (_mode != ReaderMode.vertical) {
        _prefetchQueue.setPaused(true);
      }
      if (notification.dragDetails != null) {
        _userDragging = true;
        _canvasPointerHadScroll = true;
        // Mihon parity (PagerViewer / WebtoonViewer / WebGpuViewer): dismiss
        // the reader HUD bars as soon as the user manually drags or scrolls
        // pages instead of leaving chrome lingering for 3 seconds.
        if (_overlayVisible && !_isScrubbingSlider && !_isSettingsSheetOpen) {
          _hideOverlay();
        }
        final m = notification.metrics;
        _dragStartedAtEdge =
            (m.maxScrollExtent > 0 && m.pixels >= m.maxScrollExtent - 1) ||
                m.pixels <= m.minScrollExtent + 1;
        if (_mode == ReaderMode.vertical) {
          _verticalUserScrolledSinceMount = true;
          _verticalLandingPending = false;
          _verticalLandingRaw = null;
          _verticalMountAnchorRaw = null;
          _verticalLandingAttempts = 0;
        }
      }
      _idleDebounceTimer?.cancel();
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _canvasPointerHadScroll = true;
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
      _edgeOverscroll = 0;
      _dragStartedAtEdge = false;
      _schedulePagerIdle();
    } else if (notification is UserScrollNotification) {
      if (notification.direction != ScrollDirection.idle) {
        _pagerIdle = false;
        if (_mode != ReaderMode.vertical) {
          _prefetchQueue.setPaused(true);
        }
        _userDragging = true;
        _canvasPointerHadScroll = true;
        if (_mode == ReaderMode.vertical) {
          _verticalUserScrolledSinceMount = true;
          _verticalLandingPending = false;
          _verticalLandingRaw = null;
          _verticalMountAnchorRaw = null;
          _verticalLandingAttempts = 0;
        }
        _idleDebounceTimer?.cancel();
        // A manual finger drag supersedes any in-flight tap/volume page turn.
        _clearPagedStepTarget();
      } else {
        _userDragging = false;
      }
    }

    // Swiping forward/backward while at edge transition slot:
    if (!_switchingChapter &&
        !_switchingMode &&
        !_verticalLandingPending &&
        !_edgeFired &&
        _dragStartedAtEdge &&
        _chapters != null) {
      if (_mode != ReaderMode.vertical && _pageController.hasClients) {
        final position = _pageController.position;
        final currentRaw = _displayedRawIndex ?? _pageController.page?.round();
        final currentItem =
            currentRaw != null ? _chainLayout.resolve(currentRaw) : null;
        final atForwardEdge = currentRaw != null &&
            (currentRaw >= _chainLayout.itemCount - 1 ||
                ((currentItem?.isFinishedInfo ?? false) &&
                    currentItem!.chapterIndex >= _chapterIndex));
        final atBackwardEdge = currentRaw != null &&
            (currentRaw <= 0 || (currentItem?.isPrevInfo ?? false));
        // At the forward transition slot (end of chain or PageView extent)
        if (atForwardEdge &&
            _hasNextChapter &&
            position.pixels >= position.maxScrollExtent - 1) {
          final isForward = (notification is OverscrollNotification &&
                  notification.overscroll > 0) ||
              (notification is ScrollUpdateNotification &&
                  notification.dragDetails != null &&
                  (notification.scrollDelta ?? 0) > 0);
          if (isForward) {
            final delta = notification is OverscrollNotification
                ? notification.overscroll.abs()
                : (notification as ScrollUpdateNotification).scrollDelta!.abs();
            _edgeOverscroll += delta;
            if (_edgeOverscroll > 15) {
              _edgeFired = true;
              _edgeOverscroll = 0;
              unawaited(HapticFeedback.lightImpact());
              unawaited(_switchChapter(1));
            }
          }
        } else if (atBackwardEdge &&
            _hasPrevChapter &&
            position.pixels <= position.minScrollExtent + 1) {
          final isBackward = (notification is OverscrollNotification &&
                  notification.overscroll < 0) ||
              (notification is ScrollUpdateNotification &&
                  notification.dragDetails != null &&
                  (notification.scrollDelta ?? 0) < 0);
          if (isBackward) {
            final delta = notification is OverscrollNotification
                ? notification.overscroll.abs()
                : (notification as ScrollUpdateNotification).scrollDelta!.abs();
            _edgeOverscroll += delta;
            if (_edgeOverscroll > 15) {
              _edgeFired = true;
              _edgeOverscroll = 0;
              unawaited(HapticFeedback.lightImpact());
              unawaited(_switchChapter(-1));
            }
          }
        }
      } else if (_mode == ReaderMode.vertical &&
          _verticalController.hasClients) {
        final position = _verticalController.position;
        if (_hasNextChapter &&
            position.maxScrollExtent > 0 &&
            position.pixels >= position.maxScrollExtent - 1) {
          final isPullUp = (notification is OverscrollNotification &&
                  notification.overscroll > 0) ||
              (notification is ScrollUpdateNotification &&
                  notification.dragDetails != null &&
                  (notification.scrollDelta ?? 0) > 0);
          if (isPullUp) {
            final delta = notification is OverscrollNotification
                ? notification.overscroll
                : (notification as ScrollUpdateNotification).scrollDelta!;
            _edgeOverscroll += delta;
            if (_edgeOverscroll > 20) {
              _edgeFired = true;
              _edgeOverscroll = 0;
              unawaited(HapticFeedback.lightImpact());
              unawaited(_switchChapter(1));
            }
          }
        } else if (_hasPrevChapter &&
            position.pixels <= position.minScrollExtent + 1) {
          final isPullDown = (notification is OverscrollNotification &&
                  notification.overscroll < 0) ||
              (notification is ScrollUpdateNotification &&
                  notification.dragDetails != null &&
                  (notification.scrollDelta ?? 0) < 0);
          if (isPullDown) {
            final delta = notification is OverscrollNotification
                ? notification.overscroll.abs()
                : (notification as ScrollUpdateNotification).scrollDelta!.abs();
            _edgeOverscroll += delta;
            if (_edgeOverscroll > 20) {
              _edgeFired = true;
              _edgeOverscroll = 0;
              unawaited(HapticFeedback.lightImpact());
              unawaited(_switchChapter(-1));
            }
          }
        }
      }
    }
  }

  /// How long to wait after the pager reports rest before running idle work.
  ///
  /// `ScrollEndNotification` already only fires once the ballistic settle has
  /// finished, so this is a coalescing window, not a settle delay. Two frames
  /// is enough to merge the notifications a rapid burst of turns produces;
  /// the previous 120 ms added two thirds of a second of dead time to every
  /// swipe before prefetching or progress saving began.
  static const Duration _pagerIdleDebounce = Duration(milliseconds: 32);

  void _schedulePagerIdle() {
    _idleDebounceTimer?.cancel();
    _idleDebounceTimer = Timer(_pagerIdleDebounce, () {
      if (!mounted) return;
      _idleFallbackTimer?.cancel();
      _pagerIdle = true;
      _prefetchQueue.setPaused(false);
      _pagerIdleWaiter?.complete();
      _pagerIdleWaiter = null;
      final critical = List<VoidCallback>.from(_criticalIdleWork);
      _criticalIdleWork.clear();
      for (final action in critical) {
        action();
      }
      final pending = List<VoidCallback>.from(_idleWork);
      _idleWork.clear();
      for (final action in pending) {
        action();
      }
    });
  }

  /// Runs [action] once the pager has come to rest.
  ///
  /// [fallback] is the safety net: a pager that never reports idle (never
  /// attached, or a gesture that ends outside the viewport) must not
  /// strand the work.
  void _whenPagerIdle(
    VoidCallback action, {
    Duration fallback = const Duration(milliseconds: 600),
    bool coalesce = true,
  }) {
    if (_pagerIdle) {
      if (coalesce) {
        _idleWork
          ..clear()
          ..add(action);
      } else {
        _criticalIdleWork.add(action);
      }
      // Debounce even when idle so that rapid consecutive page turns coalesce
      // and do not flood image preloading or storage writes.
      _idleDebounceTimer?.cancel();
      _idleDebounceTimer = Timer(_pagerIdleDebounce, () {
        if (!mounted) return;
        final critical = List<VoidCallback>.from(_criticalIdleWork);
        _criticalIdleWork.clear();
        for (final item in critical) {
          item();
        }
        final pending = List<VoidCallback>.from(_idleWork);
        _idleWork.clear();
        for (final item in pending) {
          item();
        }
      });
      return;
    }
    if (coalesce) {
      // Coalesce: keep only the latest idle action during active scrolling.
      _idleWork
        ..clear()
        ..add(action);
    } else {
      _criticalIdleWork.add(action);
    }
    void scheduleFallback() {
      _idleFallbackTimer?.cancel();
      _idleFallbackTimer = Timer(fallback, () {
        if (!mounted) return;
        // Never flush rebuilds or chain shifts while a finger is actively
        // dragging: wait for ScrollEndNotification (or re-arm the safety net).
        if (_userDragging) {
          scheduleFallback();
          return;
        }
        _pagerIdle = true;
        _prefetchQueue.setPaused(false);
        _pagerIdleWaiter?.complete();
        _pagerIdleWaiter = null;
        final critical = List<VoidCallback>.from(_criticalIdleWork);
        _criticalIdleWork.clear();
        for (final item in critical) {
          item();
        }
        if (coalesce && _idleWork.remove(action)) action();
      });
    }
    scheduleFallback();
  }

  /// Completes when the pager comes to rest.
  ///
  /// The timeout is a safety net: a pager that never reports idle (never
  /// attached, disposed mid-gesture) must not strand the reader.
  Future<void> _waitForPagerIdle() {
    if (_pagerIdle) return Future<void>.value();
    final waiter = _pagerIdleWaiter ??= Completer<void>();
    return waiter.future.timeout(
      const Duration(milliseconds: 800),
      onTimeout: () {},
    );
  }

  // ------------------------------------------------------------- strip zoom

  Matrix4 _buildVerticalMatrix(double zoom, Offset offset, Size size) {
    if (zoom <= 1.01) return Matrix4.identity();
    final clampedX = offset.dx.clamp((1.0 - zoom) * size.width, 0.0);
    final clampedY = offset.dy.clamp((1.0 - zoom) * size.height, 0.0);
    return Matrix4.identity()
      ..translateByDouble(clampedX, clampedY, 0.0, 1.0)
      ..scaleByDouble(zoom, zoom, 1.0, 1.0);
  }

  /// Keeps the stored offset inside the same range the matrix clamps to.
  /// Letting it drift past the edge is what made a zoomed strip feel stuck:
  /// after panning into the boundary, reversing direction first had to
  /// unwind all the accumulated off-screen offset before anything moved.
  Offset _clampVerticalOffset(Offset offset) {
    if (_verticalZoom <= 1.01) return Offset.zero;
    final size = _cachedViewportSize.isEmpty
        ? MediaQuery.sizeOf(context)
        : _cachedViewportSize;
    return Offset(
      offset.dx.clamp((1.0 - _verticalZoom) * size.width, 0.0),
      offset.dy.clamp((1.0 - _verticalZoom) * size.height, 0.0),
    );
  }

  void _applyVerticalOffset(Offset offset) {
    final clamped = _clampVerticalOffset(offset);
    _verticalOffset = clamped;
    final size = _cachedViewportSize.isEmpty
        ? MediaQuery.sizeOf(context)
        : _cachedViewportSize;
    _verticalMatrixNotifier.value = _buildVerticalMatrix(
      _verticalZoom,
      clamped,
      size,
    );
  }

  void _onStripPointerDown(PointerDownEvent event) {
    _verticalFlingAnim?.stop();
    _pinchPointers[event.pointer] = event.position;
    if (_pinchPointers.length == 2) {
      _startPinch();
    } else if (_pinchPointers.length == 1 && _verticalZoom > 1.05) {
      _lastPanPos = event.position;
      _verticalPanVelocity = Offset.zero;
      _verticalPanStamp = null;
    }
  }

  void _onStripPointerMove(PointerMoveEvent event) {
    if (!_pinchPointers.containsKey(event.pointer)) return;
    _pinchPointers[event.pointer] = event.position;
    if (_pinchPointers.length >= 2) {
      _updatePinch();
    } else if (_pinchPointers.length == 1 && _verticalZoom > 1.05) {
      final delta = event.position - (_lastPanPos ?? event.position);
      _lastPanPos = event.position;
      _panVertical(delta);
      final stamp = _verticalPanStamp;
      if (stamp != null) {
        final dt = (event.timeStamp - stamp).inMicroseconds / 1000000.0;
        if (dt > 0.0005) {
          // Light smoothing: raw single-frame velocity is noisy enough to
          // send a flick sideways.
          _verticalPanVelocity =
              _verticalPanVelocity * 0.55 + (delta / dt) * 0.45;
        }
      }
      _verticalPanStamp = event.timeStamp;
    }
  }

  void _onStripPointerUp(PointerEvent event) {
    _pinchPointers.remove(event.pointer);
    if (_pinchPointers.length < 2) _pinchStartDistance = 0;
    if (_pinchPointers.isEmpty) {
      _lastPanPos = null;
      _verticalPanStamp = null;
      final velocity = _verticalPanVelocity;
      _verticalPanVelocity = Offset.zero;
      if (_verticalZoom > 1.05 && velocity.distance > 120.0) {
        _startVerticalFling(velocity);
      }
      if (_verticalZoom < 1.0 || _verticalZoom > _maxVerticalZoom) {
        _snapVerticalZoomBounds();
      }
    }
  }

  /// Coast the zoomed strip after a one-finger swipe. Travel is
  /// proportional to the release velocity and decelerates to a stop, with
  /// every frame clamped to the image edges.
  void _startVerticalFling(Offset velocity) {
    _verticalFlingAnim?.dispose();
    final start = _verticalOffset;
    final travel = velocity * 0.11;
    final milliseconds =
        (velocity.distance / 4.0).clamp(120.0, 700.0).round();
    final anim = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: milliseconds),
    );
    _verticalFlingAnim = anim;
    var handedOff = false;
    anim.addListener(() {
      if (!mounted) return;
      final t = Curves.decelerate.transform(anim.value);
      final proposed = start + travel * t;
      final clamped = _clampVerticalOffset(proposed);
      _applyVerticalOffset(clamped);
      if (!handedOff &&
          (proposed.dy - clamped.dy).abs() > 0.5 &&
          _verticalZoom > 1.05 &&
          _verticalController.hasClients) {
        final pos = _verticalController.position;
        if (pos is ScrollPositionWithSingleContext) {
          final remaining = (1.0 - anim.value).clamp(0.0, 1.0);
          final stripVelocity = -(velocity.dy / _verticalZoom) * remaining;
          if (stripVelocity.abs() > 120.0) {
            handedOff = true;
            pos.goBallistic(stripVelocity);
          }
        }
      }
    });
    anim.forward(from: 0.0);
  }

  void _startPinch() {
    final points = _pinchPointers.values.toList();
    if (points.length < 2) return;
    _pinchStartDistance = (points[0] - points[1]).distance;
    _pinchStartZoom = _verticalZoom;
    _pinchStartOffset = _verticalOffset;
  }

  void _updatePinch() {
    if (_pinchStartDistance <= 0) {
      _startPinch();
      return;
    }
    final points = _pinchPointers.values.toList();
    if (points.length < 2) return;
    final distance = (points[0] - points[1]).distance;
    if (distance <= 0) return;
    final currentFocal = Offset(
      (points[0].dx + points[1].dx) / 2,
      (points[0].dy + points[1].dy) / 2,
    );
    final scaleDelta = distance / _pinchStartDistance;
    final nextZoom =
        (_pinchStartZoom * scaleDelta).clamp(0.8, _maxVerticalZoom * 1.5);

    final newOffset = Offset(
      currentFocal.dx -
          (currentFocal.dx - _pinchStartOffset.dx) *
              (nextZoom / (_pinchStartZoom > 0.01 ? _pinchStartZoom : 1.0)),
      currentFocal.dy -
          (currentFocal.dy - _pinchStartOffset.dy) *
              (nextZoom / (_pinchStartZoom > 0.01 ? _pinchStartZoom : 1.0)),
    );
    _verticalZoom = nextZoom;
    _verticalZoomActive.value = nextZoom > 1.05;
    _applyVerticalOffset(newOffset);
  }

  void _panVertical(Offset delta) {
    final desired = _verticalOffset + delta;
    final clamped = _clampVerticalOffset(desired);
    final overflowY = desired.dy - clamped.dy;
    _applyVerticalOffset(clamped);
    // Forward vertical pan overflow directly into the ListView scroll offset
    // so zoomed webtoon readers can scroll continuously through the chapter.
    if (overflowY.abs() > 0.01 &&
        _verticalZoom > 1.05 &&
        _verticalController.hasClients) {
      final pos = _verticalController.position;
      final nextScroll = (pos.pixels - (overflowY / _verticalZoom))
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      if ((nextScroll - pos.pixels).abs() > 0.01) {
        _verticalUserScrolledSinceMount = true;
        _verticalMountAnchorRaw = null;
        _verticalController.jumpTo(nextScroll);
      }
    }
  }

  void _snapVerticalZoomBounds() {
    if (_verticalZoom < 1.0) {
      _animateVerticalZoom(1.0);
    } else if (_verticalZoom > _maxVerticalZoom) {
      _animateVerticalZoom(_maxVerticalZoom);
    }
  }

  void _animateVerticalZoom(
    double targetZoom, {
    Offset? focal,
    bool fromDoubleTap = false,
  }) {
    final startZoom = _verticalZoom;
    final startOffset = _verticalOffset;
    final size = MediaQuery.sizeOf(context);
    final anchor = focal ?? Offset(size.width / 2, size.height / 2);

    Offset targetOffset;
    if (targetZoom <= 1.01) {
      targetOffset = Offset.zero;
    } else {
      targetOffset = Offset(
        anchor.dx -
            (anchor.dx - startOffset.dx) *
                (targetZoom / (startZoom > 0.01 ? startZoom : 1.0)),
        anchor.dy -
            (anchor.dy - startOffset.dy) *
                (targetZoom / (startZoom > 0.01 ? startZoom : 1.0)),
      );
    }

    _verticalFlingAnim?.stop();
    _verticalZoom = targetZoom;
    _verticalZoomActive.value = targetZoom > 1.05;
    _verticalOffset = _clampVerticalOffset(targetOffset);

    _verticalZoomAnim?.dispose();
    _verticalZoomAnim = null;

    if (fromDoubleTap && _doubleTapZoomSpeed == ReaderDoubleTapZoomSpeed.none) {
      _verticalMatrixNotifier.value =
          _buildVerticalMatrix(targetZoom, _verticalOffset, size);
      return;
    }

    final duration = fromDoubleTap
        ? _doubleTapZoomSpeed.duration
        : const Duration(milliseconds: 240);
    final curve = fromDoubleTap
        ? _doubleTapZoomSpeed.curve
        : Curves.easeOutCubic;

    final anim = AnimationController(
      vsync: this,
      duration: duration,
    );
    _verticalZoomAnim = anim;
    anim.addListener(() {
      final t = curve.transform(anim.value);
      final currentZoom = ui.lerpDouble(startZoom, targetZoom, t)!;
      final currentOffset = Offset.lerp(startOffset, _verticalOffset, t)!;
      _verticalMatrixNotifier.value =
          _buildVerticalMatrix(currentZoom, currentOffset, size);
    });
    anim.forward(from: 0.0);
  }

  void _toggleVerticalZoom(Offset focal) {
    if (_verticalZoom > 1.05) {
      _animateVerticalZoom(1.0, focal: focal, fromDoubleTap: true);
    } else {
      _animateVerticalZoom(
        _doubleTapZoomFactor,
        focal: focal,
        fromDoubleTap: true,
      );
    }
  }

  /// Last scroll offset at which [_onVerticalScroll] actually mapped a tile.
  double? _lastVerticalScrollEvalOffset;

  /// Minimum scroll distance between tile mappings.
  ///
  /// A page tile is over a thousand logical pixels tall, so remapping the
  /// index on every `ScrollUpdateNotification` (one per frame, and Flutter
  /// can emit several per frame) does the same lookup dozens of times for a
  /// position that has not changed page. 24 px is well under a page and well
  /// over a frame's worth of scrolling.
  static const double _verticalScrollEvalStep = 24.0;

  void _onVerticalScroll({bool force = false}) {
    final controller = _verticalController;
    if (!controller.hasClients || _pages.isEmpty) return;
    // A chain-front-insertion jump just repositioned the list onto the
    // item that was already on screen; the jump's own scroll update must
    // not re-map (estimated heights could resolve it to a neighbour).
    if (_suppressVerticalEvalAfterChainJump) return;
    // A chapter mount is still anchoring the strip on its landing page. The
    // list reports transient extents until that jump lands, and a transient
    // `atEnd` used to be dispatched as "the reader is on the FINISHED tile" -
    // which both showed the panel on open and wrote the last page as the
    // reader's position.
    if (_verticalLandingPending) return;

    final position = controller.position;
    final atEnd = position.maxScrollExtent > 0 &&
        position.pixels >= position.maxScrollExtent - 1;
    if (!force && !atEnd) {
      final last = _lastVerticalScrollEvalOffset;
      if (last != null &&
          (position.pixels - last).abs() < _verticalScrollEvalStep) {
        return;
      }
    }
    _lastVerticalScrollEvalOffset = position.pixels;

    // Item-based edges: whichever tile starts at the TOP of the viewport IS
    // the current position, fed through the SAME dispatch the paged gallery
    // uses. Resting on an info/dead-end tile stays passive; resting on a
    // trigger fires the switch exactly once (the guard lives in
    // [_handleDisplayIndex]/[_edgeFired]).
    //
    // The top edge is the anchor, not the centre: a page shorter than the
    // viewport would put the centre on the NEXT page, so the reader would
    // be told they had already moved on.
    // The very END of the strip is decided by the scroll position itself:
    // the tile heights are only known once the tiles have been laid out,
    // so the index mapping can still lag behind the real geometry and the
    // trigger would stay out of reach. The list knows where its end is.
    if (atEnd) {
      if (!_verticalUserScrolledSinceMount) {
        // The strip sits at its end but the reader never moved it there: this
        // is a mount jump clamped by still-estimated geometry (a downloaded
        // chapter decodes its pages from disk, so the first frames only carry
        // placeholder heights). Dispatching the trailing tile here is what
        // showed the FINISHED panel on open and recorded the last page as the
        // reading position. Stay on the page the chapter opened on, and re-arm
        // the landing with the geometry that is measured by now.
        final anchorRaw = _verticalLandingRaw ??
            _verticalMountAnchorRaw ??
            _chainLayout.rawIndexForPage(_chapterIndex, _pageIndex);
        if (anchorRaw != null && !_verticalLandingPending) {
          _verticalLandingRaw = anchorRaw;
          _verticalLandingAttempts = 0;
          _verticalLandingPending = true;
          _anchorVerticalLanding();
        }
        final raw = anchorRaw ?? _displayedRawIndex;
        if (raw != null && _chainLayout.resolve(raw).isPage) {
          _handleDisplayIndex(raw);
        }
        return;
      }
      final layout = _verticalLayout;
      _handleDisplayIndex((layout.itemCount - 1).clamp(0, layout.itemCount));
      return;
    }

    final liveRaw = _visibleVerticalRawIndex();
    final mappedRaw = liveRaw ?? _verticalLayout.itemAt(controller.offset);
    if (!_verticalUserScrolledSinceMount) {
      final mappedItem = _chainLayout.resolve(mappedRaw);
      if (!mappedItem.isPage) {
        // A layout shift (disk image decode or immersive-mode viewport resize)
        // nudged an edge tile (START OF BOOK / PREVIOUS / FINISHED / NO MORE
        // CHAPTERS) into view before the reader ever touched the strip.
        // Re-anchor back onto the opened page rather than resting on the edge.
        final anchorRaw = _verticalLandingRaw ??
            _verticalMountAnchorRaw ??
            _chainLayout.rawIndexForPage(_chapterIndex, _pageIndex);
        if (anchorRaw != null && !_verticalLandingPending) {
          _verticalLandingRaw = anchorRaw;
          _verticalLandingAttempts = 0;
          _verticalLandingPending = true;
          _anchorVerticalLanding();
        }
        return;
      }
    }
    _handleDisplayIndex(mappedRaw);
  }

  /// Schedules a Mihon-style trailing-debounced progress write (2s after the
  /// reader settles on an intermediate page, or immediately on reaching the
  /// last page of the chapter).
  void _scheduleProgressSave() {
    _progressSaveTimer?.cancel();
    _progressSaveTimer = null;
    if (!mounted || _leaving || _pages.isEmpty) return;
    if (_pageIndex >= _pages.length - 1) {
      unawaited(_saveProgress(force: true, notify: false));
      return;
    }
    _progressSaveTimer = Timer(const Duration(seconds: 2), () {
      _progressSaveTimer = null;
      if (!mounted || _leaving) return;
      unawaited(_saveProgress(force: true, notify: false));
    });
  }

  Future<void> _saveProgress({
    bool force = false,
    bool? markCompleted,
    int? chapterIndexOverride,
    int? pageIndexOverride,
    int? totalPagesOverride,
    bool notify = true,
  }) async {
    if (force) {
      _progressSaveTimer?.cancel();
      _progressSaveTimer = null;
    }
    final chapters = _chapters;
    // A chapter open moves [_chapterIndex] before its pages arrive. Until they
    // do, the chapter actually on screen is the snapshot (see
    // [_onScreenSnapshot]); writing the outgoing page against the incoming
    // chapter is what could mark an unread chapter as finished.
    final snapshot =
        chapterIndexOverride == null && pageIndexOverride == null
            ? _onScreenSnapshot
            : null;
    final targetChapterIndex =
        chapterIndexOverride ?? snapshot?.chapterIndex ?? _chapterIndex;
    final targetTotalPages =
        totalPagesOverride ?? snapshot?.totalPages ?? _pages.length;
    if (chapters == null ||
        targetTotalPages <= 0 ||
        targetChapterIndex < 0 ||
        targetChapterIndex >= chapters.length) {
      return;
    }

    // Incognito mode: Pause reading history and progress saving
    if (MihonExtensionService.instance.isIncognitoActive(sourceId: _source.id)) {
      return;
    }

    final now = DateTime.now();
    if (!force && now.difference(_lastSave) < const Duration(seconds: 3)) {
      return;
    }
    _lastSave = now;
    final chapter = chapters[targetChapterIndex];
    final targetPageIndex =
        pageIndexOverride ?? snapshot?.pageIndex ?? _pageIndex;
    // Completion reads ONLY the logical page index vs [targetTotalPages].
    // Transition slots never write progress (info/dead-end tiles are
    // passive in [_handleDisplayIndex]), so slot math cannot skew this.
    final chapterCompleted = markCompleted ??
        (targetTotalPages > 0 && targetPageIndex >= targetTotalPages - 1);

    // Map back to the unfiltered source list when available so saved
    // chapterIndex / totalChapters remain canonical if filters change later.
    final allChapters = _allChapters;
    final canonicalIndex = allChapters != null
        ? allChapters.indexWhere((c) => c.id == chapter.id)
        : -1;
    final saveChapterIndex =
        canonicalIndex >= 0 ? canonicalIndex : targetChapterIndex;
    final saveTotalChapters = allChapters != null && allChapters.isNotEmpty
        ? allChapters.length
        : chapters.length;

    // Bookmarks track every title. Entry-mode titles have no Jikan record,
    // so the stable source-scoped key is passed through explicitly.
    final durationDelta = _consumeReadDurationMs();
    final isIncognito = MihonExtensionService.instance
        .isIncognitoActive(sourceId: _source.id);
    if (!isIncognito && _bookmarkKey.isNotEmpty) {
      unawaited(
        ReadingHistoryStore.instance.recordRead(
          bookmarkKey: _bookmarkKey,
          chapterId: chapter.id,
          title: _title,
          coverUrl: widget.entry?.coverUrl ?? widget.manga?.coverUrl ?? '',
          sourceId: _source.id,
          sourceKey: widget.entry?.key ?? '',
          chapterLabel: chapter.label,
          chapterNumber: chapter.number,
          addedDurationMs: durationDelta,
          incognito: isIncognito,
        ),
      );
    }
    await context.read<BookmarkProvider>().saveProgress(
      manga: widget.manga ??
          Manga(
            id: 0,
            title: _title,
            coverUrl: widget.entry?.coverUrl ?? '',
          ),
      keyOverride: widget.entry != null ? _bookmarkKey : null,
      sourceId: widget.entry != null ? _source.id : null,
      sourceKey: widget.entry?.key,
      chapterId: chapter.id,
      chapterLabel: chapter.label,
      chapterIndex: saveChapterIndex,
      // The saved page is the real position in BOTH modes. Vertical used to
      // clamp this to 0, which threw the position away on every write made
      // while reading a strip: the bookmark said "page 1", so reopening
      // resumed at the top and the chapter list never showed a "Page N"
      // chip. [_resolveInitialPageForApply] -> [_applyPages] already mounts
      // the strip on a restored page, so nothing ever needed the clamp.
      page: targetPageIndex,
      totalPages: targetTotalPages,
      totalChapters: saveTotalChapters,
      chapterCompleted: chapterCompleted,
      addReadDurationMs: durationDelta,
      notify: notify,
    );
  }

  /// Exit side effects shared by programmatic pops ([_handlePop]) and
  /// predictive back system pops ([PopScope.onPopInvokedWithResult]).
  void _runExitSideEffects() {
    if (_leaving) return;
    _leaving = true;
    _stopAutoScrollTimer();
    unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(_saveProgress(force: true).catchError((Object _) {}));
  }

  /// Immediate exit reached by in-reader back buttons and dead-end pills.
  /// Never blocks route popping on progress writes or auto-opens next chapter.
  void _handlePop() {
    _runExitSideEffects();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @visibleForTesting
  void handlePopForTest() => _handlePop();

  bool _isScrubbingSlider = false;

  void _showOverlay() {
    _overlayVisibleNotifier.value = true;
    _overlayTimer?.cancel();
    if (!_isScrubbingSlider && !_isSettingsSheetOpen) {
      _overlayTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && !_isScrubbingSlider && !_isSettingsSheetOpen) {
          _overlayVisibleNotifier.value = false;
        }
      });
    }
  }

  void _hideOverlay() {
    _overlayTimer?.cancel();
    if (_overlayVisibleNotifier.value) {
      _overlayVisibleNotifier.value = false;
    }
  }

  void _toggleOverlay() {
    if (_overlayVisible) {
      _overlayTimer?.cancel();
      _overlayVisibleNotifier.value = false;
    } else {
      _showOverlay();
    }
  }

  bool get _canDoubleTapZoom =>
      _error == null &&
      _pageError == null &&
      _pages.isNotEmpty &&
      (_mode == ReaderMode.vertical || _isDisplayedSlotPage) &&
      !_pageErrors.contains(_pageIndex);

  /// Whether a pointer at [global] may begin a double tap.
  ///
  /// A tap in a page-turn zone has exactly one job: turn the page, on
  /// pointer-up. Letting the double-tap recognizer join the arena there buys a
  /// zoom gesture nobody asked for at the cost of holding every page turn for
  /// `kDoubleTapTimeout`. Everywhere else - vertical mode, the centre zone,
  /// and with tap paging off - the double tap keeps working exactly as before.
  bool _allowsDoubleTapZoomAt(Offset global) {
    if (!_canDoubleTapZoom) return false;
    if (_mode == ReaderMode.vertical) return true;
    // When the active page is already zoomed in, allow double-tapping anywhere
    // on screen to smoothly zoom back out.
    if (_pagedZoomActive.value) return true;
    if (!_tapPaging) return true;
    final size = MediaQuery.sizeOf(context);
    final nx = size.width > 0 ? global.dx / size.width : 0.5;
    final ny = size.height > 0 ? global.dy / size.height : 0.5;
    return resolveTapZoneAction(
          layout: _tapZoneLayout,
          normalized: Offset(nx, ny),
          isRtl: _mode == ReaderMode.rtl,
          invertTaps: _invertTaps,
          controlsTapSensitivity: _controlsTapSensitivity,
        ) ==
        TapZoneAction.menu;
  }

  void _recordPageError(int pageIndex) {
    final added = _pageErrors.add(pageIndex);
    if (added && pageIndex == _pageIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// Native `onDoubleTap` callback from `reader_gesture_catcher`.
  ///
  /// Because `PhotoView` has `disableDoubleTap: true` and `reader_gesture_catcher`
  /// owns both `onTapUp` and `onDoubleTap` in the same Flutter gesture arena,
  /// double-tapping NEVER races with `PhotoView` and NEVER triggers `_toggleOverlay`.
  void _onCanvasDoubleTap() {
    if (_error != null || _pageError != null || _pages.isEmpty) return;
    if (_mode != ReaderMode.vertical && !_isDisplayedSlotPage) return;
    final focal =
        _pendingDoubleTapPosition ?? MediaQuery.sizeOf(context).center(Offset.zero);
    _pendingDoubleTapPosition = null;
    if (_mode == ReaderMode.vertical) {
      _toggleVerticalZoom(focal);
    } else {
      _togglePagedZoom(focal);
    }
  }

  /// Mihon-style 2-step focal-point zoom in paged modes (`1x <-> _doubleTapZoomFactor`).
  ///
  /// Uses the same viewport-normalized GPU `Matrix4` animation (`240ms`,
  /// `Curves.easeOutCubic`) as the vertical reader: `zoom == 1.0` is always
  /// fitted to screen, so double-tapping a fresh slide or chapter works on
  /// Frame 0 with zero `scale == null` race and zero snap-to-center quirk.
  void _togglePagedZoom(Offset global) {
    _snapPagerIfSettling();
    final half = _activeSpreadHalf;
    final ctrl = _pagedControllerFor(
      _chapterIndex,
      _pageIndex,
      spreadHalf: half >= 0 ? half : null,
    );
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final startZoom = ctrl.zoom;
    final startOffset = ctrl.offset;
    final isZoomedAwayFromBase =
        ctrl.isZoomed || ctrl.zoom < MangaPageController.minZoom - 0.01;
    final targetZoom = isZoomedAwayFromBase
        ? MangaPageController.minZoom
        : _doubleTapZoomFactor;
    final targetOffset =
        (targetZoom - MangaPageController.minZoom).abs() <= 0.01 &&
                !ctrl.canPan(size)
            ? Offset.zero
            : MangaPageController.computeFocalOffset(
                focal: global,
                fromZoom: startZoom,
                fromOffset: startOffset,
                toZoom: targetZoom,
                viewportSize: size,
                imageSize: ctrl.imageSize,
                scaleType: _scaleType,
                devicePixelRatio: dpr,
              );

    _pagedZoomAnim?.dispose();
    _pagedZoomAnim = null;

    if (_doubleTapZoomSpeed == ReaderDoubleTapZoomSpeed.none) {
      if ((targetZoom - MangaPageController.minZoom).abs() <= 0.01 &&
          !ctrl.canPan(size)) {
        ctrl.reset();
      } else {
        ctrl.setTransform(
          zoom: targetZoom,
          offset: targetOffset,
          viewportSize: size,
        );
      }
      return;
    }

    final anim = AnimationController(
      vsync: this,
      duration: _doubleTapZoomSpeed.duration,
    );
    final curve = _doubleTapZoomSpeed.curve;
    _pagedZoomAnim = anim;
    anim.addListener(() {
      if (!mounted) return;
      final t = curve.transform(anim.value);
      ctrl.setAnimatedTransform(
        zoom: ui.lerpDouble(startZoom, targetZoom, t)!,
        offset: Offset.lerp(startOffset, targetOffset, t)!,
        viewportSize: size,
      );
    });
    anim.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          (targetZoom - MangaPageController.minZoom).abs() <= 0.01 &&
          !ctrl.canPan(size)) {
        ctrl.reset();
      }
    });
    anim.forward(from: 0.0);
  }

  /// The catcher is the only tappable layer above the page body - its
  /// translucent behavior wins the gesture arena over anything rendered
  /// inside the pages (a body-level button can never receive a tap), so
  /// every canvas single-tap is routed here by position:
  ///  - full-screen load error -> reload the chapter list / page list,
  ///    except taps on the 'Open series page' link which open the
  ///    in-app WebView,
  ///  - failed page image on the visible page -> reload THAT page silently
  ///    without popping open the top/bottom reader bars,
  ///  - tap-paging edge zones (when enabled) -> step forward/back,
  ///  - otherwise -> toggle the top/bottom chrome overlay.
  void _onCanvasTapUp(Offset global) {
    final suppressUntil = _suppressCanvasTapUntil;
    if (suppressUntil != null && DateTime.now().isBefore(suppressUntil)) {
      _suppressCanvasTapUntil = null;
      return;
    }
    if (_error != null || _pageError != null) {
      if (_keyContains(_errorBackKey, global)) {
        _handlePop();
        return;
      }
      final link = _seriesLinkKey.currentContext?.findRenderObject();
      if (!_errorIsOffline &&
          !_pageErrorIsOffline &&
          _seriesPageOpener != null &&
          link is RenderBox &&
          link.hasSize &&
          (link.localToGlobal(Offset.zero) & link.size).contains(global)) {
        _openSeriesPage();
        return;
      }
      if (_error != null) {
        _retryChapters();
      } else {
        _retryChapterPages();
      }
      return;
    }
    // Dead-end tiles: 'Back to details' pill taps pop through the catcher
    // (a body-level button can never win the gesture arena). Checked
    // before the page-retry branch - a dead-end tile shows no page image,
    // so an errored neighbouring page must not steal the tap.
    if (_keyContains(_backwardDeadEndKey, global) ||
        _keyContains(_forwardDeadEndKey, global)) {
      _handlePop();
      return;
    }
    // Failed page retry (never reveals the top/bottom chrome):
    // 1. Exact hit-test on any visible failed page's retry UI bounds
    for (final page in _pageErrors.toList()) {
      if (_keyContains(_pageRetryContainerKeys[page], global)) {
        _pageErrors.remove(page);
        unawaited(_retryPage(page));
        return;
      }
    }
    // 2. In vertical scroll mode, hit-test the tapped page tile
    if (_mode == ReaderMode.vertical && _verticalController.hasClients && _pages.isNotEmpty) {
      final layout = _verticalLayout;
      final listY = _verticalController.offset + global.dy;
      final tappedRaw = layout.itemAt(listY);
      final tappedItem = _chainLayout.resolve(tappedRaw);
      if (tappedItem.isPage &&
          tappedItem.chapterIndex == _chapterIndex &&
          _pageErrors.remove(tappedItem.pageIndex)) {
        unawaited(_retryPage(tappedItem.pageIndex));
        return;
      }
    } else if (_isDisplayedSlotPage && _pageErrors.remove(_pageIndex)) {
      // 3. Horizontal paged mode fallback
      unawaited(_retryPage(_pageIndex));
      return;
    }

    // Reject accidental taps coming from short/aborted swipes, diagonal drags,
    // pinch-zooms, or active pager scrolls so swiping never pops open the bars.
    // Tighter sensitivity shrinks both the allowed finger drift (6.4..12.0dp,
    // strictly below Flutter's 18dp touch slop) and the center tap zone.
    final maxTapDrift = 5.0 + 7.0 * _controlsTapSensitivity;
    if (_canvasPointerHadScroll ||
        _canvasPointerMultiTouch ||
        _userDragging ||
        _canvasPointerMaxDrift > maxTapDrift) {
      return;
    }

    // Tap-paging zones (Default, L-shaped, Kindlish, Edge, Disabled):
    final size = MediaQuery.sizeOf(context);
    final nx = size.width > 0 ? global.dx / size.width : 0.5;
    final ny = size.height > 0 ? global.dy / size.height : 0.5;
    if (_tapPaging && _mode != ReaderMode.vertical && _pages.isNotEmpty) {
      final action = resolveTapZoneAction(
        layout: _tapZoneLayout,
        normalized: Offset(nx, ny),
        isRtl: _mode == ReaderMode.rtl,
        invertTaps: _invertTaps,
        controlsTapSensitivity: _controlsTapSensitivity,
      );
      if (action != TapZoneAction.menu) {
        final forward = action == TapZoneAction.next;
        // Turning pages via tap zones keeps reading distraction-free: dismiss
        // the HUD if it was visible instead of flashing it open on every tap.
        _hideOverlay();
        if (_isDisplayedSlotPage &&
            (_pagedControllers[(_chapterIndex, _pageIndex, _activeSpreadHalf)]
                    ?.stepSpreadHalf(forward ? 1 : -1) ??
                false)) {
          return;
        }
        _stepPagedSlot(forward ? 1 : -1);
        return;
      }
    } else if (!_overlayVisible &&
        !isWithinControlsTapZone(
          normalized: Offset(nx, ny),
          sensitivity: _controlsTapSensitivity,
        )) {
      // Ignore accidental edge taps outside the configured controls zone while
      // the top and bottom bars are hidden.
      return;
    }

    _toggleOverlay();
  }


  /// Long-press on the canvas offers page actions (share / save / copy) -
  /// only while a REAL page tile is displayed and the reader is healthy.
  void _onReaderLongPress(Offset global) {
    if (_error != null || _pageError != null) return;
    if (_pages.isEmpty) return;
    final raw = _displayedRawIndex;
    if (raw == null) return;
    final item = _chainLayout.resolve(raw);
    if (!item.isPage) return;
    final page = item.pageIndex.clamp(0, _currentPageCount - 1);
    _showPageActions(page);
  }

  bool _keyContains(GlobalKey? key, Offset global) {
    final ro = key?.currentContext?.findRenderObject();
    return ro is RenderBox &&
        ro.hasSize &&
        (ro.localToGlobal(Offset.zero) & ro.size).contains(global);
  }

  void _jumpToLogical(int logical) {
    final target = logical.clamp(0, _currentPageCount - 1);
    final targetRaw = _chainLayout.rawIndexForPage(_chapterIndex, target) ??
        ((_chainLayout.startRawIndexForChapter(_chapterIndex) ?? 1) + target);
    if (_mode == ReaderMode.vertical) {
      if (!_verticalController.hasClients) return;
      _verticalUserScrolledSinceMount = true;
      _verticalMountAnchorRaw = null;
      _verticalLandingPending = false;
      _verticalLandingRaw = null;
      final layout = _verticalLayout;
      _verticalController.animateTo(
        layout.itemTop(targetRaw),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
      _displayedRawIndex = targetRaw;
    } else if (_pageController.hasClients) {
      _pageController.jumpToPage(targetRaw);
      _displayedRawIndex = targetRaw;
      _clearPagedStepTarget();
      _syncPagedZoomLock();
    }
    _pageIndex = target;
    _pageNotifier.value = target;
    _armActivePageGate(_chapterIndex, target);
    _prefetchAheadImages();
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final prevViewportHeight = _cachedViewportSize.height;
    _cachedViewportSize = MediaQuery.sizeOf(context);
    if (_mode == ReaderMode.vertical &&
        !_verticalUserScrolledSinceMount &&
        _pages.isNotEmpty &&
        prevViewportHeight > 0 &&
        (_cachedViewportSize.height - prevViewportHeight).abs() > 1.0) {
      final anchorRaw = _verticalLandingRaw ??
          _verticalMountAnchorRaw ??
          _chainLayout.rawIndexForPage(_chapterIndex, _pageIndex);
      if (anchorRaw != null && !_verticalLandingPending) {
        _verticalLandingRaw = anchorRaw;
        _verticalLandingAttempts = 0;
        _verticalLandingPending = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _anchorVerticalLanding();
        });
      }
    }
    ({
      bool dynamicCoverTheme,
      CoverPaletteStyle coverPaletteStyle,
      bool pureBlack,
    })? themeSlice;
    try {
      themeSlice = context.select<
          ThemeProvider?,
          ({
            bool dynamicCoverTheme,
            CoverPaletteStyle coverPaletteStyle,
            bool pureBlack,
          })?>(
        (tp) => tp == null
            ? null
            : (
                dynamicCoverTheme: tp.dynamicCoverTheme,
                coverPaletteStyle: tp.coverPaletteStyle,
                pureBlack: tp.pureBlack,
              ),
      );
    } catch (_) {}
    // canPop:true on pushed routes enables Android 14+ predictive back while
    // running exit side effects on pop. On a root route (isFirst == true),
    // Navigator.maybePop() would not invoke onPopInvokedWithResult if canPop
    // were true, so keep canPop false there to guarantee progress flushes.
    final canPopRoute = !(ModalRoute.of(context)?.isFirst ?? true);
    return CoverThemeScope(
      coverUrl: widget.entry?.coverUrl ?? widget.manga?.coverUrl ?? '',
      cacheKey: _bookmarkKey,
      enabled: themeSlice?.dynamicCoverTheme ?? false,
      style: themeSlice?.coverPaletteStyle ?? CoverPaletteStyle.tonalSpot,
      pureBlack: themeSlice?.pureBlack ?? false,
      child: PopScope(
      canPop: canPopRoute,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !canPopRoute) {
          _runExitSideEffects();
        }
      },
      child: Scaffold(
        backgroundColor: _backgroundColor.color,
        body: Focus(
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: SafeArea(
                    top: !_displayCutout,
                    bottom: false,
                    child: _buildBody(),
                  ),
                ),
              ),
              // Ambient display filter (dim + warmth): covers the pages
              // ONLY - it sits below the tap catcher, chrome and counter
              // pill so the UI stays readable at maximum dim.
              if (_dim > 0 || _warmth > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_dim > 0)
                          ColoredBox(
                            key: const ValueKey('reader_dim_layer'),
                            color:
                                Colors.black.withValues(alpha: _dim),
                          ),
                        if (_warmth > 0)
                          ColoredBox(
                            key: const ValueKey('reader_warmth_layer'),
                            color: const Color(0xFFE8912D)
                                .withValues(alpha: _warmth * 0.30),
                          ),
                      ],
                    ),
                  ),
                ),
              // Mihon-style tap zone layout overlay: renders above the manga
              // pages and BELOW the reader HUD and settings bottom sheet,
              // holding steady while the sheet is open and fading out once the
              // sheet closes.
              if (_tapZoneOverlayMounted)
                Positioned.fill(
                  child: ReaderTapZoneOverlay(
                    layout: _tapPaging
                        ? _tapZoneLayout
                        : ReaderTapZoneLayout.disabled,
                    isRtl: _mode == ReaderMode.rtl,
                    invertTaps: _invertTaps,
                    visible: _tapZoneOverlayVisible,
                    isVerticalMode: _mode == ReaderMode.vertical,
                    controlsTapSensitivity: _controlsTapSensitivity,
                  ),
                ),
            // Chapter-load feedback: the outgoing chapter stays visible and
            // a small centred pill says which chapter is being fetched.
            // IgnorePointer keeps every canvas tap routed to the catcher.
            if (_loadingChapterLabel != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: Center(
                    child: ReaderChapterLoadingBanner(
                      chapterLabel: _loadingChapterLabel!,
                      slow: _chapterLoadSlow,
                    ),
                  ),
                ),
              ),
            // Full-screen tap catcher sits below the chrome so any tap
            // routes through [_onCanvasTapUp] (overlay toggle, error reload,
            // page retry) without blocking scrolls/zooms.
            //
            // Raw recognizers rather than [GestureDetector] so the double-tap
            // recognizer can decline a pointer before it enters the arena. A
            // `GestureDetector` that carries `onDoubleTap` makes its tap
            // recognizer wait out `kDoubleTapTimeout` (300 ms) before firing
            // `onTapUp` - on a page-turn zone that is a third of a second of
            // nothing happening on every single tap. [_ReaderDoubleTapRecognizer]
            // only joins for taps that could actually become a zoom.
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (event) {
                  final wasEmpty = _canvasActivePointers.isEmpty;
                  _canvasActivePointers.add(event.pointer);
                  if (wasEmpty) {
                    _canvasPrimaryPointer = event.pointer;
                    _canvasPointerDownPos = event.position;
                    _canvasPointerMaxDrift = 0.0;
                    _canvasPointerMultiTouch = false;
                    // Mihon parity (WebtoonRecyclerView.tapDuringManualScroll):
                    // tapping the screen while a vertical ballistic fling is
                    // coasting brakes the scroll without toggling the HUD.
                    final brakingBallisticScroll =
                        _mode == ReaderMode.vertical &&
                        _verticalController.hasClients &&
                        _verticalController.position.isScrollingNotifier.value;
                    _canvasPointerHadScroll = brakingBallisticScroll;
                  } else {
                    _canvasPointerMultiTouch = true;
                  }
                },
                onPointerMove: (event) {
                  if (event.pointer == _canvasPrimaryPointer &&
                      _canvasPointerDownPos != null) {
                    final drift =
                        (event.position - _canvasPointerDownPos!).distance;
                    if (drift > _canvasPointerMaxDrift) {
                      _canvasPointerMaxDrift = drift;
                    }
                  }
                },
                onPointerUp: (event) {
                  if (event.pointer == _canvasPrimaryPointer &&
                      _canvasPointerDownPos != null) {
                    final drift =
                        (event.position - _canvasPointerDownPos!).distance;
                    if (drift > _canvasPointerMaxDrift) {
                      _canvasPointerMaxDrift = drift;
                    }
                  }
                  _canvasActivePointers.remove(event.pointer);
                  if (_canvasActivePointers.isEmpty) {
                    _canvasPrimaryPointer = null;
                    _canvasPointerDownPos = null;
                  }
                },
                onPointerCancel: (event) {
                  _canvasActivePointers.remove(event.pointer);
                  if (_canvasActivePointers.isEmpty) {
                    _canvasPrimaryPointer = null;
                    _canvasPointerDownPos = null;
                  }
                },
                child: RawGestureDetector(
                  key: const ValueKey('reader_gesture_catcher'),
                  behavior: HitTestBehavior.translucent,
                  gestures: <Type, GestureRecognizerFactory>{
                    TapGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            TapGestureRecognizer>(
                      () => TapGestureRecognizer(debugOwner: this),
                      (instance) {
                        instance.onTapUp =
                            (d) => _onCanvasTapUp(d.globalPosition);
                      },
                    ),
                    LongPressGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            LongPressGestureRecognizer>(
                      () => LongPressGestureRecognizer(debugOwner: this),
                      (instance) {
                        instance.onLongPressStart =
                            (d) => _onReaderLongPress(d.globalPosition);
                      },
                    ),
                    _ReaderDoubleTapRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            _ReaderDoubleTapRecognizer>(
                      () => _ReaderDoubleTapRecognizer(
                        isAllowedAt: _allowsDoubleTapZoomAt,
                        debugOwner: this,
                      ),
                      (instance) {
                        instance.isAllowedAt = _allowsDoubleTapZoomAt;
                        instance.onDoubleTapDown =
                            (d) => _pendingDoubleTapPosition = d.globalPosition;
                        instance.onDoubleTap = _onCanvasDoubleTap;
                      },
                    ),
                  },
                ),
              ),
            ),
            // Page counter: floats bottom-center above the page body and
            // fades with the INVERSE of the chrome - invisible while the
            // top/bottom bars are up (tap reveals bars), visible again
            // once they hide. Shares the chrome duration so the two swap
            // as one motion.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Center(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _overlayVisibleNotifier,
                      builder: (context, visible, child) => AnimatedOpacity(
                        duration: visible
                            ? KomaDurations.short3
                            : KomaDurations.short4,
                        curve: visible
                            ? KomaEasing.emphasizedAccelerate
                            : KomaEasing.emphasizedDecelerate,
                        opacity: visible ? 0 : 1,
                        child: child,
                      ),
                      child: RepaintBoundary(child: _pageCounter()),
                    ),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: _overlayVisibleNotifier,
              builder: (context, visible, _) => IgnorePointer(
                ignoring: !visible,
                child: Column(
                  children: [
                    _topBar(visible: visible),
                    const Spacer(),
                    _bottomBar(visible: visible),
                  ],
                ),
              ),
            ),
          ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return _ReaderError(
        title: _errorTitle,
        message: _error!,
        onOpenSeriesPage: _errorIsOffline ? null : _seriesPageOpener,
        seriesLinkKey: _seriesLinkKey,
        onBack: _handlePop,
        backButtonKey: _errorBackKey,
      );
    }
    if (_chapters == null || (_loadingPages && _pages.isEmpty)) {
      return ColoredBox(
        key: const ValueKey('reader_chapter_loading_canvas'),
        color: _backgroundColor.color,
        child: Center(
          child: KomaCircularProgressIndicator(
            size: 44,
            strokeWidth: 4.0,
            color: context.komaColors.primary,
            wavy: false,
          ),
        ),
      );
    }
    if (_loadingPages) {
      return ColoredBox(
        color: _backgroundColor.color,
        child: Center(
          child: KomaCircularProgressIndicator(
            size: 44,
            strokeWidth: 4.0,
            color: context.komaColors.primary,
            wavy: false,
          ),
        ),
      );
    }
    if (_pageError != null) {
      return _ReaderError(
        title: _pageErrorTitle,
        message: _pageError!,
        onOpenSeriesPage: _pageErrorIsOffline ? null : _seriesPageOpener,
        seriesLinkKey: _seriesLinkKey,
        onBack: _handlePop,
        backButtonKey: _errorBackKey,
      );
    }

    // No cross-fade here on purpose: two galleries alive at once would
    // share one PageController and fight over its position mid-swipe.
    return _mode == ReaderMode.vertical
        ? _buildVerticalBody()
        : _buildPagedBody();
  }

  /// Live 1:1 edge-pan handoff when the user drags past a pinned edge of a
  /// zoomed-in panel: drives the PageView's native `ScrollPosition.drag` so the
  /// incoming page follows the finger directly and settles with the exact same
  /// `FastPageScrollPhysics` inertia as an unzoomed swipe (works identically in
  /// both LTR and RTL).
  void _onZoomedEdgeDragStart() {
    if (_mode == ReaderMode.vertical || !_pageController.hasClients) return;
    _pagedZoomAnim?.stop();
    _zoomedEdgeDrag?.cancel();
    // Unlock PageView physics so FastPageScrollPhysics handles the live drag
    // and ballistic page snap identically to an unzoomed swipe.
    _pagedZoomActive.value = false;
    _zoomedEdgeDrag = _pageController.position.drag(
      DragStartDetails(),
      () {
        _zoomedEdgeDrag = null;
        _whenPagerIdle(() {
          if (mounted) _syncPagedZoomLock();
        });
      },
    );
  }

  void _onZoomedEdgeDragUpdate(double dx, Offset globalPosition) {
    _zoomedEdgeDrag?.update(
      DragUpdateDetails(
        globalPosition: globalPosition,
        delta: Offset(dx, 0),
        primaryDelta: dx,
      ),
    );
  }

  void _onZoomedEdgeDragEnd(double vx) {
    final drag = _zoomedEdgeDrag;
    _zoomedEdgeDrag = null;
    drag?.end(
      DragEndDetails(
        velocity: Velocity(pixelsPerSecond: Offset(vx, 0)),
        primaryVelocity: vx,
      ),
    );
  }

  Widget _buildPagedLoading(BuildContext context, ImageChunkEvent? event) {
    return ReaderPageLoading(
      backgroundColor: _backgroundColor.color,
      progress: event == null
          ? null
          : readerLoadProgress(
              event.cumulativeBytesLoaded,
              event.expectedTotalBytes,
            ),
    );
  }

  /// Custom Mihon-style GPU-composited paged viewer.
  Widget _buildPagedBody() {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _handleScrollNotification(n);
        return false;
      },
      child: MangaPagedViewer(
        key: ValueKey('paged_$_chapterMountGen'),
        itemCount: _chainLayout.itemCount,
        pageController: _pageController,
        onPageChanged: _handleDisplayIndex,
        reverse: _mode == ReaderMode.rtl,
        backgroundColor: _backgroundColor.color,
        allowImplicitScrolling: true,
        scrollPhysics: switch (_pageTurnFeel) {
          ReaderPageTurnFeel.smooth => _smoothPagedPhysics,
          ReaderPageTurnFeel.balanced => _balancedPagedPhysics,
          ReaderPageTurnFeel.snappy => _snappyPagedPhysics,
        },
        isZoomedListenable: _pagedZoomActive,
        loadingBuilder: _buildPagedLoading,
        itemBuilder: (context, rawIndex) {
          final item = _chainLayout.resolve(rawIndex);
          if (!item.isPage) {
            return _buildTransitionTile(item, rawIndex);
          }

          if (_chunksFor(item.chapterIndex, item.pageIndex).isEmpty) {
            if (_deferredPageErrors
                .contains((item.chapterIndex, item.pageIndex))) {
              if (item.chapterIndex == _chapterIndex) {
                _recordPageError(item.pageIndex);
              }
              return ReaderPageRetryView(
                buttonKey: ValueKey(
                    'reader_page_retry_${item.pageIndex}-${_pageRetryGen[item.pageIndex] ?? 0}'),
                containerKey: item.chapterIndex == _chapterIndex
                    ? _retryContainerKeyFor(item.pageIndex)
                    : null,
              );
            }
            if (_deferredPageRefs.containsKey(item.chapterIndex)) {
              unawaited(_ensurePageResolved(item.chapterIndex, item.pageIndex));
            }
            return ReaderPageLoading(backgroundColor: _backgroundColor.color);
          }

          final pageController = _pagedControllerFor(
            item.chapterIndex,
            item.pageIndex,
            spreadHalf: item.spreadHalf,
          );
          return MangaPageCanvas(
            key: ValueKey(
              'manga_page_${item.chapterIndex}_${item.pageIndex}_${item.spreadHalf ?? 'full'}',
            ),
            imageProvider: _chainImageProvider(item),
            controller: pageController,
            scaleType: _scaleType,
            backgroundColor: _backgroundColor.color,
            paintBackground: false,
            cropBorders: _cropBorders,
            spreadMode: _spreadMode,
            forcedHalfIndex: item.spreadHalf,
            isRtl: _mode == ReaderMode.rtl,
            colorFilter: _colorFilter.colorFilter,
            loadingBuilder: _buildPagedLoading,
            onEdgeDragStart: _onZoomedEdgeDragStart,
            onEdgeDragUpdate: _onZoomedEdgeDragUpdate,
            onEdgeDragEnd: _onZoomedEdgeDragEnd,
            onImageSettled: () =>
                _onPageImageSettled(item.chapterIndex, item.pageIndex),
            onSpreadDetected: () =>
                _onSpreadDetected(item.chapterIndex, item.pageIndex),
            waitForIdle: _waitForPagerIdle,
            onDoubleTapDragStarted: () {
              _pagedZoomAnim?.stop();
              _suppressCanvasTapUntil =
                  DateTime.now().add(const Duration(milliseconds: 500));
            },
            errorBuilder: (_, _, _) {
              if (item.chapterIndex == _chapterIndex) {
                _recordPageError(item.pageIndex);
                // A retry in flight owns this tile: show the loader, not the
                // panel the reader just tapped away from.
                if (_retryingPages.contains(item.pageIndex)) {
                  return _buildPagedLoading(context, null);
                }
              }
              return ReaderPageRetryView(
                buttonKey: ValueKey(
                    'reader_page_retry_${item.pageIndex}-${_pageRetryGen[item.pageIndex] ?? 0}'),
                containerKey: item.chapterIndex == _chapterIndex
                    ? _retryContainerKeyFor(item.pageIndex)
                    : null,
              );
            },
          );
        },
      ),
    );
  }

  String? _chapterTransitionLabel(int index) {
    final list = _chapters;
    if (list == null || index < 0 || index >= list.length) return null;
    return chapterRowLabel(list[index], ChapterDisplayMode.sourceTitle);
  }

  Widget _buildTransitionTile(ChainItem item, int rawIndex) {
    var effectiveKind = item.slotKind;
    var chapterLabel = _chapterTransitionLabel(item.chapterIndex) ??
        _chapterTransitionLabel(_chapterIndex);
    var neighborLabel = item.neighborLabel;

    int missingCount = 0;
    final chapters = _chapters;
    double? chapterNumAt(int idx) =>
        (chapters != null && idx >= 0 && idx < chapters.length)
            ? chapters[idx].number
            : null;

    if (item.slotKind == EdgeSlotKind.finishedInfo) {
      if (_prevOrientedTransitions.contains(item.chapterIndex)) {
        effectiveKind = EdgeSlotKind.prevInfo;
        neighborLabel = _chapterTransitionLabel(item.chapterIndex);
        chapterLabel = _chapterTransitionLabel(item.chapterIndex + 1) ??
            _chapterTransitionLabel(_chapterIndex);
        missingCount = missingChaptersBetween(
          chapterNumAt(item.chapterIndex),
          chapterNumAt(item.chapterIndex + 1),
        );
      } else {
        neighborLabel = _chapterTransitionLabel(item.chapterIndex + 1) ??
            item.neighborLabel;
        missingCount = missingChaptersBetween(
          chapterNumAt(item.chapterIndex),
          chapterNumAt(item.chapterIndex + 1),
        );
      }
    } else if (item.slotKind == EdgeSlotKind.prevInfo) {
      final effectiveCurrIdx = item.chapterIndex >= 0
          ? item.chapterIndex
          : (_chainLayout.chapters.isNotEmpty
              ? _chainLayout.chapters.first.chapterIndex
              : _chapterIndex);
      neighborLabel =
          _chapterTransitionLabel(effectiveCurrIdx - 1) ?? item.neighborLabel;
      chapterLabel = _chapterTransitionLabel(effectiveCurrIdx) ??
          _chapterTransitionLabel(_chapterIndex);
      missingCount = missingChaptersBetween(
        chapterNumAt(effectiveCurrIdx - 1),
        chapterNumAt(effectiveCurrIdx),
      );
    }

    return EdgeTransition(
      slot: EdgeSlot(effectiveKind, neighborLabel),
      onBackToDetails: _handlePop,
      chapterLabel: chapterLabel,
      seriesTitle: widget.entry?.title ?? widget.manga?.displayTitle,
      coverUrl: widget.entry?.coverUrl ?? widget.manga?.coverUrl,
      deadEndHeading: rawIndex <= 0 ? 'START OF BOOK' : 'NO MORE CHAPTERS',
      deadEndActionKey:
          rawIndex <= 0 ? _backwardDeadEndKey : _forwardDeadEndKey,
      missingChapterCount: missingCount,
    );
  }

  Widget _buildVerticalBody() {
    final width = MediaQuery.sizeOf(context).width;
    // Same virtual-slot bookends as the paged gallery - info + trigger
    // tiles (or a dead-end) at each end. Slot tiles fill the viewport so
    // a resting reader sees exactly what a paged slot page shows; page
    // tiles keep the fixed portrait ratio. Raw list index i maps to
    // logical page i - _backwardSlotCount, identical to the gallery.
    final layout = _verticalLayout;
    return NotificationListener<ScrollNotification>(
      key: ValueKey('vertical_$_chapterMountGen'),
      onNotification: (n) {
        if (n is ScrollUpdateNotification) _onVerticalScroll();
        // The scroll can stop between two 24 px steps; settle the mapping on
        // the resting position so the last few pixels still count.
        if (n is ScrollEndNotification) _onVerticalScroll(force: true);
        _handleScrollNotification(n);
        return false;
      },
      // The pinch and pan are watched with a raw Listener and rendered via
      // a 2D matrix transformation viewport: smooth 120fps GPU scaling without
      // layout thrashing or list offset fighting.
      child: Listener(
        onPointerDown: _onStripPointerDown,
        onPointerMove: _onStripPointerMove,
        onPointerUp: _onStripPointerUp,
        onPointerCancel: _onStripPointerUp,
        child: ClipRect(
          child: ValueListenableBuilder<Matrix4>(
            valueListenable: _verticalMatrixNotifier,
            builder: (context, matrix, child) {
              return Transform(
                transform: matrix,
                alignment: Alignment.topLeft,
                child: child,
              );
            },
            child: ValueListenableBuilder<bool>(
              valueListenable: _verticalZoomActive,
              builder: (context, zoomed, _) => ListView.builder(
                key: _verticalViewportKey,
                // While zoomed the raw Listener owns the drag. Letting the
                // list scroll at the same time moved the strip twice on one
                // swipe, which is why a zoomed pan never felt like a glide.
                physics: zoomed ? const NeverScrollableScrollPhysics() : null,
                controller: _verticalController,
                // Mihon's webtoon adapter keeps the neighbouring strips alive; the
              // Flutter equivalent is a scroll cache extent wider than the
              // viewport, so the next page is built (and its image requested)
              // before the reader scrolls into it.
              scrollCacheExtent: const ScrollCacheExtent.pixels(1500),
              itemCount: layout.itemCount,
              itemBuilder: (context, rawIndex) {
                final item = _chainLayout.resolve(rawIndex);
                if (!item.isPage) {
                  return _VerticalSlotTracker(
                    rawIndex: rawIndex,
                    onMount: _registerVerticalTile,
                    onUnmount: _unregisterVerticalTile,
                    child: SizedBox(
                      width: width,
                      height: layout.slotExtent,
                      child: _buildTransitionTile(item, rawIndex),
                    ),
                  );
                }
                return _VerticalSlotTracker(
                  rawIndex: rawIndex,
                  onMount: _registerVerticalTile,
                  onUnmount: _unregisterVerticalTile,
                  child: ReaderVerticalTile(
                  onHeight: (height) => _onVerticalTileHeight(
                      item.chapterIndex, item.pageIndex, height),
                  child: Padding(
                    padding: EdgeInsets.only(bottom: _verticalPageGap),
                    child: SizedBox(
                      width: width,
                      child: Builder(
                        builder: (_) {
                          final chunks =
                              _chunksFor(item.chapterIndex, item.pageIndex);
                          if (chunks.isEmpty &&
                              _deferredPageErrors.contains(
                                  (item.chapterIndex, item.pageIndex))) {
                            if (item.chapterIndex == _chapterIndex) {
                              _recordPageError(item.pageIndex);
                            }
                            return SizedBox(
                              width: double.infinity,
                              height: 300,
                              child: ReaderPageRetryView(
                                buttonKey: ValueKey(
                                    'reader_page_retry_${item.pageIndex}-${_pageRetryGen[item.pageIndex] ?? 0}'),
                                containerKey: item.chapterIndex == _chapterIndex
                                    ? _retryContainerKeyFor(item.pageIndex)
                                    : null,
                              ),
                            );
                          }
                          if (chunks.isEmpty &&
                              _deferredPageRefs.containsKey(item.chapterIndex)) {
                            unawaited(_ensurePageResolved(
                                item.chapterIndex, item.pageIndex));
                          }
                          return ReaderPageImage(
                            urls: chunks,
                            headers: _source.imageHeaders,
                            cacheManager: _pageManager,
                            nativeSourceId: _nativeMihonSourceId,
                            fetchTag: _fetchTagForChapter(item.chapterIndex),
                            scaleType: _scaleType,
                            splitTallStrips: true,
                            cropBorders: _cropBorders,
                            backgroundColor: _backgroundColor.color,
                            colorFilter: _colorFilter.colorFilter,
                            fit: switch (_scaleType) {
                              ReaderScaleType.fitScreen => BoxFit.contain,
                              ReaderScaleType.fitWidth => BoxFit.fitWidth,
                              ReaderScaleType.fitHeight => BoxFit.fitHeight,
                              ReaderScaleType.originalSize => BoxFit.none,
                            },
                            generation: item.chapterIndex == _chapterIndex
                                ? (_pageRetryGen[item.pageIndex] ?? 0)
                                : 0,
                            suppressError: item.chapterIndex == _chapterIndex &&
                                _retryingPages.contains(item.pageIndex),
                            onPageError: () {
                              if (item.chapterIndex == _chapterIndex) {
                                _recordPageError(item.pageIndex);
                              }
                            },
                            onPageSettled: () => _onPageImageSettled(
                                item.chapterIndex, item.pageIndex),
                            retryButtonKey: ValueKey(
                                'reader_page_retry_${item.pageIndex}-${_pageRetryGen[item.pageIndex] ?? 0}'),
                            retryContainerKey: item.chapterIndex == _chapterIndex
                                ? _retryContainerKeyFor(item.pageIndex)
                                : null,
                          );
                        },
                      ),
                    ),
                  ),
                ),
                );
              },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar({required bool visible}) {
    final chapters = _chapters ?? const <Chapter>[];
    final barSurface = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          _RoundIconButton(
            icon: Icons.arrow_back_rounded,
            semanticLabel: 'Back',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                MarqueeText(
                  text: _title,
                  animate: visible,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 1),
                if (visible)
                  ValueListenableBuilder<int>(
                    valueListenable: _pageNotifier,
                    builder: (context, pIndex, _) =>
                        _topBarSubtitle(chapters, pIndex),
                  )
                else
                  _topBarSubtitle(chapters, _pageIndex),
              ],
            ),
          ),
          if (MihonExtensionService.instance
              .isIncognitoActive(sourceId: _source.id)) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: 'Incognito mode: Reading history paused',
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_off_rounded,
                      size: 14,
                      color: Colors.white70,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Incognito',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (chapters.length > 1) ...[
            const SizedBox(width: 8),
            _RoundIconButton(
              key: const ValueKey('reader_chapters_btn'),
              icon: Icons.format_list_bulleted_rounded,
              semanticLabel: 'Chapters',
              onTap: _showChapterSheet,
            ),
          ],
        ],
      ),
    );

    return AnimatedSlide(
      duration: visible ? KomaDurations.medium2 : KomaDurations.short4,
      curve: visible
          ? KomaSpringCurves.standardDefaultSpatial
          : KomaEasing.emphasizedAccelerate,
      offset: visible ? Offset.zero : const Offset(0, -0.14),
      child: AnimatedOpacity(
        duration: visible ? KomaDurations.short4 : KomaDurations.short3,
        curve: visible
            ? KomaEasing.emphasizedDecelerate
            : KomaEasing.emphasizedAccelerate,
        opacity: visible ? 1 : 0,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: RepaintBoundary(child: barSurface),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar({required bool visible}) {
    final canGoPrev = _hasPrevChapter;
    final canGoNext = _hasNextChapter;
    final isRtl = _mode == ReaderMode.rtl;
    final barSurface = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.12),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          // Left skip button: Next chapter in RTL, Previous chapter in LTR/Vertical
          IconButton(
            key: ValueKey(isRtl
                ? 'reader_next_chapter_btn'
                : 'reader_prev_chapter_btn'),
            icon: const Icon(Icons.skip_previous_rounded),
            color: (isRtl ? canGoNext : canGoPrev)
                ? Colors.white
                : Colors.white24,
            onPressed: (isRtl ? canGoNext : canGoPrev)
                ? () => unawaited(_switchChapter(isRtl ? 1 : -1))
                : null,
            tooltip: isRtl ? 'Next chapter' : 'Previous chapter',
          ),
          // Settings button (ReaderModeIcon)
          IconButton(
            key: const ValueKey('reader_settings_btn'),
            icon: ReaderModeIcon(
              mode: _mode,
              size: 20,
              color: Colors.white,
            ),
            onPressed: _showReaderSheet,
            tooltip: 'Reader settings',
          ),
          // Mihon-style pill slider with scrub bubble (only subscribes to
          // _pageNotifier while the bar is visible/animating so hidden chrome
          // never rebuilds mid-snap during reading).
          Expanded(
            child: _currentPageCount == 0
                ? const SizedBox.shrink()
                : visible
                    ? ValueListenableBuilder<int>(
                        valueListenable: _pageNotifier,
                        builder: (context, pIndex, _) =>
                            _bottomBarSlider(pIndex),
                      )
                    : _bottomBarSlider(_pageIndex),
          ),
          // Page indicator (e.g. 1/32, no 'p.') — stays subscribed to
          // _pageNotifier so the label is never stale when the bar reveals or
          // when tests assert page updates without re-tapping the chrome.
          if (_currentPageCount > 0)
            ValueListenableBuilder<int>(
              valueListenable: _pageNotifier,
              builder: (context, pIndex, _) => ValueListenableBuilder<int?>(
                valueListenable: _scrubPreviewPage,
                builder: (context, preview, _) =>
                    _bottomBarPageLabel(preview ?? pIndex),
              ),
            ),
          // Right skip button: Previous chapter in RTL, Next chapter in LTR/Vertical
          IconButton(
            key: ValueKey(isRtl
                ? 'reader_prev_chapter_btn'
                : 'reader_next_chapter_btn'),
            icon: const Icon(Icons.skip_next_rounded),
            color: (isRtl ? canGoPrev : canGoNext)
                ? Colors.white
                : Colors.white24,
            onPressed: (isRtl ? canGoPrev : canGoNext)
                ? () => unawaited(_switchChapter(isRtl ? -1 : 1))
                : null,
            tooltip: isRtl ? 'Previous chapter' : 'Next chapter',
          ),
        ],
      ),
    );

    return AnimatedSlide(
      duration: visible ? KomaDurations.medium2 : KomaDurations.short4,
      curve: visible
          ? KomaSpringCurves.standardDefaultSpatial
          : KomaEasing.emphasizedAccelerate,
      offset: visible ? Offset.zero : const Offset(0, 0.14),
      child: AnimatedOpacity(
        duration: visible ? KomaDurations.short4 : KomaDurations.short3,
        curve: visible
            ? KomaEasing.emphasizedDecelerate
            : KomaEasing.emphasizedAccelerate,
        opacity: visible ? 1 : 0,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: RepaintBoundary(child: barSurface),
          ),
        ),
      ),
    );
  }

  Widget _topBarSubtitle(List<Chapter> chapters, int pIndex) {
    final hasValidChapter = chapters.isNotEmpty &&
        _chapterIndex >= 0 &&
        _chapterIndex < chapters.length;
    final chapterLabel =
        hasValidChapter ? chapters[_chapterIndex].label : '';
    final subtitle = _mode == ReaderMode.vertical
        ? '$chapterLabel • '
            'Scroll • ${_pages.length} pages'
        : '${_pages.isEmpty ? '' : '${pIndex + 1} / ${_pages.length}'}'
            '${hasValidChapter && _pages.isNotEmpty ? ' • ' : ''}'
            '$chapterLabel';
    return Text(
      subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: _readerMuted,
        fontSize: 11.5,
      ),
    );
  }

  Widget _bottomBarSlider(int pIndex) {
    return MihonReaderSlider(
      pageIndex: pIndex,
      totalPages: _currentPageCount,
      isRtl: _mode == ReaderMode.rtl,
      onPreviewChanged: (preview) => _scrubPreviewPage.value = preview,
      onChangeStart: (_) {
        _isScrubbingSlider = true;
        _overlayTimer?.cancel();
      },
      onChangeEnd: (_) {
        _isScrubbingSlider = false;
        _scrubPreviewPage.value = null;
        _prefetchAheadImages();
        _checkSmartNextChapterBuffering();
        _checkPrevChapterBuffering();
        _showOverlay();
      },
      onPageChanged: (target) {
        if (target == _pageIndex) return;
        if (_mode == ReaderMode.vertical) {
          _jumpVerticalTo(target);
        } else {
          _jumpToLogical(target);
        }
      },
    );
  }

  Widget _bottomBarPageLabel(int pIndex) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        '${pIndex + 1}/$_currentPageCount',
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }

  /// Bottom-center info HUD pill. Fades with the INVERSE of the chrome:
  /// hidden while the bars are up, visible once they hide.
  Widget _pageCounter() {
    if (_pages.isEmpty) return const SizedBox.shrink();
    if (!_showPageNumber && !_showBattery && !_showClock) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<int>(
      valueListenable: _pageNotifier,
      builder: (context, pIndex, _) => IgnorePointer(
        key: const ValueKey('reader_page_counter'),
        child: ReaderHudPill(
          currentPage: pIndex + 1,
          totalPages: _currentPageCount,
          showPageNumber: _showPageNumber,
          showBattery: _showBattery,
          showClock: _showClock,
        ),
      ),
    );
  }
}

/// A [DoubleTapGestureRecognizer] that can refuse a pointer before it ever
/// joins the gesture arena.
///
/// `GestureDetector` wires `onDoubleTap` for the whole surface, and Flutter
/// then makes the co-registered tap recognizer wait `kDoubleTapTimeout`
/// (300 ms) to rule out a second tap. That wait is correct where a double tap
/// is a zoom, and pure latency where a single tap is a page turn. Declining
/// the pointer here means the tap recognizer is uncontested and fires
/// `onTapUp` on pointer-up.
class _ReaderDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  _ReaderDoubleTapRecognizer({
    required this.isAllowedAt,
    super.debugOwner,
  });

  /// Whether a pointer at this global position may start a double tap.
  bool Function(Offset globalPosition) isAllowedAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (!isAllowedAt(event.position)) return false;
    return super.isPointerAllowed(event);
  }
}
