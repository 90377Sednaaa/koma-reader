import 'dart:async';

import '../../models/chapter.dart';
import '../backup/backup_sources.dart' show mihonKeyPrefixForSourceId;
import '../chapter_source.dart';
import 'chapter_ordering.dart';
import 'mihon_extension_model.dart';
import 'mihon_extension_service.dart';
import 'mihon_page_list_cache.dart';

/// One page entry returned by [MihonSourceAdapter.pagesLazy].
///
/// Extensions that resolve image URLs lazily leave [imageUrl] `null` in
/// `getPages(lazy: true)`; the reader displays a loading placeholder and calls
/// [MihonSourceAdapter.resolvePageUrl] on demand for the active page and its
/// prefetch window.
class MihonPageRef {
  const MihonPageRef({
    required this.index,
    required this.pageUrl,
    this.imageUrl,
  });

  final int index;
  final String pageUrl;
  final String? imageUrl;

  bool get isResolved => imageUrl != null && imageUrl!.isNotEmpty;

  MihonPageRef copyWith({String? imageUrl}) => MihonPageRef(
        index: index,
        pageUrl: pageUrl,
        imageUrl: imageUrl ?? this.imageUrl,
      );
}

/// Adapts any dynamic Tachiyomi / Mihon extension source into Koma's
/// standard [ChapterSource] interface.
class MihonSourceAdapter extends ChapterSource {
  MihonSourceAdapter({
    required this.sourceId,
    required this.sourceName,
    required this.baseUrl,
    this.lang = 'en',
    MihonExtensionService? service,
    MihonPageListCache? pageCache,
    Map<String, String>? initialHeaders,
    this.headersRetryDelay = const Duration(seconds: 10),
  })  : _service = service ?? MihonExtensionService.instance,
        _pageCache = pageCache ?? MihonPageListCache.instance,
        _keyPrefix = _generateKeyPrefix(sourceId),
        _headers = initialHeaders ?? (baseUrl.isNotEmpty ? {'Referer': _ensureTrailingSlash(baseUrl)} : const {});

  final String sourceId;
  String sourceName;
  String baseUrl;
  String lang;
  final MihonExtensionService _service;
  MihonExtensionService get service => _service;
  final MihonPageListCache _pageCache;
  final String _keyPrefix;
  Map<String, String> _headers;
  bool _headersFetched = false;
  bool _headersFetchInFlight = false;
  Future<void>? _headersFetchFuture;
  DateTime? _headersRetryAfter;
  bool _supportsLatest = true;
  List<String>? _cachedKnownGenres;
  Future<List<String>>? _inflightKnownGenres;
  final Map<String, Future<List<String>>> _inflightPages = {};
  final Map<String, Future<List<MihonPageRef>>> _inflightLazyPages = {};

  /// Updates mutable metadata when an extension is upgraded or re-synced
  /// without discarding cached headers or Cloudflare solve state.
  void updateMetadata({
    required String sourceName,
    required String baseUrl,
    required String lang,
  }) {
    this.sourceName = sourceName;
    if (this.baseUrl != baseUrl) {
      this.baseUrl = baseUrl;
      _headersFetched = false;
      _headersRetryAfter = null;
    }
    this.lang = lang;
  }

  /// Series/image URL whose host was challenged. Once set, header refreshes
  /// ask the native host to include the solved `cf_clearance` cookie (and the
  /// matching UA) so Dart-side page image loads carry it too.
  String? _cloudflareSolveUrl;

  /// How long to wait before retrying a failed or empty `getImageHeaders`
  /// reply. The base-URL Referer already works for most CDNs, so a retry is a
  /// background repair, not something to hammer on every page build.
  final Duration headersRetryDelay;

  @override
  String get id => 'mihon_$sourceId';

  @override
  String get name => sourceName;

  /// Short uppercase language code (e.g. `EN`, `ID`, `PT-BR`) shown beside
  /// source names in pickers so multi-language extensions are distinguishable.
  String? get langAcronym {
    final clean = lang.trim();
    return clean.isEmpty ? null : clean.toUpperCase();
  }

  /// Process update sweeps sequentially per community extension so Cloudflare
  /// and host firewalls do not flag burst chapter requests as DDoS traffic.
  @override
  int get updateConcurrency => 1;

  @override
  String get keyPrefix => _keyPrefix;

