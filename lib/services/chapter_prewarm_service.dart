import 'dart:async';

import 'package:flutter/foundation.dart';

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

  /// Enough for "resume chapter + next two" on a couple of titles. An LRU
  /// rather than a TTL because a page list is valid for as long as the
  /// chapter exists.
  static const int maxEntries = 12;

  final Map<String, List<List<String>>> _pageCache = {};
  final Map<String, Future<List<List<String>>>> _inflight = {};

  static String _key(String sourceId, String chapterId) =>
      '$sourceId:$chapterId';

  /// The warmed page list for [chapterId], or null.
  List<List<String>>? getCachedPages(String sourceId, String chapterId) {
    final key = _key(sourceId, chapterId);
    final pages = _pageCache[key];
    if (pages == null) return null;
    // A read counts as a use: move it to the MRU end.
    _pageCache.remove(key);
    _pageCache[key] = pages;
    return pages;
  }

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
    _pageCache[key] = pages;
    while (_pageCache.length > maxEntries) {
      _pageCache.remove(_pageCache.keys.first);
    }
  }

  /// Resolves [chapter]'s page list on the background lane.
  ///
  /// Concurrent callers share one request, so a Detail prewarm and the reader
  /// opening the same chapter cannot fetch twice.
  Future<List<List<String>>> prewarmChapterPages(
    ChapterSource source,
    Chapter chapter,
  ) {
    final key = _key(source.id, chapter.id);
    final cached = _pageCache[key];
    if (cached != null) return Future.value(cached);

    final pending = _inflight[key];
    if (pending != null) return pending;

    final future = runWithScrapePriority(
      ScrapePriority.background,
      () => source.pageImages(chapter),
    ).then((pages) {
      if (pages.isNotEmpty) putCachedPages(source.id, chapter.id, pages);
      return pages;
    }).whenComplete(() {
      // Block body on purpose: returning the map value here would hand
      // whenComplete the very future it is completing, and it would await
      // itself forever.
      _inflight.remove(key);
    });

    _inflight[key] = future;
    return future;
  }

  @visibleForTesting
  void clear() {
    _pageCache.clear();
    _inflight.clear();
  }
}
