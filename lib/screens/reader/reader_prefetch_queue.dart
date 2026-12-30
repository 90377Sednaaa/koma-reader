import 'dart:async';

/// One prefetch candidate paired with its logical page index for distance-based
/// prioritization.
class PrefetchRequest {
  const PrefetchRequest({required this.pageIndex, required this.url});

  final int pageIndex;
  final String url;
}

/// Priority-ordered, scrub-aware bounded prefetch queue modeled on Mihon's
/// `HttpPageLoader`.
///
/// - Limits concurrent background prefetches to [maxConcurrency] (default 2) so
///   the currently visible page always has bandwidth priority.
/// - Re-prioritizes pending requests whenever the reader moves or scrubs to a
///   new anchor index, dropping stale queued URLs far from the active page
///   before they start.
/// - Tracks only URLs that actually started/completed so dropped URLs can still
///   be prefetched if the reader returns to them later.
class ReaderPrefetchQueue {
  ReaderPrefetchQueue({
    required this.loader,
    this.maxConcurrency = 2,
    this.onWindowJump,
  }) : assert(maxConcurrency > 0);

  final Future<void> Function(String url) loader;
  final int maxConcurrency;

  /// Optional callback fired whenever the reading anchor jumps by more than 2
  /// pages (e.g. slider scrub or fast jump), allowing hosts to cancel
  /// abandoned native OkHttp downloads outside [keepUrls] (Mihon
  /// `HttpPageLoader.onPageSelected` rolling-window cancellation).
  final void Function(int anchorIndex, Set<String> keepUrls)? onWindowJump;

  final List<PrefetchRequest> _pending = [];
  final Set<String> _startedOrDone = {};
  int _activeCount = 0;
  int _anchorIndex = 0;
  int _generation = 0;
  bool _disposed = false;
  bool _paused = false;
  bool _activePageLoading = false;
  int? _activeLoadingPageIndex;

  /// All URLs currently queued or already started by this queue.
  Set<String> get queuedAndStartedUrls => Set.unmodifiable({
        ..._startedOrDone,
        for (final req in _pending) req.url,
      });

  /// Current number of in-flight prefetch requests.
  int get activeCount => _activeCount;

  /// Current number of waiting requests in the priority queue.
  int get pendingCount => _pending.length;

  /// Whether Chunk-1 priority is currently holding background prefetch slots
  /// while the visible anchor page finishes loading.
  bool get isActivePageLoading => _activePageLoading;

  /// Whether background prefetch pumping is paused (e.g. while a paged reader
  /// drag or ballistic settle animation is actively in flight so new decodes
  /// and GPU texture uploads never hitch active frames).
  bool get isPaused => _paused;

  /// Pauses or resumes launching new background prefetches without dropping
  /// queued URLs or cancelling in-flight work.
  void setPaused(bool paused) {
    if (_disposed || _paused == paused) return;
    _paused = paused;
    if (!_paused) _pump();
  }

  /// Chunk-1 priority gate mirroring Mihon's `loadByRollingChunked(index, 1, 5)`.
  ///
  /// While [loading] is `true`, background prefetch slots pause so the visible
  /// anchor page gets full bandwidth and decoder priority. Calling with
  /// `loading: false` immediately drains the pending window (`+1`, `+2..+5`,
  /// `-1`).
  void setActivePageLoading(bool loading, {int? pageIndex}) {
    if (_disposed) return;
    if (loading) {
      _activePageLoading = true;
      _activeLoadingPageIndex = pageIndex;
      return;
    }
    if (pageIndex != null &&
        _activeLoadingPageIndex != null &&
        _activeLoadingPageIndex != pageIndex) {
      return;
    }
    if (!_activePageLoading) return;
    _activePageLoading = false;
    _activeLoadingPageIndex = null;
    _pump();
  }