  /// Seeds previously persisted genre tags on startup so Comic Preferences
  /// adapts on Frame 0 before native extension filter calls finish.
  void seedKnownGenres(List<String> genres) {
    if (genres.isEmpty) return;
    if (_cachedKnownGenres != null && _cachedKnownGenres!.isNotEmpty) return;
    _cachedKnownGenres = List<String>.unmodifiable(genres);
  }

  /// Genre/tag vocabulary extracted from this source's cached Mihon filter
  /// list (populated automatically whenever filters are fetched via
  /// [loadKnownGenres] or the Search filter sheet, or hydrated from disk).
  @override
  List<String> get knownGenres {
    final cachedFilters = _service.cachedFilters(sourceId);
    if (cachedFilters != null && cachedFilters.isNotEmpty) {
      final extracted = extractGenreTagsFromMihonFilters(cachedFilters);
      if (extracted.isNotEmpty) {
        return _cachedKnownGenres = extracted;
      }
    }
    return _cachedKnownGenres ?? const [];
  }

  /// Fetches this source's native Mihon filter list and extracts its genre/tag
  /// vocabulary. Retries once after [lazyRetryDelay] when an extension signals
  /// asynchronously loaded genres (e.g. Madara `"Press 'Reset'..."` or an
  /// empty `Genres` group on its first call). Deduplicates concurrent calls and
  /// degrades cleanly to cached tags or `[]` on failure.
  Future<List<String>> loadKnownGenres({
    bool forceRefresh = false,
    Duration timeout = const Duration(seconds: 18),
    Duration lazyRetryDelay = const Duration(milliseconds: 1400),
  }) {
    if (!forceRefresh) {
      final existing = knownGenres;
      if (existing.isNotEmpty) return Future.value(existing);
    }
    final pending = _inflightKnownGenres;
    if (pending != null && !forceRefresh) return pending;

    final future = () async {
      try {
        var fetch = await _service
            .getFilters(sourceId, forceRefresh: forceRefresh)
            .timeout(timeout);
        var extracted = extractGenreTagsFromMihonFilters(fetch.filters);
        if (extracted.isEmpty && mihonFiltersNeedLazyRetry(fetch.filters)) {
          if (lazyRetryDelay > Duration.zero) {
            await Future<void>.delayed(lazyRetryDelay);
          }
          fetch = await _service
              .getFilters(sourceId, forceRefresh: true)
              .timeout(timeout);
          extracted = extractGenreTagsFromMihonFilters(fetch.filters);
        }
        if (extracted.isNotEmpty) {
          _cachedKnownGenres = extracted;
        }
        return extracted.isNotEmpty
            ? extracted
            : (_cachedKnownGenres ?? const <String>[]);
      } catch (_) {
        return _cachedKnownGenres ?? const <String>[];
      }
    }()
        .whenComplete(() {
      _inflightKnownGenres = null;
    });
    _inflightKnownGenres = future;
    return future;
  }

  @override
  Map<String, String> get imageHeaders {
    _maybeFetchHeaders();
    return _headers;
  }

  /// Fetches the source's CDN headers once, but only counts a non-empty reply
  /// as success.
  ///
  /// The old code set `_headersFetched = true` before the call, so a cold
  /// start where the native host answered before the extension was loaded
  /// pinned the fallback Referer for the whole session and every page image
  /// kept the wrong headers.
  void _maybeFetchHeaders() {
    if (_headersFetched || _headersFetchInFlight) return;
    final retryAfter = _headersRetryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return;
    _headersFetchInFlight = true;
    final future = _fetchHeaders();
    _headersFetchFuture = future;
    unawaited(future);
  }

  Future<void> _fetchHeaders() async {
    try {
      final h = await _service.getImageHeaders(
        sourceId,
        url: _cloudflareSolveUrl,
      );
      if (h.isEmpty) {
        _headersRetryAfter = DateTime.now().add(headersRetryDelay);
        return;
      }
      // Keep the base-URL Referer even when the host answered with only a
      // Cookie/UA overlay, so a CDN that needs a Referer still gets one.
      final hasCookie = h.keys.any((k) => k.toLowerCase() == 'cookie');
      if (_cloudflareSolveUrl != null && hasCookie && baseUrl.isNotEmpty) {
        final merged = <String, String>{
          'Referer': _ensureTrailingSlash(baseUrl),
          ...h,
        };
        _headers = merged;
      } else {
        _headers = h;
      }
      _headersFetched = true;
      _headersRetryAfter = null;
      return;
    } catch (_) {
      _headersRetryAfter = DateTime.now().add(headersRetryDelay);
    } finally {
      _headersFetchInFlight = false;
      _headersFetchFuture = null;
    }
  }

