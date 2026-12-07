import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

/// Dedicated disk cache managers separating cover art from reader page images.
///
/// `flutter_cache_manager`'s `DefaultCacheManager` caps total files at 200,
/// which meant reading 4–5 chapters (~200 pages) evicted every cached Library
/// and Home cover from disk. Keeping separate pools lets covers stay warm for
/// months while reader pages rotate cleanly on a shorter budget.
class KomaImageCaches {
  KomaImageCaches._();

  static const String coverCacheKey = 'koma_cover_cache';
  static const String readerCacheKey = 'koma_reader_cache';

  static CacheManager? _covers;
  static CacheManager? _readerPages;

  /// Per-URL cover cache version tokens (Mihon `MangaCoverKeyer` pattern:
  /// `${url};${version}`). Bumping a URL's version immediately serves a fresh
  /// cover without clearing the rest of the cover cache.
  static final Map<String, int> _coverVersions = {};

  /// Active single-flight requests keyed by logical identity so concurrent
  /// callers (e.g. multiple tiles or cross-source matchers asking for the same
  /// cover/resource simultaneously) share one underlying fetch.
  static final Map<String, Future<Object?>> _inFlightRequests = {};

  /// Returns a versioned cover cache key (`"$url;$token"`) when [version] or a
  /// bumped version from [invalidateCover] is present, or plain [url] otherwise.
  static String versionedCoverKey(String url, {Object? version}) {
    final effective = version ?? _coverVersions[url];
    if (effective == null) return url;
    if (effective is DateTime) {
      return '$url;${effective.millisecondsSinceEpoch}';
    }
    final token = effective.toString().trim();
    if (token.isEmpty) return url;
    return '$url;$token';
  }

  /// Current invalidated version counter for [url], or `null` if never bumped.
  static int? coverVersionFor(String url) => _coverVersions[url];

  /// Bumps the cache version for [url] and removes its previous entry from the
  /// cover disk cache so the next render fetches the refreshed cover artwork.
  static int invalidateCover(String url) {
    if (url.isEmpty) return 0;
    final previousKey = versionedCoverKey(url);
    final next = (_coverVersions[url] ?? 0) + 1;
    _coverVersions[url] = next;
    if (_covers != null) {
      unawaited(_covers!.removeFile(previousKey).catchError((Object _) {}));
    }
    return next;
  }

  /// Single-flight deduplicator (Mihon `DeDupeConcurrentRequests` pattern):
  /// concurrent callers sharing [key] await the same in-flight [loader] future.
  static Future<T> dedupeRequest<T>(
    String key,
    Future<T> Function() loader,
  ) {
    final existing = _inFlightRequests[key];
    if (existing != null) {
      return existing.then((value) => value as T);
    }
    final future = loader();
    _inFlightRequests[key] = future;
    // Use `then(..., onError: ...)` instead of `whenComplete` so a rejected
    // loader never creates a second unhandled Future error in the caller's Zone.
    unawaited(future.then<void>(
      (_) {
        if (identical(_inFlightRequests[key], future)) {
          _inFlightRequests.remove(key);
        }
      },
      onError: (Object _) {
        if (identical(_inFlightRequests[key], future)) {
          _inFlightRequests.remove(key);
        }
      },
    ));
    return future;
  }

  @visibleForTesting
  static void clearCoverVersionsForTesting() {
    _coverVersions.clear();
    _inFlightRequests.clear();
  }

  /// Long-lived cover art cache (1,000 objects, 60-day stale period).
  static CacheManager get covers => _covers ??= CacheManager(
        Config(
          coverCacheKey,
          stalePeriod: const Duration(days: 60),
          maxNrOfCacheObjects: 1000,
        ),
      );

  /// Rolling reader page cache (400 objects, 7-day stale period).
  static CacheManager get readerPages => _readerPages ??= CacheManager(
        Config(
          readerCacheKey,
          stalePeriod: const Duration(days: 7),
          maxNrOfCacheObjects: 400,
        ),
      );

  /// Approximate on-disk bytes stored in the cover art cache.
  static Future<int> coverCacheBytes() => _cacheDirectoryBytes(coverCacheKey);

  /// Approximate on-disk bytes stored in the reader page image cache.
  static Future<int> readerCacheBytes() => _cacheDirectoryBytes(readerCacheKey);

  /// Clears all cached cover images from disk and decoded bitmap memory.
  static Future<void> clearCovers() async {
    try {
      await covers.emptyCache();
    } catch (_) {}
    _clearDecodedImageMemory();
  }

  /// Clears all cached reader page images from disk and decoded bitmap memory.
  static Future<void> clearReaderPages() async {
    try {
      await readerPages.emptyCache();
    } catch (_) {}
    _clearDecodedImageMemory();
  }

  static void _clearDecodedImageMemory() {
    try {
      PaintingBinding.instance.imageCache.clear();
    } catch (_) {}
  }

  static Future<int> _cacheDirectoryBytes(String key) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final cacheDir = Directory('${tempDir.path}${Platform.pathSeparator}$key');
      if (!await cacheDir.exists()) return 0;
      var total = 0;
      await for (final entity in cacheDir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
