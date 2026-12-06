import 'dart:io';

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