  /// Records a host whose Cloudflare challenge was just cleared and forces a
  /// header refresh so the very next image build carries the solved cookie.
  ///
  /// Without this, [imageHeaders] stayed pinned to the pre-solve headers for
  /// the whole session and a CDN that challenges its image requests kept
  /// returning 403 even though metadata calls already worked.
  Future<void> refreshImageHeadersAfterSolve(String url) async {
    _cloudflareSolveUrl = url;
    _headersFetched = false;
    _headersRetryAfter = null;

    // A fetch started before the solve is still holding the old reply; it
    // will land with no cookie and mark itself as fetched. Wait for any
    // in-flight fetches to drain, then force a fresh pass.
    while (_headersFetchFuture != null) {
      await _headersFetchFuture;
      _headersFetched = false;
    }

    if (_headersFetchInFlight) return;
    _headersFetchInFlight = true;
    final future = _fetchHeaders();
    _headersFetchFuture = future;
    await future;
  }

  /// The extension's own User-Agent, once the header fetch has answered.
  ///
  /// Cloudflare binds `cf_clearance` to UA + IP, so the visible-WebView
  /// fallback must browse with exactly the UA later OkHttp/image requests
  /// send. Null means "not known yet"; callers then let the platform use its
  /// own UA (and [refreshImageHeadersAfterSolve] records that one instead).
  Future<String?> resolvedUserAgent() async {
    _maybeFetchHeaders();
    final pending = _headersFetchFuture;
    if (pending != null) await pending;
    String? ua;
    for (final entry in _headers.entries) {
      if (entry.key.toLowerCase() == 'user-agent') {
        ua = entry.value.trim();
        break;
      }
    }
    return (ua == null || ua.isEmpty) ? null : ua;
  }

  static String _generateKeyPrefix(String sourceId) =>
      mihonKeyPrefixForSourceId(sourceId);

  static String _ensureTrailingSlash(String url) =>
      url.endsWith('/') ? url : '$url/';

  @override
  String? seriesUrl(SourceEntry entry) {
    final key = entry.key.trim();
    if (key.startsWith('http://') || key.startsWith('https://')) {
      return key;
    }
    if (baseUrl.isNotEmpty) {
      final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
      final cleanKey = key.startsWith('/') ? key : '/$key';
      return '$cleanBase$cleanKey';
    }
    return null;
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    try {
      final Map<String, dynamic> raw;
      switch (feed) {
        case SourceFeed.trending:
          raw = await _service.getPopular(sourceId, page: page);
          break;
        case SourceFeed.latest:
          if (!_supportsLatest) {
            raw = await _service.getPopular(sourceId, page: page);
            break;
          }
          final Map<String, dynamic> latestRaw;
          try {
            latestRaw = await _service.getLatest(sourceId, page: page);
          } catch (e) {
            // A timeout or transport failure is NOT "this source has no latest
            // feed". Falling back to Popular here used to replace the real
            // failure with a shelf of unrelated titles and no error at all.
            _lastError = _describeError(e);
            return SourceFeedPage.failed(_lastError!);
          }
          final latestError =
              MihonExtensionService.cleanExtensionError(latestRaw['error']);
          if (latestError != null) {
            // The host answered, but the fetch failed (Cloudflare, HTTP 5xx).
            // Keep the reason instead of silently rendering Popular.
            _lastError = latestError;
            return SourceFeedPage.failed(latestError);
          }
          final latestEntries = latestRaw['entries'] as List? ?? const [];
          final supportsLatestFlag = latestRaw['supportsLatest'];
          if (supportsLatestFlag == false ||
              (supportsLatestFlag == null && latestEntries.isEmpty && page <= 1)) {
            // Only latch `_supportsLatest = false` when the native host
            // explicitly reports `supportsLatest == false` (or legacy stubs
            // that omit the flag and return an empty page 1).
            _supportsLatest = false;
            raw = await _service.getPopular(sourceId, page: page);
          } else {
            raw = latestRaw;
          }
          break;
        case SourceFeed.recentlyAdded:
          _lastError = null;
          return const SourceFeedPage.empty();
      }

      final entriesRaw = raw['entries'] as List? ?? const [];
      final hasMore = raw['hasMore'] == true;
      final entries = entriesRaw
          .whereType<Map>()
          .map((m) => _parseMangaEntry(Map<String, dynamic>.from(m)))
          .toList();

      // The native host reports a failed browse call inside the payload (it
      // returns an empty page so the channel call itself cannot throw). Keep
      // the reason: an empty shelf must be explainable.
      _lastError = MihonExtensionService.cleanExtensionError(raw['error']);
      if (entries.isEmpty && _lastError != null) {
        return SourceFeedPage.failed(_lastError!);
      }
      return SourceFeedPage(
        entries: entries,
        hasMore: hasMore,
        error: _lastError,
      );
    } catch (e) {
      _lastError = _describeError(e);
      return SourceFeedPage.failed(_lastError!);
    }
  }