  /// Replaces the pending queue around [anchorIndex] with [requests],
  /// prioritized by proximity to [anchorIndex] (forward pages preferred on ties).
  ///
  /// When the anchor jumps by more than 2 pages (e.g. mid-chapter resume or
  /// slider scrub), the active generation advances so slow/hung requests from
  /// the abandoned position cannot starve the new reading window.
  void schedule({
    required int anchorIndex,
    required List<PrefetchRequest> requests,
  }) {
    if (_disposed) return;
    final jumped = (anchorIndex - _anchorIndex).abs() > 2;
    if (jumped) {
      _generation++;
      _activeCount = 0;
    }
    _anchorIndex = anchorIndex;
    if (jumped && onWindowJump != null) {
      final keepUrls = <String>{
        for (final req in requests)
          if (req.url.isNotEmpty) req.url,
      };
      onWindowJump!(anchorIndex, keepUrls);
    }

    // Retain any still-relevant queued pages immediately ahead of the new
    // anchor, while dropping stale pages far behind or far ahead of it.
    final retained = <PrefetchRequest>[
      for (final req in _pending)
        if (req.pageIndex > anchorIndex && req.pageIndex <= anchorIndex + 5)
          req,
    ];
    _pending.clear();

    final seenInBatch = <String>{};
    for (final req in [...requests, ...retained]) {
      if (req.url.isEmpty) continue;
      if (_startedOrDone.contains(req.url)) continue;
      if (!seenInBatch.add(req.url)) continue;
      _pending.add(req);
    }

    _pending.sort((a, b) => _comparePriority(a.pageIndex, b.pageIndex));
    _pump();
  }

  /// Marks [url] as already prefetched (used by direct warm-up paths such as
  /// next-chapter head prebuffering).
  void markStarted(String url) {
    if (url.isNotEmpty) _startedOrDone.add(url);
  }

  /// Removes [url] from the started set so a failed or cancelled prefetch can
  /// be retried later instead of staying permanently blacklisted.
  void unmarkStarted(String url) {
    _startedOrDone.remove(url);
  }

  /// Drops all waiting requests (e.g. on chapter switch) and advances the
  /// generation so slow in-flight requests from the previous chapter cannot
  /// starve the new chapter's prefetch slots.
  void clearPending() {
    _pending.clear();
    _generation++;
    _activeCount = 0;
  }

  /// Resets both pending and completed URL tracking (e.g. when clearing cache).
  void resetAll() {
    _pending.clear();
    _startedOrDone.clear();
  }

  void dispose() {
    _disposed = true;
    _pending.clear();
  }

  int _comparePriority(int a, int b) {
    final distA = (a - _anchorIndex).abs();
    final distB = (b - _anchorIndex).abs();
    if (distA != distB) return distA.compareTo(distB);
    // Prefer forward reading direction (+delta) over backward (-delta) on ties.
    final forwardA = a >= _anchorIndex ? 0 : 1;
    final forwardB = b >= _anchorIndex ? 0 : 1;
    if (forwardA != forwardB) return forwardA.compareTo(forwardB);
    return a.compareTo(b);
  }

  int _totalInFlight = 0;

  void _pump() {
    if (_disposed || _paused) return;
    final gen = _generation;
    final globalCap = maxConcurrency * 2;
    final effectiveCap = _activePageLoading ? 1 : maxConcurrency;
    while (_activeCount < effectiveCap &&
        _totalInFlight < globalCap &&
        _pending.isNotEmpty) {
      final int pickIndex;
      if (_activePageLoading) {
        pickIndex = _pending.indexWhere((r) => r.pageIndex == _anchorIndex + 1);
        if (pickIndex == -1) return;
      } else {
        pickIndex = 0;
      }
      final next = _pending.removeAt(pickIndex);
      if (!_startedOrDone.add(next.url)) continue;
      _activeCount++;
      _totalInFlight++;
      unawaited(
        loader(next.url).catchError((Object _) {
          // Do not permanently blacklist a URL whose prefetch failed or was
          // cancelled mid-scrub.
          _startedOrDone.remove(next.url);
        }).whenComplete(() {
          if (_totalInFlight > 0) _totalInFlight--;
          if (gen == _generation && _activeCount > 0) {
            _activeCount--;
          }
          _pump();
        }),
      );
    }
  }
}
