import '../models/chapter.dart';

/// A manga title as exposed by one of the built-in chapter sources.
///
/// Identity is [sourceId] + [key]; two entries with the same pair are
/// considered the same series regardless of metadata drift.
class SourceEntry {
  const SourceEntry({
    required this.sourceId,
    required this.key,
    required this.title,
    required this.coverUrl,
    this.description,
    this.authors = const [],
    this.artists = const [],
    this.genres = const [],
    this.status,
    this.format,
    this.externalIds = const {},
    this.altTitles = const [],
    this.memo,
  });

  /// Which source owns this entry: `'external source'`, `'external source'`, ...
  final String sourceId;

  /// Stable id of the series within its source (external source UUID, external source
  /// series id, ...).
  final String key;

  final String title;
  final String coverUrl;
  final String? description;

  /// Enrichment fields - populated by [ChapterSource.details]; empty when
  /// a source doesn't provide them at search time.
  final List<String> authors;
  final List<String> artists;
  final List<String> genres;
  final String? status;

  /// Content type reported by the source: 'manga' | 'manhwa' | 'manhua'.
  /// Null when unknown - unknown entries are never type-filtered.
  /// Deliberately excluded from ==/hashCode (identity stays sourceId+key).
  final String? format;

  /// Well-known cross-site identifiers the source itself reports, e.g.
  /// `{'al': '30013', 'mal': '13'}`. Empty when the source has none.
  /// Deliberately excluded from ==/hashCode: series identity remains
  /// [sourceId] + [key].
  final Map<String, String> externalIds;

  /// Alternative titles the source reports (e.g. Romaji `Mob Shisai...`
  /// alongside the English `I'm Just a Mob Priest...` on external source).
  /// Used only for tracker matching fallbacks; excluded from ==/hashCode.
  final List<String> altTitles;

  /// Opaque memo JSON the extension wrote while parsing this series.
  ///
  /// Some Mihon extensions stash state on `SManga.memo` during parse and
  /// need it back for the details/chapters fetch. Null when the extension
  /// wrote none; excluded from ==/hashCode like every other enrichment
  /// field (identity stays [sourceId] + [key]).
  final String? memo;

  SourceEntry copyWith({
    String? title,
    String? coverUrl,
    String? description,
    List<String>? authors,
    List<String>? artists,
    List<String>? genres,
    String? status,
    String? format,
    Map<String, String>? externalIds,
    List<String>? altTitles,
    String? memo,
  }) {
    return SourceEntry(
      sourceId: sourceId,
      key: key,
      title: title ?? this.title,
      coverUrl: coverUrl ?? this.coverUrl,
      description: description ?? this.description,
      authors: authors ?? this.authors,
      artists: artists ?? this.artists,
      genres: genres ?? this.genres,
      status: status ?? this.status,
      format: format ?? this.format,
      externalIds: externalIds ?? this.externalIds,
      altTitles: altTitles ?? this.altTitles,
      memo: memo ?? this.memo,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SourceEntry && other.sourceId == sourceId && other.key == key;

  @override
  int get hashCode => Object.hash(sourceId, key);

  @override
  String toString() => 'SourceEntry($sourceId:$key, $title)';
}

/// Which ranked catalog listing a [ChapterSource.discover] call should
/// return.
enum SourceFeed { trending, latest, recentlyAdded }

/// One page of a paginated browse feed: the entries plus the source's own
/// continuation signal.
///
/// [hasMore] is authoritative — it is derived from the same response that
/// produced [entries] (a load-more button, a `next page-numbers` link, or
/// the API's `total` count). Downstream preference filtering must never
/// influence it, or a filter-shrunk page would falsely end the catalog.
class SourceFeedPage {
  const SourceFeedPage({
    required this.entries,
    required this.hasMore,
    this.error,
    this.filteredAll = false,
    this.rawEntries,
  });

  /// An exhausted feed: no entries, no continuation, no failure.
  const SourceFeedPage.empty()
      : entries = const [],
        hasMore = false,
        error = null,
        filteredAll = false,
        rawEntries = null;

  /// A fetch that failed rather than a genuinely empty result. Surfaces
  /// can offer Retry instead of claiming "No titles found".
  const SourceFeedPage.failed(String reason)
      : entries = const [],
        hasMore = false,
        error = reason,
        filteredAll = false,
        rawEntries = null;

  final List<SourceEntry> entries;
  final bool hasMore;
  final String? error;

  /// True when the source returned raw entries, [hasMore] is true, and local
  /// Manga Preferences hid every entry on this page. Signals infinite grids to
  /// keep paging rather than stopping on an empty filtered batch.
  final bool filteredAll;

  /// Optional unfiltered page entries before local preference filtering so
  /// reactive grids can immediately un-hide titles when the user re-enables a
  /// format or genre in Comic Preferences without refetching.
  final List<SourceEntry>? rawEntries;

  bool get hasError => error != null;
}

/// How healthy a source looks right now, for the Home switcher's status dot.
///
/// Deliberately coarse: the UI only needs to answer "is this source usable,
/// busy, or down?" - not to reproduce the client's internal breaker state.
enum SourceHealth {
  /// The last request succeeded (or none has been made yet).
  healthy,

  /// A Cloudflare challenge is being solved right now.
  solvingCloudflare,

  /// The last request failed, but the source is still being asked.
  degraded,

  /// The connection breaker is open; requests fail fast for a while.
  cooldown,
}

/// One built-in provider of chapters and page images.
///
/// Implementations must be UI-free and offline-testable: parsing lives in
/// pure functions next to each concrete source so fixtures can drive tests.
abstract class ChapterSource {
  /// Why the most recent fetch failed, or null. Sources that degrade a
  /// network error into an empty result still record it here so providers
  /// can tell "this source has nothing" from "this source is down".
  String? get lastError => null;

  /// Live health for the source switcher. Defaults to [SourceHealth.healthy]
  /// because most sources (external source's JSON API, extensions) have no
  /// politeness layer to report on.
  SourceHealth get health => SourceHealth.healthy;

  /// Stable lowercase id used in persistence (`sourceId` on entries,
  /// bookmark keys). e.g. `'external source'`.
  String get id;

  /// Human name shown in pickers/badges. e.g. `'external source'`.
  String get name;

  /// Short prefix for bookmark keys, e.g. `'md'` -> `md<uuid>`. Must be
  /// stable forever - changing it orphans saved reading positions.
  String get keyPrefix;

  /// Title search; returns up to a screenful of matches. Empty list on
  /// any failure (sources degrade independently).
  ///
  /// [extraParams] carries source-specific filter params built by the
  /// pure builders in `source_filters.dart`; sources merge them over their
  /// own defaults.
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  });

