import 'dart:async';

import '../models/chapter.dart';
import 'chapter_source.dart';
import 'scraped_http_client.dart';

/// Speculative page-list cache shared by Detail and the reader.
///
/// Detail warms the chapter the Continue button points at, so tapping it finds
/// the page list already resolved and the reader paints page 1 on its first
/// frame instead of after a host round trip. The cache is deliberately small:
/// a page list is a few dozen urls, and the reader keeps its own neighbor
/// window on top.
class ChapterPrewarmService {
  ChapterPrewarmService._();

  static final ChapterPrewarmService instance = ChapterPrewarmService._();

  /// Enough for "resume chapter + next two" on a couple of titles.
  static const int maxEntries = 12;

  /// Signed CDN URLs expire; cap speculative prewarm entries to 6 hours.
  static const Duration entryTtl = Duration(hours: 6);

  final Map<String, ({List<List<String>> pages, DateTime cachedAt})>
      _pageCache = {};
  final Map<String, Future<List<List<String>>>> _inflight = {};

  static String _key(String sourceId, String chapterId) =>
      '$sourceId:$chapterId';

  /// The warmed page list for [chapterId], or null on miss or expiry.
  List<List<String>>? getCachedPages(String sourceId, String chapterId) {
    final key = _key(sourceId, chapterId);
    final entry = _pageCache[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.cachedAt) > entryTtl) {
      _pageCache.remove(key);
      return null;
    }
    // A read counts as a use: move it to the MRU end.
    _pageCache.remove(key);
    _pageCache[key] = entry;
    return entry.pages;
  }

  /// Returns an active in-flight prewarm future for [sourceId]/[chapterId], if
  /// one is currently running, so the reader can join it instead of duplicating.
  Future<List<List<String>>>? getInFlight(String sourceId, String chapterId) =>
      _inflight[_key(sourceId, chapterId)];

  /// Stores [pages] for [sourceId]/[chapterId], evicting the least recently
  /// used entry when the cache is full.
  void putCachedPages(
    String sourceId,
    String chapterId,
    List<List<String>> pages,
  ) {
    if (pages.isEmpty) return;
    final key = _key(sourceId, chapterId);
    _pageCache.remove(key);
    _pageCache[key] = (pages: pages, cachedAt: DateTime.now());
    while (_pageCache.length > maxEntries) {
      _pageCache.remove(_pageCache.keys.first);
    }
  }

  /// Evicts a single cached chapter (e.g. after expired URLs or retry).
  void invalidate(String sourceId, String chapterId) {
    _pageCache.remove(_key(sourceId, chapterId));
  }

  /// Resolves [chapter]'s page list on the background lane.
  ///
  /// Concurrent callers share one request, so a Detail prewarm and the reader
  /// opening the same chapter cannot fetch twice. Speculative failures return
  /// an empty list instead of surfacing unhandled async errors.
  Future<List<List<String>>> prewarmChapterPages(
    ChapterSource source,
    Chapter chapter,
  ) {
    final cached = getCachedPages(source.id, chapter.id);
    if (cached != null) return Future.value(cached);

    final key = _key(source.id, chapter.id);
    final pending = _inflight[key];
    if (pending != null) return pending;

    final future = runWithScrapePriority(
      ScrapePriority.background,
      () => source.pageImages(chapter),
    ).then((pages) {
      if (pages.isNotEmpty) putCachedPages(source.id, chapter.id, pages);
      return pages;
    }).catchError((Object _) => const <List<String>>[]).whenComplete(() {
      // Block body on purpose: returning the map value here would hand
      // whenComplete the very future it is completing, and it would await
      // itself forever.
      _inflight.remove(key);
    });

    _inflight[key] = future;
    return future;
  }

  /// Clears all speculatively warmed page lists (e.g. when clearing caches).
  void clear() {
    _pageCache.clear();
    _inflight.clear();
  }
}
