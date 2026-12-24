/// Ascending page indices strictly after [currentIndex], capped by [count]
/// and [length].
///
/// Returns an empty list when the page list is empty or the current index
/// already sits on the final page.
///
/// The window is five pages wide on purpose: the page the reader swipes to
/// next must already be decoded when the finger lifts. A narrow window
/// starves the pipeline on sources that serve heavy pages - a external source
/// scan is ~300 KB and ~1066x1600 (6.5 MB decoded), so the download plus
/// decode has to start several pages ahead to stay ahead of the reader.
List<int> forwardPrefetchIndices({
  required int currentIndex,
  required int length,
  int count = 5,
}) {
  if (length <= 0 || count <= 0) return const [];
  final start = (currentIndex + 1).clamp(0, length);
  final end = (currentIndex + 1 + count).clamp(0, length);
  if (start >= end) return const [];
  return [for (var i = start; i < end; i++) i];
}

/// Ascending page indices strictly before [currentIndex], capped by [count]
/// and [length].
///
/// The mirror of [forwardPrefetchIndices]: the reader swipes BACK when they
/// step to the previous chapter and land on its last page, so the pages
/// behind that landing spot are the ones that must be warm.
List<int> backwardPrefetchIndices({
  required int currentIndex,
  required int length,
  int count = 5,
}) {
  if (length <= 0 || count <= 0) return const [];
  final end = currentIndex.clamp(0, length);
  final start = (currentIndex - count).clamp(0, end);
  if (start >= end) return const [];
  return [for (var i = start; i < end; i++) i];
}

/// The head of [urls] that may be decoded into the image cache ahead of a
/// chapter switch.
///
/// The page LIST of the next chapter is always warmed in full (it is cheap
/// and it is what makes the switch itself instant); the decoded IMAGES are
/// capped. Warming a whole chapter is a trap: 57 full-resolution
/// external source pages decode to roughly 370 MB, more than the app's 192 MiB
/// image cache, so the cache evicts the pages the reader is currently on
/// and every later page turn has to decode its image again from disk - the
/// turn stops feeling instant exactly when it should feel fastest.
///
/// [maxImages] is part of one shared budget, not a free-standing number. At
/// the reader's decode width a page costs ~15 MB, so three head pages cost
/// ~45 MB of the 192 MiB cache. The peak live window - `current - 1`,
/// `current`, `current + 1..+5`, reached exactly when the 80%-of-chapter
/// trigger fires - is seven pages (~105 MB). Together that is ten pages,
/// ~150 MB, 83% of the cache: enough slack for a double-page spread, a tall
/// strip, or the covers the rest of the app keeps in the same cache.
///
/// Four head pages puts the same peak at ~165 MB / 92%, which is not slack -
/// it is a cache that evicts the page being read as soon as one page comes in
/// heavier than the median. Eight head pages (the original value) consumed
/// ~120 MB on their own and guaranteed eviction of the live window.
/// Derives the chapter prebuffer cap from Flutter's active
/// `imageCache.maximumSizeBytes` so <=4 GB RAM devices (128 MiB cap in
/// `main.dart`) avoid evicting live pages.
int recommendedPrebufferMaxImages(int maxCacheBytes) {
  const mb = 1024 * 1024;
  if (maxCacheBytes <= 128 * mb) return 1;
  if (maxCacheBytes <= 192 * mb) return 3;
  return 4;
}

List<String> prebufferImageHead(List<String> urls, {int maxImages = 3}) {
  if (urls.isEmpty) return const [];
  if (urls.length <= maxImages) return List.unmodifiable(urls);
  return List.unmodifiable(urls.take(maxImages));
}

/// The tail of [urls] that may be decoded ahead of a BACKWARD chapter
/// switch: the previous chapter's last pages, which are exactly the pages
/// the reader lands on and then swipes back through. Mirrors
/// [prebufferImageHead] and shares the same cache budget reasoning.
List<String> prebufferPrevTail(List<String> urls, {int maxImages = 3}) {
  if (urls.isEmpty) return const [];
  if (urls.length <= maxImages) return List.unmodifiable(urls);
  return List.unmodifiable(urls.sublist(urls.length - maxImages));
}

/// Decides whether the reader is close enough to the START of the active
/// chapter to pre-buffer the previous chapter's tail. Mirror of
/// [shouldPrebufferNextChapter]: within the first [thresholdTail] pages
/// or before [thresholdRatio] of the chapter's total page count.
bool shouldPrebufferPrevChapter({
  required int pageIndex,
  required int totalPages,
  int thresholdTail = 5,
  double thresholdRatio = 0.2,
}) {
  if (totalPages <= 0 || pageIndex < 0 || pageIndex >= totalPages) {
    return false;
  }
  if (pageIndex < thresholdTail) return true;
  return (pageIndex / totalPages) < thresholdRatio;
}

/// Decides whether the reader has progressed far enough into the active
/// chapter to pre-buffer the complete next chapter.
///
/// Returns true when reading within the final [thresholdTail] pages (default 5)
/// or beyond [thresholdRatio] (default 80%) of the chapter's total page count.
bool shouldPrebufferNextChapter({
  required int pageIndex,
  required int totalPages,
  int thresholdTail = 5,
  double thresholdRatio = 0.8,
}) {
  if (totalPages <= 0 || pageIndex < 0) return false;
  final tailThreshold = totalPages - thresholdTail;
  if (pageIndex >= tailThreshold) return true;
  if ((pageIndex / totalPages) >= thresholdRatio) return true;
  return false;
}