  /// Human-readable reason the last [discover] produced nothing.
  @override
  String? get lastError => _lastError;

  String? _lastError;

  static String _describeError(Object error) =>
      MihonExtensionService.describeFailure(error);

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    final page = await searchPage(query, extraParams: extraParams, page: 1);
    return page.entries;
  }

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async {
    try {
      final filters = (extraParams['filters'] as List?)
              ?.whereType<Map>()
              .map((f) => Map<String, dynamic>.from(f))
              .toList() ??
          const [];

      final raw = await _service.search(
        sourceId,
        query,
        page: page,
        filters: filters,
      );

      final entriesRaw = raw['entries'] as List? ?? const [];
      final hasMore = raw['hasMore'] == true;
      final entries = entriesRaw
          .whereType<Map>()
          .map((m) => _parseMangaEntry(Map<String, dynamic>.from(m)))
          .toList();

      _lastError = MihonExtensionService.cleanExtensionError(raw['error']);
      if (entries.isEmpty && _lastError != null) {
        return SourceFeedPage.failed(_lastError!);
      }
      return SourceFeedPage(
        entries: entries,
        hasMore: hasMore,
        error: _lastError,
      );
    } catch (e) {
      _lastError = _describeError(e);
      return SourceFeedPage.failed(_lastError!);
    }
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    try {
      final raw = await _service.getDetails(
        sourceId,
        entry.key,
        title: entry.title,
        memo: entry.memo,
      );
      if (raw.isEmpty) return entry;

      final enriched = _parseMangaEntry(raw);
      return entry.copyWith(
        title: enriched.title.isNotEmpty ? enriched.title : entry.title,
        coverUrl: enriched.coverUrl.isNotEmpty ? enriched.coverUrl : entry.coverUrl,
        description: enriched.description?.isNotEmpty == true
            ? enriched.description
            : entry.description,
        authors: enriched.authors.isNotEmpty ? enriched.authors : entry.authors,
        artists: enriched.artists.isNotEmpty ? enriched.artists : entry.artists,
        genres: enriched.genres.isNotEmpty ? enriched.genres : entry.genres,
        status: enriched.status ?? entry.status,
        // The host's fresh memo wins; copyWith keeps the entry's own memo
        // when the response carries none.
        memo: enriched.memo,
      );
    } catch (_) {
      return entry;
    }
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    try {
      final rawList = await _service.getChapters(
        sourceId,
        entry.key,
        title: entry.title,
        memo: entry.memo,
      );
      final rows = <MihonChapterRow>[];
      for (final raw in rawList) {
        final chNumRaw = raw['chapter_number'];
        final dateRaw = raw['date_upload'];
        final scanlatorRaw = raw['scanlator']?.toString().trim();
        rows.add(MihonChapterRow(
          url: raw['url']?.toString() ?? '',
          name: raw['name']?.toString() ?? '',
          // Extensions that never set chapter_number send the -1 sentinel;
          // orderMihonChapters recovers the number from the name instead.
          nativeNumber: chNumRaw is num ? chNumRaw.toDouble() : null,
          dateUpload: dateRaw is num ? dateRaw.toInt() : 0,
          // The group that produced this chapter - what tells two
          // releases of the same chapter apart.
          scanlator:
              scanlatorRaw != null && scanlatorRaw.isNotEmpty ? scanlatorRaw : null,
          memo: _memoOf(raw),
        ));
      }
      // [ChapterSource.chapters] promises an oldest-first list. The pure
      // helper owns number recovery and the total-order sort so every
      // consumer (details, reader, update sweep, migration) sees one order.
      return orderMihonChapters(rows);
    } catch (e) {
      // A typed channel failure carries the native reason ("chapters timed
      // out", "blocked by Cloudflare") to the detail screen's Retry state;
      // anything else stays a silent empty list, as before.
      if (e is MihonSourceCallException) rethrow;
      return const [];
    }
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    final cached = await _cachedPages(chapter);
    if (cached != null) return cached;

    final pending = _inflightPages[chapter.id];
    if (pending != null) return pending;

    final future = _fetchAndCachePages(chapter).whenComplete(() {
      // Block body on purpose: returning the removed future would make
      // whenComplete await itself.
      _inflightPages.remove(chapter.id);
    });
    _inflightPages[chapter.id] = future;
    return future;
  }

  Future<List<String>> _fetchAndCachePages(Chapter chapter) async {
    try {
      final rawList = await _service.getPages(
        sourceId,
        chapter.id,
        memo: chapter.memo,
      );
      final urls = <String>[];
      for (final p in rawList) {
        final img = p['imageUrl']?.toString() ?? p['url']?.toString();
        if (img != null && img.isNotEmpty) {
          urls.add(img);
        }
      }
      await _rememberPages(chapter, urls);
      return urls;
    } catch (e) {
      // A typed channel failure carries the native reason ("pages timed
      // out", "blocked by Cloudflare") to the reader's error states;
      // anything else stays a silent empty list, as before.
      if (e is MihonSourceCallException) rethrow;
      return const [];
    }
  }

  /// Fetches a chapter's page slots with `lazy: true` so extensions that
  /// require per-page `getImageUrl` calls return the chapter skeleton
  /// immediately instead of blocking up to 20s upfront.
  ///
  /// Only writes to [MihonPageListCache] once every page has a resolved direct
  /// [MihonPageRef.imageUrl]; unresolved HTML `pageUrl`s are never persisted.
  Future<List<MihonPageRef>> pagesLazy(Chapter chapter) async {
    final cached = await _cachedPages(chapter);
    if (cached != null) {
      return [
        for (var i = 0; i < cached.length; i++)
          MihonPageRef(index: i, pageUrl: '', imageUrl: cached[i]),
      ];
    }

    final pending = _inflightLazyPages[chapter.id];
    if (pending != null) return pending;

    // Deduplicate against an in-flight eager `pages()` prewarm for the same
    // chapter so we don't fire duplicate native `getPageList` RPCs.
    final eagerPending = _inflightPages[chapter.id];
    if (eagerPending != null) {
      return eagerPending.then(
        (urls) => [
          for (var i = 0; i < urls.length; i++)
            MihonPageRef(index: i, pageUrl: '', imageUrl: urls[i]),
        ],
      );
    }

    final future = _fetchLazyPages(chapter).whenComplete(() {
      _inflightLazyPages.remove(chapter.id);
    });
    _inflightLazyPages[chapter.id] = future;
    return future;
  }

  Future<List<MihonPageRef>> _fetchLazyPages(Chapter chapter) async {
    try {
      final rawList = await _service.getPages(
        sourceId,
        chapter.id,
        memo: chapter.memo,
        lazy: true,
      );
      final refs = <MihonPageRef>[];
      for (var i = 0; i < rawList.length; i++) {
        final p = rawList[i];
        final rawIdx = p['index'];
        final index = rawIdx is num ? rawIdx.toInt() : i;
        final pageUrl = p['url']?.toString().trim() ?? '';
        final rawImg = p['imageUrl']?.toString().trim();
        final imageUrl =
            (rawImg != null && rawImg.isNotEmpty) ? rawImg : null;
        if (imageUrl == null && pageUrl.isEmpty) continue;
        refs.add(MihonPageRef(
          index: index,
          pageUrl: pageUrl,
          imageUrl: imageUrl,
        ));
      }
      if (refs.isNotEmpty && refs.every((r) => r.isResolved)) {
        await _rememberPages(
          chapter,
          [for (final r in refs) r.imageUrl!],
        );
      }
      return refs;
    } catch (e) {
      if (e is MihonSourceCallException) rethrow;
      return const [];
    }
  }

  /// Resolves a single deferred page's direct image URL via native
  /// `HttpSource.getImageUrl`.
  Future<String?> resolvePageUrl(MihonPageRef ref) async {
    if (ref.isResolved) return ref.imageUrl;
    return _service.resolvePageUrl(
      sourceId: sourceId,
      index: ref.index,
      url: ref.pageUrl,
      imageUrl: ref.imageUrl,
    );
  }

  /// Resolves a batch of deferred pages in a single platform-channel hop,
  /// returning `pageIndex -> resolvedImageUrl` for every page that resolved.
  Future<Map<int, String>> resolvePageUrls(List<MihonPageRef> refs) async {
    if (refs.isEmpty) return const <int, String>{};
    final out = <int, String>{};
    final pending = <Map<String, dynamic>>[];
    for (final ref in refs) {
      if (ref.isResolved) {
        out[ref.index] = ref.imageUrl!;
      } else if (ref.pageUrl.isNotEmpty) {
        pending.add(<String, dynamic>{
          'index': ref.index,
          'url': ref.pageUrl,
        });
      }
    }
    if (pending.isEmpty) return out;
    final resolved = await _service.resolvePageUrls(
      sourceId: sourceId,
      pages: pending,
    );
    out.addAll(resolved);
    return out;
  }

  /// Persists a lazily-resolved chapter page list into [MihonPageListCache]
  /// once every page slot in [refs] has a resolved [MihonPageRef.imageUrl].
  Future<void> cacheResolvedPagesIfComplete(
    Chapter chapter,
    List<MihonPageRef> refs,
  ) async {
    if (refs.isEmpty || !refs.every((r) => r.isResolved)) return;
    await _rememberPages(
      chapter,
      [for (final r in refs) r.imageUrl!],
    );
  }

  /// The cached page list for [chapter], or null when there is no usable
  /// entry.
  ///
  /// Cache faults are swallowed on purpose: a corrupt store must degrade to
  /// "ask the extension", never to "the reader shows nothing".
  Future<List<String>?> _cachedPages(Chapter chapter) async {
    try {
      await _pageCache.load();
      return _pageCache.read(sourceId, chapter.id);
    } catch (_) {
      return null;
    }
  }

  /// Records a successfully resolved page list so the next open of this
  /// chapter skips the native call entirely.
  ///
  /// An empty list is never written - that is what a failed fetch returns,
  /// and caching it would make the failure stick for the whole TTL.
  Future<void> _rememberPages(Chapter chapter, List<String> urls) async {
    if (urls.isEmpty) return;
    try {
      await _pageCache.write(sourceId, chapter.id, urls);
    } catch (_) {
      // Best-effort: a failed write only costs the next open.
    }
  }

  /// The extension's opaque memo string; a blank row manufactures no memo.
  static String? _memoOf(Map<String, dynamic> raw) {
    final memo = raw['memo']?.toString();
    return (memo == null || memo.isEmpty) ? null : memo;
  }

  SourceEntry _parseMangaEntry(Map<String, dynamic> raw) {
    final url = raw['url']?.toString() ?? '';
    final title = raw['title']?.toString() ?? '';
    final cover = raw['thumbnail_url']?.toString() ?? '';
    final author = raw['author']?.toString() ?? '';
    final artist = raw['artist']?.toString() ?? '';
    final genreStr = raw['genre']?.toString() ?? '';
    final desc = raw['description']?.toString();
    final statusInt = (raw['status'] as num?)?.toInt() ?? 0;

    final authors = author.isNotEmpty
        ? author.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final artists = artist.isNotEmpty
        ? artist.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final genres = genreStr.isNotEmpty
        ? genreStr.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];

    return SourceEntry(
      sourceId: id,
      key: url,
      title: title,
      coverUrl: cover,
      description: desc?.isNotEmpty == true ? desc : null,
      authors: authors,
      artists: artists,
      genres: genres,
      status: _mapStatus(statusInt),
      memo: _memoOf(raw),
    );
  }

  static String? _mapStatus(int status) {
    switch (status) {
      case 1:
        return 'Ongoing';
      case 2:
        return 'Completed';
      case 3:
        return 'Licensed';
      case 4:
        return 'Publishing finished';
      case 5:
        return 'Cancelled';
      case 6:
        return 'On Hiatus';
      default:
        return null;
    }
  }
}