  /// Source-native browse/discovery results for [feed] ([trending] =
  /// the site's popularity-ranked listing, [latest] = newest updates).
  /// [extraParams] carries source-specific params (e.g. external source
  /// `included_tag` genre seeds); sources merge them over their feed
  /// defaults, or ignore them when their browse endpoint has no filters.
  /// The returned [SourceFeedPage.hasMore] is the source's own end-of-list
  /// signal. Sources without a browse endpoint can keep the default empty
  /// implementation.
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  /// English chapter list for [entry], oldest first.
  Future<List<Chapter>> chapters(SourceEntry entry);

  /// How many titles this source may check at once during an update
  /// sweep. Scrapers stay at 1: their politeness budget is per host, not
  /// per request. API-backed sources that ride a throttled client can lift this.
  int get updateConcurrency => 1;

  /// Minimum pause between sequential chapter checks during update sweeps
  /// so hosts and Cloudflare WAFs do not see burst scrape traffic.
  Duration get updateRequestDelay => const Duration(milliseconds: 600);

  /// Absolute page-image URLs for [chapter], in reading order.
  Future<List<String>> pages(Chapter chapter);

  /// The images that make up each page of [chapter], in stacking order.
  ///
  /// Most sources upload one page as one image, so this is one url per
  /// page - the default implementation maps [pages] one-to-one. external source
  /// is the exception: its uploader splits a page taller than 1500px into a
  /// head chunk plus a remainder chunk and the site lists BOTH as separate
  /// images, so that source returns both urls for the page and the reader
  /// stacks them back into the original page.
  ///
  /// [pages] stays the FLAT list of every image url of the chapter - the
  /// download service has to fetch every chunk of every page.
  Future<List<List<String>>> pageImages(Chapter chapter) async {
    final urls = await pages(chapter);
    return [for (final url in urls) <String>[url]];
  }

  /// Enriches [entry] with full metadata (authors, genres, status,
  /// description). Default: returns the entry unchanged - sources with
  /// rich search payloads may skip implementing this.
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  /// Headers required when loading page images from this source's CDN
  /// (some hosts reject requests without an Accept/Referer).
  Map<String, String> get imageHeaders => const {};

  /// Returns a candidate fallback URL for a page that failed to load,
  /// cycling mirrors on repeated [attempt]s. Default: returns [url] unchanged.
  String fallbackPageUrl(String url, int attempt) => url;

  /// Static genre vocabulary this source's titles can carry, powering the
  /// Manga Preferences chip list even before anything is browsed. Names
  /// use the source's own spelling; matching normalizes case/punctuation,
  /// so 'Sci-Fi' and 'Sci Fi' are one chip. Default: empty - sources
  /// without a stable tag list contribute nothing.
  List<String> get knownGenres => const [];

  /// Source-native similar titles for [entry] (e.g. external source
  /// Recommendations glide, external source Similar Series widget). Best-effort:
  /// empty when the source has no similar endpoint or the parse fails.
  Future<List<SourceEntry>> similar(SourceEntry entry) async => const [];

  /// Browser URL of [entry]'s series page on this source's site, or null
  /// when no trustworthy page can be built (e.g. numeric-only keys).
  /// Powers the detail screen's WebView/share escape hatches; the UI
  /// hides the actions when null.
  String? seriesUrl(SourceEntry entry) => null;

  /// Paginated search returning a [SourceFeedPage] with continuation
  /// signal. Default delegates to [search] for sources without pagination
  /// support and reports no continuation.
  ///
  /// This MUST stay an instance member: an extension on [ChapterSource]
  /// would statically shadow every source's own `searchPage` override at
  /// provider call sites (Dart resolves extension members against the
  /// declared type, so `page`/`hasMore` would never reach the sources and
  /// search grids would stop after page one).
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async {
    final entries = await search(query, extraParams: extraParams);
    return SourceFeedPage(entries: entries, hasMore: false);
  }
}

